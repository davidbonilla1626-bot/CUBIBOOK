-- =============================================================================
-- CUBIBOOK - HU045: MANTENIMIENTO, ESTADO OPERATIVO Y REASIGNACIÓN DE CASILLEROS
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu044_reservation_lockers.sql
--   (incluyendo HU038, HU041, HU043 y HU044).
-- Propósito:
--   1. Permitir exclusivamente a ADMINISTRADORES gestionar el estado operativo físico
--      de los 30 casilleros (C01..C30) manteniendo en public.lockers.status únicamente:
--      - 'available'
--      - 'maintenance'
--      - 'out_of_service'
--      (Sin agregar 'assigned' ni 'occupied' como estados físicos persistentes).
--   2. Crear la tabla histórica inmutable ante borrado public.locker_maintenance
--      con catálogo controlado de tipos ('damaged_lock', 'preventive',
--      'physical_damage', 'operational', 'other') y prohibición estricta de DELETE físico.
--   3. Proveer RPCs administrativas seguras (SECURITY DEFINER, SET search_path = ''):
--      - public.admin_start_locker_maintenance(...)
--      - public.admin_mark_locker_out_of_service(...)
--      - public.admin_reactivate_locker(...)
--      - public.get_admin_locker_maintenance_history(...)
--      y enriquecer public.get_admin_lockers_overview(...) con mantenimiento activo
--      y reservas futuras asociadas.
--   4. Implementar reasignación transaccional segura de reservas futuras afectadas
--      mediante public.reassign_reservation_locker_internal(...):
--      - Serializa con pg_advisory_xact_lock(hashtext('cubibook_lockers_pool')) (HU044).
--      - NUNCA libera la asignación actual antes de confirmar y bloquear un reemplazo
--        operativo ('available') sin solapamiento [start_at, end_at).
--      - Si no existe reemplazo disponible, NO cancela la reserva ni reduce la cantidad
--        de casilleros: genera alerta administrativa en public.notificaciones (HU038)
--        y auditoría en public.activity_logs (HU043).
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1. REAFIRMAR ESTADOS FÍSICOS EXCLUSIVOS EN public.lockers Y PROTECCIÓN DE CATÁLOGO
-- =============================================================================
ALTER TABLE public.lockers DROP CONSTRAINT IF EXISTS lockers_status_check;
ALTER TABLE public.lockers
  ADD CONSTRAINT lockers_status_check
  CHECK (status IN ('available', 'maintenance', 'out_of_service'));

CREATE OR REPLACE FUNCTION public.protect_lockers_catalog_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'lockers_delete_forbidden: No se permite eliminar casilleros del inventario físico permanente (C01..C30).'
      USING ERRCODE = '42501',
            DETAIL = 'lockers_delete_forbidden';
  END IF;

  IF current_setting('cubibook.locker_admin_rpc_active', true) = 'true' THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'lockers_direct_mutation_forbidden: El estado operativo de los casilleros solo puede administrarse mediante las funciones oficiales de administración.'
    USING ERRCODE = '42501',
          DETAIL = 'lockers_direct_mutation_forbidden';
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_lockers_catalog_mutation ON public.lockers;
CREATE TRIGGER tr_protect_lockers_catalog_mutation
  BEFORE INSERT OR UPDATE OR DELETE ON public.lockers
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_lockers_catalog_mutation();

-- =============================================================================
-- 2. TABLA DE HISTORIAL OPERATIVO: public.locker_maintenance (SIN DELETE FÍSICO)
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.locker_maintenance (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  locker_id UUID NOT NULL REFERENCES public.lockers(id) ON DELETE RESTRICT,
  action_category TEXT NOT NULL DEFAULT 'maintenance',
  maintenance_type TEXT NOT NULL,
  reason TEXT NOT NULL,
  notes TEXT NULL,
  resolution_notes TEXT NULL,
  start_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expected_end_at TIMESTAMPTZ NULL,
  completed_at TIMESTAMPTZ NULL,
  created_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  completed_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT locker_maintenance_category_check
    CHECK (action_category IN ('maintenance', 'out_of_service')),
  CONSTRAINT locker_maintenance_type_check
    CHECK (maintenance_type IN ('damaged_lock', 'preventive', 'physical_damage', 'operational', 'other')),
  CONSTRAINT locker_maintenance_reason_not_empty_check
    CHECK (LENGTH(TRIM(COALESCE(reason, ''))) > 0),
  CONSTRAINT locker_maintenance_expected_end_check
    CHECK (expected_end_at IS NULL OR expected_end_at > start_at)
);

-- Permitir cerrar/cancelar mantenimientos programados futuros antes de su start_at si aplica
ALTER TABLE public.locker_maintenance
  DROP CONSTRAINT IF EXISTS locker_maintenance_completed_after_start_check;

DROP INDEX IF EXISTS public.uidx_locker_maintenance_one_open_per_locker;

CREATE INDEX IF NOT EXISTS idx_locker_maintenance_open_window
  ON public.locker_maintenance (locker_id, start_at, expected_end_at)
  WHERE (completed_at IS NULL);

CREATE INDEX IF NOT EXISTS idx_locker_maintenance_locker_history
  ON public.locker_maintenance (locker_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_locker_maintenance_active
  ON public.locker_maintenance (completed_at, start_at DESC);

-- RLS estricta usando la función canónica public.is_admin(): estudiantes NO administran ni consultan historial operativo de casilleros
ALTER TABLE public.locker_maintenance ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.locker_maintenance FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.locker_maintenance TO authenticated;

DROP POLICY IF EXISTS "locker_maintenance_select_admin" ON public.locker_maintenance;
CREATE POLICY "locker_maintenance_select_admin"
  ON public.locker_maintenance
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- Prohibir siempre DELETE físico y bloquear INSERT/UPDATE directos fuera de RPCs administrativas
CREATE OR REPLACE FUNCTION public.protect_locker_maintenance_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'locker_maintenance_delete_forbidden: Operación no permitida. El historial de mantenimiento de casilleros no puede eliminarse físicamente.'
      USING ERRCODE = '42501',
            DETAIL = 'locker_maintenance_delete_forbidden';
  END IF;

  IF current_setting('cubibook.locker_admin_rpc_active', true) = 'true'
     AND TG_OP IN ('INSERT', 'UPDATE') THEN
    RETURN NEW;
  END IF;

  -- Permitir únicamente ON DELETE SET NULL automático en created_by / completed_by si se elimina auth.users
  IF TG_OP = 'UPDATE'
     AND NEW.id IS NOT DISTINCT FROM OLD.id
     AND NEW.locker_id IS NOT DISTINCT FROM OLD.locker_id
     AND NEW.action_category IS NOT DISTINCT FROM OLD.action_category
     AND NEW.maintenance_type IS NOT DISTINCT FROM OLD.maintenance_type
     AND NEW.reason IS NOT DISTINCT FROM OLD.reason
     AND NEW.notes IS NOT DISTINCT FROM OLD.notes
     AND NEW.resolution_notes IS NOT DISTINCT FROM OLD.resolution_notes
     AND NEW.start_at IS NOT DISTINCT FROM OLD.start_at
     AND NEW.expected_end_at IS NOT DISTINCT FROM OLD.expected_end_at
     AND NEW.completed_at IS NOT DISTINCT FROM OLD.completed_at
     AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
     AND (
       (OLD.created_by IS NOT NULL AND NEW.created_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.created_by))
       OR (OLD.completed_by IS NOT NULL AND NEW.completed_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.completed_by))
     ) THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'locker_maintenance_direct_mutation_forbidden: Operación no permitida. Usa las funciones administrativas oficiales para gestionar el mantenimiento de casilleros.'
    USING ERRCODE = '42501',
          DETAIL = 'locker_maintenance_direct_mutation_forbidden';
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_locker_maintenance_mutation ON public.locker_maintenance;
CREATE TRIGGER tr_protect_locker_maintenance_mutation
  BEFORE INSERT OR UPDATE OR DELETE ON public.locker_maintenance
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_locker_maintenance_mutation();

-- Etiquetas amigables en español para tipos de mantenimiento (HU045.5)
CREATE OR REPLACE FUNCTION public.format_locker_maintenance_type_es(p_type TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_type, '')))
    WHEN 'damaged_lock' THEN 'Cerradura dañada'
    WHEN 'preventive' THEN 'Mantenimiento preventivo'
    WHEN 'physical_damage' THEN 'Daño físico'
    WHEN 'operational' THEN 'Problema operativo'
    WHEN 'other' THEN 'Otro'
    ELSE 'Mantenimiento operativo'
  END;
$$;

-- =============================================================================
-- 3. INTEGRACIÓN CON NOTIFICACIONES ADMINISTRATIVAS HU038 (public.notificaciones)
-- =============================================================================
ALTER TABLE public.notificaciones DROP CONSTRAINT IF EXISTS notificaciones_tipo_check;
ALTER TABLE public.notificaciones DROP CONSTRAINT IF EXISTS notificaciones_tipo_valido;

ALTER TABLE public.notificaciones
  ADD CONSTRAINT notificaciones_tipo_check
  CHECK (
    tipo IN (
      'reservation_created',
      'reservation_confirmed',
      'reservation_cancelled',
      'reservation_reminder',
      'waitlist_available',
      'waitlist_expired',
      'admin_reservation_created',
      'admin_reservation_cancelled',
      'admin_no_show',
      'admin_restriction_created',
      'admin_incident_created',
      'incident_resolved',
      'sanction_created',
      'sanction_revoked',
      'admin_locker_maintenance_conflict',
      'admin_locker_capacity_shortage',
      'admin_locker_reassigned',
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

CREATE OR REPLACE FUNCTION public.notify_admins_locker_event(
  p_tipo       TEXT,
  p_titulo     TEXT,
  p_mensaje    TEXT,
  p_reserva_id UUID DEFAULT NULL
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_rec      RECORD;
  v_inserted_count INT := 0;
BEGIN
  IF p_tipo NOT IN (
    'admin_locker_maintenance_conflict',
    'admin_locker_capacity_shortage',
    'admin_locker_reassigned'
  ) THEN
    RETURN 0;
  END IF;

  FOR v_admin_rec IN
    SELECT DISTINCT ur.user_id
    FROM public.user_roles ur
    WHERE ur.user_id IS NOT NULL
      AND (
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('admin', 'administrador')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('admin', 'administrador')
      )
  LOOP
    INSERT INTO public.notificaciones (
      user_id,
      reserva_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_admin_rec.user_id,
      p_reserva_id,
      p_tipo,
      p_titulo,
      p_mensaje,
      false
    );

    v_inserted_count := v_inserted_count + 1;
  END LOOP;

  RETURN v_inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_admins_locker_event(TEXT, TEXT, TEXT, UUID)
  FROM PUBLIC, anon, authenticated;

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
    'SYSTEM_REASSIGNED_RESERVATION_LOCKER',
    'SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE',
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
    -- Casilleros vinculados y mantenimiento de casilleros (HU044 + HU045)
    WHEN 'SYSTEM_ASSIGNED_RESERVATION_LOCKERS' THEN 'Asignación automática de casilleros'
    WHEN 'SYSTEM_RELEASED_RESERVATION_LOCKERS' THEN 'Liberación automática de casilleros'
    WHEN 'ADMIN_STARTED_LOCKER_MAINTENANCE' THEN 'Mantenimiento de casillero iniciado'
    WHEN 'ADMIN_COMPLETED_LOCKER_MAINTENANCE' THEN 'Mantenimiento de casillero finalizado'
    WHEN 'ADMIN_MARKED_LOCKER_OUT_OF_SERVICE' THEN 'Casillero marcado fuera de servicio'
    WHEN 'ADMIN_REACTIVATED_LOCKER' THEN 'Casillero reactivado'
    WHEN 'SYSTEM_REASSIGNED_RESERVATION_LOCKER' THEN 'Reasignación automática de casillero'
    WHEN 'SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE' THEN 'Alerta por déficit de casilleros operativos'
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
    WHEN 'locker_maintenance' THEN 'locker_maintenance'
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
    WHEN 'locker_maintenance' THEN 'Mantenimiento de casilleros'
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
-- 5. DISPONIBILIDAD POR INTERVALO DE MANTENIMIENTO Y MOTOR DE REASIGNACIÓN SEGURA
--    - Separa estado físico global ('available' | 'maintenance' | 'out_of_service')
--      de bloqueo temporal por mantenimiento programado en public.locker_maintenance.
--    - Solapamiento estricto [start, end):
--        reservation_start < COALESCE(expected_end_at, 'infinity')
--        AND reservation_end > start_at
--    - Jamás libera la asignación actual antes de confirmar y bloquear (FOR UPDATE)
--      un casillero de reemplazo operativo libre en [start_at, end_at).
-- =============================================================================
CREATE OR REPLACE FUNCTION public.is_locker_unavailable_for_interval(
  p_locker_id     UUID,
  p_locker_status TEXT,
  p_start_at      TIMESTAMPTZ,
  p_end_at        TIMESTAMPTZ
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT
    CASE
      -- Indisponibilidad global indefinida hasta reactivación administrativa
      WHEN LOWER(TRIM(COALESCE(p_locker_status, 'available'))) = 'out_of_service' THEN TRUE
      -- Registros operativos abiertos en public.locker_maintenance (out_of_service o mantenimiento superpuesto [start, end))
      WHEN EXISTS (
        SELECT 1
        FROM public.locker_maintenance lm
        WHERE lm.locker_id = p_locker_id
          AND lm.completed_at IS NULL
          AND (
            lm.action_category = 'out_of_service'
            OR (
              p_start_at < COALESCE(lm.expected_end_at, 'infinity'::timestamptz)
              AND p_end_at > lm.start_at
            )
          )
      ) THEN TRUE
      -- Compatibilidad con casilleros marcados globalmente en 'maintenance' sin registro abierto en locker_maintenance
      WHEN LOWER(TRIM(COALESCE(p_locker_status, 'available'))) = 'maintenance'
        AND NOT EXISTS (
          SELECT 1
          FROM public.locker_maintenance lm_open
          WHERE lm_open.locker_id = p_locker_id
            AND lm_open.completed_at IS NULL
        ) THEN TRUE
      ELSE FALSE
    END;
$$;

REVOKE ALL ON FUNCTION public.is_locker_unavailable_for_interval(UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_locker_unavailable_for_interval(UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ)
  TO authenticated;

-- Actualizar conteo agregado de casilleros disponibles (HU044 + HU045) respetando mantenimientos por intervalo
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
    COUNT(*) FILTER (
      WHERE LOWER(TRIM(l.status)) <> 'out_of_service'
        AND public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
    )::INT,
    COUNT(*) FILTER (
      WHERE LOWER(TRIM(l.status)) = 'out_of_service'
    )::INT,
    COUNT(*) FILTER (
      WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
    )::INT,
    COUNT(*) FILTER (
      WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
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

-- Actualizar asignación interna HU044 para respetar también mantenimientos programados por intervalo [start_at, expected_end_at)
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

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  v_start_at := ((p_fecha + p_hora_inicio) AT TIME ZONE 'America/El_Salvador');
  v_end_at   := ((p_fecha + p_hora_fin) AT TIME ZONE 'America/El_Salvador');

  SELECT COUNT(*)::INT
  INTO v_avail_total
  FROM public.lockers l
  WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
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

  WITH selected AS (
    SELECT l.id, l.code
    FROM public.lockers l
    WHERE NOT public.is_locker_unavailable_for_interval(l.id, l.status, v_start_at, v_end_at)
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

-- Reasignación interna segura validando solapamiento real con el periodo de mantenimiento
DROP FUNCTION IF EXISTS public.reassign_reservation_locker_internal(UUID, TEXT);

CREATE OR REPLACE FUNCTION public.reassign_reservation_locker_internal(
  p_reservation_locker_id UUID,
  p_reason                TEXT DEFAULT 'maintenance',
  p_window_start          TIMESTAMPTZ DEFAULT NULL,
  p_window_end            TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_rl                  RECORD;
  v_replacement         RECORD;
  v_clean_reason        TEXT := LOWER(TRIM(COALESCE(p_reason, 'maintenance')));
  v_operational_total   INT := 0;
  v_hora_inicio_str     TEXT;
  v_hora_fin_str        TEXT;
  v_fecha_str           TEXT;
  v_cub_label           TEXT;
  v_new_rl_id           UUID;
BEGIN
  IF p_reservation_locker_id IS NULL THEN
    RETURN jsonb_build_object('reassigned', false, 'shortage', false, 'reason', 'missing_id');
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  SELECT
    rl.id,
    rl.reserva_id,
    rl.locker_id,
    rl.user_id,
    rl.start_at,
    rl.end_at,
    rl.released_at,
    l.code AS old_locker_code,
    l.status AS old_locker_status,
    r.fecha,
    r.hora_inicio,
    r.hora_fin,
    r.cantidad_estudiantes,
    r.estado AS reserva_estado,
    COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo') AS cubiculo_codigo
  INTO v_rl
  FROM public.reservation_lockers rl
  JOIN public.lockers l ON l.id = rl.locker_id
  JOIN public.reservas r ON r.id = rl.reserva_id
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  WHERE rl.id = p_reservation_locker_id
  FOR UPDATE OF rl;

  IF NOT FOUND OR v_rl.id IS NULL OR v_rl.released_at IS NOT NULL OR v_rl.end_at <= NOW() THEN
    RETURN jsonb_build_object('reassigned', false, 'shortage', false, 'reason', 'already_released_or_not_future');
  END IF;

  -- Si el motivo es mantenimiento, verificar explícitamente solapamiento real [start, end)
  -- No reasignar reservas anteriores, posteriores o contiguas al intervalo de mantenimiento
  IF v_clean_reason <> 'out_of_service' THEN
    IF p_window_start IS NOT NULL THEN
      IF NOT (
        v_rl.start_at < COALESCE(p_window_end, 'infinity'::timestamptz)
        AND v_rl.end_at > p_window_start
      ) THEN
        RETURN jsonb_build_object('reassigned', false, 'shortage', false, 'reason', 'no_maintenance_overlap');
      END IF;
    ELSIF NOT public.is_locker_unavailable_for_interval(
      v_rl.locker_id,
      v_rl.old_locker_status,
      v_rl.start_at,
      v_rl.end_at
    ) THEN
      RETURN jsonb_build_object('reassigned', false, 'shortage', false, 'reason', 'no_maintenance_overlap');
    END IF;
  END IF;

  v_fecha_str := TO_CHAR(v_rl.fecha, 'DD/MM/YYYY');
  v_hora_inicio_str := SUBSTRING(v_rl.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin_str := SUBSTRING(v_rl.hora_fin::TEXT FROM 1 FOR 5);
  v_cub_label := v_rl.cubiculo_codigo;

  -- PASO 1 (HU045): Buscar y bloquear PRIMERO un casillero alternativo operativo en [v_rl.start_at, v_rl.end_at)
  SELECT
    l_cand.id,
    l_cand.code
  INTO v_replacement
  FROM public.lockers l_cand
  WHERE l_cand.id <> v_rl.locker_id
    AND NOT public.is_locker_unavailable_for_interval(l_cand.id, l_cand.status, v_rl.start_at, v_rl.end_at)
    AND NOT EXISTS (
      SELECT 1
      FROM public.reservation_lockers rl_conf
      WHERE rl_conf.locker_id = l_cand.id
        AND rl_conf.released_at IS NULL
        AND v_rl.start_at < rl_conf.end_at
        AND v_rl.end_at > rl_conf.start_at
    )
  ORDER BY l_cand.row_number ASC, l_cand.column_number ASC, l_cand.code ASC
  LIMIT 1
  FOR UPDATE;

  -- PASO 2A: Existe reemplazo válido -> sustituir atómicamente conservando N = cantidad_estudiantes
  IF FOUND AND v_replacement.id IS NOT NULL THEN
    PERFORM set_config('cubibook.locker_engine_active', 'true', true);

    UPDATE public.reservation_lockers
    SET released_at = NOW()
    WHERE id = v_rl.id
      AND released_at IS NULL;

    INSERT INTO public.reservation_lockers (
      reserva_id,
      locker_id,
      user_id,
      start_at,
      end_at,
      created_at,
      released_at
    )
    VALUES (
      v_rl.reserva_id,
      v_replacement.id,
      v_rl.user_id,
      v_rl.start_at,
      v_rl.end_at,
      NOW(),
      NULL
    )
    RETURNING id INTO v_new_rl_id;

    PERFORM set_config('cubibook.locker_engine_active', 'false', true);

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
      'SYSTEM_REASSIGNED_RESERVATION_LOCKER',
      'reservation_lockers',
      v_rl.reserva_id::TEXT,
      jsonb_build_object(
        'description', FORMAT(
          'Se reasignó automáticamente el casillero %s -> %s para la reserva del cubículo %s (%s %s-%s).',
          v_rl.old_locker_code,
          v_replacement.code,
          v_cub_label,
          v_fecha_str,
          v_hora_inicio_str,
          v_hora_fin_str
        ),
        'reservation_id', v_rl.reserva_id,
        'reserva_id', v_rl.reserva_id,
        'user_id', v_rl.user_id,
        'target_user_id', v_rl.user_id,
        'student_count', v_rl.cantidad_estudiantes,
        'old_locker_code', v_rl.old_locker_code,
        'new_locker_code', v_replacement.code,
        'start_at', v_rl.start_at,
        'end_at', v_rl.end_at,
        'reason', v_clean_reason,
        'old_value', jsonb_build_object('locker_code', v_rl.old_locker_code),
        'new_value', jsonb_build_object('locker_code', v_replacement.code)
      )
    );

    PERFORM public.notify_admins_locker_event(
      'admin_locker_reassigned',
      'Casillero reasignado automáticamente (' || v_rl.old_locker_code || ' → ' || v_replacement.code || ')',
      'La reserva del ' || v_cub_label || ' (' || v_fecha_str || ' de ' || v_hora_inicio_str || ' a ' || v_hora_fin_str ||
      ', ' || v_rl.cantidad_estudiantes || ' estudiante(s)) fue reasignada automáticamente de ' ||
      v_rl.old_locker_code || ' a ' || v_replacement.code || '.',
      v_rl.reserva_id
    );

    RETURN jsonb_build_object(
      'reassigned', true,
      'shortage', false,
      'reservation_id', v_rl.reserva_id,
      'cubiculo_codigo', v_cub_label,
      'fecha', v_rl.fecha,
      'hora_inicio', v_hora_inicio_str,
      'hora_fin', v_hora_fin_str,
      'student_count', v_rl.cantidad_estudiantes,
      'old_locker_code', v_rl.old_locker_code,
      'new_locker_code', v_replacement.code,
      'new_reservation_locker_id', v_new_rl_id
    );
  END IF;

  -- PASO 2B: NO existe reemplazo disponible en ese horario -> NO cancelar reserva ni liberar casilleros
  SELECT COUNT(*)::INT
  INTO v_operational_total
  FROM public.lockers l_op
  WHERE l_op.id <> v_rl.locker_id
    AND NOT public.is_locker_unavailable_for_interval(l_op.id, l_op.status, v_rl.start_at, v_rl.end_at);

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
    'SYSTEM_DETECTED_LOCKER_CAPACITY_SHORTAGE',
    'reservation_lockers',
    v_rl.reserva_id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'ATENCIÓN ADMINISTRATIVA REQUERIDA: Sin casillero de reemplazo para %s en reserva del cubículo %s (%s %s-%s). Estudiantes: %s | Casilleros requeridos: %s | Casilleros operativos: %s.',
        v_rl.old_locker_code,
        v_cub_label,
        v_fecha_str,
        v_hora_inicio_str,
        v_hora_fin_str,
        v_rl.cantidad_estudiantes,
        v_rl.cantidad_estudiantes,
        v_operational_total
      ),
      'reservation_id', v_rl.reserva_id,
      'reserva_id', v_rl.reserva_id,
      'user_id', v_rl.user_id,
      'target_user_id', v_rl.user_id,
      'locker_code', v_rl.old_locker_code,
      'student_count', v_rl.cantidad_estudiantes,
      'required_lockers', v_rl.cantidad_estudiantes,
      'operational_lockers', v_operational_total,
      'status', 'ATENCIÓN ADMINISTRATIVA REQUERIDA',
      'start_at', v_rl.start_at,
      'end_at', v_rl.end_at
    )
  );

  PERFORM public.notify_admins_locker_event(
    'admin_locker_maintenance_conflict',
    'Conflicto de mantenimiento en casillero ' || v_rl.old_locker_code,
    'Reserva afectada (' || v_cub_label || ', ' || v_fecha_str || ' ' || v_hora_inicio_str || '-' || v_hora_fin_str ||
    '). Estudiantes: ' || v_rl.cantidad_estudiantes || ' | Casilleros requeridos: ' || v_rl.cantidad_estudiantes ||
    ' | Casilleros operativos: ' || v_operational_total || ' | Estado: ATENCIÓN ADMINISTRATIVA REQUERIDA.',
    v_rl.reserva_id
  );

  PERFORM public.notify_admins_locker_event(
    'admin_locker_capacity_shortage',
    'ATENCIÓN ADMINISTRATIVA REQUERIDA: Déficit de casilleros',
    'No hay casilleros alternativos libres para sustituir ' || v_rl.old_locker_code ||
    ' el ' || v_fecha_str || ' de ' || v_hora_inicio_str || ' a ' || v_hora_fin_str ||
    ' (Estudiantes: ' || v_rl.cantidad_estudiantes || ', Casilleros requeridos: ' || v_rl.cantidad_estudiantes ||
    ', Casilleros operativos: ' || v_operational_total || '). La reserva NO fue cancelada.',
    v_rl.reserva_id
  );

  RETURN jsonb_build_object(
    'reassigned', false,
    'shortage', true,
    'reservation_id', v_rl.reserva_id,
    'cubiculo_codigo', v_cub_label,
    'fecha', v_rl.fecha,
    'hora_inicio', v_hora_inicio_str,
    'hora_fin', v_hora_fin_str,
    'locker_code', v_rl.old_locker_code,
    'student_count', v_rl.cantidad_estudiantes,
    'required_lockers', v_rl.cantidad_estudiantes,
    'operational_lockers', v_operational_total,
    'alert_status', 'ATENCIÓN ADMINISTRATIVA REQUERIDA'
  );
END;
$$;

REVOKE ALL ON FUNCTION public.reassign_reservation_locker_internal(UUID, TEXT, TIMESTAMPTZ, TIMESTAMPTZ)
  FROM PUBLIC, anon, authenticated;

-- =============================================================================
-- 6. RPC ADMINISTRATIVA: public.admin_start_locker_maintenance (HU045.6)
--    - Si start_at > NOW(), NO cambia public.lockers.status a 'maintenance'
--      para no bloquear globalmente el casillero antes de tiempo.
--    - Evalúa y reasigna ÚNICAMENTE reservas cuyo intervalo [start_at, end_at)
--      se solape con [v_start_at, COALESCE(p_expected_end_at, 'infinity')).
-- =============================================================================
CREATE OR REPLACE FUNCTION public.admin_start_locker_maintenance(
  p_locker_id        UUID,
  p_maintenance_type TEXT,
  p_reason           TEXT,
  p_notes            TEXT DEFAULT NULL,
  p_start_at         TIMESTAMPTZ DEFAULT NULL,
  p_expected_end_at  TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id       UUID := auth.uid();
  v_now            TIMESTAMPTZ := NOW();
  v_locker         RECORD;
  v_clean_type     TEXT := LOWER(TRIM(COALESCE(p_maintenance_type, '')));
  v_clean_reason   TEXT := TRIM(COALESCE(p_reason, ''));
  v_clean_notes    TEXT := NULLIF(TRIM(COALESCE(p_notes, '')), '');
  v_start_at       TIMESTAMPTZ := COALESCE(p_start_at, v_now);
  v_is_immediate   BOOLEAN;
  v_old_status     TEXT;
  v_new_status     TEXT;
  v_maint_id       UUID;
  v_affected_rl    RECORD;
  v_reassign_res   JSONB;
  v_reassignments  JSONB := '[]'::jsonb;
  v_shortages      JSONB := '[]'::jsonb;
  v_affected_count INT := 0;
BEGIN
  IF v_admin_id IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'locker_admin_forbidden: Acceso denegado. Solo un administrador puede iniciar mantenimiento en casilleros.'
      USING ERRCODE = '42501',
            DETAIL = 'locker_admin_forbidden';
  END IF;

  IF p_locker_id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: Debes indicar un casillero válido.'
      USING ERRCODE = '22023',
            DETAIL = 'locker_not_found';
  END IF;

  IF v_clean_type NOT IN ('damaged_lock', 'preventive', 'physical_damage', 'operational', 'other') THEN
    RAISE EXCEPTION 'invalid_maintenance_type: El tipo de mantenimiento seleccionado (%) no es válido.', p_maintenance_type
      USING ERRCODE = '23514',
            DETAIL = 'invalid_maintenance_type';
  END IF;

  IF v_clean_reason = '' THEN
    RAISE EXCEPTION 'maintenance_reason_required: Debes ingresar el motivo del mantenimiento.'
      USING ERRCODE = '23514',
            DETAIL = 'maintenance_reason_required';
  END IF;

  IF v_clean_type = 'other' AND v_clean_notes IS NULL AND LENGTH(v_clean_reason) < 5 THEN
    RAISE EXCEPTION 'maintenance_other_description_required: Cuando seleccionas "Otro", debes proporcionar una descripción detallada.'
      USING ERRCODE = '23514',
            DETAIL = 'maintenance_other_description_required';
  END IF;

  IF p_expected_end_at IS NOT NULL AND p_expected_end_at <= v_start_at THEN
    RAISE EXCEPTION 'invalid_maintenance_dates: La fecha estimada de finalización debe ser posterior a la fecha de inicio.'
      USING ERRCODE = '23514',
            DETAIL = 'invalid_maintenance_dates';
  END IF;

  IF p_expected_end_at IS NOT NULL AND p_expected_end_at <= v_now THEN
    RAISE EXCEPTION 'invalid_maintenance_dates: La fecha estimada de finalización debe ser posterior al momento actual.'
      USING ERRCODE = '23514',
            DETAIL = 'invalid_maintenance_dates';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  SELECT l.id, l.code, LOWER(TRIM(l.status)) AS status
  INTO v_locker
  FROM public.lockers l
  WHERE l.id = p_locker_id
  FOR UPDATE;

  IF NOT FOUND OR v_locker.id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: El casillero solicitado no existe.'
      USING ERRCODE = 'P0002',
            DETAIL = 'locker_not_found';
  END IF;

  v_old_status := v_locker.status;
  v_is_immediate := (v_start_at <= v_now);

  IF v_is_immediate AND v_old_status = 'maintenance' THEN
    RAISE EXCEPTION 'locker_already_in_maintenance: El casillero % ya se encuentra en mantenimiento activo.', v_locker.code
      USING ERRCODE = '23514',
            DETAIL = 'locker_already_in_maintenance';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.locker_maintenance lm_exist
    WHERE lm_exist.locker_id = p_locker_id
      AND lm_exist.completed_at IS NULL
      AND lm_exist.action_category = 'maintenance'
      AND v_start_at < COALESCE(lm_exist.expected_end_at, 'infinity'::timestamptz)
      AND COALESCE(p_expected_end_at, 'infinity'::timestamptz) > lm_exist.start_at
  ) THEN
    RAISE EXCEPTION 'locker_already_in_maintenance: El casillero % ya tiene un mantenimiento activo o programado que se superpone con ese horario.', v_locker.code
      USING ERRCODE = '23514',
            DETAIL = 'locker_already_in_maintenance';
  END IF;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'true', true);

  IF v_is_immediate THEN
    -- Si provenía de out_of_service e inicia mantenimiento inmediato, cerrar el registro out_of_service previo
    UPDATE public.locker_maintenance
    SET completed_at = v_now,
        completed_by = v_admin_id,
        resolution_notes = 'Transición administrativa a mantenimiento en curso',
        updated_at = v_now
    WHERE locker_id = p_locker_id
      AND completed_at IS NULL
      AND action_category = 'out_of_service';

    v_new_status := 'maintenance';

    UPDATE public.lockers
    SET status = 'maintenance',
        updated_at = v_now
    WHERE id = p_locker_id;
  ELSE
    -- Mantenimiento programado futuro (start_at > NOW()): NO cambiar public.lockers.status a 'maintenance'
    v_new_status := v_old_status;
  END IF;

  INSERT INTO public.locker_maintenance (
    locker_id,
    action_category,
    maintenance_type,
    reason,
    notes,
    start_at,
    expected_end_at,
    created_by,
    created_at,
    updated_at
  )
  VALUES (
    p_locker_id,
    'maintenance',
    v_clean_type,
    v_clean_reason,
    v_clean_notes,
    v_start_at,
    p_expected_end_at,
    v_admin_id,
    v_now,
    v_now
  )
  RETURNING id INTO v_maint_id;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'false', true);

  -- Evaluar ÚNICAMENTE reservas futuras activas que se solapen con [v_start_at, COALESCE(p_expected_end_at, 'infinity'))
  FOR v_affected_rl IN
    SELECT rl.id
    FROM public.reservation_lockers rl
    JOIN public.reservas r ON r.id = rl.reserva_id
    WHERE rl.locker_id = p_locker_id
      AND rl.released_at IS NULL
      AND rl.end_at > v_now
      AND rl.start_at < COALESCE(p_expected_end_at, 'infinity'::timestamptz)
      AND rl.end_at > v_start_at
      AND LOWER(TRIM(COALESCE(r.estado, ''))) IN ('pending', 'confirmed')
      AND r.checked_out_at IS NULL
      AND r.no_show_at IS NULL
    ORDER BY rl.start_at ASC
  LOOP
    v_affected_count := v_affected_count + 1;
    v_reassign_res := public.reassign_reservation_locker_internal(
      v_affected_rl.id,
      'maintenance',
      v_start_at,
      p_expected_end_at
    );

    IF COALESCE((v_reassign_res ->> 'reassigned')::BOOLEAN, false) THEN
      v_reassignments := v_reassignments || jsonb_build_array(v_reassign_res);
    ELSIF COALESCE((v_reassign_res ->> 'shortage')::BOOLEAN, false) THEN
      v_shortages := v_shortages || jsonb_build_array(v_reassign_res);
    END IF;
  END LOOP;

  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_id,
    'ADMIN_STARTED_LOCKER_MAINTENANCE',
    'locker_maintenance',
    v_maint_id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        CASE
          WHEN v_is_immediate THEN 'Se puso el casillero %s en mantenimiento (%s: %s). Reservas afectadas: %s.'
          ELSE 'Se programó mantenimiento para el casillero %s (%s: %s). Reservas superpuestas afectadas: %s.'
        END,
        v_locker.code,
        public.format_locker_maintenance_type_es(v_clean_type),
        v_clean_reason,
        v_affected_count
      ),
      'locker_id', v_locker.id,
      'locker_code', v_locker.code,
      'maintenance_id', v_maint_id,
      'maintenance_type', v_clean_type,
      'maintenance_type_label', public.format_locker_maintenance_type_es(v_clean_type),
      'reason', v_clean_reason,
      'notes', v_clean_notes,
      'start_at', v_start_at,
      'expected_end_at', p_expected_end_at,
      'scheduled', (NOT v_is_immediate),
      'affected_reservations_count', v_affected_count,
      'reassigned_count', jsonb_array_length(v_reassignments),
      'shortage_count', jsonb_array_length(v_shortages),
      'old_status', v_old_status,
      'new_status', v_new_status,
      'old_value', jsonb_build_object('status', v_old_status),
      'new_value', jsonb_build_object('status', v_new_status, 'maintenance_type', v_clean_type, 'start_at', v_start_at, 'expected_end_at', p_expected_end_at)
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'locker_id', v_locker.id,
    'locker_code', v_locker.code,
    'old_status', v_old_status,
    'status', v_new_status,
    'scheduled', (NOT v_is_immediate),
    'start_at', v_start_at,
    'expected_end_at', p_expected_end_at,
    'maintenance_id', v_maint_id,
    'affected_count', v_affected_count,
    'reassignments', v_reassignments,
    'shortages', v_shortages
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_start_locker_maintenance(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_start_locker_maintenance(UUID, TEXT, TEXT, TEXT, TIMESTAMPTZ, TIMESTAMPTZ)
  TO authenticated;

-- =============================================================================
-- 7. RPC ADMINISTRATIVA: public.admin_mark_locker_out_of_service (HU045.7)
--    Indisponibilidad global indefinida hasta reactivación: evalúa todas las reservas futuras activas.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.admin_mark_locker_out_of_service(
  p_locker_id        UUID,
  p_reason           TEXT,
  p_notes            TEXT DEFAULT NULL,
  p_maintenance_type TEXT DEFAULT 'operational'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id       UUID := auth.uid();
  v_now            TIMESTAMPTZ := NOW();
  v_locker         RECORD;
  v_clean_reason   TEXT := TRIM(COALESCE(p_reason, ''));
  v_clean_notes    TEXT := NULLIF(TRIM(COALESCE(p_notes, '')), '');
  v_clean_type     TEXT := LOWER(TRIM(COALESCE(NULLIF(TRIM(p_maintenance_type), ''), 'operational')));
  v_old_status     TEXT;
  v_record_id      UUID;
  v_affected_rl    RECORD;
  v_reassign_res   JSONB;
  v_reassignments  JSONB := '[]'::jsonb;
  v_shortages      JSONB := '[]'::jsonb;
  v_affected_count INT := 0;
BEGIN
  IF v_admin_id IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'locker_admin_forbidden: Acceso denegado. Solo un administrador puede marcar un casillero fuera de servicio.'
      USING ERRCODE = '42501',
            DETAIL = 'locker_admin_forbidden';
  END IF;

  IF p_locker_id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: Debes indicar un casillero válido.'
      USING ERRCODE = '22023',
            DETAIL = 'locker_not_found';
  END IF;

  IF v_clean_reason = '' THEN
    RAISE EXCEPTION 'out_of_service_reason_required: Debes proporcionar el motivo para marcar el casillero fuera de servicio.'
      USING ERRCODE = '23514',
            DETAIL = 'out_of_service_reason_required';
  END IF;

  IF v_clean_type NOT IN ('damaged_lock', 'preventive', 'physical_damage', 'operational', 'other') THEN
    v_clean_type := 'operational';
  END IF;

  IF v_clean_type = 'other' AND v_clean_notes IS NULL AND LENGTH(v_clean_reason) < 5 THEN
    RAISE EXCEPTION 'maintenance_other_description_required: Cuando seleccionas "Otro", debes proporcionar una descripción detallada.'
      USING ERRCODE = '23514',
            DETAIL = 'maintenance_other_description_required';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  SELECT l.id, l.code, LOWER(TRIM(l.status)) AS status
  INTO v_locker
  FROM public.lockers l
  WHERE l.id = p_locker_id
  FOR UPDATE;

  IF NOT FOUND OR v_locker.id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: El casillero solicitado no existe.'
      USING ERRCODE = 'P0002',
            DETAIL = 'locker_not_found';
  END IF;

  v_old_status := v_locker.status;

  IF v_old_status = 'out_of_service' THEN
    RAISE EXCEPTION 'locker_already_out_of_service: El casillero % ya se encuentra fuera de servicio.', v_locker.code
      USING ERRCODE = '23514',
            DETAIL = 'locker_already_out_of_service';
  END IF;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'true', true);

  UPDATE public.locker_maintenance
  SET completed_at = v_now,
      completed_by = v_admin_id,
      resolution_notes = 'Escalado a estado fuera de servicio',
      updated_at = v_now
  WHERE locker_id = p_locker_id
    AND completed_at IS NULL;

  UPDATE public.lockers
  SET status = 'out_of_service',
      updated_at = v_now
  WHERE id = p_locker_id;

  INSERT INTO public.locker_maintenance (
    locker_id,
    action_category,
    maintenance_type,
    reason,
    notes,
    start_at,
    expected_end_at,
    created_by,
    created_at,
    updated_at
  )
  VALUES (
    p_locker_id,
    'out_of_service',
    v_clean_type,
    v_clean_reason,
    v_clean_notes,
    v_now,
    NULL,
    v_admin_id,
    v_now,
    v_now
  )
  RETURNING id INTO v_record_id;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'false', true);

  -- out_of_service es indisponibilidad global indefinida: revisar todas las reservas futuras activas
  FOR v_affected_rl IN
    SELECT rl.id
    FROM public.reservation_lockers rl
    JOIN public.reservas r ON r.id = rl.reserva_id
    WHERE rl.locker_id = p_locker_id
      AND rl.released_at IS NULL
      AND rl.end_at > v_now
      AND LOWER(TRIM(COALESCE(r.estado, ''))) IN ('pending', 'confirmed')
      AND r.checked_out_at IS NULL
      AND r.no_show_at IS NULL
    ORDER BY rl.start_at ASC
  LOOP
    v_affected_count := v_affected_count + 1;
    v_reassign_res := public.reassign_reservation_locker_internal(
      v_affected_rl.id,
      'out_of_service',
      v_now,
      NULL
    );

    IF COALESCE((v_reassign_res ->> 'reassigned')::BOOLEAN, false) THEN
      v_reassignments := v_reassignments || jsonb_build_array(v_reassign_res);
    ELSIF COALESCE((v_reassign_res ->> 'shortage')::BOOLEAN, false) THEN
      v_shortages := v_shortages || jsonb_build_array(v_reassign_res);
    END IF;
  END LOOP;

  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_id,
    'ADMIN_MARKED_LOCKER_OUT_OF_SERVICE',
    'lockers',
    v_locker.id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'Se marcó el casillero %s fuera de servicio (Motivo: %s). Reservas afectadas: %s.',
        v_locker.code,
        v_clean_reason,
        v_affected_count
      ),
      'locker_id', v_locker.id,
      'locker_code', v_locker.code,
      'maintenance_id', v_record_id,
      'maintenance_type', v_clean_type,
      'reason', v_clean_reason,
      'notes', v_clean_notes,
      'affected_reservations_count', v_affected_count,
      'reassigned_count', jsonb_array_length(v_reassignments),
      'shortage_count', jsonb_array_length(v_shortages),
      'old_status', v_old_status,
      'new_status', 'out_of_service',
      'old_value', jsonb_build_object('status', v_old_status),
      'new_value', jsonb_build_object('status', 'out_of_service', 'reason', v_clean_reason)
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'locker_id', v_locker.id,
    'locker_code', v_locker.code,
    'old_status', v_old_status,
    'status', 'out_of_service',
    'maintenance_id', v_record_id,
    'affected_count', v_affected_count,
    'reassignments', v_reassignments,
    'shortages', v_shortages
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_mark_locker_out_of_service(UUID, TEXT, TEXT, TEXT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_mark_locker_out_of_service(UUID, TEXT, TEXT, TEXT)
  TO authenticated;

-- =============================================================================
-- 8. RPC ADMINISTRATIVA: public.admin_reactivate_locker (HU045.8)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.admin_reactivate_locker(
  p_locker_id         UUID,
  p_resolution_reason TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_id        UUID := auth.uid();
  v_locker          RECORD;
  v_old_status      TEXT;
  v_now             TIMESTAMPTZ := NOW();
  v_resolution      TEXT := COALESCE(NULLIF(TRIM(COALESCE(p_resolution_reason, '')), ''), 'Reactivado operativamente tras revisión administrativa');
  v_open_count      INT := 0;
  v_closed_maint_id UUID := NULL;
  v_closed_category TEXT := NULL;
  v_remaining_open  INT := 0;
BEGIN
  IF v_admin_id IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'locker_admin_forbidden: Acceso denegado. Solo un administrador puede reactivar casilleros.'
      USING ERRCODE = '42501',
            DETAIL = 'locker_admin_forbidden';
  END IF;

  IF p_locker_id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: Debes indicar un casillero válido.'
      USING ERRCODE = '22023',
            DETAIL = 'locker_not_found';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('cubibook_lockers_pool'));

  SELECT l.id, l.code, LOWER(TRIM(l.status)) AS status
  INTO v_locker
  FROM public.lockers l
  WHERE l.id = p_locker_id
  FOR UPDATE;

  IF NOT FOUND OR v_locker.id IS NULL THEN
    RAISE EXCEPTION 'locker_not_found: El casillero solicitado no existe.'
      USING ERRCODE = 'P0002',
            DETAIL = 'locker_not_found';
  END IF;

  v_old_status := v_locker.status;

  SELECT COUNT(*)::INT
  INTO v_open_count
  FROM public.locker_maintenance lm_chk
  WHERE lm_chk.locker_id = p_locker_id
    AND lm_chk.completed_at IS NULL;

  IF v_old_status = 'available' AND v_open_count = 0 THEN
    RAISE EXCEPTION 'locker_already_available: El casillero % ya se encuentra disponible.', v_locker.code
      USING ERRCODE = '23514',
            DETAIL = 'locker_already_available';
  END IF;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'true', true);

  WITH closed AS (
    UPDATE public.locker_maintenance
    SET completed_at = v_now,
        completed_by = v_admin_id,
        resolution_notes = v_resolution,
        updated_at = v_now
    WHERE locker_id = p_locker_id
      AND completed_at IS NULL
    RETURNING id, action_category
  )
  SELECT c.id, c.action_category
  INTO v_closed_maint_id, v_closed_category
  FROM closed c
  LIMIT 1;

  SELECT COUNT(*)::INT
  INTO v_remaining_open
  FROM public.locker_maintenance lm
  WHERE lm.locker_id = p_locker_id
    AND lm.completed_at IS NULL;

  IF v_remaining_open > 0 THEN
    RAISE EXCEPTION 'locker_reactivation_blocked: Existe una condición operativa activa pendiente que impide reactivar el casillero %.', v_locker.code
      USING ERRCODE = '23514',
            DETAIL = 'locker_reactivation_blocked';
  END IF;

  UPDATE public.lockers
  SET status = 'available',
      updated_at = v_now
  WHERE id = p_locker_id;

  PERFORM set_config('cubibook.locker_admin_rpc_active', 'false', true);

  IF v_old_status = 'maintenance' OR v_closed_category = 'maintenance' THEN
    INSERT INTO public.activity_logs (
      user_id,
      accion,
      entidad,
      entidad_id,
      detalles
    )
    VALUES (
      v_admin_id,
      'ADMIN_COMPLETED_LOCKER_MAINTENANCE',
      'locker_maintenance',
      COALESCE(v_closed_maint_id::TEXT, v_locker.id::TEXT),
      jsonb_build_object(
        'description', FORMAT(
          'Se finalizó el mantenimiento del casillero %s (Resolución: %s).',
          v_locker.code,
          v_resolution
        ),
        'locker_id', v_locker.id,
        'locker_code', v_locker.code,
        'maintenance_id', v_closed_maint_id,
        'resolution_notes', v_resolution,
        'completed_at', v_now
      )
    );
  END IF;

  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_id,
    'ADMIN_REACTIVATED_LOCKER',
    'lockers',
    v_locker.id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'Se reactivó el casillero %s de %s a available (Resolución: %s).',
        v_locker.code,
        v_old_status,
        v_resolution
      ),
      'locker_id', v_locker.id,
      'locker_code', v_locker.code,
      'maintenance_id', v_closed_maint_id,
      'resolution_notes', v_resolution,
      'old_status', v_old_status,
      'new_status', 'available',
      'old_value', jsonb_build_object('status', v_old_status),
      'new_value', jsonb_build_object('status', 'available')
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'locker_id', v_locker.id,
    'locker_code', v_locker.code,
    'old_status', v_old_status,
    'status', 'available',
    'completed_maintenance_id', v_closed_maint_id,
    'resolution_notes', v_resolution,
    'reactivated_at', v_now
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_reactivate_locker(UUID, TEXT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_reactivate_locker(UUID, TEXT)
  TO authenticated;

-- =============================================================================
-- 9. CONSULTA DE HISTORIAL DE MANTENIMIENTO Y OVERVIEW ENRIQUECIDO (HU045.16, HU045.18)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.get_admin_locker_maintenance_history(
  p_locker_id UUID DEFAULT NULL,
  p_limit     INT DEFAULT 50
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_safe_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
  v_rows       JSONB := '[]'::jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'locker_admin_forbidden: Acceso denegado. Solo los administradores pueden consultar el historial de mantenimiento de casilleros.'
      USING ERRCODE = '42501',
            DETAIL = 'locker_admin_forbidden';
  END IF;

  WITH history_cte AS (
    SELECT
      lm.id,
      lm.locker_id,
      l.code AS locker_code,
      lm.action_category,
      lm.maintenance_type,
      public.format_locker_maintenance_type_es(lm.maintenance_type) AS maintenance_type_label,
      lm.reason,
      lm.notes,
      lm.resolution_notes,
      lm.start_at,
      lm.expected_end_at,
      lm.completed_at,
      lm.created_by,
      COALESCE(
        NULLIF(TRIM(CONCAT_WS(' ', pc.nombres, pc.apellidos)), ''),
        NULLIF(TRIM(pc.nombre), ''),
        NULLIF(TRIM(to_jsonb(pc) ->> 'email'), ''),
        'Administrador'
      ) AS created_by_name,
      lm.completed_by,
      CASE
        WHEN lm.completed_at IS NULL THEN NULL
        ELSE COALESCE(
          NULLIF(TRIM(CONCAT_WS(' ', pf.nombres, pf.apellidos)), ''),
          NULLIF(TRIM(pf.nombre), ''),
          NULLIF(TRIM(to_jsonb(pf) ->> 'email'), ''),
          'Administrador'
        )
      END AS completed_by_name,
      CASE
        WHEN lm.completed_at IS NULL AND lm.start_at > NOW() THEN 'scheduled'
        WHEN lm.completed_at IS NULL THEN 'active'
        ELSE 'completed'
      END AS status,
      lm.created_at
    FROM public.locker_maintenance lm
    JOIN public.lockers l ON l.id = lm.locker_id
    LEFT JOIN public.profiles pc ON pc.id = lm.created_by
    LEFT JOIN public.profiles pf ON pf.id = lm.completed_by
    WHERE (p_locker_id IS NULL OR lm.locker_id = p_locker_id)
    ORDER BY lm.created_at DESC, lm.start_at DESC
    LIMIT v_safe_limit
  )
  SELECT COALESCE(jsonb_agg(to_jsonb(h)), '[]'::jsonb)
  INTO v_rows
  FROM history_cte h;

  RETURN v_rows;
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_locker_maintenance_history(UUID, INT)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_locker_maintenance_history(UUID, INT)
  TO authenticated;

-- Overview administrativo distinguiendo estado físico global (public.lockers.status)
-- y estado efectivo en el intervalo consultado [v_eval_start, v_eval_end)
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
  v_now            TIMESTAMPTZ := NOW();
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
    v_eval_start := v_now;
    v_eval_end   := v_now + INTERVAL '1 second';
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
      open_maint.maint_json AS active_maintenance,
      COALESCE(future_rl.future_list, '[]'::jsonb) AS future_assignments,
      COALESCE(future_rl.future_count, 0) AS future_assignments_count,
      CASE
        WHEN LOWER(TRIM(COALESCE(l.status, 'available'))) = 'out_of_service'
          THEN 'out_of_service'
        WHEN public.is_locker_unavailable_for_interval(l.id, l.status, v_eval_start, v_eval_end)
          THEN 'maintenance'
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
    LEFT JOIN LATERAL (
      SELECT jsonb_build_object(
        'id', lm.id,
        'action_category', lm.action_category,
        'maintenance_type', lm.maintenance_type,
        'maintenance_type_label', public.format_locker_maintenance_type_es(lm.maintenance_type),
        'reason', lm.reason,
        'notes', lm.notes,
        'start_at', lm.start_at,
        'expected_end_at', lm.expected_end_at,
        'scheduled', (lm.start_at > v_now)
      ) AS maint_json
      FROM public.locker_maintenance lm
      WHERE lm.locker_id = l.id
        AND lm.completed_at IS NULL
      ORDER BY lm.start_at ASC, lm.created_at DESC
      LIMIT 1
    ) open_maint ON TRUE
    LEFT JOIN LATERAL (
      SELECT
        COUNT(*)::INT AS future_count,
        jsonb_agg(
          jsonb_build_object(
            'id', rl_f.id,
            'reserva_id', rl_f.reserva_id,
            'fecha', r_f.fecha,
            'hora_inicio', SUBSTRING(r_f.hora_inicio::TEXT FROM 1 FOR 5),
            'hora_fin', SUBSTRING(r_f.hora_fin::TEXT FROM 1 FOR 5),
            'start_at', rl_f.start_at,
            'end_at', rl_f.end_at,
            'cantidad_estudiantes', r_f.cantidad_estudiantes,
            'reserva_estado', r_f.estado,
            'cubiculo_codigo', c_f.codigo,
            'cubiculo_nombre', c_f.nombre,
            'estudiante_nombre', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', p_f.nombres, p_f.apellidos)), ''),
              NULLIF(TRIM(p_f.nombre), ''),
              'Estudiante'
            )
          )
          ORDER BY rl_f.start_at ASC
        ) AS future_list
      FROM public.reservation_lockers rl_f
      JOIN public.reservas r_f ON r_f.id = rl_f.reserva_id
      LEFT JOIN public.cubiculos c_f ON c_f.id = r_f.cubiculo_id
      LEFT JOIN public.profiles p_f ON p_f.id = r_f.user_id
      WHERE rl_f.locker_id = l.id
        AND rl_f.released_at IS NULL
        AND rl_f.end_at > v_now
        AND LOWER(TRIM(COALESCE(r_f.estado, ''))) IN ('pending', 'confirmed')
        AND r_f.checked_out_at IS NULL
        AND r_f.no_show_at IS NULL
    ) future_rl ON TRUE
    ORDER BY l.row_number ASC, l.column_number ASC, l.code ASC
  )
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'assigned')::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'available')::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'maintenance')::INT,
    COUNT(*) FILTER (WHERE ls.effective_status = 'out_of_service')::INT,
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
          'active_assignment', ls.active_assignment,
          'active_maintenance', ls.active_maintenance,
          'future_assignments', ls.future_assignments,
          'future_assignments_count', ls.future_assignments_count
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

NOTIFY pgrst, 'reload schema';

COMMIT;
