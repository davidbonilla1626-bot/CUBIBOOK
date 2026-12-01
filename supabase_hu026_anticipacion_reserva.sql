-- ==============================================================================
-- CUBIBOOK - HU026: ANTICIPACIÓN MÍNIMA Y MÁXIMA PARA REALIZAR UNA RESERVA
-- Establece y valida en PostgreSQL que toda reserva nueva (o modificación de
-- fecha/hora_inicio) cumpla con:
--   - Anticipación mínima: 30 minutos respecto a la hora real del servidor NOW()
--   - Anticipación máxima: 30 días respecto a la hora real del servidor NOW()
-- evaluando el timestamp completo ((fecha + hora_inicio) AT TIME ZONE 'America/El_Salvador').
--
-- Reglas de arquitectura, seguridad e integración:
-- 1. Configuración centralizada en public.get_reservation_advance_policy_config():
--    - min_advance_minutes = 30
--    - max_advance_days = 30
--    (Preparada para HU040, revocada para clientes directos).
-- 2. RPC pública de solo lectura public.get_reservation_advance_policy() sin parámetros
--    para que el frontend consulte { "min_minutes": 30, "max_days": 30 }.
-- 3. Orden de ejecución BEFORE INSERT en public.reservas (orden alfabético PostgreSQL):
--    1° tr_a_check_user_reservation_restriction (HU023 - Bloqueo temporal por inasistencias)
--    2° tr_b_check_user_active_reservation_limit (HU024 - Límite de 2 reservas activas)
--    3° tr_c_check_reservation_duration (HU025 - Duración mínima 30 min y máxima 2 horas)
--    4° tr_d_check_reservation_advance (HU026 - Anticipación mínima 30 min y máxima 30 días)
--    5° tr_check_reserva_capacity (Capacidad del cubículo)
--    6° tr_check_reserva_overlap (HU012 - Solapamiento de horarios)
--    7° tr_handle_reserva_codigo_validacion (HU019 - Código único de validación)
--    8° tr_protect_reserva_attendance_fields (HU021/HU022 - Protección de asistencia)
-- 4. Protección en UPDATE:
--    - tr_d_check_reservation_advance se define sobre BEFORE INSERT OR UPDATE OF fecha, hora_inicio
--      para impedir mover una reserva existente a una fecha/hora fuera de política,
--      sin interferir con cancelaciones, confirmaciones, check-in/out ni No-Show.
-- ==============================================================================

BEGIN;

-- 1. Función interna centralizada con la política de anticipación (Puntos 5 y 24 - Preparada para HU040)
CREATE OR REPLACE FUNCTION public.get_reservation_advance_policy_config()
RETURNS TABLE (
  min_advance_minutes INT,
  max_advance_days INT
)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT 30 AS min_advance_minutes, 30 AS max_advance_days;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_advance_policy_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_reservation_advance_policy_config() FROM anon;
REVOKE ALL ON FUNCTION public.get_reservation_advance_policy_config() FROM authenticated;

-- 2. Función y Trigger BEFORE INSERT OR UPDATE OF fecha, hora_inicio en public.reservas (Puntos 2, 3, 6 a 13, 17 a 22, 25 y 26)
CREATE OR REPLACE FUNCTION public.check_reservation_advance_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_min_minutes INT;
  v_max_days INT;
  v_start_at TIMESTAMPTZ;
BEGIN
  IF NEW.fecha IS NULL OR NEW.hora_inicio IS NULL THEN
    RAISE EXCEPTION 'reservation_invalid_time_range: La fecha y hora de inicio de la reserva son obligatorias.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_invalid_time_range';
  END IF;

  -- 1. Obtener configuración centralizada (30 minutos mínimo, 30 días máximo)
  SELECT min_advance_minutes, max_advance_days
  INTO v_min_minutes, v_max_days
  FROM public.get_reservation_advance_policy_config()
  LIMIT 1;

  v_min_minutes := COALESCE(v_min_minutes, 30);
  v_max_days := COALESCE(v_max_days, 30);

  -- 2. Construir el instante real de inicio de la reserva en zona horaria America/El_Salvador (Puntos 2, 13 y 25)
  v_start_at := ((NEW.fecha + NEW.hora_inicio) AT TIME ZONE 'America/El_Salvador');

  -- 3. Rechazar reservas en una fecha u hora pasada (Punto 11)
  IF v_start_at < v_now THEN
    RAISE EXCEPTION 'reservation_start_in_past: No puedes crear una reserva en una fecha u hora pasada.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_start_in_past';
  END IF;

  -- 4. Validar anticipación mínima: inicio_reserva >= NOW() + 30 minutos (Puntos 3, 9 y 12)
  IF v_start_at < (v_now + make_interval(mins => v_min_minutes)) THEN
    RAISE EXCEPTION 'reservation_too_soon: La reserva debe realizarse con al menos 30 minutos de anticipación.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_too_soon';
  END IF;

  -- 5. Validar anticipación máxima: inicio_reserva <= NOW() + 30 días (Puntos 3, 10, 12 y 25)
  IF v_start_at > (v_now + make_interval(days => v_max_days)) THEN
    RAISE EXCEPTION 'reservation_too_far_in_advance: Solo puedes reservar con un máximo de 30 días de anticipación.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_too_far_in_advance';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_d_check_reservation_advance ON public.reservas;
CREATE TRIGGER tr_d_check_reservation_advance
  BEFORE INSERT OR UPDATE OF fecha, hora_inicio
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reservation_advance_before_insert();

-- 3. RPC segura de solo lectura para consultar la política de anticipación desde el frontend (Puntos 23 y 24)
CREATE OR REPLACE FUNCTION public.get_reservation_advance_policy()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_min_minutes INT;
  v_max_days INT;
BEGIN
  SELECT min_advance_minutes, max_advance_days
  INTO v_min_minutes, v_max_days
  FROM public.get_reservation_advance_policy_config()
  LIMIT 1;

  v_min_minutes := COALESCE(v_min_minutes, 30);
  v_max_days := COALESCE(v_max_days, 30);

  RETURN jsonb_build_object(
    'min_minutes', v_min_minutes,
    'max_days', v_max_days
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_advance_policy() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_reservation_advance_policy() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_reservation_advance_policy() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
