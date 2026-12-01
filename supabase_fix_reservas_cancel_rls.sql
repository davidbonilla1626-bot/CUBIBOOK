-- ==============================================================================
-- CUBIBOOK: CORRECCIÓN MÍNIMA RLS PARA CANCELACIÓN DE RESERVAS POR ESTUDIANTE
-- Permite al estudiante propietario (auth.uid() = user_id) cancelar únicamente
-- sus propias reservas cambiando estado a 'cancelled', sin poder auto-confirmarlas
-- ni alterar reservas de otros usuarios.
-- ==============================================================================

BEGIN;

ALTER TABLE public.reservas ENABLE ROW LEVEL SECURITY;

-- 1. Política RLS UPDATE en public.reservas para el estudiante propietario
DROP POLICY IF EXISTS "reservas_update_own_cancel" ON public.reservas;

CREATE POLICY "reservas_update_own_cancel"
  ON public.reservas
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (
    auth.uid() = user_id
    AND estado = 'cancelled'
  );

-- 2. Trigger BEFORE UPDATE en public.reservas para garantizar que un estudiante
-- (no administrador) solo pueda modificar 'estado' (a 'cancelled') y 'updated_at',
-- impidiendo alterar cubiculo_id, fecha, hora_inicio, hora_fin o user_id.
CREATE OR REPLACE FUNCTION public.restrict_student_reserva_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NOT public.is_admin() THEN
    IF OLD.user_id IS DISTINCT FROM auth.uid() THEN
      RAISE EXCEPTION 'No tienes permiso para modificar reservas de otro usuario.'
        USING ERRCODE = '42501';
    END IF;

    IF NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
       OR NEW.fecha IS DISTINCT FROM OLD.fecha
       OR NEW.hora_inicio IS DISTINCT FROM OLD.hora_inicio
       OR NEW.hora_fin IS DISTINCT FROM OLD.hora_fin
       OR NEW.cantidad_estudiantes IS DISTINCT FROM OLD.cantidad_estudiantes
       OR NEW.motivo IS DISTINCT FROM OLD.motivo
       OR NEW.estado <> 'cancelled' THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante únicamente puede cancelar su propia reserva (estado = cancelled).'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_restrict_student_reserva_update ON public.reservas;
CREATE TRIGGER tr_restrict_student_reserva_update
  BEFORE UPDATE ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.restrict_student_reserva_update();

NOTIFY pgrst, 'reload schema';

COMMIT;
