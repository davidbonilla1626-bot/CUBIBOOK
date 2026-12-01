-- =============================================================================
-- CUBIBOOK - HU043: AUDITORÍA AMPLIADA Y TRAZABILIDAD DEL SISTEMA
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu042_sistema_sanciones.sql
--   (incluyendo HU016, HU021, HU022, HU023, HU027, HU029, HU031, HU033, HU034,
--    HU035, HU036, HU037, HU039, HU040 y HU042).
-- Propósito:
--   1. Ampliar la auditoría base de HU016 reutilizando como fuente única la tabla
--      existente public.activity_logs (id, user_id, user_email, accion, entidad,
--      entidad_id, detalles, created_at) sin crear un segundo sistema de logs ni
--      agregar columnas redundantes.
--   2. Preservar la inmutabilidad estricta (tr_activity_logs_immutable):
--      - INSERT permitido exclusivamente desde funciones/triggers SECURITY DEFINER
--        de backend (REVOKE INSERT, UPDATE, DELETE para clientes).
--      - UPDATE y DELETE prohibidos siempre, con la única excepción de la transición
--        referencial automática user_id -> NULL (ON DELETE SET NULL) cuando se elimina
--        una cuenta de auth.users.
--   3. Clasificar y blindar actores (USER, ADMIN, SYSTEM) en tr_enforce_activity_log_actor:
--      - Acciones USER y ADMIN derivan su actor de auth.uid().
--      - Acciones SYSTEM sólo pueden usar un catálogo explícito autorizado
--        (user_id = NULL, user_email = 'SISTEMA'), rechazando cualquier acción
--        SYSTEM_* arbitraria.
--      - Si un usuario o administrador fue eliminado posteriormente (user_id IS NULL
--        en una acción USER o ADMIN), la consulta de auditoría expone "Usuario eliminado"
--        sin confundirlo con "SISTEMA" ni inventar nombres.
--   4. Sanitizar detalles JSONB (public.sanitize_activity_log_details) para impedir
--      que se almacenen o expongan secretos, tokens, passwords o códigos de validación,
--      e incorporar diferencias old_value / new_value en mutaciones relevantes.
--   5. Completar la cobertura transaccional de eventos críticos:
--      - USER_CREATED_RESERVATION / ADMIN_CREATED_RESERVATION (creación de reserva en
--        tr_log_admin_reservas_activity diferenciando actor estudiante vs administrador)
--      - SYSTEM_EXPIRED_WAITLIST_ENTRY (expiración automática de turno en lista de espera)
--      - Enriquecimiento old_value / new_value en cubículos, reservas y asistencia.
--   6. Proveer la RPC administrativa paginada y filtrable SECURITY DEFINER:
--      public.get_admin_audit_logs(
--        p_action, p_entity, p_actor_type, p_user_id,
--        p_start_date, p_end_date, p_search, p_limit, p_offset
--      )
--      con validación estricta de rol admin, paginación (1 <= limit <= 100, offset >= 0),
--      filtros en zona horaria America/El_Salvador y resumen sobre el conjunto filtrado.
-- =============================================================================

BEGIN;

-- 0. Preservar public.cubiculos.ubicacion como NOT NULL con valor por defecto compatible
ALTER TABLE public.cubiculos ALTER COLUMN ubicacion SET DEFAULT 'Biblioteca Central';

-- 1. Asegurar estructura e índices de rendimiento en public.activity_logs (HU043.1, HU043.24)
CREATE TABLE IF NOT EXISTS public.activity_logs (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  user_email TEXT,
  accion TEXT NOT NULL,
  entidad TEXT NOT NULL,
  entidad_id TEXT,
  detalles JSONB DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_activity_logs_created_at_desc
  ON public.activity_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_activity_logs_accion
  ON public.activity_logs (accion);

CREATE INDEX IF NOT EXISTS idx_activity_logs_entidad
  ON public.activity_logs (entidad, entidad_id);

CREATE INDEX IF NOT EXISTS idx_activity_logs_user_id_created_at
  ON public.activity_logs (user_id, created_at DESC);

-- 2. Inmutabilidad estricta, RLS y privilegios (HU043.2, HU043.19, HU043.20)
ALTER TABLE public.activity_logs ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.activity_logs FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.activity_logs TO authenticated;

DROP POLICY IF EXISTS "activity_logs_admin_select_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_admin_insert_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_insert_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_update_policy" ON public.activity_logs;
DROP POLICY IF EXISTS "activity_logs_delete_policy" ON public.activity_logs;

CREATE POLICY "activity_logs_admin_select_policy"
  ON public.activity_logs
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

CREATE OR REPLACE FUNCTION public.prevent_activity_logs_mutation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD.user_id IS NOT NULL
       AND NEW.user_id IS NULL
       AND NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.user_email IS NOT DISTINCT FROM OLD.user_email
       AND NEW.accion IS NOT DISTINCT FROM OLD.accion
       AND NEW.entidad IS NOT DISTINCT FROM OLD.entidad
       AND NEW.entidad_id IS NOT DISTINCT FROM OLD.entidad_id
       AND NEW.detalles IS NOT DISTINCT FROM OLD.detalles
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id) THEN
      RETURN NEW;
    END IF;
  END IF;

  RAISE EXCEPTION 'activity_log_immutable: Operación no permitida: los registros de actividad (activity_logs) son inmutables y no pueden editarse ni eliminarse.'
    USING ERRCODE = '42501',
          DETAIL = 'activity_log_immutable';
END;
$$;

DROP TRIGGER IF EXISTS tr_activity_logs_immutable ON public.activity_logs;
CREATE TRIGGER tr_activity_logs_immutable
  BEFORE UPDATE OR DELETE ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_activity_logs_mutation();

-- 3. Funciones auxiliares de catálogo SYSTEM, sanitización, clasificación de actor y etiquetas humanas
--    (HU043.3, HU043.4, HU043.7, HU043.13, HU043.14, HU043.15, HU043.22)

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
    'RESERVATION_MARKED_NO_SHOW'
  );
$$;

CREATE OR REPLACE FUNCTION public.sanitize_activity_log_details(p_details JSONB)
RETURNS JSONB
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN p_details IS NULL OR jsonb_typeof(p_details) <> 'object' THEN '{}'::jsonb
    ELSE (
      p_details
      - 'password'
      - 'passwords'
      - 'token'
      - 'access_token'
      - 'refresh_token'
      - 'api_key'
      - 'apikey'
      - 'secret'
      - 'secret_key'
      - 'credentials'
      - 'codigo_validacion'
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.get_activity_actor_type(
  p_action     TEXT,
  p_user_id    UUID DEFAULT NULL,
  p_user_email TEXT DEFAULT NULL
)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN public.is_allowed_system_activity_action(p_action)
         OR UPPER(TRIM(COALESCE(p_action, ''))) LIKE 'SYSTEM_%' THEN 'system'
    WHEN UPPER(TRIM(COALESCE(p_action, ''))) LIKE 'USER_%' THEN 'user'
    WHEN UPPER(TRIM(COALESCE(p_action, ''))) LIKE 'ADMIN_%'
         OR UPPER(TRIM(COALESCE(p_action, ''))) IN (
           'CUBICLE_CREATED',
           'CUBICLE_UPDATED',
           'CUBICLE_DELETED'
         ) THEN 'admin'
    WHEN p_user_id IS NULL AND UPPER(TRIM(COALESCE(p_user_email, ''))) = 'SISTEMA' THEN 'system'
    ELSE 'admin'
  END;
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

-- 4. Actualizar enforce_activity_log_actor() (HU043.3, HU043.7, HU043.22)
--    - Impide acciones SYSTEM_* arbitrarias fuera del catálogo permitido.
--    - Deriva user_id de auth.uid() para acciones de usuario/admin.
--    - Sanitiza detalles JSONB antes de insertar.
CREATE OR REPLACE FUNCTION public.enforce_activity_log_actor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_email TEXT;
  v_act   TEXT := UPPER(TRIM(COALESCE(NEW.accion, '')));
BEGIN
  NEW.accion := v_act;
  NEW.detalles := public.sanitize_activity_log_details(NEW.detalles);

  IF public.is_allowed_system_activity_action(v_act) THEN
    NEW.user_id := NULL;
    NEW.user_email := 'SISTEMA';
    NEW.created_at := COALESCE(NEW.created_at, NOW());
    RETURN NEW;
  END IF;

  IF v_act LIKE 'SYSTEM_%' THEN
    RAISE EXCEPTION 'activity_log_invalid_system_action: La acción de sistema (%) no pertenece al catálogo autorizado.', NEW.accion
      USING ERRCODE = '23514',
            DETAIL = 'activity_log_invalid_system_action';
  END IF;

  IF v_uid IS NOT NULL THEN
    NEW.user_id := v_uid;

    SELECT COALESCE(
      NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
      NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
      NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p) ->> 'nombres', to_jsonb(p) ->> 'apellidos')), ''),
      NULLIF(TRIM(to_jsonb(p) ->> 'nombre'), '')
    )
    INTO v_email
    FROM public.profiles p
    WHERE p.id = v_uid
    LIMIT 1;

    IF v_email IS NULL OR TRIM(v_email) = '' THEN
      SELECT u.email
      INTO v_email
      FROM auth.users u
      WHERE u.id = v_uid
      LIMIT 1;
    END IF;

    IF v_email IS NOT NULL AND TRIM(v_email) <> '' THEN
      NEW.user_email := v_email;
    END IF;
  END IF;

  NEW.created_at := COALESCE(NEW.created_at, NOW());
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_enforce_activity_log_actor ON public.activity_logs;
CREATE TRIGGER tr_enforce_activity_log_actor
  BEFORE INSERT ON public.activity_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.enforce_activity_log_actor();

-- 5. Ampliar log_admin_cubiculos_activity() para incluir diferencias old_value / new_value (HU043.5, HU043.8)
CREATE OR REPLACE FUNCTION public.log_admin_cubiculos_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid     UUID := auth.uid();
  v_email   TEXT;
  v_codigo  TEXT;
  v_action  TEXT;
  v_desc    TEXT;
  v_old_val JSONB := '{}'::jsonb;
  v_new_val JSONB := '{}'::jsonb;
  v_details JSONB;
BEGIN
  IF NOT public.is_admin() THEN
    RETURN COALESCE(NEW, OLD);
  END IF;

  SELECT COALESCE(
    NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'nombre'), '')
  )
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  IF TG_OP = 'INSERT' THEN
    v_codigo := COALESCE(NULLIF(TRIM(NEW.codigo), ''), NEW.nombre, 'Cubículo');
    v_action := 'ADMIN_CREATED_CUBICLE';
    v_desc := 'Se creó el cubículo ' || v_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'cubiculo_id', NEW.id,
      'codigo', NEW.codigo,
      'nombre', NEW.nombre,
      'capacidad', NEW.capacidad,
      'estado', NEW.estado,
      'new_value', jsonb_build_object(
        'codigo', NEW.codigo,
        'nombre', NEW.nombre,
        'capacidad', NEW.capacidad,
        'estado', NEW.estado
      )
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);

  ELSIF TG_OP = 'UPDATE' THEN
    v_codigo := COALESCE(NULLIF(TRIM(NEW.codigo), ''), NEW.nombre, 'Cubículo');

    -- A) Cambio de estado físico del cubículo
    IF OLD.estado IS DISTINCT FROM NEW.estado THEN
      IF NEW.estado = 'disabled' THEN
        v_action := 'ADMIN_DISABLED_CUBICLE';
        v_desc := 'Se deshabilitó el cubículo ' || v_codigo || ' (anterior: ' || COALESCE(OLD.estado, 'available') || ').';
      ELSE
        v_action := 'ADMIN_CHANGED_CUBICLE_STATUS';
        v_desc := 'El cubículo ' || v_codigo || ' cambió de ' || COALESCE(OLD.estado, 'available') || ' a ' || NEW.estado || '.';
      END IF;

      v_details := jsonb_build_object(
        'description', v_desc,
        'cubiculo_id', NEW.id,
        'codigo', NEW.codigo,
        'nombre', NEW.nombre,
        'old_status', OLD.estado,
        'new_status', NEW.estado,
        'old_value', jsonb_build_object('estado', OLD.estado),
        'new_value', jsonb_build_object('estado', NEW.estado)
      );

      INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
      VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);

    -- B) Actualización de atributos del cubículo (registrando solo diferencias en old_value / new_value)
    ELSIF OLD.nombre IS DISTINCT FROM NEW.nombre
       OR OLD.codigo IS DISTINCT FROM NEW.codigo
       OR OLD.capacidad IS DISTINCT FROM NEW.capacidad
       OR OLD.ubicacion IS DISTINCT FROM NEW.ubicacion
       OR OLD.descripcion IS DISTINCT FROM NEW.descripcion
       OR OLD.area IS DISTINCT FROM NEW.area
       OR OLD.building_id IS DISTINCT FROM NEW.building_id
       OR OLD.floor_id IS DISTINCT FROM NEW.floor_id THEN

      IF OLD.nombre IS DISTINCT FROM NEW.nombre THEN
        v_old_val := v_old_val || jsonb_build_object('nombre', OLD.nombre);
        v_new_val := v_new_val || jsonb_build_object('nombre', NEW.nombre);
      END IF;
      IF OLD.codigo IS DISTINCT FROM NEW.codigo THEN
        v_old_val := v_old_val || jsonb_build_object('codigo', OLD.codigo);
        v_new_val := v_new_val || jsonb_build_object('codigo', NEW.codigo);
      END IF;
      IF OLD.capacidad IS DISTINCT FROM NEW.capacidad THEN
        v_old_val := v_old_val || jsonb_build_object('capacidad', OLD.capacidad);
        v_new_val := v_new_val || jsonb_build_object('capacidad', NEW.capacidad);
      END IF;
      IF OLD.ubicacion IS DISTINCT FROM NEW.ubicacion THEN
        v_old_val := v_old_val || jsonb_build_object('ubicacion', OLD.ubicacion);
        v_new_val := v_new_val || jsonb_build_object('ubicacion', NEW.ubicacion);
      END IF;
      IF OLD.descripcion IS DISTINCT FROM NEW.descripcion THEN
        v_old_val := v_old_val || jsonb_build_object('descripcion', OLD.descripcion);
        v_new_val := v_new_val || jsonb_build_object('descripcion', NEW.descripcion);
      END IF;
      IF OLD.area IS DISTINCT FROM NEW.area THEN
        v_old_val := v_old_val || jsonb_build_object('area', OLD.area);
        v_new_val := v_new_val || jsonb_build_object('area', NEW.area);
      END IF;
      IF OLD.building_id IS DISTINCT FROM NEW.building_id THEN
        v_old_val := v_old_val || jsonb_build_object('building_id', OLD.building_id);
        v_new_val := v_new_val || jsonb_build_object('building_id', NEW.building_id);
      END IF;
      IF OLD.floor_id IS DISTINCT FROM NEW.floor_id THEN
        v_old_val := v_old_val || jsonb_build_object('floor_id', OLD.floor_id);
        v_new_val := v_new_val || jsonb_build_object('floor_id', NEW.floor_id);
      END IF;

      v_action := 'ADMIN_UPDATED_CUBICLE';
      v_desc := 'Se actualizó la información del cubículo ' || v_codigo || '.';
      v_details := jsonb_build_object(
        'description', v_desc,
        'cubiculo_id', NEW.id,
        'codigo', NEW.codigo,
        'nombre', NEW.nombre,
        'capacidad', NEW.capacidad,
        'estado', NEW.estado,
        'old_value', v_old_val,
        'new_value', v_new_val
      );

      INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
      VALUES (v_uid, v_email, v_action, 'cubiculos', NEW.id::TEXT, v_details);
    END IF;

  ELSIF TG_OP = 'DELETE' THEN
    v_codigo := COALESCE(NULLIF(TRIM(OLD.codigo), ''), OLD.nombre, 'Cubículo');
    v_action := 'ADMIN_DELETED_CUBICLE';
    v_desc := 'Se eliminó el cubículo ' || v_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'cubiculo_id', OLD.id,
      'codigo', OLD.codigo,
      'nombre', OLD.nombre,
      'old_value', jsonb_build_object(
        'codigo', OLD.codigo,
        'nombre', OLD.nombre,
        'capacidad', OLD.capacidad,
        'estado', OLD.estado
      )
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'cubiculos', OLD.id::TEXT, v_details);
  END IF;

  RETURN COALESCE(NEW, OLD);
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_cubiculos_activity ON public.cubiculos;
CREATE TRIGGER tr_log_admin_cubiculos_activity
  AFTER INSERT OR UPDATE OR DELETE ON public.cubiculos
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_cubiculos_activity();

-- 6. Ampliar log_admin_reservas_activity() para auditar también la creación de reservas
--    diferenciando USER_CREATED_RESERVATION (estudiante) y ADMIN_CREATED_RESERVATION (administrador)
--    desde backend mediante auth.uid() y public.is_admin(), además de confirmación y cancelación
--    con old_value / new_value (HU043.3, HU043.5, HU043.7, HU043.8)
CREATE OR REPLACE FUNCTION public.log_admin_reservas_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid            UUID := auth.uid();
  v_actor_id       UUID;
  v_is_admin_actor BOOLEAN := FALSE;
  v_email          TEXT;
  v_cub_codigo     TEXT;
  v_fecha_ddmmyyyy TEXT;
  v_hora_inicio    TEXT;
  v_hora_fin       TEXT;
  v_actor_type     TEXT;
  v_reason_es      TEXT;
  v_action         TEXT;
  v_desc           TEXT;
  v_details        JSONB;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_fecha_ddmmyyyy := TO_CHAR(NEW.fecha, 'DD/MM/YYYY');
  v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

  -- A) Creación de reserva (HU043.3, HU043.5): diferenciar estudiante vs administrador desde backend
  IF TG_OP = 'INSERT' THEN
    v_is_admin_actor := (v_uid IS NOT NULL AND public.is_admin());
    v_actor_id := COALESCE(v_uid, NEW.user_id);

    SELECT COALESCE(
      NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
      NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
      NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p) ->> 'nombres', to_jsonb(p) ->> 'apellidos')), ''),
      NULLIF(TRIM(to_jsonb(p) ->> 'nombre'), '')
    )
    INTO v_email
    FROM public.profiles p
    WHERE p.id = v_actor_id
    LIMIT 1;

    IF v_is_admin_actor THEN
      v_action := 'ADMIN_CREATED_RESERVATION';
      v_desc := 'El administrador creó una reserva para el estudiante en el cubículo ' || v_cub_codigo ||
                ' el ' || v_fecha_ddmmyyyy || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
    ELSE
      v_action := 'USER_CREATED_RESERVATION';
      v_desc := 'El estudiante creó una reserva para el cubículo ' || v_cub_codigo ||
                ' el ' || v_fecha_ddmmyyyy || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
    END IF;

    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'actor_id', v_actor_id,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'cantidad_estudiantes', NEW.cantidad_estudiantes,
      'new_status', NEW.estado,
      'new_value', jsonb_build_object(
        'estado', NEW.estado,
        'fecha', NEW.fecha,
        'hora_inicio', v_hora_inicio,
        'hora_fin', v_hora_fin
      )
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_actor_id, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);

    RETURN NEW;
  END IF;

  -- B) Cambio de estado de reserva (Confirmación o Cancelación)
  IF OLD.estado IS NOT DISTINCT FROM NEW.estado THEN
    RETURN NEW;
  END IF;

  v_actor_type := COALESCE(NULLIF(current_setting('cubibook.cancellation_actor', true), ''), '');

  SELECT COALESCE(
    NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
    NULLIF(TRIM(CONCAT_WS(' ', to_jsonb(p) ->> 'nombres', to_jsonb(p) ->> 'apellidos')), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'nombre'), '')
  )
  INTO v_email
  FROM public.profiles p
  WHERE p.id = COALESCE(v_uid, NEW.cancelled_by)
  LIMIT 1;

  IF NEW.estado = 'confirmed' THEN
    IF NOT public.is_admin() THEN
      RETURN NEW;
    END IF;
    v_action := 'ADMIN_CONFIRMED_RESERVATION';
    v_desc := 'Se confirmó la reserva del cubículo ' || v_cub_codigo || ' para el ' || v_fecha_ddmmyyyy || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'old_status', OLD.estado,
      'new_status', NEW.estado,
      'old_value', jsonb_build_object('estado', OLD.estado),
      'new_value', jsonb_build_object('estado', NEW.estado)
    );

  ELSIF NEW.estado = 'cancelled' THEN
    v_reason_es := public.format_cancellation_reason_es(NEW.cancellation_reason);

    IF v_actor_type = 'student' OR (v_actor_type = '' AND NOT public.is_admin()) THEN
      v_action := 'USER_CANCELLED_RESERVATION';
      v_desc := 'El estudiante canceló la reserva del cubículo ' || v_cub_codigo || ' para el ' || v_fecha_ddmmyyyy ||
                ' de ' || v_hora_inicio || ' a ' || v_hora_fin || ' (Motivo: ' || v_reason_es || ').';
    ELSE
      v_action := 'ADMIN_CANCELLED_RESERVATION';
      v_desc := 'Se canceló administrativamente la reserva del cubículo ' || v_cub_codigo || ' para el ' || v_fecha_ddmmyyyy ||
                ' de ' || v_hora_inicio || ' a ' || v_hora_fin || ' (Motivo: ' || v_reason_es || ').';
    END IF;

    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'old_status', OLD.estado,
      'new_status', NEW.estado,
      'old_value', jsonb_build_object('estado', OLD.estado),
      'new_value', jsonb_build_object('estado', NEW.estado, 'cancellation_reason', NEW.cancellation_reason),
      'reason', v_reason_es,
      'cancellation_reason', NEW.cancellation_reason,
      'cancellation_reason_label', v_reason_es,
      'cancelled_at', COALESCE(NEW.cancelled_at, NOW()),
      'cancelled_by', COALESCE(NEW.cancelled_by, v_uid)
    );
  ELSE
    RETURN NEW;
  END IF;

  INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
  VALUES (COALESCE(v_uid, NEW.cancelled_by), v_email, v_action, 'reservas', NEW.id::TEXT, v_details);

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_log_admin_reservas_activity ON public.reservas;
CREATE TRIGGER tr_log_admin_reservas_activity
  AFTER INSERT OR UPDATE OF estado ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.log_admin_reservas_activity();

-- 7. Actualizar log_admin_reservas_attendance_activity() para omitir codigo_validacion (HU043.7)
--    e incluir reserva_id, cubiculo_id, user_id y old_value / new_value (HU043.8)
CREATE OR REPLACE FUNCTION public.log_admin_reservas_attendance_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid          UUID := auth.uid();
  v_email        TEXT;
  v_cub_codigo   TEXT;
  v_student_name TEXT;
  v_hora_inicio  TEXT;
  v_hora_fin     TEXT;
  v_action       TEXT;
  v_desc         TEXT;
  v_details      JSONB;
BEGIN
  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

  -- A) Evento automático del sistema: No-Show
  IF OLD.no_show_at IS NULL AND NEW.no_show_at IS NOT NULL THEN
    SELECT COALESCE(
      NULLIF(TRIM(COALESCE(p.nombres, '') || ' ' || COALESCE(p.apellidos, '')), ''),
      p.nombre,
      p.codigo,
      'Estudiante'
    )
    INTO v_student_name
    FROM public.profiles p
    WHERE p.id = NEW.user_id
    LIMIT 1;

    v_action := 'SYSTEM_MARKED_RESERVATION_NO_SHOW';
    v_desc := 'Se marcó automáticamente como No-Show la reserva del cubículo ' || v_cub_codigo ||
              ' para el ' || TO_CHAR(NEW.fecha, 'DD/MM/YYYY') || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'estudiante', COALESCE(v_student_name, 'Estudiante'),
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'no_show_at', NEW.no_show_at,
      'old_value', jsonb_build_object('attendance_status', 'not_checked_in'),
      'new_value', jsonb_build_object('attendance_status', 'no_show', 'no_show_at', NEW.no_show_at)
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (NULL, 'SISTEMA', v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  IF NOT public.is_admin() THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(
    NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
    NULLIF(TRIM(to_jsonb(p) ->> 'nombre'), '')
  )
  INTO v_email
  FROM public.profiles p
  WHERE p.id = v_uid
  LIMIT 1;

  -- B) Transición de Check-in
  IF OLD.checked_in_at IS NULL AND NEW.checked_in_at IS NOT NULL THEN
    v_action := 'ADMIN_CHECKED_IN_RESERVATION';
    v_desc := 'Se registró el ingreso para la reserva del cubículo ' || v_cub_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'checked_in_at', NEW.checked_in_at,
      'old_value', jsonb_build_object('attendance_status', 'not_checked_in'),
      'new_value', jsonb_build_object('attendance_status', 'checked_in', 'checked_in_at', NEW.checked_in_at)
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  -- C) Transición de Check-out
  IF OLD.checked_out_at IS NULL AND NEW.checked_out_at IS NOT NULL THEN
    v_action := 'ADMIN_CHECKED_OUT_RESERVATION';
    v_desc := 'Se registró la salida para la reserva del cubículo ' || v_cub_codigo || '.';
    v_details := jsonb_build_object(
      'description', v_desc,
      'reserva_id', NEW.id,
      'reservation_id', NEW.id,
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'target_user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'checked_in_at', NEW.checked_in_at,
      'checked_out_at', NEW.checked_out_at,
      'old_value', jsonb_build_object('attendance_status', 'checked_in'),
      'new_value', jsonb_build_object('attendance_status', 'checked_out', 'checked_out_at', NEW.checked_out_at)
    );

    INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
    VALUES (v_uid, v_email, v_action, 'reservas', NEW.id::TEXT, v_details);
  END IF;

  RETURN NEW;
END;
$$;

-- 8. Actualizar promote_next_waitlist_candidate y claim_waitlist_slot para auditar
--    también SYSTEM_EXPIRED_WAITLIST_ENTRY cuando expira un turno notificado (HU043.5),
--    preservando íntegramente las protecciones de disponibilidad real HU027/HU033/HU034/HU040/HU042
--    mediante public.check_cubicle_unavailability(...)
CREATE OR REPLACE FUNCTION public.promote_next_waitlist_candidate(
  p_cubiculo_id UUID,
  p_fecha DATE,
  p_hora_inicio TIME DEFAULT NULL,
  p_hora_fin TIME DEFAULT NULL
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

  -- Serializar promociones por cubículo/fecha y sincronizar con bloqueos/mantenimientos del cubículo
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

  -- A) Expirar turnos notificados vencidos y registrar notificación + auditoría SYSTEM_EXPIRED_WAITLIST_ENTRY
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

  -- B) Evaluar candidatos en espera en estricto orden FIFO (created_at ASC, id ASC)
  FOR v_candidate IN
    SELECT
      w.id,
      w.user_id,
      w.cubiculo_id,
      w.fecha,
      w.hora_inicio,
      w.hora_fin
    FROM public.reservation_waitlist w
    WHERE w.cubiculo_id = p_cubiculo_id
      AND w.fecha = p_fecha
      AND w.status = 'waiting'
      AND (p_hora_inicio IS NULL OR p_hora_fin IS NULL OR (w.hora_inicio < p_hora_fin AND w.hora_fin > p_hora_inicio))
      AND ((w.fecha + w.hora_inicio) AT TIME ZONE 'America/El_Salvador') > v_now
    ORDER BY w.created_at ASC, w.id ASC
    FOR UPDATE SKIP LOCKED
  LOOP
    -- 1. Si el mismo intervalo [hora_inicio, hora_fin) ya resultó indisponible en este ciclo,
    --    omitir candidatos equivalentes sin repetir consultas de indisponibilidad.
    IF v_last_blocked_start IS NOT NULL
       AND v_last_blocked_end IS NOT NULL
       AND v_candidate.hora_inicio = v_last_blocked_start
       AND v_candidate.hora_fin = v_last_blocked_end THEN
      CONTINUE;
    END IF;

    -- 2. Verificar disponibilidad real del cubículo en el horario del candidato mediante
    --    el motor centralizado public.check_cubicle_unavailability (HU033/HU034/HU012):
    --    evalúa mantenimiento activo/programado (status <> 'cancelled'), bloqueo administrativo
    --    activo (status = 'active') y reservas activas ('pending', 'confirmed').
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

    -- 3. Verificar que no exista otro turno 'notified' vigente solapado (HU027)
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

    -- 4. Verificar que el estudiante candidato no tenga sanción o restricción activa (HU023 / HU042)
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

    -- 5. Promover candidato elegible (waiting -> notified)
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

CREATE OR REPLACE FUNCTION public.claim_waitlist_slot(
  p_waitlist_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid           UUID := auth.uid();
  v_now           TIMESTAMPTZ := NOW();
  v_claim_minutes INT;
  v_entry         RECORD;
  v_new_reserva   RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para reclamar tu turno.'
      USING ERRCODE = '42501';
  END IF;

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

  SELECT *
  INTO v_entry
  FROM public.reservation_waitlist w
  WHERE w.id = p_waitlist_id
  FOR UPDATE;

  IF NOT FOUND OR v_entry.id IS NULL THEN
    RAISE EXCEPTION 'waitlist_not_found: No se encontró la entrada en la lista de espera.'
      USING ERRCODE = 'P0002',
            DETAIL = 'waitlist_not_found';
  END IF;

  IF v_entry.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'waitlist_forbidden_owner: No tienes permiso para reclamar la entrada de otro estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'waitlist_forbidden_owner';
  END IF;

  IF v_entry.status = 'notified' AND v_entry.expires_at IS NOT NULL AND v_entry.expires_at <= v_now THEN
    PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

    UPDATE public.reservation_waitlist
    SET status = 'expired'
    WHERE id = v_entry.id
      AND status = 'notified';

    PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

    INSERT INTO public.notificaciones (
      user_id,
      waitlist_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_entry.user_id,
      v_entry.id,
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
      v_entry.id::TEXT,
      jsonb_build_object(
        'description', 'El turno notificado en lista de espera expiró automáticamente tras ' || v_claim_minutes || ' minutos sin reclamo.',
        'waitlist_id', v_entry.id,
        'user_id', v_entry.user_id,
        'target_user_id', v_entry.user_id,
        'cubiculo_id', v_entry.cubiculo_id,
        'fecha', v_entry.fecha,
        'hora_inicio', SUBSTRING(v_entry.hora_inicio::TEXT FROM 1 FOR 5),
        'hora_fin', SUBSTRING(v_entry.hora_fin::TEXT FROM 1 FOR 5),
        'old_status', 'notified',
        'new_status', 'expired',
        'old_value', jsonb_build_object('status', 'notified'),
        'new_value', jsonb_build_object('status', 'expired')
      )
    );

    PERFORM public.promote_next_waitlist_candidate(
      v_entry.cubiculo_id,
      v_entry.fecha,
      v_entry.hora_inicio,
      v_entry.hora_fin
    );

    RETURN jsonb_build_object(
      'success', false,
      'code', 'waitlist_claim_expired',
      'message', 'Tu turno de ' || v_claim_minutes || ' minutos en la lista de espera ha expirado.'
    );
  END IF;

  IF v_entry.status <> 'notified' THEN
    RAISE EXCEPTION 'waitlist_not_notified: Esta entrada aún no tiene un turno habilitado para reclamar.'
      USING ERRCODE = '23514',
            DETAIL = 'waitlist_not_notified';
  END IF;

  INSERT INTO public.reservas (
    user_id,
    cubiculo_id,
    fecha,
    hora_inicio,
    hora_fin,
    cantidad_estudiantes,
    motivo,
    estado
  )
  VALUES (
    v_uid,
    v_entry.cubiculo_id,
    v_entry.fecha,
    v_entry.hora_inicio,
    v_entry.hora_fin,
    COALESCE(v_entry.cantidad_estudiantes, 3),
    COALESCE(v_entry.motivo, 'Sesión desde lista de espera'),
    'pending'
  )
  RETURNING * INTO v_new_reserva;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'true', true);

  UPDATE public.reservation_waitlist
  SET status = 'converted',
      converted_reservation_id = v_new_reserva.id
  WHERE id = v_entry.id;

  PERFORM set_config('cubibook.waitlist_rpc_active', 'false', true);

  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'USER_CONVERTED_WAITLIST_TO_RESERVATION',
    'reservation_waitlist',
    v_entry.id::TEXT,
    jsonb_build_object(
      'description', 'El estudiante reclamó su turno de lista de espera y lo convirtió en reserva.',
      'waitlist_id', v_entry.id,
      'reservation_id', v_new_reserva.id,
      'cubiculo_id', v_entry.cubiculo_id,
      'fecha', v_entry.fecha,
      'hora_inicio', SUBSTRING(v_entry.hora_inicio::TEXT FROM 1 FOR 5),
      'hora_fin', SUBSTRING(v_entry.hora_fin::TEXT FROM 1 FOR 5),
      'old_status', 'notified',
      'new_status', 'converted',
      'old_value', jsonb_build_object('status', 'notified'),
      'new_value', jsonb_build_object('status', 'converted', 'converted_reservation_id', v_new_reserva.id)
    )
  );

  RETURN jsonb_build_object(
    'success', true,
    'waitlist_id', v_entry.id,
    'status', 'converted',
    'reservation', jsonb_build_object(
      'id', v_new_reserva.id,
      'user_id', v_new_reserva.user_id,
      'cubiculo_id', v_new_reserva.cubiculo_id,
      'fecha', v_new_reserva.fecha,
      'hora_inicio', SUBSTRING(v_new_reserva.hora_inicio::TEXT FROM 1 FOR 5),
      'hora_fin', SUBSTRING(v_new_reserva.hora_fin::TEXT FROM 1 FOR 5),
      'estado', v_new_reserva.estado,
      'codigo_validacion', v_new_reserva.codigo_validacion
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.claim_waitlist_slot(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_waitlist_slot(UUID) TO authenticated;

-- 9. RPC ADMINISTRATIVA DE AUDITORÍA AMPLIADA: public.get_admin_audit_logs (HU043.9 - HU043.23)
CREATE OR REPLACE FUNCTION public.get_admin_audit_logs(
  p_action     TEXT DEFAULT NULL,
  p_entity     TEXT DEFAULT NULL,
  p_actor_type TEXT DEFAULT NULL,
  p_user_id    UUID DEFAULT NULL,
  p_start_date DATE DEFAULT NULL,
  p_end_date   DATE DEFAULT NULL,
  p_search     TEXT DEFAULT NULL,
  p_limit      INT DEFAULT 50,
  p_offset     INT DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_clean_action     TEXT := NULLIF(UPPER(TRIM(COALESCE(p_action, ''))), '');
  v_clean_entity     TEXT := NULLIF(LOWER(TRIM(COALESCE(p_entity, ''))), '');
  v_clean_actor_type TEXT := NULLIF(LOWER(TRIM(COALESCE(p_actor_type, ''))), '');
  v_clean_search     TEXT := NULLIF(LOWER(TRIM(COALESCE(p_search, ''))), '');
  v_norm_entity      TEXT := NULL;
  v_total            INT := 0;
  v_user_actions     INT := 0;
  v_admin_actions    INT := 0;
  v_system_actions   INT := 0;
  v_logs             JSONB := '[]'::jsonb;
  v_returned         INT := 0;
BEGIN
  -- 1. Seguridad estricta: solo administradores autenticados (HU043.19)
  IF auth.uid() IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'audit_logs_forbidden: Acceso denegado. Solo los administradores pueden consultar la auditoría global del sistema.'
      USING ERRCODE = '42501',
            DETAIL = 'audit_logs_forbidden';
  END IF;

  -- 2. Validar paginación (1 <= limit <= 100, offset >= 0) (HU043.11)
  IF p_offset IS NULL OR p_offset < 0 THEN
    RAISE EXCEPTION 'audit_logs_invalid_offset: El desplazamiento (offset) no puede ser negativo.'
      USING ERRCODE = '22023',
            DETAIL = 'audit_logs_invalid_offset';
  END IF;

  IF p_limit IS NULL OR p_limit < 1 OR p_limit > 100 THEN
    RAISE EXCEPTION 'audit_logs_invalid_limit: El límite de registros por página debe estar entre 1 y 100.'
      USING ERRCODE = '22023',
            DETAIL = 'audit_logs_invalid_limit';
  END IF;

  -- 3. Validar rango de fechas
  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'audit_logs_invalid_date_range: La fecha final (%) no puede ser anterior a la fecha inicial (%).',
      p_end_date, p_start_date
      USING ERRCODE = '22007',
            DETAIL = 'audit_logs_invalid_date_range';
  END IF;

  -- 4. Normalizar filtros opcionales
  IF v_clean_action = 'ALL' THEN
    v_clean_action := NULL;
  END IF;

  IF v_clean_entity = 'all' THEN
    v_clean_entity := NULL;
  ELSIF v_clean_entity IS NOT NULL THEN
    v_norm_entity := public.normalize_activity_entity_key(v_clean_entity);
  END IF;

  IF v_clean_actor_type = 'all' THEN
    v_clean_actor_type := NULL;
  ELSIF v_clean_actor_type IS NOT NULL AND v_clean_actor_type NOT IN ('user', 'admin', 'system') THEN
    RAISE EXCEPTION 'audit_logs_invalid_actor_type: El tipo de actor debe ser user, admin o system.'
      USING ERRCODE = '22023',
            DETAIL = 'audit_logs_invalid_actor_type';
  END IF;

  -- 5. Calcular resumen y página solicitada sobre el conjunto filtrado en una sola consulta CTE
  WITH enriched AS (
    SELECT
      al.id,
      al.user_id,
      al.user_email,
      al.accion AS action,
      public.format_activity_action_label_es(al.accion) AS action_label,
      al.entidad AS entity,
      public.normalize_activity_entity_key(al.entidad) AS norm_entity,
      public.format_activity_entity_label_es(al.entidad) AS entity_label,
      al.entidad_id AS entity_id,
      public.get_activity_actor_type(al.accion, al.user_id, al.user_email) AS actor_type,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN NULL
        ELSE al.user_id
      END AS actor_id,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN 'SISTEMA'
        WHEN al.user_id IS NULL THEN 'Usuario eliminado'
        ELSE COALESCE(
          NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
          NULLIF(TRIM(p.nombre), ''),
          CASE
            WHEN p.id IS NULL THEN 'Usuario eliminado'
            WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'user' THEN 'Estudiante'
            ELSE 'Administrador'
          END
        )
      END AS actor_name,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN 'SISTEMA'
        WHEN al.user_id IS NULL THEN NULLIF(TRIM(COALESCE(al.user_email, '')), 'SISTEMA')
        ELSE COALESCE(
          NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
          NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
          NULLIF(TRIM(COALESCE(al.user_email, '')), 'SISTEMA')
        )
      END AS actor_email,
      COALESCE(
        NULLIF(TRIM(al.detalles ->> 'description'), ''),
        public.format_activity_action_label_es(al.accion)
      ) AS description,
      public.sanitize_activity_log_details(COALESCE(al.detalles, '{}'::jsonb)) AS details,
      al.created_at
    FROM public.activity_logs al
    LEFT JOIN public.profiles p ON p.id = al.user_id
  ),
  filtered AS (
    SELECT e.*
    FROM enriched e
    WHERE (v_clean_action IS NULL OR UPPER(e.action) = v_clean_action)
      AND (v_norm_entity IS NULL OR e.norm_entity = v_norm_entity)
      AND (v_clean_actor_type IS NULL OR e.actor_type = v_clean_actor_type)
      AND (
        p_user_id IS NULL
        OR e.actor_id = p_user_id
        OR (e.details ->> 'user_id') = p_user_id::TEXT
        OR (e.details ->> 'target_user_id') = p_user_id::TEXT
        OR (e.details ->> 'restricted_user_id') = p_user_id::TEXT
        OR (e.details ->> 'reporter_id') = p_user_id::TEXT
      )
      AND (p_start_date IS NULL OR (e.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (e.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date)
      AND (
        v_clean_search IS NULL
        OR LOWER(COALESCE(e.actor_name, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.actor_email, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.action, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.action_label, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity_label, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity_id, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.description, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.details ->> 'cubiculo_codigo', '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.details ->> 'codigo', '')) LIKE '%' || v_clean_search || '%'
      )
  )
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE f.actor_type = 'user')::INT,
    COUNT(*) FILTER (WHERE f.actor_type = 'admin')::INT,
    COUNT(*) FILTER (WHERE f.actor_type = 'system')::INT
  INTO
    v_total,
    v_user_actions,
    v_admin_actions,
    v_system_actions
  FROM filtered f;

  WITH enriched AS (
    SELECT
      al.id,
      al.user_id,
      al.user_email,
      al.accion AS action,
      public.format_activity_action_label_es(al.accion) AS action_label,
      al.entidad AS entity,
      public.normalize_activity_entity_key(al.entidad) AS norm_entity,
      public.format_activity_entity_label_es(al.entidad) AS entity_label,
      al.entidad_id AS entity_id,
      public.get_activity_actor_type(al.accion, al.user_id, al.user_email) AS actor_type,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN NULL
        ELSE al.user_id
      END AS actor_id,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN 'SISTEMA'
        WHEN al.user_id IS NULL THEN 'Usuario eliminado'
        ELSE COALESCE(
          NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
          NULLIF(TRIM(p.nombre), ''),
          CASE
            WHEN p.id IS NULL THEN 'Usuario eliminado'
            WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'user' THEN 'Estudiante'
            ELSE 'Administrador'
          END
        )
      END AS actor_name,
      CASE
        WHEN public.get_activity_actor_type(al.accion, al.user_id, al.user_email) = 'system' THEN 'SISTEMA'
        WHEN al.user_id IS NULL THEN NULLIF(TRIM(COALESCE(al.user_email, '')), 'SISTEMA')
        ELSE COALESCE(
          NULLIF(TRIM(to_jsonb(p) ->> 'email'), ''),
          NULLIF(TRIM(to_jsonb(p) ->> 'correo'), ''),
          NULLIF(TRIM(COALESCE(al.user_email, '')), 'SISTEMA')
        )
      END AS actor_email,
      COALESCE(
        NULLIF(TRIM(al.detalles ->> 'description'), ''),
        public.format_activity_action_label_es(al.accion)
      ) AS description,
      public.sanitize_activity_log_details(COALESCE(al.detalles, '{}'::jsonb)) AS details,
      al.created_at
    FROM public.activity_logs al
    LEFT JOIN public.profiles p ON p.id = al.user_id
  ),
  filtered AS (
    SELECT e.*
    FROM enriched e
    WHERE (v_clean_action IS NULL OR UPPER(e.action) = v_clean_action)
      AND (v_norm_entity IS NULL OR e.norm_entity = v_norm_entity)
      AND (v_clean_actor_type IS NULL OR e.actor_type = v_clean_actor_type)
      AND (
        p_user_id IS NULL
        OR e.actor_id = p_user_id
        OR (e.details ->> 'user_id') = p_user_id::TEXT
        OR (e.details ->> 'target_user_id') = p_user_id::TEXT
        OR (e.details ->> 'restricted_user_id') = p_user_id::TEXT
        OR (e.details ->> 'reporter_id') = p_user_id::TEXT
      )
      AND (p_start_date IS NULL OR (e.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (e.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date)
      AND (
        v_clean_search IS NULL
        OR LOWER(COALESCE(e.actor_name, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.actor_email, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.action, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.action_label, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity_label, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.entity_id, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.description, '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.details ->> 'cubiculo_codigo', '')) LIKE '%' || v_clean_search || '%'
        OR LOWER(COALESCE(e.details ->> 'codigo', '')) LIKE '%' || v_clean_search || '%'
      )
    ORDER BY e.created_at DESC, e.id DESC
    LIMIT p_limit
    OFFSET p_offset
  )
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', f.id,
          'actor_type', f.actor_type,
          'actor_id', f.actor_id,
          'actor_name', f.actor_name,
          'actor_email', f.actor_email,
          'action', f.action,
          'action_label', f.action_label,
          'entity', f.entity,
          'entity_label', f.entity_label,
          'entity_id', f.entity_id,
          'description', f.description,
          'details', f.details,
          'created_at', f.created_at
        )
        ORDER BY f.created_at DESC, f.id DESC
      ),
      '[]'::jsonb
    )
  INTO v_logs
  FROM filtered f;

  v_returned := jsonb_array_length(v_logs);

  RETURN jsonb_build_object(
    'summary', jsonb_build_object(
      'total', v_total,
      'user_actions', v_user_actions,
      'admin_actions', v_admin_actions,
      'system_actions', v_system_actions
    ),
    'pagination', jsonb_build_object(
      'limit', p_limit,
      'offset', p_offset,
      'returned', v_returned,
      'has_more', ((p_offset + v_returned) < v_total)
    ),
    'logs', v_logs
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_audit_logs(TEXT, TEXT, TEXT, UUID, DATE, DATE, TEXT, INT, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_audit_logs(TEXT, TEXT, TEXT, UUID, DATE, DATE, TEXT, INT, INT) TO authenticated;

NOTIFY pgrst, 'reload schema';

COMMIT;
