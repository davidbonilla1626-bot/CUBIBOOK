-- ==============================================================================
-- CUBIBOOK - HU024: LÍMITE DE RESERVAS ACTIVAS POR ESTUDIANTE
-- Limita la cantidad de reservas activas/futuras simultáneas que puede mantener
-- un estudiante a un máximo inicial de 2 reservas.
--
-- Reglas de arquitectura, seguridad, concurrencia e integración:
-- 1. Configuración centralizada en public.get_active_reservation_policy_config():
--    - max_active_reservations = 2 (preparada para HU040, revocada para clientes).
-- 2. Definición exacta de reserva activa:
--    - estado IN ('pending', 'confirmed')
--    - ((fecha + hora_fin) AT TIME ZONE 'America/El_Salvador') > NOW()
--    (Excluye automáticamente cancelled, completed y reservas confirmed ya vencidas/No-Show).
-- 3. Orden de ejecución BEFORE INSERT en public.reservas (orden alfabético PostgreSQL):
--    1° tr_a_check_user_reservation_restriction (HU023 - Bloqueo temporal por inasistencias)
--    2° tr_b_check_user_active_reservation_limit (HU024 - Límite de 2 reservas activas)
--    3° tr_check_reserva_capacity (Capacidad del cubículo)
--    4° tr_check_reserva_overlap (HU012 - Solapamiento de horarios)
--    5° tr_handle_reserva_codigo_validacion (HU019 - Código único de validación)
--    6° tr_protect_reserva_attendance_fields (HU021/HU022 - Protección de asistencia)
-- 4. Concurrencia:
--    - pg_advisory_xact_lock(hashtext('cubibook_active_reservation_limit::' || NEW.user_id::TEXT))
--      adquirido ANTES de contar las reservas activas del estudiante.
-- 5. Consulta segura para el estudiante:
--    - public.get_my_active_reservation_limit() sin parámetros, basada exclusivamente en auth.uid().
-- ==============================================================================

BEGIN;

-- 1. Función centralizada con la configuración del límite de reservas activas (Puntos 23 y 24)
CREATE OR REPLACE FUNCTION public.get_active_reservation_policy_config()
RETURNS TABLE (
  max_active_reservations INT
)
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT 2 AS max_active_reservations;
$$;

REVOKE ALL ON FUNCTION public.get_active_reservation_policy_config() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_active_reservation_policy_config() FROM anon;
REVOKE ALL ON FUNCTION public.get_active_reservation_policy_config() FROM authenticated;

-- 2. Índice parcial optimizado por usuario para el conteo de reservas activas (sin usar NOW())
CREATE INDEX IF NOT EXISTS idx_reservas_user_active_lookup
  ON public.reservas (user_id, fecha, hora_fin)
  WHERE estado IN ('pending', 'confirmed');

-- 3. Función y Trigger BEFORE INSERT para hacer cumplir el límite de reservas activas (Puntos 5 a 18)
CREATE OR REPLACE FUNCTION public.check_user_active_reservation_limit_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_max_active INT;
  v_active_count INT := 0;
BEGIN
  IF NEW.user_id IS NULL THEN
    RETURN NEW;
  END IF;

  -- Solo aplicar cuando la reserva nueva nace en un estado activo ('pending' o 'confirmed')
  IF LOWER(TRIM(COALESCE(NEW.estado, 'pending'))) NOT IN ('pending', 'confirmed') THEN
    RETURN NEW;
  END IF;

  -- 1. Bloqueo transaccional por estudiante ANTES de contar para evitar condiciones de carrera (Punto 7)
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_active_reservation_limit::' || NEW.user_id::TEXT)
  );

  -- 2. Obtener límite configurado (2 reservas activas)
  SELECT max_active_reservations
  INTO v_max_active
  FROM public.get_active_reservation_policy_config()
  LIMIT 1;

  v_max_active := COALESCE(v_max_active, 2);

  -- 3. Contar reservas activas/futuras del propietario NEW.user_id cuyo horario no ha finalizado (Puntos 2 y 8)
  SELECT COUNT(*)::INT
  INTO v_active_count
  FROM public.reservas r
  WHERE r.user_id = NEW.user_id
    AND r.estado IN ('pending', 'confirmed')
    AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > v_now;

  -- 4. Si ya alcanzó o superó el límite (2 o más), rechazar el INSERT (Puntos 8, 9 y 27)
  IF v_active_count >= v_max_active THEN
    RAISE EXCEPTION 'active_reservation_limit_reached: Has alcanzado el límite de % reservas activas permitidas.', v_max_active
      USING ERRCODE = '42501',
            DETAIL = 'active_reservation_limit_reached';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_b_check_user_active_reservation_limit ON public.reservas;
CREATE TRIGGER tr_b_check_user_active_reservation_limit
  BEFORE INSERT ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_user_active_reservation_limit_before_insert();

-- 4. RPC segura para que el estudiante autenticado consulte su cupo actual usando auth.uid() (Punto 19)
CREATE OR REPLACE FUNCTION public.get_my_active_reservation_limit()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_max_active INT;
  v_active_count INT := 0;
  v_remaining INT := 0;
BEGIN
  SELECT max_active_reservations
  INTO v_max_active
  FROM public.get_active_reservation_policy_config()
  LIMIT 1;

  v_max_active := COALESCE(v_max_active, 2);

  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'limit', v_max_active,
      'active_count', 0,
      'remaining', v_max_active,
      'limit_reached', false
    );
  END IF;

  SELECT COUNT(*)::INT
  INTO v_active_count
  FROM public.reservas r
  WHERE r.user_id = v_uid
    AND r.estado IN ('pending', 'confirmed')
    AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > v_now;

  v_remaining := GREATEST(0, v_max_active - v_active_count);

  RETURN jsonb_build_object(
    'limit', v_max_active,
    'active_count', v_active_count,
    'remaining', v_remaining,
    'limit_reached', (v_active_count >= v_max_active)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_active_reservation_limit() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.get_my_active_reservation_limit() FROM anon;
GRANT EXECUTE ON FUNCTION public.get_my_active_reservation_limit() TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
