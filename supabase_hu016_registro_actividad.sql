-- ==============================================================================
-- CUBIBOOK - HU016: REGISTRO DE ACTIVIDAD ADMINISTRATIVA (AUDITORÍA INMUTABLE)
-- Reutiliza la tabla existente public.activity_logs:
-- Columnas reales: id, user_id, user_email, accion, entidad, entidad_id, detalles, created_at
-- Seguridad estricta:
-- - Ni estudiantes ni administradores pueden hacer INSERT, UPDATE o DELETE directo desde el cliente.
-- - Los registros se insertan exclusivamente desde los triggers SECURITY DEFINER de PostgreSQL.
-- - Permite únicamente el ON DELETE SET NULL automático de la FK cuando un usuario se elimina de auth.users,
--   conservando intactos user_email, accion, entidad, entidad_id, detalles y created_at.
-- Operación 100% segura y no destructiva.
-- ==============================================================================

BEGIN;

-- 1. Asegurar estructura e índices de public.activity_logs sin renombrar columnas existentes
CREATE TABLE IF NOT EXISTS public.activity_logs (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_email TEXT,
  accion TEXT NOT NULL,
  entidad TEXT NOT NULL,
  entidad_id TEXT,
  detalles JSONB DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_activity_logs_created_at_desc
  ON public.activity_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_activity_logs_accion
  ON public.activity_logs (accion);

CREATE INDEX IF NOT EXISTS idx_activity_logs_entidad
  ON public.activity_logs (entidad, entidad_id);

-- 2. Inmutabilidad estricta compatible con ON DELETE SET NULL de auth.users:
-- - Cualquier DELETE sobre public.activity_logs está prohibido siempre.
-- - En UPDATE, únicamente se permite la transición interna de integridad referencial
--   (OLD.user_id IS NOT NULL -> NEW.user_id IS NULL) cuando el usuario ya no existe en auth.users
--   y todos los demás campos (id, user_email, accion, entidad, entidad_id, detalles, created_at)
--   permanecen absolutamente idénticos.
CREATE OR REPLACE FUNCTION public.prevent_activity_logs_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.user_id IS NOT NULL
       AND NEW.user_id IS NULL
       AND NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.user_email IS NOT DISTINCT FROM OLD.user_email
       AND NEW.accion IS NOT DISTINCT FROM OLD.accion
       AND NEW.entidad IS NOT DISTINCT FROM OLD.entidad
       AND NEW.entidad_id IS NOT DISTINCT FROM OLD.entidad_id
       AND NEW.detalles IS NOT DISTINCT FROM OLD.detalles
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id) THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION 'Operación no permitida: los registros de actividad (activity_logs) son inmutables y no pueden editarse ni eliminarse.'
    USING ERRCODE = '42501';
END;
$$;

DROP TRIGGER IF EXISTS tr_activity_logs_immutable ON public.activity_logs;
CREATE TRIGGER tr_activity_logs_immutable
  BEFORE UPDATE OR DELETE ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_activity_logs_mutation();

-- 3. Políticas Row Level Security (RLS) y privilegios de tabla en public.activity_logs
ALTER TABLE public.activity_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "activity_logs_admin_select_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_admin_insert_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_insert_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_update_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_delete_policy" ON public.activity_logs;

-- Revocar permisos directos de INSERT, UPDATE y DELETE a roles de cliente (anon y authenticated).
-- Las funciones trigger SECURITY DEFINER (propiedad del rol propietario de la tabla) siguen
-- insertando internamente sin abrir INSERT directo desde Supabase client.
REVOKE INSERT, UPDATE, DELETE ON TABLE public.activity_logs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.activity_logs TO authenticated;

-- ÚNICA política RLS activa: SELECT permitido exclusivamente a administradores verificados.
-- No existe política FOR INSERT, FOR UPDATE ni FOR DELETE para authenticated.
CREATE POLICY "activity_logs_admin_select_policy"
  ON public.activity_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- 4. Trigger SECURITY DEFINER para garantizar que todo registro insertado por triggers internos
-- derive user_id = auth.uid() y preserve siempre user_email como referencia histórica.
CREATE OR REPLACE FUNCTION public.enforce_activity_log_actor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
BEGIN
  IF v_uid IS NOT NULL THEN
    NEW.user_id := v_uid;

    SELECT COALESCE(p.email, p.correo, p.nombre)
    INTO v_email
    FROM public.profiles p
    WHERE p.id = v_uid
    LIMIT 1;

    IF v_email IS NULL OR TRIM(v_email) = '' THEN
      SELECT u.email
      INTO v_email
      FROM auth.users u
      WHERE u.id = v_uid
      LIMIT 1;
    END IF;

    IF v_email IS NOT NULL AND TRIM(v_email) <> '' THEN
      NEW.user_email := v_email;
    END IF;
  END IF;

  NEW.created_at := COALESCE(NEW.created_at, NOW());
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_enforce_activity_log_actor ON public.activity_logs;
CREATE TRIGGER tr_enforce_activity_log_actor
  BEFORE INSERT ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_activity_log_actor();

-- 5. Trigger automático transaccional SECURITY DEFINER sobre public.cubiculos
-- Genera en la misma transacción:
-- - ADMIN_CREATED_CUBICLE
-- - ADMIN_UPDATED_CUBICLE
-- - ADMIN_CHANGED_CUBICLE_STATUS
-- - ADMIN_DISABLED_CUBICLE
-- - ADMIN_DELETED_CUBICLE
CREATE OR REPLACE FUNCTION public.log_admin_cubiculos_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_codigo TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  -- Solo registrar acciones ejecutadas por un administrador autenticado
  IF NOT public.is_admin() THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  IF TG_OP = 'INSERT' THEN
    v_codigo := COALESCE(NULLIF(TRIM(NEW.codigo), ''), NEW.nombre, 'Cubículo');
    v_action := 'ADMIN_CREATED_CUBICLE';
    v_desc := 'Se creó el cubículo ' || v_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'codigo', NEW.codigo,
      'nombre', NEW.nombre,
      'capacidad', NEW.capacidad,
      'estado', NEW.estado
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);

  ELSIF TG_OP = 'UPDATE' THEN
    v_codigo := COALESCE(NULLIF(TRIM(NEW.codigo), ''), NEW.nombre, 'Cubículo');

    -- A) Cambio de estado físico del cubículo
    IF OLD.estado IS DISTINCT FROM NEW.estado THEN
      IF NEW.estado = 'disabled' THEN
        v_action := 'ADMIN_DISABLED_CUBICLE';
        v_desc := 'Se deshabilitó el cubículo ' || v_codigo || ' (anterior: ' || COALESCE(OLD.estado, 'available') || ').';
      ELSE
        v_action := 'ADMIN_CHANGED_CUBICLE_STATUS';
        v_desc := 'El cubículo ' || v_codigo || ' cambió de ' || COALESCE(OLD.estado, 'available') || ' a ' || NEW.estado || '.';
      END IF;

      v_details := jsonb_build_object(
        'description', v_desc,
        'codigo', NEW.codigo,
        'nombre', NEW.nombre,
        'old_status', OLD.estado,
        'new_status', NEW.estado
      );

      INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
      VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);

    -- B) Actualización de datos del cubículo (sin cambio de estado)
    ELSIF OLD.nombre IS DISTINCT FROM NEW.nombre
       OR OLD.codigo IS DISTINCT FROM NEW.codigo
       OR OLD.capacidad IS DISTINCT FROM NEW.capacidad
       OR OLD.ubicacion IS DISTINCT FROM NEW.ubicacion
       OR OLD.descripcion IS DISTINCT FROM NEW.descripcion
       OR OLD.area IS DISTINCT FROM NEW.area
       OR OLD.building_id IS DISTINCT FROM NEW.building_id
       OR OLD.floor_id IS DISTINCT FROM NEW.floor_id THEN
      v_action := 'ADMIN_UPDATED_CUBICLE';
      v_desc := 'Se actualizó la información del cubículo ' || v_codigo || '.';
      v_details := jsonb_build_object(
        'description', v_desc,
        'codigo', NEW.codigo,
        'nombre', NEW.nombre,
        'capacidad', NEW.capacidad,
        'estado', NEW.estado
      );

      INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
      VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);
    END IF;

  ELSIF TG_OP = 'DELETE' THEN
    v_codigo := COALESCE(NULLIF(TRIM(OLD.codigo), ''), OLD.nombre, 'Cubículo');
    v_action := 'ADMIN_DELETED_CUBICLE';
    v_desc := 'Se eliminó el cubículo ' || v_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'codigo', OLD.codigo,
      'nombre', OLD.nombre
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'cubiculos', OLD.id::TEXT, v_details);
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_cubiculos_activity ON public.cubiculos;
CREATE TRIGGER tr_log_admin_cubiculos_activity
  AFTER INSERT OR UPDATE OR DELETE ON public.cubiculos
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_cubiculos_activity();

-- 6. Trigger automático transaccional SECURITY DEFINER sobre public.reservas
-- Genera únicamente cuando el actor es ADMINISTRADOR (public.is_admin()):
-- - ADMIN_CONFIRMED_RESERVATION
-- - ADMIN_CANCELLED_RESERVATION
-- Si un estudiante cancela su propia reserva (NOT public.is_admin()), NO genera log administrativo.
CREATE OR REPLACE FUNCTION public.log_admin_reservas_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_cub_codigo TEXT;
  v_fecha_ddmmyyyy TEXT;
  v_hora_inicio TEXT;
  v_hora_fin TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  -- Diferenciar actor: si quien ejecuta el UPDATE es el estudiante (no admin), no registrar log administrativo
  IF NOT public.is_admin() THEN
    RETURN NEW;
  END IF;

  IF OLD.estado IS NOT DISTINCT FROM NEW.estado THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_fecha_ddmmyyyy := TO_CHAR(NEW.fecha, 'DD/MM/YYYY');
  v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  IF NEW.estado = 'confirmed' THEN
    v_action := 'ADMIN_CONFIRMED_RESERVATION';
    v_desc := 'Se confirmó la reserva del cubículo ' || v_cub_codigo || ' para el ' || v_fecha_ddmmyyyy || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
  ELSIF NEW.estado = 'cancelled' THEN
    v_action := 'ADMIN_CANCELLED_RESERVATION';
    v_desc := 'Se canceló la reserva del cubículo ' || v_cub_codigo || ' para el ' || v_fecha_ddmmyyyy || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
  ELSE
    RETURN NEW;
  END IF;

  v_details := jsonb_build_object(
    'description', v_desc,
    'cubiculo_codigo', v_cub_codigo,
    'fecha', NEW.fecha,
    'hora_inicio', v_hora_inicio,
    'hora_fin', v_hora_fin,
    'old_status', OLD.estado,
    'new_status', NEW.estado
  );

  INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
  VALUES (v_uid, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_reservas_activity ON public.reservas;
CREATE TRIGGER tr_log_admin_reservas_activity
  AFTER UPDATE OF estado ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_reservas_activity();

NOTIFY pgrst, 'reload schema';

COMMIT;
