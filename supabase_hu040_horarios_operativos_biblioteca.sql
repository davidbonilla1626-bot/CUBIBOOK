-- =============================================================================
-- CUBIBOOK - HU040 (MEJORA): VALIDACIÓN INTEGRAL DE HORARIOS OPERATIVOS Y FERIADOS
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu045_locker_maintenance.sql
--   (incluyendo HU025, HU026, HU027, HU033, HU034, HU040, HU041, HU044 y HU045).
-- Propósito:
--   1. Reutilizar public.system_settings (HU040) sin crear tablas duplicadas,
--      incorporando la regla estructurada 'library_operating_hours' (JSONB):
--      - Lunes a viernes: 07:00–20:00 (habilitado por defecto)
--      - Sábados:         08:00–14:00 (habilitado por defecto)
--      - Domingos:        cerrado por defecto (enabled = false)
--      - Feriados / cierres especiales de jornada completa: arreglo 'holidays'
--      - Zona horaria oficial: America/El_Salvador
--      (Los bloqueos parciales por cubículo/franja siguen gestionándose con HU034).
--   2. Exponer funciones y RPCs seguras SECURITY DEFINER:
--      - public.get_library_operating_hours_policy()
--      - public.evaluate_library_operating_hours(p_fecha, p_hora_inicio, p_hora_fin, p_policy)
--      - public.update_library_operating_hours(p_policy JSONB)
--   3. Aplicar validación estricta en PostgreSQL:
--      - Trigger BEFORE INSERT OR UPDATE OF fecha, hora_inicio, hora_fin en public.reservas
--      - Trigger BEFORE INSERT OR UPDATE OF fecha, hora_inicio, hora_fin en public.reservation_waitlist
--      - Integración en public.check_cubicle_realtime_availability (HU041/HU044)
--      - Integración en public.promote_next_waitlist_candidate (HU027/HU044)
--      - Integración en public.get_available_lockers_count (HU044/HU045)
--   4. Garantizar que al modificar horarios o agregar feriados NO se cancelen ni
--      modifiquen reservas existentes, informando al administrador cuántas y cuáles
--      reservas activas futuras quedan fuera del nuevo horario.
-- =============================================================================

BEGIN;

-- 1. Ampliar de forma segura e idempotente las restricciones de public.system_settings (HU040)
ALTER TABLE public.system_settings
  DROP CONSTRAINT IF EXISTS system_settings_allowed_keys_check;

ALTER TABLE public.system_settings
  ADD CONSTRAINT system_settings_allowed_keys_check CHECK (
    key IN (
      'reservation_min_duration_minutes',
      'reservation_max_duration_minutes',
      'reservation_min_advance_minutes',
      'reservation_max_advance_days',
      'max_active_reservations_per_user',
      'no_show_threshold',
      'no_show_restriction_days',
      'waitlist_claim_minutes',
      'library_operating_hours'
    )
  );

ALTER TABLE public.system_settings
  DROP CONSTRAINT IF EXISTS system_settings_value_type_check;

ALTER TABLE public.system_settings
  ADD CONSTRAINT system_settings_value_type_check CHECK (
    value_type IN ('integer', 'json')
  );

ALTER TABLE public.system_settings
  DROP CONSTRAINT IF EXISTS system_settings_category_check;

ALTER TABLE public.system_settings
  ADD CONSTRAINT system_settings_category_check CHECK (
    category IN ('reservations', 'no_show', 'waitlist', 'operating_hours')
  );

ALTER TABLE public.system_settings
  DROP CONSTRAINT IF EXISTS system_settings_json_number_check;

ALTER TABLE public.system_settings
  ADD CONSTRAINT system_settings_json_number_check CHECK (
    (value_type = 'integer' AND jsonb_typeof(value) = 'number')
    OR (value_type = 'json' AND jsonb_typeof(value) = 'object')
  );

-- 2. Semilla idempotente de horarios operativos de biblioteca en public.system_settings
DO $$
BEGIN
  PERFORM set_config('cubibook.settings_rpc_active', 'true', true);

  INSERT INTO public.system_settings (
    key,
    value,
    value_type,
    category,
    label,
    description,
    updated_at
  )
  VALUES (
    'library_operating_hours',
    jsonb_build_object(
      'timezone', 'America/El_Salvador',
      'weekdays', jsonb_build_object(
        'enabled', true,
        'open', '07:00',
        'close', '20:00'
      ),
      'saturday', jsonb_build_object(
        'enabled', true,
        'open', '08:00',
        'close', '14:00'
      ),
      'sunday', jsonb_build_object(
        'enabled', false,
        'open', '08:00',
        'close', '14:00'
      ),
      'holidays', '[]'::jsonb
    ),
    'json',
    'operating_hours',
    'Horario operativo de biblioteca y feriados',
    'Define los horarios de apertura y cierre de la biblioteca para reservas (lunes a viernes, sábados, domingos) y los feriados o cierres especiales de día completo en zona horaria America/El_Salvador (HU040).',
    NOW()
  )
  ON CONFLICT (key) DO NOTHING;

  PERFORM set_config('cubibook.settings_rpc_active', 'false', true);
END $$;

-- 3. RPC pública de solo lectura para consultar la política vigente de horarios de biblioteca
CREATE OR REPLACE FUNCTION public.get_library_operating_hours_policy()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_rec      RECORD;
  v_raw      JSONB;
  v_weekdays JSONB;
  v_saturday JSONB;
  v_sunday   JSONB;
  v_holidays JSONB;
BEGIN
  SELECT s.value, s.updated_at, s.updated_by
  INTO v_rec
  FROM public.system_settings s
  WHERE s.key = 'library_operating_hours'
  LIMIT 1;

  v_raw := CASE
    WHEN v_rec.value IS NOT NULL AND jsonb_typeof(v_rec.value) = 'object' THEN v_rec.value
    ELSE '{}'::jsonb
  END;

  v_weekdays := jsonb_build_object(
    'enabled', COALESCE((v_raw #>> '{weekdays,enabled}')::BOOLEAN, true),
    'open', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{weekdays,open}', '')) FROM 1 FOR 5), ''), '07:00'),
    'close', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{weekdays,close}', '')) FROM 1 FOR 5), ''), '20:00')
  );

  v_saturday := jsonb_build_object(
    'enabled', COALESCE((v_raw #>> '{saturday,enabled}')::BOOLEAN, true),
    'open', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{saturday,open}', '')) FROM 1 FOR 5), ''), '08:00'),
    'close', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{saturday,close}', '')) FROM 1 FOR 5), ''), '14:00')
  );

  v_sunday := jsonb_build_object(
    'enabled', COALESCE((v_raw #>> '{sunday,enabled}')::BOOLEAN, false),
    'open', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{sunday,open}', '')) FROM 1 FOR 5), ''), '08:00'),
    'close', COALESCE(NULLIF(SUBSTRING(TRIM(COALESCE(v_raw #>> '{sunday,close}', '')) FROM 1 FOR 5), ''), '14:00')
  );

  v_holidays := CASE
    WHEN v_raw ? 'holidays' AND jsonb_typeof(v_raw -> 'holidays') = 'array' THEN v_raw -> 'holidays'
    ELSE '[]'::jsonb
  END;

  RETURN jsonb_build_object(
    'timezone', 'America/El_Salvador',
    'weekdays', v_weekdays,
    'saturday', v_saturday,
    'sunday', v_sunday,
    'holidays', v_holidays,
    'updated_at', v_rec.updated_at,
    'updated_by', v_rec.updated_by
  );
EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object(
    'timezone', 'America/El_Salvador',
    'weekdays', jsonb_build_object('enabled', true, 'open', '07:00', 'close', '20:00'),
    'saturday', jsonb_build_object('enabled', true, 'open', '08:00', 'close', '14:00'),
    'sunday', jsonb_build_object('enabled', false, 'open', '08:00', 'close', '14:00'),
    'holidays', '[]'::jsonb,
    'updated_at', NULL,
    'updated_by', NULL
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_library_operating_hours_policy() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_library_operating_hours_policy() TO anon, authenticated;

-- 4. Evaluador centralizado de horarios operativos de biblioteca en America/El_Salvador
CREATE OR REPLACE FUNCTION public.evaluate_library_operating_hours(
  p_fecha       DATE,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin    TIME DEFAULT NULL,
  p_policy      JSONB DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_policy       JSONB;
  v_date_iso     TEXT;
  v_date_label   TEXT;
  v_holiday_item JSONB;
  v_holiday_name TEXT := NULL;
  v_isodow       INT;
  v_day_key      TEXT;
  v_day_cfg      JSONB;
  v_enabled      BOOLEAN;
  v_open_str     TEXT;
  v_close_str    TEXT;
  v_open_time    TIME;
  v_close_time   TIME;
BEGIN
  IF p_fecha IS NULL THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', false,
      'code', 'invalid_schedule',
      'reason', 'La fecha de la reserva es obligatoria.'
    );
  END IF;

  v_policy := CASE
    WHEN p_policy IS NOT NULL AND jsonb_typeof(p_policy) = 'object' THEN p_policy
    ELSE public.get_library_operating_hours_policy()
  END;

  v_date_iso := TO_CHAR(p_fecha, 'YYYY-MM-DD');
  v_date_label := TO_CHAR(p_fecha, 'DD/MM/YYYY');

  -- 1. Verificar feriados o cierres especiales registrados (día completo cerrado)
  IF v_policy ? 'holidays' AND jsonb_typeof(v_policy -> 'holidays') = 'array' THEN
    FOR v_holiday_item IN
      SELECT value FROM jsonb_array_elements(v_policy -> 'holidays')
    LOOP
      IF jsonb_typeof(v_holiday_item) = 'object'
         AND TRIM(COALESCE(v_holiday_item ->> 'date', '')) = v_date_iso THEN
        v_holiday_name := COALESCE(
          NULLIF(TRIM(COALESCE(v_holiday_item ->> 'name', v_holiday_item ->> 'reason', '')), ''),
          'Feriado registrado'
        );
        RETURN jsonb_build_object(
          'valid', false,
          'is_open_day', false,
          'code', 'library_closed_holiday',
          'holiday_name', v_holiday_name,
          'open_time', NULL,
          'close_time', NULL,
          'reason', FORMAT(
            'La biblioteca permanece cerrada el %s por feriado o cierre especial (%s).',
            v_date_label,
            v_holiday_name
          )
        );
      END IF;
    END LOOP;
  END IF;

  -- 2. Determinar configuración según día de la semana (1=Lunes..5=Viernes, 6=Sábado, 7=Domingo)
  v_isodow := EXTRACT(ISODOW FROM p_fecha)::INT;
  IF v_isodow BETWEEN 1 AND 5 THEN
    v_day_key := 'weekdays';
  ELSIF v_isodow = 6 THEN
    v_day_key := 'saturday';
  ELSE
    v_day_key := 'sunday';
  END IF;

  v_day_cfg := COALESCE(v_policy -> v_day_key, '{}'::jsonb);
  v_enabled := COALESCE(
    (v_day_cfg ->> 'enabled')::BOOLEAN,
    CASE WHEN v_day_key = 'sunday' THEN false ELSE true END
  );

  IF NOT v_enabled THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', false,
      'code', 'library_closed_day',
      'day_key', v_day_key,
      'open_time', NULL,
      'close_time', NULL,
      'reason', CASE
        WHEN v_day_key = 'sunday' THEN 'La biblioteca permanece cerrada los domingos.'
        WHEN v_day_key = 'saturday' THEN 'La biblioteca permanece cerrada los sábados según el horario vigente.'
        ELSE 'La biblioteca permanece cerrada en el día seleccionado según el horario vigente.'
      END
    );
  END IF;

  v_open_str := COALESCE(
    NULLIF(SUBSTRING(TRIM(COALESCE(v_day_cfg ->> 'open', '')) FROM 1 FOR 5), ''),
    CASE WHEN v_day_key = 'weekdays' THEN '07:00' ELSE '08:00' END
  );
  v_close_str := COALESCE(
    NULLIF(SUBSTRING(TRIM(COALESCE(v_day_cfg ->> 'close', '')) FROM 1 FOR 5), ''),
    CASE WHEN v_day_key = 'weekdays' THEN '20:00' ELSE '14:00' END
  );

  v_open_time := v_open_str::TIME;
  v_close_time := v_close_str::TIME;

  -- Si solo se consulta apertura del día sin rango horario específico
  IF p_hora_inicio IS NULL AND p_hora_fin IS NULL THEN
    RETURN jsonb_build_object(
      'valid', true,
      'is_open_day', true,
      'code', 'valid',
      'day_key', v_day_key,
      'open_time', v_open_str,
      'close_time', v_close_str,
      'reason', NULL
    );
  END IF;

  IF p_hora_inicio IS NULL OR p_hora_fin IS NULL OR p_hora_fin <= p_hora_inicio THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', true,
      'code', 'invalid_schedule',
      'day_key', v_day_key,
      'open_time', v_open_str,
      'close_time', v_close_str,
      'reason', 'La hora de finalización debe ser posterior a la hora de inicio.'
    );
  END IF;

  -- 3. Validar que todo el intervalo [p_hora_inicio, p_hora_fin] esté dentro de [v_open_time, v_close_time]
  IF p_hora_inicio < v_open_time THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', true,
      'code', 'outside_operating_hours',
      'day_key', v_day_key,
      'open_time', v_open_str,
      'close_time', v_close_str,
      'reason', FORMAT(
        'El horario solicitado inicia antes de la apertura de biblioteca (%s a %s).',
        v_open_str,
        v_close_str
      )
    );
  END IF;

  IF p_hora_inicio >= v_close_time THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', true,
      'code', 'outside_operating_hours',
      'day_key', v_day_key,
      'open_time', v_open_str,
      'close_time', v_close_str,
      'reason', FORMAT(
        'El horario solicitado es posterior al cierre de biblioteca (%s a %s).',
        v_open_str,
        v_close_str
      )
    );
  END IF;

  IF p_hora_fin > v_close_time THEN
    RETURN jsonb_build_object(
      'valid', false,
      'is_open_day', true,
      'code', 'outside_operating_hours',
      'day_key', v_day_key,
      'open_time', v_open_str,
      'close_time', v_close_str,
      'reason', FORMAT(
        'La reserva finaliza después del horario de cierre de biblioteca (%s a %s).',
        v_open_str,
        v_close_str
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'valid', true,
    'is_open_day', true,
    'code', 'valid',
    'day_key', v_day_key,
    'open_time', v_open_str,
    'close_time', v_close_str,
    'reason', NULL
  );
END;
$$;

REVOKE ALL ON FUNCTION public.evaluate_library_operating_hours(DATE, TIME, TIME, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.evaluate_library_operating_hours(DATE, TIME, TIME, JSONB) TO authenticated;

-- 5. Asegurar que get_admin_system_settings() mantenga orden y compatibilidad con las reglas enteras y la política JSON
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
            WHEN 'operating_hours' THEN 4
            ELSE 5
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
            WHEN 'library_operating_hours' THEN 9
            ELSE 10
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

-- 6. RPC administrativa para configurar horarios de biblioteca y feriados sin cancelar reservas existentes (Req. 7 y 10)
CREATE OR REPLACE FUNCTION public.update_library_operating_hours(
  p_policy JSONB
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid        UUID := auth.uid();
  v_now              TIMESTAMPTZ := NOW();
  v_min_dur_mins     INT;
  v_existing         RECORD;
  v_day_key          TEXT;
  v_day_obj          JSONB;
  v_enabled          BOOLEAN;
  v_open_str         TEXT;
  v_close_str        TEXT;
  v_open_time        TIME;
  v_close_time       TIME;
  v_clean_days       JSONB := '{}'::jsonb;
  v_holidays_in      JSONB;
  v_hol_item         JSONB;
  v_hol_date_str     TEXT;
  v_hol_date         DATE;
  v_hol_name         TEXT;
  v_seen_dates       TEXT[] := ARRAY[]::TEXT[];
  v_clean_holidays   JSONB := '[]'::jsonb;
  v_new_policy       JSONB;
  v_updated          RECORD;
  v_affected_count   INT := 0;
  v_affected_list    JSONB := '[]'::jsonb;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'system_settings_forbidden: Acceso denegado. Solo un administrador puede configurar el horario operativo de la biblioteca.'
      USING ERRCODE = '42501',
            DETAIL = 'system_settings_forbidden';
  END IF;

  IF p_policy IS NULL OR jsonb_typeof(p_policy) <> 'object' THEN
    RAISE EXCEPTION 'setting_invalid_type: La configuración de horario operativo debe enviarse como un objeto JSON válido.'
      USING ERRCODE = '22023',
            DETAIL = 'setting_invalid_type';
  END IF;

  v_min_dur_mins := public.get_system_setting_int('reservation_min_duration_minutes', 30);

  -- Validar cada bloque horario: weekdays, saturday, sunday
  FOREACH v_day_key IN ARRAY ARRAY['weekdays', 'saturday', 'sunday']
  LOOP
    v_day_obj := p_policy -> v_day_key;
    IF v_day_obj IS NULL OR jsonb_typeof(v_day_obj) <> 'object' THEN
      RAISE EXCEPTION 'setting_invalid_type: Falta la configuración válida para "%".', v_day_key
        USING ERRCODE = '22023',
              DETAIL = 'setting_invalid_type';
    END IF;

    IF jsonb_typeof(v_day_obj -> 'enabled') <> 'boolean' THEN
      RAISE EXCEPTION 'setting_invalid_type: El estado habilitado/cerrado de "%" debe ser booleano.', v_day_key
        USING ERRCODE = '22023',
              DETAIL = 'setting_invalid_type';
    END IF;

    v_enabled := (v_day_obj ->> 'enabled')::BOOLEAN;
    v_open_str := COALESCE(
      NULLIF(TRIM(COALESCE(v_day_obj ->> 'open', '')), ''),
      CASE WHEN v_day_key = 'weekdays' THEN '07:00' ELSE '08:00' END
    );
    v_close_str := COALESCE(
      NULLIF(TRIM(COALESCE(v_day_obj ->> 'close', '')), ''),
      CASE WHEN v_day_key = 'weekdays' THEN '20:00' ELSE '14:00' END
    );

    IF v_open_str !~ '^([01]\d|2[0-3]):[0-5]\d$' OR v_close_str !~ '^([01]\d|2[0-3]):[0-5]\d$' THEN
      RAISE EXCEPTION 'setting_invalid_schedule: Las horas de apertura y cierre deben tener formato HH:MM válido (00:00 a 23:59).'
        USING ERRCODE = '23514',
              DETAIL = 'setting_invalid_schedule';
    END IF;

    v_open_time := v_open_str::TIME;
    v_close_time := v_close_str::TIME;

    IF v_enabled THEN
      IF v_close_time <= v_open_time THEN
        RAISE EXCEPTION 'setting_invalid_schedule: La hora de cierre (%) debe ser posterior a la hora de apertura (%).', v_close_str, v_open_str
          USING ERRCODE = '23514',
                DETAIL = 'setting_invalid_schedule';
      END IF;

      IF (v_close_time - v_open_time) < make_interval(mins => v_min_dur_mins) THEN
        RAISE EXCEPTION 'setting_out_of_range: La jornada habilitada (% a %) no puede ser menor que la duración mínima de reserva (% min).',
          v_open_str, v_close_str, v_min_dur_mins
          USING ERRCODE = '23514',
                DETAIL = 'setting_out_of_range';
      END IF;
    END IF;

    v_clean_days := v_clean_days || jsonb_build_object(
      v_day_key,
      jsonb_build_object(
        'enabled', v_enabled,
        'open', v_open_str,
        'close', v_close_str
      )
    );
  END LOOP;

  -- Validar lista de feriados / cierres especiales de día completo
  v_holidays_in := COALESCE(p_policy -> 'holidays', '[]'::jsonb);
  IF jsonb_typeof(v_holidays_in) <> 'array' THEN
    RAISE EXCEPTION 'setting_invalid_type: La lista de feriados debe ser un arreglo válido.'
      USING ERRCODE = '22023',
            DETAIL = 'setting_invalid_type';
  END IF;

  IF jsonb_array_length(v_holidays_in) > 200 THEN
    RAISE EXCEPTION 'setting_out_of_range: Se permite registrar un máximo de 200 feriados o cierres especiales.'
      USING ERRCODE = '23514',
            DETAIL = 'setting_out_of_range';
  END IF;

  FOR v_hol_item IN
    SELECT value FROM jsonb_array_elements(v_holidays_in)
  LOOP
    IF jsonb_typeof(v_hol_item) <> 'object' THEN
      RAISE EXCEPTION 'setting_invalid_type: Cada feriado debe contener fecha y motivo.'
        USING ERRCODE = '22023',
              DETAIL = 'setting_invalid_type';
    END IF;

    v_hol_date_str := TRIM(COALESCE(v_hol_item ->> 'date', ''));
    IF v_hol_date_str !~ '^\d{4}-\d{2}-\d{2}$' THEN
      RAISE EXCEPTION 'setting_invalid_holiday: La fecha del feriado "%" no tiene formato YYYY-MM-DD válido.', v_hol_date_str
        USING ERRCODE = '23514',
              DETAIL = 'setting_invalid_holiday';
    END IF;

    BEGIN
      v_hol_date := v_hol_date_str::DATE;
      IF TO_CHAR(v_hol_date, 'YYYY-MM-DD') <> v_hol_date_str THEN
        RAISE EXCEPTION 'invalid_calendar_date';
      END IF;
    EXCEPTION WHEN OTHERS THEN
      RAISE EXCEPTION 'setting_invalid_holiday: La fecha del feriado "%" no existe en el calendario.', v_hol_date_str
        USING ERRCODE = '23514',
              DETAIL = 'setting_invalid_holiday';
    END;

    v_hol_name := TRIM(COALESCE(v_hol_item ->> 'name', v_hol_item ->> 'reason', ''));
    IF LENGTH(v_hol_name) < 2 OR LENGTH(v_hol_name) > 120 THEN
      RAISE EXCEPTION 'setting_invalid_holiday: El nombre o motivo del feriado (%) debe tener entre 2 y 120 caracteres.', v_hol_date_str
        USING ERRCODE = '23514',
              DETAIL = 'setting_invalid_holiday';
    END IF;

    IF NOT (v_hol_date_str = ANY(v_seen_dates)) THEN
      v_seen_dates := array_append(v_seen_dates, v_hol_date_str);
      v_clean_holidays := v_clean_holidays || jsonb_build_array(
        jsonb_build_object(
          'date', v_hol_date_str,
          'name', v_hol_name
        )
      );
    END IF;
  END LOOP;

  -- Ordenar feriados cronológicamente
  SELECT COALESCE(
    jsonb_agg(elem ORDER BY (elem ->> 'date') ASC),
    '[]'::jsonb
  )
  INTO v_clean_holidays
  FROM jsonb_array_elements(v_clean_holidays) AS elem;

  v_new_policy := jsonb_build_object(
    'timezone', 'America/El_Salvador',
    'weekdays', v_clean_days -> 'weekdays',
    'saturday', v_clean_days -> 'saturday',
    'sunday', v_clean_days -> 'sunday',
    'holidays', v_clean_holidays
  );

  SELECT *
  INTO v_existing
  FROM public.system_settings s
  WHERE s.key = 'library_operating_hours'
  FOR UPDATE;

  PERFORM set_config('cubibook.settings_rpc_active', 'true', true);

  IF FOUND AND v_existing.key IS NOT NULL THEN
    UPDATE public.system_settings
    SET value = v_new_policy,
        updated_by = v_admin_uid,
        updated_at = v_now
    WHERE key = 'library_operating_hours'
    RETURNING * INTO v_updated;
  ELSE
    INSERT INTO public.system_settings (
      key,
      value,
      value_type,
      category,
      label,
      description,
      updated_by,
      updated_at
    )
    VALUES (
      'library_operating_hours',
      v_new_policy,
      'json',
      'operating_hours',
      'Horario operativo de biblioteca y feriados',
      'Define los horarios de apertura y cierre de la biblioteca para reservas y los feriados o cierres especiales en America/El_Salvador (HU040).',
      v_admin_uid,
      v_now
    )
    RETURNING * INTO v_updated;
  END IF;

  PERFORM set_config('cubibook.settings_rpc_active', 'false', true);

  -- Detectar reservas activas/futuras afectadas SIN cancelarlas ni modificarlas (Req. 10)
  WITH affected AS (
    SELECT
      r.id,
      r.codigo_validacion,
      r.fecha,
      SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5) AS hora_inicio,
      SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5) AS hora_fin,
      r.estado,
      c.codigo AS cubiculo_codigo,
      c.nombre AS cubiculo_nombre,
      public.evaluate_library_operating_hours(r.fecha, r.hora_inicio, r.hora_fin, v_new_policy) AS eval_res
    FROM public.reservas r
    LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
    WHERE r.estado IN ('pending', 'confirmed')
      AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > v_now
  ),
  filtered AS (
    SELECT *
    FROM affected
    WHERE COALESCE((eval_res ->> 'valid')::BOOLEAN, true) = false
    ORDER BY fecha ASC, hora_inicio ASC
  )
  SELECT
    COUNT(*)::INT,
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'id', f.id,
            'codigo_validacion', f.codigo_validacion,
            'fecha', f.fecha,
            'hora_inicio', f.hora_inicio,
            'hora_fin', f.hora_fin,
            'estado', f.estado,
            'cubiculo_codigo', f.cubiculo_codigo,
            'cubiculo_nombre', f.cubiculo_nombre,
            'code', f.eval_res ->> 'code',
            'reason', f.eval_res ->> 'reason'
          )
        )
        FROM (SELECT * FROM filtered LIMIT 20) f
      ),
      '[]'::jsonb
    )
  INTO v_affected_count, v_affected_list
  FROM filtered;

  -- Registrar auditoría en public.activity_logs (HU016 / HU040 / HU043)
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
    'library_operating_hours',
    jsonb_build_object(
      'description', 'Se actualizó el horario operativo de biblioteca y catálogo de feriados (HU040).',
      'key', 'library_operating_hours',
      'label', v_updated.label,
      'category', v_updated.category,
      'old_value', COALESCE(v_existing.value, '{}'::jsonb),
      'new_value', v_updated.value,
      'affected_reservations_count', v_affected_count,
      'updated_by', v_admin_uid,
      'updated_at', v_updated.updated_at
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'key', v_updated.key,
    'policy', v_updated.value || jsonb_build_object(
      'updated_by', v_updated.updated_by,
      'updated_at', v_updated.updated_at
    ),
    'old_value', COALESCE(v_existing.value, '{}'::jsonb),
    'affected_reservations_count', v_affected_count,
    'affected_reservations', v_affected_list,
    'updated_by', v_updated.updated_by,
    'updated_at', v_updated.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_library_operating_hours(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_library_operating_hours(JSONB) TO authenticated;

-- 7. Trigger en public.reservas: rechazar nuevas reservas o cambios de fecha/hora fuera del horario operativo
--    NOTA Req. 10: Se define sobre BEFORE INSERT OR UPDATE OF fecha, hora_inicio, hora_fin
--    para NO bloquear confirmaciones, check-in/check-out, No-Show ni cancelaciones de reservas existentes.
CREATE OR REPLACE FUNCTION public.check_reservation_operating_hours_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_eval JSONB;
  v_code TEXT;
  v_msg  TEXT;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.fecha IS NOT DISTINCT FROM OLD.fecha
       AND NEW.hora_inicio IS NOT DISTINCT FROM OLD.hora_inicio
       AND NEW.hora_fin IS NOT DISTINCT FROM OLD.hora_fin THEN
      RETURN NEW;
    END IF;
  END IF;

  v_eval := public.evaluate_library_operating_hours(NEW.fecha, NEW.hora_inicio, NEW.hora_fin, NULL);

  IF COALESCE((v_eval ->> 'valid')::BOOLEAN, false) = false THEN
    v_code := COALESCE(v_eval ->> 'code', 'outside_operating_hours');
    v_msg  := COALESCE(v_eval ->> 'reason', 'El horario solicitado está fuera del horario operativo de biblioteca.');

    RAISE EXCEPTION '%: %', v_code, v_msg
      USING ERRCODE = '23514',
            DETAIL = v_code;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_c2_check_reservation_operating_hours ON public.reservas;
CREATE TRIGGER tr_c2_check_reservation_operating_hours
  BEFORE INSERT OR UPDATE OF fecha, hora_inicio, hora_fin
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reservation_operating_hours_before_write();

-- 8. Trigger en public.reservation_waitlist: impedir inscribirse en lista de espera fuera del horario operativo
CREATE OR REPLACE FUNCTION public.check_waitlist_operating_hours_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_eval JSONB;
  v_code TEXT;
  v_msg  TEXT;
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF NEW.fecha IS NOT DISTINCT FROM OLD.fecha
       AND NEW.hora_inicio IS NOT DISTINCT FROM OLD.hora_inicio
       AND NEW.hora_fin IS NOT DISTINCT FROM OLD.hora_fin THEN
      RETURN NEW;
    END IF;
  END IF;

  v_eval := public.evaluate_library_operating_hours(NEW.fecha, NEW.hora_inicio, NEW.hora_fin, NULL);

  IF COALESCE((v_eval ->> 'valid')::BOOLEAN, false) = false THEN
    v_code := COALESCE(v_eval ->> 'code', 'outside_operating_hours');
    v_msg  := COALESCE(v_eval ->> 'reason', 'El horario solicitado está fuera del horario operativo de biblioteca.');

    RAISE EXCEPTION '%: %', v_code, v_msg
      USING ERRCODE = '23514',
            DETAIL = v_code;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_b2_check_waitlist_operating_hours ON public.reservation_waitlist;
CREATE TRIGGER tr_b2_check_waitlist_operating_hours
  BEFORE INSERT OR UPDATE OF fecha, hora_inicio, hora_fin
  ON public.reservation_waitlist
  FOR EACH ROW
  EXECUTE FUNCTION public.check_waitlist_operating_hours_before_write();

-- 9. Integración con Disponibilidad en Tiempo Real (HU041 + HU044 + Horarios Operativos HU040)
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
  v_hours_eval       JSONB;
  v_hours_code       TEXT;
  v_start_at         TIMESTAMPTZ;
  v_end_at           TIMESTAMPTZ;
  v_duration         INTERVAL;
  v_min_dur_mins     INT;
  v_max_dur_mins     INT;
  v_min_adv_mins     INT;
  v_max_adv_days     INT;
  v_unavail          JSONB;
  v_unavail_reason   TEXT;
  v_lockers_info     JSONB;
  v_avail_lockers    INT := 0;
  v_req_lockers      INT := 1;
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

  -- 4. Validar horario operativo de biblioteca y feriados registrados (HU040)
  v_hours_eval := public.evaluate_library_operating_hours(p_fecha, p_hora_inicio, p_hora_fin, NULL);
  IF COALESCE((v_hours_eval ->> 'valid')::BOOLEAN, false) = false THEN
    v_hours_code := COALESCE(v_hours_eval ->> 'code', 'outside_operating_hours');
    RETURN jsonb_build_object(
      'available', false,
      'code', v_hours_code,
      'reason', COALESCE(v_hours_eval ->> 'reason', 'El horario solicitado está fuera del horario operativo de biblioteca.'),
      'label', CASE
        WHEN v_hours_code IN ('library_closed_day', 'library_closed_holiday') THEN 'Biblioteca cerrada'
        ELSE 'Fuera de horario'
      END,
      'allow_waitlist', false
    );
  END IF;

  -- 5. Construir intervalo solicitado en zona horaria oficial America/El_Salvador (HU041.9)
  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  -- 6. Reutilizar la capa común public.check_cubicle_unavailability (HU033 + HU034 + HU012)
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

  -- 7. Validar duración mínima y máxima desde HU040 public.system_settings (HU025 / HU041.10)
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

  -- 8. Validar ventana de anticipación mínima y máxima desde HU040 public.system_settings (HU026 / HU041.10)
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

  -- 9. Validar casilleros operativos disponibles en el horario solicitado (HU044.5, HU044.11)
  v_req_lockers := GREATEST(1, COALESCE(p_cantidad_estudiantes, 1));
  v_lockers_info := public.get_available_lockers_count(p_fecha, p_hora_inicio, p_hora_fin, NULL);
  v_avail_lockers := COALESCE((v_lockers_info ->> 'available_lockers')::INT, 0);

  IF v_avail_lockers < v_req_lockers THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'insufficient_lockers',
      'reason', FORMAT(
        'No hay suficientes casilleros disponibles para esta cantidad de estudiantes. Estudiantes: %s | Casilleros disponibles: %s.',
        v_req_lockers,
        v_avail_lockers
      ),
      'label', 'Casilleros insuficientes',
      'allow_waitlist', false,
      'required_lockers', v_req_lockers,
      'available_lockers', v_avail_lockers
    );
  END IF;

  -- 10. Cubículo y casilleros operativos disponibles dentro del horario de biblioteca
  RETURN jsonb_build_object(
    'available', true,
    'code', 'available',
    'reason', NULL,
    'label', 'Disponible',
    'allow_waitlist', false,
    'required_lockers', v_req_lockers,
    'available_lockers', v_avail_lockers
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) TO authenticated;

-- 10. Integración con Casilleros Vinculados a Reservas (HU044 + HU045 + Horarios Operativos HU040)
CREATE OR REPLACE FUNCTION public.get_available_lockers_count(
  p_fecha              DATE,
  p_hora_inicio        TIME,
  p_hora_fin           TIME,
  p_exclude_reserva_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_start_at       TIMESTAMPTZ;
  v_end_at         TIMESTAMPTZ;
  v_hours_eval     JSONB;
  v_within_hours   BOOLEAN := false;
  v_total          INT := 0;
  v_maintenance    INT := 0;
  v_out_of_service INT := 0;
  v_operational    INT := 0;
  v_assigned_slot  INT := 0;
  v_available      INT := 0;
BEGIN
  IF p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL OR p_hora_fin <= p_hora_inicio THEN
    RETURN jsonb_build_object(
      'total_lockers', 0,
      'operational_lockers', 0,
      'maintenance_lockers', 0,
      'out_of_service_lockers', 0,
      'assigned_in_slot', 0,
      'available_lockers', 0,
      'reservable_lockers', 0,
      'within_operating_hours', false,
      'operating_hours_code', 'invalid_schedule',
      'operating_hours_reason', 'La hora de finalización debe ser posterior a la hora de inicio.'
    );
  END IF;

  v_hours_eval := public.evaluate_library_operating_hours(p_fecha, p_hora_inicio, p_hora_fin, NULL);
  v_within_hours := COALESCE((v_hours_eval ->> 'valid')::BOOLEAN, false);

  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (
      WHERE LOWER(TRIM(l.status)) <> 'out_of_service'
        AND public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
    )::INT,
    COUNT(*) FILTER (
      WHERE LOWER(TRIM(l.status)) = 'out_of_service'
    )::INT,
    COUNT(*) FILTER (
      WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
    )::INT,
    COUNT(*) FILTER (
      WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
        AND EXISTS (
          SELECT 1
          FROM public.reservation_lockers rl
          JOIN public.reservas r ON r.id = rl.reserva_id
          WHERE rl.locker_id = l.id
            AND rl.released_at IS NULL
            AND (p_exclude_reserva_id IS NULL OR rl.reserva_id <> p_exclude_reserva_id)
            AND LOWER(TRIM(COALESCE(r.estado, ''))) IN ('pending', 'confirmed')
            AND r.checked_out_at IS NULL
            AND r.no_show_at IS NULL
            AND v_start_at < rl.end_at
            AND v_end_at > rl.start_at
        )
    )::INT
  INTO
    v_total,
    v_maintenance,
    v_out_of_service,
    v_operational,
    v_assigned_slot
  FROM public.lockers l;

  v_available := GREATEST(0, v_operational - v_assigned_slot);

  RETURN jsonb_build_object(
    'total_lockers', v_total,
    'operational_lockers', v_operational,
    'maintenance_lockers', v_maintenance,
    'out_of_service_lockers', v_out_of_service,
    'assigned_in_slot', v_assigned_slot,
    'available_lockers', v_available,
    'reservable_lockers', CASE WHEN v_within_hours THEN v_available ELSE 0 END,
    'within_operating_hours', v_within_hours,
    'operating_hours_code', v_hours_eval ->> 'code',
    'operating_hours_reason', v_hours_eval ->> 'reason'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_available_lockers_count(DATE, TIME, TIME, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_available_lockers_count(DATE, TIME, TIME, UUID) TO authenticated;

-- 11. Integración con Promoción FIFO de Lista de Espera (HU027 + HU044 + Horarios Operativos HU040)
CREATE OR REPLACE FUNCTION public.promote_next_waitlist_candidate(
  p_cubiculo_id UUID,
  p_fecha       DATE,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin    TIME DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                TIMESTAMPTZ := NOW();
  v_claim_minutes      INT;
  v_expired_rec        RECORD;
  v_candidate          RECORD;
  v_hours_eval         JSONB;
  v_cand_start_at      TIMESTAMPTZ;
  v_cand_end_at        TIMESTAMPTZ;
  v_unavail            JSONB;
  v_lockers_info       JSONB;
  v_avail_lockers      INT;
  v_last_blocked_start TIME := NULL;
  v_last_blocked_end   TIME := NULL;
  v_blocked_reason     TEXT := NULL;
  v_expires_at         TIMESTAMPTZ;
  v_promoted_id        UUID := NULL;
  v_promoted_user_id   UUID := NULL;
  v_expired_count      INT := 0;
BEGIN
  IF p_cubiculo_id IS NULL OR p_fecha IS NULL THEN
    RETURN jsonb_build_object('promoted', false, 'expired_count', 0);
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_waitlist_slot::' || p_cubiculo_id::TEXT || '::' || p_fecha::TEXT)
  );
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || p_cubiculo_id::TEXT)
  );

  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;

  IF v_claim_minutes IS NULL OR v_claim_minutes < 1 THEN
    RAISE EXCEPTION
      'waitlist_policy_invalid: La configuración de la ventana de lista de espera no es válida.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_policy_invalid';
  END IF;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  FOR v_expired_rec IN
    SELECT w.id, w.user_id, w.cubiculo_id, w.fecha, w.hora_inicio, w.hora_fin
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
      'SYSTEM_EXPIRED_WAITLIST_ENTRY',
      'reservation_waitlist',
      v_expired_rec.id::TEXT,
      jsonb_build_object(
        'description', 'El turno notificado en lista de espera expiró automáticamente tras ' || v_claim_minutes || ' minutos sin reclamo.',
        'waitlist_id', v_expired_rec.id,
        'user_id', v_expired_rec.user_id,
        'target_user_id', v_expired_rec.user_id,
        'cubiculo_id', v_expired_rec.cubiculo_id,
        'fecha', v_expired_rec.fecha,
        'hora_inicio', SUBSTRING(v_expired_rec.hora_inicio::TEXT FROM 1 FOR 5),
        'hora_fin', SUBSTRING(v_expired_rec.hora_fin::TEXT FROM 1 FOR 5),
        'old_status', 'notified',
        'new_status', 'expired',
        'old_value', jsonb_build_object('status', 'notified'),
        'new_value', jsonb_build_object('status', 'expired')
      )
    );
  END LOOP;

  FOR v_candidate IN
    SELECT
      w.id,
      w.user_id,
      w.cubiculo_id,
      w.fecha,
      w.hora_inicio,
      w.hora_fin,
      w.cantidad_estudiantes
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'waiting'
      AND (p_hora_inicio IS NULL OR p_hora_fin IS NULL OR (w.hora_inicio < p_hora_fin AND w.hora_fin > p_hora_inicio))
      AND ((w.fecha + w.hora_inicio) AT TIME ZONE 'America/El_Salvador') > v_now
    ORDER BY w.created_at ASC, w.id ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    IF v_last_blocked_start IS NOT NULL
       AND v_last_blocked_end IS NOT NULL
       AND v_candidate.hora_inicio = v_last_blocked_start
       AND v_candidate.hora_fin = v_last_blocked_end THEN
      CONTINUE;
    END IF;

    -- Verificar que el horario del candidato siga dentro del horario operativo / sin feriado sobrevenido
    v_hours_eval := public.evaluate_library_operating_hours(
      v_candidate.fecha,
      v_candidate.hora_inicio,
      v_candidate.hora_fin,
      NULL
    );
    IF COALESCE((v_hours_eval ->> 'valid')::BOOLEAN, false) = false THEN
      v_last_blocked_start := v_candidate.hora_inicio;
      v_last_blocked_end   := v_candidate.hora_fin;
      v_blocked_reason     := COALESCE(v_blocked_reason, v_hours_eval ->> 'code', 'outside_operating_hours');
      CONTINUE;
    END IF;

    v_cand_start_at := ((v_candidate.fecha + v_candidate.hora_inicio) AT TIME ZONE 'America/El_Salvador');
    v_cand_end_at   := ((v_candidate.fecha + v_candidate.hora_fin) AT TIME ZONE 'America/El_Salvador');

    v_unavail := public.check_cubicle_unavailability(
      v_candidate.cubiculo_id,
      v_cand_start_at,
      v_cand_end_at
    );

    IF NOT COALESCE((v_unavail ->> 'available')::BOOLEAN, false) THEN
      v_last_blocked_start := v_candidate.hora_inicio;
      v_last_blocked_end   := v_candidate.hora_fin;
      v_blocked_reason     := COALESCE(v_blocked_reason, v_unavail ->> 'reason');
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
      v_last_blocked_start := v_candidate.hora_inicio;
      v_last_blocked_end   := v_candidate.hora_fin;
      v_blocked_reason     := COALESCE(v_blocked_reason, 'notified_waitlist');
      CONTINUE;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.user_reservation_restrictions ur
      WHERE ur.user_id = v_candidate.user_id
        AND ur.status = 'active'
        AND ur.starts_at <= v_now
        AND ur.ends_at > v_now
    ) THEN
      CONTINUE;
    END IF;

    v_lockers_info := public.get_available_lockers_count(
      v_candidate.fecha,
      v_candidate.hora_inicio,
      v_candidate.hora_fin,
      NULL
    );
    v_avail_lockers := COALESCE((v_lockers_info ->> 'available_lockers')::INT, 0);

    IF v_avail_lockers < GREATEST(1, COALESCE(v_candidate.cantidad_estudiantes, 1)) THEN
      v_blocked_reason := COALESCE(v_blocked_reason, 'insufficient_lockers');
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
          'target_user_id', v_promoted_user_id,
          'cubiculo_id', v_candidate.cubiculo_id,
          'fecha', v_candidate.fecha,
          'hora_inicio', SUBSTRING(v_candidate.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(v_candidate.hora_fin::TEXT FROM 1 FOR 5),
          'claim_window_minutes', v_claim_minutes,
          'notified_at', v_now,
          'expires_at', v_expires_at,
          'old_status', 'waiting',
          'new_status', 'notified',
          'old_value', jsonb_build_object('status', 'waiting'),
          'new_value', jsonb_build_object('status', 'notified', 'expires_at', v_expires_at)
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
    'expired_count', v_expired_count,
    'blocked_reason', CASE WHEN v_promoted_id IS NULL THEN v_blocked_reason ELSE NULL END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
