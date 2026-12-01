-- =============================================================================
-- CUBIBOOK - HU035: HISTORIAL COMPLETO DE CADA CUBÍCULO (PARA ADMINISTRADOR)
-- =============================================================================
-- Propósito:
--   1. Proveer a los administradores una consulta consolidada y sin N+1 del
--      historial completo de un cubículo específico mediante la RPC segura:
--      public.get_admin_cubicle_history(
--        p_cubiculo_id UUID,
--        p_start_date  DATE DEFAULT NULL,
--        p_end_date    DATE DEFAULT NULL,
--        p_event_type  TEXT DEFAULT 'all'
--      )
--   2. Incluir en una sola respuesta JSONB estructurada:
--      - cubicle: información general del cubículo (id, código, nombre, edificio,
--        piso, capacidad, estado actual, ubicación, área, descripción y recursos
--        actuales de HU029).
--      - summary: métricas históricas del cubículo (total reservas, pending,
--        confirmed, completed, cancelled, no_show con no_show_at IS NOT NULL,
--        horas reservadas históricas, mantenimientos registrados y bloqueos
--        administrativos registrados).
--      - reservations: historial de reservas ordenado del más reciente al más
--        antiguo con datos básicos del estudiante desde public.profiles,
--        check-in, check-out, No-Show y código de validación.
--      - maintenances: historial completo HU033 (incluyendo scheduled, active,
--        completed y cancelled para el administrador).
--      - admin_blocks: historial completo HU034 (incluyendo active y cancelled).
--      - activity_logs: eventos de public.activity_logs estrictamente vinculados
--        al cubículo consultado.
--   3. Soportar filtros por rango de fechas (p_start_date, p_end_date) y por tipo
--      de evento (p_event_type: 'all', 'reservations', 'maintenance',
--      'admin_block', 'activity').
--   4. Proteger el acceso exclusivamente a administradores con public.is_admin()
--      sin generar registros de ruido en activity_logs al consultar el historial.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.get_admin_cubicle_history(
  p_cubiculo_id UUID,
  p_start_date  DATE DEFAULT NULL,
  p_end_date    DATE DEFAULT NULL,
  p_event_type  TEXT DEFAULT 'all'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                TIMESTAMPTZ := NOW();
  v_norm_type          TEXT;
  v_cubicle_obj        JSONB;
  v_resources          JSONB := '[]'::jsonb;
  v_total_res          INT := 0;
  v_pending_res        INT := 0;
  v_confirmed_res      INT := 0;
  v_completed_res      INT := 0;
  v_cancelled_res      INT := 0;
  v_no_show_res        INT := 0;
  v_reserved_hours     NUMERIC(10,2) := 0;
  v_maint_count        INT := 0;
  v_blocks_count       INT := 0;
  v_reservations_list  JSONB := '[]'::jsonb;
  v_maintenances_list  JSONB := '[]'::jsonb;
  v_admin_blocks_list  JSONB := '[]'::jsonb;
  v_activity_list      JSONB := '[]'::jsonb;
BEGIN
  -- 1. Verificación estricta de rol administrador (HU035.9)
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'cubicle_history_forbidden: Acceso denegado. Solo los administradores pueden consultar el historial completo de un cubículo.'
      USING ERRCODE = '42501',
            DETAIL = 'cubicle_history_forbidden';
  END IF;

  IF p_cubiculo_id IS NULL THEN
    RAISE EXCEPTION 'cubicle_invalid_id: Debes proporcionar el identificador del cubículo.'
      USING ERRCODE = '22023';
  END IF;

  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'cubicle_history_invalid_date_range: La fecha final (%) no puede ser anterior a la fecha inicial (%).',
      p_end_date, p_start_date
      USING ERRCODE = '22007',
            DETAIL = 'cubicle_history_invalid_date_range';
  END IF;

  v_norm_type := LOWER(TRIM(COALESCE(p_event_type, 'all')));
  IF v_norm_type NOT IN (
    'all',
    'reservations', 'reservas',
    'maintenance', 'mantenimiento',
    'admin_block', 'bloqueo_administrativo', 'blocks',
    'activity', 'actividad', 'auditoria'
  ) THEN
    v_norm_type := 'all';
  END IF;

  -- 2. Obtener recursos actuales asociados al cubículo (HU029 / HU035.1)
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', res.id,
          'nombre', res.nombre,
          'icono', COALESCE(res.icono, 'Sparkles'),
          'descripcion', res.descripcion,
          'activo', COALESCE(res.activo, true)
        )
        ORDER BY res.nombre ASC
      ),
      '[]'::jsonb
    )
  INTO v_resources
  FROM public.cubicle_resources cr
  INNER JOIN public.resources res ON res.id = cr.resource_id
  WHERE cr.cubicle_id = p_cubiculo_id;

  -- 3. Obtener información general del cubículo (HU035.1)
  SELECT
    jsonb_build_object(
      'id', c.id,
      'codigo', COALESCE(c.codigo, 'S/C'),
      'nombre', COALESCE(c.nombre, 'Cubículo'),
      'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
      'edificio_codigo', b.codigo,
      'building_id', c.building_id,
      'piso', COALESCE(
        f.nombre,
        CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
        'N/A'
      ),
      'piso_numero', f.numero,
      'floor_id', c.floor_id,
      'capacidad', c.capacidad,
      'estado', COALESCE(c.estado, 'available'),
      'ubicacion', c.ubicacion,
      'area', c.area,
      'descripcion', c.descripcion,
      'resources', v_resources
    )
  INTO v_cubicle_obj
  FROM public.cubiculos c
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE c.id = p_cubiculo_id;

  IF v_cubicle_obj IS NULL THEN
    RAISE EXCEPTION 'cubicle_not_found: No se encontró el cubículo solicitado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'cubicle_not_found';
  END IF;

  -- 4. Métricas resumen de reservas del cubículo en el rango (HU035.6)
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE r.estado = 'pending')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'confirmed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'completed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'cancelled')::INT,
    COUNT(*) FILTER (WHERE r.no_show_at IS NOT NULL)::INT,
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
    v_reserved_hours
  FROM public.reservas r
  WHERE r.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  -- Conteo de mantenimientos registrados en el rango
  SELECT COUNT(*)::INT
  INTO v_maint_count
  FROM public.cubicle_maintenance m
  WHERE m.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR (m.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (m.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  -- Conteo de bloqueos administrativos registrados en el rango
  SELECT COUNT(*)::INT
  INTO v_blocks_count
  FROM public.cubicle_admin_blocks b
  WHERE b.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR (b.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (b.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  -- 5. Historial de reservas (más reciente primero, sin N+1) (HU035.2, HU035.11)
  IF v_norm_type IN ('all', 'reservations', 'reservas') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', r.id,
            'cubiculo_id', r.cubiculo_id,
            'user_id', r.user_id,
            'fecha', r.fecha,
            'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
            'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
            'estado', r.estado,
            'cantidad_estudiantes', r.cantidad_estudiantes,
            'motivo', r.motivo,
            'codigo_validacion', r.codigo_validacion,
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
            'student_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p)->>'nombres', to_jsonb(p)->>'apellidos')), ''),
              NULLIF(TRIM(to_jsonb(p)->>'nombre'), ''),
              'Estudiante'
            ),
            'student_email', COALESCE(
              NULLIF(TRIM(to_jsonb(p)->>'email'), ''),
              NULLIF(TRIM(to_jsonb(p)->>'correo'), '')
            ),
            'student_codigo', COALESCE(
              NULLIF(TRIM(to_jsonb(p)->>'codigo'), ''),
              NULLIF(TRIM(to_jsonb(p)->>'carnet'), '')
            ),
            'created_at', r.created_at
          )
          ORDER BY r.fecha DESC, r.hora_inicio DESC, r.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_reservations_list
    FROM public.reservas r
    LEFT JOIN public.profiles p ON p.id = r.user_id
    WHERE r.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR r.fecha >= p_start_date)
      AND (p_end_date IS NULL OR r.fecha <= p_end_date);
  END IF;

  -- 6. Historial de mantenimientos HU033 (incluye scheduled, active, completed, cancelled) (HU035.3)
  IF v_norm_type IN ('all', 'maintenance', 'mantenimiento') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', m.id,
            'cubiculo_id', m.cubiculo_id,
            'start_at', m.start_at,
            'end_at', m.end_at,
            'motivo', m.motivo,
            'descripcion', m.descripcion,
            'status', m.status,
            'effective_status', public.get_effective_maintenance_status(m.status, m.start_at, m.end_at, v_now),
            'created_by', m.created_by,
            'created_by_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p)->>'nombres', to_jsonb(p)->>'apellidos')), ''),
              NULLIF(TRIM(to_jsonb(p)->>'nombre'), ''),
              'Administrador'
            ),
            'created_at', m.created_at,
            'updated_at', m.updated_at,
            'cancelled_at', m.cancelled_at
          )
          ORDER BY m.start_at DESC, m.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_maintenances_list
    FROM public.cubicle_maintenance m
    LEFT JOIN public.profiles p ON p.id = m.created_by
    WHERE m.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR (m.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (m.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  -- 7. Historial de bloqueos administrativos HU034 (incluye active y cancelled) (HU035.4)
  IF v_norm_type IN ('all', 'admin_block', 'bloqueo_administrativo', 'blocks') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'cubiculo_id', b.cubiculo_id,
            'start_at', b.start_at,
            'end_at', b.end_at,
            'motivo', b.motivo,
            'descripcion', b.descripcion,
            'status', b.status,
            'created_by', b.created_by,
            'created_by_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p)->>'nombres', to_jsonb(p)->>'apellidos')), ''),
              NULLIF(TRIM(to_jsonb(p)->>'nombre'), ''),
              'Administrador'
            ),
            'created_at', b.created_at,
            'cancelled_at', b.cancelled_at
          )
          ORDER BY b.start_at DESC, b.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_admin_blocks_list
    FROM public.cubicle_admin_blocks b
    LEFT JOIN public.profiles p ON p.id = b.created_by
    WHERE b.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR (b.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (b.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  -- 8. Actividad / Auditoría relacionada específicamente con el cubículo (HU035.5)
  IF v_norm_type IN ('all', 'activity', 'actividad', 'auditoria') THEN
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
      (LOWER(al.entidad) IN ('cubiculo', 'cubiculos') AND al.entidad_id = p_cubiculo_id::TEXT)
      OR (al.detalles ->> 'cubiculo_id' = p_cubiculo_id::TEXT)
      OR (al.detalles ->> 'cubicle_id' = p_cubiculo_id::TEXT)
    )
    AND (p_start_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  RETURN jsonb_build_object(
    'cubicle', v_cubicle_obj,
    'filters', jsonb_build_object(
      'start_date', p_start_date,
      'end_date', p_end_date,
      'event_type', v_norm_type,
      'timezone', 'America/El_Salvador'
    ),
    'summary', jsonb_build_object(
      'total_reservations', v_total_res,
      'pending', v_pending_res,
      'confirmed', v_confirmed_res,
      'completed', v_completed_res,
      'cancelled', v_cancelled_res,
      'no_show', v_no_show_res,
      'reserved_hours', v_reserved_hours,
      'maintenances_count', v_maint_count,
      'admin_blocks_count', v_blocks_count
    ),
    'reservations', v_reservations_list,
    'maintenances', v_maintenances_list,
    'admin_blocks', v_admin_blocks_list,
    'activity_logs', v_activity_list
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_cubicle_history(UUID, DATE, DATE, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_cubicle_history(UUID, DATE, DATE, TEXT) TO authenticated;

COMMIT;
