-- ============================================================
-- CUBIBOOK - MIGRACIÓN FASE 2: BASE DE DATOS Y RELACIONES
-- Compatible con PostgreSQL y Supabase
-- Operación NO destructiva (preserva datos, cubículos y reservas)
-- ============================================================

-- ============================================================
-- BLOQUE 1: RESPALDO LÓGICO PREVENTIVO
-- ============================================================
CREATE TABLE IF NOT EXISTS public._backup_profiles_fase1 AS 
  SELECT * FROM public.profiles;

CREATE TABLE IF NOT EXISTS public._backup_user_roles_fase1 AS 
  SELECT * FROM public.user_roles;

CREATE TABLE IF NOT EXISTS public._backup_cubiculos_fase1 AS 
  SELECT * FROM public.cubiculos;

CREATE TABLE IF NOT EXISTS public._backup_reservas_fase1 AS 
  SELECT * FROM public.reservas;

-- ============================================================
-- BLOQUE 2: ESTANDARIZACIÓN DE PROFILES
-- ============================================================
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='nombres') THEN
    ALTER TABLE public.profiles ADD COLUMN nombres TEXT;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='profiles' AND column_name='apellidos') THEN
    ALTER TABLE public.profiles ADD COLUMN apellidos TEXT;
  END IF;
END $$;

-- Poblar nombres y apellidos desde el nombre existente si estaban nulos
UPDATE public.profiles
SET 
  nombres = COALESCE(nombres, SPLIT_PART(TRIM(nombre), ' ', 1)),
  apellidos = COALESCE(
    apellidos, 
    NULLIF(TRIM(SUBSTRING(TRIM(nombre) FROM LENGTH(SPLIT_PART(TRIM(nombre), ' ', 1)) + 1)), ''),
    'Estudiante'
  )
WHERE nombres IS NULL OR apellidos IS NULL;

-- ============================================================
-- BLOQUE 3: CORRECCIÓN Y NORMALIZACIÓN DE USER_ROLES
-- ============================================================
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='user_roles' AND column_name='updated_at') THEN
    ALTER TABLE public.user_roles ADD COLUMN updated_at TIMESTAMPTZ DEFAULT NOW();
  END IF;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS user_roles_user_id_uidx ON public.user_roles (user_id);

UPDATE public.user_roles
SET 
  role = CASE 
    WHEN LOWER(TRIM(COALESCE(role, rol))) IN ('administrador', 'admin') THEN 'admin'
    ELSE 'student'
  END,
  rol = CASE 
    WHEN LOWER(TRIM(COALESCE(role, rol))) IN ('administrador', 'admin') THEN 'admin'
    ELSE 'student'
  END,
  updated_at = NOW();

ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_rol_check;
ALTER TABLE public.user_roles DROP CONSTRAINT IF EXISTS user_roles_role_check;

ALTER TABLE public.user_roles 
  ADD CONSTRAINT user_roles_role_check 
  CHECK (role IN ('student', 'admin', 'estudiante', 'administrador'));

-- ============================================================
-- BLOQUE 4: TABLAS NORMALIZADAS DE EDIFICIOS, PISOS, RECURSOS Y HORARIOS
-- ============================================================
CREATE TABLE IF NOT EXISTS public.buildings (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  codigo TEXT UNIQUE NOT NULL,
  nombre TEXT NOT NULL,
  descripcion TEXT,
  activo BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.floors (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  building_id UUID NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
  numero INT NOT NULL,
  nombre TEXT NOT NULL,
  descripcion TEXT,
  activo BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (building_id, numero)
);

CREATE TABLE IF NOT EXISTS public.resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  nombre TEXT UNIQUE NOT NULL,
  icono TEXT DEFAULT 'Sparkles',
  descripcion TEXT,
  activo BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS public.cubicle_resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubicle_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  resource_id UUID NOT NULL REFERENCES public.resources(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (cubicle_id, resource_id)
);

CREATE TABLE IF NOT EXISTS public.schedules (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubicle_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  dia_semana INT NOT NULL CHECK (dia_semana BETWEEN 1 AND 7),
  hora_apertura TIME NOT NULL,
  hora_cierre TIME NOT NULL,
  activo BOOLEAN DEFAULT true,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT schedule_horas_validas CHECK (hora_cierre > hora_apertura),
  UNIQUE (cubicle_id, dia_semana)
);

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

-- Insertar datos maestros iniciales
INSERT INTO public.buildings (codigo, nombre, descripcion)
VALUES ('EDIF-CENTRAL', 'Biblioteca Central', 'Edificio principal de biblioteca universitaria')
ON CONFLICT (codigo) DO NOTHING;

DO $$
DECLARE
  v_building_id UUID;
BEGIN
  SELECT id INTO v_building_id FROM public.buildings WHERE codigo = 'EDIF-CENTRAL' LIMIT 1;
  
  IF v_building_id IS NOT NULL THEN
    INSERT INTO public.floors (building_id, numero, nombre, descripcion)
    VALUES 
      (v_building_id, 1, 'Primera Planta', 'Salas de estudio grupal y mediateca'),
      (v_building_id, 2, 'Segunda Planta', 'Área de estudio silencioso y cubículos avanzados')
    ON CONFLICT (building_id, numero) DO NOTHING;
  END IF;
END $$;

INSERT INTO public.resources (nombre, icono, descripcion)
VALUES 
  ('Pantalla Smart TV', 'Tv', 'Pantalla de alta resolución con conexión HDMI/inalámbrica'),
  ('Pizarra Acrílica', 'Presentation', 'Pizarra blanca con marcadores y borrador'),
  ('Aire Acondicionado', 'Wind', 'Control de climatización independiente'),
  ('Tomas de Corriente', 'Zap', 'Enchufes y puertos USB integrados en mesa'),
  ('Computadora de Consulta', 'Monitor', 'Equipo de cómputo para investigación')
ON CONFLICT (nombre) DO NOTHING;

-- ============================================================
-- BLOQUE 5: ENRIQUECIMIENTO Y NORMALIZACIÓN DE CUBICULOS
-- ============================================================
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='cubiculos' AND column_name='codigo') THEN
    ALTER TABLE public.cubiculos ADD COLUMN codigo TEXT;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='cubiculos' AND column_name='area') THEN
    ALTER TABLE public.cubiculos ADD COLUMN area TEXT;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='cubiculos' AND column_name='building_id') THEN
    ALTER TABLE public.cubiculos ADD COLUMN building_id UUID REFERENCES public.buildings(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='cubiculos' AND column_name='floor_id') THEN
    ALTER TABLE public.cubiculos ADD COLUMN floor_id UUID REFERENCES public.floors(id) ON DELETE SET NULL;
  END IF;
END $$;

DO $$
DECLARE
  v_building_id UUID;
  v_floor1_id UUID;
  v_floor2_id UUID;
BEGIN
  SELECT id INTO v_building_id FROM public.buildings WHERE codigo = 'EDIF-CENTRAL' LIMIT 1;
  SELECT id INTO v_floor1_id FROM public.floors WHERE building_id = v_building_id AND numero = 1 LIMIT 1;
  SELECT id INTO v_floor2_id FROM public.floors WHERE building_id = v_building_id AND numero = 2 LIMIT 1;

  -- Cubículo 01 -> C-01 (Piso 1)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-01'),
    area = COALESCE(area, 'Sala Silenciosa'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor1_id),
    estado = CASE WHEN estado IN ('activo', 'disponible') THEN 'available' ELSE estado END
  WHERE nombre ILIKE '%Cubículo 01%' OR nombre ILIKE '%A-101%';

  -- Cubículo 02 -> C-02 (Piso 1)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-02'),
    area = COALESCE(area, 'Ala Este'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor1_id),
    estado = CASE WHEN estado IN ('activo', 'disponible') THEN 'available' ELSE estado END
  WHERE nombre ILIKE '%Cubículo 02%' OR nombre ILIKE '%A-102%';

  -- Cubículo 03 -> C-03 (Piso 2)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-03'),
    area = COALESCE(area, 'Mediateca'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor2_id),
    estado = CASE WHEN estado IN ('activo', 'disponible') THEN 'available' ELSE estado END
  WHERE nombre ILIKE '%Cubículo 03%' OR nombre ILIKE '%B-201%';

  -- Cubículo 04 -> C-04 (Piso 2)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-04'),
    area = COALESCE(area, 'Ala Oeste'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor2_id),
    estado = CASE WHEN estado IN ('activo', 'disponible') THEN 'available' ELSE estado END
  WHERE nombre ILIKE '%Cubículo 04%' OR nombre ILIKE '%B-202%';

  UPDATE public.cubiculos
  SET codigo = 'C-' || SUBSTRING(id::text, 1, 4)
  WHERE codigo IS NULL;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS cubiculos_codigo_uidx ON public.cubiculos (UPPER(TRIM(codigo)));

ALTER TABLE public.cubiculos DROP CONSTRAINT IF EXISTS cubiculos_estado_check;
ALTER TABLE public.cubiculos
  ADD CONSTRAINT cubiculos_estado_check
  CHECK (estado IN ('available', 'occupied', 'maintenance', 'disabled', 'activo', 'mantenimiento', 'inactivo'));

-- Asignar horarios de Lunes a Sábado a cubículos
INSERT INTO public.schedules (cubicle_id, dia_semana, hora_apertura, hora_cierre)
SELECT c.id, d.dia, '08:00'::TIME, '18:00'::TIME
FROM public.cubiculos c
CROSS JOIN (VALUES (1), (2), (3), (4), (5), (6)) AS d(dia)
ON CONFLICT (cubicle_id, dia_semana) DO NOTHING;

-- Asociar recursos representativos a cubículos existentes
DO $$
DECLARE
  v_c1 UUID; v_c2 UUID; v_c3 UUID; v_c4 UUID;
  v_tv UUID; v_pizarra UUID; v_clima UUID; v_tomas UUID; v_pc UUID;
BEGIN
  SELECT id INTO v_c1 FROM public.cubiculos WHERE codigo = 'C-01' LIMIT 1;
  SELECT id INTO v_c2 FROM public.cubiculos WHERE codigo = 'C-02' LIMIT 1;
  SELECT id INTO v_c3 FROM public.cubiculos WHERE codigo = 'C-03' LIMIT 1;
  SELECT id INTO v_c4 FROM public.cubiculos WHERE codigo = 'C-04' LIMIT 1;

  SELECT id INTO v_tv FROM public.resources WHERE nombre = 'Pantalla Smart TV' LIMIT 1;
  SELECT id INTO v_pizarra FROM public.resources WHERE nombre = 'Pizarra Acrílica' LIMIT 1;
  SELECT id INTO v_clima FROM public.resources WHERE nombre = 'Aire Acondicionado' LIMIT 1;
  SELECT id INTO v_tomas FROM public.resources WHERE nombre = 'Tomas de Corriente' LIMIT 1;
  SELECT id INTO v_pc FROM public.resources WHERE nombre = 'Computadora de Consulta' LIMIT 1;

  IF v_c1 IS NOT NULL AND v_pizarra IS NOT NULL THEN
    INSERT INTO public.cubicle_resources (cubicle_id, resource_id) VALUES (v_c1, v_pizarra), (v_c1, v_tomas) ON CONFLICT DO NOTHING;
  END IF;

  IF v_c2 IS NOT NULL AND v_tv IS NOT NULL THEN
    INSERT INTO public.cubicle_resources (cubicle_id, resource_id) VALUES (v_c2, v_tv), (v_c2, v_tomas), (v_c2, v_clima) ON CONFLICT DO NOTHING;
  END IF;

  IF v_c3 IS NOT NULL AND v_tv IS NOT NULL THEN
    INSERT INTO public.cubicle_resources (cubicle_id, resource_id) VALUES (v_c3, v_tv), (v_c3, v_pizarra), (v_c3, v_clima), (v_c3, v_tomas) ON CONFLICT DO NOTHING;
  END IF;

  IF v_c4 IS NOT NULL AND v_pc IS NOT NULL THEN
    INSERT INTO public.cubicle_resources (cubicle_id, resource_id) VALUES (v_c4, v_pc), (v_c4, v_tv), (v_c4, v_pizarra), (v_c4, v_clima), (v_c4, v_tomas) ON CONFLICT DO NOTHING;
  END IF;
END $$;

-- ============================================================
-- BLOQUE 6: NORMALIZACIÓN DE ESTADOS EN RESERVAS
-- ============================================================
UPDATE public.reservas
SET estado = CASE
  WHEN estado IN ('pendiente', 'pending') THEN 'pending'
  WHEN estado IN ('confirmada', 'confirmed') THEN 'confirmed'
  WHEN estado IN ('cancelada', 'cancelled') THEN 'cancelled'
  WHEN estado IN ('completada', 'completed') THEN 'completed'
  ELSE 'pending'
END;

ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_estado_valido;
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_estado_check;

ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_estado_check
  CHECK (estado IN ('pending', 'confirmed', 'cancelled', 'completed', 'pendiente', 'confirmada', 'cancelada', 'completada'));

-- ============================================================
-- BLOQUE 7: SECRETO ADMINISTRATIVO OFICIAL
-- ============================================================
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

-- ============================================================
-- BLOQUE 8: FUNCIONES RPC Y TRIGGERS DE SEGURIDAD
-- ============================================================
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
      AND (
        LOWER(TRIM(role)) IN ('admin', 'administrador')
        OR LOWER(TRIM(rol)) IN ('admin', 'administrador')
      )
  );
END;
$$;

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
GRANT EXECUTE ON FUNCTION public.is_admin() TO authenticated;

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

  INSERT INTO public.profiles (
    id,
    nombres,
    apellidos,
    nombre,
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

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Notificar recarga de caché de esquema para PostgREST
NOTIFY pgrst, 'reload schema';
