-- ==============================================================================
-- CUBIBOOK - HU029: RECURSOS Y EQUIPAMIENTO POR CUBÍCULO (MIGRACIÓN 100% IDEMPOTENTE)
-- Consolida y blinda el modelo muchos-a-muchos normalizado entre cubículos y
-- recursos/equipamiento (public.resources y public.cubicle_resources), sus
-- políticas RLS diferenciadas para estudiantes y administradores, y su
-- auditoría transaccional en public.activity_logs (HU016).
--
-- Soporta de forma segura e idempotente tanto:
--   - ESCENARIO A: Base nueva sin tablas resources / cubicle_resources.
--   - ESCENARIO B: Base actual donde las tablas ya existen por
--     supabase_fase2_migration.sql o supabase_infrastructure_migration.sql.
--
-- Reglas de migración segura (sin pérdida de datos):
-- 1. public.resources:
--    - Agrega columnas faltantes con ADD COLUMN IF NOT EXISTS.
--    - Normaliza NULL en activo (a true) y created_at (a NOW()) antes de aplicar
--      SET DEFAULT y SET NOT NULL.
--    - Verifica duplicados antes de asegurar UNIQUE (nombre) y verifica cadenas
--      vacías antes de agregar CHECK (LENGTH(TRIM(nombre)) > 0) sin duplicar constraints.
-- 2. public.cubicle_resources:
--    - Agrega columnas faltantes con ADD COLUMN IF NOT EXISTS.
--    - Comprueba si existen pares duplicados (cubicle_id, resource_id) SIN borrar datos:
--      si existieran duplicados históricos, aborta con mensaje detallado indicando cuáles son;
--      si no existen, garantiza UNIQUE (cubicle_id, resource_id) sin duplicar la constraint.
--    - Verifica las Foreign Keys reales para PostgREST (cubicle_id -> public.cubiculos(id)
--      y resource_id -> public.resources(id)) sin recrearlas si ya existen con ON DELETE CASCADE,
--      e informando si tuvieran un comportamiento ON DELETE distinto.
-- 3. RLS estricta (HU029.6, HU029.7, HU029.8) y Auditoría HU016 (HU029.12).
-- ==============================================================================

BEGIN;

-- ==============================================================================
-- 1. TABLA CATÁLOGO: public.resources (Escenario A y Escenario B)
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  nombre TEXT UNIQUE NOT NULL,
  icono TEXT DEFAULT 'Sparkles',
  descripcion TEXT,
  activo BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT resources_nombre_not_empty_check CHECK (LENGTH(TRIM(nombre)) > 0)
);

-- 1.1 Asegurar columnas requeridas si la tabla ya existía parcialmente
ALTER TABLE public.resources ADD COLUMN IF NOT EXISTS nombre TEXT;
ALTER TABLE public.resources ADD COLUMN IF NOT EXISTS icono TEXT DEFAULT 'Sparkles';
ALTER TABLE public.resources ADD COLUMN IF NOT EXISTS descripcion TEXT;
ALTER TABLE public.resources ADD COLUMN IF NOT EXISTS activo BOOLEAN DEFAULT true;
ALTER TABLE public.resources ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

-- 1.2 Normalización segura antes de aplicar defaults y NOT NULL (compatibilidad con supabase_fase2_migration.sql)
UPDATE public.resources
SET icono = 'Sparkles'
WHERE icono IS NULL OR LENGTH(TRIM(icono)) = 0;

UPDATE public.resources
SET activo = true
WHERE activo IS NULL;

UPDATE public.resources
SET created_at = NOW()
WHERE created_at IS NULL;

ALTER TABLE public.resources ALTER COLUMN icono SET DEFAULT 'Sparkles';
ALTER TABLE public.resources ALTER COLUMN activo SET DEFAULT true;
ALTER TABLE public.resources ALTER COLUMN activo SET NOT NULL;
ALTER TABLE public.resources ALTER COLUMN created_at SET DEFAULT NOW();
ALTER TABLE public.resources ALTER COLUMN created_at SET NOT NULL;
ALTER TABLE public.resources ALTER COLUMN nombre SET NOT NULL;

-- 1.3 Garantizar constraint UNIQUE (nombre) y CHECK (LENGTH(TRIM(nombre)) > 0) en public.resources
DO $$
DECLARE
  v_empty_count INT;
  v_dup_names TEXT;
  v_has_unique_nombre BOOLEAN;
BEGIN
  -- A) Verificar que no existan recursos con nombre vacío antes de agregar el CHECK
  SELECT COUNT(*)::INT
  INTO v_empty_count
  FROM public.resources
  WHERE nombre IS NULL OR LENGTH(TRIM(nombre)) = 0;

  IF v_empty_count > 0 THEN
    RAISE EXCEPTION 'Migración HU029 detenida: existen % registro(s) en public.resources con nombre vacío o nulo. Corrígelos antes de aplicar el CHECK.', v_empty_count;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conrelid = 'public.resources'::regclass
      AND conname = 'resources_nombre_not_empty_check'
  ) THEN
    ALTER TABLE public.resources
      ADD CONSTRAINT resources_nombre_not_empty_check
      CHECK (LENGTH(TRIM(nombre)) > 0);
  END IF;

  -- B) Verificar si ya existe una constraint UNIQUE sobre la columna nombre
  SELECT EXISTS (
    SELECT 1
    FROM pg_constraint c
    JOIN pg_attribute a
      ON a.attrelid = c.conrelid
     AND a.attnum = ANY(c.conkey)
    WHERE c.conrelid = 'public.resources'::regclass
      AND c.contype = 'u'
      AND array_length(c.conkey, 1) = 1
      AND a.attname = 'nombre'
  )
  INTO v_has_unique_nombre;

  IF NOT v_has_unique_nombre THEN
    SELECT string_agg(nombre, ', ')
    INTO v_dup_names
    FROM (
      SELECT nombre
      FROM public.resources
      GROUP BY nombre
      HAVING COUNT(*) > 1
    ) d;

    IF v_dup_names IS NOT NULL THEN
      RAISE EXCEPTION 'Migración HU029 detenida: existen nombres de recursos duplicados en public.resources (%). No se eliminaron datos.', v_dup_names;
    END IF;

    ALTER TABLE public.resources
      ADD CONSTRAINT resources_nombre_key UNIQUE (nombre);
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_resources_activo_nombre
  ON public.resources (activo, nombre);

-- ==============================================================================
-- 2. TABLA RELACIÓN N:M: public.cubicle_resources (Escenario A y Escenario B)
-- ==============================================================================
CREATE TABLE IF NOT EXISTS public.cubicle_resources (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubicle_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  resource_id UUID NOT NULL REFERENCES public.resources(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT cubicle_resources_cubicle_id_resource_id_key UNIQUE (cubicle_id, resource_id)
);

-- 2.1 Asegurar columnas si la tabla ya existía
ALTER TABLE public.cubicle_resources ADD COLUMN IF NOT EXISTS cubicle_id UUID;
ALTER TABLE public.cubicle_resources ADD COLUMN IF NOT EXISTS resource_id UUID;
ALTER TABLE public.cubicle_resources ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ DEFAULT NOW();

UPDATE public.cubicle_resources
SET created_at = NOW()
WHERE created_at IS NULL;

ALTER TABLE public.cubicle_resources ALTER COLUMN created_at SET DEFAULT NOW();
ALTER TABLE public.cubicle_resources ALTER COLUMN created_at SET NOT NULL;
ALTER TABLE public.cubicle_resources ALTER COLUMN cubicle_id SET NOT NULL;
ALTER TABLE public.cubicle_resources ALTER COLUMN resource_id SET NOT NULL;

-- 2.2 Verificar duplicados históricos y garantizar UNIQUE (cubicle_id, resource_id) sin borrar datos (Punto 3)
DO $$
DECLARE
  v_has_unique_pair BOOLEAN;
  v_dup_pairs TEXT;
BEGIN
  -- Comprobar si ya existe cualquier constraint UNIQUE o PK sobre exactamente (cubicle_id, resource_id)
  SELECT EXISTS (
    SELECT 1
    FROM pg_constraint c
    WHERE c.conrelid = 'public.cubicle_resources'::regclass
      AND c.contype IN ('u', 'p')
      AND array_length(c.conkey, 1) = 2
      AND (
        SELECT COUNT(*)
        FROM pg_attribute a
        WHERE a.attrelid = c.conrelid
          AND a.attnum = ANY(c.conkey)
          AND a.attname IN ('cubicle_id', 'resource_id')
      ) = 2
  )
  INTO v_has_unique_pair;

  IF NOT v_has_unique_pair THEN
    -- Comprobar si existen duplicados históricos antes de crear la constraint UNIQUE
    SELECT string_agg(format('(cubicle_id=%s, resource_id=%s, count=%s)', cubicle_id, resource_id, cnt), '; ')
    INTO v_dup_pairs
    FROM (
      SELECT cubicle_id, resource_id, COUNT(*) AS cnt
      FROM public.cubicle_resources
      GROUP BY cubicle_id, resource_id
      HAVING COUNT(*) > 1
    ) dups;

    IF v_dup_pairs IS NOT NULL THEN
      RAISE EXCEPTION 'Migración HU029 detenida: existen relaciones duplicadas en public.cubicle_resources: %. No se eliminó ningún registro automáticamente.', v_dup_pairs;
    END IF;

    ALTER TABLE public.cubicle_resources
      ADD CONSTRAINT cubicle_resources_cubicle_id_resource_id_key
      UNIQUE (cubicle_id, resource_id);
  END IF;
END $$;

-- 2.3 Confirmar y garantizar Foreign Keys reales reconocibles por PostgREST (Puntos 4 y 9)
-- No borra ni recrea FKs existentes si ya apuntan a las tablas correctas con ON DELETE CASCADE.
DO $$
DECLARE
  v_fk_cubicle_name TEXT;
  v_fk_cubicle_deltype "char";
  v_fk_resource_name TEXT;
  v_fk_resource_deltype "char";
BEGIN
  -- A) Verificar FK cubicle_id -> public.cubiculos(id)
  SELECT c.conname, c.confdeltype
  INTO v_fk_cubicle_name, v_fk_cubicle_deltype
  FROM pg_constraint c
  JOIN pg_attribute a
    ON a.attrelid = c.conrelid
   AND a.attnum = ANY(c.conkey)
  WHERE c.conrelid = 'public.cubicle_resources'::regclass
    AND c.contype = 'f'
    AND c.confrelid = 'public.cubiculos'::regclass
    AND array_length(c.conkey, 1) = 1
    AND a.attname = 'cubicle_id'
  LIMIT 1;

  IF v_fk_cubicle_name IS NULL THEN
    ALTER TABLE public.cubicle_resources
      ADD CONSTRAINT cubicle_resources_cubicle_id_fkey
      FOREIGN KEY (cubicle_id) REFERENCES public.cubiculos(id) ON DELETE CASCADE;
  ELSIF v_fk_cubicle_deltype <> 'c' THEN
    RAISE EXCEPTION 'Migración HU029 detenida: la FK existente % sobre public.cubicle_resources(cubicle_id) tiene confdeltype=% en lugar de ON DELETE CASCADE (c).', v_fk_cubicle_name, v_fk_cubicle_deltype;
  END IF;

  -- B) Verificar FK resource_id -> public.resources(id)
  SELECT c.conname, c.confdeltype
  INTO v_fk_resource_name, v_fk_resource_deltype
  FROM pg_constraint c
  JOIN pg_attribute a
    ON a.attrelid = c.conrelid
   AND a.attnum = ANY(c.conkey)
  WHERE c.conrelid = 'public.cubicle_resources'::regclass
    AND c.contype = 'f'
    AND c.confrelid = 'public.resources'::regclass
    AND array_length(c.conkey, 1) = 1
    AND a.attname = 'resource_id'
  LIMIT 1;

  IF v_fk_resource_name IS NULL THEN
    ALTER TABLE public.cubicle_resources
      ADD CONSTRAINT cubicle_resources_resource_id_fkey
      FOREIGN KEY (resource_id) REFERENCES public.resources(id) ON DELETE CASCADE;
  ELSIF v_fk_resource_deltype <> 'c' THEN
    RAISE EXCEPTION 'Migración HU029 detenida: la FK existente % sobre public.cubicle_resources(resource_id) tiene confdeltype=% en lugar de ON DELETE CASCADE (c).', v_fk_resource_name, v_fk_resource_deltype;
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_cubicle_resources_cubicle_id
  ON public.cubicle_resources (cubicle_id);

CREATE INDEX IF NOT EXISTS idx_cubicle_resources_resource_id
  ON public.cubicle_resources (resource_id);

-- ==============================================================================
-- 3. POLÍTICAS ROW LEVEL SECURITY (RLS) PARA public.resources (HU029.6, HU029.7, HU029.8)
-- ==============================================================================
ALTER TABLE public.resources ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "resources_select_anon" ON public.resources;
DROP POLICY IF EXISTS "resources_select_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_write_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_insert_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_update_policy" ON public.resources;
DROP POLICY IF EXISTS "resources_admin_delete_policy" ON public.resources;

-- Estudiante autenticado: solo ve recursos activos (activo = true); Administrador: ve todos
CREATE POLICY "resources_select_policy"
  ON public.resources
  FOR SELECT
  TO authenticated
  USING (activo = true OR public.is_admin());

-- Catálogo público anónimo: solo recursos activos (corrige USING (true) de supabase_fase3_reservas_triggers.sql)
CREATE POLICY "resources_select_anon"
  ON public.resources
  FOR SELECT
  TO anon
  USING (activo = true);

-- Solo administradores pueden crear, editar o eliminar recursos
CREATE POLICY "resources_admin_insert_policy"
  ON public.resources
  FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

CREATE POLICY "resources_admin_update_policy"
  ON public.resources
  FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

CREATE POLICY "resources_admin_delete_policy"
  ON public.resources
  FOR DELETE
  TO authenticated
  USING (public.is_admin());

-- ==============================================================================
-- 4. POLÍTICAS ROW LEVEL SECURITY (RLS) PARA public.cubicle_resources (HU029.7, HU029.8)
-- ==============================================================================
ALTER TABLE public.cubicle_resources ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "cubicle_resources_select_anon" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_select_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_write_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_insert_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_update_policy" ON public.cubicle_resources;
DROP POLICY IF EXISTS "cubicle_resources_admin_delete_policy" ON public.cubicle_resources;

-- Estudiante solo ve relaciones cuyo recurso está activo; Admin ve todas (preserva histórico de inactivos)
CREATE POLICY "cubicle_resources_select_policy"
  ON public.cubicle_resources
  FOR SELECT
  TO authenticated
  USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1
      FROM public.resources r
      WHERE r.id = cubicle_resources.resource_id
        AND r.activo = true
    )
  );

CREATE POLICY "cubicle_resources_select_anon"
  ON public.cubicle_resources
  FOR SELECT
  TO anon
  USING (
    EXISTS (
      SELECT 1
      FROM public.resources r
      WHERE r.id = cubicle_resources.resource_id
        AND r.activo = true
    )
  );

CREATE POLICY "cubicle_resources_admin_insert_policy"
  ON public.cubicle_resources
  FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

CREATE POLICY "cubicle_resources_admin_update_policy"
  ON public.cubicle_resources
  FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

CREATE POLICY "cubicle_resources_admin_delete_policy"
  ON public.cubicle_resources
  FOR DELETE
  TO authenticated
  USING (public.is_admin());

-- ==============================================================================
-- 5. TRIGGERS DE AUDITORÍA ADMINISTRATIVA (HU016 / HU029.12)
-- ==============================================================================
CREATE OR REPLACE FUNCTION public.log_admin_resources_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  IF TG_OP = 'INSERT' THEN
    v_action := 'ADMIN_CREATED_RESOURCE';
    v_desc := 'Se creó el recurso "' || NEW.nombre || '".';
    v_details := jsonb_build_object(
      'description', v_desc,
      'resource_id', NEW.id,
      'nombre', NEW.nombre,
      'icono', NEW.icono,
      'activo', NEW.activo
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'resources', NEW.id::TEXT, v_details);

  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.nombre IS DISTINCT FROM NEW.nombre
       OR OLD.descripcion IS DISTINCT FROM NEW.descripcion
       OR OLD.icono IS DISTINCT FROM NEW.icono
       OR OLD.activo IS DISTINCT FROM NEW.activo THEN
      v_action := 'ADMIN_UPDATED_RESOURCE';
      v_desc := 'Se actualizó el recurso "' || NEW.nombre || '" (activo: ' || CASE WHEN NEW.activo THEN 'sí' ELSE 'no' END || ').';
      v_details := jsonb_build_object(
        'description', v_desc,
        'resource_id', NEW.id,
        'nombre', NEW.nombre,
        'icono', NEW.icono,
        'old_activo', OLD.activo,
        'new_activo', NEW.activo
      );

      INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
      VALUES (v_uid, v_email, v_action, 'resources', NEW.id::TEXT, v_details);
    END IF;
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_resources_activity ON public.resources;
CREATE TRIGGER tr_log_admin_resources_activity
  AFTER INSERT OR UPDATE ON public.resources
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_resources_activity();

CREATE OR REPLACE FUNCTION public.log_admin_cubicle_resources_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_cub_codigo TEXT;
  v_res_nombre TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
  v_cub_id UUID;
  v_res_id UUID;
BEGIN
  IF NOT public.is_admin() THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  v_cub_id := COALESCE(NEW.cubicle_id, OLD.cubicle_id);
  v_res_id := COALESCE(NEW.resource_id, OLD.resource_id);

  -- Si es un DELETE en cascada porque el cubículo fue eliminado, no duplicar log
  IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM public.cubiculos c WHERE c.id = v_cub_id) THEN
    RETURN OLD;
  END IF;

  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = v_cub_id;

  SELECT r.nombre
  INTO v_res_nombre
  FROM public.resources r
  WHERE r.id = v_res_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_res_nombre := COALESCE(v_res_nombre, 'Recurso');

  SELECT COALESCE(p.email, p.correo, p.nombre)
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  IF TG_OP = 'INSERT' THEN
    v_action := 'ADMIN_ASSIGNED_RESOURCE_TO_CUBICLE';
    v_desc := 'Se asignó el recurso "' || v_res_nombre || '" al cubículo ' || v_cub_codigo || '.';
  ELSIF TG_OP = 'DELETE' THEN
    v_action := 'ADMIN_REMOVED_RESOURCE_FROM_CUBICLE';
    v_desc := 'Se quitó el recurso "' || v_res_nombre || '" del cubículo ' || v_cub_codigo || '.';
  ELSE
    RETURN COALESCE(NEW, OLD);
  END IF;

  v_details := jsonb_build_object(
    'description', v_desc,
    'cubiculo_id', v_cub_id,
    'cubiculo_codigo', v_cub_codigo,
    'resource_id', v_res_id,
    'resource_nombre', v_res_nombre
  );

  INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
  VALUES (v_uid, v_email, v_action, 'cubicle_resources', v_cub_id::TEXT, v_details);

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_cubicle_resources_activity ON public.cubicle_resources;
CREATE TRIGGER tr_log_admin_cubicle_resources_activity
  AFTER INSERT OR DELETE ON public.cubicle_resources
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_cubicle_resources_activity();

NOTIFY pgrst, 'reload schema';

COMMIT;
