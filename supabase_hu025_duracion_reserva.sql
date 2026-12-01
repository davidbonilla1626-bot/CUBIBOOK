-- ==============================================================================
-- CUBIBOOK - HU025: DURACIÓN MÍNIMA Y MÁXIMA DE UNA RESERVA
-- Establece y valida en PostgreSQL que toda reserva tenga una duración:
--   - Mínima: 30 minutos
--   - Máxima: 120 minutos (2 horas)
-- dentro del mismo día (hora_inicio < hora_fin, sin cruzar medianoche).
--
-- Reglas de arquitectura, seguridad e integración:
-- 1. Configuración centralizada en public.get_reservation_duration_policy_config():
--    - min_duration_minutes = 30
--    - max_duration_minutes = 120
--    (Preparada para HU040, revocada para clientes directos).
-- 2. RPC pública de solo lectura public.get_reservation_duration_policy() sin parámetros
--    para que el frontend consulte { "min_minutes": 30, "max_minutes": 120 }.
-- 3. Orden de ejecución BEFORE INSERT en public.reservas (orden alfabético PostgreSQL):
--    1° tr_a_check_user_reservation_restriction (HU023 - Bloqueo temporal por inasistencias)
--    2° tr_b_check_user_active_reservation_limit (HU024 - Límite de 2 reservas activas)
--    3° tr_c_check_reservation_duration (HU025 - Duración mínima 30 min y máxima 2 horas)
--    4° tr_check_reserva_capacity (Capacidad del cubículo)
--    5° tr_check_reserva_overlap (HU012 - Solapamiento de horarios)
--    6° tr_handle_reserva_codigo_validacion (HU019 - Código único de validación)
--    7° tr_protect_reserva_attendance_fields (HU021/HU022 - Protección de asistencia)
-- 4. Protección en UPDATE:
--    - tr_c_check_reservation_duration se define sobre BEFORE INSERT OR UPDATE OF hora_inicio, hora_fin
--      para impedir que una reserva válida sea modificada posteriormente a una duración inválida,
--      sin interferir con cancelaciones, confirmaciones, check-in/out ni No-Show.
-- 5. Se conserva intacta la constraint CHECK (hora_inicio < hora_fin) (reservas_horario_valido).
-- ==============================================================================

BEGIN;

-- 1. Función interna centralizada con la política de duración (Puntos 5 y 21 - Preparada para HU040)
CREATE OR REPLACE FUNCTION public.get_reservation_duration_policy_config()
RETURNS TABLE (
  min_duration_minutes INT,
  max_duration_minutes INT
)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT 30 AS min_duration_minutes, 120 AS max_duration_minutes;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_duration_policy_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_reservation_duration_policy_config() FROM anon;
REVOKE ALL ON FUNCTION public.get_reservation_duration_policy_config() FROM authenticated;

-- 2. Función y Trigger BEFORE INSERT OR UPDATE OF hora_inicio, hora_fin en public.reservas (Puntos 6 a 19, 22 y 23)
CREATE OR REPLACE FUNCTION public.check_reservation_duration_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_min_minutes INT;
  v_max_minutes INT;
  v_duration INTERVAL;
BEGIN
  -- 1. Validar presencia y orden cronológico dentro del mismo día (no permite cruzar medianoche ni iguales)
  IF NEW.hora_inicio IS NULL OR NEW.hora_fin IS NULL OR NEW.hora_fin <= NEW.hora_inicio THEN
    RAISE EXCEPTION 'reservation_invalid_time_range: La hora de finalización debe ser posterior a la hora de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_invalid_time_range';
  END IF;

  -- 2. Obtener configuración centralizada (30 min mínimo, 120 min máximo)
  SELECT min_duration_minutes, max_duration_minutes
  INTO v_min_minutes, v_max_minutes
  FROM public.get_reservation_duration_policy_config()
  LIMIT 1;

  v_min_minutes := COALESCE(v_min_minutes, 30);
  v_max_minutes := COALESCE(v_max_minutes, 120);

  -- 3. Calcular duración exacta como INTERVAL nativo de PostgreSQL a partir de las columnas TIME
  v_duration := (NEW.hora_fin - NEW.hora_inicio);

  -- 4. Validar duración mínima (30 minutos)
  IF v_duration < make_interval(mins => v_min_minutes) THEN
    RAISE EXCEPTION 'reservation_duration_too_short: La duración mínima de una reserva es de 30 minutos.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_duration_too_short';
  END IF;

  -- 5. Validar duración máxima (120 minutos / 2 horas)
  IF v_duration > make_interval(mins => v_max_minutes) THEN
    RAISE EXCEPTION 'reservation_duration_too_long: La duración máxima de una reserva es de 2 horas.'
      USING ERRCODE = '23514',
            DETAIL = 'reservation_duration_too_long';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_c_check_reservation_duration ON public.reservas;
CREATE TRIGGER tr_c_check_reservation_duration
  BEFORE INSERT OR UPDATE OF hora_inicio, hora_fin
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reservation_duration_before_insert();

-- 3. RPC segura de solo lectura para consultar la política de duración desde el frontend (Puntos 20 y 21)
CREATE OR REPLACE FUNCTION public.get_reservation_duration_policy()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_min_minutes INT;
  v_max_minutes INT;
BEGIN
  SELECT min_duration_minutes, max_duration_minutes
  INTO v_min_minutes, v_max_minutes
  FROM public.get_reservation_duration_policy_config()
  LIMIT 1;

  v_min_minutes := COALESCE(v_min_minutes, 30);
  v_max_minutes := COALESCE(v_max_minutes, 120);

  RETURN jsonb_build_object(
    'min_minutes', v_min_minutes,
    'max_minutes', v_max_minutes
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_duration_policy() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_reservation_duration_policy() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_reservation_duration_policy() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
