-- ==============================================================================
-- CUBIBOOK: TRIGGERS DE SEGURIDAD PARA RESERVAS Y ACCESO AL CATÁLOGO PÚBLICO
-- ==============================================================================
-- 1. Trigger de prevención estricta de solapamiento de horarios (Postgres 23P01)
-- 2. Trigger de validación de capacidad máxima permitida por cubículo
-- 3. Políticas RLS para lectura del catálogo (anon + authenticated)
-- Operación 100% segura y no destructiva.
-- ==============================================================================

BEGIN;

-- 1. TRIGGER DE PREVENCIÓN DE SOLAPAMIENTO DE HORARIOS
CREATE OR REPLACE FUNCTION public.check_reserva_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Solo comprobar solapamiento si la reserva está activa (pending o confirmed)
  IF NEW.estado IN ('pending', 'confirmed', 'pendiente', 'confirmada') THEN
    IF EXISTS (
      SELECT 1 FROM public.reservas
      WHERE cubiculo_id = NEW.cubiculo_id
        AND fecha = NEW.fecha
        AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid)
        AND estado IN ('pending', 'confirmed', 'pendiente', 'confirmada')
        AND hora_inicio < NEW.hora_fin
        AND hora_fin > NEW.hora_inicio
    ) THEN
      RAISE EXCEPTION 'reservas_sin_solapamiento: Ese cubículo ya está reservado en el horario seleccionado (% a %).', NEW.hora_inicio, NEW.hora_fin
        USING ERRCODE = '23P01';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_check_reserva_overlap ON public.reservas;
CREATE TRIGGER tr_check_reserva_overlap
  BEFORE INSERT OR UPDATE OF cubiculo_id, fecha, hora_inicio, hora_fin, estado ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reserva_overlap();


-- 2. TRIGGER DE VALIDACIÓN DE CAPACIDAD MÁXIMA
CREATE OR REPLACE FUNCTION public.check_reserva_capacity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_capacidad INT;
BEGIN
  SELECT capacidad INTO v_capacidad
  FROM public.cubiculos
  WHERE id = NEW.cubiculo_id;

  IF v_capacidad IS NOT NULL AND NEW.cantidad_estudiantes > v_capacidad THEN
    RAISE EXCEPTION 'supera la capacidad: La cantidad de estudiantes (%) supera la capacidad del cubículo (% personas).', NEW.cantidad_estudiantes, v_capacidad
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_check_reserva_capacity ON public.reservas;
CREATE TRIGGER tr_check_reserva_capacity
  BEFORE INSERT OR UPDATE OF cubiculo_id, cantidad_estudiantes ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reserva_capacity();


-- 3. POLÍTICAS RLS DE LECTURA DEL CATÁLOGO PARA ANONYMOUS Y AUTHENTICATED
-- Garantiza que el catálogo y recursos puedan consultarse siempre sin fallos de token
DROP POLICY IF EXISTS "cubiculos_select_anon" ON public.cubiculos;
CREATE POLICY "cubiculos_select_anon" ON public.cubiculos
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "buildings_select_anon" ON public.buildings;
CREATE POLICY "buildings_select_anon" ON public.buildings
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "floors_select_anon" ON public.floors;
CREATE POLICY "floors_select_anon" ON public.floors
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "resources_select_anon" ON public.resources;
CREATE POLICY "resources_select_anon" ON public.resources
  FOR SELECT TO anon USING (true);

DROP POLICY IF EXISTS "cubicle_resources_select_anon" ON public.cubicle_resources;
CREATE POLICY "cubicle_resources_select_anon" ON public.cubicle_resources
  FOR SELECT TO anon USING (true);

NOTIFY pgrst, 'reload schema';

COMMIT;
