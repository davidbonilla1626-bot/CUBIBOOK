-- ==============================================================================
-- CUBIBOOK - HU021: CHECK-IN / CHECK-OUT DE RESERVAS VALIDADAS
-- Agrega el control de asistencia real (entrada y salida) a public.reservas
-- sin alterar los valores de public.reservas.estado (pending, confirmed, cancelled, completed).
--
-- Columnas agregadas a public.reservas:
-- - checked_in_at TIMESTAMPTZ NULL
-- - checked_out_at TIMESTAMPTZ NULL
-- - checked_in_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL
-- - checked_out_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL
--
-- Reglas de seguridad, integridad temporal, concurrencia y auditoría (HU016):
-- 1. Ni estudiantes ni administradores pueden modificar directamente desde el cliente
--    checked_in_at, checked_out_at, checked_in_by ni checked_out_by.
-- 2. El registro se realiza exclusivamente mediante las RPCs SECURITY DEFINER:
--    - public.register_reservation_check_in(p_code TEXT)
--    - public.register_reservation_check_out(p_code TEXT)
-- 3. Ambas RPCs verifican public.is_admin(), bloquean la fila con FOR UPDATE
--    para evitar condiciones de carrera entre dos administradores concurrentes,
--    obtienen el actor mediante auth.uid() y la hora real mediante NOW() evaluada
--    en zona horaria America/El_Salvador.
-- 4. El trigger tr_log_admin_reservas_attendance_activity registra automáticamente
--    en public.activity_logs (HU016):
--    - ADMIN_CHECKED_IN_RESERVATION
--    - ADMIN_CHECKED_OUT_RESERVATION
-- ==============================================================================

BEGIN;

-- 1. Agregar columnas de asistencia a public.reservas si no existen
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'checked_in_at'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN checked_in_at TIMESTAMPTZ;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'checked_out_at'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN checked_out_at TIMESTAMPTZ;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'checked_in_by'
  ) THEN
    ALTER TABLE public.reservas
      ADD COLUMN checked_in_by UUID REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'checked_out_by'
  ) THEN
    ALTER TABLE public.reservas
      ADD COLUMN checked_out_by UUID REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;
END $$;

-- 2. Constraint de coherencia: no puede existir checked_out_at sin checked_in_at previo
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_attendance_order_check;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_attendance_order_check
  CHECK (
    checked_out_at IS NULL
    OR (checked_in_at IS NOT NULL AND checked_out_at >= checked_in_at)
  );

-- 3. Reforzar restrict_student_reserva_update() para impedir que un estudiante toque campos de asistencia
CREATE OR REPLACE FUNCTION public.restrict_student_reserva_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Excepción controlada exclusivamente para el backfill de migración HU019 en servidor (auth.uid() IS NULL)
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
     AND NEW.checked_out_by IS NOT DISTINCT FROM OLD.checked_out_by THEN
    RETURN NEW;
  END IF;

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
       OR NEW.estado <> 'cancelled' THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante únicamente puede cancelar su propia reserva (estado = cancelled).'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 4. Trigger BEFORE INSERT OR UPDATE para proteger la inmutabilidad de los campos de asistencia
-- Solo pueden establecerse a través de las RPCs register_reservation_check_in / register_reservation_check_out
-- (que activan localmente 'cubibook.attendance_rpc_active' = 'true') y, una vez registrados, son inmutables.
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
       OR NEW.checked_out_by IS NOT NULL THEN
      RAISE EXCEPTION 'Operación no permitida: los campos de asistencia no pueden establecerse al crear una reserva.'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Si ninguno de los 4 campos de asistencia cambió, permitir continuar
    IF NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
       AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
       AND NEW.checked_in_by IS NOT DISTINCT FROM OLD.checked_in_by
       AND NEW.checked_out_by IS NOT DISTINCT FROM OLD.checked_out_by THEN
      RETURN NEW;
    END IF;

    -- Permitir el ON DELETE SET NULL automático de las FKs checked_in_by / checked_out_by si se elimina una cuenta de auth.users
    IF NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
       AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
       AND (
         (OLD.checked_in_by IS NOT NULL AND NEW.checked_in_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.checked_in_by))
         OR (OLD.checked_out_by IS NOT NULL AND NEW.checked_out_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.checked_out_by))
       ) THEN
      RETURN NEW;
    END IF;

    -- Bloquear cualquier modificación directa desde cliente que no provenga de las RPCs oficiales de HU021
    IF current_setting('cubibook.attendance_rpc_active', true) IS DISTINCT FROM 'true' THEN
      RAISE EXCEPTION 'Operación no permitida: el registro de check-in y check-out solo puede realizarse mediante las funciones oficiales de control de acceso.'
        USING ERRCODE = '42501';
    END IF;

    -- Una vez registrado checked_in_at, no puede borrarse ni sobrescribirse
    IF OLD.checked_in_at IS NOT NULL AND (
      NEW.checked_in_at IS DISTINCT FROM OLD.checked_in_at
      OR NEW.checked_in_by IS DISTINCT FROM OLD.checked_in_by
    ) THEN
      RAISE EXCEPTION 'El ingreso de esta reserva ya fue registrado y no puede modificarse.'
        USING ERRCODE = '42501';
    END IF;

    -- Una vez registrado checked_out_at, no puede borrarse ni sobrescribirse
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

DROP TRIGGER IF EXISTS tr_protect_reserva_attendance_fields ON public.reservas;
CREATE TRIGGER tr_protect_reserva_attendance_fields
  BEFORE INSERT OR UPDATE ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reserva_attendance_fields();

-- 5. Trigger AFTER UPDATE OF checked_in_at, checked_out_at en public.reservas para registrar
-- automáticamente en public.activity_logs (HU016):
-- - ADMIN_CHECKED_IN_RESERVATION
-- - ADMIN_CHECKED_OUT_RESERVATION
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
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  -- A) Transición de Check-in (NULL -> NOT NULL)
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

  -- B) Transición de Check-out (NULL -> NOT NULL)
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
  AFTER UPDATE OF checked_in_at, checked_out_at ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_reservas_attendance_activity();

-- 6. Actualizar public.validate_reservation_access_code(p_code TEXT) (HU020) para incluir
-- checked_in_at, checked_out_at y attendance_status en la respuesta de validación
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

  IF v_rec.checked_out_at IS NOT NULL THEN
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

  IF v_estado = 'cancelled' THEN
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
    'attendance_status', v_attendance_status
  );

  RETURN jsonb_build_object(
    'found', true,
    'is_valid_for_access', v_is_valid,
    'access_status', v_access_status,
    'attendance_status', v_attendance_status,
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_rec.checked_out_at,
    'message', v_message,
    'evaluated_date_sv', v_today_sv::TEXT,
    'evaluated_time_sv', SUBSTRING(v_time_sv::TEXT FROM 1 FOR 5),
    'reservation', v_reservation_json
  );
END;
$$;

-- 7. RPC SEGURA DE CHECK-IN: public.register_reservation_check_in(p_code TEXT)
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
  -- 1. Solo administradores autenticados pueden registrar check-in
  IF NOT public.is_admin() OR v_admin_id IS NULL THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede registrar el ingreso.'
      USING ERRCODE = '42501';
  END IF;

  -- 2. Normalizar y validar formato del código
  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));
  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'invalid_format',
      'attendance_status', 'not_checked_in',
      'message', 'El formato del código no es válido.'
    );
  END IF;

  -- 3. Bloquear la fila con FOR UPDATE para evitar condiciones de carrera entre dos administradores
  SELECT
    r.id,
    r.codigo_validacion,
    r.estado,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    r.checked_in_at,
    r.checked_out_at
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

  -- 4. Verificar si ya tiene check-in registrado (Punto 6 y Prueba 6 / Prueba 12)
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

  -- 5. Validar estado de la reserva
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

  -- 6. Validar fecha actual y ventana de horario [hora_inicio, hora_fin) en America/El_Salvador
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

  -- 7. Registrar check-in con hora real del servidor y actor auth.uid()
  PERFORM set_config('cubibook.attendance_rpc_active', 'true', true);

  UPDATE public.reservas
  SET checked_in_at = v_now,
      checked_in_by = v_admin_id,
      updated_at = v_now
  WHERE id = v_rec.id
    AND checked_in_at IS NULL;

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

-- 8. RPC SEGURA DE CHECK-OUT: public.register_reservation_check_out(p_code TEXT)
CREATE OR REPLACE FUNCTION public.register_reservation_check_out(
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
  v_rec RECORD;
BEGIN
  -- 1. Solo administradores autenticados pueden registrar check-out
  IF NOT public.is_admin() OR v_admin_id IS NULL THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede registrar la salida.'
      USING ERRCODE = '42501';
  END IF;

  -- 2. Normalizar y validar formato del código
  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));
  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'invalid_format',
      'attendance_status', 'not_checked_in',
      'message', 'El formato del código no es válido.'
    );
  END IF;

  -- 3. Bloquear la fila con FOR UPDATE para evitar condiciones de carrera
  SELECT
    r.id,
    r.codigo_validacion,
    r.estado,
    r.checked_in_at,
    r.checked_out_at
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

  -- 4. Rechazar check-out si no existe check-in previo (Punto 8)
  IF v_rec.checked_in_at IS NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'not_checked_in',
      'attendance_status', 'not_checked_in',
      'checked_in_at', NULL,
      'checked_out_at', NULL,
      'message', 'No es posible registrar la salida porque esta reserva no tiene un ingreso registrado.'
    );
  END IF;

  -- 5. Rechazar check-out duplicado (Punto 9)
  IF v_rec.checked_out_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'success', false,
      'code', 'already_checked_out',
      'attendance_status', 'checked_out',
      'checked_in_at', v_rec.checked_in_at,
      'checked_out_at', v_rec.checked_out_at,
      'message', 'La salida de esta reserva ya fue registrada.'
    );
  END IF;

  -- 6. Registrar check-out con hora real del servidor y actor auth.uid() sin cambiar reservas.estado (Punto 24)
  PERFORM set_config('cubibook.attendance_rpc_active', 'true', true);

  UPDATE public.reservas
  SET checked_out_at = v_now,
      checked_out_by = v_admin_id,
      updated_at = v_now
  WHERE id = v_rec.id
    AND checked_in_at IS NOT NULL
    AND checked_out_at IS NULL;

  PERFORM set_config('cubibook.attendance_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'success', true,
    'code', 'checked_out',
    'attendance_status', 'checked_out',
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_now,
    'message', 'Salida registrada correctamente.'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.register_reservation_check_in(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reservation_check_in(TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.register_reservation_check_out(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reservation_check_out(TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
