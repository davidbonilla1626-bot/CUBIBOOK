-- ==============================================================================
-- CUBIBOOK - HU030: FILTROS AVANZADOS POR RECURSOS (SEMÁNTICA AND)
-- Optimiza y provee soporte SQL para el filtrado de cubículos que cumplan con
-- TODOS los recursos activos seleccionados simultáneamente (semántica AND),
-- evitando consultas N+1 y excluyendo automáticamente recursos inactivos.
--
-- Nota arquitectónica (HU030.6, HU030.7, HU030.8):
-- - El catálogo carga los cubículos junto con sus relaciones en UNA sola consulta
--   anidada (JOIN de Supabase sobre cubiculos -> cubicle_resources -> resources)
--   protegida por las políticas RLS de HU029.
-- - Adicionalmente se provee la función SQL public.filter_cubicles_by_all_resources(UUID[])
--   con semántica estricta COUNT(DISTINCT matched_resource_id) = cantidad_seleccionada
--   sobre recursos activos (r.activo = true).
-- ==============================================================================

BEGIN;

-- 1. Índice compuesto para acelerar el filtrado N:M por (resource_id, cubicle_id)
CREATE INDEX IF NOT EXISTS idx_cubicle_resources_resource_cubicle
  ON public.cubicle_resources (resource_id, cubicle_id);

-- 2. Función SQL con semántica estricta AND (COUNT(DISTINCT resource_id) = cantidad seleccionada)
-- Considera únicamente recursos activos (r.activo = true) (HU030.2, HU030.8, HU030.9)
CREATE OR REPLACE FUNCTION public.filter_cubicles_by_all_resources(
  p_resource_ids UUID[]
)
RETURNS SETOF UUID
LANGUAGE plpgsql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_unique_ids UUID[];
  v_required_count INT;
BEGIN
  IF p_resource_ids IS NULL OR COALESCE(array_length(p_resource_ids, 1), 0) = 0 THEN
    RETURN QUERY
    SELECT c.id
    FROM public.cubiculos c;
    RETURN;
  END IF;

  SELECT ARRAY(
    SELECT DISTINCT u_id
    FROM unnest(p_resource_ids) AS u_id
    WHERE u_id IS NOT NULL
  )
  INTO v_unique_ids;

  v_required_count := COALESCE(array_length(v_unique_ids, 1), 0);

  IF v_required_count = 0 THEN
    RETURN QUERY
    SELECT c.id
    FROM public.cubiculos c;
    RETURN;
  END IF;

  RETURN QUERY
  SELECT cr.cubicle_id
  FROM public.cubicle_resources cr
  INNER JOIN public.resources r
    ON r.id = cr.resource_id
   AND r.activo = true
  WHERE cr.resource_id = ANY(v_unique_ids)
  GROUP BY cr.cubicle_id
  HAVING COUNT(DISTINCT cr.resource_id) = v_required_count;
END;
$$;

GRANT EXECUTE ON FUNCTION public.filter_cubicles_by_all_resources(UUID[]) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
