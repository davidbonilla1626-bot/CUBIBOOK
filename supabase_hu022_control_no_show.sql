-- ==============================================================================
-- CUBIBOOK - HU022: CONTROL AUTOMÁTICO DE NO-SHOW (INASISTENCIAS)
-- Identifica automáticamente las reservas confirmadas cuyo horario ya finalizó
-- en zona horaria America/El_Salvador y en las cuales el estudiante nunca realizó
-- check-in (checked_in_at IS NULL), sin modificar los valores de reservas.estado.
--
-- Columna agregada a public.reservas:
-- - no_show_at TIMESTAMPTZ NULL
--
-- Reglas de negocio, seguridad, concurrencia y auditoría (HU016):
-- 1. No se agrega 'no_show' a reservas.estado (se mantienen pending, confirmed,
--    cancelled, completed).
-- 2. Regla exacta de elegibilidad en America/El_Salvador:
--    estado = 'confirmed'
--    AND checked_in_at IS NULL
--    AND checked_out_at IS NULL
--    AND no_show_at IS NULL
--    AND NOW() >= ((fecha + hora_fin) AT TIME ZONE 'America/El_Salvador')
-- 3. Concurrencia e idempotencia: public.process_reservation_no_shows() utiliza
--    FOR UPDATE SKIP LOCKED y UPDATE condicional (WHERE no_show_at IS NULL AND checked_in_at IS NULL).
-- 4. Integridad temporal: no acepta p_now ni parámetros de fecha/hora desde cliente;
--    usa exclusivamente NOW() del servidor.
-- 5. Seguridad: ni estudiantes ni administradores pueden modificar no_show_at
--    directamente desde el cliente. Un estudiante tampoco puede invocar
--    process_reservation_no_shows() (42501).
-- 6. Auditoría (HU016): genera exactamente un evento SYSTEM_MARKED_RESERVATION_NO_SHOW
--    por reserva marcada, con user_id = NULL (proceso automático del sistema).
-- 7. NO ejecuta backfill histórico masivo automáticamente (Punto 27).
-- ==============================================================================

-- ==============================================================================
-- CONSULTA DE DIAGNÓSTICO PREVIA (PUNTO 27 - EJECUTAR MANUALMENTE SI SE DESEA
-- INSPECCIONAR CUÁNTAS RESERVAS HISTÓRICAS CUMPLIRÍAN LA CONDICIÓN DE NO-SHOW):
--
-- SELECT COUNT(*) AS total_reservas_historicas_sin_checkin
-- FROM public.reservas r
-- WHERE LOWER(TRIM(COALESCE(r.estado, ''))) = 'confirmed'
--   AND r.checked_in_at IS NULL
--   AND NOW() >= ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador');
-- ==============================================================================

BEGIN;

-- 1. Agregar columna no_show_at TIMESTAMPTZ NULL a public.reservas
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'reservas'
      AND column_name = 'no_show_at'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN no_show_at TIMESTAMPTZ;
  END IF;
END $$;

-- 2. Constraint de exclusión mutua: una reserva con check-in/check-out jamás puede tener no_show_at y viceversa
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_no_show_exclusivity_check;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_no_show_exclusivity_check
  CHECK (
    no_show_at IS NULL
    OR (checked_in_at IS NULL AND checked_out_at IS NULL)
  );

-- Índice parcial para búsqueda eficiente de reservas confirmadas pendientes de evaluación de no-show
CREATE INDEX IF NOT EXISTS idx_reservas_no_show_candidates
  ON public.reservas (fecha, hora_fin)
  WHERE estado = 'confirmed'
    AND checked_in_at IS NULL
    AND no_show_at IS NULL;

-- 3. Reforzar restrict_student_reserva_update() para blindar también no_show_at frente a estudiantes
CREATE OR REPLACE FUNCTION public.restrict_student_reserva_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL
     AND current_setting('cubibook.hu019_backfill', true) = 'true'
     AND OLD.codigo_validacion IS NULL
     AND NEW.codigo_validacion IS NOT NULL
     AND NEW.user_id IS NOT DISTINCT FROM OLD.user_id
     AND NEW.cubiculo_id IS NOT DISTINCT FROM OLD.cubiculo_id
     AND NEW.fecha IS NOT DISTINCT FROM OLD.fecha
     AND NEW.hora_inicio IS NOT DISTINCT FROM OLD.hora_inicio
     AND NEW.hora_fin IS NOT DISTINCT FROM OLD.hora_fin
     AND NEW.cantidad_estudiantes IS NOT DISTINCT FROM OLD.cantidad_estudiantes
     AND NEW.motivo IS NOT DISTINCT FROM OLD.motivo
     AND NEW.estado IS NOT DISTINCT FROM OLD.estado
     AND NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
     AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
     AND NEW.checked_in_by IS NOT DISTINCT FROM OLD.checked_in_by
     AND NEW.checked_out_by IS NOT DISTINCT FROM OLD.checked_out_by
     AND NEW.no_show_at IS NOT DISTINCT FROM OLD.no_show_at THEN
    RETURN NEW;
  END IF;

  -- Reglas exclusivas para un estudiante autenticado (auth.uid() IS NOT NULL AND NOT public.is_admin())
  -- Los procesos internos del servidor/pg_cron (auth.uid() IS NULL) siguen gobernados por
  -- protect_reserva_attendance_fields() (que exige 'cubibook.attendance_rpc_active' = 'true')
  -- y handle_reserva_codigo_validacion().
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF OLD.user_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'No tienes permiso para modificar reservas de otro usuario.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
       OR NEW.fecha IS DISTINCT FROM OLD.fecha
       OR NEW.hora_inicio IS DISTINCT FROM OLD.hora_inicio
       OR NEW.hora_fin IS DISTINCT FROM OLD.hora_fin
       OR NEW.cantidad_estudiantes IS DISTINCT FROM OLD.cantidad_estudiantes
       OR NEW.motivo IS DISTINCT FROM OLD.motivo
       OR NEW.codigo_validacion IS DISTINCT FROM OLD.codigo_validacion
       OR NEW.checked_in_at IS DISTINCT FROM OLD.checked_in_at
       OR NEW.checked_out_at IS DISTINCT FROM OLD.checked_out_at
       OR NEW.checked_in_by IS DISTINCT FROM OLD.checked_in_by
       OR NEW.checked_out_by IS DISTINCT FROM OLD.checked_out_by
       OR NEW.no_show_at IS DISTINCT FROM OLD.no_show_at
       OR NEW.estado <> 'cancelled' THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante únicamente puede cancelar su propia reserva (estado = cancelled).'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 4. Extender protect_reserva_attendance_fields() (HU021 + HU022) para proteger también no_show_at
-- Ni estudiantes ni administradores pueden establecer o modificar no_show_at directamente desde el cliente.
CREATE OR REPLACE FUNCTION public.protect_reserva_attendance_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.checked_in_at IS NOT NULL
       OR NEW.checked_out_at IS NOT NULL
       OR NEW.checked_in_by IS NOT NULL
       OR NEW.checked_out_by IS NOT NULL
       OR NEW.no_show_at IS NOT NULL THEN
      RAISE EXCEPTION 'Operación no permitida: los campos de asistencia e inasistencia no pueden establecerse al crear una reserva.'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Si ninguno de los 5 campos de asistencia/no-show cambió, permitir continuar
    IF NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
       AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
       AND NEW.checked_in_by IS NOT DISTINCT FROM OLD.checked_in_by
       AND NEW.checked_out_by IS NOT DISTINCT FROM OLD.checked_out_by
       AND NEW.no_show_at IS NOT DISTINCT FROM OLD.no_show_at THEN
      RETURN NEW;
    END IF;

    -- Permitir el ON DELETE SET NULL automático de las FKs checked_in_by / checked_out_by al eliminar un usuario de auth.users
    IF NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
       AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
       AND NEW.no_show_at IS NOT DISTINCT FROM OLD.no_show_at
       AND (
         (OLD.checked_in_by IS NOT NULL AND NEW.checked_in_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.checked_in_by))
         OR (OLD.checked_out_by IS NOT NULL AND NEW.checked_out_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.checked_out_by))
       ) THEN
      RETURN NEW;
    END IF;

    -- Bloquear cualquier modificación directa desde cliente fuera de las funciones controladas de HU021/HU022
    IF current_setting('cubibook.attendance_rpc_active', true) IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION 'Operación no permitida: los campos de asistencia y no-show solo pueden actualizarse mediante los procesos oficiales del sistema.'
        USING ERRCODE = '42501';
    END IF;

    -- Una vez registrado no_show_at, es inmutable y prohíbe check-in posterior
    IF OLD.no_show_at IS NOT NULL THEN
      IF NEW.no_show_at IS DISTINCT FROM OLD.no_show_at
         OR NEW.checked_in_at IS NOT NULL
         OR NEW.checked_out_at IS NOT NULL THEN
        RAISE EXCEPTION 'Esta reserva ya fue marcada como inasistencia (No-Show) y su estado de asistencia es inmutable.'
          USING ERRCODE = '42501';
      END IF;
    END IF;

    -- Una vez registrado checked_in_at, es inmutable y prohíbe marcar no_show_at
    IF OLD.checked_in_at IS NOT NULL THEN
      IF NEW.checked_in_at IS DISTINCT FROM OLD.checked_in_at
         OR NEW.checked_in_by IS DISTINCT FROM OLD.checked_in_by
         OR NEW.no_show_at IS NOT NULL THEN
        RAISE EXCEPTION 'El ingreso de esta reserva ya fue registrado y no puede modificarse ni marcarse como No-Show.'
          USING ERRCODE = '42501';
      END IF;
    END IF;

    -- Una vez registrado checked_out_at, es inmutable
    IF OLD.checked_out_at IS NOT NULL AND (
      NEW.checked_out_at IS DISTINCT FROM OLD.checked_out_at
      OR NEW.checked_out_by IS DISTINCT FROM OLD.checked_out_by
    ) THEN
      RAISE EXCEPTION 'La salida de esta reserva ya fue registrada y no puede modificarse.'
        USING ERRCODE = '42501';
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

-- 5. Asegurar que enforce_activity_log_actor() (HU016) preserve user_id = NULL para eventos automáticos SYSTEM_MARKED_RESERVATION_NO_SHOW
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
  -- Para eventos automáticos del sistema (HU022), no fabricar identidad de administrador: conservar user_id = NULL
  IF NEW.accion = 'SYSTEM_MARKED_RESERVATION_NO_SHOW' THEN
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

-- 6. Extender log_admin_reservas_attendance_activity() (HU016 + HU021 + HU022) para registrar
-- SYSTEM_MARKED_RESERVATION_NO_SHOW cuando no_show_at pasa de NULL a NOT NULL
CREATE OR REPLACE FUNCTION public.log_admin_reservas_attendance_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_cub_codigo TEXT;
  v_student_name TEXT;
  v_hora_inicio TEXT;
  v_hora_fin TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

  -- A) Evento automático del sistema: No-Show (OLD.no_show_at IS NULL -> NEW.no_show_at IS NOT NULL)
  IF OLD.no_show_at IS NULL AND NEW.no_show_at IS NOT NULL THEN
    SELECT COALESCE(
      NULLIF(TRIM(COALESCE(p.nombres, '') || ' ' || COALESCE(p.apellidos, '')), ''),
      p.nombre,
      p.codigo,
      'Estudiante'
    )
    INTO v_student_name
    FROM public.profiles p
    WHERE p.id = NEW.user_id
    LIMIT 1;

    v_action := 'SYSTEM_MARKED_RESERVATION_NO_SHOW';
    v_desc := 'Se marcó automáticamente como No-Show la reserva del cubículo ' || v_cub_codigo ||
              ' para el ' || TO_CHAR(NEW.fecha, 'DD/MM/YYYY') || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'estudiante', COALESCE(v_student_name, 'Estudiante'),
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'codigo_validacion', NEW.codigo_validacion,
      'no_show_at', NEW.no_show_at
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (NULL, 'SISTEMA', v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  -- Para eventos manuales de check-in / check-out, requerir administrador autenticado
  IF NOT public.is_admin() THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  -- B) Transición de Check-in (NULL -> NOT NULL)
  IF OLD.checked_in_at IS NULL AND NEW.checked_in_at IS NOT NULL THEN
    v_action := 'ADMIN_CHECKED_IN_RESERVATION';
    v_desc := 'Se registró el ingreso para la reserva del cubículo ' || v_cub_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'cubiculo_codigo', v_cub_codigo,
      'codigo_validacion', NEW.codigo_validacion,
      'fecha', NEW.fecha,
      'checked_in_at', NEW.checked_in_at
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  -- C) Transición de Check-out (NULL -> NOT NULL)
  IF OLD.checked_out_at IS NULL AND NEW.checked_out_at IS NOT NULL THEN
    v_action := 'ADMIN_CHECKED_OUT_RESERVATION';
    v_desc := 'Se registró la salida para la reserva del cubículo ' || v_cub_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'cubiculo_codigo', v_cub_codigo,
      'codigo_validacion', NEW.codigo_validacion,
      'fecha', NEW.fecha,
      'checked_in_at', NEW.checked_in_at,
      'checked_out_at', NEW.checked_out_at
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_reservas_attendance_activity ON public.reservas;
CREATE TRIGGER tr_log_admin_reservas_attendance_activity
  AFTER UPDATE OF checked_in_at, checked_out_at, no_show_at ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_reservas_attendance_activity();

-- 7. Actualizar public.validate_reservation_access_code(p_code TEXT) (HU020 + HU021 + HU022)
-- Si la reserva ya fue marcada como no_show_at IS NOT NULL, devuelve access_status = 'no_show',
-- attendance_status = 'no_show' y mensaje "Reserva finalizada sin asistencia." sin autorizar acceso.
CREATE OR REPLACE FUNCTION public.validate_reservation_access_code(
  p_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_code TEXT;
  v_local_now TIMESTAMP;
  v_today_sv DATE;
  v_time_sv TIME;
  v_rec RECORD;
  v_estado TEXT;
  v_estudiante TEXT;
  v_carnet TEXT;
  v_cubiculo TEXT;
  v_ubicacion TEXT;
  v_hora_inicio_str TEXT;
  v_hora_fin_str TEXT;
  v_fecha_ddmmyyyy TEXT;
  v_access_status TEXT;
  v_attendance_status TEXT;
  v_is_valid BOOLEAN := false;
  v_message TEXT;
  v_reservation_json JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede validar códigos de reserva.'
      USING ERRCODE = '42501';
  END IF;

  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));

  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'invalid_format',
      'attendance_status', 'not_checked_in',
      'message', 'El formato del código no es válido.',
      'reservation', NULL
    );
  END IF;

  SELECT
    r.id AS reserva_id,
    r.codigo_validacion,
    r.estado,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    r.checked_in_at,
    r.checked_out_at,
    r.no_show_at,
    p.nombre AS prof_nombre,
    p.nombres AS prof_nombres,
    p.apellidos AS prof_apellidos,
    p.carnet AS prof_carnet,
    p.codigo AS prof_codigo,
    c.nombre AS cub_nombre,
    c.codigo AS cub_codigo,
    c.ubicacion AS cub_ubicacion,
    b.nombre AS building_nombre,
    f.nombre AS floor_nombre,
    f.numero AS floor_numero
  INTO v_rec
  FROM public.reservas r
  LEFT JOIN public.profiles p ON p.id = r.user_id
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.codigo_validacion = v_clean_code
  LIMIT 1;

  IF NOT FOUND OR v_rec.reserva_id IS NULL THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'not_found',
      'attendance_status', 'not_checked_in',
      'message', 'Código de validación no encontrado.',
      'reservation', NULL
    );
  END IF;

  v_estado := LOWER(TRIM(COALESCE(v_rec.estado, 'pending')));

  IF v_rec.no_show_at IS NOT NULL THEN
    v_attendance_status := 'no_show';
  ELSIF v_rec.checked_out_at IS NOT NULL THEN
    v_attendance_status := 'checked_out';
  ELSIF v_rec.checked_in_at IS NOT NULL THEN
    v_attendance_status := 'checked_in';
  ELSE
    v_attendance_status := 'not_checked_in';
  END IF;

  v_estudiante := TRIM(COALESCE(v_rec.prof_nombres, '') || ' ' || COALESCE(v_rec.prof_apellidos, ''));
  IF v_estudiante = '' THEN
    v_estudiante := COALESCE(NULLIF(TRIM(v_rec.prof_nombre), ''), 'Estudiante Universitario');
  END IF;

  v_carnet := COALESCE(
    NULLIF(TRIM(v_rec.prof_carnet), ''),
    NULLIF(TRIM(v_rec.prof_codigo), ''),
    'No registrado'
  );

  IF v_rec.cub_nombre IS NOT NULL AND TRIM(v_rec.cub_nombre) <> '' THEN
    IF v_rec.cub_codigo IS NOT NULL AND TRIM(v_rec.cub_codigo) <> '' AND POSITION(TRIM(v_rec.cub_codigo) IN TRIM(v_rec.cub_nombre)) = 0 THEN
      v_cubiculo := TRIM(v_rec.cub_nombre) || ' (' || TRIM(v_rec.cub_codigo) || ')';
    ELSE
      v_cubiculo := TRIM(v_rec.cub_nombre);
    END IF;
  ELSE
    v_cubiculo := COALESCE(NULLIF(TRIM(v_rec.cub_codigo), ''), 'Cubículo');
  END IF;

  v_ubicacion := COALESCE(
    NULLIF(
      CONCAT_WS(
        ' - ',
        NULLIF(TRIM(v_rec.building_nombre), ''),
        COALESCE(
          NULLIF(TRIM(v_rec.floor_nombre), ''),
          CASE WHEN v_rec.floor_numero IS NOT NULL THEN 'Nivel ' || v_rec.floor_numero::TEXT ELSE NULL END
        ),
        NULLIF(TRIM(v_rec.cub_ubicacion), '')
      ),
      ''
    ),
    'Biblioteca Central'
  );

  v_hora_inicio_str := SUBSTRING(v_rec.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin_str := SUBSTRING(v_rec.hora_fin::TEXT FROM 1 FOR 5);
  v_fecha_ddmmyyyy := TO_CHAR(v_rec.fecha, 'DD/MM/YYYY');

  v_local_now := (NOW() AT TIME ZONE 'America/El_Salvador');
  v_today_sv := v_local_now::DATE;
  v_time_sv := v_local_now::TIME;

  IF v_rec.no_show_at IS NOT NULL THEN
    v_access_status := 'no_show';
    v_is_valid := false;
    v_message := 'Reserva finalizada sin asistencia.';
  ELSIF v_estado = 'cancelled' THEN
    v_access_status := 'cancelled';
    v_is_valid := false;
    v_message := 'Esta reserva fue cancelada y ya no autoriza acceso al cubículo.';
  ELSIF v_estado = 'completed' THEN
    v_access_status := 'completed';
    v_is_valid := false;
    v_message := 'Esta reserva ya fue completada.';
  ELSIF v_estado <> 'confirmed' THEN
    v_access_status := 'pending';
    v_is_valid := false;
    v_message := 'La reserva aún no ha sido confirmada.';
  ELSIF v_rec.fecha > v_today_sv THEN
    v_access_status := 'future_date';
    v_is_valid := false;
    v_message := 'La reserva está confirmada para el ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual). Acceso todavía no autorizado.';
  ELSIF v_rec.fecha < v_today_sv THEN
    v_access_status := 'past_date';
    v_is_valid := false;
    v_message := 'La reserva corresponde al ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual) y su horario ya finalizó.';
  ELSIF v_time_sv < v_rec.hora_inicio THEN
    v_access_status := 'too_early';
    v_is_valid := false;
    v_message := 'Reserva válida, pero todavía no se encuentra dentro del horario autorizado. Acceso todavía no autorizado.';
  ELSIF v_time_sv >= v_rec.hora_fin THEN
    v_access_status := 'expired';
    v_is_valid := false;
    v_message := 'La reserva existe, pero su horario ya finalizó.';
  ELSE
    v_access_status := 'valid_now';
    v_is_valid := true;
    v_message := 'RESERVA VÁLIDA. Acceso autorizado.';
  END IF;

  v_reservation_json := jsonb_build_object(
    'reserva_id', v_rec.reserva_id,
    'codigo_validacion', v_rec.codigo_validacion,
    'estado', v_estado,
    'fecha', v_rec.fecha::TEXT,
    'hora_inicio', v_hora_inicio_str,
    'hora_fin', v_hora_fin_str,
    'estudiante', v_estudiante,
    'carnet', v_carnet,
    'cubiculo', v_cubiculo,
    'ubicacion', v_ubicacion,
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_rec.checked_out_at,
    'no_show_at', v_rec.no_show_at,
    'attendance_status', v_attendance_status
  );

  RETURN jsonb_build_object(
    'found', true,
    'is_valid_for_access', v_is_valid,
    'access_status', v_access_status,
    'attendance_status', v_attendance_status,
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_rec.checked_out_at,
    'no_show_at', v_rec.no_show_at,
    'message', v_message,
    'evaluated_date_sv', v_today_sv::TEXT,
    'evaluated_time_sv', SUBSTRING(v_time_sv::TEXT FROM 1 FOR 5),
    'reservation', v_reservation_json
  );
END;
$$;

-- 8. Actualizar public.register_reservation_check_in(p_code TEXT) (HU021 + HU022 Punto 23)
-- Rechaza el check-in si la reserva ya fue marcada como no-show (no_show_at IS NOT NULL)
CREATE OR REPLACE FUNCTION public.register_reservation_check_in(
  p_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id UUID := auth.uid();
  v_clean_code TEXT;
  v_now TIMESTAMPTZ := NOW();
  v_local_now TIMESTAMP;
  v_today_sv DATE;
  v_time_sv TIME;
  v_rec RECORD;
  v_estado TEXT;
BEGIN
  IF NOT public.is_admin() OR v_admin_id IS NULL THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede registrar el ingreso.'
      USING ERRCODE = '42501';
  END IF;

  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));
  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'invalid_format',
      'attendance_status', 'not_checked_in',
      'message', 'El formato del código no es válido.'
    );
  END IF;

  SELECT
    r.id,
    r.codigo_validacion,
    r.estado,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    r.checked_in_at,
    r.checked_out_at,
    r.no_show_at
  INTO v_rec
  FROM public.reservas r
  WHERE r.codigo_validacion = v_clean_code
  FOR UPDATE;

  IF NOT FOUND OR v_rec.id IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'not_found',
      'attendance_status', 'not_checked_in',
      'message', 'Código de validación no encontrado.'
    );
  END IF;

  -- Punto 23: Rechazar check-in si la reserva ya fue marcada como inasistencia (No-Show)
  IF v_rec.no_show_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'no_show',
      'attendance_status', 'no_show',
      'no_show_at', v_rec.no_show_at,
      'message', 'No es posible registrar el ingreso porque esta reserva ya fue marcada como inasistencia.'
    );
  END IF;

  IF v_rec.checked_in_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'already_checked_in',
      'attendance_status', CASE WHEN v_rec.checked_out_at IS NOT NULL THEN 'checked_out' ELSE 'checked_in' END,
      'checked_in_at', v_rec.checked_in_at,
      'checked_out_at', v_rec.checked_out_at,
      'message', 'El ingreso de esta reserva ya fue registrado.'
    );
  END IF;

  v_estado := LOWER(TRIM(COALESCE(v_rec.estado, 'pending')));

  IF v_estado = 'cancelled' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'cancelled',
      'attendance_status', 'not_checked_in',
      'message', 'Esta reserva fue cancelada y ya no autoriza acceso al cubículo.'
    );
  END IF;

  IF v_estado = 'completed' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'completed',
      'attendance_status', 'not_checked_in',
      'message', 'Esta reserva ya fue completada.'
    );
  END IF;

  IF v_estado <> 'confirmed' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'pending',
      'attendance_status', 'not_checked_in',
      'message', 'La reserva aún no ha sido confirmada.'
    );
  END IF;

  v_local_now := (v_now AT TIME ZONE 'America/El_Salvador');
  v_today_sv := v_local_now::DATE;
  v_time_sv := v_local_now::TIME;

  IF v_rec.fecha <> v_today_sv OR v_time_sv < v_rec.hora_inicio OR v_time_sv >= v_rec.hora_fin THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'out_of_schedule',
      'attendance_status', 'not_checked_in',
      'message', 'La reserva no se encuentra dentro del horario autorizado para registrar ingreso.'
    );
  END IF;

  PERFORM set_config('cubibook.attendance_rpc_active', 'true', true);

  UPDATE public.reservas
  SET checked_in_at = v_now,
      checked_in_by = v_admin_id,
      updated_at = v_now
  WHERE id = v_rec.id
    AND checked_in_at IS NULL
    AND no_show_at IS NULL;

  PERFORM set_config('cubibook.attendance_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'success', true,
    'code', 'checked_in',
    'attendance_status', 'checked_in',
    'checked_in_at', v_now,
    'checked_out_at', NULL,
    'message', 'Ingreso registrado correctamente.'
  );
END;
$$;

-- 9. Función principal de procesamiento automático de No-Shows: public.process_reservation_no_shows()
-- - Sin parámetros temporales (usa exclusivamente NOW() del servidor).
-- - Construye explícitamente el timestamp local de finalización con:
--   ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador')
-- - Utiliza FOR UPDATE SKIP LOCKED para concurrencia segura sin duplicados.
-- - Si se invoca desde una sesión de usuario (auth.uid() IS NOT NULL), exige public.is_admin().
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
  v_updated_id UUID;
BEGIN
  -- Seguridad: un estudiante autenticado jamás puede invocar el procesador de no-shows
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: los estudiantes no pueden ejecutar el procesamiento de inasistencias.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('cubibook.attendance_rpc_active', 'true', true);

  -- Seleccionar únicamente reservas confirmadas, sin check-in, sin no-show previo,
  -- a partir de la fecha fija de inicio de HU022 (DATE '2026-11-23') hasta v_today_sv
  -- (evita tocar reservas históricas anteriores al 23/11/2026 y permite recuperar reservas
  -- pendientes si pg_cron estuvo detenido varios días)
  -- cuyo instante de finalización ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') ya fue alcanzado o superado por v_now.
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

    UPDATE public.reservas
    SET no_show_at = v_now,
        updated_at = v_now
    WHERE id = v_rec.id
      AND LOWER(TRIM(COALESCE(estado, ''))) = 'confirmed'
      AND checked_in_at IS NULL
      AND checked_out_at IS NULL
      AND no_show_at IS NULL
    RETURNING id INTO v_updated_id;

    IF v_updated_id IS NOT NULL THEN
      v_processed_count := v_processed_count + 1;
    END IF;
  END LOOP;

  PERFORM set_config('cubibook.attendance_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'success', true,
    'evaluated_at', v_now,
    'timezone', 'America/El_Salvador',
    'processed_count', v_processed_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.process_reservation_no_shows() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.process_reservation_no_shows() FROM anon;
GRANT EXECUTE ON FUNCTION public.process_reservation_no_shows() TO authenticated;

-- 10. Programar job automático en pg_cron cada 5 minutos ('*/5 * * * *') reutilizando la infraestructura de HU011
-- Elimina cualquier job previo con el mismo nombre para evitar cron duplicado.
DO $$
DECLARE
  v_job_id BIGINT;
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron'
  ) THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;

    FOR v_job_id IN
      SELECT jobid
      FROM cron.job
      WHERE jobname = 'cubibook_process_reservation_no_shows'
    LOOP
      PERFORM cron.unschedule(v_job_id);
    END LOOP;

    PERFORM cron.schedule(
      'cubibook_process_reservation_no_shows',
      '*/5 * * * *',
      $cron$SELECT public.process_reservation_no_shows();$cron$
    );
  END IF;
END $$;

NOTIFY pgrst, 'reload schema';

COMMIT;
