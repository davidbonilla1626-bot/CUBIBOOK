-- ==============================================================================
-- CUBIBOOK - HU027: LISTA DE ESPERA POR CUBÍCULO, FECHA Y HORARIO
-- Permite a los estudiantes unirse a una cola FIFO cuando un cubículo está
-- ocupado en el horario deseado, notificando automáticamente al primer estudiante
-- elegible con una ventana de 15 minutos para reclamar y convertir su turno en reserva.
--
-- Reglas de arquitectura, seguridad, concurrencia e integración:
-- 1. Configuración centralizada en public.get_waitlist_policy_config():
--    - claim_window_minutes = 15 (preparada para HU040, revocada para clientes).
-- 2. Tabla independiente public.reservation_waitlist:
--    - Estados válidos: 'waiting', 'notified', 'expired', 'cancelled', 'converted'.
--    - No cuenta como reserva activa para HU024 hasta que se convierte en reserva real.
--    - Índice único parcial uidx_waitlist_active_user_slot por
--      (user_id, cubiculo_id, fecha, hora_inicio, hora_fin) WHERE status IN ('waiting', 'notified').
-- 3. Orden FIFO y Concurrencia:
--    - Orden estricto por created_at ASC, id ASC.
--    - Bloqueo transaccional pg_advisory_xact_lock por (cubiculo_id, fecha) + FOR UPDATE SKIP LOCKED
--      para garantizar que al liberarse un horario exactamente UN estudiante pase a 'notified'.
-- 4. Reclamo de cupo (public.claim_waitlist_slot(p_waitlist_id UUID)):
--    - Verifica propiedad (auth.uid()), status = 'notified', vigencia (expires_at > NOW()) y disponibilidad.
--    - Inserta en public.reservas pasando por TODOS los triggers existentes sin bypass:
--      1° HU023 (restricción temporal)
--      2° HU024 (límite de 2 reservas activas)
--      3° HU025 (duración 30 min - 2 horas)
--      4° HU026 (anticipación 30 min - 30 días)
--      5° Capacidad
--      6° HU012 (solapamiento)
--      7° HU019 (código único de validación)
-- 5. Integración con Notificaciones (HU009) y Auditoría (HU016):
--    - Tipos de notificación: 'waitlist_available' y 'waitlist_expired' sin duplicados.
--    - Eventos de auditoría: USER_JOINED_WAITLIST, USER_CANCELLED_WAITLIST,
--      SYSTEM_NOTIFIED_WAITLIST_USER y USER_CONVERTED_WAITLIST_TO_RESERVATION.
-- ==============================================================================

BEGIN;

-- 1. Configuración centralizada de la ventana de reclamo de lista de espera (HU027.7 - Preparada para HU040)
CREATE OR REPLACE FUNCTION public.get_waitlist_policy_config()
RETURNS TABLE (
  claim_window_minutes INT
)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT 15 AS claim_window_minutes;
$$;

REVOKE ALL ON FUNCTION public.get_waitlist_policy_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_waitlist_policy_config() FROM anon;
REVOKE ALL ON FUNCTION public.get_waitlist_policy_config() FROM authenticated;

-- 2. Tabla independiente public.reservation_waitlist (HU027.3)
CREATE TABLE IF NOT EXISTS public.reservation_waitlist (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  cubiculo_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  fecha DATE NOT NULL,
  hora_inicio TIME NOT NULL,
  hora_fin TIME NOT NULL,
  cantidad_estudiantes INT NOT NULL DEFAULT 3 CHECK (cantidad_estudiantes BETWEEN 3 AND 10),
  motivo TEXT NOT NULL DEFAULT 'Sesión desde lista de espera',
  status TEXT NOT NULL DEFAULT 'waiting',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  notified_at TIMESTAMPTZ NULL,
  expires_at TIMESTAMPTZ NULL,
  converted_reservation_id UUID NULL REFERENCES public.reservas(id) ON DELETE SET NULL,
  CONSTRAINT reservation_waitlist_time_order_check CHECK (hora_inicio < hora_fin),
  CONSTRAINT reservation_waitlist_status_check CHECK (
    status IN ('waiting', 'notified', 'expired', 'cancelled', 'converted')
  )
);

-- Prevención de duplicados activos por usuario y horario exacto (HU027.4)
CREATE UNIQUE INDEX IF NOT EXISTS uidx_waitlist_active_user_slot
  ON public.reservation_waitlist (user_id, cubiculo_id, fecha, hora_inicio, hora_fin)
  WHERE status IN ('waiting', 'notified');

-- Índice de cola FIFO por cubículo, fecha y horario (HU027.5)
CREATE INDEX IF NOT EXISTS idx_waitlist_slot_fifo
  ON public.reservation_waitlist (cubiculo_id, fecha, hora_inicio, hora_fin, created_at ASC, id ASC)
  WHERE status IN ('waiting', 'notified');

CREATE INDEX IF NOT EXISTS idx_waitlist_user_status
  ON public.reservation_waitlist (user_id, status, created_at DESC);

-- 3. Integrar tipos 'waitlist_available' y 'waitlist_expired' y referencia waitlist_id en public.notificaciones (HU027.12)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'notificaciones'
      AND column_name = 'waitlist_id'
  ) THEN
    ALTER TABLE public.notificaciones
      ADD COLUMN waitlist_id UUID REFERENCES public.reservation_waitlist(id) ON DELETE SET NULL;
  END IF;
END $$;

ALTER TABLE public.notificaciones DROP CONSTRAINT IF EXISTS notificaciones_tipo_check;
ALTER TABLE public.notificaciones DROP CONSTRAINT IF EXISTS notificaciones_tipo_valido;

ALTER TABLE public.notificaciones
  ADD CONSTRAINT notificaciones_tipo_check
  CHECK (
    tipo IN (
      'reservation_created',
      'reservation_confirmed',
      'reservation_cancelled',
      'reservation_reminder',
      'waitlist_available',
      'waitlist_expired',
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

-- Índice único parcial para impedir notificaciones duplicadas por entrada de lista de espera
CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_waitlist_tipo
  ON public.notificaciones (waitlist_id, tipo)
  WHERE waitlist_id IS NOT NULL
    AND tipo IN ('waitlist_available', 'waitlist_expired');

-- 4. Actualizar enforce_activity_log_actor() (HU016) para que SYSTEM_NOTIFIED_WAITLIST_USER
-- conserve user_id = NULL y user_email = 'SISTEMA' (HU027.13)
CREATE OR REPLACE FUNCTION public.enforce_activity_log_actor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
BEGIN
  IF NEW.accion IN (
    'SYSTEM_MARKED_RESERVATION_NO_SHOW',
    'SYSTEM_CREATED_NO_SHOW_RESTRICTION',
    'SYSTEM_NOTIFIED_WAITLIST_USER'
  ) THEN
    NEW.user_id := NULL;
    NEW.user_email := COALESCE(NULLIF(TRIM(NEW.user_email), ''), 'SISTEMA');
    NEW.created_at := COALESCE(NEW.created_at, NOW());
    RETURN NEW;
  END IF;

  IF v_uid IS NOT NULL THEN
    NEW.user_id := v_uid;

    SELECT COALESCE(p.email, p.correo, p.nombre)
    INTO v_email
    FROM public.profiles p
    WHERE p.id = v_uid
    LIMIT 1;

    IF v_email IS NULL OR TRIM(v_email) = '' THEN
      SELECT u.email
      INTO v_email
      FROM auth.users u
      WHERE u.id = v_uid
      LIMIT 1;
    END IF;

    IF v_email IS NOT NULL AND TRIM(v_email) <> '' THEN
      NEW.user_email := v_email;
    END IF;
  END IF;

  NEW.created_at := COALESCE(NEW.created_at, NOW());
  RETURN NEW;
END;
$$;

-- 5. RLS y Trigger de protección en public.reservation_waitlist (HU027.10, HU027.11 y Prueba 20)
ALTER TABLE public.reservation_waitlist ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.reservation_waitlist FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.reservation_waitlist TO authenticated;
REVOKE DELETE ON TABLE public.reservation_waitlist FROM authenticated;

DROP POLICY IF EXISTS "waitlist_select_own" ON public.reservation_waitlist;
CREATE POLICY "waitlist_select_own"
  ON public.reservation_waitlist
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "waitlist_select_admin" ON public.reservation_waitlist;
CREATE POLICY "waitlist_select_admin"
  ON public.reservation_waitlist
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "waitlist_insert_own" ON public.reservation_waitlist;
CREATE POLICY "waitlist_insert_own"
  ON public.reservation_waitlist
  FOR INSERT
  TO authenticated
  WITH CHECK (
    auth.uid() = user_id
    AND status = 'waiting'
    AND notified_at IS NULL
    AND expires_at IS NULL
    AND converted_reservation_id IS NULL
  );

DROP POLICY IF EXISTS "waitlist_update_cancel_own" ON public.reservation_waitlist;
CREATE POLICY "waitlist_update_cancel_own"
  ON public.reservation_waitlist
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (
    auth.uid() = user_id
    AND status = 'cancelled'
  );

-- Trigger de blindaje para impedir que un request directo manipule status, posición (created_at),
-- notified_at, expires_at, user_id o elimine físicamente la entrada
CREATE OR REPLACE FUNCTION public.protect_reservation_waitlist()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    -- Permitir únicamente eliminación en cascada si el usuario o cubículo fue eliminado
    IF NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id)
       OR NOT EXISTS (SELECT 1 FROM public.cubiculos c WHERE c.id = OLD.cubiculo_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'Operación no permitida: las entradas de lista de espera no se eliminan físicamente; deben cancelarse.'
      USING ERRCODE = '42501';
  END IF;

  -- Si la operación proviene de las RPCs internas autorizadas, permitir transición controlada
  IF current_setting('cubibook.waitlist_rpc_active', true) = 'true' THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF auth.uid() IS NULL OR NEW.user_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'No tienes permiso para inscribir a otro usuario en la lista de espera.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.status IS DISTINCT FROM 'waiting'
       OR NEW.notified_at IS NOT NULL
       OR NEW.expires_at IS NOT NULL
       OR NEW.converted_reservation_id IS NOT NULL THEN
      RAISE EXCEPTION 'Operación no permitida: no puedes manipular el estado ni los tiempos de notificación de la lista de espera.'
        USING ERRCODE = '42501';
    END IF;

    NEW.created_at := NOW();
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF auth.uid() IS NULL OR OLD.user_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'No tienes permiso para modificar la lista de espera de otro usuario.'
        USING ERRCODE = '42501';
    END IF;

    -- Fuera de las RPCs internas, un estudiante solo puede pasar su propia entrada de waiting/notified a cancelled
    IF OLD.status NOT IN ('waiting', 'notified')
       OR NEW.status IS DISTINCT FROM 'cancelled'
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
       OR NEW.fecha IS DISTINCT FROM OLD.fecha
       OR NEW.hora_inicio IS DISTINCT FROM OLD.hora_inicio
       OR NEW.hora_fin IS DISTINCT FROM OLD.hora_fin
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.notified_at IS DISTINCT FROM OLD.notified_at
       OR NEW.expires_at IS DISTINCT FROM OLD.expires_at
       OR NEW.converted_reservation_id IS DISTINCT FROM OLD.converted_reservation_id THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante solo puede cancelar su propia entrada activa de lista de espera.'
        USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_reservation_waitlist ON public.reservation_waitlist;
CREATE TRIGGER tr_protect_reservation_waitlist
  BEFORE INSERT OR UPDATE OR DELETE ON public.reservation_waitlist
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reservation_waitlist();

-- 6. Función interna para promover en orden FIFO al siguiente estudiante elegible cuando un horario queda libre (HU027.6, HU027.7, HU027.16)
CREATE OR REPLACE FUNCTION public.promote_next_waitlist_candidate(
  p_cubiculo_id UUID,
  p_fecha DATE,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin TIME DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_claim_minutes INT;
  v_expired_rec RECORD;
  v_candidate RECORD;
  v_expires_at TIMESTAMPTZ;
  v_promoted_id UUID := NULL;
  v_promoted_user_id UUID := NULL;
  v_expired_count INT := 0;
BEGIN
  IF p_cubiculo_id IS NULL OR p_fecha IS NULL THEN
    RETURN jsonb_build_object('promoted', false, 'expired_count', 0);
  END IF;

  -- 1. Bloqueo transaccional por (cubiculo_id, fecha) para serializar liberaciones concurrentes (HU027.16)
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_waitlist_slot::' || p_cubiculo_id::TEXT || '::' || p_fecha::TEXT)
  );

  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;
  v_claim_minutes := COALESCE(v_claim_minutes, 15);

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  -- 2. Expirar primero cualquier entrada 'notified' cuya ventana de 15 minutos ya venció en este cubículo/fecha
  FOR v_expired_rec IN
    SELECT w.id, w.user_id
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'notified'
      AND w.expires_at IS NOT NULL
      AND w.expires_at <= v_now
    FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE public.reservation_waitlist
    SET status = 'expired'
    WHERE id = v_expired_rec.id
      AND status = 'notified';

    v_expired_count := v_expired_count + 1;

    INSERT INTO public.notificaciones (
      user_id,
      waitlist_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_expired_rec.user_id,
      v_expired_rec.id,
      'waitlist_expired',
      'Turno de lista de espera expirado',
      'El tiempo de 15 minutos para reclamar el cubículo en lista de espera ha finalizado.',
      false
    )
    ON CONFLICT (waitlist_id, tipo)
    WHERE waitlist_id IS NOT NULL
      AND tipo IN ('waitlist_available', 'waitlist_expired')
    DO NOTHING;
  END LOOP;

  -- 3. Recorrer candidatos en estado 'waiting' en estricto orden FIFO (created_at ASC, id ASC) con FOR UPDATE SKIP LOCKED
  FOR v_candidate IN
    SELECT
      w.id,
      w.user_id,
      w.cubiculo_id,
      w.fecha,
      w.hora_inicio,
      w.hora_fin
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'waiting'
      AND (p_hora_inicio IS NULL OR p_hora_fin IS NULL OR (w.hora_inicio < p_hora_fin AND w.hora_fin > p_hora_inicio))
      AND ((w.fecha + w.hora_inicio) AT TIME ZONE 'America/El_Salvador') > v_now
    ORDER BY w.created_at ASC, w.id ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    -- A) Verificar que el estudiante no tenga una restricción temporal activa por inasistencias (HU023)
    IF EXISTS (
      SELECT 1
      FROM public.user_reservation_restrictions ur
      WHERE ur.user_id = v_candidate.user_id
        AND ur.starts_at <= v_now
        AND ur.ends_at > v_now
    ) THEN
      CONTINUE;
    END IF;

    -- B) Verificar que el rango horario del candidato esté realmente libre de reservas activas ('pending', 'confirmed')
    IF EXISTS (
      SELECT 1
      FROM public.reservas r
      WHERE r.cubiculo_id = v_candidate.cubiculo_id
        AND r.fecha = v_candidate.fecha
        AND r.estado IN ('pending', 'confirmed')
        AND r.hora_inicio < v_candidate.hora_fin
        AND r.hora_fin > v_candidate.hora_inicio
    ) THEN
      CONTINUE;
    END IF;

    -- C) Verificar que NO exista ya otro estudiante en estado 'notified' vigente para un horario solapado
    IF EXISTS (
      SELECT 1
      FROM public.reservation_waitlist nw
      WHERE nw.cubiculo_id = v_candidate.cubiculo_id
        AND nw.fecha = v_candidate.fecha
        AND nw.status = 'notified'
        AND nw.expires_at > v_now
        AND nw.hora_inicio < v_candidate.hora_fin
        AND nw.hora_fin > v_candidate.hora_inicio
    ) THEN
      CONTINUE;
    END IF;

    -- D) Promover exactamente a este primer candidato elegible: waiting -> notified
    v_expires_at := v_now + make_interval(mins => v_claim_minutes);

    UPDATE public.reservation_waitlist
    SET status = 'notified',
        notified_at = v_now,
        expires_at = v_expires_at
    WHERE id = v_candidate.id
      AND status = 'waiting'
    RETURNING id, user_id INTO v_promoted_id, v_promoted_user_id;

    IF v_promoted_id IS NOT NULL THEN
      -- E) Generar notificación HU009 sin duplicados (HU027.12)
      INSERT INTO public.notificaciones (
        user_id,
        waitlist_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        v_promoted_user_id,
        v_promoted_id,
        'waitlist_available',
        'Un cubículo está disponible',
        'El horario que esperabas acaba de quedar disponible. Tienes 15 minutos para reservarlo.',
        false
      )
      ON CONFLICT (waitlist_id, tipo)
      WHERE waitlist_id IS NOT NULL
        AND tipo IN ('waitlist_available', 'waitlist_expired')
      DO NOTHING;

      -- F) Registrar evento de auditoría HU016: SYSTEM_NOTIFIED_WAITLIST_USER (HU027.13)
      INSERT INTO public.activity_logs (
        user_id,
        user_email,
        accion,
        entidad,
        entidad_id,
        detalles
      )
      VALUES (
        NULL,
        'SISTEMA',
        'SYSTEM_NOTIFIED_WAITLIST_USER',
        'reservation_waitlist',
        v_promoted_id::TEXT,
        jsonb_build_object(
          'description', 'El sistema notificó disponibilidad de turno en lista de espera con ventana de 15 minutos.',
          'waitlist_id', v_promoted_id,
          'notified_user_id', v_promoted_user_id,
          'cubiculo_id', v_candidate.cubiculo_id,
          'fecha', v_candidate.fecha,
          'hora_inicio', SUBSTRING(v_candidate.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(v_candidate.hora_fin::TEXT FROM 1 FOR 5),
          'notified_at', v_now,
          'expires_at', v_expires_at
        )
      );

      EXIT;
    END IF;
  END LOOP;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'promoted', (v_promoted_id IS NOT NULL),
    'promoted_waitlist_id', v_promoted_id,
    'promoted_user_id', v_promoted_user_id,
    'expired_count', v_expired_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM anon;
REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM authenticated;

-- 7. Trigger AFTER UPDATE OF estado en public.reservas para evaluar la lista de espera al cancelarse o liberarse un horario (HU027.6)
CREATE OR REPLACE FUNCTION public.handle_reserva_release_waitlist()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF LOWER(TRIM(COALESCE(OLD.estado, ''))) IN ('pending', 'confirmed')
     AND LOWER(TRIM(COALESCE(NEW.estado, ''))) = 'cancelled' THEN
    BEGIN
      PERFORM public.promote_next_waitlist_candidate(
        NEW.cubiculo_id,
        NEW.fecha,
        NEW.hora_inicio,
        NEW.hora_fin
      );
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'No se pudo procesar la lista de espera tras cancelar reserva %: %', NEW.id, SQLERRM;
    END;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_reservas_release_slot_waitlist ON public.reservas;
CREATE TRIGGER tr_reservas_release_slot_waitlist
  AFTER UPDATE OF estado ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_reserva_release_waitlist();

-- 8. Proceso periódico para expirar turnos vencidos de 15 minutos y notificar al siguiente en la cola (HU027.7)
CREATE OR REPLACE FUNCTION public.process_waitlist_expirations()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_slot RECORD;
  v_res JSONB;
  v_total_expired INT := 0;
  v_total_promoted INT := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: los estudiantes no pueden ejecutar el procesador global de expiraciones.'
      USING ERRCODE = '42501';
  END IF;

  FOR v_slot IN
    SELECT DISTINCT
      w.cubiculo_id,
      w.fecha,
      w.hora_inicio,
      w.hora_fin
    FROM public.reservation_waitlist w
    WHERE w.status = 'notified'
      AND w.expires_at IS NOT NULL
      AND w.expires_at <= v_now
  LOOP
    v_res := public.promote_next_waitlist_candidate(
      v_slot.cubiculo_id,
      v_slot.fecha,
      v_slot.hora_inicio,
      v_slot.hora_fin
    );
    v_total_expired := v_total_expired + COALESCE((v_res->>'expired_count')::INT, 0);
    IF COALESCE((v_res->>'promoted')::BOOLEAN, false) THEN
      v_total_promoted := v_total_promoted + 1;
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'evaluated_at', v_now,
    'expired_count', v_total_expired,
    'promoted_count', v_total_promoted
  );
END;
$$;

REVOKE ALL ON FUNCTION public.process_waitlist_expirations() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.process_waitlist_expirations() FROM anon;
GRANT EXECUTE ON FUNCTION public.process_waitlist_expirations() TO authenticated;

-- 9. RPC segura para que un estudiante se una a la lista de espera (HU027.2, HU027.4, HU027.5, HU027.13)
CREATE OR REPLACE FUNCTION public.join_reservation_waitlist(
  p_cubiculo_id UUID,
  p_fecha DATE,
  p_hora_inicio TIME,
  p_hora_fin TIME,
  p_cantidad_estudiantes INT DEFAULT 3,
  p_motivo TEXT DEFAULT 'Sesión desde lista de espera'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_min_dur INT;
  v_max_dur INT;
  v_min_adv_mins INT;
  v_max_adv_days INT;
  v_duration INTERVAL;
  v_start_at TIMESTAMPTZ;
  v_new_id UUID;
  v_created_at TIMESTAMPTZ;
  v_position INT := 1;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para unirte a la lista de espera.'
      USING ERRCODE = '42501';
  END IF;

  IF p_cubiculo_id IS NULL OR p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL THEN
    RAISE EXCEPTION 'invalid_parameters: Debes indicar cubículo, fecha, hora de inicio y hora de fin.'
      USING ERRCODE = '23514';
  END IF;

  -- 1. Verificar que el estudiante no tenga una restricción temporal activa por inasistencias (HU023)
  IF EXISTS (
    SELECT 1
    FROM public.user_reservation_restrictions ur
    WHERE ur.user_id = v_uid
      AND ur.starts_at <= v_now
      AND ur.ends_at > v_now
  ) THEN
    RAISE EXCEPTION 'user_temporarily_restricted: Tu cuenta tiene una restricción temporal para realizar nuevas reservas o unirte a listas de espera debido a inasistencias recientes.'
      USING ERRCODE = '42501',
            DETAIL = 'user_temporarily_restricted';
  END IF;

  -- 2. Validar duración según política HU025 (30 min a 120 min, hora_inicio < hora_fin)
  IF p_hora_fin <= p_hora_inicio THEN
    RAISE EXCEPTION 'reservation_invalid_time_range: La hora de finalización debe ser posterior a la hora de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_invalid_time_range';
  END IF;

  SELECT min_duration_minutes, max_duration_minutes
  INTO v_min_dur, v_max_dur
  FROM public.get_reservation_duration_policy_config()
  LIMIT 1;
  v_min_dur := COALESCE(v_min_dur, 30);
  v_max_dur := COALESCE(v_max_dur, 120);

  v_duration := (p_hora_fin - p_hora_inicio);
  IF v_duration < make_interval(mins => v_min_dur) THEN
    RAISE EXCEPTION 'reservation_duration_too_short: La duración mínima de una reserva es de 30 minutos.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_duration_too_short';
  END IF;

  IF v_duration > make_interval(mins => v_max_dur) THEN
    RAISE EXCEPTION 'reservation_duration_too_long: La duración máxima de una reserva es de 2 horas.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_duration_too_long';
  END IF;

  -- 3. Validar anticipación según política HU026 (30 min a 30 días en America/El_Salvador)
  SELECT min_advance_minutes, max_advance_days
  INTO v_min_adv_mins, v_max_adv_days
  FROM public.get_reservation_advance_policy_config()
  LIMIT 1;
  v_min_adv_mins := COALESCE(v_min_adv_mins, 30);
  v_max_adv_days := COALESCE(v_max_adv_days, 30);

  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');

  IF v_start_at < v_now THEN
    RAISE EXCEPTION 'reservation_start_in_past: No puedes unirte a una lista de espera en una fecha u hora pasada.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_start_in_past';
  END IF;

  IF v_start_at < (v_now + make_interval(mins => v_min_adv_mins)) THEN
    RAISE EXCEPTION 'reservation_too_soon: La reserva debe realizarse con al menos 30 minutos de anticipación.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_too_soon';
  END IF;

  IF v_start_at > (v_now + make_interval(days => v_max_adv_days)) THEN
    RAISE EXCEPTION 'reservation_too_far_in_advance: Solo puedes reservar con un máximo de 30 días de anticipación.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_too_far_in_advance';
  END IF;

  -- 4. Verificar que realmente exista conflicto de disponibilidad con una reserva activa (HU027.2, Prueba 2)
  IF NOT EXISTS (
    SELECT 1
    FROM public.reservas r
    WHERE r.cubiculo_id = p_cubiculo_id
      AND r.fecha = p_fecha
      AND r.estado IN ('pending', 'confirmed')
      AND r.hora_inicio < p_hora_fin
      AND r.hora_fin > p_hora_inicio
  ) THEN
    RAISE EXCEPTION 'slot_is_available: Este horario se encuentra disponible. Puedes reservarlo directamente sin unirte a la lista de espera.'
      USING ERRCODE = '23514',
            DETAIL = 'slot_is_available';
  END IF;

  -- 5. Verificar que el estudiante no esté ya inscrito activamente en el mismo slot (HU027.4, Prueba 3)
  IF EXISTS (
    SELECT 1
    FROM public.reservation_waitlist w
    WHERE w.user_id = v_uid
      AND w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.hora_inicio = p_hora_inicio
      AND w.hora_fin = p_hora_fin
      AND w.status IN ('waiting', 'notified')
  ) THEN
    RAISE EXCEPTION 'waitlist_duplicate_entry: Ya estás en la lista de espera para este cubículo y horario.'
      USING ERRCODE = '23505',
            DETAIL = 'waitlist_duplicate_entry';
  END IF;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  INSERT INTO public.reservation_waitlist (
    user_id,
    cubiculo_id,
    fecha,
    hora_inicio,
    hora_fin,
    cantidad_estudiantes,
    motivo,
    status
  )
  VALUES (
    v_uid,
    p_cubiculo_id,
    p_fecha,
    p_hora_inicio,
    p_hora_fin,
    GREATEST(3, LEAST(10, COALESCE(p_cantidad_estudiantes, 3))),
    COALESCE(NULLIF(TRIM(p_motivo), ''), 'Sesión desde lista de espera'),
    'waiting'
  )
  RETURNING id, created_at INTO v_new_id, v_created_at;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  -- 6. Calcular posición FIFO actual dentro de la cola del horario
  SELECT COUNT(*)::INT
  INTO v_position
  FROM public.reservation_waitlist w
  WHERE w.cubiculo_id = p_cubiculo_id
    AND w.fecha = p_fecha
    AND w.hora_inicio = p_hora_inicio
    AND w.hora_fin = p_hora_fin
    AND w.status IN ('waiting', 'notified')
    AND (w.created_at < v_created_at OR (w.created_at = v_created_at AND w.id <= v_new_id));

  -- 7. Registrar evento de auditoría HU016: USER_JOINED_WAITLIST (HU027.13)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'USER_JOINED_WAITLIST',
    'reservation_waitlist',
    v_new_id::TEXT,
    jsonb_build_object(
      'description', 'El estudiante se unió a la lista de espera.',
      'waitlist_id', v_new_id,
      'cubiculo_id', p_cubiculo_id,
      'fecha', p_fecha,
      'hora_inicio', SUBSTRING(p_hora_inicio::TEXT FROM 1 FOR 5),
      'hora_fin', SUBSTRING(p_hora_fin::TEXT FROM 1 FOR 5),
      'position', v_position
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'id', v_new_id,
    'user_id', v_uid,
    'cubiculo_id', p_cubiculo_id,
    'fecha', p_fecha,
    'hora_inicio', SUBSTRING(p_hora_inicio::TEXT FROM 1 FOR 5),
    'hora_fin', SUBSTRING(p_hora_fin::TEXT FROM 1 FOR 5),
    'status', 'waiting',
    'position', v_position,
    'created_at', v_created_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.join_reservation_waitlist(UUID, DATE, TIME, TIME, INT, TEXT) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.join_reservation_waitlist(UUID, DATE, TIME, TIME, INT, TEXT) FROM anon;
GRANT EXECUTE ON FUNCTION public.join_reservation_waitlist(UUID, DATE, TIME, TIME, INT, TEXT) TO authenticated;

-- 10. RPC segura para que el estudiante cancele su propia entrada en lista de espera sin DELETE físico (HU027.10)
CREATE OR REPLACE FUNCTION public.cancel_my_waitlist_entry(
  p_waitlist_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_entry RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión.'
      USING ERRCODE = '42501';
  END IF;

  SELECT *
  INTO v_entry
  FROM public.reservation_waitlist w
  WHERE w.id = p_waitlist_id
  FOR UPDATE;

  IF NOT FOUND OR v_entry.id IS NULL THEN
    RAISE EXCEPTION 'waitlist_not_found: No se encontró la entrada en la lista de espera.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_entry.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'waitlist_forbidden_owner: No tienes permiso para cancelar la entrada de otro estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'waitlist_forbidden_owner';
  END IF;

  IF v_entry.status NOT IN ('waiting', 'notified') THEN
    RAISE EXCEPTION 'waitlist_invalid_status: Solo puedes cancelar entradas en estado waiting o notified.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_invalid_status';
  END IF;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  UPDATE public.reservation_waitlist
  SET status = 'cancelled'
  WHERE id = v_entry.id;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  -- Registrar evento de auditoría HU016: USER_CANCELLED_WAITLIST (HU027.13)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'USER_CANCELLED_WAITLIST',
    'reservation_waitlist',
    v_entry.id::TEXT,
    jsonb_build_object(
      'description', 'El estudiante canceló su entrada en la lista de espera.',
      'waitlist_id', v_entry.id,
      'previous_status', v_entry.status,
      'cubiculo_id', v_entry.cubiculo_id,
      'fecha', v_entry.fecha
    )
  );

  -- Si tenía turno activo ('notified'), promover inmediatamente al siguiente en la cola FIFO
  IF v_entry.status = 'notified' THEN
    PERFORM public.promote_next_waitlist_candidate(
      v_entry.cubiculo_id,
      v_entry.fecha,
      v_entry.hora_inicio,
      v_entry.hora_fin
    );
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'id', v_entry.id,
    'status', 'cancelled'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_my_waitlist_entry(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.cancel_my_waitlist_entry(UUID) FROM anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_waitlist_entry(UUID) TO authenticated;

-- 11. RPC segura para reclamar el cupo notificado y convertirlo en reserva real (HU027.8, HU027.9)
-- Pasa por todos los triggers normales de public.reservas (HU023, HU024, HU025, HU026, Capacidad, HU012, HU019).
CREATE OR REPLACE FUNCTION public.claim_waitlist_slot(
  p_waitlist_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_entry RECORD;
  v_new_reserva RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para reclamar tu turno.'
      USING ERRCODE = '42501';
  END IF;

  SELECT *
  INTO v_entry
  FROM public.reservation_waitlist w
  WHERE w.id = p_waitlist_id
  FOR UPDATE;

  IF NOT FOUND OR v_entry.id IS NULL THEN
    RAISE EXCEPTION 'waitlist_not_found: No se encontró la entrada en la lista de espera.'
      USING ERRCODE = 'P0002',
            DETAIL = 'waitlist_not_found';
  END IF;

  -- 1. Comprobar que auth.uid() corresponde al propietario (Prueba 12)
  IF v_entry.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'waitlist_forbidden_owner: No tienes permiso para reclamar la entrada de otro estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'waitlist_forbidden_owner';
  END IF;

  -- 2. Si estaba en 'notified' pero ya expiró su ventana de 15 minutos:
  --    a) activar contexto interno autorizado (cubibook.waitlist_rpc_active = true);
  --    b) actualizar explícitamente ESTA MISMA fila ya bloqueada por FOR UPDATE a status = 'expired';
  --    c) restaurar contexto interno;
  --    d) crear notificación 'waitlist_expired' de forma idempotente;
  --    e) llamar a promote_next_waitlist_candidate(...) para promover exactamente al siguiente candidato;
  --    f) devolver success = false, code = 'waitlist_claim_expired' (Pruebas 10 y 11)
  IF v_entry.status = 'notified' AND v_entry.expires_at IS NOT NULL AND v_entry.expires_at <= v_now THEN
    PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

    UPDATE public.reservation_waitlist
    SET status = 'expired'
    WHERE id = v_entry.id
      AND status = 'notified';

    PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

    INSERT INTO public.notificaciones (
      user_id,
      waitlist_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_entry.user_id,
      v_entry.id,
      'waitlist_expired',
      'Turno de lista de espera expirado',
      'El tiempo de 15 minutos para reclamar el cubículo en lista de espera ha finalizado.',
      false
    )
    ON CONFLICT (waitlist_id, tipo)
    WHERE waitlist_id IS NOT NULL
      AND tipo IN ('waitlist_available', 'waitlist_expired')
    DO NOTHING;

    PERFORM public.promote_next_waitlist_candidate(
      v_entry.cubiculo_id,
      v_entry.fecha,
      v_entry.hora_inicio,
      v_entry.hora_fin
    );

    RETURN jsonb_build_object(
      'success', false,
      'code', 'waitlist_claim_expired',
      'message', 'Tu turno de 15 minutos en la lista de espera ha expirado.'
    );
  END IF;

  -- 3. Comprobar que status = 'notified'
  IF v_entry.status <> 'notified' THEN
    RAISE EXCEPTION 'waitlist_not_notified: Esta entrada aún no tiene un turno habilitado para reclamar.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_not_notified';
  END IF;

  -- 4. Crear la reserva real en public.reservas sin ningún bypass:
  --    Se disparan automáticamente en orden:
  --    tr_a_check_user_reservation_restriction (HU023)
  --    tr_b_check_user_active_reservation_limit (HU024)
  --    tr_c_check_reservation_duration (HU025)
  --    tr_d_check_reservation_advance (HU026)
  --    tr_check_reserva_capacity
  --    tr_check_reserva_overlap (HU012)
  --    tr_handle_reserva_codigo_validacion (HU019)
  INSERT INTO public.reservas (
    user_id,
    cubiculo_id,
    fecha,
    hora_inicio,
    hora_fin,
    cantidad_estudiantes,
    motivo,
    estado
  )
  VALUES (
    v_uid,
    v_entry.cubiculo_id,
    v_entry.fecha,
    v_entry.hora_inicio,
    v_entry.hora_fin,
    COALESCE(v_entry.cantidad_estudiantes, 3),
    COALESCE(v_entry.motivo, 'Sesión desde lista de espera'),
    'pending'
  )
  RETURNING * INTO v_new_reserva;

  -- 5. Marcar la entrada de lista de espera como 'converted' (Prueba 18)
  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  UPDATE public.reservation_waitlist
  SET status = 'converted',
      converted_reservation_id = v_new_reserva.id
  WHERE id = v_entry.id;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  -- 6. Registrar evento de auditoría HU016: USER_CONVERTED_WAITLIST_TO_RESERVATION (HU027.13)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'USER_CONVERTED_WAITLIST_TO_RESERVATION',
    'reservation_waitlist',
    v_entry.id::TEXT,
    jsonb_build_object(
      'description', 'El estudiante reclamó su turno de lista de espera y lo convirtió en reserva.',
      'waitlist_id', v_entry.id,
      'reservation_id', v_new_reserva.id,
      'cubiculo_id', v_entry.cubiculo_id,
      'fecha', v_entry.fecha,
      'hora_inicio', SUBSTRING(v_entry.hora_inicio::TEXT FROM 1 FOR 5),
      'hora_fin', SUBSTRING(v_entry.hora_fin::TEXT FROM 1 FOR 5)
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'waitlist_id', v_entry.id,
    'status', 'converted',
    'reservation', jsonb_build_object(
      'id', v_new_reserva.id,
      'user_id', v_new_reserva.user_id,
      'cubiculo_id', v_new_reserva.cubiculo_id,
      'fecha', v_new_reserva.fecha,
      'hora_inicio', SUBSTRING(v_new_reserva.hora_inicio::TEXT FROM 1 FOR 5),
      'hora_fin', SUBSTRING(v_new_reserva.hora_fin::TEXT FROM 1 FOR 5),
      'estado', v_new_reserva.estado,
      'codigo_validacion', v_new_reserva.codigo_validacion
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_waitlist_slot(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.claim_waitlist_slot(UUID) FROM anon;
GRANT EXECUTE ON FUNCTION public.claim_waitlist_slot(UUID) TO authenticated;

-- 12. RPC segura para consultar las entradas de lista de espera del estudiante autenticado con posición FIFO (HU027.14)
CREATE OR REPLACE FUNCTION public.get_my_waitlist_entries()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_items JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', sub.id,
        'user_id', sub.user_id,
        'cubiculo_id', sub.cubiculo_id,
        'cubiculo_nombre', sub.cubiculo_nombre,
        'cubiculo_codigo', sub.cubiculo_codigo,
        'cubiculo_ubicacion', sub.cubiculo_ubicacion,
        'fecha', sub.fecha,
        'hora_inicio', SUBSTRING(sub.hora_inicio::TEXT FROM 1 FOR 5),
        'hora_fin', SUBSTRING(sub.hora_fin::TEXT FROM 1 FOR 5),
        'cantidad_estudiantes', sub.cantidad_estudiantes,
        'motivo', sub.motivo,
        'status', sub.status,
        'created_at', sub.created_at,
        'notified_at', sub.notified_at,
        'expires_at', sub.expires_at,
        'converted_reservation_id', sub.converted_reservation_id,
        'position', sub.fifo_position
      )
      ORDER BY sub.created_at ASC
    ),
    '[]'::jsonb
  )
  INTO v_items
  FROM (
    SELECT
      w.*,
      c.nombre AS cubiculo_nombre,
      c.codigo AS cubiculo_codigo,
      c.ubicacion AS cubiculo_ubicacion,
      CASE
        WHEN w.status IN ('waiting', 'notified') THEN (
          SELECT COUNT(*)::INT
          FROM public.reservation_waitlist q
          WHERE q.cubiculo_id = w.cubiculo_id
            AND q.fecha = w.fecha
            AND q.hora_inicio = w.hora_inicio
            AND q.hora_fin = w.hora_fin
            AND q.status IN ('waiting', 'notified')
            AND (q.created_at < w.created_at OR (q.created_at = w.created_at AND q.id <= w.id))
        )
        ELSE NULL
      END AS fifo_position
    FROM public.reservation_waitlist w
    LEFT JOIN public.cubiculos c ON c.id = w.cubiculo_id
    WHERE w.user_id = v_uid
      AND w.status IN ('waiting', 'notified')
  ) sub;

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_waitlist_entries() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_waitlist_entries() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_my_waitlist_entries() TO authenticated;

-- 13. Programar tarea periódica en pg_cron cada 5 minutos para expirar turnos de 15 min y promover al siguiente
DO $$
DECLARE
  v_job_id BIGINT;
BEGIN
  IF EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron') THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;

    FOR v_job_id IN
      SELECT jobid
      FROM cron.job
      WHERE jobname = 'cubibook_process_waitlist_expirations'
    LOOP
      PERFORM cron.unschedule(v_job_id);
    END LOOP;

    PERFORM cron.schedule(
      'cubibook_process_waitlist_expirations',
      '*/5 * * * *',
      $cron$SELECT public.process_waitlist_expirations();$cron$
    );
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';

COMMIT;
