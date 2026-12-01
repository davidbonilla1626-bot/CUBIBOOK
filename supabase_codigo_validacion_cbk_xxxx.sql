-- ==============================================================================
-- CUBIBOOK - ACTUALIZACIÓN DE FORMATO DE CÓDIGO ÚNICO DE VALIDACIÓN (CBK-XXXX)
-- Actualiza el generador de códigos de reserva al formato corto para feria:
--   CBK-XXXX  (ej: CBK-A7F2, CBK-9K3M, CBK-X82P)
--
-- Reglas de diseño, unicidad y compatibilidad:
-- 1. Alfabeto sin caracteres visualmente ambiguos (excluye 0, O, 1, I):
--      ABCDEFGHJKLMNPQRSTUVWXYZ23456789 (32 caracteres)
-- 2. Generación exclusiva en formato CBK-XXXX para toda nueva reserva confirmada
--    verificando ausencia de colisión en public.reservas antes de asignar y
--    manteniendo la restricción UNIQUE (reservas_codigo_validacion_key).
-- 3. Compatibilidad histórica sin romper registros previos:
--    - El constraint CHECK reservas_codigo_validacion_format_check y las RPCs
--      administrativas (validate_reservation_access_code, register_reservation_check_in,
--      register_reservation_check_out) aceptan tanto el nuevo formato CBK-XXXX
--      como códigos históricos CBK-XXXX-XXXX-XXXX ya almacenados.
-- 4. Preserva íntegramente HU019, HU020, HU021, HU022 y HU044 (casilleros).
-- ==============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. Actualizar constraint CHECK de formato en public.reservas (compatible con CBK-XXXX e históricos)
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_codigo_validacion_format_check;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_codigo_validacion_format_check
  CHECK (
    codigo_validacion IS NULL
    OR codigo_validacion ~ '^CBK-([ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}|[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4})$'
  );

-- Garantizar que la restricción UNIQUE sigue presente en base de datos
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'reservas_codigo_validacion_key'
      AND conrelid = 'public.reservas'::regclass
  ) THEN
    ALTER TABLE public.reservas
      ADD CONSTRAINT reservas_codigo_validacion_key UNIQUE (codigo_validacion);
  END IF;
END $$;

-- 2. Actualizar función generadora para emitir únicamente CBK-XXXX sin caracteres ambiguos (0, O, 1, I)
CREATE OR REPLACE FUNCTION public.generate_unique_reserva_validation_code()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_alphabet CONSTANT TEXT := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_bytes BYTEA;
  v_chars TEXT;
  v_candidate TEXT;
  v_idx INT;
  v_byte INT;
  v_attempts INT := 0;
  v_ext_schema TEXT;
BEGIN
  IF to_regprocedure('extensions.gen_random_bytes(integer)') IS NOT NULL THEN
    v_ext_schema := 'extensions';
  ELSIF to_regprocedure('public.gen_random_bytes(integer)') IS NOT NULL THEN
    v_ext_schema := 'public';
  ELSE
    SELECT n.nspname
    INTO v_ext_schema
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE p.proname = 'gen_random_bytes'
      AND p.pronargs = 1
    LIMIT 1;
  END IF;

  IF v_ext_schema IS NULL THEN
    RAISE EXCEPTION 'La función gen_random_bytes(integer) de la extensión pgcrypto no está disponible en ningún esquema.';
  END IF;

  LOOP
    v_attempts := v_attempts + 1;
    IF v_attempts > 100 THEN
      RAISE EXCEPTION 'No fue posible generar un código de validación único tras múltiples intentos.';
    END IF;

    IF v_ext_schema = 'extensions' THEN
      v_bytes := extensions.gen_random_bytes(4);
    ELSIF v_ext_schema = 'public' THEN
      v_bytes := public.gen_random_bytes(4);
    ELSE
      EXECUTE format('SELECT %I.gen_random_bytes(4)', v_ext_schema) INTO v_bytes;
    END IF;

    v_chars := '';

    FOR i IN 0..3 LOOP
      v_byte := get_byte(v_bytes, i);
      v_idx := (v_byte % 32) + 1;
      v_chars := v_chars || substr(v_alphabet, v_idx, 1);
    END LOOP;

    v_candidate := 'CBK-' || v_chars;

    -- Verificar que no exista otra reserva con el mismo código antes de asignarlo
    IF NOT EXISTS (
      SELECT 1
      FROM public.reservas r
      WHERE r.codigo_validacion = v_candidate
    ) THEN
      RETURN v_candidate;
    END IF;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_unique_reserva_validation_code() FROM PUBLIC, anon, authenticated;

-- 3. Actualizar public.validate_reservation_access_code(p_code TEXT) (HU020 + HU021 + HU022 + HU044)
CREATE OR REPLACE FUNCTION public.validate_reservation_access_code(
  p_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_code        TEXT;
  v_local_now         TIMESTAMP;
  v_today_sv          DATE;
  v_time_sv           TIME;
  v_rec               RECORD;
  v_estado            TEXT;
  v_estudiante        TEXT;
  v_carnet            TEXT;
  v_cubiculo          TEXT;
  v_ubicacion         TEXT;
  v_hora_inicio_str   TEXT;
  v_hora_fin_str      TEXT;
  v_fecha_ddmmyyyy    TEXT;
  v_access_status     TEXT;
  v_attendance_status TEXT;
  v_is_valid          BOOLEAN := false;
  v_message           TEXT;
  v_locker_codes      JSONB := '[]'::jsonb;
  v_reservation_json  JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede validar códigos de reserva.'
      USING ERRCODE = '42501';
  END IF;

  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));

  IF v_clean_code = ''
     OR v_clean_code !~ '^CBK-([ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}|[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4})$' THEN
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
    r.cantidad_estudiantes,
    r.checked_in_at,
    r.checked_out_at,
    r.no_show_at,
    p.nombre AS prof_nombre,
    p.nombres AS prof_nombres,
    p.apellidos AS prof_apellidos,
    to_jsonb(p) ->> 'carnet' AS prof_carnet,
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

  IF to_regclass('public.reservation_lockers') IS NOT NULL AND to_regclass('public.lockers') IS NOT NULL THEN
    SELECT COALESCE(
      jsonb_agg(l.code ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC),
      '[]'::jsonb
    )
    INTO v_locker_codes
    FROM public.reservation_lockers rl
    JOIN public.lockers l ON l.id = rl.locker_id
    WHERE rl.reserva_id = v_rec.reserva_id
      AND (
        rl.released_at IS NULL
        OR LOWER(TRIM(COALESCE(v_rec.estado, ''))) IN ('cancelled', 'completed')
        OR v_rec.checked_out_at IS NOT NULL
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
    'cantidad_estudiantes', v_rec.cantidad_estudiantes,
    'locker_codes', v_locker_codes,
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

-- 4. Actualizar public.register_reservation_check_in(p_code TEXT) (HU021 + HU022)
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
  IF v_clean_code = ''
     OR v_clean_code !~ '^CBK-([ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}|[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4})$' THEN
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

-- 5. Actualizar public.register_reservation_check_out(p_code TEXT) (HU021)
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
  IF NOT public.is_admin() OR v_admin_id IS NULL THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede registrar la salida.'
      USING ERRCODE = '42501';
  END IF;

  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));
  IF v_clean_code = ''
     OR v_clean_code !~ '^CBK-([ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}|[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4})$' THEN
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

REVOKE ALL ON FUNCTION public.validate_reservation_access_code(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.validate_reservation_access_code(TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.register_reservation_check_in(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reservation_check_in(TEXT) TO authenticated;

REVOKE ALL ON FUNCTION public.register_reservation_check_out(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reservation_check_out(TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
