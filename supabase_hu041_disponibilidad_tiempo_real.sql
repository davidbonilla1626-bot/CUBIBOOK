-- =============================================================================
-- CUBIBOOK - HU041: DISPONIBILIDAD EN TIEMPO REAL
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu040_reglas_configurables.sql
--   (incluyendo HU012, HU025, HU026, HU027, HU033, HU034 y HU040).
-- Propósito:
--   1. Proveer un motor único y centralizado de consulta de disponibilidad real
--      en PostgreSQL mediante la RPC segura SECURITY DEFINER:
--      public.check_cubicle_realtime_availability(
--        p_cubiculo_id          UUID,
--        p_fecha                DATE,
--        p_hora_inicio          TIME,
--        p_hora_fin             TIME,
--        p_cantidad_estudiantes INT DEFAULT NULL
--      )
--   2. Reutilizar e integrar la capa común public.check_cubicle_unavailability(...)
--      de HU033/HU034 sin duplicar lógica de solapamiento de mantenimientos,
--      bloqueos administrativos ni reservas activas ('pending', 'confirmed').
--   3. Evaluar todas las condiciones operativas reales de CubiBook en zona horaria
--      America/El_Salvador usando el reloj del servidor NOW():
--      - Horario válido (hora_inicio < hora_fin)
--      - Estado físico del cubículo (cubiculos.estado: 'available', 'maintenance', 'disabled')
--      - Capacidad máxima real del cubículo en servidor (p_cantidad_estudiantes <= cubiculos.capacidad)
--      - Mantenimiento programado o activo (HU033)
--      - Bloqueo administrativo activo (HU034)
--      - Reservas activas ('pending', 'confirmed') con regla exacta de HU012:
--        requested_start < existing_end AND requested_end > existing_start
--        (ignorando 'cancelled' y 'completed')
--      - Reglas configurables de duración (HU025) y anticipación (HU026) leídas
--        dinámicamente desde public.system_settings (HU040) sin hardcodear valores.
--   4. Devolver siempre una estructura JSONB estable con códigos controlados:
--      - 'available'                  (allow_waitlist = false, label = 'Disponible')
--      - 'cubicle_disabled'           (allow_waitlist = false, label = 'No disponible')
--      - 'cubicle_maintenance_status' (allow_waitlist = false, label = 'Mantenimiento')
--      - 'maintenance_block'          (allow_waitlist = false, label = 'Mantenimiento')
--      - 'admin_block'                (allow_waitlist = false, label = 'Bloqueado')
--      - 'reservation_conflict'       (allow_waitlist = true,  label = 'Ocupado')
--      - 'capacity_exceeded'          (allow_waitlist = false, label = 'No disponible')
--      - 'invalid_schedule'           (allow_waitlist = false, label = 'No disponible')
--      - 'outside_booking_window'     (allow_waitlist = false, label = 'No disponible')
--   5. Garantizar que únicamente 'reservation_conflict' habilite allow_waitlist = true
--      (HU027 / HU041.11) y preservar la protección transaccional definitiva de HU012,
--      HU033 y HU034 al insertar reservas.
-- =============================================================================

BEGIN;

-- 1. RPC centralizada de disponibilidad en tiempo real (HU041.1 - HU041.12, HU041.15)
--    Reutiliza public.check_cubicle_unavailability(...) (HU033/HU034) y las funciones
--    de configuración de HU040 (get_reservation_duration_policy_config y
--    get_reservation_advance_policy_config).
CREATE OR REPLACE FUNCTION public.check_cubicle_realtime_availability(
  p_cubiculo_id          UUID,
  p_fecha                DATE,
  p_hora_inicio          TIME,
  p_hora_fin             TIME,
  p_cantidad_estudiantes INT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now              TIMESTAMPTZ := NOW();
  v_cubiculo         RECORD;
  v_phys_status      TEXT;
  v_start_at         TIMESTAMPTZ;
  v_end_at           TIMESTAMPTZ;
  v_duration         INTERVAL;
  v_min_dur_mins     INT;
  v_max_dur_mins     INT;
  v_min_adv_mins     INT;
  v_max_adv_days     INT;
  v_unavail          JSONB;
  v_unavail_reason   TEXT;
BEGIN
  -- 1. Validación de parámetros y orden cronológico básico (HU041.9)
  IF p_cubiculo_id IS NULL
     OR p_fecha IS NULL
     OR p_hora_inicio IS NULL
     OR p_hora_fin IS NULL
     OR p_hora_fin <= p_hora_inicio THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', 'La hora de finalización debe ser posterior a la hora de inicio.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 2. Consultar estado físico y capacidad real del cubículo en el servidor (HU041.7, HU041.8)
  SELECT
    c.id,
    c.codigo,
    c.nombre,
    c.capacidad,
    LOWER(TRIM(COALESCE(c.estado, 'available'))) AS estado
  INTO v_cubiculo
  FROM public.cubiculos c
  WHERE c.id = p_cubiculo_id;

  IF NOT FOUND OR v_cubiculo.id IS NULL THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_disabled',
      'reason', 'El cubículo solicitado no existe o no se encuentra disponible.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  v_phys_status := v_cubiculo.estado;

  IF v_phys_status IN ('disabled', 'inactivo', 'deshabilitado') THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_disabled',
      'reason', 'Este cubículo se encuentra deshabilitado para reservas.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_phys_status IN ('maintenance', 'mantenimiento') THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_maintenance_status',
      'reason', 'Este cubículo se encuentra actualmente en mantenimiento general.',
      'label', 'Mantenimiento',
      'allow_waitlist', false
    );
  END IF;

  -- 3. Validar capacidad real del cubículo si se envía p_cantidad_estudiantes (HU041.8)
  IF p_cantidad_estudiantes IS NOT NULL THEN
    IF p_cantidad_estudiantes < 1
       OR (v_cubiculo.capacidad IS NOT NULL AND p_cantidad_estudiantes > v_cubiculo.capacidad) THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'capacity_exceeded',
        'reason', FORMAT(
          'La cantidad de estudiantes (%s) supera la capacidad máxima del cubículo (%s personas).',
          p_cantidad_estudiantes,
          COALESCE(v_cubiculo.capacidad, 0)
        ),
        'label', 'No disponible',
        'allow_waitlist', false
      );
    END IF;
  END IF;

  -- 4. Construir intervalo solicitado en zona horaria oficial America/El_Salvador (HU041.9)
  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  -- 5. Reutilizar la capa común public.check_cubicle_unavailability (HU033 + HU034 + HU012)
  --    Prioridad interna:
  --      1° Mantenimiento programado/activo (HU033) -> code = 'maintenance_block', allow_waitlist = false
  --      2° Bloqueo administrativo activo (HU034)   -> code = 'admin_block', allow_waitlist = false
  --      3° Reserva activa ('pending', 'confirmed') -> code = 'reservation_conflict', allow_waitlist = true
  v_unavail := public.check_cubicle_unavailability(p_cubiculo_id, v_start_at, v_end_at);

  IF COALESCE((v_unavail->>'available')::BOOLEAN, true) = false THEN
    v_unavail_reason := COALESCE(v_unavail->>'reason', '');

    IF v_unavail_reason = 'maintenance' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'maintenance_block',
        'reason', 'El cubículo no está disponible en este horario por mantenimiento programado.',
        'label', 'Mantenimiento',
        'allow_waitlist', false
      );
    ELSIF v_unavail_reason = 'admin_block' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'admin_block',
        'reason', 'El cubículo se encuentra bloqueado administrativamente en este horario.',
        'label', 'Bloqueado',
        'allow_waitlist', false
      );
    ELSIF v_unavail_reason = 'reservation' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'reservation_conflict',
        'reason', 'El cubículo ya está reservado en este horario.',
        'label', 'Ocupado',
        'allow_waitlist', true
      );
    END IF;
  END IF;

  -- 6. Validar duración mínima y máxima desde HU040 public.system_settings (HU025 / HU041.10)
  SELECT min_duration_minutes, max_duration_minutes
  INTO v_min_dur_mins, v_max_dur_mins
  FROM public.get_reservation_duration_policy_config()
  LIMIT 1;

  v_min_dur_mins := COALESCE(v_min_dur_mins, 30);
  v_max_dur_mins := COALESCE(v_max_dur_mins, 120);
  v_duration := (p_hora_fin - p_hora_inicio);

  IF v_duration < make_interval(mins => v_min_dur_mins) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', FORMAT('La duración mínima permitida para una reserva es de %s minutos.', v_min_dur_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_duration > make_interval(mins => v_max_dur_mins) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', FORMAT('La duración máxima permitida para una reserva es de %s minutos.', v_max_dur_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 7. Validar ventana de anticipación mínima y máxima desde HU040 public.system_settings (HU026 / HU041.10)
  SELECT min_advance_minutes, max_advance_days
  INTO v_min_adv_mins, v_max_adv_days
  FROM public.get_reservation_advance_policy_config()
  LIMIT 1;

  v_min_adv_mins := COALESCE(v_min_adv_mins, 30);
  v_max_adv_days := COALESCE(v_max_adv_days, 30);

  IF v_start_at < v_now THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', 'No es posible reservar en una fecha u hora pasada.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_start_at < (v_now + make_interval(mins => v_min_adv_mins)) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', FORMAT('La reserva debe realizarse con al menos %s minutos de anticipación.', v_min_adv_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_start_at > (v_now + make_interval(days => v_max_adv_days)) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', FORMAT('Solo puedes reservar con un máximo de %s días de anticipación.', v_max_adv_days),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 8. Horario disponible para reserva (HU041.2)
  RETURN jsonb_build_object(
    'available', true,
    'code', 'available',
    'reason', NULL,
    'label', 'Disponible',
    'allow_waitlist', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
