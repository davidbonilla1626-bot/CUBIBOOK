-- ============================================================
-- CUBIBOOK - MIGRACIÓN FOCALIZADA: NORMALIZACIÓN DE CUBICULOS.ESTADO
-- Transacción atómica: si ocurre cualquier error, hace ROLLBACK total.
-- ============================================================

BEGIN;

-- 1. Eliminar la constraint antigua antes de modificar datos
ALTER TABLE public.cubiculos DROP CONSTRAINT IF EXISTS cubiculos_estado_valido;
ALTER TABLE public.cubiculos DROP CONSTRAINT IF EXISTS cubiculos_estado_check;
ALTER TABLE public.cubiculos DROP CONSTRAINT IF EXISTS check_cubiculos_estado;

-- 2. Normalizar los valores existentes con mapeo semántico estricto
UPDATE public.cubiculos
SET estado = CASE 
  WHEN LOWER(TRIM(estado)) IN ('activo', 'disponible', 'available') THEN 'available'
  WHEN LOWER(TRIM(estado)) IN ('mantenimiento', 'maintenance') THEN 'maintenance'
  WHEN LOWER(TRIM(estado)) IN ('inactivo', 'deshabilitado', 'disabled') THEN 'disabled'
  WHEN LOWER(TRIM(estado)) IN ('ocupado', 'occupied') THEN 'occupied'
  ELSE 'available'
END;

-- 3. Configurar valor por defecto estándar
ALTER TABLE public.cubiculos ALTER COLUMN estado SET DEFAULT 'available';

-- 4. Crear la constraint definitiva estricta con los 4 estados oficiales
ALTER TABLE public.cubiculos
  ADD CONSTRAINT cubiculos_estado_valido
  CHECK (estado IN ('available', 'occupied', 'maintenance', 'disabled'));

-- 5. Notificar recarga de caché de esquema para PostgREST
NOTIFY pgrst, 'reload schema';

COMMIT;
