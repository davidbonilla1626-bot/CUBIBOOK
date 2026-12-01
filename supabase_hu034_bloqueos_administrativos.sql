-- =============================================================================
-- CUBIBOOK - HU034: BLOQUEOS ADMINISTRATIVOS DE HORARIOS
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente supabase_hu033_mantenimiento_programado.sql
--   (extensión btree_gist, tabla public.cubicle_maintenance y función
--    public.check_cubicle_unavailability).
-- Propósito:
--   1. Permitir a los administradores bloquear temporalmente horarios de uno o
--      varios cubículos por motivos operativos o institucionales (eventos, cierres,
--      jornadas académicas, limpieza extraordinaria, etc.) en una entidad propia
--      (public.cubicle_admin_blocks), separada de mantenimiento (HU033) y sin
--      usar reservas ficticias.
--   2. Creaciones en lote 100% transaccionales (create_cubicle_admin_blocks):
--      si uno de los cubículos seleccionados presenta conflicto, no se crea
--      parcialmente el lote y se informa qué cubículos presentan conflicto.
--   3. Validar y bloquear creación ante:
--      - Reservas activas existentes ('pending', 'confirmed') -> NO se cancelan
--        automáticamente (admin_block_conflicts_with_reservations)
--      - Mantenimientos programados/activos de HU033 (admin_block_conflicts_with_maintenance)
--      - Otros bloqueos administrativos activos del mismo cubículo (admin_block_overlap)
--   4. Actualizar el trigger de HU033 para impedir también que un nuevo mantenimiento
--      se solape con un bloqueo administrativo activo.
--   5. Rechazar en backend toda nueva reserva (tr_f_check_reservation_admin_block)
--      o inscripción en lista de espera (tr_b_check_waitlist_no_admin_block) en un
--      horario bloqueado administrativamente.
--   6. Cancelación lógica (status = 'cancelled', cancelled_at = NOW()) sin DELETE físico.
--   7. Registrar auditoría en public.activity_logs (HU016) por cada entidad afectada:
--      - ADMIN_CREATED_CUBICLE_BLOCK
--      - ADMIN_CANCELLED_CUBICLE_BLOCK
-- =============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. Tabla propia de bloqueos administrativos de horarios (HU034.2)
CREATE TABLE IF NOT EXISTS public.cubicle_admin_blocks (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  cubiculo_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  start_at TIMESTAMPTZ NOT NULL,
  end_at TIMESTAMPTZ NOT NULL,
  motivo TEXT NOT NULL,
  descripcion TEXT NULL,
  status TEXT NOT NULL DEFAULT 'active',
  created_by UUID NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  cancelled_at TIMESTAMPTZ NULL,
  CONSTRAINT cubicle_admin_blocks_time_range_check CHECK (end_at > start_at),
  CONSTRAINT cubicle_admin_blocks_motivo_not_empty_check CHECK (
    LENGTH(TRIM(motivo)) > 0
    AND LOWER(TRIM(motivo)) NOT IN ('maintenance', 'mantenimiento')
  ),
  CONSTRAINT cubicle_admin_blocks_status_check CHECK (
    status IN ('active', 'cancelled')
  )
);

-- Exclusion constraint GiST para impedir bloqueos administrativos activos solapados en el mismo cubículo (HU034.6)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_constraint
    WHERE conname = 'cubicle_admin_blocks_no_overlap_excl'
      AND conrelid = 'public.cubicle_admin_blocks'::regclass
  ) THEN
    ALTER TABLE public.cubicle_admin_blocks
      ADD CONSTRAINT cubicle_admin_blocks_no_overlap_excl
      EXCLUDE USING gist (
        cubiculo_id WITH =,
        tstzrange(start_at, end_at, '[)') WITH &&
      )
      WHERE (status = 'active');
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_cubicle_admin_blocks_cubiculo_range
  ON public.cubicle_admin_blocks (cubiculo_id, start_at, end_at)
  WHERE status = 'active';

-- 2. RLS y revocación de DELETE físico en public.cubicle_admin_blocks (HU034.10, HU034.12)
ALTER TABLE public.cubicle_admin_blocks ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.cubicle_admin_blocks FROM PUBLIC, anon;
GRANT SELECT, INSERT, UPDATE ON TABLE public.cubicle_admin_blocks TO authenticated;
REVOKE DELETE ON TABLE public.cubicle_admin_blocks FROM authenticated;

-- Mínima exposición (HU034.12): SELECT directo con detalles completos (motivo, descripcion,
-- created_by, created_at) permitido exclusivamente a administradores.
-- Los estudiantes consultan disponibilidad únicamente vía public.check_cubicle_unavailability(...) (SECURITY DEFINER).
DROP POLICY IF EXISTS "cubicle_admin_blocks_select_authenticated" ON public.cubicle_admin_blocks;
DROP POLICY IF EXISTS "cubicle_admin_blocks_select_admin" ON public.cubicle_admin_blocks;
CREATE POLICY "cubicle_admin_blocks_select_admin"
  ON public.cubicle_admin_blocks
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

DROP POLICY IF EXISTS "cubicle_admin_blocks_insert_admin" ON public.cubicle_admin_blocks;
CREATE POLICY "cubicle_admin_blocks_insert_admin"
  ON public.cubicle_admin_blocks
  FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "cubicle_admin_blocks_update_admin" ON public.cubicle_admin_blocks;
CREATE POLICY "cubicle_admin_blocks_update_admin"
  ON public.cubicle_admin_blocks
  FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- 3. Trigger de protección e integridad en public.cubicle_admin_blocks (HU034.4, HU034.5, HU034.6, HU034.10)
CREATE OR REPLACE FUNCTION public.validate_and_protect_cubicle_admin_blocks()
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
    IF NOT EXISTS (SELECT 1 FROM public.cubiculos c WHERE c.id = OLD.cubiculo_id) THEN
      RETURN OLD;
    END IF;
    RAISE EXCEPTION 'admin_block_delete_forbidden: Los bloqueos administrativos no se eliminan físicamente; deben cancelarse.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_block_delete_forbidden';
  END IF;

  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'admin_block_forbidden: Solo los administradores pueden gestionar bloqueos administrativos de horario.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_block_forbidden';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  IF NEW.end_at <= NEW.start_at THEN
    RAISE EXCEPTION 'admin_block_invalid_time_range: La fecha y hora de finalización debe ser posterior a la de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'admin_block_invalid_time_range';
  END IF;

  IF LOWER(TRIM(COALESCE(NEW.motivo, ''))) IN ('maintenance', 'mantenimiento') THEN
    RAISE EXCEPTION 'admin_block_invalid_motivo: Para mantenimientos utiliza el módulo de Mantenimiento Programado (HU033).'
      USING ERRCODE = '23514',
            DETAIL = 'admin_block_invalid_motivo';
  END IF;

  IF TG_OP = 'INSERT' THEN
    NEW.created_by := COALESCE(auth.uid(), NEW.created_by);
    NEW.created_at := v_now;
  ELSIF TG_OP = 'UPDATE' THEN
    NEW.created_by := OLD.created_by;
    NEW.created_at := OLD.created_at;

    IF OLD.status = 'cancelled' AND NEW.status <> 'cancelled' THEN
      RAISE EXCEPTION 'admin_block_already_cancelled: No se puede reactivar un bloqueo administrativo cancelado.'
        USING ERRCODE = '23514';
    END IF;

    IF NEW.status = 'cancelled' AND OLD.status <> 'cancelled' THEN
      NEW.cancelled_at := COALESCE(NEW.cancelled_at, v_now);
      RETURN NEW;
    END IF;
  END IF;

  IF NEW.status = 'active' THEN
    -- A) Conflicto con mantenimiento programado/activo (HU034.5)
    IF EXISTS (
      SELECT 1
      FROM public.cubicle_maintenance m
      WHERE m.cubiculo_id = NEW.cubiculo_id
        AND m.status <> 'cancelled'
        AND m.end_at > v_now
        AND NEW.start_at < m.end_at
        AND NEW.end_at > m.start_at
    ) THEN
      RAISE EXCEPTION 'admin_block_conflicts_with_maintenance: El horario seleccionado se solapa con un mantenimiento programado o activo en este cubículo.'
        USING ERRCODE = '23P01',
              DETAIL = 'admin_block_conflicts_with_maintenance';
    END IF;

    -- B) Conflicto con otro bloqueo administrativo activo (HU034.6)
    IF EXISTS (
      SELECT 1
      FROM public.cubicle_admin_blocks b
      WHERE b.cubiculo_id = NEW.cubiculo_id
        AND b.id IS DISTINCT FROM NEW.id
        AND b.status = 'active'
        AND b.end_at > v_now
        AND NEW.start_at < b.end_at
        AND NEW.end_at > b.start_at
    ) THEN
      RAISE EXCEPTION 'admin_block_overlap: Ya existe un bloqueo administrativo activo que se solapa con ese horario.'
        USING ERRCODE = '23P01',
              DETAIL = 'admin_block_overlap';
    END IF;

    -- C) Conflicto con reservas activas ('pending', 'confirmed') sin cancelarlas automáticamente (HU034.4)
    SELECT COUNT(*)::INT
    INTO v_conflict_reservas
    FROM public.reservas r
    WHERE r.cubiculo_id = NEW.cubiculo_id
      AND r.estado IN ('pending', 'confirmed')
      AND ((r.fecha + r.hora_inicio) AT TIME ZONE 'America/El_Salvador') < NEW.end_at
      AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > NEW.start_at;

    IF v_conflict_reservas > 0 THEN
      RAISE EXCEPTION 'admin_block_conflicts_with_reservations: No se puede crear el bloqueo administrativo porque existen % reserva(s) activa(s) en conflicto en ese horario.',
        v_conflict_reservas
        USING ERRCODE = '23P01',
              DETAIL = 'admin_block_conflicts_with_reservations';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_validate_and_protect_cubicle_admin_blocks ON public.cubicle_admin_blocks;
CREATE TRIGGER tr_validate_and_protect_cubicle_admin_blocks
  BEFORE INSERT OR UPDATE OR DELETE ON public.cubicle_admin_blocks
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_and_protect_cubicle_admin_blocks();

-- 4. Actualizar validate_and_protect_cubicle_maintenance() de HU033 para impedir que un
--    mantenimiento nuevo se solape con un bloqueo administrativo activo (reciprocidad HU033 <-> HU034)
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

  IF NEW.status IN ('scheduled', 'active') THEN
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

    IF EXISTS (
      SELECT 1
      FROM public.cubicle_admin_blocks b
      WHERE b.cubiculo_id = NEW.cubiculo_id
        AND b.status = 'active'
        AND b.end_at > v_now
        AND NEW.start_at < b.end_at
        AND NEW.end_at > b.start_at
    ) THEN
      RAISE EXCEPTION 'maintenance_conflicts_with_admin_block: El horario seleccionado se solapa con un bloqueo administrativo activo en este cubículo.'
        USING ERRCODE = '23P01',
              DETAIL = 'maintenance_conflicts_with_admin_block';
    END IF;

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

-- 5. RPC transaccional para crear bloqueos administrativos en uno o varios cubículos (HU034.3 - HU034.6, HU034.13)
CREATE OR REPLACE FUNCTION public.create_cubicle_admin_blocks(
  p_cubiculo_ids UUID[],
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
  v_clean_ids UUID[];
  v_cub_id UUID;
  v_cub_record RECORD;
  v_res_conflicts INT;
  v_maint_conflict BOOLEAN;
  v_block_conflict BOOLEAN;
  v_batch_conflicts JSONB := '[]'::jsonb;
  v_first_error_code TEXT := NULL;
  v_created_row RECORD;
  v_created_list JSONB := '[]'::jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'admin_block_forbidden: Solo los administradores pueden crear bloqueos administrativos de horario.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_block_forbidden';
  END IF;

  SELECT ARRAY(
    SELECT DISTINCT u_id
    FROM unnest(COALESCE(p_cubiculo_ids, ARRAY[]::UUID[])) AS u_id
    WHERE u_id IS NOT NULL
    ORDER BY u_id
  )
  INTO v_clean_ids;

  IF COALESCE(array_length(v_clean_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'admin_block_invalid_parameters: Debes seleccionar al menos un cubículo.'
      USING ERRCODE = '23514';
  END IF;

  IF p_start_at IS NULL OR p_end_at IS NULL OR p_end_at <= p_start_at THEN
    RAISE EXCEPTION 'admin_block_invalid_time_range: La fecha y hora de finalización debe ser posterior a la de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'admin_block_invalid_time_range';
  END IF;

  IF TRIM(COALESCE(p_motivo, '')) = '' OR LOWER(TRIM(p_motivo)) IN ('maintenance', 'mantenimiento') THEN
    RAISE EXCEPTION 'admin_block_invalid_motivo: Debes indicar un motivo administrativo válido (distinto de mantenimiento).'
      USING ERRCODE = '23514',
            DETAIL = 'admin_block_invalid_motivo';
  END IF;

  -- Fase 1: Adquirir locks en orden determinista y auditar conflictos en TODOS los cubículos del lote
  FOREACH v_cub_id IN ARRAY v_clean_ids
  LOOP
    PERFORM pg_advisory_xact_lock(
      hashtext('cubibook_unavailability::' || v_cub_id::TEXT)
    );

    SELECT id, COALESCE(codigo, 'S/C') AS codigo, COALESCE(nombre, 'Cubículo') AS nombre
    INTO v_cub_record
    FROM public.cubiculos
    WHERE id = v_cub_id;

    -- 1. Verificar conflicto con mantenimiento HU033
    SELECT EXISTS (
      SELECT 1
      FROM public.cubicle_maintenance m
      WHERE m.cubiculo_id = v_cub_id
        AND m.status <> 'cancelled'
        AND m.end_at > v_now
        AND p_start_at < m.end_at
        AND p_end_at > m.start_at
    )
    INTO v_maint_conflict;

    IF v_maint_conflict THEN
      v_first_error_code := COALESCE(v_first_error_code, 'admin_block_conflicts_with_maintenance');
      v_batch_conflicts := v_batch_conflicts || jsonb_build_array(
        jsonb_build_object(
          'cubiculo_id', v_cub_id,
          'codigo', COALESCE(v_cub_record.codigo, 'S/C'),
          'nombre', COALESCE(v_cub_record.nombre, 'Cubículo'),
          'reason', 'admin_block_conflicts_with_maintenance'
        )
      );
      CONTINUE;
    END IF;

    -- 2. Verificar conflicto con otro bloqueo administrativo activo HU034
    SELECT EXISTS (
      SELECT 1
      FROM public.cubicle_admin_blocks b
      WHERE b.cubiculo_id = v_cub_id
        AND b.status = 'active'
        AND b.end_at > v_now
        AND p_start_at < b.end_at
        AND p_end_at > b.start_at
    )
    INTO v_block_conflict;

    IF v_block_conflict THEN
      v_first_error_code := COALESCE(v_first_error_code, 'admin_block_overlap');
      v_batch_conflicts := v_batch_conflicts || jsonb_build_array(
        jsonb_build_object(
          'cubiculo_id', v_cub_id,
          'codigo', COALESCE(v_cub_record.codigo, 'S/C'),
          'nombre', COALESCE(v_cub_record.nombre, 'Cubículo'),
          'reason', 'admin_block_overlap'
        )
      );
      CONTINUE;
    END IF;

    -- 3. Verificar conflicto con reservas activas ('pending', 'confirmed')
    SELECT COUNT(*)::INT
    INTO v_res_conflicts
    FROM public.reservas r
    WHERE r.cubiculo_id = v_cub_id
      AND r.estado IN ('pending', 'confirmed')
      AND ((r.fecha + r.hora_inicio) AT TIME ZONE 'America/El_Salvador') < p_end_at
      AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > p_start_at;

    IF v_res_conflicts > 0 THEN
      v_first_error_code := COALESCE(v_first_error_code, 'admin_block_conflicts_with_reservations');
      v_batch_conflicts := v_batch_conflicts || jsonb_build_array(
        jsonb_build_object(
          'cubiculo_id', v_cub_id,
          'codigo', COALESCE(v_cub_record.codigo, 'S/C'),
          'nombre', COALESCE(v_cub_record.nombre, 'Cubículo'),
          'reason', 'admin_block_conflicts_with_reservations',
          'conflicting_reservations', v_res_conflicts
        )
      );
    END IF;
  END LOOP;

  -- Si al menos un cubículo del lote presenta conflicto, abortar toda la operación sin creación parcial
  IF jsonb_array_length(v_batch_conflicts) > 0 THEN
    RAISE EXCEPTION '%: No se pudo aplicar el bloqueo administrativo por conflictos en % cubículo(s).',
      v_first_error_code,
      jsonb_array_length(v_batch_conflicts)
      USING ERRCODE = '23P01',
            DETAIL = v_first_error_code,
            HINT = v_batch_conflicts::TEXT;
  END IF;

  -- Fase 2: Insertar una fila por cubículo y un registro de auditoría HU016 por cada entidad creada
  FOREACH v_cub_id IN ARRAY v_clean_ids
  LOOP
    INSERT INTO public.cubicle_admin_blocks (
      cubiculo_id,
      start_at,
      end_at,
      motivo,
      descripcion,
      status,
      created_by
    )
    VALUES (
      v_cub_id,
      p_start_at,
      p_end_at,
      TRIM(p_motivo),
      NULLIF(TRIM(COALESCE(p_descripcion, '')), ''),
      'active',
      v_uid
    )
    RETURNING * INTO v_created_row;

    INSERT INTO public.activity_logs (
      user_id,
      accion,
      entidad,
      entidad_id,
      detalles
    )
    VALUES (
      v_uid,
      'ADMIN_CREATED_CUBICLE_BLOCK',
      'cubicle_admin_block',
      v_created_row.id::TEXT,
      jsonb_build_object(
        'description', FORMAT('Se creó bloqueo administrativo de horario (%s).', TRIM(p_motivo)),
        'block_id', v_created_row.id,
        'cubiculo_id', v_created_row.cubiculo_id,
        'start_at', v_created_row.start_at,
        'end_at', v_created_row.end_at,
        'motivo', v_created_row.motivo,
        'status', v_created_row.status
      )
    );

    v_created_list := v_created_list || jsonb_build_array(
      jsonb_build_object(
        'id', v_created_row.id,
        'cubiculo_id', v_created_row.cubiculo_id,
        'start_at', v_created_row.start_at,
        'end_at', v_created_row.end_at,
        'motivo', v_created_row.motivo,
        'descripcion', v_created_row.descripcion,
        'status', v_created_row.status,
        'created_by', v_created_row.created_by,
        'created_at', v_created_row.created_at
      )
    );
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'created_count', jsonb_array_length(v_created_list),
    'blocks', v_created_list
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_cubicle_admin_blocks(UUID[], TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_cubicle_admin_blocks(UUID[], TIMESTAMPTZ, TIMESTAMPTZ, TEXT, TEXT) TO authenticated;

-- 6. RPC para cancelar bloqueo administrativo sin DELETE físico (HU034.10, HU034.13)
CREATE OR REPLACE FUNCTION public.cancel_cubicle_admin_block(
  p_block_id UUID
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
    RAISE EXCEPTION 'admin_block_forbidden: Solo los administradores pueden cancelar bloqueos administrativos.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_block_forbidden';
  END IF;

  SELECT *
  INTO v_row
  FROM public.cubicle_admin_blocks b
  WHERE b.id = p_block_id
  FOR UPDATE;

  IF NOT FOUND OR v_row.id IS NULL THEN
    RAISE EXCEPTION 'admin_block_not_found: No se encontró el bloqueo administrativo.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_row.status = 'cancelled' THEN
    RAISE EXCEPTION 'admin_block_already_cancelled: Este bloqueo administrativo ya fue cancelado.'
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.cubicle_admin_blocks
  SET status = 'cancelled',
      cancelled_at = v_now
  WHERE id = v_row.id
  RETURNING * INTO v_row;

  -- Auditoría HU016: ADMIN_CANCELLED_CUBICLE_BLOCK
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'ADMIN_CANCELLED_CUBICLE_BLOCK',
    'cubicle_admin_block',
    v_row.id::TEXT,
    jsonb_build_object(
      'description', FORMAT('Se canceló el bloqueo administrativo de horario (%s).', v_row.motivo),
      'block_id', v_row.id,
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

REVOKE ALL ON FUNCTION public.cancel_cubicle_admin_block(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_cubicle_admin_block(UUID) TO authenticated;

-- 7. Ampliar la capa común public.check_cubicle_unavailability con prioridad:
--    1. maintenance (HU033)
--    2. admin_block (HU034)
--    3. reservation (HU012)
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

  -- Prioridad 2: Bloqueo administrativo de horario (HU034)
  IF EXISTS (
    SELECT 1
    FROM public.cubicle_admin_blocks b
    WHERE b.cubiculo_id = p_cubiculo_id
      AND b.status = 'active'
      AND b.end_at > v_now
      AND p_start_at < b.end_at
      AND p_end_at > b.start_at
  ) THEN
    RETURN jsonb_build_object(
      'available', false,
      'reason', 'admin_block',
      'code', 'reservation_conflicts_with_admin_block',
      'label', 'Bloqueado administrativamente',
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

-- 8. Trigger BEFORE INSERT OR UPDATE en public.reservas (tr_f_check_reservation_admin_block) (HU034.7)
CREATE OR REPLACE FUNCTION public.check_reservation_admin_block_before_write()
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

  -- Adquisición reentrante del mismo advisory lock transaccional por cubículo (Opción B):
  -- En PostgreSQL pg_advisory_xact_lock es reentrante para la misma sesión/transacción,
  -- garantizando serialización tanto si se ejecuta tras tr_e_check_reservation_maintenance
  -- como si se invoca de forma autónoma.
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  v_start_at := ((NEW.fecha + NEW.hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at := ((NEW.fecha + NEW.hora_fin) AT TIME ZONE 'America/El_Salvador');

  IF EXISTS (
    SELECT 1
    FROM public.cubicle_admin_blocks b
    WHERE b.cubiculo_id = NEW.cubiculo_id
      AND b.status = 'active'
      AND b.end_at > NOW()
      AND v_start_at < b.end_at
      AND v_end_at > b.start_at
  ) THEN
    RAISE EXCEPTION 'reservation_conflicts_with_admin_block: El cubículo se encuentra bloqueado administrativamente en ese horario.'
      USING ERRCODE = '23P01',
            DETAIL = 'reservation_conflicts_with_admin_block';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_f_check_reservation_admin_block ON public.reservas;
CREATE TRIGGER tr_f_check_reservation_admin_block
  BEFORE INSERT OR UPDATE OF cubiculo_id, fecha, hora_inicio, hora_fin
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_reservation_admin_block_before_write();

-- 9. Trigger BEFORE INSERT en public.reservation_waitlist para prohibir lista de espera en slots bloqueados administrativamente (HU034.9)
CREATE OR REPLACE FUNCTION public.check_waitlist_no_admin_block_before_insert()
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

  -- Adquisición reentrante del mismo advisory lock transaccional por cubículo
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || NEW.cubiculo_id::TEXT)
  );

  v_start_at := ((NEW.fecha + NEW.hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at := ((NEW.fecha + NEW.hora_fin) AT TIME ZONE 'America/El_Salvador');

  IF EXISTS (
    SELECT 1
    FROM public.cubicle_admin_blocks b
    WHERE b.cubiculo_id = NEW.cubiculo_id
      AND b.status = 'active'
      AND b.end_at > NOW()
      AND v_start_at < b.end_at
      AND v_end_at > b.start_at
  ) THEN
    RAISE EXCEPTION 'reservation_conflicts_with_admin_block: No es posible unirse a la lista de espera porque el horario está bloqueado administrativamente.'
      USING ERRCODE = '23P01',
            DETAIL = 'reservation_conflicts_with_admin_block';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_b_check_waitlist_no_admin_block ON public.reservation_waitlist;
CREATE TRIGGER tr_b_check_waitlist_no_admin_block
  BEFORE INSERT ON public.reservation_waitlist
  FOR EACH ROW
  EXECUTE FUNCTION public.check_waitlist_no_admin_block_before_insert();

COMMIT;
