-- =============================================================================
-- CUBIBOOK - HU044: ASIGNACIÓN OBLIGATORIA DE CASILLEROS VINCULADOS A RESERVAS
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu043_auditoria_ampliada.sql
--   (incluyendo HU005, HU012, HU019, HU020, HU021, HU022, HU025, HU026, HU027,
--    HU033, HU034, HU037, HU040, HU041, HU042 y HU043).
-- Propósito:
--   1. Incorporar el inventario físico permanente de 30 casilleros (5 filas x 6 columnas:
--      C01..C30) en public.lockers y la tabla transaccional public.reservation_lockers
--      estrictamente vinculada a public.reservas (ON DELETE RESTRICT para proteger historial).
--   2. Separar estrictamente:
--      - Estado físico/operativo persistente en public.lockers.status:
--        ÚNICAMENTE ('available', 'maintenance', 'out_of_service').
--        Jamás se persiste 'assigned' como estado global del casillero.
--      - Fuente única de verdad de ocupación temporal en public.reservation_lockers:
--        (start_at, end_at, released_at) con semántica semiabierta [start_at, end_at) y
--        regla requested_start < existing_end AND requested_end > existing_start.
--   2. Imponer correspondencia exacta 1-a-1 entre cantidad_estudiantes y casilleros:
--      casilleros_requeridos = reservas.cantidad_estudiantes (nunca más, nunca menos,
--      sin asignación parcial y jamás permitiendo casilleros sin reserva válida).
--   3. Proteger concurrencia transaccional en PostgreSQL mediante:
--      - pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'))
--      - Bloqueo explícito FOR UPDATE sobre casilleros operativos candidatos
--      - Constraint física GiST: reservation_lockers_no_overlap_excl
--        WHERE (released_at IS NULL) sobre tstzrange(start_at, end_at, '[)').
--   4. Integrar disponibilidad de casilleros operativos (excluyendo 'maintenance' y
--      'out_of_service') en public.check_cubicle_realtime_availability(...) (HU041)
--      y en public.promote_next_waitlist_candidate(...) (HU027) sin que casilleros
--      libres habiliten reservas cuando no hay cubículo disponible.
--   5. Garantizar consistencia en confirmación, cancelación (HU037), finalización,
--      check-out (HU021) e inasistencia No-Show (HU022), liberando automáticamente
--      released_at y registrando trazabilidad en public.activity_logs (HU043):
--      - SYSTEM_ASSIGNED_RESERVATION_LOCKERS
--      - SYSTEM_RELEASED_RESERVATION_LOCKERS
--   6. Blindar privacidad y RLS: estudiantes solo ven casilleros de sus propias
--      reservas y ningún cliente puede insertar, editar ni eliminar asignaciones
--      manualmente.
-- =============================================================================

BEGIN;

-- 0. Extensión requerida para Exclusion Constraint GiST con UUID + TSTZRANGE
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 0.1 Asegurar que public.reservas y public.reservation_waitlist permitan reservas
--     individuales o grupales desde 1 estudiante (1..20, acotado siempre por
--     cubiculos.capacidad mediante tr_check_reserva_capacity).
DO $$
DECLARE
  v_con RECORD;
BEGIN
  FOR v_con IN
    SELECT c.conname
    FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'reservas'
      AND c.contype = 'c'
      AND pg_get_constraintdef(c.oid) ILIKE '%cantidad_estudiantes%'
  LOOP
    EXECUTE FORMAT('ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS %I', v_con.conname);
  END LOOP;

  ALTER TABLE public.reservas
    ADD CONSTRAINT reservas_cantidad_estudiantes_check
    CHECK (cantidad_estudiantes >= 1 AND cantidad_estudiantes <= 20);

  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'reservation_waitlist'
  ) THEN
    FOR v_con IN
      SELECT c.conname
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
      WHERE n.nspname = 'public'
        AND t.relname = 'reservation_waitlist'
        AND c.contype = 'c'
        AND pg_get_constraintdef(c.oid) ILIKE '%cantidad_estudiantes%'
    LOOP
      EXECUTE FORMAT('ALTER TABLE public.reservation_waitlist DROP CONSTRAINT IF EXISTS %I', v_con.conname);
    END LOOP;

    ALTER TABLE public.reservation_waitlist
      ADD CONSTRAINT reservation_waitlist_cantidad_estudiantes_check
      CHECK (cantidad_estudiantes >= 1 AND cantidad_estudiantes <= 20);
  END IF;
END $$;

-- =============================================================================
-- 1. TABLA DE CATÁLOGO FÍSICO: public.lockers (5 filas x 6 columnas = 30 casilleros)
--    NOTA: public.lockers.status representa ÚNICAMENTE el estado físico/operativo
--    ('available', 'maintenance', 'out_of_service'). Nunca almacena 'assigned'.
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.lockers (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  code TEXT UNIQUE NOT NULL,
  row_number INT NOT NULL,
  column_number INT NOT NULL,
  status TEXT NOT NULL DEFAULT 'available',
  location TEXT DEFAULT 'Área de Casilleros - Entrada Cubículos',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT lockers_code_format_check
    CHECK (code ~ '^C(0[1-9]|[12][0-9]|30)$'),
  CONSTRAINT lockers_row_number_check
    CHECK (row_number BETWEEN 1 AND 5),
  CONSTRAINT lockers_column_number_check
    CHECK (column_number BETWEEN 1 AND 6),
  CONSTRAINT lockers_status_check
    CHECK (status IN ('available', 'maintenance', 'out_of_service')),
  CONSTRAINT lockers_grid_position_unique
    UNIQUE (row_number, column_number)
);

-- Garantizar idempotentemente que ningún registro ni constraint previo admita 'assigned' en public.lockers.status
ALTER TABLE public.lockers DROP CONSTRAINT IF EXISTS lockers_status_check;
UPDATE public.lockers
SET status = 'available',
    updated_at = NOW()
WHERE status NOT IN ('available', 'maintenance', 'out_of_service');
ALTER TABLE public.lockers
  ADD CONSTRAINT lockers_status_check
  CHECK (status IN ('available', 'maintenance', 'out_of_service'));

CREATE INDEX IF NOT EXISTS idx_lockers_status_grid
  ON public.lockers (status, row_number, column_number);

-- Semilla idempotente de los 30 casilleros permanentes (C01..C30)
INSERT INTO public.lockers (code, row_number, column_number, status, location)
SELECT
  'C' || LPAD(((r.row_num - 1) * 6 + c.col_num)::TEXT, 2, '0') AS code,
  r.row_num,
  c.col_num,
  'available',
  'Área de Casilleros - Entrada Cubículos'
FROM generate_series(1, 5) AS r(row_num)
CROSS JOIN generate_series(1, 6) AS c(col_num)
ON CONFLICT (code) DO NOTHING;

-- =============================================================================
-- 2. TABLA TRANSACCIONAL DE ASIGNACIÓN TEMPORAL: public.reservation_lockers
--    Fuente única de verdad para ocupación por intervalo [start_at, end_at).
--    ON DELETE RESTRICT en reserva_id protege la integridad histórica e impide que
--    una eliminación física de reserva destruya silenciosamente el historial de casilleros.
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.reservation_lockers (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  reserva_id UUID NOT NULL REFERENCES public.reservas(id) ON DELETE RESTRICT,
  locker_id UUID NOT NULL REFERENCES public.lockers(id) ON DELETE RESTRICT,
  user_id UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  start_at TIMESTAMPTZ NOT NULL,
  end_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  released_at TIMESTAMPTZ NULL,
  CONSTRAINT reservation_lockers_valid_interval_check
    CHECK (end_at > start_at),
  CONSTRAINT reservation_lockers_unique_per_reservation
    UNIQUE (reserva_id, locker_id)
);

-- Garantizar idempotentemente que la FK hacia public.reservas sea ON DELETE RESTRICT
ALTER TABLE public.reservation_lockers
  DROP CONSTRAINT IF EXISTS reservation_lockers_reserva_id_fkey;
ALTER TABLE public.reservation_lockers
  ADD CONSTRAINT reservation_lockers_reserva_id_fkey
  FOREIGN KEY (reserva_id) REFERENCES public.reservas(id) ON DELETE RESTRICT;

ALTER TABLE public.reservation_lockers
  DROP CONSTRAINT IF EXISTS reservation_lockers_no_overlap_excl;

-- Barrera física definitiva en PostgreSQL: ningún casillero puede tener dos
-- asignaciones activas (released_at IS NULL) con horarios superpuestos [start_at, end_at).
-- Permite intervalos contiguos exactos (ej. 08:00-10:00 y 10:00-12:00).
ALTER TABLE public.reservation_lockers
  ADD CONSTRAINT reservation_lockers_no_overlap_excl
  EXCLUDE USING gist (
    locker_id WITH =,
    tstzrange(start_at, end_at, '[)') WITH &&
  )
  WHERE (released_at IS NULL);

CREATE INDEX IF NOT EXISTS idx_reservation_lockers_reserva_id
  ON public.reservation_lockers (reserva_id);

CREATE INDEX IF NOT EXISTS idx_reservation_lockers_active_window
  ON public.reservation_lockers (locker_id, start_at, end_at)
  WHERE (released_at IS NULL);

CREATE INDEX IF NOT EXISTS idx_reservation_lockers_user_active
  ON public.reservation_lockers (user_id)
  WHERE (released_at IS NULL);

-- =============================================================================
-- 3. SEGURIDAD RLS, PRIVILEGIOS Y BLOQUEO DE MUTACIÓN MANUAL (HU044.19, HU044.20)
-- =============================================================================
ALTER TABLE public.lockers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reservation_lockers ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.lockers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.lockers TO authenticated;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.reservation_lockers FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.reservation_lockers TO authenticated;

DROP POLICY IF EXISTS "lockers_select_authenticated" ON public.lockers;
CREATE POLICY "lockers_select_authenticated"
  ON public.lockers
  FOR SELECT
  TO authenticated
  USING (true);

DROP POLICY IF EXISTS "reservation_lockers_select_own" ON public.reservation_lockers;
DROP POLICY IF EXISTS "reservation_lockers_select_admin" ON public.reservation_lockers;

-- Estudiante: solo puede ver asignaciones asociadas a sus propias reservas
CREATE POLICY "reservation_lockers_select_own"
  ON public.reservation_lockers
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.reservas r
      WHERE r.id = reservation_lockers.reserva_id
        AND r.user_id = auth.uid()
    )
  );

-- Administrador: puede consultar todas las asignaciones
CREATE POLICY "reservation_lockers_select_admin"
  ON public.reservation_lockers
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Defensa en profundidad: bloquear cualquier INSERT / UPDATE / DELETE fuera del motor
-- interno transaccional de reservas (con única excepción de ON DELETE SET NULL en user_id
-- cuando se elimina una cuenta de auth.users). El historial de reservation_lockers jamás se borra.
CREATE OR REPLACE FUNCTION public.protect_reservation_lockers_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF current_setting('cubibook.locker_engine_active', true) = 'true'
     AND TG_OP IN ('INSERT', 'UPDATE') THEN
    RETURN NEW;
  END IF;

  -- Permitir ON DELETE SET NULL automático en user_id si la cuenta auth.users fue eliminada
  IF TG_OP = 'UPDATE'
     AND OLD.user_id IS NOT NULL
     AND NEW.user_id IS NULL
     AND NEW.id IS NOT DISTINCT FROM OLD.id
     AND NEW.reserva_id IS NOT DISTINCT FROM OLD.reserva_id
     AND NEW.locker_id IS NOT DISTINCT FROM OLD.locker_id
     AND NEW.start_at IS NOT DISTINCT FROM OLD.start_at
     AND NEW.end_at IS NOT DISTINCT FROM OLD.end_at
     AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
     AND NEW.released_at IS NOT DISTINCT FROM OLD.released_at
     AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'reservation_lockers_direct_mutation_forbidden: Operación no permitida. Los casilleros se asignan y liberan exclusivamente de forma automática junto con la reserva.'
    USING ERRCODE = '42501',
          DETAIL = 'reservation_lockers_direct_mutation_forbidden';
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_reservation_lockers_mutation ON public.reservation_lockers;
CREATE TRIGGER tr_protect_reservation_lockers_mutation
  BEFORE INSERT OR UPDATE OR DELETE ON public.reservation_lockers
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reservation_lockers_mutation();

-- =============================================================================
-- 4. INTEGRACIÓN CON AUDITORÍA AMPLIADA HU043 (public.activity_logs)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.is_allowed_system_activity_action(p_action TEXT)
RETURNS BOOLEAN
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT UPPER(TRIM(COALESCE(p_action, ''))) IN (
    'SYSTEM_MARKED_RESERVATION_NO_SHOW',
    'SYSTEM_CREATED_NO_SHOW_RESTRICTION',
    'SYSTEM_NOTIFIED_WAITLIST_USER',
    'SYSTEM_EXPIRED_WAITLIST_ENTRY',
    'SYSTEM_ASSIGNED_RESERVATION_LOCKERS',
    'SYSTEM_RELEASED_RESERVATION_LOCKERS',
    'RESERVATION_MARKED_NO_SHOW'
  );
$$;

CREATE OR REPLACE FUNCTION public.format_activity_action_label_es(p_action TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE UPPER(TRIM(COALESCE(p_action, '')))
    -- Reservas y asistencia
    WHEN 'USER_CREATED_RESERVATION' THEN 'Reserva creada por estudiante'
    WHEN 'ADMIN_CREATED_RESERVATION' THEN 'Reserva creada por administración'
    WHEN 'ADMIN_CONFIRMED_RESERVATION' THEN 'Reserva confirmada por administración'
    WHEN 'USER_CANCELLED_RESERVATION' THEN 'Reserva cancelada por estudiante'
    WHEN 'ADMIN_CANCELLED_RESERVATION' THEN 'Reserva cancelada por administración'
    WHEN 'ADMIN_CHECKED_IN_RESERVATION' THEN 'Ingreso (Check-in) registrado'
    WHEN 'ADMIN_CHECKED_OUT_RESERVATION' THEN 'Salida (Check-out) registrada'
    WHEN 'SYSTEM_MARKED_RESERVATION_NO_SHOW' THEN 'Inasistencia (No-Show) automática'
    WHEN 'RESERVATION_MARKED_NO_SHOW' THEN 'Inasistencia (No-Show) automática'
    -- Casilleros vinculados a reservas (HU044)
    WHEN 'SYSTEM_ASSIGNED_RESERVATION_LOCKERS' THEN 'Asignación automática de casilleros'
    WHEN 'SYSTEM_RELEASED_RESERVATION_LOCKERS' THEN 'Liberación automática de casilleros'
    -- Sanciones y restricciones
    WHEN 'SYSTEM_CREATED_NO_SHOW_RESTRICTION' THEN 'Restricción automática por inasistencias'
    WHEN 'ADMIN_CREATED_USER_SANCTION' THEN 'Sanción aplicada por administración'
    WHEN 'ADMIN_REVOKED_USER_SANCTION' THEN 'Sanción revocada por administración'
    -- Lista de espera
    WHEN 'USER_JOINED_WAITLIST' THEN 'Ingreso a lista de espera'
    WHEN 'USER_CANCELLED_WAITLIST' THEN 'Cancelación en lista de espera'
    WHEN 'SYSTEM_NOTIFIED_WAITLIST_USER' THEN 'Notificación automática de turno en espera'
    WHEN 'USER_CONVERTED_WAITLIST_TO_RESERVATION' THEN 'Conversión de lista de espera a reserva'
    WHEN 'SYSTEM_EXPIRED_WAITLIST_ENTRY' THEN 'Expiración automática en lista de espera'
    -- Cubículos, mantenimiento y bloqueos
    WHEN 'ADMIN_CREATED_CUBICLE' THEN 'Cubículo creado'
    WHEN 'CUBICLE_CREATED' THEN 'Cubículo creado'
    WHEN 'ADMIN_UPDATED_CUBICLE' THEN 'Cubículo actualizado'
    WHEN 'CUBICLE_UPDATED' THEN 'Cubículo actualizado'
    WHEN 'ADMIN_CHANGED_CUBICLE_STATUS' THEN 'Cambio de estado de cubículo'
    WHEN 'ADMIN_DISABLED_CUBICLE' THEN 'Cubículo deshabilitado'
    WHEN 'ADMIN_DELETED_CUBICLE' THEN 'Cubículo eliminado'
    WHEN 'CUBICLE_DELETED' THEN 'Cubículo eliminado'
    WHEN 'ADMIN_CREATED_CUBICLE_MAINTENANCE' THEN 'Mantenimiento programado creado'
    WHEN 'ADMIN_CANCELLED_CUBICLE_MAINTENANCE' THEN 'Mantenimiento programado cancelado'
    WHEN 'ADMIN_CREATED_CUBICLE_BLOCK' THEN 'Bloqueo administrativo creado'
    WHEN 'ADMIN_CANCELLED_CUBICLE_BLOCK' THEN 'Bloqueo administrativo cancelado'
    -- Recursos y equipamiento
    WHEN 'ADMIN_CREATED_RESOURCE' THEN 'Recurso de equipamiento creado'
    WHEN 'ADMIN_UPDATED_RESOURCE' THEN 'Recurso de equipamiento actualizado'
    WHEN 'ADMIN_ASSIGNED_RESOURCE_TO_CUBICLE' THEN 'Recurso asignado a cubículo'
    WHEN 'ADMIN_REMOVED_RESOURCE_FROM_CUBICLE' THEN 'Recurso removido de cubículo'
    -- Incidencias
    WHEN 'USER_CREATED_INCIDENT' THEN 'Incidencia reportada por estudiante'
    WHEN 'ADMIN_ASSIGNED_INCIDENT' THEN 'Incidencia asignada a administrador'
    WHEN 'ADMIN_CHANGED_INCIDENT_PRIORITY' THEN 'Prioridad de incidencia modificada'
    WHEN 'ADMIN_STARTED_INCIDENT' THEN 'Inicio de atención de incidencia'
    WHEN 'ADMIN_RESOLVED_INCIDENT' THEN 'Incidencia marcada como resuelta'
    WHEN 'ADMIN_CLOSED_INCIDENT' THEN 'Incidencia cerrada definitivamente'
    -- Configuración y reportes
    WHEN 'ADMIN_UPDATED_SYSTEM_SETTING' THEN 'Regla del sistema actualizada'
    WHEN 'ADMIN_EXPORTED_REPORT_PDF' THEN 'Reporte administrativo exportado (PDF)'
    WHEN 'ADMIN_EXPORTED_REPORT_CSV' THEN 'Reporte administrativo exportado (CSV)'
    ELSE COALESCE(NULLIF(TRIM(p_action), ''), 'Evento de auditoría')
  END;
$$;

CREATE OR REPLACE FUNCTION public.normalize_activity_entity_key(p_entity TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_entity, '')))
    WHEN 'reserva' THEN 'reservas'
    WHEN 'reservas' THEN 'reservas'
    WHEN 'cubiculo' THEN 'cubiculos'
    WHEN 'cubiculos' THEN 'cubiculos'
    WHEN 'locker' THEN 'lockers'
    WHEN 'lockers' THEN 'lockers'
    WHEN 'casillero' THEN 'lockers'
    WHEN 'casilleros' THEN 'lockers'
    WHEN 'reservation_locker' THEN 'reservation_lockers'
    WHEN 'reservation_lockers' THEN 'reservation_lockers'
    WHEN 'waitlist' THEN 'reservation_waitlist'
    WHEN 'reservation_waitlist' THEN 'reservation_waitlist'
    WHEN 'restriction' THEN 'user_reservation_restrictions'
    WHEN 'sanction' THEN 'user_reservation_restrictions'
    WHEN 'sanctions' THEN 'user_reservation_restrictions'
    WHEN 'user_reservation_restriction' THEN 'user_reservation_restrictions'
    WHEN 'user_reservation_restrictions' THEN 'user_reservation_restrictions'
    WHEN 'maintenance' THEN 'cubicle_maintenance'
    WHEN 'cubicle_maintenance' THEN 'cubicle_maintenance'
    WHEN 'admin_block' THEN 'cubicle_admin_block'
    WHEN 'cubicle_admin_block' THEN 'cubicle_admin_block'
    WHEN 'cubicle_admin_blocks' THEN 'cubicle_admin_block'
    WHEN 'incident' THEN 'incidents'
    WHEN 'incidents' THEN 'incidents'
    WHEN 'system_setting' THEN 'system_settings'
    WHEN 'system_settings' THEN 'system_settings'
    WHEN 'resource' THEN 'resources'
    WHEN 'resources' THEN 'resources'
    WHEN 'cubicle_resource' THEN 'cubicle_resources'
    WHEN 'cubicle_resources' THEN 'cubicle_resources'
    WHEN 'reporte' THEN 'reporte_administrativo'
    WHEN 'reporte_administrativo' THEN 'reporte_administrativo'
    ELSE LOWER(TRIM(COALESCE(p_entity, '')))
  END;
$$;

CREATE OR REPLACE FUNCTION public.format_activity_entity_label_es(p_entity TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE public.normalize_activity_entity_key(p_entity)
    WHEN 'reservas' THEN 'Reservas'
    WHEN 'cubiculos' THEN 'Cubículos'
    WHEN 'lockers' THEN 'Casilleros'
    WHEN 'reservation_lockers' THEN 'Asignación de casilleros'
    WHEN 'reservation_waitlist' THEN 'Lista de espera'
    WHEN 'user_reservation_restrictions' THEN 'Sanciones y restricciones'
    WHEN 'cubicle_maintenance' THEN 'Mantenimiento de cubículos'
    WHEN 'cubicle_admin_block' THEN 'Bloqueos administrativos'
    WHEN 'incidents' THEN 'Incidencias'
    WHEN 'system_settings' THEN 'Reglas del sistema'
    WHEN 'resources' THEN 'Catálogo de recursos'
    WHEN 'cubicle_resources' THEN 'Recursos por cubículo'
    WHEN 'reporte_administrativo' THEN 'Reportes administrativos'
    ELSE COALESCE(NULLIF(TRIM(p_entity), ''), 'Sistema')
  END;
$$;

-- =============================================================================
-- 5. MOTOR TRANSACCIONAL DE CONTEO, ASIGNACIÓN Y LIBERACIÓN DE CASILLEROS
-- =============================================================================

-- 5.1 Conteo agregado seguro (sin exponer reservas ni identidades de otros estudiantes)
CREATE OR REPLACE FUNCTION public.get_available_lockers_count(
  p_fecha              DATE,
  p_hora_inicio        TIME,
  p_hora_fin           TIME,
  p_exclude_reserva_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_start_at       TIMESTAMPTZ;
  v_end_at         TIMESTAMPTZ;
  v_total          INT := 0;
  v_maintenance    INT := 0;
  v_out_of_service INT := 0;
  v_operational    INT := 0;
  v_assigned_slot  INT := 0;
  v_available      INT := 0;
BEGIN
  IF p_fecha IS NULL OR p_hora_inicio IS NULL OR p_hora_fin IS NULL OR p_hora_fin <= p_hora_inicio THEN
    RETURN jsonb_build_object(
      'total_lockers', 0,
      'operational_lockers', 0,
      'maintenance_lockers', 0,
      'out_of_service_lockers', 0,
      'assigned_in_slot', 0,
      'available_lockers', 0
    );
  END IF;

  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE LOWER(TRIM(l.status)) = 'maintenance')::INT,
    COUNT(*) FILTER (WHERE LOWER(TRIM(l.status)) = 'out_of_service')::INT,
    COUNT(*) FILTER (WHERE LOWER(TRIM(l.status)) = 'available')::INT,
    COUNT(*) FILTER (
      WHERE LOWER(TRIM(l.status)) = 'available'
        AND EXISTS (
          SELECT 1
          FROM public.reservation_lockers rl
          JOIN public.reservas r ON r.id = rl.reserva_id
          WHERE rl.locker_id = l.id
            AND rl.released_at IS NULL
            AND (p_exclude_reserva_id IS NULL OR rl.reserva_id <> p_exclude_reserva_id)
            AND LOWER(TRIM(COALESCE(r.estado, ''))) IN ('pending', 'confirmed')
            AND r.checked_out_at IS NULL
            AND r.no_show_at IS NULL
            AND v_start_at < rl.end_at
            AND v_end_at > rl.start_at
        )
    )::INT
  INTO
    v_total,
    v_maintenance,
    v_out_of_service,
    v_operational,
    v_assigned_slot
  FROM public.lockers l;

  v_available := GREATEST(0, v_operational - v_assigned_slot);

  RETURN jsonb_build_object(
    'total_lockers', v_total,
    'operational_lockers', v_operational,
    'maintenance_lockers', v_maintenance,
    'out_of_service_lockers', v_out_of_service,
    'assigned_in_slot', v_assigned_slot,
    'available_lockers', v_available
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_available_lockers_count(DATE, TIME, TIME, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_available_lockers_count(DATE, TIME, TIME, UUID) TO authenticated;

-- 5.2 Asignación interna atómica con bloqueo transaccional (uso exclusivo de triggers internos)
CREATE OR REPLACE FUNCTION public.assign_lockers_to_reservation_internal(
  p_reserva_id    UUID,
  p_user_id       UUID,
  p_fecha         DATE,
  p_hora_inicio   TIME,
  p_hora_fin      TIME,
  p_student_count INT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_start_at      TIMESTAMPTZ;
  v_end_at        TIMESTAMPTZ;
  v_locker_ids    UUID[];
  v_locker_codes  TEXT[];
  v_avail_total   INT := 0;
  v_picked_count  INT := 0;
  v_codes_csv     TEXT;
BEGIN
  IF p_reserva_id IS NULL THEN
    RAISE EXCEPTION 'missing_reservation: No se permite asignar casilleros sin una reserva válida.'
      USING ERRCODE = '23514',
            DETAIL = 'missing_reservation';
  END IF;

  IF p_student_count IS NULL OR p_student_count < 1 THEN
    RAISE EXCEPTION 'invalid_student_count: La reserva debe indicar al menos 1 estudiante para asignar casilleros.'
      USING ERRCODE = '23514',
            DETAIL = 'invalid_student_count';
  END IF;

  -- Serializar asignación del pool compartido de casilleros para impedir sobreasignación bajo concurrencia
  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  -- Contar total real disponible en el horario usando EXCLUSIVAMENTE estado físico 'available'
  -- + ausencia de solapamiento [start_at, end_at) en public.reservation_lockers (released_at IS NULL)
  SELECT COUNT(*)::INT
  INTO v_avail_total
  FROM public.lockers l
  WHERE LOWER(TRIM(l.status)) = 'available'
    AND NOT EXISTS (
      SELECT 1
      FROM public.reservation_lockers rl
      WHERE rl.locker_id = l.id
        AND rl.released_at IS NULL
        AND rl.reserva_id <> p_reserva_id
        AND v_start_at < rl.end_at
        AND v_end_at > rl.start_at
    );

  IF v_avail_total < p_student_count THEN
    RAISE EXCEPTION 'insufficient_lockers: No hay suficientes casilleros disponibles para esta cantidad de estudiantes. Estudiantes: % | Casilleros disponibles: %.',
      p_student_count,
      v_avail_total
      USING ERRCODE = '23P01',
            DETAIL = FORMAT('insufficient_lockers|required=%s|available=%s', p_student_count, v_avail_total);
  END IF;

  -- Seleccionar y bloquear exactamente N casilleros operativos ('available') en orden determinístico
  WITH selected AS (
    SELECT l.id, l.code
    FROM public.lockers l
    WHERE LOWER(TRIM(l.status)) = 'available'
      AND NOT EXISTS (
        SELECT 1
        FROM public.reservation_lockers rl
        WHERE rl.locker_id = l.id
          AND rl.released_at IS NULL
          AND rl.reserva_id <> p_reserva_id
          AND v_start_at < rl.end_at
          AND v_end_at > rl.start_at
      )
    ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC
    LIMIT p_student_count
    FOR UPDATE
  )
  SELECT
    ARRAY_AGG(s.id ORDER BY s.code ASC),
    ARRAY_AGG(s.code ORDER BY s.code ASC)
  INTO
    v_locker_ids,
    v_locker_codes
  FROM selected s;

  v_picked_count := COALESCE(array_length(v_locker_ids, 1), 0);

  IF v_picked_count <> p_student_count THEN
    RAISE EXCEPTION 'insufficient_lockers: No hay suficientes casilleros disponibles para esta cantidad de estudiantes. Estudiantes: % | Casilleros disponibles: %.',
      p_student_count,
      v_picked_count
      USING ERRCODE = '23P01',
            DETAIL = FORMAT('insufficient_lockers|required=%s|available=%s', p_student_count, v_picked_count);
  END IF;

  PERFORM set_config('cubibook.locker_engine_active', 'true', true);

  INSERT INTO public.reservation_lockers (
    reserva_id,
    locker_id,
    user_id,
    start_at,
    end_at,
    created_at,
    released_at
  )
  SELECT
    p_reserva_id,
    unnest(v_locker_ids),
    p_user_id,
    v_start_at,
    v_end_at,
    NOW(),
    NULL;

  PERFORM set_config('cubibook.locker_engine_active', 'false', true);

  v_codes_csv := array_to_string(v_locker_codes, ', ');

  -- Registrar auditoría en public.activity_logs (HU043 / HU044.21)
  INSERT INTO public.activity_logs (
    user_id,
    user_email,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    NULL,
    'SISTEMA',
    'SYSTEM_ASSIGNED_RESERVATION_LOCKERS',
    'reservation_lockers',
    p_reserva_id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'Se asignaron automáticamente %s casillero(s) (%s) a la reserva.',
        p_student_count,
        v_codes_csv
      ),
      'reservation_id', p_reserva_id,
      'reserva_id', p_reserva_id,
      'user_id', p_user_id,
      'target_user_id', p_user_id,
      'student_count', p_student_count,
      'locker_codes', to_jsonb(v_locker_codes),
      'start_at', v_start_at,
      'end_at', v_end_at,
      'new_value', jsonb_build_object(
        'student_count', p_student_count,
        'locker_codes', to_jsonb(v_locker_codes)
      )
    )
  );

  RETURN jsonb_build_object(
    'assigned_count', v_picked_count,
    'locker_codes', to_jsonb(v_locker_codes),
    'start_at', v_start_at,
    'end_at', v_end_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.assign_lockers_to_reservation_internal(UUID, UUID, DATE, TIME, TIME, INT)
  FROM PUBLIC, anon, authenticated;

-- 5.3 Liberación interna atómica al cancelar, completar, hacer check-out o marcar No-Show
CREATE OR REPLACE FUNCTION public.release_reservation_lockers_internal(
  p_reserva_id  UUID,
  p_released_at TIMESTAMPTZ DEFAULT NOW(),
  p_reason      TEXT DEFAULT 'cancelled',
  p_log_audit   BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_effective_ts  TIMESTAMPTZ := COALESCE(p_released_at, NOW());
  v_locker_codes  TEXT[];
  v_released_cnt  INT := 0;
  v_user_id       UUID;
  v_start_at      TIMESTAMPTZ;
  v_end_at        TIMESTAMPTZ;
  v_student_count INT;
  v_codes_csv     TEXT;
BEGIN
  IF p_reserva_id IS NULL THEN
    RETURN jsonb_build_object('released_count', 0, 'locker_codes', '[]'::jsonb);
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));
  PERFORM set_config('cubibook.locker_engine_active', 'true', true);

  WITH updated AS (
    UPDATE public.reservation_lockers rl
    SET released_at = v_effective_ts
    FROM public.lockers l
    WHERE rl.locker_id = l.id
      AND rl.reserva_id = p_reserva_id
      AND rl.released_at IS NULL
    RETURNING l.code, rl.user_id, rl.start_at, rl.end_at
  )
  SELECT
    ARRAY_AGG(u.code ORDER BY u.code ASC),
    MAX(u.user_id::TEXT)::UUID,
    MIN(u.start_at),
    MAX(u.end_at)
  INTO
    v_locker_codes,
    v_user_id,
    v_start_at,
    v_end_at
  FROM updated u;

  PERFORM set_config('cubibook.locker_engine_active', 'false', true);

  v_released_cnt := COALESCE(array_length(v_locker_codes, 1), 0);

  IF v_released_cnt > 0 AND p_log_audit THEN
    SELECT r.cantidad_estudiantes, COALESCE(v_user_id, r.user_id)
    INTO v_student_count, v_user_id
    FROM public.reservas r
    WHERE r.id = p_reserva_id;

    v_codes_csv := array_to_string(v_locker_codes, ', ');

    INSERT INTO public.activity_logs (
      user_id,
      user_email,
      accion,
      entidad,
      entidad_id,
      detalles
    )
    VALUES (
      NULL,
      'SISTEMA',
      'SYSTEM_RELEASED_RESERVATION_LOCKERS',
      'reservation_lockers',
      p_reserva_id::TEXT,
      jsonb_build_object(
        'description', FORMAT(
          'Se liberaron automáticamente %s casillero(s) (%s) vinculados a la reserva.',
          v_released_cnt,
          v_codes_csv
        ),
        'reservation_id', p_reserva_id,
        'reserva_id', p_reserva_id,
        'user_id', v_user_id,
        'target_user_id', v_user_id,
        'student_count', COALESCE(v_student_count, v_released_cnt),
        'locker_codes', to_jsonb(v_locker_codes),
        'start_at', v_start_at,
        'end_at', v_end_at,
        'released_at', v_effective_ts,
        'release_reason', p_reason,
        'old_value', jsonb_build_object('locker_codes', to_jsonb(v_locker_codes)),
        'new_value', jsonb_build_object('released_at', v_effective_ts, 'release_reason', p_reason)
      )
    );
  END IF;

  RETURN jsonb_build_object(
    'released_count', v_released_cnt,
    'locker_codes', COALESCE(to_jsonb(v_locker_codes), '[]'::jsonb)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.release_reservation_lockers_internal(UUID, TIMESTAMPTZ, TEXT, BOOLEAN)
  FROM PUBLIC, anon, authenticated;

-- 5.4 Trigger maestro en public.reservas: tr_a_sync_reservation_lockers
--     Se ejecuta primero entre los triggers AFTER (orden alfabético tr_a_...) para que:
--     - En INSERT: si faltan casilleros, falle y haga ROLLBACK antes de notificaciones/logs.
--     - En UPDATE a 'cancelled'/'completed'/check-out/no-show: libere los casilleros ANTES
--       de tr_reservas_release_slot_waitlist, permitiendo que el siguiente en espera disponga de ellos.
--     - En UPDATE a 'confirmed': verifique que la reserva posea exactamente cantidad_estudiantes
--       casilleros activos (asignándolos si era una reserva heredada pre-HU044).
CREATE OR REPLACE FUNCTION public.sync_reservation_lockers_trigger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_estado       TEXT := LOWER(TRIM(COALESCE(NEW.estado, 'pending')));
  v_active_count INT := 0;
  v_release_ts   TIMESTAMPTZ;
  v_reason       TEXT;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF v_estado IN ('pending', 'confirmed') THEN
      PERFORM public.assign_lockers_to_reservation_internal(
        NEW.id,
        NEW.user_id,
        NEW.fecha,
        NEW.hora_inicio,
        NEW.hora_fin,
        NEW.cantidad_estudiantes
      );
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Caso A: Cancelación, finalización, salida registrada (check-out) o inasistencia (No-Show)
    IF v_estado IN ('cancelled', 'completed')
       OR NEW.checked_out_at IS NOT NULL
       OR NEW.no_show_at IS NOT NULL THEN
      v_release_ts := COALESCE(NEW.cancelled_at, NEW.checked_out_at, NEW.no_show_at, NOW());
      v_reason := CASE
        WHEN v_estado = 'cancelled' THEN 'cancelled'
        WHEN NEW.checked_out_at IS NOT NULL THEN 'checked_out'
        WHEN NEW.no_show_at IS NOT NULL THEN 'no_show'
        ELSE 'completed'
      END;

      PERFORM public.release_reservation_lockers_internal(
        NEW.id,
        v_release_ts,
        v_reason,
        TRUE
      );
      RETURN NEW;
    END IF;

    -- Caso B: Reserva activa ('pending' o 'confirmed') -> garantizar consistencia exacta
    IF v_estado IN ('pending', 'confirmed') THEN
      SELECT COUNT(*)::INT
      INTO v_active_count
      FROM public.reservation_lockers rl
      WHERE rl.reserva_id = NEW.id
        AND rl.released_at IS NULL;

      IF NEW.fecha IS DISTINCT FROM OLD.fecha
         OR NEW.hora_inicio IS DISTINCT FROM OLD.hora_inicio
         OR NEW.hora_fin IS DISTINCT FROM OLD.hora_fin
         OR NEW.cantidad_estudiantes IS DISTINCT FROM OLD.cantidad_estudiantes
         OR v_active_count <> NEW.cantidad_estudiantes THEN

        IF v_active_count > 0 THEN
          PERFORM public.release_reservation_lockers_internal(
            NEW.id,
            NOW(),
            'reassigned',
            TRUE
          );
        END IF;

        PERFORM public.assign_lockers_to_reservation_internal(
          NEW.id,
          NEW.user_id,
          NEW.fecha,
          NEW.hora_inicio,
          NEW.hora_fin,
          NEW.cantidad_estudiantes
        );
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_a_sync_reservation_lockers ON public.reservas;
CREATE TRIGGER tr_a_sync_reservation_lockers
  AFTER INSERT OR UPDATE OF estado, cubiculo_id, fecha, hora_inicio, hora_fin, cantidad_estudiantes, checked_out_at, no_show_at
  ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.sync_reservation_lockers_trigger();

-- =============================================================================
-- 6. INTEGRACIÓN CON DISPONIBILIDAD EN TIEMPO REAL (HU041) Y LISTA DE ESPERA (HU027)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.check_cubicle_realtime_availability(
  p_cubiculo_id          UUID,
  p_fecha                DATE,
  p_hora_inicio          TIME,
  p_hora_fin             TIME,
  p_cantidad_estudiantes INT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now              TIMESTAMPTZ := NOW();
  v_cubiculo         RECORD;
  v_phys_status      TEXT;
  v_start_at         TIMESTAMPTZ;
  v_end_at           TIMESTAMPTZ;
  v_duration         INTERVAL;
  v_min_dur_mins     INT;
  v_max_dur_mins     INT;
  v_min_adv_mins     INT;
  v_max_adv_days     INT;
  v_unavail          JSONB;
  v_unavail_reason   TEXT;
  v_lockers_info     JSONB;
  v_avail_lockers    INT := 0;
  v_req_lockers      INT := 1;
BEGIN
  -- 1. Validación de parámetros y orden cronológico básico (HU041.9)
  IF p_cubiculo_id IS NULL
     OR p_fecha IS NULL
     OR p_hora_inicio IS NULL
     OR p_hora_fin IS NULL
     OR p_hora_fin <= p_hora_inicio THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', 'La hora de finalización debe ser posterior a la hora de inicio.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 2. Consultar estado físico y capacidad real del cubículo en el servidor (HU041.7, HU041.8)
  SELECT
    c.id,
    c.codigo,
    c.nombre,
    c.capacidad,
    LOWER(TRIM(COALESCE(c.estado, 'available'))) AS estado
  INTO v_cubiculo
  FROM public.cubiculos c
  WHERE c.id = p_cubiculo_id;

  IF NOT FOUND OR v_cubiculo.id IS NULL THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_disabled',
      'reason', 'El cubículo solicitado no existe o no se encuentra disponible.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  v_phys_status := v_cubiculo.estado;

  IF v_phys_status IN ('disabled', 'inactivo', 'deshabilitado') THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_disabled',
      'reason', 'Este cubículo se encuentra deshabilitado para reservas.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_phys_status IN ('maintenance', 'mantenimiento') THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'cubicle_maintenance_status',
      'reason', 'Este cubículo se encuentra actualmente en mantenimiento general.',
      'label', 'Mantenimiento',
      'allow_waitlist', false
    );
  END IF;

  -- 3. Validar capacidad real del cubículo si se envía p_cantidad_estudiantes (HU041.8)
  IF p_cantidad_estudiantes IS NOT NULL THEN
    IF p_cantidad_estudiantes < 1
       OR (v_cubiculo.capacidad IS NOT NULL AND p_cantidad_estudiantes > v_cubiculo.capacidad) THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'capacity_exceeded',
        'reason', FORMAT(
          'La cantidad de estudiantes (%s) supera la capacidad máxima del cubículo (%s personas).',
          p_cantidad_estudiantes,
          COALESCE(v_cubiculo.capacidad, 0)
        ),
        'label', 'No disponible',
        'allow_waitlist', false
      );
    END IF;
  END IF;

  -- 4. Construir intervalo solicitado en zona horaria oficial America/El_Salvador (HU041.9)
  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  -- 5. Reutilizar la capa común public.check_cubicle_unavailability (HU033 + HU034 + HU012)
  --    NOTA HU044.4: Se evalúa ANTES de los casilleros para que tener casilleros libres
  --    jamás habilite reservas cuando el cubículo está ocupado, bloqueado o en mantenimiento.
  v_unavail := public.check_cubicle_unavailability(p_cubiculo_id, v_start_at, v_end_at);

  IF COALESCE((v_unavail->>'available')::BOOLEAN, true) = false THEN
    v_unavail_reason := COALESCE(v_unavail->>'reason', '');

    IF v_unavail_reason = 'maintenance' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'maintenance_block',
        'reason', 'El cubículo no está disponible en este horario por mantenimiento programado.',
        'label', 'Mantenimiento',
        'allow_waitlist', false
      );
    ELSIF v_unavail_reason = 'admin_block' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'admin_block',
        'reason', 'El cubículo se encuentra bloqueado administrativamente en este horario.',
        'label', 'Bloqueado',
        'allow_waitlist', false
      );
    ELSIF v_unavail_reason = 'reservation' THEN
      RETURN jsonb_build_object(
        'available', false,
        'code', 'reservation_conflict',
        'reason', 'El cubículo ya está reservado en este horario.',
        'label', 'Ocupado',
        'allow_waitlist', true
      );
    END IF;
  END IF;

  -- 6. Validar duración mínima y máxima desde HU040 public.system_settings (HU025 / HU041.10)
  SELECT min_duration_minutes, max_duration_minutes
  INTO v_min_dur_mins, v_max_dur_mins
  FROM public.get_reservation_duration_policy_config()
  LIMIT 1;

  v_min_dur_mins := COALESCE(v_min_dur_mins, 30);
  v_max_dur_mins := COALESCE(v_max_dur_mins, 120);
  v_duration := (p_hora_fin - p_hora_inicio);

  IF v_duration < make_interval(mins => v_min_dur_mins) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', FORMAT('La duración mínima permitida para una reserva es de %s minutos.', v_min_dur_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_duration > make_interval(mins => v_max_dur_mins) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'invalid_schedule',
      'reason', FORMAT('La duración máxima permitida para una reserva es de %s minutos.', v_max_dur_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 7. Validar ventana de anticipación mínima y máxima desde HU040 public.system_settings (HU026 / HU041.10)
  SELECT min_advance_minutes, max_advance_days
  INTO v_min_adv_mins, v_max_adv_days
  FROM public.get_reservation_advance_policy_config()
  LIMIT 1;

  v_min_adv_mins := COALESCE(v_min_adv_mins, 30);
  v_max_adv_days := COALESCE(v_max_adv_days, 30);

  IF v_start_at < v_now THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', 'No es posible reservar en una fecha u hora pasada.',
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_start_at < (v_now + make_interval(mins => v_min_adv_mins)) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', FORMAT('La reserva debe realizarse con al menos %s minutos de anticipación.', v_min_adv_mins),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  IF v_start_at > (v_now + make_interval(days => v_max_adv_days)) THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'outside_booking_window',
      'reason', FORMAT('Solo puedes reservar con un máximo de %s días de anticipación.', v_max_adv_days),
      'label', 'No disponible',
      'allow_waitlist', false
    );
  END IF;

  -- 8. Validar casilleros operativos disponibles en el horario solicitado (HU044.5, HU044.11)
  v_req_lockers := GREATEST(1, COALESCE(p_cantidad_estudiantes, 1));
  v_lockers_info := public.get_available_lockers_count(p_fecha, p_hora_inicio, p_hora_fin, NULL);
  v_avail_lockers := COALESCE((v_lockers_info ->> 'available_lockers')::INT, 0);

  IF v_avail_lockers < v_req_lockers THEN
    RETURN jsonb_build_object(
      'available', false,
      'code', 'insufficient_lockers',
      'reason', FORMAT(
        'No hay suficientes casilleros disponibles para esta cantidad de estudiantes. Estudiantes: %s | Casilleros disponibles: %s.',
        v_req_lockers,
        v_avail_lockers
      ),
      'label', 'Casilleros insuficientes',
      'allow_waitlist', false,
      'required_lockers', v_req_lockers,
      'available_lockers', v_avail_lockers
    );
  END IF;

  -- 9. Cubículo y casilleros operativos disponibles (HU041.2 + HU044)
  RETURN jsonb_build_object(
    'available', true,
    'code', 'available',
    'reason', NULL,
    'label', 'Disponible',
    'allow_waitlist', false,
    'required_lockers', v_req_lockers,
    'available_lockers', v_avail_lockers
  );
END;
$$;

REVOKE ALL ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_cubicle_realtime_availability(UUID, DATE, TIME, TIME, INT) TO authenticated;

-- Actualizar promote_next_waitlist_candidate preservando íntegramente HU027/HU033/HU034/HU040/HU042/HU043
-- y verificando además que existan casilleros operativos suficientes para la cantidad de estudiantes del candidato.
CREATE OR REPLACE FUNCTION public.promote_next_waitlist_candidate(
  p_cubiculo_id UUID,
  p_fecha       DATE,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin    TIME DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                TIMESTAMPTZ := NOW();
  v_claim_minutes      INT;
  v_expired_rec        RECORD;
  v_candidate          RECORD;
  v_cand_start_at      TIMESTAMPTZ;
  v_cand_end_at        TIMESTAMPTZ;
  v_unavail            JSONB;
  v_lockers_info       JSONB;
  v_avail_lockers      INT;
  v_last_blocked_start TIME := NULL;
  v_last_blocked_end   TIME := NULL;
  v_blocked_reason     TEXT := NULL;
  v_expires_at         TIMESTAMPTZ;
  v_promoted_id        UUID := NULL;
  v_promoted_user_id   UUID := NULL;
  v_expired_count      INT := 0;
BEGIN
  IF p_cubiculo_id IS NULL OR p_fecha IS NULL THEN
    RETURN jsonb_build_object('promoted', false, 'expired_count', 0);
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_waitlist_slot::' || p_cubiculo_id::TEXT || '::' || p_fecha::TEXT)
  );
  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_unavailability::' || p_cubiculo_id::TEXT)
  );

  SELECT claim_window_minutes
  INTO v_claim_minutes
  FROM public.get_waitlist_policy_config()
  LIMIT 1;

  IF v_claim_minutes IS NULL OR v_claim_minutes < 1 THEN
    RAISE EXCEPTION
      'waitlist_policy_invalid: La configuración de la ventana de lista de espera no es válida.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_policy_invalid';
  END IF;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  FOR v_expired_rec IN
    SELECT w.id, w.user_id, w.cubiculo_id, w.fecha, w.hora_inicio, w.hora_fin
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'notified'
      AND w.expires_at IS NOT NULL
      AND w.expires_at <= v_now
    FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE public.reservation_waitlist
    SET status = 'expired'
    WHERE id = v_expired_rec.id
      AND status = 'notified';

    v_expired_count := v_expired_count + 1;

    INSERT INTO public.notificaciones (
      user_id,
      waitlist_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_expired_rec.user_id,
      v_expired_rec.id,
      'waitlist_expired',
      'Turno de lista de espera expirado',
      'El tiempo de ' || v_claim_minutes || ' minutos para reclamar el cubículo en lista de espera ha finalizado.',
      false
    )
    ON CONFLICT (waitlist_id, tipo)
    WHERE waitlist_id IS NOT NULL
      AND tipo IN ('waitlist_available', 'waitlist_expired')
    DO NOTHING;

    INSERT INTO public.activity_logs (
      user_id,
      user_email,
      accion,
      entidad,
      entidad_id,
      detalles
    )
    VALUES (
      NULL,
      'SISTEMA',
      'SYSTEM_EXPIRED_WAITLIST_ENTRY',
      'reservation_waitlist',
      v_expired_rec.id::TEXT,
      jsonb_build_object(
        'description', 'El turno notificado en lista de espera expiró automáticamente tras ' || v_claim_minutes || ' minutos sin reclamo.',
        'waitlist_id', v_expired_rec.id,
        'user_id', v_expired_rec.user_id,
        'target_user_id', v_expired_rec.user_id,
        'cubiculo_id', v_expired_rec.cubiculo_id,
        'fecha', v_expired_rec.fecha,
        'hora_inicio', SUBSTRING(v_expired_rec.hora_inicio::TEXT FROM 1 FOR 5),
        'hora_fin', SUBSTRING(v_expired_rec.hora_fin::TEXT FROM 1 FOR 5),
        'old_status', 'notified',
        'new_status', 'expired',
        'old_value', jsonb_build_object('status', 'notified'),
        'new_value', jsonb_build_object('status', 'expired')
      )
    );
  END LOOP;

  FOR v_candidate IN
    SELECT
      w.id,
      w.user_id,
      w.cubiculo_id,
      w.fecha,
      w.hora_inicio,
      w.hora_fin,
      w.cantidad_estudiantes
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'waiting'
      AND (p_hora_inicio IS NULL OR p_hora_fin IS NULL OR (w.hora_inicio < p_hora_fin AND w.hora_fin > p_hora_inicio))
      AND ((w.fecha + w.hora_inicio) AT TIME ZONE 'America/El_Salvador') > v_now
    ORDER BY w.created_at ASC, w.id ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    IF v_last_blocked_start IS NOT NULL
       AND v_last_blocked_end IS NOT NULL
       AND v_candidate.hora_inicio = v_last_blocked_start
       AND v_candidate.hora_fin = v_last_blocked_end THEN
      CONTINUE;
    END IF;

    v_cand_start_at := ((v_candidate.fecha + v_candidate.hora_inicio) AT TIME ZONE 'America/El_Salvador');
    v_cand_end_at   := ((v_candidate.fecha + v_candidate.hora_fin) AT TIME ZONE 'America/El_Salvador');

    v_unavail := public.check_cubicle_unavailability(
      v_candidate.cubiculo_id,
      v_cand_start_at,
      v_cand_end_at
    );

    IF NOT COALESCE((v_unavail ->> 'available')::BOOLEAN, false) THEN
      v_last_blocked_start := v_candidate.hora_inicio;
      v_last_blocked_end   := v_candidate.hora_fin;
      v_blocked_reason     := COALESCE(v_blocked_reason, v_unavail ->> 'reason');
      CONTINUE;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.reservation_waitlist nw
      WHERE nw.cubiculo_id = v_candidate.cubiculo_id
        AND nw.fecha = v_candidate.fecha
        AND nw.status = 'notified'
        AND nw.expires_at > v_now
        AND nw.hora_inicio < v_candidate.hora_fin
        AND nw.hora_fin > v_candidate.hora_inicio
    ) THEN
      v_last_blocked_start := v_candidate.hora_inicio;
      v_last_blocked_end   := v_candidate.hora_fin;
      v_blocked_reason     := COALESCE(v_blocked_reason, 'notified_waitlist');
      CONTINUE;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM public.user_reservation_restrictions ur
      WHERE ur.user_id = v_candidate.user_id
        AND ur.status = 'active'
        AND ur.starts_at <= v_now
        AND ur.ends_at > v_now
    ) THEN
      CONTINUE;
    END IF;

    -- HU044: Verificar que existan casilleros operativos suficientes para la cantidad de estudiantes del candidato
    v_lockers_info := public.get_available_lockers_count(
      v_candidate.fecha,
      v_candidate.hora_inicio,
      v_candidate.hora_fin,
      NULL
    );
    v_avail_lockers := COALESCE((v_lockers_info ->> 'available_lockers')::INT, 0);

    IF v_avail_lockers < GREATEST(1, COALESCE(v_candidate.cantidad_estudiantes, 1)) THEN
      v_blocked_reason := COALESCE(v_blocked_reason, 'insufficient_lockers');
      CONTINUE;
    END IF;

    v_expires_at := v_now + make_interval(mins => v_claim_minutes);

    UPDATE public.reservation_waitlist
    SET status = 'notified',
        notified_at = v_now,
        expires_at = v_expires_at
    WHERE id = v_candidate.id
      AND status = 'waiting'
    RETURNING id, user_id INTO v_promoted_id, v_promoted_user_id;

    IF v_promoted_id IS NOT NULL THEN
      INSERT INTO public.notificaciones (
        user_id,
        waitlist_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        v_promoted_user_id,
        v_promoted_id,
        'waitlist_available',
        'Un cubículo está disponible',
        'El horario que esperabas acaba de quedar disponible. Tienes ' || v_claim_minutes || ' minutos para reservarlo.',
        false
      )
      ON CONFLICT (waitlist_id, tipo)
      WHERE waitlist_id IS NOT NULL
        AND tipo IN ('waitlist_available', 'waitlist_expired')
      DO NOTHING;

      INSERT INTO public.activity_logs (
        user_id,
        user_email,
        accion,
        entidad,
        entidad_id,
        detalles
      )
      VALUES (
        NULL,
        'SISTEMA',
        'SYSTEM_NOTIFIED_WAITLIST_USER',
        'reservation_waitlist',
        v_promoted_id::TEXT,
        jsonb_build_object(
          'description', 'El sistema notificó disponibilidad de turno en lista de espera con ventana de ' || v_claim_minutes || ' minutos.',
          'waitlist_id', v_promoted_id,
          'notified_user_id', v_promoted_user_id,
          'target_user_id', v_promoted_user_id,
          'cubiculo_id', v_candidate.cubiculo_id,
          'fecha', v_candidate.fecha,
          'hora_inicio', SUBSTRING(v_candidate.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(v_candidate.hora_fin::TEXT FROM 1 FOR 5),
          'claim_window_minutes', v_claim_minutes,
          'notified_at', v_now,
          'expires_at', v_expires_at,
          'old_status', 'waiting',
          'new_status', 'notified',
          'old_value', jsonb_build_object('status', 'waiting'),
          'new_value', jsonb_build_object('status', 'notified', 'expires_at', v_expires_at)
        )
      );

      EXIT;
    END IF;
  END LOOP;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  RETURN jsonb_build_object(
    'promoted', (v_promoted_id IS NOT NULL),
    'promoted_waitlist_id', v_promoted_id,
    'promoted_user_id', v_promoted_user_id,
    'claim_window_minutes', v_claim_minutes,
    'expired_count', v_expired_count,
    'blocked_reason', CASE WHEN v_promoted_id IS NULL THEN v_blocked_reason ELSE NULL END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.promote_next_waitlist_candidate(UUID, DATE, TIME, TIME) FROM PUBLIC, anon, authenticated;

-- =============================================================================
-- 7. RPCs DE CONSULTA SEGURA PARA ESTUDIANTE Y ADMINISTRACIÓN (HU044.16 - HU044.20)
-- =============================================================================

-- 7.1 Estudiante: consultar únicamente los casilleros vinculados a sus propias reservas
CREATE OR REPLACE FUNCTION public.get_my_reservation_lockers(
  p_reserva_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid  UUID := auth.uid();
  v_rows JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para consultar tus casilleros asignados.'
      USING ERRCODE = '42501',
            DETAIL = 'unauthenticated';
  END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', rl.id,
        'reserva_id', rl.reserva_id,
        'locker_id', rl.locker_id,
        'code', l.code,
        'row_number', l.row_number,
        'column_number', l.column_number,
        'location', l.location,
        'start_at', rl.start_at,
        'end_at', rl.end_at,
        'released_at', rl.released_at
      )
      ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC
    ),
    '[]'::jsonb
  )
  INTO v_rows
  FROM public.reservation_lockers rl
  JOIN public.reservas r ON r.id = rl.reserva_id
  JOIN public.lockers l ON l.id = rl.locker_id
  WHERE r.user_id = v_uid
    AND (p_reserva_id IS NULL OR rl.reserva_id = p_reserva_id);

  RETURN v_rows;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_reservation_lockers(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_reservation_lockers(UUID) TO authenticated;

-- 7.2 Administrador: vista global de los 30 casilleros, KPIs, reserva vinculada, horario y conteo de asignaciones
CREATE OR REPLACE FUNCTION public.get_admin_lockers_overview(
  p_fecha       DATE DEFAULT NULL,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin    TIME DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_eval_start     TIMESTAMPTZ;
  v_eval_end       TIMESTAMPTZ;
  v_total          INT := 0;
  v_assigned_now   INT := 0;
  v_available      INT := 0;
  v_maintenance    INT := 0;
  v_out_of_service INT := 0;
  v_lockers_json   JSONB := '[]'::jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'lockers_admin_forbidden: Acceso denegado. Solo los administradores pueden consultar la gestión global de casilleros.'
      USING ERRCODE = '42501',
            DETAIL = 'lockers_admin_forbidden';
  END IF;

  IF p_fecha IS NOT NULL AND p_hora_inicio IS NOT NULL AND p_hora_fin IS NOT NULL THEN
    IF p_hora_fin <= p_hora_inicio THEN
      RAISE EXCEPTION 'invalid_schedule: La hora de finalización debe ser posterior a la hora de inicio.'
        USING ERRCODE = '22023',
              DETAIL = 'invalid_schedule';
    END IF;
    v_eval_start := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
    v_eval_end   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');
  ELSE
    v_eval_start := NOW();
    v_eval_end   := NOW() + INTERVAL '1 second';
  END IF;

  WITH locker_stats AS (
    SELECT
      l.id,
      l.code,
      l.row_number,
      l.column_number,
      LOWER(TRIM(COALESCE(l.status, 'available'))) AS physical_status,
      COALESCE(l.location, 'Área de Casilleros - Entrada Cubículos') AS location,
      (
        SELECT COUNT(*)::INT
        FROM public.reservation_lockers rl_all
        WHERE rl_all.locker_id = l.id
      ) AS total_assignments_count,
      active_rl.assignment_json AS active_assignment,
      CASE
        WHEN LOWER(TRIM(COALESCE(l.status, 'available'))) IN ('maintenance', 'out_of_service')
          THEN LOWER(TRIM(l.status))
        WHEN active_rl.assignment_json IS NOT NULL
          THEN 'assigned'
        ELSE 'available'
      END AS effective_status
    FROM public.lockers l
    LEFT JOIN LATERAL (
      SELECT jsonb_build_object(
        'id', rl.id,
        'reserva_id', rl.reserva_id,
        'start_at', rl.start_at,
        'end_at', rl.end_at,
        'fecha', r.fecha,
        'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
        'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
        'cantidad_estudiantes', r.cantidad_estudiantes,
        'reserva_estado', r.estado,
        'cubiculo_codigo', c.codigo,
        'cubiculo_nombre', c.nombre,
        'estudiante_nombre', COALESCE(
          NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
          NULLIF(TRIM(p.nombre), ''),
          'Estudiante'
        ),
        'estudiante_codigo', COALESCE(NULLIF(TRIM(p.codigo), ''), NULLIF(TRIM(to_jsonb(p) ->> 'carnet'), ''))
      ) AS assignment_json
      FROM public.reservation_lockers rl
      JOIN public.reservas r ON r.id = rl.reserva_id
      LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
      LEFT JOIN public.profiles p ON p.id = r.user_id
      WHERE rl.locker_id = l.id
        AND rl.released_at IS NULL
        AND LOWER(TRIM(COALESCE(r.estado, ''))) IN ('pending', 'confirmed')
        AND r.checked_out_at IS NULL
        AND r.no_show_at IS NULL
        AND v_eval_start < rl.end_at
        AND v_eval_end > rl.start_at
      ORDER BY rl.start_at ASC
      LIMIT 1
    ) active_rl ON TRUE
    ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC
  )
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'assigned')::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'available')::INT,
    COUNT(*) FILTER (WHERE ls.physical_status = 'maintenance')::INT,
    COUNT(*) FILTER (WHERE ls.physical_status = 'out_of_service')::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', ls.id,
          'code', ls.code,
          'row_number', ls.row_number,
          'column_number', ls.column_number,
          'physical_status', ls.physical_status,
          'effective_status', ls.effective_status,
          'location', ls.location,
          'total_assignments_count', ls.total_assignments_count,
          'active_assignment', ls.active_assignment
        )
        ORDER BY ls.row_number ASC, ls.column_number ASC, ls.code ASC
      ),
      '[]'::jsonb
    )
  INTO
    v_total,
    v_assigned_now,
    v_available,
    v_maintenance,
    v_out_of_service,
    v_lockers_json
  FROM locker_stats ls;

  RETURN jsonb_build_object(
    'summary', jsonb_build_object(
      'total', v_total,
      'assigned_now', v_assigned_now,
      'available', v_available,
      'maintenance', v_maintenance,
      'out_of_service', v_out_of_service,
      'operational', GREATEST(0, v_total - v_maintenance - v_out_of_service)
    ),
    'lockers', v_lockers_json,
    'evaluated_start_at', v_eval_start,
    'evaluated_end_at', v_eval_end
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_lockers_overview(DATE, TIME, TIME) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_lockers_overview(DATE, TIME, TIME) TO authenticated;

-- 7.3 Enriquecer validate_reservation_access_code (HU020/HU021/HU022) con cantidad_estudiantes y locker_codes
CREATE OR REPLACE FUNCTION public.validate_reservation_access_code(
  p_code TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_code       TEXT;
  v_local_now        TIMESTAMP;
  v_today_sv         DATE;
  v_time_sv          TIME;
  v_rec              RECORD;
  v_estado           TEXT;
  v_estudiante       TEXT;
  v_carnet           TEXT;
  v_cubiculo         TEXT;
  v_ubicacion        TEXT;
  v_hora_inicio_str  TEXT;
  v_hora_fin_str     TEXT;
  v_fecha_ddmmyyyy   TEXT;
  v_access_status    TEXT;
  v_attendance_status TEXT;
  v_is_valid         BOOLEAN := false;
  v_message          TEXT;
  v_locker_codes     JSONB := '[]'::jsonb;
  v_reservation_json JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: solo un administrador autorizado puede validar códigos de reserva.'
      USING ERRCODE = '42501';
  END IF;

  v_clean_code := UPPER(TRIM(COALESCE(p_code, '')));

  IF v_clean_code = '' OR v_clean_code !~ '^CBK-[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$' THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'invalid_format',
      'attendance_status', 'not_checked_in',
      'message', 'El formato del código no es válido.',
      'reservation', NULL
    );
  END IF;

  SELECT
    r.id AS reserva_id,
    r.codigo_validacion,
    r.estado,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    r.cantidad_estudiantes,
    r.checked_in_at,
    r.checked_out_at,
    r.no_show_at,
    p.nombre AS prof_nombre,
    p.nombres AS prof_nombres,
    p.apellidos AS prof_apellidos,
    to_jsonb(p) ->> 'carnet' AS prof_carnet,
    p.codigo AS prof_codigo,
    c.nombre AS cub_nombre,
    c.codigo AS cub_codigo,
    c.ubicacion AS cub_ubicacion,
    b.nombre AS building_nombre,
    f.nombre AS floor_nombre,
    f.numero AS floor_numero
  INTO v_rec
  FROM public.reservas r
  LEFT JOIN public.profiles p ON p.id = r.user_id
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.codigo_validacion = v_clean_code
  LIMIT 1;

  IF NOT FOUND OR v_rec.reserva_id IS NULL THEN
    RETURN jsonb_build_object(
      'found', false,
      'is_valid_for_access', false,
      'access_status', 'not_found',
      'attendance_status', 'not_checked_in',
      'message', 'Código de validación no encontrado.',
      'reservation', NULL
    );
  END IF;

  SELECT COALESCE(
    jsonb_agg(l.code ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC),
    '[]'::jsonb
  )
  INTO v_locker_codes
  FROM public.reservation_lockers rl
  JOIN public.lockers l ON l.id = rl.locker_id
  WHERE rl.reserva_id = v_rec.reserva_id
    AND (rl.released_at IS NULL OR LOWER(TRIM(COALESCE(v_rec.estado, ''))) IN ('cancelled', 'completed') OR v_rec.checked_out_at IS NOT NULL);

  v_estado := LOWER(TRIM(COALESCE(v_rec.estado, 'pending')));

  IF v_rec.no_show_at IS NOT NULL THEN
    v_attendance_status := 'no_show';
  ELSIF v_rec.checked_out_at IS NOT NULL THEN
    v_attendance_status := 'checked_out';
  ELSIF v_rec.checked_in_at IS NOT NULL THEN
    v_attendance_status := 'checked_in';
  ELSE
    v_attendance_status := 'not_checked_in';
  END IF;

  v_estudiante := TRIM(COALESCE(v_rec.prof_nombres, '') || ' ' || COALESCE(v_rec.prof_apellidos, ''));
  IF v_estudiante = '' THEN
    v_estudiante := COALESCE(NULLIF(TRIM(v_rec.prof_nombre), ''), 'Estudiante Universitario');
  END IF;

  v_carnet := COALESCE(
    NULLIF(TRIM(v_rec.prof_carnet), ''),
    NULLIF(TRIM(v_rec.prof_codigo), ''),
    'No registrado'
  );

  IF v_rec.cub_nombre IS NOT NULL AND TRIM(v_rec.cub_nombre) <> '' THEN
    IF v_rec.cub_codigo IS NOT NULL AND TRIM(v_rec.cub_codigo) <> '' AND POSITION(TRIM(v_rec.cub_codigo) IN TRIM(v_rec.cub_nombre)) = 0 THEN
      v_cubiculo := TRIM(v_rec.cub_nombre) || ' (' || TRIM(v_rec.cub_codigo) || ')';
    ELSE
      v_cubiculo := TRIM(v_rec.cub_nombre);
    END IF;
  ELSE
    v_cubiculo := COALESCE(NULLIF(TRIM(v_rec.cub_codigo), ''), 'Cubículo');
  END IF;

  v_ubicacion := COALESCE(
    NULLIF(
      CONCAT_WS(
        ' - ',
        NULLIF(TRIM(v_rec.building_nombre), ''),
        COALESCE(
          NULLIF(TRIM(v_rec.floor_nombre), ''),
          CASE WHEN v_rec.floor_numero IS NOT NULL THEN 'Nivel ' || v_rec.floor_numero::TEXT ELSE NULL END
        ),
        NULLIF(TRIM(v_rec.cub_ubicacion), '')
      ),
      ''
    ),
    'Biblioteca Central'
  );

  v_hora_inicio_str := SUBSTRING(v_rec.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin_str := SUBSTRING(v_rec.hora_fin::TEXT FROM 1 FOR 5);
  v_fecha_ddmmyyyy := TO_CHAR(v_rec.fecha, 'DD/MM/YYYY');

  v_local_now := (NOW() AT TIME ZONE 'America/El_Salvador');
  v_today_sv := v_local_now::DATE;
  v_time_sv := v_local_now::TIME;

  IF v_rec.no_show_at IS NOT NULL THEN
    v_access_status := 'no_show';
    v_is_valid := false;
    v_message := 'Reserva finalizada sin asistencia.';
  ELSIF v_estado = 'cancelled' THEN
    v_access_status := 'cancelled';
    v_is_valid := false;
    v_message := 'Esta reserva fue cancelada y ya no autoriza acceso al cubículo.';
  ELSIF v_estado = 'completed' THEN
    v_access_status := 'completed';
    v_is_valid := false;
    v_message := 'Esta reserva ya fue completada.';
  ELSIF v_estado <> 'confirmed' THEN
    v_access_status := 'pending';
    v_is_valid := false;
    v_message := 'La reserva aún no ha sido confirmada.';
  ELSIF v_rec.fecha > v_today_sv THEN
    v_access_status := 'future_date';
    v_is_valid := false;
    v_message := 'La reserva está confirmada para el ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual). Acceso todavía no autorizado.';
  ELSIF v_rec.fecha < v_today_sv THEN
    v_access_status := 'past_date';
    v_is_valid := false;
    v_message := 'La reserva corresponde al ' || v_fecha_ddmmyyyy || ' (no corresponde al día actual) y su horario ya finalizó.';
  ELSIF v_time_sv < v_rec.hora_inicio THEN
    v_access_status := 'too_early';
    v_is_valid := false;
    v_message := 'Reserva válida, pero todavía no se encuentra dentro del horario autorizado. Acceso todavía no autorizado.';
  ELSIF v_time_sv >= v_rec.hora_fin THEN
    v_access_status := 'expired';
    v_is_valid := false;
    v_message := 'La reserva existe, pero su horario ya finalizó.';
  ELSE
    v_access_status := 'valid_now';
    v_is_valid := true;
    v_message := 'RESERVA VÁLIDA. Acceso autorizado.';
  END IF;

  v_reservation_json := jsonb_build_object(
    'reserva_id', v_rec.reserva_id,
    'codigo_validacion', v_rec.codigo_validacion,
    'estado', v_estado,
    'fecha', v_rec.fecha::TEXT,
    'hora_inicio', v_hora_inicio_str,
    'hora_fin', v_hora_fin_str,
    'cantidad_estudiantes', v_rec.cantidad_estudiantes,
    'locker_codes', v_locker_codes,
    'estudiante', v_estudiante,
    'carnet', v_carnet,
    'cubiculo', v_cubiculo,
    'ubicacion', v_ubicacion,
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_rec.checked_out_at,
    'no_show_at', v_rec.no_show_at,
    'attendance_status', v_attendance_status
  );

  RETURN jsonb_build_object(
    'found', true,
    'is_valid_for_access', v_is_valid,
    'access_status', v_access_status,
    'attendance_status', v_attendance_status,
    'checked_in_at', v_rec.checked_in_at,
    'checked_out_at', v_rec.checked_out_at,
    'no_show_at', v_rec.no_show_at,
    'message', v_message,
    'evaluated_date_sv', v_today_sv::TEXT,
    'evaluated_time_sv', SUBSTRING(v_time_sv::TEXT FROM 1 FOR 5),
    'reservation', v_reservation_json
  );
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
