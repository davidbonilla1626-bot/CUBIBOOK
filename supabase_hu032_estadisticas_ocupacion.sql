-- =============================================================================
-- CUBIBOOK - HU032: ESTADÍSTICAS AVANZADAS DE OCUPACIÓN
-- =============================================================================
-- Propósito:
--   1. Proveer métricas avanzadas de ocupación y uso de cubículos para el panel
--      administrativo en una sola consulta agregada desde PostgreSQL (sin N+1).
--   2. Calcular:
--      - Total de reservas del período
--      - Reservas pendientes, confirmadas, completadas y canceladas
--      - Reservas No-Show basadas estrictamente en public.reservas.no_show_at IS NOT NULL
--      - Tasa de cancelación (%) y tasa de No-Show (%) sin división por cero
--      - Horas reservadas totales = suma de (hora_fin - hora_inicio) en horas para
--        reservas válidas del período (estado IN ('pending', 'confirmed', 'completed'))
--      - Desglose por cubículo incluyendo cubículos sin uso (LEFT JOIN) que cumplan
--        los filtros activos (cubiculo_id, building_id, floor_id), con participación
--        de uso (% respecto al total de horas reservadas del período)
--      - Cubículo más utilizado (most_used_cubicle) determinado explícitamente por:
--          horas_reservadas DESC, total_reservas DESC, codigo ASC
--      - Cubículo menos utilizado (least_used_cubicle) determinado explícitamente por:
--          horas_reservadas ASC, total_reservas ASC, codigo ASC
--      - Semántica para períodos sin horas reservadas (v_reserved_hours = 0):
--          most_used_cubicle = NULL y least_used_cubicle = NULL
--      - Serie temporal de reservas por día (by_day)
--      - Distribución de reservas por franja horaria (by_hour)
--   3. Soportar filtros por rango de fechas (America/El_Salvador) y filtros opcionales
--      por cubículo (p_cubiculo_id), edificio (p_building_id) y piso (p_floor_id).
--   4. Proteger el acceso exclusivamente a administradores mediante public.is_admin().
-- =============================================================================

BEGIN;

-- 1. Índices de apoyo idempotentes para consultas analíticas por período y ubicación
CREATE INDEX IF NOT EXISTS idx_reservas_fecha_cubiculo_estado
  ON public.reservas (fecha, cubiculo_id, estado);

CREATE INDEX IF NOT EXISTS idx_cubiculos_building_floor
  ON public.cubiculos (building_id, floor_id);

-- 2. RPC principal de estadísticas avanzadas de ocupación (HU032)
CREATE OR REPLACE FUNCTION public.get_admin_occupancy_statistics(
  p_start_date  DATE DEFAULT NULL,
  p_end_date    DATE DEFAULT NULL,
  p_cubiculo_id UUID DEFAULT NULL,
  p_building_id UUID DEFAULT NULL,
  p_floor_id    UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_today_sv         DATE;
  v_start_date       DATE;
  v_end_date         DATE;
  v_total_res        INTEGER := 0;
  v_pending_res      INTEGER := 0;
  v_confirmed_res    INTEGER := 0;
  v_completed_res    INTEGER := 0;
  v_cancelled_res    INTEGER := 0;
  v_no_show_res      INTEGER := 0;
  v_cancel_rate      NUMERIC(6,2) := 0;
  v_no_show_rate     NUMERIC(6,2) := 0;
  v_reserved_hours   NUMERIC(10,2) := 0;
  v_most_used        JSONB := NULL;
  v_least_used       JSONB := NULL;
  v_cubicles         JSONB := '[]'::jsonb;
  v_by_day           JSONB := '[]'::jsonb;
  v_by_hour          JSONB := '[]'::jsonb;
BEGIN
  -- Verificación obligatoria de rol administrador
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo los administradores pueden consultar estadísticas de ocupación.'
      USING ERRCODE = '42501';
  END IF;

  -- Fecha de referencia en zona horaria oficial America/El_Salvador
  v_today_sv := (NOW() AT TIME ZONE 'America/El_Salvador')::DATE;
  v_start_date := COALESCE(p_start_date, v_today_sv - 6);
  v_end_date := COALESCE(p_end_date, v_today_sv);

  IF v_end_date < v_start_date THEN
    RAISE EXCEPTION 'El rango de fechas es inválido: la fecha final (%) no puede ser anterior a la fecha inicial (%).',
      v_end_date, v_start_date
      USING ERRCODE = '22007';
  END IF;

  -- 1. Resumen global agregado del período (sin N+1)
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
  INNER JOIN public.cubiculos c ON c.id = r.cubiculo_id
  WHERE r.fecha >= v_start_date
    AND r.fecha <= v_end_date
    AND (p_cubiculo_id IS NULL OR r.cubiculo_id = p_cubiculo_id)
    AND (p_building_id IS NULL OR c.building_id = p_building_id)
    AND (p_floor_id IS NULL OR c.floor_id = p_floor_id);

  -- Cálculo seguro de tasas sin división por cero
  IF v_total_res > 0 THEN
    v_cancel_rate := ROUND((v_cancelled_res::NUMERIC * 100.0) / v_total_res::NUMERIC, 2);
    v_no_show_rate := ROUND((v_no_show_res::NUMERIC * 100.0) / v_total_res::NUMERIC, 2);
  ELSE
    v_cancel_rate := 0;
    v_no_show_rate := 0;
  END IF;

  -- 2. Desglose agregado por cubículo (LEFT JOIN desde cubículos que cumplen los filtros)
  --    + cálculo explícito de most_used_cubicle y least_used_cubicle coherente con horas_reservadas
  WITH filtered_reservations AS (
    SELECT
      r.id,
      r.cubiculo_id,
      r.fecha,
      r.hora_inicio,
      r.hora_fin,
      r.estado,
      r.no_show_at,
      CASE
        WHEN r.estado IN ('pending', 'confirmed', 'completed')
             AND r.hora_fin > r.hora_inicio
        THEN EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0
        ELSE 0
      END AS valid_hours
    FROM public.reservas r
    INNER JOIN public.cubiculos c ON c.id = r.cubiculo_id
    WHERE r.fecha >= v_start_date
      AND r.fecha <= v_end_date
      AND (p_cubiculo_id IS NULL OR r.cubiculo_id = p_cubiculo_id)
      AND (p_building_id IS NULL OR c.building_id = p_building_id)
      AND (p_floor_id IS NULL OR c.floor_id = p_floor_id)
  ),
  cubicle_stats AS (
    SELECT
      c.id AS cubiculo_id,
      COALESCE(c.codigo, 'S/C') AS codigo,
      COALESCE(c.nombre, 'Cubículo') AS nombre,
      COALESCE(b.nombre, c.ubicacion, 'General') AS edificio,
      COALESCE(
        f.nombre,
        CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
        'N/A'
      ) AS piso,
      COUNT(fr.id)::INT AS total_reservas,
      COUNT(fr.id) FILTER (WHERE fr.estado = 'pending')::INT AS pending,
      COUNT(fr.id) FILTER (WHERE fr.estado = 'confirmed')::INT AS confirmed,
      COUNT(fr.id) FILTER (WHERE fr.estado = 'completed')::INT AS completed,
      COUNT(fr.id) FILTER (WHERE fr.estado = 'cancelled')::INT AS cancelled,
      COUNT(fr.id) FILTER (WHERE fr.no_show_at IS NOT NULL)::INT AS no_show,
      COALESCE(ROUND(SUM(fr.valid_hours)::NUMERIC, 2), 0) AS horas_reservadas,
      CASE
        WHEN v_reserved_hours > 0 THEN
          COALESCE(ROUND((COALESCE(SUM(fr.valid_hours), 0)::NUMERIC * 100.0) / v_reserved_hours, 2), 0)
        ELSE 0
      END AS participacion_uso
    FROM public.cubiculos c
    LEFT JOIN public.buildings b ON b.id = c.building_id
    LEFT JOIN public.floors f ON f.id = c.floor_id
    LEFT JOIN filtered_reservations fr ON fr.cubiculo_id = c.id
    WHERE (p_cubiculo_id IS NULL OR c.id = p_cubiculo_id)
      AND (p_building_id IS NULL OR c.building_id = p_building_id)
      AND (p_floor_id IS NULL OR c.floor_id = p_floor_id)
    GROUP BY c.id, c.codigo, c.nombre, b.nombre, c.ubicacion, f.nombre, f.numero
  )
  SELECT
    COALESCE(
      (
        SELECT jsonb_agg(
          jsonb_build_object(
            'cubiculo_id', cs.cubiculo_id,
            'codigo', cs.codigo,
            'nombre', cs.nombre,
            'edificio', cs.edificio,
            'piso', cs.piso,
            'total_reservas', cs.total_reservas,
            'pending', cs.pending,
            'confirmed', cs.confirmed,
            'completed', cs.completed,
            'cancelled', cs.cancelled,
            'no_show', cs.no_show,
            'horas_reservadas', cs.horas_reservadas,
            'participacion_uso', cs.participacion_uso
          )
          ORDER BY cs.horas_reservadas DESC, cs.total_reservas DESC, cs.codigo ASC
        )
        FROM cubicle_stats cs
      ),
      '[]'::jsonb
    ),
    CASE
      WHEN v_reserved_hours > 0 THEN (
        SELECT jsonb_build_object(
          'cubiculo_id', cs.cubiculo_id,
          'codigo', cs.codigo,
          'nombre', cs.nombre,
          'edificio', cs.edificio,
          'piso', cs.piso,
          'total_reservas', cs.total_reservas,
          'pending', cs.pending,
          'confirmed', cs.confirmed,
          'completed', cs.completed,
          'cancelled', cs.cancelled,
          'no_show', cs.no_show,
          'horas_reservadas', cs.horas_reservadas,
          'participacion_uso', cs.participacion_uso
        )
        FROM cubicle_stats cs
        ORDER BY cs.horas_reservadas DESC, cs.total_reservas DESC, cs.codigo ASC
        LIMIT 1
      )
      ELSE NULL
    END,
    CASE
      WHEN v_reserved_hours > 0 THEN (
        SELECT jsonb_build_object(
          'cubiculo_id', cs.cubiculo_id,
          'codigo', cs.codigo,
          'nombre', cs.nombre,
          'edificio', cs.edificio,
          'piso', cs.piso,
          'total_reservas', cs.total_reservas,
          'pending', cs.pending,
          'confirmed', cs.confirmed,
          'completed', cs.completed,
          'cancelled', cs.cancelled,
          'no_show', cs.no_show,
          'horas_reservadas', cs.horas_reservadas,
          'participacion_uso', cs.participacion_uso
        )
        FROM cubicle_stats cs
        ORDER BY cs.horas_reservadas ASC, cs.total_reservas ASC, cs.codigo ASC
        LIMIT 1
      )
      ELSE NULL
    END
  INTO v_cubicles, v_most_used, v_least_used;

  -- 3. Serie temporal por día (by_day)
  WITH day_stats AS (
    SELECT
      r.fecha,
      COUNT(*)::INT AS total_reservas,
      COUNT(*) FILTER (WHERE r.estado = 'pending')::INT AS pending,
      COUNT(*) FILTER (WHERE r.estado = 'confirmed')::INT AS confirmed,
      COUNT(*) FILTER (WHERE r.estado = 'completed')::INT AS completed,
      COUNT(*) FILTER (WHERE r.estado = 'cancelled')::INT AS cancelled,
      COUNT(*) FILTER (WHERE r.no_show_at IS NOT NULL)::INT AS no_show,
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
      ) AS horas_reservadas
    FROM public.reservas r
    INNER JOIN public.cubiculos c ON c.id = r.cubiculo_id
    WHERE r.fecha >= v_start_date
      AND r.fecha <= v_end_date
      AND (p_cubiculo_id IS NULL OR r.cubiculo_id = p_cubiculo_id)
      AND (p_building_id IS NULL OR c.building_id = p_building_id)
      AND (p_floor_id IS NULL OR c.floor_id = p_floor_id)
    GROUP BY r.fecha
  )
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'fecha', ds.fecha,
          'total_reservas', ds.total_reservas,
          'pending', ds.pending,
          'confirmed', ds.confirmed,
          'completed', ds.completed,
          'cancelled', ds.cancelled,
          'no_show', ds.no_show,
          'horas_reservadas', ds.horas_reservadas
        )
        ORDER BY ds.fecha ASC
      ),
      '[]'::jsonb
    )
  INTO v_by_day
  FROM day_stats ds;

  -- 4. Distribución por franja horaria (by_hour)
  WITH hour_stats AS (
    SELECT
      EXTRACT(HOUR FROM r.hora_inicio)::INT AS hour_num,
      TO_CHAR(r.hora_inicio, 'HH24:00') AS hora_slot,
      COUNT(*)::INT AS total_reservas,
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
      ) AS horas_reservadas
    FROM public.reservas r
    INNER JOIN public.cubiculos c ON c.id = r.cubiculo_id
    WHERE r.fecha >= v_start_date
      AND r.fecha <= v_end_date
      AND (p_cubiculo_id IS NULL OR r.cubiculo_id = p_cubiculo_id)
      AND (p_building_id IS NULL OR c.building_id = p_building_id)
      AND (p_floor_id IS NULL OR c.floor_id = p_floor_id)
    GROUP BY EXTRACT(HOUR FROM r.hora_inicio)::INT, TO_CHAR(r.hora_inicio, 'HH24:00')
  )
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'hora', hs.hora_slot,
          'hour_number', hs.hour_num,
          'total_reservas', hs.total_reservas,
          'horas_reservadas', hs.horas_reservadas
        )
        ORDER BY hs.hour_num ASC
      ),
      '[]'::jsonb
    )
  INTO v_by_hour
  FROM hour_stats hs;

  RETURN jsonb_build_object(
    'period', jsonb_build_object(
      'start_date', v_start_date,
      'end_date', v_end_date,
      'timezone', 'America/El_Salvador'
    ),
    'filters', jsonb_build_object(
      'cubiculo_id', p_cubiculo_id,
      'building_id', p_building_id,
      'floor_id', p_floor_id
    ),
    'summary', jsonb_build_object(
      'total_reservations', v_total_res,
      'pending', v_pending_res,
      'confirmed', v_confirmed_res,
      'completed', v_completed_res,
      'cancelled', v_cancelled_res,
      'no_show', v_no_show_res,
      'cancel_rate', v_cancel_rate,
      'no_show_rate', v_no_show_rate,
      'reserved_hours', v_reserved_hours,
      'most_used_cubicle', v_most_used,
      'least_used_cubicle', v_least_used
    ),
    'cubicles', v_cubicles,
    'by_day', v_by_day,
    'by_hour', v_by_hour
  );
END;
$$;

-- 3. Permisos de ejecución (solo usuarios autenticados; la función valida public.is_admin())
REVOKE ALL ON FUNCTION public.get_admin_occupancy_statistics(DATE, DATE, UUID, UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_occupancy_statistics(DATE, DATE, UUID, UUID, UUID) TO authenticated;

COMMIT;
