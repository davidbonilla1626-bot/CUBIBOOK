-- =============================================================================
-- CUBIBOOK - HU033: MANTENIMIENTO PROGRAMADO DE CUBÍCULOS
-- =============================================================================
-- Propósito:
--   1. Permitir a los administradores programar períodos de mantenimiento por
--      cubículo en una entidad propia (public.cubicle_maintenance), sin usar
--      reservas ficticias ni alterar los estados de public.reservas.
--   2. Garantizar integridad temporal (end_at > start_at) en TIMESTAMPTZ con
--      operación visual en zona horaria America/El_Salvador.
--   3. Impedir solapamientos entre mantenimientos activos/programados del mismo
--      cubículo mediante Exclusion Constraint GiST + pg_advisory_xact_lock + trigger.
--   4. Impedir la creación de mantenimiento si existen reservas activas
--      (estado IN ('pending', 'confirmed')) solapadas en el rango; NUNCA cancelar
--      reservas automáticamente e informar cuántas reservas entran en conflicto.
--   5. Rechazar en backend cualquier nueva reserva (tr_e_check_reservation_maintenance)
--      o inscripción en lista de espera (tr_check_waitlist_no_maintenance) que se
--      solape con un mantenimiento activo o programado.
--   6. Derivar el estado efectivo (scheduled, active, completed, cancelled) con
--      respecto a NOW() del servidor sin depender del cliente ni requerir cron.
--   7. Cancelación lógica (status = 'cancelled', cancelled_at = NOW()) sin DELETE físico.
--   8. Registrar auditoría en public.activity_logs (HU016):
--      - ADMIN_CREATED_CUBICLE_MAINTENANCE
--      - ADMIN_CANCELLED_CUBICLE_MAINTENANCE
-- =============================================================================

BEGIN;

-- 1. Extensión btree_gist para constraints de exclusión temporal con UUID + TSTZRANGE
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 2. Tabla propia de mantenimientos programados (HU033.1)
CREATE TABLE IF NOT EXISTS public.cubicle_maintenance (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubiculo_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  start_at TIMESTAMPTZ NOT NULL,
  end_at TIMESTAMPTZ NOT NULL,
  motivo TEXT NOT NULL,
  descripcion TEXT NULL,
  status TEXT NOT NULL DEFAULT 'scheduled',
  created_by UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  cancelled_at TIMESTAMPTZ NULL,
  CONSTRAINT cubicle_maintenance_time_range_check CHECK (end_at > start_at),
  CONSTRAINT cubicle_maintenance_motivo_not_empty_check CHECK ( LENGTH(TRIM(motivo)) > 0 ),
  CONSTRAINT cubicle_maintenance_status_check CHECK (
    status IN ('scheduled', 'active', 'completed', 'cancelled')
  )
);

-- Exclusion constraint a nivel de motor PostgreSQL para impedir solapamientos activos/programados
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'cubicle_maintenance_no_overlap_excl'
      AND conrelid = 'public.cubicle_maintenance'::regclass
  ) THEN
    ALTER TABLE public.cubicle_maintenance
      ADD CONSTRAINT cubicle_maintenance_no_overlap_excl
      EXCLUDE USING gist (
        cubiculo_id WITH =,
        tstzrange(start_at, end_at, '[)') WITH &&
      )
      WHERE (status IN ('scheduled', 'active'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_cubicle_maintenance_cubiculo_range
  ON public.cubicle_maintenance (cubiculo_id, start_at, end_at)
  WHERE status <> 'cancelled';

-- 3. Función auxiliar para derivar el estado efectivo del mantenimiento según NOW() (HU033.8)
CREATE OR REPLACE FUNCTION public.get_effective_maintenance_status(
  p_status TEXT,
  p_start_at TIMESTAMPTZ,
  p_end_at TIMESTAMPTZ,
  p_now TIMESTAMPTZ DEFAULT NOW()
)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN LOWER(TRIM(COALESCE(p_status, ''))) = 'cancelled' THEN 'cancelled'
    WHEN p_now < p_start_at THEN 'scheduled'
    WHEN p_now >= p_start_at AND p_now < p_end_at THEN 'active'
    ELSE 'completed'
  END;
$$;

-- 4. RLS y revocación de DELETE físico en public.cubicle_maintenance (HU033.9, HU033.11)
ALTER TABLE public.cubicle_maintenance ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.cubicle_maintenance FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.cubicle_maintenance TO authenticated;
REVOKE DELETE ON TABLE public.cubicle_maintenance FROM authenticated;

-- Mínima exposición (HU033.11): SELECT directo con detalles completos (motivo, descripcion,
-- created_by, created_at) permitido exclusivamente a administradores.
-- Los estudiantes consultan disponibilidad únicamente vía public.check_cubicle_unavailability(...) (SECURITY DEFINER).
DROP POLICY IF EXISTS "cubicle_maintenance_select_authenticated" ON public.cubicle_maintenance;
DROP POLICY IF EXISTS "cubicle_maintenance_select_admin" ON public.cubicle_maintenance;
CREATE POLICY "cubicle_maintenance_select_admin"
  ON public.cubicle_maintenance
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "cubicle_maintenance_insert_admin" ON public.cubicle_maintenance;
CREATE POLICY "cubicle_maintenance_insert_admin"
  ON public.cubicle_maintenance
  FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "cubicle_maintenance_update_admin" ON public.cubicle_maintenance;
CREATE POLICY "cubicle_maintenance_update_admin"
  ON public.cubicle_maintenance
  FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 5. Trigger de integridad, concurrencia, bloqueo de DELETE físico y verificación de reservas existentes
CREATE OR REPLACE FUNCTION public.validate_and_protect_cubicle_maintenance()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
  v_conflict_reservas INT := 0;
BEGIN
  IF TG_OP = 'DELETE' THEN
    -- Solo permitir eliminación en cascada cuando el cubículo fue eliminado
    IF NOT EXISTS (SELECT 1 FROM public.cubiculos c WHERE c.id = OLD.cubiculo_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'maintenance_delete_forbidden: Los mantenimientos no se eliminan físicamente; deben cancelarse.'
      USING ERRCODE = '42501',
            DETAIL = 'maintenance_delete_forbidden';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'maintenance_forbidden: Solo los administradores pueden gestionar el mantenimiento de cubículos.'
      USING ERRCODE = '42501',
            DETAIL = 'maintenance_forbidden';
  END IF;

  -- Serializar operaciones sobre el mismo cubículo
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  IF NEW.end_at <= NEW.start_at THEN
    RAISE EXCEPTION 'maintenance_invalid_time_range: La fecha y hora de finalización debe ser posterior a la de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'maintenance_invalid_time_range';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
    NEW.created_at := v_now;
    NEW.updated_at := v_now;

    IF NEW.status <> 'cancelled' THEN
      NEW.status := public.get_effective_maintenance_status(NEW.status, NEW.start_at, NEW.end_at, v_now);
    END IF;
  ELSIF TG_OP = 'UPDATE' THEN
    NEW.created_by := OLD.created_by;
    NEW.created_at := OLD.created_at;
    NEW.updated_at := v_now;

    IF OLD.status = 'cancelled' AND NEW.status <> 'cancelled' THEN
      RAISE EXCEPTION 'maintenance_already_cancelled: No se puede reactivar un mantenimiento cancelado.'
        USING ERRCODE = '23514';
    END IF;

    IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
      NEW.cancelled_at := COALESCE(NEW.cancelled_at, v_now);
      RETURN NEW;
    END IF;
  END IF;

  -- Si el mantenimiento está activo o programado, validar solapamientos y reservas existentes
  IF NEW.status IN ('scheduled', 'active') THEN
    -- A) Validar que no se solape con otro mantenimiento activo/programado del mismo cubículo (HU033.3)
    IF EXISTS (
      SELECT 1
      FROM public.cubicle_maintenance m
      WHERE m.cubiculo_id = NEW.cubiculo_id
        AND m.id IS DISTINCT FROM NEW.id
        AND m.status <> 'cancelled'
        AND m.end_at > v_now
        AND NEW.start_at < m.end_at
        AND NEW.end_at > m.start_at
    ) THEN
      RAISE EXCEPTION 'maintenance_overlap: Ya existe un mantenimiento programado o activo que se solapa con ese horario.'
        USING ERRCODE = '23P01',
              DETAIL = 'maintenance_overlap';
    END IF;

    -- B) Validar que no existan reservas activas ('pending', 'confirmed') en conflicto (HU033.4)
    SELECT COUNT(*)::INT
    INTO v_conflict_reservas
    FROM public.reservas r
    WHERE r.cubiculo_id = NEW.cubiculo_id
      AND r.estado IN ('pending', 'confirmed')
      AND ((r.fecha + r.hora_inicio) AT TIME ZONE 'America/El_Salvador') < NEW.end_at
      AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > NEW.start_at;

    IF v_conflict_reservas > 0 THEN
      RAISE EXCEPTION 'maintenance_conflicts_with_reservations: No se puede programar el mantenimiento porque existen % reserva(s) activa(s) en conflicto en ese horario.',
        v_conflict_reservas
        USING ERRCODE = '23P01',
              DETAIL = 'maintenance_conflicts_with_reservations';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_validate_and_protect_cubicle_maintenance ON public.cubicle_maintenance;
CREATE TRIGGER tr_validate_and_protect_cubicle_maintenance
  BEFORE INSERT OR UPDATE OR DELETE ON public.cubicle_maintenance
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_and_protect_cubicle_maintenance();

-- 6. RPC para programar mantenimiento con validación detallada de reservas en conflicto y auditoría (HU033.4, HU033.12)
CREATE OR REPLACE FUNCTION public.create_cubicle_maintenance(
  p_cubiculo_id UUID,
  p_start_at TIMESTAMPTZ,
  p_end_at TIMESTAMPTZ,
  p_motivo TEXT,
  p_descripcion TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_conflict_count INT := 0;
  v_conflicts JSONB := '[]'::jsonb;
  v_created RECORD;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'maintenance_forbidden: Solo los administradores pueden programar mantenimientos.'
      USING ERRCODE = '42501',
            DETAIL = 'maintenance_forbidden';
  END IF;

  IF p_cubiculo_id IS NULL OR p_start_at IS NULL OR p_end_at IS NULL THEN
    RAISE EXCEPTION 'maintenance_invalid_parameters: Debes indicar cubículo, fecha/hora de inicio y fecha/hora de fin.'
      USING ERRCODE = '23514';
  END IF;

  IF p_end_at <= p_start_at THEN
    RAISE EXCEPTION 'maintenance_invalid_time_range: La fecha y hora de finalización debe ser posterior a la de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'maintenance_invalid_time_range';
  END IF;

  IF TRIM(COALESCE(p_motivo, '')) = '' THEN
    RAISE EXCEPTION 'maintenance_invalid_motivo: El motivo del mantenimiento es obligatorio.'
      USING ERRCODE = '23514';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || p_cubiculo_id::TEXT)
  );

  -- Verificar reservas activas en conflicto sin cancelarlas automáticamente (HU033.4)
  SELECT
    COUNT(*)::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'fecha', r.fecha,
          'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
          'estado', r.estado
        )
        ORDER BY r.fecha ASC, r.hora_inicio ASC
      ),
      '[]'::jsonb
    )
  INTO v_conflict_count, v_conflicts
  FROM public.reservas r
  WHERE r.cubiculo_id = p_cubiculo_id
    AND r.estado IN ('pending', 'confirmed')
    AND ((r.fecha + r.hora_inicio) AT TIME ZONE 'America/El_Salvador') < p_end_at
    AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > p_start_at;

  IF v_conflict_count > 0 THEN
    RAISE EXCEPTION 'maintenance_conflicts_with_reservations: No se puede programar el mantenimiento porque existen % reserva(s) activa(s) en conflicto en ese horario.',
      v_conflict_count
      USING ERRCODE = '23P01',
            DETAIL = 'maintenance_conflicts_with_reservations',
            HINT = v_conflicts::TEXT;
  END IF;

  INSERT INTO public.cubicle_maintenance (
    cubiculo_id,
    start_at,
    end_at,
    motivo,
    descripcion,
    status,
    created_by
  )
  VALUES (
    p_cubiculo_id,
    p_start_at,
    p_end_at,
    TRIM(p_motivo),
    NULLIF(TRIM(COALESCE(p_descripcion, '')), ''),
    public.get_effective_maintenance_status('scheduled', p_start_at, p_end_at, v_now),
    v_uid
  )
  RETURNING * INTO v_created;

  -- Auditoría HU016: ADMIN_CREATED_CUBICLE_MAINTENANCE (HU033.12)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'ADMIN_CREATED_CUBICLE_MAINTENANCE',
    'cubicle_maintenance',
    v_created.id::TEXT,
    jsonb_build_object(
      'description', FORMAT('Se programó mantenimiento para el cubículo (%s).', TRIM(p_motivo)),
      'maintenance_id', v_created.id,
      'cubiculo_id', v_created.cubiculo_id,
      'start_at', v_created.start_at,
      'end_at', v_created.end_at,
      'motivo', v_created.motivo,
      'status', v_created.status
    )
  );

  RETURN jsonb_build_object(
    'id', v_created.id,
    'cubiculo_id', v_created.cubiculo_id,
    'start_at', v_created.start_at,
    'end_at', v_created.end_at,
    'motivo', v_created.motivo,
    'descripcion', v_created.descripcion,
    'status', public.get_effective_maintenance_status(v_created.status, v_created.start_at, v_created.end_at, v_now),
    'created_by', v_created.created_by,
    'created_at', v_created.created_at,
    'cancelled_at', v_created.cancelled_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_cubicle_maintenance(UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_cubicle_maintenance(UUID, TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT) TO authenticated;

-- 7. RPC para cancelar mantenimiento (status = 'cancelled', cancelled_at = NOW(), sin DELETE físico) (HU033.9)
CREATE OR REPLACE FUNCTION public.cancel_cubicle_maintenance(
  p_maintenance_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_now TIMESTAMPTZ := NOW();
  v_row RECORD;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'maintenance_forbidden: Solo los administradores pueden cancelar mantenimientos.'
      USING ERRCODE = '42501',
            DETAIL = 'maintenance_forbidden';
  END IF;

  SELECT *
  INTO v_row
  FROM public.cubicle_maintenance m
  WHERE m.id = p_maintenance_id
  FOR UPDATE;

  IF NOT FOUND OR v_row.id IS NULL THEN
    RAISE EXCEPTION 'maintenance_not_found: No se encontró el registro de mantenimiento.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_row.status = 'cancelled' THEN
    RAISE EXCEPTION 'maintenance_already_cancelled: Este mantenimiento ya fue cancelado.'
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.cubicle_maintenance
  SET status = 'cancelled',
      cancelled_at = v_now,
      updated_at = v_now
  WHERE id = v_row.id
  RETURNING * INTO v_row;

  -- Auditoría HU016: ADMIN_CANCELLED_CUBICLE_MAINTENANCE (HU033.12)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'ADMIN_CANCELLED_CUBICLE_MAINTENANCE',
    'cubicle_maintenance',
    v_row.id::TEXT,
    jsonb_build_object(
      'description', FORMAT('Se canceló el mantenimiento programado (%s).', v_row.motivo),
      'maintenance_id', v_row.id,
      'cubiculo_id', v_row.cubiculo_id,
      'start_at', v_row.start_at,
      'end_at', v_row.end_at,
      'motivo', v_row.motivo,
      'cancelled_at', v_row.cancelled_at
    )
  );

  RETURN jsonb_build_object(
    'id', v_row.id,
    'cubiculo_id', v_row.cubiculo_id,
    'start_at', v_row.start_at,
    'end_at', v_row.end_at,
    'motivo', v_row.motivo,
    'status', 'cancelled',
    'cancelled_at', v_row.cancelled_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_cubicle_maintenance(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_cubicle_maintenance(UUID) TO authenticated;

-- 8. Capa común de disponibilidad para un intervalo [p_start_at, p_end_at) (HU033.5 - ampliada en HU034)
CREATE OR REPLACE FUNCTION public.check_cubicle_unavailability(
  p_cubiculo_id UUID,
  p_start_at TIMESTAMPTZ,
  p_end_at TIMESTAMPTZ
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := NOW();
BEGIN
  IF p_cubiculo_id IS NULL OR p_start_at IS NULL OR p_end_at IS NULL OR p_end_at <= p_start_at THEN
    RETURN jsonb_build_object(
      'available', false,
      'reason', 'invalid_time_range',
      'allow_waitlist', false
    );
  END IF;

  -- Prioridad 1: Mantenimiento programado o activo (HU033)
  IF EXISTS (
    SELECT 1
    FROM public.cubicle_maintenance m
    WHERE m.cubiculo_id = p_cubiculo_id
      AND m.status <> 'cancelled'
      AND m.end_at > v_now
      AND p_start_at < m.end_at
      AND p_end_at > m.start_at
  ) THEN
    RETURN jsonb_build_object(
      'available', false,
      'reason', 'maintenance',
      'code', 'reservation_conflicts_with_maintenance',
      'label', 'No disponible por mantenimiento',
      'allow_waitlist', false
    );
  END IF;

  -- Prioridad 3: Reserva activa ('pending', 'confirmed')
  IF EXISTS (
    SELECT 1
    FROM public.reservas r
    WHERE r.cubiculo_id = p_cubiculo_id
      AND r.estado IN ('pending', 'confirmed')
      AND ((r.fecha + r.hora_inicio) AT TIME ZONE 'America/El_Salvador') < p_end_at
      AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > p_start_at
  ) THEN
    RETURN jsonb_build_object(
      'available', false,
      'reason', 'reservation',
      'code', 'reservation_overlap',
      'label', 'Ocupado por reserva',
      'allow_waitlist', true
    );
  END IF;

  RETURN jsonb_build_object(
    'available', true,
    'reason', NULL,
    'code', 'available',
    'label', 'Disponible',
    'allow_waitlist', false
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_cubicle_unavailability(UUID, TIMESTAMPTZ, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_cubicle_unavailability(UUID, TIMESTAMPTZ, TIMESTAMPTZ) TO authenticated;

-- 9. Trigger BEFORE INSERT OR UPDATE en public.reservas (tr_e_check_reservation_maintenance) (HU033.7)
--    Orden alfabético garantizado:
--    1° tr_a_check_user_reservation_restriction (HU023)
--    2° tr_b_check_user_active_reservation_limit (HU024)
--    3° tr_c_check_reservation_duration (HU025)
--    4° tr_d_check_reservation_advance (HU026)
--    5° tr_e_check_reservation_maintenance (HU033)
--    6° tr_f_check_reservation_admin_block (HU034)
--    7° tr_check_reserva_capacity
--    8° tr_check_reserva_overlap (HU012)
CREATE OR REPLACE FUNCTION public.check_reservation_maintenance_before_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_start_at TIMESTAMPTZ;
  v_end_at TIMESTAMPTZ;
BEGIN
  IF LOWER(TRIM(COALESCE(NEW.estado, 'pending'))) NOT IN ('pending', 'confirmed') THEN
    RETURN NEW;
  END IF;

  IF NEW.cubiculo_id IS NULL OR NEW.fecha IS NULL OR NEW.hora_inicio IS NULL OR NEW.hora_fin IS NULL THEN
    RETURN NEW;
  END IF;

  -- Serializar con creación concurrente de mantenimientos (HU033) y bloqueos administrativos (HU034)
  -- usando exactamente la misma clave transaccional por cubículo.
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  v_start_at := ((NEW.fecha + NEW.hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at := ((NEW.fecha + NEW.hora_fin) AT TIME ZONE 'America/El_Salvador');

  IF EXISTS (
    SELECT 1
    FROM public.cubicle_maintenance m
    WHERE m.cubiculo_id = NEW.cubiculo_id
      AND m.status <> 'cancelled'
      AND m.end_at > NOW()
      AND v_start_at < m.end_at
      AND v_end_at > m.start_at
  ) THEN
    RAISE EXCEPTION 'reservation_conflicts_with_maintenance: El cubículo no está disponible en ese horario por mantenimiento programado.'
      USING ERRCODE = '23P01',
            DETAIL = 'reservation_conflicts_with_maintenance';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_e_check_reservation_maintenance ON public.reservas;
CREATE TRIGGER tr_e_check_reservation_maintenance
  BEFORE INSERT OR UPDATE OF cubiculo_id, fecha, hora_inicio, hora_fin
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reservation_maintenance_before_write();

-- 10. Trigger BEFORE INSERT en public.reservation_waitlist para prohibir lista de espera en slots en mantenimiento (HU033.6)
CREATE OR REPLACE FUNCTION public.check_waitlist_no_maintenance_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_start_at TIMESTAMPTZ;
  v_end_at TIMESTAMPTZ;
BEGIN
  IF NEW.cubiculo_id IS NULL OR NEW.fecha IS NULL OR NEW.hora_inicio IS NULL OR NEW.hora_fin IS NULL THEN
    RETURN NEW;
  END IF;

  -- Serializar inscripción en lista de espera contra creación concurrente de mantenimiento/bloqueo
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  v_start_at := ((NEW.fecha + NEW.hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at := ((NEW.fecha + NEW.hora_fin) AT TIME ZONE 'America/El_Salvador');

  IF EXISTS (
    SELECT 1
    FROM public.cubicle_maintenance m
    WHERE m.cubiculo_id = NEW.cubiculo_id
      AND m.status <> 'cancelled'
      AND m.end_at > NOW()
      AND v_start_at < m.end_at
      AND v_end_at > m.start_at
  ) THEN
    RAISE EXCEPTION 'reservation_conflicts_with_maintenance: No es posible unirse a la lista de espera porque el cubículo se encuentra en mantenimiento programado durante ese horario.'
      USING ERRCODE = '23P01',
            DETAIL = 'reservation_conflicts_with_maintenance';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_a_check_waitlist_no_maintenance ON public.reservation_waitlist;
CREATE TRIGGER tr_a_check_waitlist_no_maintenance
  BEFORE INSERT ON public.reservation_waitlist
  FOR EACH ROW
  EXECUTE FUNCTION public.check_waitlist_no_maintenance_before_insert();

COMMIT;
