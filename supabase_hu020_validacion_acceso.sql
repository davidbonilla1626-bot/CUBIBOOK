-- ==============================================================================
-- CUBIBOOK - HU020: VALIDACIÓN DE ACCESO MEDIANTE CÓDIGO ÚNICO
-- Crea la función RPC segura public.validate_reservation_access_code(p_code TEXT)
-- para que exclusivamente un administrador autenticado (public.is_admin()) pueda
-- validar el código único (CBK-XXXX-XXXX-XXXX) presentado por un estudiante.
--
-- Características de seguridad, integridad temporal e inmutabilidad:
-- 1. Firma única: public.validate_reservation_access_code(p_code TEXT).
--    Se elimina explícitamente cualquier versión previa con parámetro temporal (TEXT, TIMESTAMPTZ).
-- 2. Integridad temporal estricta: el cliente NO puede enviar fecha, hora, timezone ni p_now.
--    La validación obtiene siempre la fecha y hora reales del servidor mediante
--    (NOW() AT TIME ZONE 'America/El_Salvador').
-- 3. Verifica public.is_admin(); si un estudiante intenta invocarla, rechaza con 42501.
-- 4. Normaliza el código (TRIM + UPPER) y valida el formato ^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$.
-- 5. Es una operación 100% de consulta (SELECT): NO modifica el estado de la reserva,
--    NO modifica el estado del cubículo, NO altera codigo_validacion y NO genera
--    registros en public.activity_logs (HU016).
-- 6. Evalúa la fecha y el intervalo horario semiabierto [hora_inicio, hora_fin)
--    estrictamente en la zona horaria America/El_Salvador (UTC-6).
-- 7. Devuelve únicamente los campos necesarios para la validación administrativa,
--    sin exponer contraseñas, tokens, roles internos ni UUIDs de autenticación.
-- ==============================================================================

BEGIN;

-- Eliminar explícitamente cualquier versión anterior con parámetro p_now para que no permanezca accesible
DROP FUNCTION IF EXISTS public.validate_reservation_access_code(TEXT, TIMESTAMPTZ);

CREATE OR REPLACE FUNCTION public.validate_reservation_access_code(
  p_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_code TEXT;
  v_local_now TIMESTAMP;
  v_today_sv DATE;
  v_time_sv TIME;
  v_rec RECORD;
  v_estado TEXT;
  v_estudiante TEXT;
  v_carnet TEXT;
  v_cubiculo TEXT;
  v_ubicacion TEXT;
  v_hora_inicio_str TEXT;
  v_hora_fin_str TEXT;
  v_fecha_ddmmyyyy TEXT;
  v_access_status TEXT;
  v_is_valid BOOLEAN := false;
  v_message TEXT;
  v_reservation_json JSONB;
BEGIN
  -- 1. Seguridad estricta: solo administradores verificados pueden ejecutar esta validación
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede validar códigos de reserva.'
      USING ERRCODE = '42501';
  END IF;

  -- 2. Normalización del código (trim + uppercase)
  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));

  -- 3. Validación de formato ^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$
  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'invalid_format',
      'message', 'El formato del código no es válido.',
      'reservation', NULL
    );
  END IF;

  -- 4. Búsqueda de la reserva real asociada al código único junto con perfil y cubículo
  SELECT
    r.id AS reserva_id,
    r.codigo_validacion,
    r.estado,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    p.nombre AS prof_nombre,
    p.nombres AS prof_nombres,
    p.apellidos AS prof_apellidos,
    p.carnet AS prof_carnet,
    p.codigo AS prof_codigo,
    c.nombre AS cub_nombre,
    c.codigo AS cub_codigo,
    c.ubicacion AS cub_ubicacion,
    b.nombre AS building_nombre,
    f.nombre AS floor_nombre,
    f.numero AS floor_numero
  INTO v_rec
  FROM public.reservas r
  LEFT JOIN public.profiles p ON p.id = r.user_id
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.codigo_validacion = v_clean_code
  LIMIT 1;

  -- Caso A: Código inexistente
  IF NOT FOUND OR v_rec.reserva_id IS NULL THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'not_found',
      'message', 'Código de validación no encontrado.',
      'reservation', NULL
    );
  END IF;

  -- 5. Formatear únicamente los datos públicos necesarios para la pantalla de validación (Punto 6)
  v_estado := LOWER(TRIM(COALESCE(v_rec.estado, 'pending')));

  v_estudiante := TRIM(COALESCE(v_rec.prof_nombres, '') || ' ' || COALESCE(v_rec.prof_apellidos, ''));
  IF v_estudiante = '' THEN
    v_estudiante := COALESCE(NULLIF(TRIM(v_rec.prof_nombre), ''), 'Estudiante Universitario');
  END IF;

  v_carnet := COALESCE(
    NULLIF(TRIM(v_rec.prof_carnet), ''),
    NULLIF(TRIM(v_rec.prof_codigo), ''),
    'No registrado'
  );

  IF v_rec.cub_nombre IS NOT NULL AND TRIM(v_rec.cub_nombre) <> '' THEN
    IF v_rec.cub_codigo IS NOT NULL AND TRIM(v_rec.cub_codigo) <> '' AND POSITION(TRIM(v_rec.cub_codigo) IN TRIM(v_rec.cub_nombre)) = 0 THEN
      v_cubiculo := TRIM(v_rec.cub_nombre) || ' (' || TRIM(v_rec.cub_codigo) || ')';
    ELSE
      v_cubiculo := TRIM(v_rec.cub_nombre);
    END IF;
  ELSE
    v_cubiculo := COALESCE(NULLIF(TRIM(v_rec.cub_codigo), ''), 'Cubículo');
  END IF;

  v_ubicacion := COALESCE(
    NULLIF(
      CONCAT_WS(
        ' - ',
        NULLIF(TRIM(v_rec.building_nombre), ''),
        COALESCE(
          NULLIF(TRIM(v_rec.floor_nombre), ''),
          CASE WHEN v_rec.floor_numero IS NOT NULL THEN 'Nivel ' || v_rec.floor_numero::TEXT ELSE NULL END
        ),
        NULLIF(TRIM(v_rec.cub_ubicacion), '')
      ),
      ''
    ),
    'Biblioteca Central'
  );

  v_hora_inicio_str := SUBSTRING(v_rec.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin_str := SUBSTRING(v_rec.hora_fin::TEXT FROM 1 FOR 5);
  v_fecha_ddmmyyyy := TO_CHAR(v_rec.fecha, 'DD/MM/YYYY');

  -- 6. Calcular fecha y hora actuales EXCLUSIVAMENTE desde el reloj del servidor en America/El_Salvador
  v_local_now := (NOW() AT TIME ZONE 'America/El_Salvador');
  v_today_sv := v_local_now::DATE;
  v_time_sv := v_local_now::TIME;

  -- 7. Evaluar estado actual de la reserva y ventana de horario [hora_inicio, hora_fin)
  IF v_estado = 'cancelled' THEN
    -- Caso B: Reserva cancelada
    v_access_status := 'cancelled';
    v_is_valid := false;
    v_message := 'Esta reserva fue cancelada y ya no autoriza acceso al cubículo.';

  ELSIF v_estado = 'completed' THEN
    -- Caso C: Reserva completada
    v_access_status := 'completed';
    v_is_valid := false;
    v_message := 'Esta reserva ya fue completada.';

  ELSIF v_estado <> 'confirmed' THEN
    -- Caso D: Reserva pendiente
    v_access_status := 'pending';
    v_is_valid := false;
    v_message := 'La reserva aún no ha sido confirmada.';

  ELSIF v_rec.fecha > v_today_sv THEN
    -- Fecha futura (no corresponde al día actual en America/El_Salvador)
    v_access_status := 'future_date';
    v_is_valid := false;
    v_message := 'La reserva está confirmada para el ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual). Acceso todavía no autorizado.';

  ELSIF v_rec.fecha < v_today_sv THEN
    -- Fecha pasada (no corresponde al día actual en America/El_Salvador)
    v_access_status := 'past_date';
    v_is_valid := false;
    v_message := 'La reserva corresponde al ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual) y su horario ya finalizó.';

  ELSIF v_time_sv < v_rec.hora_inicio THEN
    -- Caso E: Reserva confirmada hoy pero aún no inicia
    v_access_status := 'too_early';
    v_is_valid := false;
    v_message := 'Reserva válida, pero todavía no se encuentra dentro del horario autorizado. Acceso todavía no autorizado.';

  ELSIF v_time_sv >= v_rec.hora_fin THEN
    -- Caso G: Reserva confirmada hoy pero horario ya finalizó (intervalo [inicio, fin))
    v_access_status := 'expired';
    v_is_valid := false;
    v_message := 'La reserva existe, pero su horario ya finalizó.';

  ELSE
    -- Caso F: Reserva confirmada hoy y dentro del horario [hora_inicio, hora_fin)
    v_access_status := 'valid_now';
    v_is_valid := true;
    v_message := 'RESERVA VÁLIDA. Acceso autorizado.';
  END IF;

  v_reservation_json := jsonb_build_object(
    'reserva_id', v_rec.reserva_id,
    'codigo_validacion', v_rec.codigo_validacion,
    'estado', v_estado,
    'fecha', v_rec.fecha::TEXT,
    'hora_inicio', v_hora_inicio_str,
    'hora_fin', v_hora_fin_str,
    'estudiante', v_estudiante,
    'carnet', v_carnet,
    'cubiculo', v_cubiculo,
    'ubicacion', v_ubicacion
  );

  RETURN jsonb_build_object(
    'found', true,
    'is_valid_for_access', v_is_valid,
    'access_status', v_access_status,
    'message', v_message,
    'evaluated_date_sv', v_today_sv::TEXT,
    'evaluated_time_sv', SUBSTRING(v_time_sv::TEXT FROM 1 FOR 5),
    'reservation', v_reservation_json
  );
END;
$$;

REVOKE ALL ON FUNCTION public.validate_reservation_access_code(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.validate_reservation_access_code(TEXT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
