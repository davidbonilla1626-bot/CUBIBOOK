-- ============================================================
-- CUBIBOOK - ESQUEMA DE AUTENTICACIÓN Y ROLES SEGUROS
-- Compatible con PostgreSQL y Supabase Auth
-- ============================================================

-- 1. Extensiones necesarias
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 2. Asegurar estructura de la tabla 'profiles'
CREATE TABLE IF NOT EXISTS public.profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  nombre TEXT,
  codigo TEXT,
  carnet TEXT,
  matricula TEXT,
  email TEXT,
  correo TEXT,
  telefono TEXT,
  carrera TEXT DEFAULT 'Estudiante Universitario',
  semestre TEXT DEFAULT 'Ciclo Activo',
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Agregar columnas necesarias si 'profiles' ya existía previamente sin ellas
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='codigo') THEN
    ALTER TABLE public.profiles ADD COLUMN codigo TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='carnet') THEN
    ALTER TABLE public.profiles ADD COLUMN carnet TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='matricula') THEN
    ALTER TABLE public.profiles ADD COLUMN matricula TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='nombre') THEN
    ALTER TABLE public.profiles ADD COLUMN nombre TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='email') THEN
    ALTER TABLE public.profiles ADD COLUMN email TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='correo') THEN
    ALTER TABLE public.profiles ADD COLUMN correo TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='telefono') THEN
    ALTER TABLE public.profiles ADD COLUMN telefono TEXT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='carrera') THEN
    ALTER TABLE public.profiles ADD COLUMN carrera TEXT DEFAULT 'Estudiante Universitario';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='semestre') THEN
    ALTER TABLE public.profiles ADD COLUMN semestre TEXT DEFAULT 'Ciclo Activo';
  END IF;
END $$;

-- Verificación de duplicados antes de crear índices únicos sobre codigo y carnet (Punto 8)
DO $$
DECLARE
  v_dup_codigo INT := 0;
  v_dup_carnet INT := 0;
BEGIN
  -- Comprobar duplicados en codigo
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='codigo') THEN
    SELECT COUNT(*) INTO v_dup_codigo
    FROM (
      SELECT LOWER(TRIM(codigo))
      FROM public.profiles
      WHERE codigo IS NOT NULL AND TRIM(codigo) <> ''
      GROUP BY LOWER(TRIM(codigo))
      HAVING COUNT(*) > 1
    ) sub_codigo;

    IF v_dup_codigo > 0 THEN
      RAISE NOTICE '⚠️ Existen % valores duplicados en profiles.codigo. Se omite la creación de profiles_codigo_unique_idx para no romper la migración.', v_dup_codigo;
    ELSE
      CREATE UNIQUE INDEX IF NOT EXISTS profiles_codigo_unique_idx
        ON public.profiles (LOWER(TRIM(codigo)))
        WHERE codigo IS NOT NULL AND TRIM(codigo) <> '';
    END IF;
  END IF;

  -- Comprobar duplicados en carnet
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='carnet') THEN
    SELECT COUNT(*) INTO v_dup_carnet
    FROM (
      SELECT LOWER(TRIM(carnet))
      FROM public.profiles
      WHERE carnet IS NOT NULL AND TRIM(carnet) <> ''
      GROUP BY LOWER(TRIM(carnet))
      HAVING COUNT(*) > 1
    ) sub_carnet;

    IF v_dup_carnet > 0 THEN
      RAISE NOTICE '⚠️ Existen % valores duplicados en profiles.carnet. Se omite la creación de profiles_carnet_unique_idx para no romper la migración.', v_dup_carnet;
    ELSE
      CREATE UNIQUE INDEX IF NOT EXISTS profiles_carnet_unique_idx
        ON public.profiles (LOWER(TRIM(carnet)))
        WHERE carnet IS NOT NULL AND TRIM(carnet) <> '';
    END IF;
  END IF;
END $$;

-- 3. Asegurar estructura de la tabla 'user_roles'
CREATE TABLE IF NOT EXISTS public.user_roles (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  rol TEXT NOT NULL DEFAULT 'estudiante' CHECK (rol IN ('estudiante', 'administrador')),
  role TEXT,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Asegurar compatibilidad de columnas rol / role
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='user_roles' AND column_name='rol') THEN
    ALTER TABLE public.user_roles ADD COLUMN rol TEXT NOT NULL DEFAULT 'estudiante';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='user_roles' AND column_name='role') THEN
    ALTER TABLE public.user_roles ADD COLUMN role TEXT;
  END IF;
END $$;

-- Asegurar restricción/índice UNIQUE sobre user_id antes de operaciones ON CONFLICT (Punto 9)
DO $$
DECLARE
  v_dup_user_id INT := 0;
  v_has_unique BOOLEAN := false;
BEGIN
  SELECT EXISTS (
    SELECT 1
    FROM pg_index i
    JOIN pg_class c ON c.oid = i.indrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum = ANY(i.indkey)
    WHERE n.nspname = 'public'
      AND c.relname = 'user_roles'
      AND i.indisunique = true
      AND a.attname = 'user_id'
  ) INTO v_has_unique;

  IF NOT v_has_unique THEN
    -- Detectar si existen duplicados antes de crear el índice
    SELECT COUNT(*) INTO v_dup_user_id
    FROM (
      SELECT user_id
      FROM public.user_roles
      WHERE user_id IS NOT NULL
      GROUP BY user_id
      HAVING COUNT(*) > 1
    ) dups;

    IF v_dup_user_id > 0 THEN
      RAISE NOTICE '⚠️ Existen % user_id duplicados en public.user_roles. Se omite la creación del índice único sobre user_id para no romper la migración.', v_dup_user_id;
    ELSE
      CREATE UNIQUE INDEX IF NOT EXISTS user_roles_user_id_unique_idx
        ON public.user_roles (user_id);
    END IF;
  END IF;
END $$;

-- Sincronizar automáticamente rol y role si ambas columnas están presentes
CREATE OR REPLACE FUNCTION public.sync_user_roles_columns()
RETURNS trigger AS $$
BEGIN
  IF NEW.rol IS NOT NULL AND NEW.role IS NULL THEN
    NEW.role := NEW.rol;
  ELSIF NEW.role IS NOT NULL AND NEW.rol IS NULL THEN
    NEW.rol := NEW.role;
  ELSIF NEW.rol IS NOT NULL THEN
    NEW.role := NEW.rol;
  END IF;
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_sync_user_roles ON public.user_roles;
CREATE TRIGGER trg_sync_user_roles
  BEFORE INSERT OR UPDATE ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.sync_user_roles_columns();

-- 4. Esquema privado y almacenamiento seguro del secreto ADMIN_INVITE_CODE
CREATE SCHEMA IF NOT EXISTS private;

CREATE TABLE IF NOT EXISTS private.app_secrets (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- Bloqueo absoluto de acceso externo al esquema privado (invisible a anon y authenticated)
REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE private.app_secrets FROM PUBLIC, anon, authenticated;

-- Guardar el código secreto de autorización en la tabla privada
INSERT INTO private.app_secrets (key, value)
VALUES ('ADMIN_INVITE_CODE', 'biblioteca2026')
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = NOW();

-- 5. Función SECURITY DEFINER para comprobar si el usuario actual es administrador (Punto 1)
-- Evita recursión infinita en las políticas RLS de user_roles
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
      AND (rol = 'administrador' OR role = 'administrador')
  );
END;
$$;

-- 6. Función segura para validar el código de autorización administrativa del lado del servidor (Punto 3)
-- Sin contraseñas de respaldo hardcodeadas: falla si el secreto no está configurado en private.app_secrets
CREATE OR REPLACE FUNCTION public.validate_admin_code(p_code TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_secret TEXT;
BEGIN
  IF p_code IS NULL OR TRIM(p_code) = '' THEN
    RETURN FALSE;
  END IF;

  SELECT value INTO v_secret
  FROM private.app_secrets
  WHERE key = 'ADMIN_INVITE_CODE';

  -- Si private.app_secrets no contiene el secreto, la validación falla (no hay fallback con contraseña incorporada)
  IF v_secret IS NULL OR TRIM(v_secret) = '' THEN
    RETURN FALSE;
  END IF;

  RETURN (TRIM(p_code) = TRIM(v_secret));
END;
$$;

-- 7. Función segura para verificar y asignar rol de administrador (Puntos 3 y 5)
-- Mantenida para usuarios autenticados; falla si el secreto no existe en private.app_secrets
CREATE OR REPLACE FUNCTION public.verify_and_assign_admin_role(p_invite_code TEXT)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id UUID := auth.uid();
  v_secret TEXT;
BEGIN
  -- Validar que el usuario que llama está autenticado
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'No hay sesión de usuario activa.');
  END IF;

  SELECT value INTO v_secret
  FROM private.app_secrets
  WHERE key = 'ADMIN_INVITE_CODE';

  -- Si el secreto no existe en private.app_secrets, fallar inmediatamente sin contraseña de respaldo
  IF v_secret IS NULL OR TRIM(v_secret) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'El secreto administrativo no está configurado en el servidor.');
  END IF;

  -- Comprobar si el código coincide exactamente
  IF p_invite_code IS NULL OR TRIM(p_invite_code) <> TRIM(v_secret) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Código de autorización incorrecto.');
  END IF;

  -- Asignar el rol de administrador de forma segura en public.user_roles
  INSERT INTO public.user_roles (user_id, rol, role, updated_at)
  VALUES (v_user_id, 'administrador', 'administrador', NOW())
  ON CONFLICT (user_id)
  DO UPDATE SET rol = 'administrador', role = 'administrador', updated_at = NOW();

  RETURN jsonb_build_object('success', true);
END;
$$;

-- 8. Función para resolver el correo institucional a partir del código de estudiante (Punto 10)
CREATE OR REPLACE FUNCTION public.get_auth_email_by_identifier(p_identifier TEXT)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean TEXT := LOWER(TRIM(p_identifier));
  v_email TEXT;
BEGIN
  IF v_clean IS NULL OR v_clean = '' THEN
    RETURN NULL;
  END IF;

  -- Si ya contiene '@', es un correo directo
  IF v_clean LIKE '%@%' THEN
    RETURN v_clean;
  END IF;

  -- Buscar en la tabla profiles por código, carnet o matrícula
  SELECT COALESCE(email, correo) INTO v_email
  FROM public.profiles
  WHERE LOWER(TRIM(COALESCE(codigo, ''))) = v_clean
     OR LOWER(TRIM(COALESCE(carnet, ''))) = v_clean
     OR LOWER(TRIM(COALESCE(matricula, ''))) = v_clean
  LIMIT 1;

  IF v_email IS NOT NULL AND v_email <> '' THEN
    RETURN v_email;
  END IF;

  -- Formato estándar de correo institucional UGB
  RETURN v_clean || '@ugb.edu.sv';
END;
$$;

-- 9. Trigger para inicializar perfil y rol 'estudiante' a todo nuevo usuario (Punto 6 y 10)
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

  -- Insertar o actualizar perfil del usuario
  INSERT INTO public.profiles (
    id,
    nombre,
    codigo,
    carnet,
    matricula,
    correo,
    email,
    created_at
  )
  VALUES (
    NEW.id,
    v_nombre,
    v_codigo,
    v_codigo,
    v_codigo,
    v_email,
    v_email,
    NOW()
  )
  ON CONFLICT (id) DO UPDATE SET
    nombre = COALESCE(public.profiles.nombre, EXCLUDED.nombre),
    codigo = COALESCE(public.profiles.codigo, EXCLUDED.codigo),
    carnet = COALESCE(public.profiles.carnet, EXCLUDED.carnet),
    matricula = COALESCE(public.profiles.matricula, EXCLUDED.matricula),
    email = COALESCE(public.profiles.email, EXCLUDED.email),
    correo = COALESCE(public.profiles.correo, EXCLUDED.correo);

  -- Insertar rol 'estudiante' por defecto solo si no existe rol previo (preserva administradores existentes)
  INSERT INTO public.user_roles (user_id, rol, role)
  VALUES (NEW.id, 'estudiante', 'estudiante')
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- 10. Configuración de Políticas de Seguridad RLS
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;

-- Limpieza de políticas existentes
DROP POLICY IF EXISTS "profiles_select_policy" ON public.profiles;
DROP POLICY IF EXISTS "profiles_insert_policy" ON public.profiles;
DROP POLICY IF EXISTS "profiles_update_policy" ON public.profiles;
DROP POLICY IF EXISTS "user_roles_select_policy" ON public.user_roles;
DROP POLICY IF EXISTS "user_roles_insert_policy" ON public.user_roles;
DROP POLICY IF EXISTS "user_roles_update_policy" ON public.user_roles;

-- POLÍTICAS PROFILES (Punto 2):
-- Lectura: Estudiantes solo pueden consultar su propio perfil; administradores pueden consultar los perfiles necesarios
CREATE POLICY "profiles_select_policy"
  ON public.profiles
  FOR SELECT
  TO authenticated
  USING (
    auth.uid() = id
    OR public.is_admin()
  );

-- Inserción: Solo el propio usuario autenticado
CREATE POLICY "profiles_insert_policy"
  ON public.profiles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = id);

-- Actualización: Cada usuario puede actualizar únicamente su propio perfil (o administrador si fuera necesario)
CREATE POLICY "profiles_update_policy"
  ON public.profiles
  FOR UPDATE
  TO authenticated
  USING (
    auth.uid() = id
    OR public.is_admin()
  )
  WITH CHECK (
    auth.uid() = id
    OR public.is_admin()
  );

-- POLÍTICAS USER_ROLES (Punto 1):
-- Lectura: Cada usuario autenticado consulta su propio rol; administradores consultan todos (sin recursión gracias a is_admin())
CREATE POLICY "user_roles_select_policy"
  ON public.user_roles
  FOR SELECT
  TO authenticated
  USING (
    auth.uid() = user_id
    OR public.is_admin()
  );

-- Inserción: Los usuarios autenticados únicamente pueden insertarse a sí mismos el rol 'estudiante'
CREATE POLICY "user_roles_insert_policy"
  ON public.user_roles
  FOR INSERT
  TO authenticated
  WITH CHECK (
    auth.uid() = user_id AND (rol = 'estudiante' OR role = 'estudiante')
  );

-- Actualización: Únicamente administradores verificados pueden modificar roles (sin recursión)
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

-- 11. Permisos estrictamente necesarios (Puntos 4 y 5)
-- Revocar accesos a 'anon' y PUBLIC sobre funciones administrativas
REVOKE ALL ON FUNCTION public.is_admin() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.validate_admin_code(TEXT) FROM PUBLIC, anon;

-- Concesión de permisos estrictos
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.verify_and_assign_admin_role(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_auth_email_by_identifier(TEXT) TO authenticated;
