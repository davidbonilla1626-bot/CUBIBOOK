-- =============================================================================
-- CUBIBOOK - HU036: EXPEDIENTE / RESUMEN DEL ESTUDIANTE PARA ADMINISTRADOR
-- =============================================================================
-- Propósito:
--   1. Proveer a los administradores una consulta consolidada y sin N+1 del
--      expediente académico-operativo de un estudiante dentro de CubiBook mediante
--      la RPC segura:
--      public.get_admin_student_record(
--        p_user_id    UUID,
--        p_start_date DATE DEFAULT NULL,
--        p_end_date   DATE DEFAULT NULL
--      )
--   2. Incluir únicamente datos de identidad existentes y necesarios para la
--      gestión de CubiBook (user_id, nombre, nombres, apellidos, email, codigo,
--      rol, fecha de registro), sin exponer contraseñas, tokens ni metadata
--      sensible de auth.users.
--   3. Calcular KPIs del estudiante:
--      - total_reservations, pending, confirmed, completed, cancelled
--      - no_show basado estrictamente en no_show_at IS NOT NULL
--      - checked_in_count y checked_out_count
--      - reserved_hours (horas reservadas válidas)
--      - active_reservations_count y active_reservations usando exactamente la
--        misma regla de HU024:
--        estado IN ('pending', 'confirmed')
--        AND ((fecha + hora_fin) AT TIME ZONE 'America/El_Salvador') > NOW()
--      - restrictions_count, has_active_restriction y active_restriction (HU023)
--   4. Incluir historial de reservas (más reciente primero), historial de
--      restricciones HU023, resumen de lista de espera HU027 y actividad de
--      public.activity_logs directamente vinculada al estudiante.
--   5. Proteger el acceso exclusivamente a administradores mediante public.is_admin()
--      sin generar registros de ruido en activity_logs al consultar el expediente.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.get_admin_student_record(
  p_user_id    UUID,
  p_start_date DATE DEFAULT NULL,
  p_end_date   DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                   TIMESTAMPTZ := NOW();
  v_profile_json          JSONB;
  v_has_admin_role        BOOLEAN := FALSE;
  v_has_student_role      BOOLEAN := FALSE;
  v_role                  TEXT := NULL;
  v_student_obj           JSONB;
  v_total_res             INT := 0;
  v_pending_res           INT := 0;
  v_confirmed_res         INT := 0;
  v_completed_res         INT := 0;
  v_cancelled_res         INT := 0;
  v_no_show_res           INT := 0;
  v_checked_in_res        INT := 0;
  v_checked_out_res       INT := 0;
  v_reserved_hours        NUMERIC(10,2) := 0;
  v_active_res_count      INT := 0;
  v_active_res_list       JSONB := '[]'::jsonb;
  v_reservations_list     JSONB := '[]'::jsonb;
  v_restrictions_count    INT := 0;
  v_active_restriction    JSONB := NULL;
  v_restrictions_list     JSONB := '[]'::jsonb;
  v_waitlist_summary      JSONB := jsonb_build_object(
    'total', 0,
    'waiting', 0,
    'notified', 0,
    'converted', 0,
    'cancelled', 0,
    'expired', 0
  );
  v_activity_list         JSONB := '[]'::jsonb;
BEGIN
  -- 1. Verificación estricta de rol administrador (HU036.10)
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'student_record_forbidden: Acceso denegado. Solo los administradores pueden consultar el expediente de un estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'student_record_forbidden';
  END IF;

  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'student_invalid_id: Debes proporcionar el identificador del usuario.'
      USING ERRCODE = '22023';
  END IF;

  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'student_record_invalid_date_range: La fecha final (%) no puede ser anterior a la fecha inicial (%).',
      p_end_date, p_start_date
      USING ERRCODE = '22007',
            DETAIL = 'student_record_invalid_date_range';
  END IF;

  -- 2. Obtener identidad básica desde public.profiles mediante to_jsonb(p) (sin exponer datos sensibles de auth.users
  --    y sin fallar si alguna columna opcional legacy como carnet o correo no existiera) (HU036.1, HU036.9)
  SELECT to_jsonb(p)
  INTO v_profile_json
  FROM public.profiles p
  WHERE p.id = p_user_id;

  IF v_profile_json IS NULL OR (v_profile_json ->> 'id') IS NULL THEN
    RAISE EXCEPTION 'student_not_found: No se encontró el estudiante solicitado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'student_not_found';
  END IF;

  -- 2.1 Resolver y validar rol desde la fuente canónica public.user_roles (columns: user_id, role, rol)
  --     Sin usar to_jsonb() y sin fallback silencioso a 'student'.
  SELECT
    COALESCE(
      BOOL_OR(
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('admin', 'administrador')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('admin', 'administrador')
      ),
      FALSE
    ),
    COALESCE(
      BOOL_OR(
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('student', 'estudiante')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('student', 'estudiante')
      ),
      FALSE
    )
  INTO v_has_admin_role, v_has_student_role
  FROM public.user_roles ur
  WHERE ur.user_id = p_user_id;

  IF v_has_admin_role OR NOT v_has_student_role THEN
    RAISE EXCEPTION 'student_record_target_not_student: El usuario solicitado no corresponde a un estudiante.'
      USING ERRCODE = '23514',
            DETAIL = 'student_record_target_not_student';
  END IF;

  v_role := 'student';

  v_student_obj := jsonb_build_object(
    'user_id', p_user_id,
    'nombre', COALESCE(
      NULLIF(TRIM(CONCAT_WS(' ', v_profile_json ->> 'nombres', v_profile_json ->> 'apellidos')), ''),
      NULLIF(TRIM(v_profile_json ->> 'nombre'), ''),
      NULLIF(TRIM(v_profile_json ->> 'full_name'), ''),
      'Estudiante'
    ),
    'nombres', NULLIF(TRIM(v_profile_json ->> 'nombres'), ''),
    'apellidos', NULLIF(TRIM(v_profile_json ->> 'apellidos'), ''),
    'email', COALESCE(
      NULLIF(TRIM(v_profile_json ->> 'email'), ''),
      NULLIF(TRIM(v_profile_json ->> 'correo'), '')
    ),
    'codigo', COALESCE(
      NULLIF(TRIM(v_profile_json ->> 'codigo'), ''),
      NULLIF(TRIM(v_profile_json ->> 'carnet'), ''),
      NULLIF(TRIM(v_profile_json ->> 'matricula'), '')
    ),
    'role', v_role,
    'created_at', v_profile_json -> 'created_at'
  );

  -- 3. KPIs de reservas y asistencia del estudiante (HU036.2, HU036.4)
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE r.estado = 'pending')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'confirmed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'completed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'cancelled')::INT,
    COUNT(*) FILTER (WHERE r.no_show_at IS NOT NULL)::INT,
    COUNT(*) FILTER (WHERE r.checked_in_at IS NOT NULL)::INT,
    COUNT(*) FILTER (WHERE r.checked_out_at IS NOT NULL)::INT,
    COALESCE(
      ROUND(
        SUM(
          CASE
            WHEN r.estado IN ('pending', 'confirmed', 'completed')
                 AND r.hora_fin > r.hora_inicio
            THEN EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0
            ELSE 0
          END
        )::NUMERIC,
        2
      ),
      0
    )
  INTO
    v_total_res,
    v_pending_res,
    v_confirmed_res,
    v_completed_res,
    v_cancelled_res,
    v_no_show_res,
    v_checked_in_res,
    v_checked_out_res,
    v_reserved_hours
  FROM public.reservas r
  WHERE r.user_id = p_user_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  -- 4. Reservas activas actuales según la regla exacta de HU024 (HU036.6):
  --    estado IN ('pending', 'confirmed') AND ((fecha + hora_fin) AT TIME ZONE 'America/El_Salvador') > NOW()
  SELECT
    COUNT(*)::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'cubiculo_id', r.cubiculo_id,
          'cubiculo_codigo', COALESCE(c.codigo, 'S/C'),
          'cubiculo_nombre', COALESCE(c.nombre, 'Cubículo'),
          'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
          'piso', COALESCE(
            f.nombre,
            CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
            'N/A'
          ),
          'fecha', r.fecha,
          'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
          'estado', r.estado,
          'cantidad_estudiantes', r.cantidad_estudiantes,
          'motivo', r.motivo,
          'checked_in_at', r.checked_in_at,
          'checked_out_at', r.checked_out_at,
          'created_at', r.created_at
        )
        ORDER BY r.fecha ASC, r.hora_inicio ASC
      ),
      '[]'::jsonb
    )
  INTO v_active_res_count, v_active_res_list
  FROM public.reservas r
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.user_id = p_user_id
    AND r.estado IN ('pending', 'confirmed')
    AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > v_now;

  -- 5. Historial completo de reservas del estudiante (más reciente primero) (HU036.3)
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'user_id', r.user_id,
          'cubiculo_id', r.cubiculo_id,
          'cubiculo_codigo', COALESCE(c.codigo, 'S/C'),
          'cubiculo_nombre', COALESCE(c.nombre, 'Cubículo'),
          'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
          'piso', COALESCE(
            f.nombre,
            CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
            'N/A'
          ),
          'fecha', r.fecha,
          'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
          'estado', r.estado,
          'cantidad_estudiantes', r.cantidad_estudiantes,
          'motivo', r.motivo,
          'checked_in_at', r.checked_in_at,
          'checked_out_at', r.checked_out_at,
          'no_show_at', r.no_show_at,
          'is_no_show', (r.no_show_at IS NOT NULL),
          'cancelled_at', r.cancelled_at,
          'cancelled_by', r.cancelled_by,
          'cancellation_reason', r.cancellation_reason,
          'cancellation_note', r.cancellation_note,
          'cancelled_by_role', CASE
            WHEN r.estado = 'cancelled' THEN
              CASE
                WHEN r.cancelled_by IS NOT NULL AND r.cancelled_by <> r.user_id THEN 'admin'
                WHEN r.cancellation_reason IN ('policy_violation', 'operational_reason', 'administrative_decision', 'unconfirmed_timeout') THEN 'admin'
                ELSE 'student'
              END
            ELSE NULL
          END,
          'duration_hours', CASE
            WHEN r.hora_fin > r.hora_inicio
            THEN ROUND((EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0)::NUMERIC, 2)
            ELSE 0
          END,
          'created_at', r.created_at
        )
        ORDER BY r.fecha DESC, r.hora_inicio DESC, r.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_reservations_list
  FROM public.reservas r
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.user_id = p_user_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  -- 6. Restricciones históricas y restricción activa actual (HU023 / HU036.5)
  SELECT
    COUNT(*)::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', ur.id,
          'user_id', ur.user_id,
          'reason', ur.reason,
          'source', ur.source,
          'no_show_count', ur.no_show_count,
          'starts_at', ur.starts_at,
          'ends_at', ur.ends_at,
          'created_at', ur.created_at,
          'is_active', (ur.starts_at <= v_now AND ur.ends_at > v_now)
        )
        ORDER BY ur.created_at DESC, ur.ends_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_restrictions_count, v_restrictions_list
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id;

  SELECT
    jsonb_build_object(
      'id', ur.id,
      'user_id', ur.user_id,
      'reason', ur.reason,
      'source', ur.source,
      'no_show_count', ur.no_show_count,
      'starts_at', ur.starts_at,
      'ends_at', ur.ends_at,
      'created_at', ur.created_at,
      'is_active', true
    )
  INTO v_active_restriction
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id
    AND ur.starts_at <= v_now
    AND ur.ends_at > v_now
  ORDER BY ur.ends_at DESC
  LIMIT 1;

  -- 7. Resumen de Lista de Espera HU027 (HU036.7)
  SELECT
    jsonb_build_object(
      'total', COUNT(*)::INT,
      'waiting', COUNT(*) FILTER (WHERE w.status = 'waiting')::INT,
      'notified', COUNT(*) FILTER (WHERE w.status = 'notified')::INT,
      'converted', COUNT(*) FILTER (WHERE w.status = 'converted')::INT,
      'cancelled', COUNT(*) FILTER (WHERE w.status = 'cancelled')::INT,
      'expired', COUNT(*) FILTER (WHERE w.status = 'expired')::INT
    )
  INTO v_waitlist_summary
  FROM public.reservation_waitlist w
  WHERE w.user_id = p_user_id;

  -- 8. Actividad / Auditoría directamente relacionada con el estudiante (HU036.8)
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', al.id,
          'user_id', al.user_id,
          'user_email', al.user_email,
          'accion', al.accion,
          'entidad', al.entidad,
          'entidad_id', al.entidad_id,
          'detalles', COALESCE(al.detalles, '{}'::jsonb),
          'created_at', al.created_at
        )
        ORDER BY al.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_activity_list
  FROM public.activity_logs al
  WHERE (
    al.user_id = p_user_id
    OR (al.detalles ->> 'user_id' = p_user_id::TEXT)
    OR (al.detalles ->> 'restricted_user_id' = p_user_id::TEXT)
    OR (al.detalles ->> 'notified_user_id' = p_user_id::TEXT)
    OR (
      LOWER(al.entidad) IN ('reserva', 'reservas')
      AND EXISTS (
        SELECT 1
        FROM public.reservas r
        WHERE r.id::TEXT = al.entidad_id
          AND r.user_id = p_user_id
      )
    )
  )
  AND (p_start_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
  AND (p_end_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  RETURN jsonb_build_object(
    'student', v_student_obj,
    'filters', jsonb_build_object(
      'start_date', p_start_date,
      'end_date', p_end_date,
      'timezone', 'America/El_Salvador'
    ),
    'summary', jsonb_build_object(
      'total_reservations', v_total_res,
      'pending', v_pending_res,
      'confirmed', v_confirmed_res,
      'completed', v_completed_res,
      'cancelled', v_cancelled_res,
      'no_show', v_no_show_res,
      'checked_in_count', v_checked_in_res,
      'checked_out_count', v_checked_out_res,
      'reserved_hours', v_reserved_hours,
      'active_reservations_count', v_active_res_count,
      'restrictions_count', v_restrictions_count,
      'has_active_restriction', (v_active_restriction IS NOT NULL),
      'active_restriction', v_active_restriction
    ),
    'active_reservations', v_active_res_list,
    'reservations', v_reservations_list,
    'restrictions', v_restrictions_list,
    'waitlist_summary', v_waitlist_summary,
    'activity_logs', v_activity_list
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_student_record(UUID, DATE, DATE) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_student_record(UUID, DATE, DATE) TO authenticated;

COMMIT;
