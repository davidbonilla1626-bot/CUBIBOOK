-- ==============================================================================
-- CUBIBOOK - HU019: COMPROBANTE DE RESERVA EN PDF CON CÓDIGO ÚNICO DE VALIDACIÓN
-- Agrega la columna codigo_validacion a public.reservas y el mecanismo seguro
-- en PostgreSQL para generar automáticamente un código único no secuencial
-- con formato CBK-XXXX-XXXX-XXXX cuando una reserva pasa a estado = 'confirmed'.
--
-- Arquitectura de migración segura (sin DISABLE TRIGGER USER):
-- 1. Crea extensión pgcrypto, columna codigo_validacion, constraints CHECK y UNIQUE.
-- 2. Crea la función generadora public.generate_unique_reserva_validation_code()
--    detectando dinámicamente el esquema real de gen_random_bytes() (extensions o public).
-- 3. Actualiza restrict_student_reserva_update() para blindar codigo_validacion
--    permitiendo únicamente la transición controlada del backfill interno cuando
--    auth.uid() IS NULL y la bandera transaccional local está activa.
-- 4. Ejecuta el backfill de reservas existentes ('confirmed' y 'completed' con
--    codigo_validacion IS NULL) ANTES de crear tr_handle_reserva_codigo_validacion,
--    sin desactivar ningún trigger de usuario y sin disparar notificaciones (HU009),
--    validaciones de solapamiento (HU012) ni logs administrativos (HU016), ya que
--    dichos triggers están definidos sobre UPDATE OF estado / horarios.
-- 5. Crea e instala finalmente tr_handle_reserva_codigo_validacion para hacer
--    codigo_validacion estrictamente inmutable hacia adelante.
-- ==============================================================================

BEGIN;

-- 1. Asegurar extensión pgcrypto (en Supabase se instala habitualmente en 'extensions',
-- o en 'public' si fue creada desde un script con search_path = public)
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 2. Agregar columna codigo_validacion TEXT (nullable inicialmente) a public.reservas
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'reservas'
      AND column_name = 'codigo_validacion'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN codigo_validacion TEXT;
  END IF;
END $$;

-- 3. Constraint de formato (CBK-XXXX-XXXX-XXXX) y constraint UNIQUE
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_codigo_validacion_format_check;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_codigo_validacion_format_check
  CHECK (
    codigo_validacion IS NULL
    OR codigo_validacion ~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$'
  );

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'reservas_codigo_validacion_key'
      AND conrelid = 'public.reservas'::regclass
  ) THEN
    ALTER TABLE public.reservas
      ADD CONSTRAINT reservas_codigo_validacion_key UNIQUE (codigo_validacion);
  END IF;
END $$;

-- 4. Función segura SECURITY DEFINER para generar un código único aleatorio CBK-XXXX-XXXX-XXXX
-- Resuelve dinámicamente el esquema real donde reside gen_random_bytes(integer) en la instancia
-- (extensions.gen_random_bytes en Supabase estándar o public.gen_random_bytes según supabase_auth_setup.sql)
-- manteniendo SET search_path = '' por seguridad.
CREATE OR REPLACE FUNCTION public.generate_unique_reserva_validation_code()
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_alphabet CONSTANT TEXT := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  v_bytes BYTEA;
  v_chars TEXT;
  v_candidate TEXT;
  v_idx INT;
  v_byte INT;
  v_attempts INT := 0;
  v_ext_schema TEXT;
BEGIN
  -- Resolver sin suposiciones el esquema real donde está instalada gen_random_bytes(integer)
  IF to_regprocedure('extensions.gen_random_bytes(integer)') IS NOT NULL THEN
    v_ext_schema := 'extensions';
  ELSIF to_regprocedure('public.gen_random_bytes(integer)') IS NOT NULL THEN
    v_ext_schema := 'public';
  ELSE
    SELECT n.nspname
    INTO v_ext_schema
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
    WHERE p.proname = 'gen_random_bytes'
      AND p.pronargs = 1
    LIMIT 1;
  END IF;

  IF v_ext_schema IS NULL THEN
    RAISE EXCEPTION 'La función gen_random_bytes(integer) de la extensión pgcrypto no está disponible en ningún esquema.';
  END IF;

  LOOP
    v_attempts := v_attempts + 1;
    IF v_attempts > 50 THEN
      RAISE EXCEPTION 'No fue posible generar un código de validación único tras múltiples intentos.';
    END IF;

    IF v_ext_schema = 'extensions' THEN
      v_bytes := extensions.gen_random_bytes(12);
    ELSIF v_ext_schema = 'public' THEN
      v_bytes := public.gen_random_bytes(12);
    ELSE
      EXECUTE format('SELECT %I.gen_random_bytes(12)', v_ext_schema) INTO v_bytes;
    END IF;

    v_chars := '';

    FOR i IN 0..11 LOOP
      v_byte := get_byte(v_bytes, i);
      v_idx := (v_byte % 36) + 1;
      v_chars := v_chars || substr(v_alphabet, v_idx, 1);
    END LOOP;

    v_candidate := 'CBK-' ||
                   substr(v_chars, 1, 4) || '-' ||
                   substr(v_chars, 5, 4) || '-' ||
                   substr(v_chars, 9, 4);

    IF NOT EXISTS (
      SELECT 1
      FROM public.reservas r
      WHERE r.codigo_validacion = v_candidate
    ) THEN
      RETURN v_candidate;
    END IF;
  END LOOP;
END;
$$;

REVOKE ALL ON FUNCTION public.generate_unique_reserva_validation_code() FROM PUBLIC, anon, authenticated;

-- 5. Actualizar restrict_student_reserva_update() para:
-- a) Blindar codigo_validacion frente a cualquier modificación por parte de estudiantes.
-- b) Permitir únicamente la asignación inicial del backfill de migración cuando se ejecuta
--    sin sesión de cliente (auth.uid() IS NULL), con la variable local de transacción
--    'cubibook.hu019_backfill' = 'true', y sin alterar ninguna otra columna de la reserva.
CREATE OR REPLACE FUNCTION public.restrict_student_reserva_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Excepción controlada exclusivamente para el backfill de migración en servidor (auth.uid() IS NULL)
  IF auth.uid() IS NULL
     AND current_setting('cubibook.hu019_backfill', true) = 'true'
     AND OLD.codigo_validacion IS NULL
     AND NEW.codigo_validacion IS NOT NULL
     AND NEW.user_id IS NOT DISTINCT FROM OLD.user_id
     AND NEW.cubiculo_id IS NOT DISTINCT FROM OLD.cubiculo_id
     AND NEW.fecha IS NOT DISTINCT FROM OLD.fecha
     AND NEW.hora_inicio IS NOT DISTINCT FROM OLD.hora_inicio
     AND NEW.hora_fin IS NOT DISTINCT FROM OLD.hora_fin
     AND NEW.cantidad_estudiantes IS NOT DISTINCT FROM OLD.cantidad_estudiantes
     AND NEW.motivo IS NOT DISTINCT FROM OLD.motivo
     AND NEW.estado IS NOT DISTINCT FROM OLD.estado THEN
    RETURN NEW;
  END IF;

  IF NOT public.is_admin() THEN
    IF OLD.user_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'No tienes permiso para modificar reservas de otro usuario.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
       OR NEW.fecha IS DISTINCT FROM OLD.fecha
       OR NEW.hora_inicio IS DISTINCT FROM OLD.hora_inicio
       OR NEW.hora_fin IS DISTINCT FROM OLD.hora_fin
       OR NEW.cantidad_estudiantes IS DISTINCT FROM OLD.cantidad_estudiantes
       OR NEW.motivo IS DISTINCT FROM OLD.motivo
       OR NEW.codigo_validacion IS DISTINCT FROM OLD.codigo_validacion
       OR NEW.estado <> 'cancelled' THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante únicamente puede cancelar su propia reserva (estado = cancelled).'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 6. Eliminar preventivamente tr_handle_reserva_codigo_validacion si existía de una ejecución previa
-- para que el backfill se ejecute limpiamente ANTES de instalar el trigger de inmutabilidad.
DROP TRIGGER IF EXISTS tr_handle_reserva_codigo_validacion ON public.reservas;

-- 7. Backfill controlado ANTES de crear tr_handle_reserva_codigo_validacion:
-- - NO usa DISABLE TRIGGER USER.
-- - Todos los triggers existentes permanecen activos:
--   * tr_reservas_auto_notificaciones (HU009) es AFTER INSERT OR UPDATE OF estado -> NO se dispara.
--   * tr_check_reserva_overlap (HU012) es BEFORE INSERT OR UPDATE OF cubiculo_id, fecha, hora_inicio, hora_fin, estado -> NO se dispara.
--   * tr_check_reserva_capacity es BEFORE INSERT OR UPDATE OF cubiculo_id, cantidad_estudiantes -> NO se dispara.
--   * tr_log_admin_reservas_activity (HU016) es AFTER UPDATE OF estado -> NO se dispara.
--   * tr_restrict_student_reserva_update valida la transición controlada de codigo_validacion.
DO $$
DECLARE
  v_row RECORD;
BEGIN
  PERFORM set_config('cubibook.hu019_backfill', 'true', true);

  FOR v_row IN
    SELECT id
    FROM public.reservas
    WHERE LOWER(TRIM(COALESCE(estado, ''))) IN ('confirmed', 'completed')
      AND codigo_validacion IS NULL
  LOOP
    UPDATE public.reservas
    SET codigo_validacion = public.generate_unique_reserva_validation_code()
    WHERE id = v_row.id
      AND codigo_validacion IS NULL;
  END LOOP;

  PERFORM set_config('cubibook.hu019_backfill', 'false', true);
END $$;

-- 8. Crear función y trigger definitivo tr_handle_reserva_codigo_validacion DESPUÉS del backfill
CREATE OR REPLACE FUNCTION public.handle_reserva_codigo_validacion()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    -- Impedir que el cliente falsifique o envíe un código manual al crear la reserva
    IF NEW.codigo_validacion IS NOT NULL THEN
      RAISE EXCEPTION 'Operación no permitida: el código de validación no puede ser establecido manualmente.'
        USING ERRCODE = '42501';
    END IF;

    -- Si la reserva nace directamente en estado 'confirmed', asignarle su código único
    IF LOWER(TRIM(COALESCE(NEW.estado, 'pending'))) = 'confirmed' THEN
      NEW.codigo_validacion := public.generate_unique_reserva_validation_code();
    ELSE
      NEW.codigo_validacion := NULL;
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Caso A: La reserva ya tenía un código asignado -> es estrictamente inmutable
    -- (Se conserva idéntico incluso si la reserva pasa a 'cancelled' o 'completed')
    IF OLD.codigo_validacion IS NOT NULL THEN
      IF NEW.codigo_validacion IS DISTINCT FROM OLD.codigo_validacion THEN
        RAISE EXCEPTION 'Operación no permitida: el código de validación (codigo_validacion) es inmutable y no puede modificarse ni eliminarse.'
          USING ERRCODE = '42501';
      END IF;
      RETURN NEW;
    END IF;

    -- Caso B: La reserva NO tenía código aún (OLD.codigo_validacion IS NULL)
    -- Si el cliente intentó enviar un valor manual en el payload del UPDATE, rechazarlo
    IF NEW.codigo_validacion IS NOT NULL THEN
      RAISE EXCEPTION 'Operación no permitida: el código de validación se genera exclusivamente de forma automática al confirmar la reserva.'
        USING ERRCODE = '42501';
    END IF;

    -- Si la reserva pasa a 'confirmed' y no tenía código, generarlo una única vez
    IF LOWER(TRIM(COALESCE(NEW.estado, ''))) = 'confirmed' THEN
      NEW.codigo_validacion := public.generate_unique_reserva_validation_code();
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER tr_handle_reserva_codigo_validacion
  BEFORE INSERT OR UPDATE ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_reserva_codigo_validacion();

NOTIFY pgrst, 'reload schema';

COMMIT;
