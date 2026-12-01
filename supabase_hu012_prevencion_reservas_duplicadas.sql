-- ==============================================================================
-- CUBIBOOK - HU012: PREVENCIÓN DE RESERVAS DUPLICADAS Y SUPERPOSICIÓN HORARIA
-- Protección atómica en PostgreSQL (Trigger con bloqueo transaccional + Exclusion Constraint)
-- Código de error estándar: SQLSTATE '23P01' (identificador: 'reservation_overlap')
-- Operación 100% segura y no destructiva.
-- ==============================================================================

BEGIN;

-- 1. Extensión btree_gist para soporte de Exclusion Constraints combinando UUID, DATE y TSRANGE
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 2. Validar coherencia de horas a nivel de tabla: hora_inicio < hora_fin (nunca iguales ni invertidas)
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_horario_valido;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_horario_valido
  CHECK (hora_inicio < hora_fin);

-- 3. Índice parcial optimizado para búsqueda de conflictos únicamente en reservas activas
CREATE INDEX IF NOT EXISTS idx_reservas_active_conflict_lookup
  ON public.reservas (cubiculo_id, fecha, hora_inicio, hora_fin)
  WHERE estado IN ('pending', 'confirmed');

-- 4. Función y Trigger BEFORE INSERT OR UPDATE con bloqueo transaccional (pg_advisory_xact_lock)
-- Serializa intentos concurrentes sobre el mismo (cubiculo_id, fecha) y rechaza cualquier solapamiento
-- con SQLSTATE '23P01' y prefijo identificable 'reservation_overlap'.
-- Al ejecutarse BEFORE INSERT, si hay conflicto aborta el INSERT antes de que se dispare
-- el trigger AFTER INSERT de HU009 (tr_reservas_auto_notificaciones).
CREATE OR REPLACE FUNCTION public.check_reserva_overlap()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Validar que hora_inicio < hora_fin
  IF NEW.hora_inicio IS NULL OR NEW.hora_fin IS NULL OR NEW.hora_fin <= NEW.hora_inicio THEN
    RAISE EXCEPTION 'invalid_time_range: La hora de finalización debe ser posterior a la hora de inicio.'
      USING ERRCODE = '23514';
  END IF;

  -- Solo evaluar conflictos cuando el estado de la reserva es activo ('pending' o 'confirmed')
  IF NEW.estado IN ('pending', 'confirmed') THEN
    -- Bloqueo transaccional atómico por (cubiculo_id, fecha) para eliminar condiciones de carrera
    PERFORM pg_advisory_xact_lock(
      hashtext(COALESCE(NEW.cubiculo_id::TEXT, '') || '::' || COALESCE(NEW.fecha::TEXT, ''))
    );

    -- Regla de superposición: nueva_hora_inicio < existente_hora_fin AND nueva_hora_fin > existente_hora_inicio
    IF EXISTS (
      SELECT 1
      FROM public.reservas r
      WHERE r.cubiculo_id = NEW.cubiculo_id
        AND r.fecha = NEW.fecha
        AND r.id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::uuid)
        AND r.estado IN ('pending', 'confirmed')
        AND NEW.hora_inicio < r.hora_fin
        AND NEW.hora_fin > r.hora_inicio
    ) THEN
      RAISE EXCEPTION 'reservation_overlap: Este cubículo ya está reservado en ese horario. Selecciona otro horario o cubículo disponible.'
        USING ERRCODE = '23P01',
              DETAIL = 'reservation_overlap';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_check_reserva_overlap ON public.reservas;
CREATE TRIGGER tr_check_reserva_overlap
  BEFORE INSERT OR UPDATE OF cubiculo_id, fecha, hora_inicio, hora_fin, estado
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reserva_overlap();

-- 6. Exclusion Constraint nativa GiST como barrera física definitiva en el motor PostgreSQL
-- Intervalo semiabierto '[)' permite reservas contiguas (ej. 09:00-10:00 y 10:00-11:00)
-- e impide cualquier intersección real entre reservas con estado 'pending' o 'confirmed'.
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_no_overlap_excl;
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_sin_solapamiento;

ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_no_overlap_excl
  EXCLUDE USING gist (
    cubiculo_id WITH =,
    fecha WITH =,
    tsrange(
      ('2000-01-01'::DATE + hora_inicio),
      ('2000-01-01'::DATE + hora_fin),
      '[)'
    ) WITH &&
  )
  WHERE (estado IN ('pending', 'confirmed'));

-- 7. Reforzar política RLS de INSERT y SELECT en public.reservas
-- INSERT: Un estudiante solo puede crear reservas a su propio nombre (auth.uid() = user_id)
ALTER TABLE public.reservas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "reservas_insert_own" ON public.reservas;
CREATE POLICY "reservas_insert_own"
  ON public.reservas
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

NOTIFY pgrst, 'reload schema';

COMMIT;
