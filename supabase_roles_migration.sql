-- ============================================================
-- CUBIBOOK - MIGRACIÓN FOCALIZADA: ROLES Y PERMISOS
-- Transacción atómica: si ocurre cualquier error, hace ROLLBACK total.
-- ============================================================

BEGIN;

-- 1. Añadir columna updated_at si no existe (sin romper datos)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns 
    WHERE table_schema='public' AND table_name='user_roles' AND column_name='updated_at'
  ) THEN
    ALTER TABLE public.user_roles ADD COLUMN updated_at TIMESTAMPTZ DEFAULT NOW();
  END IF;
END $$;

-- 2. Eliminar preventivamente cualquier constraint CHECK previa
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_rol_valido;
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_rol_check;
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_role_check;
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_check;

-- 3. Pausar temporalmente el trigger de sincronización para actualización por lotes limpia
DROP TRIGGER IF EXISTS trg_sync_user_roles ON public.user_roles;

-- 4. Migrar datos existentes: 'estudiante' -> 'student', 'administrador' -> 'admin'
UPDATE public.user_roles
SET 
  role = CASE 
    WHEN LOWER(TRIM(COALESCE(role, rol, ''))) IN ('administrador', 'admin') THEN 'admin'
    ELSE 'student'
  END,
  rol = CASE 
    WHEN LOWER(TRIM(COALESCE(role, rol, ''))) IN ('administrador', 'admin') THEN 'admin'
    ELSE 'student'
  END,
  updated_at = NOW();

-- 5. Configurar valores por defecto en 'student'
ALTER TABLE public.user_roles ALTER COLUMN rol SET DEFAULT 'student';
ALTER TABLE public.user_roles ALTER COLUMN role SET DEFAULT 'student';

-- 6. Crear la nueva constraint estricta: ÚNICAMENTE 'student' o 'admin'
ALTER TABLE public.user_roles 
  ADD CONSTRAINT user_roles_rol_valido 
  CHECK (
    rol IN ('student', 'admin') 
    AND (role IS NULL OR role IN ('student', 'admin'))
  );

-- 7. Asegurar índice UNIQUE sobre user_id para evitar duplicados
CREATE UNIQUE INDEX IF NOT EXISTS user_roles_user_id_uidx ON public.user_roles (user_id);

-- 8. Actualizar función y trigger de sincronización automática
CREATE OR REPLACE FUNCTION public.sync_user_roles_columns()
RETURNS trigger AS $$
BEGIN
  -- Normalizar rol entrante
  IF NEW.rol IS NOT NULL THEN
    IF LOWER(TRIM(NEW.rol)) IN ('administrador', 'admin') THEN
      NEW.rol := 'admin';
    ELSE
      NEW.rol := 'student';
    END IF;
  END IF;

  -- Normalizar role entrante
  IF NEW.role IS NOT NULL THEN
    IF LOWER(TRIM(NEW.role)) IN ('administrador', 'admin') THEN
      NEW.role := 'admin';
    ELSE
      NEW.role := 'student';
    END IF;
  END IF;

  -- Mantener sincronizadas ambas columnas
  IF NEW.rol IS NOT NULL AND NEW.role IS NULL THEN
    NEW.role := NEW.rol;
  ELSIF NEW.role IS NOT NULL AND NEW.rol IS NULL THEN
    NEW.rol := NEW.role;
  ELSIF NEW.rol IS NOT NULL AND NEW.role IS NOT NULL THEN
    NEW.role := NEW.rol;
  END IF;

  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_sync_user_roles
  BEFORE INSERT OR UPDATE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.sync_user_roles_columns();

-- 9. Trigger handle_new_user(): Asigna por defecto 'student' a todo nuevo usuario
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_codigo TEXT;
  v_nombre TEXT;
  v_email TEXT;
BEGIN
  v_codigo := COALESCE(
    NEW.raw_user_meta_data->>'codigo',
    NEW.raw_user_meta_data->>'carnet',
    SPLIT_PART(NEW.email, '@', 1)
  );

  v_nombre := COALESCE(
    NEW.raw_user_meta_data->>'nombre',
    NEW.raw_user_meta_data->>'full_name',
    'Estudiante'
  );

  v_email := NEW.email;

  -- Registrar o actualizar perfil del usuario
  INSERT INTO public.profiles (
    id,
    nombre,
    codigo,
    carnet,
    matricula,
    correo,
    email,
    created_at,
    updated_at
  )
  VALUES (
    NEW.id,
    v_nombre,
    v_codigo,
    v_codigo,
    v_codigo,
    v_email,
    v_email,
    NOW(),
    NOW()
  )
  ON CONFLICT (id) DO UPDATE SET
    nombre = COALESCE(public.profiles.nombre, EXCLUDED.nombre),
    codigo = COALESCE(public.profiles.codigo, EXCLUDED.codigo),
    carnet = COALESCE(public.profiles.carnet, EXCLUDED.carnet),
    matricula = COALESCE(public.profiles.matricula, EXCLUDED.matricula),
    email = COALESCE(public.profiles.email, EXCLUDED.email),
    correo = COALESCE(public.profiles.correo, EXCLUDED.correo),
    updated_at = NOW();

  -- Asignar rol 'student' por defecto (solo si no existe rol previo)
  INSERT INTO public.user_roles (user_id, rol, role, updated_at)
  VALUES (NEW.id, 'student', 'student', NOW())
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 10. Actualizar función is_admin() para evaluar 'admin'
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  RETURN EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = auth.uid()
      AND (LOWER(TRIM(role)) = 'admin' OR LOWER(TRIM(rol)) = 'admin')
  );
END;
$$;

REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

-- 11. Políticas RLS estrictas: Un estudiante JAMÁS puede autoasignarse 'admin'
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "user_roles_select_policy" ON public.user_roles;
DROP POLICY IF EXISTS "user_roles_insert_policy" ON public.user_roles;
DROP POLICY IF EXISTS "user_roles_update_policy" ON public.user_roles;

-- SELECT: Consulta su propio rol o si es admin consulta todos
CREATE POLICY "user_roles_select_policy"
  ON public.user_roles
  FOR SELECT
  TO authenticated
  USING (
    auth.uid() = user_id
    OR public.is_admin()
  );

-- INSERT: Solo el propio usuario y ÚNICAMENTE con rol 'student'
CREATE POLICY "user_roles_insert_policy"
  ON public.user_roles
  FOR INSERT
  TO authenticated
  WITH CHECK (
    auth.uid() = user_id 
    AND (LOWER(TRIM(rol)) = 'student' OR rol IS NULL)
    AND (LOWER(TRIM(role)) = 'student' OR role IS NULL)
  );

-- UPDATE: Prohibido a usuarios regulares. Solo administradores pueden modificar roles
CREATE POLICY "user_roles_update_policy"
  ON public.user_roles
  FOR UPDATE
  TO authenticated
  USING (
    public.is_admin()
  )
  WITH CHECK (
    public.is_admin()
  );

-- 12. Notificar recarga de caché a PostgREST
NOTIFY pgrst, 'reload schema';

COMMIT;
