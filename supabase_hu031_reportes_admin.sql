-- =============================================================================
-- CUBIBOOK - HU031: REPORTES ADMINISTRATIVOS PDF/CSV (AUDITORÍA Y SOPORTE RPC)
-- =============================================================================
-- Propósito:
--   1. Registrar en public.activity_logs (HU016) la exportación de reportes
--      administrativos en formato PDF o CSV:
--      - ADMIN_EXPORTED_REPORT_PDF
--      - ADMIN_EXPORTED_REPORT_CSV
--   2. Garantizar que únicamente un administrador autenticado (public.is_admin())
--      pueda registrar o auditar exportaciones de reportes administrativos,
--      respetando la política de seguridad de public.activity_logs donde
--      INSERT directo desde cliente está revocado.
--   3. Nota de arquitectura:
--      La obtención de métricas y agregaciones para los reportes PDF/CSV
--      reutiliza directamente la función:
--      public.get_admin_occupancy_statistics(p_start_date, p_end_date, p_cubiculo_id, p_building_id, p_floor_id)
--      definida en supabase_hu032_estadisticas_ocupacion.sql.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.log_admin_report_export(
  p_format     TEXT,
  p_start_date DATE,
  p_end_date   DATE,
  p_filters    JSONB DEFAULT '{}'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id    UUID;
  v_user_email TEXT;
  v_norm_fmt   TEXT;
  v_action     TEXT;
  v_log_id     UUID;
  v_details    JSONB;
BEGIN
  -- 1. Validar que el usuario autenticado sea administrador
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo los administradores pueden exportar reportes administrativos.'
      USING ERRCODE = '42501';
  END IF;

  v_user_id := auth.uid();

  SELECT u.email
  INTO v_user_email
  FROM auth.users u
  WHERE u.id = v_user_id;

  -- 2. Validar formato solicitado
  v_norm_fmt := UPPER(TRIM(COALESCE(p_format, '')));
  IF v_norm_fmt NOT IN ('PDF', 'CSV') THEN
    RAISE EXCEPTION 'Formato de reporte no válido (%). Formatos permitidos: PDF, CSV.', p_format
      USING ERRCODE = '22023';
  END IF;

  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'El rango de fechas del reporte es inválido.'
      USING ERRCODE = '22007';
  END IF;

  v_action := CASE
    WHEN v_norm_fmt = 'PDF' THEN 'ADMIN_EXPORTED_REPORT_PDF'
    ELSE 'ADMIN_EXPORTED_REPORT_CSV'
  END;

  v_details := jsonb_build_object(
    'format', v_norm_fmt,
    'start_date', p_start_date,
    'end_date', p_end_date,
    'filters', COALESCE(p_filters, '{}'::jsonb),
    'exported_at_sv', TO_CHAR(NOW() AT TIME ZONE 'America/El_Salvador', 'YYYY-MM-DD HH24:MI:SS'),
    'description', FORMAT(
      'Se exportó reporte administrativo en formato %s para el período %s a %s.',
      v_norm_fmt,
      COALESCE(p_start_date::TEXT, 'N/A'),
      COALESCE(p_end_date::TEXT, 'N/A')
    )
  );

  -- 3. Insertar registro inmutable en public.activity_logs (HU016)
  INSERT INTO public.activity_logs (
    user_id,
    user_email,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_user_id,
    v_user_email,
    v_action,
    'reporte_administrativo',
    FORMAT('%s_%s_%s', LOWER(v_norm_fmt), COALESCE(p_start_date::TEXT, 'inicio'), COALESCE(p_end_date::TEXT, 'fin')),
    v_details
  )
  RETURNING id INTO v_log_id;

  RETURN jsonb_build_object(
    'success', true,
    'log_id', v_log_id,
    'action', v_action,
    'format', v_norm_fmt,
    'start_date', p_start_date,
    'end_date', p_end_date
  );
END;
$$;

REVOKE ALL ON FUNCTION public.log_admin_report_export(TEXT, DATE, DATE, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.log_admin_report_export(TEXT, DATE, DATE, JSONB) TO authenticated;

COMMIT;
