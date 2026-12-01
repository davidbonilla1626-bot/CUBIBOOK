-- ==============================================================================
-- CUBIBOOK - HU023: BLOQUEO TEMPORAL POR INASISTENCIAS (NO-SHOWS)
-- Restringe temporalmente la creación de NUEVAS reservas a los estudiantes que
-- acumulen 3 o más inasistencias (no_show_at IS NOT NULL) en los últimos 30 días,
-- aplicando un bloqueo automático de 7 días.
--
-- Reglas de arquitectura, seguridad, concurrencia y auditoría (HU016):
-- 1. Tabla dedicada public.user_reservation_restrictions (no ensucia public.profiles
--    con booleanos estáticos y deriva la vigencia por tiempo: starts_at <= NOW() AND ends_at > NOW()).
-- 2. Regla centralizada en public.get_no_show_policy_config():
--    - threshold = 3 No-Shows
--    - window_days = 30 días
--    - block_days = 7 días
--    (Preparada para ser reemplazada por tabla de configuración en HU040).
-- 3. Concurrencia y prevención de duplicados sin usar NOW() en índice parcial:
--    - Bloqueo transaccional pg_advisory_xact_lock por user_id.
--    - Exclusion Constraint GiST (user_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
--      WHERE (reason = 'no_show_policy'), que impide físicamente dos bloqueos superpuestos.
-- 4. Integración con HU022: public.process_reservation_no_shows() invoca
--    internamente public.evaluate_no_show_restriction_for_user(user_id) tras marcar un No-Show.
-- 5. Protección en Backend: el trigger BEFORE INSERT tr_a_check_user_reservation_restriction
--    en public.reservas rechaza cualquier intento de crear nuevas reservas mientras exista
--    una restricción activa, sin cancelar ni tocar reservas futuras ya existentes.
-- 6. Auditoría (HU016): registra exactamente un evento SYSTEM_CREATED_NO_SHOW_RESTRICTION
--    con user_id = NULL y user_email = 'SISTEMA'.
-- ==============================================================================

BEGIN;

-- 1. Extensión btree_gist (ya utilizada en HU012) para Exclusion Constraint de rangos temporales
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 2. Función centralizada con los parámetros de la política de No-Show (Punto 31 - Preparada para HU040)
CREATE OR REPLACE FUNCTION public.get_no_show_policy_config()
RETURNS TABLE (
  threshold INT,
  window_days INT,
  block_days INT
)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT 3 AS threshold, 30 AS window_days, 7 AS block_days;
$$;

REVOKE ALL ON FUNCTION public.get_no_show_policy_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_no_show_policy_config() FROM anon;
REVOKE ALL ON FUNCTION public.get_no_show_policy_config() FROM authenticated;

-- 3. Tabla de restricciones temporales de reserva: public.user_reservation_restrictions
CREATE TABLE IF NOT EXISTS public.user_reservation_restrictions (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reason TEXT NOT NULL DEFAULT 'no_show_policy',
  source TEXT NOT NULL DEFAULT 'no_show_policy',
  no_show_count INT NOT NULL DEFAULT 3 CHECK (no_show_count >= 1),
  starts_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ends_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT user_reservation_restrictions_time_order_check CHECK (ends_at > starts_at)
);

CREATE INDEX IF NOT EXISTS idx_user_reservation_restrictions_user_ends
  ON public.user_reservation_restrictions (user_id, ends_at DESC);

-- Exclusion Constraint GiST: impide físicamente que existan dos restricciones 'no_show_policy'
-- con rangos [starts_at, ends_at) superpuestos para el mismo estudiante (Puntos 19, 20, 27 y 28)
ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_restrictions_no_overlapping_no_show_excl;

ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_restrictions_no_overlapping_no_show_excl
  EXCLUDE USING gist (
    user_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
  )
  WHERE (reason = 'no_show_policy');

-- 4. RLS e Inmutabilidad de public.user_reservation_restrictions (Puntos 16 y 17)
ALTER TABLE public.user_reservation_restrictions ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_reservation_restrictions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.user_reservation_restrictions TO authenticated;

DROP POLICY IF EXISTS "user_restrictions_select_own" ON public.user_reservation_restrictions;
CREATE POLICY "user_restrictions_select_own"
  ON public.user_reservation_restrictions
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_restrictions_select_admin" ON public.user_reservation_restrictions;
CREATE POLICY "user_restrictions_select_admin"
  ON public.user_reservation_restrictions
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Trigger de protección para impedir INSERT, UPDATE o DELETE manuales fuera del motor interno
CREATE OR REPLACE FUNCTION public.protect_user_reservation_restrictions()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF current_setting('cubibook.restriction_rpc_active', true) IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION 'Operación no permitida: las restricciones por inasistencia solo pueden ser creadas automáticamente por el sistema.'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    RAISE EXCEPTION 'Operación no permitida: los registros de restricciones temporales son inmutables.'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'DELETE' THEN
    -- Permitir únicamente eliminación en cascada cuando el usuario ya no existe en auth.users
    IF NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'Operación no permitida: los registros históricos de restricciones no pueden eliminarse.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_user_reservation_restrictions ON public.user_reservation_restrictions;
CREATE TRIGGER tr_protect_user_reservation_restrictions
  BEFORE INSERT OR UPDATE OR DELETE ON public.user_reservation_restrictions
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_user_reservation_restrictions();

-- 5. Asegurar en enforce_activity_log_actor() (HU016) que SYSTEM_CREATED_NO_SHOW_RESTRICTION
-- conserve user_id = NULL y user_email = 'SISTEMA'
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
  IF NEW.accion IN ('SYSTEM_MARKED_RESERVATION_NO_SHOW', 'SYSTEM_CREATED_NO_SHOW_RESTRICTION') THEN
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

-- 6. Función interna segura: public.evaluate_no_show_restriction_for_user(p_user_id UUID)
-- No expuesta a estudiantes (REVOKE ALL FROM PUBLIC, anon, authenticated).
-- Evalúa si el estudiante alcanzó el umbral de No-Shows (3) en los últimos 30 días
-- y, si no tiene ya una restricción activa, crea una restricción de 7 días y su log HU016.
CREATE OR REPLACE FUNCTION public.evaluate_no_show_restriction_for_user(
  p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_threshold INT;
  v_window_days INT;
  v_block_days INT;
  v_no_show_count INT := 0;
  v_existing RECORD;
  v_starts_at TIMESTAMPTZ;
  v_ends_at TIMESTAMPTZ;
  v_new_id UUID;
  v_ends_sv TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  -- Defensa en profundidad: rechazar cualquier intento de invocación por un estudiante autenticado
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: los estudiantes no pueden evaluar ni aplicar restricciones.'
      USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL THEN
    RETURN jsonb_build_object('restricted', false, 'created_new', false);
  END IF;

  -- 1. Bloqueo transaccional por usuario para serializar evaluaciones concurrentes (Punto 27)
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_no_show_restriction::' || p_user_id::TEXT)
  );

  -- 2. Obtener configuración centralizada (3 No-Shows, 30 días, 7 días de bloqueo)
  SELECT threshold, window_days, block_days
  INTO v_threshold, v_window_days, v_block_days
  FROM public.get_no_show_policy_config()
  LIMIT 1;

  -- 3. Comprobar si el estudiante ya posee una restricción activa en este momento (Puntos 19 y 20)
  SELECT id, starts_at, ends_at, no_show_count
  INTO v_existing
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = p_user_id
    AND r.reason = 'no_show_policy'
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF FOUND AND v_existing.id IS NOT NULL THEN
    -- Ya tiene un bloqueo vigente: no crear otro ni extender el actual
    RETURN jsonb_build_object(
      'restricted', true,
      'created_new', false,
      'restriction_id', v_existing.id,
      'starts_at', v_existing.starts_at,
      'ends_at', v_existing.ends_at,
      'no_show_count', v_existing.no_show_count
    );
  END IF;

  -- 4. Contar únicamente reservas con no_show_at IS NOT NULL dentro de los últimos 30 días (Punto 8)
  SELECT COUNT(*)::INT
  INTO v_no_show_count
  FROM public.reservas r
  WHERE r.user_id = p_user_id
    AND r.no_show_at IS NOT NULL
    AND r.no_show_at >= (v_now - make_interval(days => v_window_days))
    AND r.no_show_at <= v_now;

  IF v_no_show_count < v_threshold THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'created_new', false,
      'no_show_count', v_no_show_count
    );
  END IF;

  -- 5. Alcanzó el umbral (>= 3 No-Shows en 30 días) y no tiene bloqueo activo -> Crear restricción de 7 días
  v_starts_at := v_now;
  v_ends_at := v_now + make_interval(days => v_block_days);

  PERFORM set_config('cubibook.restriction_rpc_active', 'true', true);

  INSERT INTO public.user_reservation_restrictions (
    user_id,
    reason,
    source,
    no_show_count,
    starts_at,
    ends_at
  )
  VALUES (
    p_user_id,
    'no_show_policy',
    'no_show_policy',
    v_no_show_count,
    v_starts_at,
    v_ends_at
  )
  RETURNING id INTO v_new_id;

  PERFORM set_config('cubibook.restriction_rpc_active', 'false', true);

  -- 6. Registrar evento de auditoría HU016: SYSTEM_CREATED_NO_SHOW_RESTRICTION (Punto 18)
  v_ends_sv := TO_CHAR(v_ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI');
  v_desc := 'Se aplicó restricción temporal de reservas hasta el ' || v_ends_sv ||
            ' por acumular ' || v_no_show_count || ' inasistencias (No-Shows) en los últimos ' || v_window_days || ' días.';

  v_details := jsonb_build_object(
    'description', v_desc,
    'user_id', p_user_id,
    'no_show_count', v_no_show_count,
    'starts_at', v_starts_at,
    'ends_at', v_ends_at,
    'reason', 'no_show_policy',
    'source', 'no_show_policy'
  );

  INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
  VALUES (NULL, 'SISTEMA', 'SYSTEM_CREATED_NO_SHOW_RESTRICTION', 'user_reservation_restrictions', v_new_id::TEXT, v_details);

  RETURN jsonb_build_object(
    'restricted', true,
    'created_new', true,
    'restriction_id', v_new_id,
    'starts_at', v_starts_at,
    'ends_at', v_ends_at,
    'no_show_count', v_no_show_count
  );
END;
$$;

-- No conceder EXECUTE a roles de cliente sobre la función interna que recibe p_user_id (Punto 32)
REVOKE ALL ON FUNCTION public.evaluate_no_show_restriction_for_user(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.evaluate_no_show_restriction_for_user(UUID) FROM anon;
REVOKE ALL ON FUNCTION public.evaluate_no_show_restriction_for_user(UUID) FROM authenticated;

-- 7. Integrar evaluación de restricción en public.process_reservation_no_shows() (Puntos 33 y 34)
CREATE OR REPLACE FUNCTION public.process_reservation_no_shows()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_today_sv DATE := (v_now AT TIME ZONE 'America/El_Salvador')::DATE;
  v_rec RECORD;
  v_processed_count INT := 0;
  v_restrictions_created INT := 0;
  v_updated_id UUID;
  v_updated_user_id UUID;
  v_eval_res JSONB;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: los estudiantes no pueden ejecutar el procesamiento de inasistencias.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('cubibook.attendance_rpc_active', 'true', true);

  FOR v_rec IN
    SELECT
      r.id
    FROM public.reservas r
    WHERE LOWER(TRIM(COALESCE(r.estado, ''))) = 'confirmed'
      AND r.checked_in_at IS NULL
      AND r.checked_out_at IS NULL
      AND r.no_show_at IS NULL
      AND r.fecha >= DATE '2026-11-23'
      AND r.fecha <= v_today_sv
      AND v_now >= ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador')
    ORDER BY r.fecha ASC, r.hora_fin ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    v_updated_id := NULL;
    v_updated_user_id := NULL;

    UPDATE public.reservas
    SET no_show_at = v_now,
        updated_at = v_now
    WHERE id = v_rec.id
      AND LOWER(TRIM(COALESCE(estado, ''))) = 'confirmed'
      AND checked_in_at IS NULL
      AND checked_out_at IS NULL
      AND no_show_at IS NULL
    RETURNING id, user_id INTO v_updated_id, v_updated_user_id;

    IF v_updated_id IS NOT NULL THEN
      v_processed_count := v_processed_count + 1;

      -- HU023 Punto 33: Evaluar inmediatamente si el estudiante alcanzó el umbral de bloqueo temporal
      IF v_updated_user_id IS NOT NULL THEN
        v_eval_res := public.evaluate_no_show_restriction_for_user(v_updated_user_id);
        IF COALESCE((v_eval_res->>'created_new')::BOOLEAN, false) THEN
          v_restrictions_created := v_restrictions_created + 1;
        END IF;
      END IF;
    END IF;
  END LOOP;

  PERFORM set_config('cubibook.attendance_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'success', true,
    'evaluated_at', v_now,
    'timezone', 'America/El_Salvador',
    'processed_count', v_processed_count,
    'restrictions_created', v_restrictions_created
  );
END;
$$;

REVOKE ALL ON FUNCTION public.process_reservation_no_shows() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.process_reservation_no_shows() FROM anon;
GRANT EXECUTE ON FUNCTION public.process_reservation_no_shows() TO authenticated;

-- 8. Trigger BEFORE INSERT en public.reservas para bloquear nuevas reservas de estudiantes restringidos (Puntos 11, 12, 13, 14 y 15)
-- Se nombra tr_a_check_user_reservation_restriction para ejecutarse en primer lugar antes de solapamientos (HU012).
CREATE OR REPLACE FUNCTION public.check_user_reservation_restriction_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_restr RECORD;
  v_ends_sv TEXT;
BEGIN
  IF NEW.user_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT id, starts_at, ends_at, reason, no_show_count
  INTO v_restr
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = NEW.user_id
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF FOUND AND v_restr.id IS NOT NULL THEN
    v_ends_sv := TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI');
    RAISE EXCEPTION 'user_temporarily_restricted: Tu cuenta tiene una restricción temporal para realizar nuevas reservas debido a inasistencias recientes. Podrás volver a reservar a partir del %.', v_ends_sv
      USING ERRCODE = '42501',
            DETAIL = 'user_temporarily_restricted';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_a_check_user_reservation_restriction ON public.reservas;
CREATE TRIGGER tr_a_check_user_reservation_restriction
  BEFORE INSERT ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_user_reservation_restriction_before_insert();

-- 9. RPC segura para que el estudiante consulte su propio estado de restricción usando auth.uid() (Punto 21)
CREATE OR REPLACE FUNCTION public.get_my_reservation_restriction()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_restr RECORD;
  v_remaining_days INT;
BEGIN
  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'reason', NULL,
      'starts_at', NULL,
      'ends_at', NULL,
      'remaining_days', 0
    );
  END IF;

  SELECT
    r.id,
    r.reason,
    r.source,
    r.no_show_count,
    r.starts_at,
    r.ends_at
  INTO v_restr
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = v_uid
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF NOT FOUND OR v_restr.id IS NULL THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'reason', NULL,
      'starts_at', NULL,
      'ends_at', NULL,
      'remaining_days', 0
    );
  END IF;

  v_remaining_days := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_restr.ends_at - v_now)) / 86400.0)::INT);

  RETURN jsonb_build_object(
    'restricted', true,
    'id', v_restr.id,
    'reason', v_restr.reason,
    'source', v_restr.source,
    'no_show_count', v_restr.no_show_count,
    'starts_at', v_restr.starts_at,
    'ends_at', v_restr.ends_at,
    'ends_at_sv', TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI'),
    'ends_date_sv', TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY'),
    'remaining_days', v_remaining_days
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_reservation_restriction() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_reservation_restriction() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_my_reservation_restriction() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
