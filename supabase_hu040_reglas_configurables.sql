-- =============================================================================
-- CUBIBOOK - HU040: REGLAS CONFIGURABLES DEL SISTEMA
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu039_gestion_incidencias.sql
--   (incluyendo HU023, HU024, HU025, HU026, HU027).
-- Propósito:
--   1. Crear la tabla public.system_settings con las 8 reglas operativas
--      parametrizables del sistema (sin almacenar jamás secretos, tokens ni
--      credenciales - HU040.1, HU040.15):
--      - reservation_min_duration_minutes (default: 30)  -> HU025
--      - reservation_max_duration_minutes (default: 120) -> HU025
--      - reservation_min_advance_minutes  (default: 30)  -> HU026
--      - reservation_max_advance_days     (default: 30)  -> HU026
--      - max_active_reservations_per_user (default: 2)   -> HU024
--      - no_show_threshold                (default: 3)   -> HU023
--      - no_show_restriction_days         (default: 7)   -> HU023
--      - waitlist_claim_minutes           (default: 15)  -> HU027
--   2. Establecer una única fuente de verdad en PostgreSQL:
--      - Las funciones internas de política de HU023, HU024, HU025, HU026 y HU027
--        pasan a leer directamente de public.system_settings con fallback seguro.
--      - En HU027 (promote_next_waitlist_candidate y claim_waitlist_slot) se
--        elimina cualquier referencia textual hardcodeada a "15 minutos" para
--        usar el valor configurado de waitlist_claim_minutes.
--   3. Proveer funciones y RPCs seguras SECURITY DEFINER:
--      - public.get_system_setting_int(p_key TEXT, p_default INT) (interna)
--      - public.get_system_setting(p_key TEXT)
--      - public.get_admin_system_settings()
--      - public.update_system_setting(p_key TEXT, p_value JSONB)
--      - public.get_waitlist_policy()
--   4. Validar tipos, claves permitidas y rangos cruzados (min_duration <= max_duration)
--      y registrar auditoría ADMIN_UPDATED_SYSTEM_SETTING en public.activity_logs (HU016).
-- =============================================================================

BEGIN;

-- 1. Tabla public.system_settings (HU040.1, HU040.15)
CREATE TABLE IF NOT EXISTS public.system_settings (
  key TEXT PRIMARY KEY,
  value JSONB NOT NULL,
  value_type TEXT NOT NULL DEFAULT 'integer',
  category TEXT NOT NULL,
  label TEXT NOT NULL,
  description TEXT NULL,
  updated_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT system_settings_allowed_keys_check CHECK (
    key IN (
      'reservation_min_duration_minutes',
      'reservation_max_duration_minutes',
      'reservation_min_advance_minutes',
      'reservation_max_advance_days',
      'max_active_reservations_per_user',
      'no_show_threshold',
      'no_show_restriction_days',
      'waitlist_claim_minutes'
    )
  ),
  CONSTRAINT system_settings_value_type_check CHECK (
    value_type IN ('integer')
  ),
  CONSTRAINT system_settings_category_check CHECK (
    category IN ('reservations', 'no_show', 'waitlist')
  ),
  CONSTRAINT system_settings_json_number_check CHECK (
    jsonb_typeof(value) = 'number'
  )
);

-- 2. RLS y privilegios de tabla en public.system_settings (HU040.8)
ALTER TABLE public.system_settings ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.system_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.system_settings TO authenticated;

DROP POLICY IF EXISTS "system_settings_select_admin" ON public.system_settings;
CREATE POLICY "system_settings_select_admin"
  ON public.system_settings
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- 3. Trigger de protección de public.system_settings contra modificaciones directas o eliminación
CREATE OR REPLACE FUNCTION public.protect_system_settings()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'setting_delete_forbidden: Las reglas operativas del sistema no pueden eliminarse.'
      USING ERRCODE = '42501',
            DETAIL = 'setting_delete_forbidden';
  END IF;

  IF current_setting('cubibook.settings_rpc_active', true) IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'setting_rpc_required: La configuración del sistema solo puede actualizarse mediante la función administrativa oficial.'
      USING ERRCODE = '42501',
            DETAIL = 'setting_rpc_required';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_system_settings ON public.system_settings;
CREATE TRIGGER tr_protect_system_settings
  BEFORE INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_system_settings();

-- 4. Semilla inicial idempotente con los valores exactos auditados de HU023, HU024, HU025, HU026 y HU027 (HU040.2, HU040.4)
DO $$
BEGIN
  PERFORM set_config('cubibook.settings_rpc_active', 'true', true);

  INSERT INTO public.system_settings (key, value, value_type, category, label, description, updated_at)
  VALUES
    (
      'reservation_min_duration_minutes',
      to_jsonb(30),
      'integer',
      'reservations',
      'Duración mínima de reserva (minutos)',
      'Tiempo mínimo permitido para una reserva de cubículo en un mismo día (HU025).',
      NOW()
    ),
    (
      'reservation_max_duration_minutes',
      to_jsonb(120),
      'integer',
      'reservations',
      'Duración máxima de reserva (minutos)',
      'Tiempo máximo permitido para una reserva de cubículo en un mismo día (HU025).',
      NOW()
    ),
    (
      'reservation_min_advance_minutes',
      to_jsonb(30),
      'integer',
      'reservations',
      'Anticipación mínima para reservar (minutos)',
      'Minutos mínimos de anticipación respecto a la hora actual del servidor para registrar una reserva (HU026).',
      NOW()
    ),
    (
      'reservation_max_advance_days',
      to_jsonb(30),
      'integer',
      'reservations',
      'Anticipación máxima para reservar (días)',
      'Días máximos hacia adelante en los que un estudiante puede programar una reserva (HU026).',
      NOW()
    ),
    (
      'max_active_reservations_per_user',
      to_jsonb(2),
      'integer',
      'reservations',
      'Límite de reservas activas por estudiante',
      'Cantidad máxima de reservas activas o futuras simultáneas que puede mantener un estudiante (HU024).',
      NOW()
    ),
    (
      'no_show_threshold',
      to_jsonb(3),
      'integer',
      'no_show',
      'Umbral de inasistencias (No-Show) para restricción',
      'Cantidad de inasistencias acumuladas en los últimos 30 días que dispara una restricción temporal automática (HU023).',
      NOW()
    ),
    (
      'no_show_restriction_days',
      to_jsonb(7),
      'integer',
      'no_show',
      'Duración de restricción por No-Show (días)',
      'Cantidad de días de bloqueo temporal para crear nuevas reservas al alcanzar el umbral de inasistencias (HU023).',
      NOW()
    ),
    (
      'waitlist_claim_minutes',
      to_jsonb(15),
      'integer',
      'waitlist',
      'Tiempo para reclamar turno en lista de espera (minutos)',
      'Ventana de tiempo en minutos que tiene el estudiante notificado en lista de espera para reclamar el horario liberado (HU027).',
      NOW()
    )
  ON CONFLICT (key) DO NOTHING;

  PERFORM set_config('cubibook.settings_rpc_active', 'false', true);
END $$;

-- 5. Funciones de lectura de configuración desde PostgreSQL (HU040.3, HU040.6)
CREATE OR REPLACE FUNCTION public.get_system_setting_int(
  p_key     TEXT,
  p_default INT
)
RETURNS INT
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_raw JSONB;
  v_val INT;
BEGIN
  SELECT s.value
  INTO v_raw
  FROM public.system_settings s
  WHERE s.key = LOWER(TRIM(COALESCE(p_key, '')));

  IF v_raw IS NULL OR jsonb_typeof(v_raw) <> 'number' THEN
    RETURN p_default;
  END IF;

  v_val := (v_raw #>> '{}')::INT;
  IF v_val IS NULL OR v_val <= 0 THEN
    RETURN p_default;
  END IF;

  RETURN v_val;
EXCEPTION WHEN OTHERS THEN
  RETURN p_default;
END;
$$;

REVOKE ALL ON FUNCTION public.get_system_setting_int(TEXT, INT) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.get_system_setting(
  p_key TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_key TEXT := LOWER(TRIM(COALESCE(p_key, '')));
  v_rec       RECORD;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'system_settings_forbidden: Acceso denegado. Solo los administradores pueden consultar configuraciones del sistema.'
      USING ERRCODE = '42501',
            DETAIL = 'system_settings_forbidden';
  END IF;

  SELECT s.key, s.value, s.value_type, s.category, s.label, s.description, s.updated_by, s.updated_at
  INTO v_rec
  FROM public.system_settings s
  WHERE s.key = v_clean_key;

  IF NOT FOUND OR v_rec.key IS NULL THEN
    RAISE EXCEPTION 'setting_unknown_key: La clave de configuración solicitada no existe (%).', v_clean_key
      USING ERRCODE = '22023',
            DETAIL = 'setting_unknown_key';
  END IF;

  RETURN jsonb_build_object(
    'key', v_rec.key,
    'value', v_rec.value,
    'value_type', v_rec.value_type,
    'category', v_rec.category,
    'label', v_rec.label,
    'description', v_rec.description,
    'updated_by', v_rec.updated_by,
    'updated_at', v_rec.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_system_setting(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_system_setting(TEXT) TO authenticated;

-- 6. RPC administrativa para listar todas las reglas configurables agrupadas (HU040.8, HU040.10)
CREATE OR REPLACE FUNCTION public.get_admin_system_settings()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_items JSONB := '[]'::jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'system_settings_forbidden: Acceso denegado. Solo los administradores pueden consultar las reglas configurables del sistema.'
      USING ERRCODE = '42501',
            DETAIL = 'system_settings_forbidden';
  END IF;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'key', s.key,
          'value', s.value,
          'value_type', s.value_type,
          'category', s.category,
          'label', s.label,
          'description', s.description,
          'updated_by', s.updated_by,
          'updated_by_name', CASE
            WHEN s.updated_by IS NOT NULL THEN COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
              NULLIF(TRIM(p.nombre), ''),
              NULLIF(TRIM(p.email), ''),
              'Administrador'
            )
            ELSE NULL
          END,
          'updated_at', s.updated_at
        )
        ORDER BY
          CASE s.category
            WHEN 'reservations' THEN 1
            WHEN 'no_show' THEN 2
            WHEN 'waitlist' THEN 3
            ELSE 4
          END ASC,
          CASE s.key
            WHEN 'reservation_min_duration_minutes' THEN 1
            WHEN 'reservation_max_duration_minutes' THEN 2
            WHEN 'reservation_min_advance_minutes' THEN 3
            WHEN 'reservation_max_advance_days' THEN 4
            WHEN 'max_active_reservations_per_user' THEN 5
            WHEN 'no_show_threshold' THEN 6
            WHEN 'no_show_restriction_days' THEN 7
            WHEN 'waitlist_claim_minutes' THEN 8
            ELSE 9
          END ASC
      ),
      '[]'::jsonb
    )
  INTO v_items
  FROM public.system_settings s
  LEFT JOIN public.profiles p ON p.id = s.updated_by;

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_system_settings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_system_settings() TO authenticated;

-- 7. RPC administrativa para actualizar una regla configurable con validación fuerte y auditoría (HU040.5, HU040.7, HU040.9)
CREATE OR REPLACE FUNCTION public.update_system_setting(
  p_key   TEXT,
  p_value JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid    UUID := auth.uid();
  v_now          TIMESTAMPTZ := NOW();
  v_clean_key    TEXT := LOWER(TRIM(COALESCE(p_key, '')));
  v_existing     RECORD;
  v_raw_text     TEXT;
  v_int_val      INT;
  v_other_dur    INT;
  v_updated      RECORD;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'system_settings_forbidden: Acceso denegado. Solo un administrador puede modificar las reglas del sistema.'
      USING ERRCODE = '42501',
            DETAIL = 'system_settings_forbidden';
  END IF;

  IF v_clean_key = '' OR v_clean_key NOT IN (
    'reservation_min_duration_minutes',
    'reservation_max_duration_minutes',
    'reservation_min_advance_minutes',
    'reservation_max_advance_days',
    'max_active_reservations_per_user',
    'no_show_threshold',
    'no_show_restriction_days',
    'waitlist_claim_minutes'
  ) THEN
    RAISE EXCEPTION 'setting_unknown_key: La clave de configuración "%" no está permitida.', v_clean_key
      USING ERRCODE = '22023',
            DETAIL = 'setting_unknown_key';
  END IF;

  IF p_value IS NULL OR jsonb_typeof(p_value) <> 'number' THEN
    RAISE EXCEPTION 'setting_invalid_type: El valor para "%" debe ser un número entero válido.', v_clean_key
      USING ERRCODE = '22023',
            DETAIL = 'setting_invalid_type';
  END IF;

  v_raw_text := TRIM(COALESCE(p_value #>> '{}', ''));
  IF v_raw_text !~ '^-?\d+$' THEN
    RAISE EXCEPTION 'setting_invalid_type: El valor para "%" debe ser un número entero sin decimales.', v_clean_key
      USING ERRCODE = '22023',
            DETAIL = 'setting_invalid_type';
  END IF;

  v_int_val := v_raw_text::INT;

  SELECT *
  INTO v_existing
  FROM public.system_settings s
  WHERE s.key = v_clean_key
  FOR UPDATE;

  IF NOT FOUND OR v_existing.key IS NULL THEN
    RAISE EXCEPTION 'setting_unknown_key: No se encontró el registro de configuración "%".', v_clean_key
      USING ERRCODE = 'P0002',
            DETAIL = 'setting_unknown_key';
  END IF;

  -- Validaciones de rango por clave (HU040.5)
  IF v_clean_key = 'reservation_min_duration_minutes' THEN
    IF v_int_val < 15 OR v_int_val > 480 THEN
      RAISE EXCEPTION 'setting_out_of_range: La duración mínima debe estar entre 15 y 480 minutos.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;
    v_other_dur := public.get_system_setting_int('reservation_max_duration_minutes', 120);
    IF v_int_val > v_other_dur THEN
      RAISE EXCEPTION 'setting_out_of_range: La duración mínima (%) no puede superar la duración máxima actual (% min).', v_int_val, v_other_dur
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'reservation_max_duration_minutes' THEN
    IF v_int_val < 15 OR v_int_val > 480 THEN
      RAISE EXCEPTION 'setting_out_of_range: La duración máxima debe estar entre 15 y 480 minutos.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;
    v_other_dur := public.get_system_setting_int('reservation_min_duration_minutes', 30);
    IF v_int_val < v_other_dur THEN
      RAISE EXCEPTION 'setting_out_of_range: La duración máxima (%) no puede ser menor que la duración mínima actual (% min).', v_int_val, v_other_dur
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'reservation_min_advance_minutes' THEN
    IF v_int_val < 1 OR v_int_val > 1440 THEN
      RAISE EXCEPTION 'setting_out_of_range: La anticipación mínima debe estar entre 1 y 1440 minutos.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'reservation_max_advance_days' THEN
    IF v_int_val < 1 OR v_int_val > 365 THEN
      RAISE EXCEPTION 'setting_out_of_range: La anticipación máxima debe estar entre 1 y 365 días.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'max_active_reservations_per_user' THEN
    IF v_int_val < 1 OR v_int_val > 20 THEN
      RAISE EXCEPTION 'setting_out_of_range: El límite de reservas activas por estudiante debe estar entre 1 y 20.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'no_show_threshold' THEN
    IF v_int_val < 1 OR v_int_val > 20 THEN
      RAISE EXCEPTION 'setting_out_of_range: El umbral de inasistencias (No-Show) debe estar entre 1 y 20.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'no_show_restriction_days' THEN
    IF v_int_val < 1 OR v_int_val > 90 THEN
      RAISE EXCEPTION 'setting_out_of_range: Los días de restricción por No-Show deben estar entre 1 y 90.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;

  ELSIF v_clean_key = 'waitlist_claim_minutes' THEN
    IF v_int_val < 1 OR v_int_val > 180 THEN
      RAISE EXCEPTION 'setting_out_of_range: El tiempo para reclamar un turno de lista de espera debe estar entre 1 y 180 minutos.'
        USING ERRCODE = '23514',
              DETAIL = 'setting_out_of_range';
    END IF;
  END IF;

  PERFORM set_config('cubibook.settings_rpc_active', 'true', true);

  UPDATE public.system_settings
  SET value = to_jsonb(v_int_val),
      updated_by = v_admin_uid,
      updated_at = v_now
  WHERE key = v_clean_key
  RETURNING * INTO v_updated;

  PERFORM set_config('cubibook.settings_rpc_active', 'false', true);

  -- Registrar auditoría en public.activity_logs: ADMIN_UPDATED_SYSTEM_SETTING (HU040.9)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_uid,
    'ADMIN_UPDATED_SYSTEM_SETTING',
    'system_settings',
    v_updated.key,
    jsonb_build_object(
      'description', 'Se actualizó la regla del sistema "' || v_updated.label || '" (' || v_updated.key || ') de ' ||
                     (v_existing.value #>> '{}') || ' a ' || (v_updated.value #>> '{}') || '.',
      'key', v_updated.key,
      'label', v_updated.label,
      'category', v_updated.category,
      'old_value', v_existing.value,
      'new_value', v_updated.value,
      'updated_by', v_admin_uid,
      'updated_at', v_updated.updated_at
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'key', v_updated.key,
    'value', v_updated.value,
    'old_value', v_existing.value,
    'value_type', v_updated.value_type,
    'category', v_updated.category,
    'label', v_updated.label,
    'description', v_updated.description,
    'updated_by', v_updated.updated_by,
    'updated_at', v_updated.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_system_setting(TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_system_setting(TEXT, JSONB) TO authenticated;

-- 8. INTEGRACIÓN CON HU023 (No-Show threshold & restriction days) COMO FUENTE ÚNICA (HU040.3, HU040.12)
CREATE OR REPLACE FUNCTION public.get_no_show_policy_config()
RETURNS TABLE (
  threshold INT,
  window_days INT,
  block_days INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    public.get_system_setting_int('no_show_threshold', 3) AS threshold,
    30 AS window_days,
    public.get_system_setting_int('no_show_restriction_days', 7) AS block_days;
$$;

REVOKE ALL ON FUNCTION public.get_no_show_policy_config() FROM PUBLIC, anon, authenticated;

-- 9. INTEGRACIÓN CON HU024 (Límite de reservas activas por estudiante) COMO FUENTE ÚNICA (HU040.3, HU040.11)
CREATE OR REPLACE FUNCTION public.get_active_reservation_policy_config()
RETURNS TABLE (
  max_active_reservations INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.get_system_setting_int('max_active_reservations_per_user', 2) AS max_active_reservations;
$$;

REVOKE ALL ON FUNCTION public.get_active_reservation_policy_config() FROM PUBLIC, anon, authenticated;

-- 10. INTEGRACIÓN CON HU025 (Duración mínima y máxima de reserva) COMO FUENTE ÚNICA (HU040.3, HU040.11)
CREATE OR REPLACE FUNCTION public.get_reservation_duration_policy_config()
RETURNS TABLE (
  min_duration_minutes INT,
  max_duration_minutes INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    public.get_system_setting_int('reservation_min_duration_minutes', 30) AS min_duration_minutes,
    public.get_system_setting_int('reservation_max_duration_minutes', 120) AS max_duration_minutes;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_duration_policy_config() FROM PUBLIC, anon, authenticated;

-- 11. INTEGRACIÓN CON HU026 (Anticipación mínima y máxima para reservar) COMO FUENTE ÚNICA (HU040.3, HU040.11)
CREATE OR REPLACE FUNCTION public.get_reservation_advance_policy_config()
RETURNS TABLE (
  min_advance_minutes INT,
  max_advance_days INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    public.get_system_setting_int('reservation_min_advance_minutes', 30) AS min_advance_minutes,
    public.get_system_setting_int('reservation_max_advance_days', 30) AS max_advance_days;
$$;

REVOKE ALL ON FUNCTION public.get_reservation_advance_policy_config() FROM PUBLIC, anon, authenticated;

-- 12. INTEGRACIÓN CON HU027 (Lista de espera: waitlist_claim_minutes sin '15' hardcodeado) (HU040.3, HU040.13)
CREATE OR REPLACE FUNCTION public.get_waitlist_policy_config()
RETURNS TABLE (
  claim_window_minutes INT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.get_system_setting_int('waitlist_claim_minutes', 15) AS claim_window_minutes;
$$;

REVOKE ALL ON FUNCTION public.get_waitlist_policy_config() FROM PUBLIC, anon, authenticated;

-- RPC pública mínima de solo lectura para consultar la ventana configurada de lista de espera (HU040.8)
CREATE OR REPLACE FUNCTION public.get_waitlist_policy()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_claim_minutes INT;
BEGIN
  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;

  v_claim_minutes := COALESCE(v_claim_minutes, 15);

  RETURN jsonb_build_object(
    'claim_minutes', v_claim_minutes
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_waitlist_policy() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_waitlist_policy() TO authenticated;

-- Actualizar promote_next_waitlist_candidate y claim_waitlist_slot para usar dinámicamente v_claim_minutes en textos y expiración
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

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_waitlist_slot::' || p_cubiculo_id::TEXT || '::' || p_fecha::TEXT)
  );

  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;
  v_claim_minutes := COALESCE(v_claim_minutes, 15);

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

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
      'El tiempo de ' || v_claim_minutes || ' minutos para reclamar el cubículo en lista de espera ha finalizado.',
      false
    )
    ON CONFLICT (waitlist_id, tipo)
    WHERE waitlist_id IS NOT NULL
      AND tipo IN ('waitlist_available', 'waitlist_expired')
    DO NOTHING;
  END LOOP;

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
    IF EXISTS (
      SELECT 1
      FROM public.user_reservation_restrictions ur
      WHERE ur.user_id = v_candidate.user_id
        AND ur.starts_at <= v_now
        AND ur.ends_at > v_now
    ) THEN
      CONTINUE;
    END IF;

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

    v_expires_at := v_now + make_interval(mins => v_claim_minutes);

    UPDATE public.reservation_waitlist
    SET status = 'notified',
        notified_at = v_now,
        expires_at = v_expires_at
    WHERE id = v_candidate.id
      AND status = 'waiting'
    RETURNING id, user_id INTO v_promoted_id, v_promoted_user_id;

    IF v_promoted_id IS NOT NULL THEN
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
        'El horario que esperabas acaba de quedar disponible. Tienes ' || v_claim_minutes || ' minutos para reservarlo.',
        false
      )
      ON CONFLICT (waitlist_id, tipo)
      WHERE waitlist_id IS NOT NULL
        AND tipo IN ('waitlist_available', 'waitlist_expired')
      DO NOTHING;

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
          'description', 'El sistema notificó disponibilidad de turno en lista de espera con ventana de ' || v_claim_minutes || ' minutos.',
          'waitlist_id', v_promoted_id,
          'notified_user_id', v_promoted_user_id,
          'cubiculo_id', v_candidate.cubiculo_id,
          'fecha', v_candidate.fecha,
          'hora_inicio', SUBSTRING(v_candidate.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(v_candidate.hora_fin::TEXT FROM 1 FOR 5),
          'claim_window_minutes', v_claim_minutes,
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
    'claim_window_minutes', v_claim_minutes,
    'expired_count', v_expired_count
  );
END;
$$;

REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM PUBLIC, anon, authenticated;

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
  v_claim_minutes INT;
  v_entry RECORD;
  v_new_reserva RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para reclamar tu turno.'
      USING ERRCODE = '42501';
  END IF;

  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;
  v_claim_minutes := COALESCE(v_claim_minutes, 15);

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

  IF v_entry.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'waitlist_forbidden_owner: No tienes permiso para reclamar la entrada de otro estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'waitlist_forbidden_owner';
  END IF;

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
      'El tiempo de ' || v_claim_minutes || ' minutos para reclamar el cubículo en lista de espera ha finalizado.',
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
      'message', 'Tu turno de ' || v_claim_minutes || ' minutos en la lista de espera ha expirado.'
    );
  END IF;

  IF v_entry.status <> 'notified' THEN
    RAISE EXCEPTION 'waitlist_not_notified: Esta entrada aún no tiene un turno habilitado para reclamar.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_not_notified';
  END IF;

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

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  UPDATE public.reservation_waitlist
  SET status = 'converted',
      converted_reservation_id = v_new_reserva.id
  WHERE id = v_entry.id;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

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

REVOKE ALL ON FUNCTION public.claim_waitlist_slot(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_waitlist_slot(UUID) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
