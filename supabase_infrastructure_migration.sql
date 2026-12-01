-- ============================================================
-- CUBIBOOK - MIGRACIÓN FOCALIZADA: INFRAESTRUCTURA FÍSICA Y RLS
-- Edificios, Pisos, Recursos, Horarios y Políticas RLS
-- Transacción atómica: si ocurre cualquier error, hace ROLLBACK total.
-- ============================================================

BEGIN;

-- 1. TABLA: buildings (Edificios)
CREATE TABLE IF NOT EXISTS public.buildings (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  codigo TEXT UNIQUE NOT NULL,
  nombre TEXT NOT NULL,
  descripcion TEXT,
  activo BOOLEAN DEFAULT true NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW()
);

-- 2. TABLA: floors (Pisos)
CREATE TABLE IF NOT EXISTS public.floors (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  building_id UUID NOT NULL REFERENCES public.buildings(id) ON DELETE CASCADE,
  numero INT NOT NULL,
  nombre TEXT NOT NULL,
  descripcion TEXT,
  activo BOOLEAN DEFAULT true NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  updated_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (building_id, numero)
);

-- 3. TABLA: resources (Recursos)
CREATE TABLE IF NOT EXISTS public.resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  nombre TEXT UNIQUE NOT NULL,
  icono TEXT DEFAULT 'Sparkles',
  descripcion TEXT,
  activo BOOLEAN DEFAULT true NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

-- 4. ADAPTAR COLUMNAS EN public.cubiculos (Preservando ubicacion y datos existentes)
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

-- 5. TABLA: cubicle_resources (Relación N:M Cubículos - Recursos)
CREATE TABLE IF NOT EXISTS public.cubicle_resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubicle_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  resource_id UUID NOT NULL REFERENCES public.resources(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (cubicle_id, resource_id)
);

-- 6. TABLA: schedules (Horarios configurables por cubículo)
CREATE TABLE IF NOT EXISTS public.schedules (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubicle_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  dia_semana INT NOT NULL CHECK (dia_semana BETWEEN 1 AND 7), -- 1=Lunes ... 7=Domingo
  hora_apertura TIME NOT NULL,
  hora_cierre TIME NOT NULL,
  activo BOOLEAN DEFAULT true NOT NULL,
  created_at TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT schedule_horas_validas CHECK (hora_cierre > hora_apertura),
  UNIQUE (cubicle_id, dia_semana)
);

-- 7. DATOS MAESTROS INICIALES: Edificio Central, Pisos y Recursos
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
  ('Pantalla Smart TV', 'Tv', 'Pantalla de alta resolución con conexión HDMI y soporte inalámbrico'),
  ('Pizarra Acrílica', 'Presentation', 'Pizarra blanca con marcadores y borrador'),
  ('Aire Acondicionado', 'Wind', 'Control de climatización independiente'),
  ('Tomas de Corriente', 'Zap', 'Enchufes eléctricos y puertos USB integrados'),
  ('Computadora de Consulta', 'Monitor', 'Equipo informático de apoyo a la investigación')
ON CONFLICT (nombre) DO NOTHING;

-- 8. VINCULAR Y ENRIQUECER LOS 4 CUBÍCULOS EXISTENTES
DO $$
DECLARE
  v_building_id UUID;
  v_floor1_id UUID;
  v_floor2_id UUID;
BEGIN
  SELECT id INTO v_building_id FROM public.buildings WHERE codigo = 'EDIF-CENTRAL' LIMIT 1;
  SELECT id INTO v_floor1_id FROM public.floors WHERE building_id = v_building_id AND numero = 1 LIMIT 1;
  SELECT id INTO v_floor2_id FROM public.floors WHERE building_id = v_building_id AND numero = 2 LIMIT 1;

  -- Cubículo 01 -> C-01 (Piso 1, Sala Silenciosa)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-01'),
    area = COALESCE(area, 'Sala Silenciosa'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor1_id)
  WHERE nombre ILIKE '%Cubículo 01%' OR nombre ILIKE '%A-101%';

  -- Cubículo 02 -> C-02 (Piso 1, Ala Este)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-02'),
    area = COALESCE(area, 'Ala Este'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor1_id)
  WHERE nombre ILIKE '%Cubículo 02%' OR nombre ILIKE '%A-102%';

  -- Cubículo 03 -> C-03 (Piso 2, Mediateca)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-03'),
    area = COALESCE(area, 'Mediateca'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor2_id)
  WHERE nombre ILIKE '%Cubículo 03%' OR nombre ILIKE '%B-201%';

  -- Cubículo 04 -> C-04 (Piso 2, Ala Oeste)
  UPDATE public.cubiculos
  SET 
    codigo = COALESCE(codigo, 'C-04'),
    area = COALESCE(area, 'Ala Oeste'),
    building_id = COALESCE(building_id, v_building_id),
    floor_id = COALESCE(floor_id, v_floor2_id)
  WHERE nombre ILIKE '%Cubículo 04%' OR nombre ILIKE '%B-202%';

  -- Para cualquier otro cubículo asignar código único
  UPDATE public.cubiculos
  SET codigo = 'C-' || SUBSTRING(id::text, 1, 4)
  WHERE codigo IS NULL;
END $$;

CREATE UNIQUE INDEX IF NOT EXISTS cubiculos_codigo_uidx ON public.cubiculos (UPPER(TRIM(codigo)));

-- 9. ASOCIAR HORARIOS POR DEFECTO A CUBÍCULOS (Lunes a Sábado 08:00 a 18:00)
INSERT INTO public.schedules (cubicle_id, dia_semana, hora_apertura, hora_cierre, activo)
SELECT c.id, d.dia, '08:00'::TIME, '18:00'::TIME, true
FROM public.cubiculos c
CROSS JOIN (VALUES (1), (2), (3), (4), (5), (6)) AS d(dia)
ON CONFLICT (cubicle_id, dia_semana) DO NOTHING;

-- 10. ASOCIAR RECURSOS POR DEFECTO A CUBÍCULOS EXISTENTES (N:M)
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

-- 11. POLÍTICAS ROW LEVEL SECURITY (RLS)
-- buildings
ALTER TABLE public.buildings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "buildings_select_policy" ON public.buildings;
DROP POLICY IF EXISTS "buildings_admin_write_policy" ON public.buildings;
DROP POLICY IF EXISTS "buildings_admin_update_policy" ON public.buildings;
DROP POLICY IF EXISTS "buildings_admin_delete_policy" ON public.buildings;

CREATE POLICY "buildings_select_policy" ON public.buildings
  FOR SELECT TO authenticated USING (activo = true OR public.is_admin());
CREATE POLICY "buildings_admin_write_policy" ON public.buildings
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "buildings_admin_update_policy" ON public.buildings
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "buildings_admin_delete_policy" ON public.buildings
  FOR DELETE TO authenticated USING (public.is_admin());

-- floors
ALTER TABLE public.floors ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "floors_select_policy" ON public.floors;
DROP POLICY IF EXISTS "floors_admin_write_policy" ON public.floors;
DROP POLICY IF EXISTS "floors_admin_update_policy" ON public.floors;
DROP POLICY IF EXISTS "floors_admin_delete_policy" ON public.floors;

CREATE POLICY "floors_select_policy" ON public.floors
  FOR SELECT TO authenticated USING (activo = true OR public.is_admin());
CREATE POLICY "floors_admin_write_policy" ON public.floors
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "floors_admin_update_policy" ON public.floors
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "floors_admin_delete_policy" ON public.floors
  FOR DELETE TO authenticated USING (public.is_admin());

-- resources
ALTER TABLE public.resources ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "resources_select_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_write_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_update_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_delete_policy" ON public.resources;

CREATE POLICY "resources_select_policy" ON public.resources
  FOR SELECT TO authenticated USING (activo = true OR public.is_admin());
CREATE POLICY "resources_admin_write_policy" ON public.resources
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "resources_admin_update_policy" ON public.resources
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "resources_admin_delete_policy" ON public.resources
  FOR DELETE TO authenticated USING (public.is_admin());

-- cubicle_resources
ALTER TABLE public.cubicle_resources ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "cubicle_resources_select_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_write_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_update_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_delete_policy" ON public.cubicle_resources;

CREATE POLICY "cubicle_resources_select_policy" ON public.cubicle_resources
  FOR SELECT TO authenticated USING (true);
CREATE POLICY "cubicle_resources_admin_write_policy" ON public.cubicle_resources
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "cubicle_resources_admin_update_policy" ON public.cubicle_resources
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "cubicle_resources_admin_delete_policy" ON public.cubicle_resources
  FOR DELETE TO authenticated USING (public.is_admin());

-- schedules
ALTER TABLE public.schedules ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "schedules_select_policy" ON public.schedules;
DROP POLICY IF EXISTS "schedules_admin_write_policy" ON public.schedules;
DROP POLICY IF EXISTS "schedules_admin_update_policy" ON public.schedules;
DROP POLICY IF EXISTS "schedules_admin_delete_policy" ON public.schedules;

CREATE POLICY "schedules_select_policy" ON public.schedules
  FOR SELECT TO authenticated USING (activo = true OR public.is_admin());
CREATE POLICY "schedules_admin_write_policy" ON public.schedules
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "schedules_admin_update_policy" ON public.schedules
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "schedules_admin_delete_policy" ON public.schedules
  FOR DELETE TO authenticated USING (public.is_admin());

-- cubiculos (Lectura de disponibles/ocupados/mantenimiento para estudiantes; control total admin)
ALTER TABLE public.cubiculos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "cubiculos_select_policy" ON public.cubiculos;
DROP POLICY IF EXISTS "cubiculos_admin_insert_policy" ON public.cubiculos;
DROP POLICY IF EXISTS "cubiculos_admin_update_policy" ON public.cubiculos;
DROP POLICY IF EXISTS "cubiculos_admin_delete_policy" ON public.cubiculos;

CREATE POLICY "cubiculos_select_policy" ON public.cubiculos
  FOR SELECT TO authenticated USING (
    estado IN ('available', 'occupied', 'maintenance') 
    OR public.is_admin()
  );
CREATE POLICY "cubiculos_admin_insert_policy" ON public.cubiculos
  FOR INSERT TO authenticated WITH CHECK (public.is_admin());
CREATE POLICY "cubiculos_admin_update_policy" ON public.cubiculos
  FOR UPDATE TO authenticated USING (public.is_admin()) WITH CHECK (public.is_admin());
CREATE POLICY "cubiculos_admin_delete_policy" ON public.cubiculos
  FOR DELETE TO authenticated USING (public.is_admin());

NOTIFY pgrst, 'reload schema';

COMMIT;
