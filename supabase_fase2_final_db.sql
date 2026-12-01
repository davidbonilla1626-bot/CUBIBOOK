-- ============================================================
-- CUBIBOOK - FASE 2 FINAL: PROFILES, RESERVAS, LOGS Y CÓDIGO ADMIN
-- Transacción atómica: si ocurre cualquier error, hace ROLLBACK total.
-- ============================================================

BEGIN;

-- 1. PROFILES: Nombres y Apellidos separados
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='nombres') THEN
    ALTER TABLE public.profiles ADD COLUMN nombres TEXT;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='apellidos') THEN
    ALTER TABLE public.profiles ADD COLUMN apellidos TEXT;
  END IF;
END $$;

UPDATE public.profiles
SET 
  nombres = COALESCE(nombres, SPLIT_PART(TRIM(nombre), ' ', 1)),
  apellidos = COALESCE(
    apellidos, 
    NULLIF(TRIM(SUBSTRING(TRIM(nombre) FROM LENGTH(SPLIT_PART(TRIM(nombre), ' ', 1)) + 1)), ''),
    'Estudiante'
  )
WHERE nombres IS NULL OR apellidos IS NULL;

-- 2. TABLA: activity_logs (Auditoría Administrativa)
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

ALTER TABLE public.activity_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "activity_logs_admin_select_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_admin_insert_policy" ON public.activity_logs;

CREATE POLICY "activity_logs_admin_select_policy" ON public.activity_logs
  FOR SELECT TO authenticated USING (public.is_admin());
CREATE POLICY "activity_logs_admin_insert_policy" ON public.activity_logs
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());

-- 3. RESERVAS: Normalización de estados a pending, confirmed, cancelled, completed
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_estado_valido;
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_estado_check;

UPDATE public.reservas
SET estado = CASE
  WHEN LOWER(TRIM(estado)) IN ('pendiente', 'pending') THEN 'pending'
  WHEN LOWER(TRIM(estado)) IN ('confirmada', 'confirmed') THEN 'confirmed'
  WHEN LOWER(TRIM(estado)) IN ('cancelada', 'cancelled') THEN 'cancelled'
  WHEN LOWER(TRIM(estado)) IN ('completada', 'completed') THEN 'completed'
  ELSE 'pending'
END;

ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_estado_check
  CHECK (estado IN ('pending', 'confirmed', 'cancelled', 'completed'));

ALTER TABLE public.reservas ALTER COLUMN estado SET DEFAULT 'pending';

-- 4. SECRETO ADMINISTRATIVO OFICIAL EN private.app_secrets
CREATE SCHEMA IF NOT EXISTS private;
CREATE TABLE IF NOT EXISTS private.app_secrets (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

REVOKE ALL ON SCHEMA private FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE private.app_secrets FROM PUBLIC, anon, authenticated;

INSERT INTO private.app_secrets (key, value, updated_at)
VALUES ('ADMIN_INVITE_CODE', 'CUBIBOOK-ADMIN-2026', NOW())
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = NOW();

-- 5. RPC validate_admin_code y verify_and_assign_admin_role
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

  IF v_secret IS NULL OR TRIM(v_secret) = '' THEN
    RETURN FALSE;
  END IF;

  RETURN (TRIM(p_code) = TRIM(v_secret));
END;
$$;

REVOKE ALL ON FUNCTION public.validate_admin_code(TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.validate_admin_code(TEXT) TO anon, authenticated;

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
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'No hay sesión de usuario activa.');
  END IF;

  SELECT value INTO v_secret
  FROM private.app_secrets
  WHERE key = 'ADMIN_INVITE_CODE';

  IF v_secret IS NULL OR TRIM(v_secret) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'El secreto administrativo no está configurado en el servidor.');
  END IF;

  IF p_invite_code IS NULL OR TRIM(p_invite_code) <> TRIM(v_secret) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Código administrativo incorrecto.');
  END IF;

  INSERT INTO public.user_roles (user_id, role, rol, updated_at)
  VALUES (v_user_id, 'admin', 'admin', NOW())
  ON CONFLICT (user_id)
  DO UPDATE SET role = 'admin', rol = 'admin', updated_at = NOW();

  RETURN jsonb_build_object('success', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.verify_and_assign_admin_role(TEXT) TO authenticated;

-- 6. Trigger handle_new_user actualizado para poblar nombres y apellidos
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_nombres TEXT;
  v_apellidos TEXT;
  v_nombre_completo TEXT;
  v_codigo TEXT;
  v_email TEXT;
BEGIN
  v_nombres := COALESCE(
    NEW.raw_user_meta_data->>'nombres',
    NEW.raw_user_meta_data->>'nombre',
    SPLIT_PART(NEW.email, '@', 1)
  );

  v_apellidos := COALESCE(
    NEW.raw_user_meta_data->>'apellidos',
    ''
  );

  v_nombre_completo := TRIM(v_nombres || ' ' || v_apellidos);
  v_email := NEW.email;
  v_codigo := COALESCE(NEW.raw_user_meta_data->>'codigo', SPLIT_PART(NEW.email, '@', 1));

  INSERT INTO public.profiles (
    id,
    nombres,
    apellidos,
    nombre,
    codigo,
    email,
    correo,
    created_at,
    updated_at
  )
  VALUES (
    NEW.id,
    v_nombres,
    v_apellidos,
    v_nombre_completo,
    v_codigo,
    v_email,
    v_email,
    NOW(),
    NOW()
  )
  ON CONFLICT (id) DO UPDATE SET
    nombres = COALESCE(public.profiles.nombres, EXCLUDED.nombres),
    apellidos = COALESCE(public.profiles.apellidos, EXCLUDED.apellidos),
    nombre = COALESCE(public.profiles.nombre, EXCLUDED.nombre),
    email = COALESCE(public.profiles.email, EXCLUDED.email),
    correo = COALESCE(public.profiles.correo, EXCLUDED.correo),
    updated_at = NOW();

  INSERT INTO public.user_roles (user_id, role, rol, updated_at)
  VALUES (NEW.id, 'student', 'student', NOW())
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
