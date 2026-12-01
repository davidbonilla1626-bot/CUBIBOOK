-- =============================================================================
-- CUBIBOOK - HU039: GESTIÓN DE INCIDENCIAS
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu038_notificaciones_admin.sql.
-- Propósito:
--   1. Crear la tabla public.incidents para el reporte y seguimiento trazable
--      de incidencias operativas asociadas a un cubículo y/o a una reserva.
--   2. Imponer catálogos controlados:
--      - tipo: 'equipment_problem', 'cleanliness', 'access_problem',
--              'reservation_problem', 'infrastructure', 'other'
--      - prioridad: 'low', 'medium', 'high', 'critical' (default 'medium';
--                   el estudiante no decide prioridad crítica al crear)
--      - status: 'open', 'in_progress', 'resolved', 'closed'
--      - Transiciones válidas:
--        open -> in_progress
--        open -> resolved
--        in_progress -> resolved
--        resolved -> closed
--   3. Prohibir DELETE físico y garantizar inmutabilidad de campos de trazabilidad
--      (reporter_id, created_at, resolved_at, resolved_by) y de incidencias cerradas.
--   4. No alterar automáticamente cubiculos.estado al reportar una incidencia (HU039.18).
--   5. Proveer RPCs seguras SECURITY DEFINER:
--      - public.create_incident(p_cubiculo_id, p_reserva_id, p_tipo, p_titulo, p_descripcion)
--      - public.get_my_incidents()
--      - public.get_admin_incidents(p_status, p_prioridad, p_tipo, p_cubiculo_id)
--      - public.admin_manage_incident(p_incident_id, p_action, p_prioridad, p_assigned_to, p_resolution_note)
--   6. Integrar auditoría en public.activity_logs (HU016):
--      - USER_CREATED_INCIDENT
--      - ADMIN_ASSIGNED_INCIDENT
--      - ADMIN_CHANGED_INCIDENT_PRIORITY
--      - ADMIN_STARTED_INCIDENT
--      - ADMIN_RESOLVED_INCIDENT
--      - ADMIN_CLOSED_INCIDENT
--   7. Integrar notificaciones idempotentes en public.notificaciones (HU009/HU038):
--      - 'admin_incident_created' ("Nueva incidencia reportada" para administradores)
--      - 'incident_resolved'      ("Tu incidencia fue resuelta" para el estudiante)
--   8. Integrar con HU035 (sección incidents en get_admin_cubicle_history sin N+1)
--      y con HU036 (incidents_summary en get_admin_student_record).
-- =============================================================================

BEGIN;

-- 1. Tabla principal public.incidents (HU039.1 - HU039.4)
--    Todas las FKs (reporter_id, cubiculo_id, reserva_id, assigned_to, resolved_by)
--    usan ON DELETE SET NULL para preservar siempre el registro histórico de la
--    incidencia aunque posteriormente se elimine la cuenta del usuario o administrador.
CREATE TABLE IF NOT EXISTS public.incidents (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  reporter_id UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  cubiculo_id UUID NULL REFERENCES public.cubiculos(id) ON DELETE SET NULL,
  reserva_id UUID NULL REFERENCES public.reservas(id) ON DELETE SET NULL,
  tipo TEXT NOT NULL,
  titulo TEXT NOT NULL,
  descripcion TEXT NOT NULL,
  prioridad TEXT NOT NULL DEFAULT 'medium',
  status TEXT NOT NULL DEFAULT 'open',
  assigned_to UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  resolution_note TEXT NULL,
  resolved_at TIMESTAMPTZ NULL,
  resolved_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT incidents_tipo_check CHECK (
    tipo IN (
      'equipment_problem',
      'cleanliness',
      'access_problem',
      'reservation_problem',
      'infrastructure',
      'other'
    )
  ),
  CONSTRAINT incidents_prioridad_check CHECK (
    prioridad IN ('low', 'medium', 'high', 'critical')
  ),
  CONSTRAINT incidents_status_check CHECK (
    status IN ('open', 'in_progress', 'resolved', 'closed')
  ),
  CONSTRAINT incidents_titulo_check CHECK (
    LENGTH(TRIM(titulo)) >= 3
  ),
  CONSTRAINT incidents_descripcion_check CHECK (
    LENGTH(TRIM(descripcion)) >= 5
  ),
  CONSTRAINT incidents_resolution_check CHECK (
    (status NOT IN ('resolved', 'closed'))
    OR (
      NULLIF(TRIM(COALESCE(resolution_note, '')), '') IS NOT NULL
      AND resolved_at IS NOT NULL
    )
  )
);

-- Asegurar migración idempotente de reporter_id a NULL + ON DELETE SET NULL
-- y eliminación de incidents_target_required_check si la tabla ya existía
DO $$
BEGIN
  ALTER TABLE public.incidents
    DROP CONSTRAINT IF EXISTS incidents_target_required_check;

  ALTER TABLE public.incidents
    ALTER COLUMN reporter_id DROP NOT NULL;

  ALTER TABLE public.incidents
    DROP CONSTRAINT IF EXISTS incidents_reporter_id_fkey;

  ALTER TABLE public.incidents
    ADD CONSTRAINT incidents_reporter_id_fkey
    FOREIGN KEY (reporter_id)
    REFERENCES auth.users(id)
    ON DELETE SET NULL;
END $$;

CREATE INDEX IF NOT EXISTS idx_incidents_reporter_created
  ON public.incidents (reporter_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_incidents_cubiculo_created
  ON public.incidents (cubiculo_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_incidents_reserva
  ON public.incidents (reserva_id);

CREATE INDEX IF NOT EXISTS idx_incidents_status_prioridad_created
  ON public.incidents (status, prioridad, created_at DESC);

-- 2. Funciones auxiliares de formato en español para tipos, prioridades y estados
CREATE OR REPLACE FUNCTION public.format_incident_type_es(p_tipo TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_tipo, '')))
    WHEN 'equipment_problem' THEN 'Problema de equipo'
    WHEN 'cleanliness' THEN 'Limpieza'
    WHEN 'access_problem' THEN 'Problema de acceso'
    WHEN 'reservation_problem' THEN 'Problema con reserva'
    WHEN 'infrastructure' THEN 'Infraestructura'
    WHEN 'other' THEN 'Otro'
    ELSE 'Otro'
  END;
$$;

CREATE OR REPLACE FUNCTION public.format_incident_priority_es(p_prioridad TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_prioridad, '')))
    WHEN 'low' THEN 'Baja'
    WHEN 'medium' THEN 'Media'
    WHEN 'high' THEN 'Alta'
    WHEN 'critical' THEN 'Crítica'
    ELSE 'Media'
  END;
$$;

-- 3. RLS y privilegios de tabla en public.incidents (HU039.11)
ALTER TABLE public.incidents ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.incidents FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.incidents TO authenticated;

DROP POLICY IF EXISTS "incidents_select_own" ON public.incidents;
CREATE POLICY "incidents_select_own"
  ON public.incidents
  FOR SELECT
  TO authenticated
  USING (auth.uid() IS NOT NULL AND reporter_id IS NOT NULL AND auth.uid() = reporter_id);

DROP POLICY IF EXISTS "incidents_select_admin" ON public.incidents;
CREATE POLICY "incidents_select_admin"
  ON public.incidents
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- 4. Trigger de protección, transiciones de estado e inmutabilidad en public.incidents (HU039.4, HU039.8, HU039.10)
--    - Prohíbe TODO DELETE físico de public.incidents sin excepción.
--    - Permite exclusivamente las transiciones referenciales ON DELETE SET NULL
--      (UUID -> NULL) cuando el registro referenciado ya no existe en auth.users,
--      public.cubiculos o public.reservas.
--    - Bloquea cualquier cambio manual de reporter_id (UUID A -> UUID B, NULL -> UUID,
--      o UUID -> NULL si el usuario sigue existiendo).
CREATE OR REPLACE FUNCTION public.protect_incidents_lifecycle()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'incident_delete_forbidden: Operación no permitida. Las incidencias no pueden eliminarse físicamente.'
      USING ERRCODE = '42501',
            DETAIL = 'incident_delete_forbidden';
  END IF;

  -- En UPDATE, verificar primero si se trata exclusivamente de una transición referencial
  -- automática ON DELETE SET NULL disparada por PostgreSQL al eliminar un usuario, cubículo o reserva.
  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.tipo IS NOT DISTINCT FROM OLD.tipo
       AND NEW.titulo IS NOT DISTINCT FROM OLD.titulo
       AND NEW.descripcion IS NOT DISTINCT FROM OLD.descripcion
       AND NEW.prioridad IS NOT DISTINCT FROM OLD.prioridad
       AND NEW.status IS NOT DISTINCT FROM OLD.status
       AND NEW.resolution_note IS NOT DISTINCT FROM OLD.resolution_note
       AND NEW.resolved_at IS NOT DISTINCT FROM OLD.resolved_at
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       -- Ninguna FK puede cambiar a un UUID distinto ni pasar de NULL a UUID en esta transición referencial:
       AND (
         NEW.reporter_id IS NOT DISTINCT FROM OLD.reporter_id
         OR (OLD.reporter_id IS NOT NULL AND NEW.reporter_id IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.reporter_id))
       )
       AND (
         NEW.assigned_to IS NOT DISTINCT FROM OLD.assigned_to
         OR (OLD.assigned_to IS NOT NULL AND NEW.assigned_to IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.assigned_to))
       )
       AND (
         NEW.resolved_by IS NOT DISTINCT FROM OLD.resolved_by
         OR (OLD.resolved_by IS NOT NULL AND NEW.resolved_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.resolved_by))
       )
       AND (
         NEW.cubiculo_id IS NOT DISTINCT FROM OLD.cubiculo_id
         OR (OLD.cubiculo_id IS NOT NULL AND NEW.cubiculo_id IS NULL AND NOT EXISTS (SELECT 1 FROM public.cubiculos c WHERE c.id = OLD.cubiculo_id))
       )
       AND (
         NEW.reserva_id IS NOT DISTINCT FROM OLD.reserva_id
         OR (OLD.reserva_id IS NOT NULL AND NEW.reserva_id IS NULL AND NOT EXISTS (SELECT 1 FROM public.reservas r WHERE r.id = OLD.reserva_id))
       )
       AND (
         NEW.reporter_id IS DISTINCT FROM OLD.reporter_id
         OR NEW.assigned_to IS DISTINCT FROM OLD.assigned_to
         OR NEW.resolved_by IS DISTINCT FROM OLD.resolved_by
         OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
         OR NEW.reserva_id IS DISTINCT FROM OLD.reserva_id
       ) THEN
      RETURN NEW;
    END IF;
  END IF;

  IF current_setting('cubibook.incident_rpc_active', true) IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'incident_rpc_required: La creación y gestión de incidencias debe realizarse mediante las funciones oficiales.'
      USING ERRCODE = '42501',
            DETAIL = 'incident_rpc_required';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.reporter_id IS NULL THEN
      RAISE EXCEPTION 'incident_reporter_required: Toda incidencia nueva debe registrar el usuario reportante autenticado.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_reporter_required';
    END IF;

    IF NEW.cubiculo_id IS NULL AND NEW.reserva_id IS NULL THEN
      RAISE EXCEPTION 'incident_target_required: La incidencia debe estar asociada a un cubículo o a una reserva.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_target_required';
    END IF;

    IF NEW.status IS DISTINCT FROM 'open' THEN
      RAISE EXCEPTION 'incident_invalid_initial_status: Toda incidencia nueva debe crearse en estado open.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_initial_status';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- A) Una incidencia cerrada es completamente inmutable para operaciones de negocio (HU039.10)
    IF OLD.status = 'closed' THEN
      RAISE EXCEPTION 'incident_closed_immutable: Una incidencia cerrada es inmutable y no puede modificarse.'
        USING ERRCODE = '42501',
              DETAIL = 'incident_closed_immutable';
    END IF;

    -- B) Campos de origen inmutables siempre (prohíbe reporter_id A -> B, NULL -> UUID o UUID -> NULL manual)
    IF NEW.reporter_id IS DISTINCT FROM OLD.reporter_id
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.cubiculo_id IS DISTINCT FROM OLD.cubiculo_id
       OR NEW.reserva_id IS DISTINCT FROM OLD.reserva_id
       OR NEW.tipo IS DISTINCT FROM OLD.tipo
       OR NEW.titulo IS DISTINCT FROM OLD.titulo
       OR NEW.descripcion IS DISTINCT FROM OLD.descripcion THEN
      RAISE EXCEPTION 'incident_immutable_fields: Los datos de origen de la incidencia (reporter_id, cubículo, reserva, tipo, título, descripción, created_at) son inmutables.'
        USING ERRCODE = '42501',
              DETAIL = 'incident_immutable_fields';
    END IF;

    -- D) Si la incidencia ya estaba resuelta ('resolved'), los datos de resolución son inmutables y solo puede pasar a 'closed'
    IF OLD.status = 'resolved' THEN
      IF NEW.resolved_at IS DISTINCT FROM OLD.resolved_at
         OR NEW.resolved_by IS DISTINCT FROM OLD.resolved_by
         OR NEW.resolution_note IS DISTINCT FROM OLD.resolution_note
         OR NEW.prioridad IS DISTINCT FROM OLD.prioridad
         OR NEW.assigned_to IS DISTINCT FROM OLD.assigned_to
         OR NEW.status IS DISTINCT FROM 'closed' THEN
        RAISE EXCEPTION 'incident_invalid_transition: Una incidencia resuelta solo puede cerrarse (resolved -> closed) y sus datos de resolución son inmutables.'
          USING ERRCODE = '23514',
                DETAIL = 'incident_invalid_transition';
      END IF;
      RETURN NEW;
    END IF;

    -- E) Validar transiciones de estado permitidas desde 'open' e 'in_progress' (HU039.4):
    --    open -> open | in_progress | resolved
    --    in_progress -> in_progress | resolved
    IF OLD.status = 'open' AND NEW.status NOT IN ('open', 'in_progress', 'resolved') THEN
      RAISE EXCEPTION 'incident_invalid_transition: Transición de estado inválida (% -> %).', OLD.status, NEW.status
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    IF OLD.status = 'in_progress' AND NEW.status NOT IN ('in_progress', 'resolved') THEN
      RAISE EXCEPTION 'incident_invalid_transition: Transición de estado inválida (% -> %).', OLD.status, NEW.status
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    -- F) Si pasa a 'resolved', exigir resolution_note, resolved_at y resolved_by (HU039.9)
    IF NEW.status = 'resolved' THEN
      IF NULLIF(TRIM(COALESCE(NEW.resolution_note, '')), '') IS NULL
         OR NEW.resolved_at IS NULL
         OR NEW.resolved_by IS NULL THEN
        RAISE EXCEPTION 'incident_resolution_note_required: Para resolver una incidencia es obligatorio registrar la nota de resolución.'
          USING ERRCODE = '23514',
                DETAIL = 'incident_resolution_note_required';
      END IF;
    END IF;

    RETURN NEW;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_incidents ON public.incidents;
CREATE TRIGGER tr_protect_incidents
  BEFORE INSERT OR UPDATE OR DELETE ON public.incidents
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_incidents_lifecycle();

-- 5. Integración con public.notificaciones (HU009 / HU038 / HU039.13)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'notificaciones'
      AND column_name = 'incident_id'
  ) THEN
    ALTER TABLE public.notificaciones
      ADD COLUMN incident_id UUID NULL REFERENCES public.incidents(id) ON DELETE SET NULL;
  END IF;
END $$;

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
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

-- Índices únicos parciales para idempotencia estricta de notificaciones de incidencias
CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_admin_incident_tipo
  ON public.notificaciones (user_id, incident_id, tipo)
  WHERE incident_id IS NOT NULL
    AND tipo = 'admin_incident_created';

CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_student_incident_tipo
  ON public.notificaciones (user_id, incident_id, tipo)
  WHERE incident_id IS NOT NULL
    AND tipo = 'incident_resolved';

-- Actualizar trigger de inmutabilidad en public.notificaciones para proteger también incident_id
CREATE OR REPLACE FUNCTION public.protect_notificaciones_immutable_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id
     OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.reserva_id IS DISTINCT FROM OLD.reserva_id
     OR NEW.waitlist_id IS DISTINCT FROM OLD.waitlist_id
     OR NEW.restriction_id IS DISTINCT FROM OLD.restriction_id
     OR NEW.incident_id IS DISTINCT FROM OLD.incident_id
     OR NEW.tipo IS DISTINCT FROM OLD.tipo
     OR NEW.titulo IS DISTINCT FROM OLD.titulo
     OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
     OR NEW.reminder_key IS DISTINCT FROM OLD.reminder_key
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Operación no permitida: solo se puede actualizar el estado de lectura (leida) de la notificación.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

-- Función interna SECURITY DEFINER para distribuir notificación idempotente de nueva incidencia a todos los administradores
CREATE OR REPLACE FUNCTION public.notify_admins_incident_created(
  p_incident_id     UUID,
  p_titulo          TEXT,
  p_mensaje         TEXT,
  p_exclude_user_id UUID DEFAULT NULL
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_rec RECORD;
  v_inserted_count INT := 0;
  v_notif_id UUID;
BEGIN
  IF p_incident_id IS NULL THEN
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
      AND (p_exclude_user_id IS NULL OR ur.user_id <> p_exclude_user_id)
  LOOP
    v_notif_id := NULL;

    INSERT INTO public.notificaciones (
      user_id,
      incident_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      v_admin_rec.user_id,
      p_incident_id,
      'admin_incident_created',
      p_titulo,
      p_mensaje,
      false
    )
    ON CONFLICT (user_id, incident_id, tipo)
    WHERE incident_id IS NOT NULL
      AND tipo = 'admin_incident_created'
    DO NOTHING
    RETURNING id INTO v_notif_id;

    IF v_notif_id IS NOT NULL THEN
      v_inserted_count := v_inserted_count + 1;
    END IF;
  END LOOP;

  RETURN v_inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_admins_incident_created(UUID, TEXT, TEXT, UUID) FROM PUBLIC, anon, authenticated;

-- 6. RPC SEGURA PARA CREACIÓN DE INCIDENCIA POR ESTUDIANTE O USUARIO AUTENTICADO (HU039.5, HU039.6, HU039.7, HU039.12, HU039.13, HU039.18)
CREATE OR REPLACE FUNCTION public.create_incident(
  p_cubiculo_id UUID DEFAULT NULL,
  p_reserva_id  UUID DEFAULT NULL,
  p_tipo        TEXT DEFAULT NULL,
  p_titulo      TEXT DEFAULT NULL,
  p_descripcion TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid           UUID := auth.uid();
  v_now           TIMESTAMPTZ := NOW();
  v_clean_tipo    TEXT;
  v_clean_titulo  TEXT;
  v_clean_desc    TEXT;
  v_cubiculo_id   UUID := p_cubiculo_id;
  v_reserva       RECORD;
  v_cubiculo      RECORD;
  v_student_name  TEXT;
  v_student_code  TEXT;
  v_student_label TEXT;
  v_cub_label     TEXT;
  v_tipo_es       TEXT;
  v_created       RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para reportar una incidencia.'
      USING ERRCODE = '42501',
            DETAIL = 'unauthenticated';
  END IF;

  v_clean_tipo := LOWER(TRIM(COALESCE(p_tipo, '')));
  v_clean_titulo := TRIM(COALESCE(p_titulo, ''));
  v_clean_desc := TRIM(COALESCE(p_descripcion, ''));

  IF v_clean_tipo = '' OR v_clean_tipo NOT IN (
    'equipment_problem',
    'cleanliness',
    'access_problem',
    'reservation_problem',
    'infrastructure',
    'other'
  ) THEN
    RAISE EXCEPTION 'incident_invalid_type: Debes seleccionar un tipo de incidencia válido.'
      USING ERRCODE = '23514',
            DETAIL = 'incident_invalid_type';
  END IF;

  IF LENGTH(v_clean_titulo) < 3 THEN
    RAISE EXCEPTION 'incident_title_required: Debes ingresar un título descriptivo (mínimo 3 caracteres).'
      USING ERRCODE = '23514',
            DETAIL = 'incident_title_required';
  END IF;

  IF LENGTH(v_clean_desc) < 5 THEN
    RAISE EXCEPTION 'incident_description_required: Debes ingresar una descripción del problema (mínimo 5 caracteres).'
      USING ERRCODE = '23514',
            DETAIL = 'incident_description_required';
  END IF;

  IF v_clean_tipo = 'other' AND LENGTH(v_clean_desc) < 10 THEN
    RAISE EXCEPTION 'incident_description_too_short_for_other: Cuando seleccionas el tipo "Otro", debes proporcionar una descripción detallada (mínimo 10 caracteres).'
      USING ERRCODE = '23514',
            DETAIL = 'incident_description_too_short_for_other';
  END IF;

  IF p_cubiculo_id IS NULL AND p_reserva_id IS NULL THEN
    RAISE EXCEPTION 'incident_target_required: La incidencia debe estar asociada a un cubículo o a una reserva.'
      USING ERRCODE = '23514',
            DETAIL = 'incident_target_required';
  END IF;

  -- Si se indica reserva_id, verificar que exista, que pertenezca al estudiante y que coincida con cubiculo_id
  IF p_reserva_id IS NOT NULL THEN
    SELECT id, user_id, cubiculo_id, fecha, hora_inicio, hora_fin, estado
    INTO v_reserva
    FROM public.reservas r
    WHERE r.id = p_reserva_id;

    IF NOT FOUND OR v_reserva.id IS NULL THEN
      RAISE EXCEPTION 'reservation_not_found: No se encontró la reserva indicada.'
        USING ERRCODE = 'P0002',
              DETAIL = 'reservation_not_found';
    END IF;

    IF v_reserva.user_id IS DISTINCT FROM v_uid AND NOT public.is_admin() THEN
      RAISE EXCEPTION 'incident_forbidden_reservation_owner: Solo puedes reportar incidencias sobre tus propias reservas.'
        USING ERRCODE = '42501',
              DETAIL = 'incident_forbidden_reservation_owner';
    END IF;

    IF v_cubiculo_id IS NOT NULL AND v_cubiculo_id IS DISTINCT FROM v_reserva.cubiculo_id THEN
      RAISE EXCEPTION 'incident_reservation_cubicle_mismatch: El cubículo indicado no corresponde al cubículo de la reserva seleccionada.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_reservation_cubicle_mismatch';
    END IF;

    v_cubiculo_id := v_reserva.cubiculo_id;
  END IF;

  -- Validar que el cubículo exista en public.cubiculos
  SELECT id, codigo, nombre, estado
  INTO v_cubiculo
  FROM public.cubiculos c
  WHERE c.id = v_cubiculo_id;

  IF NOT FOUND OR v_cubiculo.id IS NULL THEN
    RAISE EXCEPTION 'cubicle_not_found: No se encontró el cubículo indicado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'cubicle_not_found';
  END IF;

  IF v_cubiculo.codigo IS NOT NULL AND TRIM(v_cubiculo.codigo) <> '' THEN
    v_cub_label := 'Cubículo ' || TRIM(v_cubiculo.codigo);
  ELSE
    v_cub_label := COALESCE(NULLIF(TRIM(v_cubiculo.nombre), ''), 'Cubículo');
  END IF;

  v_tipo_es := public.format_incident_type_es(v_clean_tipo);

  PERFORM set_config('cubibook.incident_rpc_active', 'true', true);

  -- Insertar incidencia con prioridad por defecto 'medium' y estado inicial 'open'
  -- (No modifica cubiculos.estado - HU039.18)
  INSERT INTO public.incidents (
    reporter_id,
    cubiculo_id,
    reserva_id,
    tipo,
    titulo,
    descripcion,
    prioridad,
    status,
    created_at,
    updated_at
  )
  VALUES (
    v_uid,
    v_cubiculo_id,
    p_reserva_id,
    v_clean_tipo,
    v_clean_titulo,
    v_clean_desc,
    'medium',
    'open',
    v_now,
    v_now
  )
  RETURNING * INTO v_created;

  PERFORM set_config('cubibook.incident_rpc_active', 'false', true);

  -- Registrar auditoría HU016: USER_CREATED_INCIDENT (HU039.12)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_uid,
    'USER_CREATED_INCIDENT',
    'incidents',
    v_created.id::TEXT,
    jsonb_build_object(
      'description', 'El estudiante reportó una incidencia en ' || v_cub_label || ' (' || v_tipo_es || ': ' || v_clean_titulo || ').',
      'incident_id', v_created.id,
      'reporter_id', v_uid,
      'user_id', v_uid,
      'cubiculo_id', v_cubiculo_id,
      'cubiculo_codigo', v_cubiculo.codigo,
      'reserva_id', p_reserva_id,
      'tipo', v_clean_tipo,
      'tipo_label', v_tipo_es,
      'titulo', v_clean_titulo,
      'prioridad', 'medium',
      'status', 'open'
    )
  );

  -- Notificar a todos los administradores: 'admin_incident_created' ("Nueva incidencia reportada") (HU039.13)
  BEGIN
    SELECT
      COALESCE(
        NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
        NULLIF(TRIM(p.nombre), ''),
        'Estudiante'
      ),
      COALESCE(
        NULLIF(TRIM(p.codigo), ''),
        NULLIF(TRIM(p.carnet), '')
      )
    INTO v_student_name, v_student_code
    FROM public.profiles p
    WHERE p.id = v_uid
    LIMIT 1;

    v_student_name := COALESCE(v_student_name, 'Estudiante');
    IF v_student_code IS NOT NULL AND v_student_code <> '' THEN
      v_student_label := v_student_name || ' (' || v_student_code || ')';
    ELSE
      v_student_label := v_student_name;
    END IF;

    PERFORM public.notify_admins_incident_created(
      v_created.id,
      'Nueva incidencia reportada',
      'El estudiante ' || v_student_label || ' reportó una incidencia en ' || v_cub_label ||
      ' (' || v_tipo_es || '): "' || v_clean_titulo || '".',
      v_uid
    );
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación administrativa para la incidencia %: %', v_created.id, SQLERRM;
  END;

  RETURN jsonb_build_object(
    'success', true,
    'id', v_created.id,
    'reporter_id', v_created.reporter_id,
    'cubiculo_id', v_created.cubiculo_id,
    'cubiculo_codigo', v_cubiculo.codigo,
    'cubiculo_nombre', v_cubiculo.nombre,
    'reserva_id', v_created.reserva_id,
    'tipo', v_created.tipo,
    'tipo_label', v_tipo_es,
    'titulo', v_created.titulo,
    'descripcion', v_created.descripcion,
    'prioridad', v_created.prioridad,
    'status', v_created.status,
    'created_at', v_created.created_at,
    'updated_at', v_created.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_incident(UUID, UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_incident(UUID, UUID, TEXT, TEXT, TEXT) TO authenticated;

-- 7. RPC SEGURA PARA QUE EL ESTUDIANTE CONSULTE SUS PROPIAS INCIDENCIAS (HU039.11, HU039.16)
CREATE OR REPLACE FUNCTION public.get_my_incidents()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid   UUID := auth.uid();
  v_items JSONB := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', i.id,
          'reporter_id', i.reporter_id,
          'cubiculo_id', i.cubiculo_id,
          'cubiculo_codigo', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(c.codigo, 'S/C')
          END,
          'cubiculo_nombre', CASE
            WHEN i.cubiculo_id IS NULL AND i.reserva_id IS NULL THEN 'Cubículo/reserva eliminados'
            WHEN i.cubiculo_id IS NULL THEN 'Cubículo eliminado'
            ELSE COALESCE(c.nombre, 'Cubículo')
          END,
          'edificio', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(b.nombre, c.ubicacion, 'Biblioteca Central')
          END,
          'piso', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(
              f.nombre,
              CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
              'Planta Principal'
            )
          END,
          'reserva_id', i.reserva_id,
          'reserva_fecha', r.fecha,
          'reserva_hora_inicio', CASE WHEN r.hora_inicio IS NOT NULL THEN SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5) ELSE NULL END,
          'reserva_hora_fin', CASE WHEN r.hora_fin IS NOT NULL THEN SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5) ELSE NULL END,
          'tipo', i.tipo,
          'tipo_label', public.format_incident_type_es(i.tipo),
          'titulo', i.titulo,
          'descripcion', i.descripcion,
          'prioridad', i.prioridad,
          'prioridad_label', public.format_incident_priority_es(i.prioridad),
          'status', i.status,
          'resolution_note', i.resolution_note,
          'resolved_at', i.resolved_at,
          'created_at', i.created_at,
          'updated_at', i.updated_at
        )
        ORDER BY i.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_items
  FROM public.incidents i
  LEFT JOIN public.cubiculos c ON c.id = i.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  LEFT JOIN public.reservas r ON r.id = i.reserva_id
  WHERE i.reporter_id = v_uid;

  RETURN v_items;
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_incidents() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_incidents() TO authenticated;

-- 8. RPC SEGURA PARA LISTADO Y FILTRADO ADMINISTRATIVO DE INCIDENCIAS (HU039.8, HU039.17)
CREATE OR REPLACE FUNCTION public.get_admin_incidents(
  p_status      TEXT DEFAULT 'all',
  p_prioridad   TEXT DEFAULT 'all',
  p_tipo        TEXT DEFAULT 'all',
  p_cubiculo_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_norm_status    TEXT := LOWER(TRIM(COALESCE(p_status, 'all')));
  v_norm_prioridad TEXT := LOWER(TRIM(COALESCE(p_prioridad, 'all')));
  v_norm_tipo      TEXT := LOWER(TRIM(COALESCE(p_tipo, 'all')));
  v_summary        JSONB;
  v_list           JSONB := '[]'::jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'admin_incidents_forbidden: Acceso denegado. Solo los administradores pueden consultar la gestión global de incidencias.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_incidents_forbidden';
  END IF;

  SELECT
    jsonb_build_object(
      'total', COUNT(*)::INT,
      'open', COUNT(*) FILTER (WHERE i.status = 'open')::INT,
      'in_progress', COUNT(*) FILTER (WHERE i.status = 'in_progress')::INT,
      'resolved', COUNT(*) FILTER (WHERE i.status = 'resolved')::INT,
      'closed', COUNT(*) FILTER (WHERE i.status = 'closed')::INT,
      'critical', COUNT(*) FILTER (WHERE i.prioridad = 'critical' AND i.status IN ('open', 'in_progress'))::INT,
      'high', COUNT(*) FILTER (WHERE i.prioridad = 'high' AND i.status IN ('open', 'in_progress'))::INT
    )
  INTO v_summary
  FROM public.incidents i;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', i.id,
          'reporter_id', i.reporter_id,
          'reporter_name', CASE
            WHEN i.reporter_id IS NULL THEN 'Usuario eliminado'
            ELSE COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', rp.nombres, rp.apellidos)), ''),
              NULLIF(TRIM(rp.nombre), ''),
              'Estudiante'
            )
          END,
          'reporter_email', CASE
            WHEN i.reporter_id IS NULL THEN NULL
            ELSE COALESCE(
              NULLIF(TRIM(rp.email), ''),
              NULLIF(TRIM(rp.correo), '')
            )
          END,
          'reporter_codigo', CASE
            WHEN i.reporter_id IS NULL THEN NULL
            ELSE COALESCE(
              NULLIF(TRIM(rp.codigo), ''),
              NULLIF(TRIM(rp.carnet), '')
            )
          END,
          'cubiculo_id', i.cubiculo_id,
          'cubiculo_codigo', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(c.codigo, 'S/C')
          END,
          'cubiculo_nombre', CASE
            WHEN i.cubiculo_id IS NULL AND i.reserva_id IS NULL THEN 'Cubículo/reserva eliminados'
            WHEN i.cubiculo_id IS NULL THEN 'Cubículo eliminado'
            ELSE COALESCE(c.nombre, 'Cubículo')
          END,
          'edificio', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(b.nombre, c.ubicacion, 'Biblioteca Central')
          END,
          'piso', CASE
            WHEN i.cubiculo_id IS NULL THEN NULL
            ELSE COALESCE(
              f.nombre,
              CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
              'Planta Principal'
            )
          END,
          'reserva_id', i.reserva_id,
          'reserva_fecha', r.fecha,
          'reserva_hora_inicio', CASE WHEN r.hora_inicio IS NOT NULL THEN SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5) ELSE NULL END,
          'reserva_hora_fin', CASE WHEN r.hora_fin IS NOT NULL THEN SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5) ELSE NULL END,
          'reserva_estado', r.estado,
          'tipo', i.tipo,
          'tipo_label', public.format_incident_type_es(i.tipo),
          'titulo', i.titulo,
          'descripcion', i.descripcion,
          'prioridad', i.prioridad,
          'prioridad_label', public.format_incident_priority_es(i.prioridad),
          'status', i.status,
          'assigned_to', i.assigned_to,
          'assigned_to_name', CASE
            WHEN i.assigned_to IS NOT NULL THEN COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', ap.nombres, ap.apellidos)), ''),
              NULLIF(TRIM(ap.nombre), ''),
              NULLIF(TRIM(ap.email), ''),
              'Administrador'
            )
            ELSE NULL
          END,
          'resolution_note', i.resolution_note,
          'resolved_at', i.resolved_at,
          'resolved_by', i.resolved_by,
          'resolved_by_name', CASE
            WHEN i.resolved_by IS NOT NULL THEN COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', resp.nombres, resp.apellidos)), ''),
              NULLIF(TRIM(resp.nombre), ''),
              NULLIF(TRIM(resp.email), ''),
              'Administrador'
            )
            ELSE NULL
          END,
          'created_at', i.created_at,
          'updated_at', i.updated_at
        )
        ORDER BY
          CASE i.status
            WHEN 'open' THEN 1
            WHEN 'in_progress' THEN 2
            WHEN 'resolved' THEN 3
            WHEN 'closed' THEN 4
            ELSE 5
          END ASC,
          CASE i.prioridad
            WHEN 'critical' THEN 1
            WHEN 'high' THEN 2
            WHEN 'medium' THEN 3
            WHEN 'low' THEN 4
            ELSE 5
          END ASC,
          i.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_list
  FROM public.incidents i
  LEFT JOIN public.profiles rp ON rp.id = i.reporter_id
  LEFT JOIN public.cubiculos c ON c.id = i.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  LEFT JOIN public.reservas r ON r.id = i.reserva_id
  LEFT JOIN public.profiles ap ON ap.id = i.assigned_to
  LEFT JOIN public.profiles resp ON resp.id = i.resolved_by
  WHERE (v_norm_status = 'all' OR v_norm_status = '' OR i.status = v_norm_status)
    AND (v_norm_prioridad = 'all' OR v_norm_prioridad = '' OR i.prioridad = v_norm_prioridad)
    AND (v_norm_tipo = 'all' OR v_norm_tipo = '' OR i.tipo = v_norm_tipo)
    AND (p_cubiculo_id IS NULL OR i.cubiculo_id = p_cubiculo_id);

  RETURN jsonb_build_object(
    'summary', COALESCE(
      v_summary,
      jsonb_build_object(
        'total', 0,
        'open', 0,
        'in_progress', 0,
        'resolved', 0,
        'closed', 0,
        'critical', 0,
        'high', 0
      )
    ),
    'incidents', v_list
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_incidents(TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_incidents(TEXT, TEXT, TEXT, UUID) TO authenticated;

-- 9. RPC SEGURA PARA GESTIÓN ADMINISTRATIVA DE UNA INCIDENCIA (HU039.8, HU039.9, HU039.10, HU039.12, HU039.13)
CREATE OR REPLACE FUNCTION public.admin_manage_incident(
  p_incident_id     UUID,
  p_action          TEXT,
  p_prioridad       TEXT DEFAULT NULL,
  p_assigned_to     UUID DEFAULT NULL,
  p_resolution_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid     UUID := auth.uid();
  v_now           TIMESTAMPTZ := NOW();
  v_clean_action  TEXT;
  v_clean_prio    TEXT;
  v_clean_note    TEXT;
  v_target_admin  UUID;
  v_is_target_adm BOOLEAN := FALSE;
  v_incident      RECORD;
  v_updated       RECORD;
  v_cub_codigo    TEXT;
  v_cub_nombre    TEXT;
  v_cub_label     TEXT;
  v_log_action    TEXT;
  v_log_desc      TEXT;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'admin_incident_forbidden: Acceso denegado. Solo un administrador puede gestionar incidencias.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_incident_forbidden';
  END IF;

  IF p_incident_id IS NULL THEN
    RAISE EXCEPTION 'invalid_parameters: Debes indicar el identificador de la incidencia.'
      USING ERRCODE = '22023',
            DETAIL = 'invalid_parameters';
  END IF;

  v_clean_action := LOWER(TRIM(COALESCE(p_action, '')));
  IF v_clean_action NOT IN ('assign', 'change_priority', 'start', 'in_progress', 'resolve', 'close') THEN
    RAISE EXCEPTION 'incident_invalid_action: La acción administrativa solicitada no es válida.'
      USING ERRCODE = '23514',
            DETAIL = 'incident_invalid_action';
  END IF;

  SELECT *
  INTO v_incident
  FROM public.incidents i
  WHERE i.id = p_incident_id
  FOR UPDATE;

  IF NOT FOUND OR v_incident.id IS NULL THEN
    RAISE EXCEPTION 'incident_not_found: No se encontró la incidencia solicitada.'
      USING ERRCODE = 'P0002',
            DETAIL = 'incident_not_found';
  END IF;

  IF v_incident.status = 'closed' THEN
    RAISE EXCEPTION 'incident_closed_immutable: Una incidencia cerrada es inmutable y no puede modificarse.'
      USING ERRCODE = '42501',
            DETAIL = 'incident_closed_immutable';
  END IF;

  IF v_incident.cubiculo_id IS NOT NULL THEN
    SELECT codigo, nombre
    INTO v_cub_codigo, v_cub_nombre
    FROM public.cubiculos c
    WHERE c.id = v_incident.cubiculo_id;
  END IF;

  IF v_cub_codigo IS NOT NULL AND TRIM(v_cub_codigo) <> '' THEN
    v_cub_label := 'Cubículo ' || TRIM(v_cub_codigo);
  ELSIF v_cub_nombre IS NOT NULL AND TRIM(v_cub_nombre) <> '' THEN
    v_cub_label := TRIM(v_cub_nombre);
  ELSIF v_incident.cubiculo_id IS NULL AND v_incident.reserva_id IS NULL THEN
    v_cub_label := 'Cubículo/reserva eliminados';
  ELSE
    v_cub_label := 'Cubículo';
  END IF;

  PERFORM set_config('cubibook.incident_rpc_active', 'true', true);

  -- A) ASIGNAR ADMINISTRADOR ('assign')
  IF v_clean_action = 'assign' THEN
    IF v_incident.status NOT IN ('open', 'in_progress') THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_transition: Solo se pueden asignar incidencias en estado open o in_progress.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    v_target_admin := COALESCE(p_assigned_to, v_admin_uid);

    SELECT COALESCE(
      BOOL_OR(
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('admin', 'administrador')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('admin', 'administrador')
      ),
      FALSE
    )
    INTO v_is_target_adm
    FROM public.user_roles ur
    WHERE ur.user_id = v_target_admin;

    IF NOT v_is_target_adm THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_assignee: El usuario asignado debe tener rol de administrador.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_assignee';
    END IF;

    UPDATE public.incidents
    SET assigned_to = v_target_admin,
        updated_at = v_now
    WHERE id = v_incident.id
    RETURNING * INTO v_updated;

    v_log_action := 'ADMIN_ASSIGNED_INCIDENT';
    v_log_desc := 'Se asignó la incidencia "' || v_incident.titulo || '" (' || v_cub_label || ') a administración.';

  -- B) CAMBIAR PRIORIDAD ('change_priority')
  ELSIF v_clean_action = 'change_priority' THEN
    IF v_incident.status NOT IN ('open', 'in_progress') THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_transition: Solo se puede cambiar la prioridad de incidencias abiertas o en atención.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    v_clean_prio := LOWER(TRIM(COALESCE(p_prioridad, '')));
    IF v_clean_prio NOT IN ('low', 'medium', 'high', 'critical') THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_priority: La prioridad indicada no es válida.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_priority';
    END IF;

    UPDATE public.incidents
    SET prioridad = v_clean_prio,
        updated_at = v_now
    WHERE id = v_incident.id
    RETURNING * INTO v_updated;

    v_log_action := 'ADMIN_CHANGED_INCIDENT_PRIORITY';
    v_log_desc := 'Se cambió la prioridad de la incidencia "' || v_incident.titulo || '" (' || v_cub_label || ') de ' ||
                  public.format_incident_priority_es(v_incident.prioridad) || ' a ' ||
                  public.format_incident_priority_es(v_clean_prio) || '.';

  -- C) INICIAR ATENCIÓN ('start' / 'in_progress': open -> in_progress)
  ELSIF v_clean_action IN ('start', 'in_progress') THEN
    IF v_incident.status <> 'open' THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_transition: Solo una incidencia en estado open puede pasar a in_progress (estado actual: %).', v_incident.status
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    UPDATE public.incidents
    SET status = 'in_progress',
        assigned_to = COALESCE(v_incident.assigned_to, v_admin_uid),
        updated_at = v_now
    WHERE id = v_incident.id
    RETURNING * INTO v_updated;

    v_log_action := 'ADMIN_STARTED_INCIDENT';
    v_log_desc := 'Se inició la atención de la incidencia "' || v_incident.titulo || '" (' || v_cub_label || ').';

  -- D) RESOLVER INCIDENCIA ('resolve': open | in_progress -> resolved)
  ELSIF v_clean_action = 'resolve' THEN
    IF v_incident.status NOT IN ('open', 'in_progress') THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_transition: Solo una incidencia en estado open o in_progress puede marcarse como resuelta (estado actual: %).', v_incident.status
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    v_clean_note := NULLIF(TRIM(COALESCE(p_resolution_note, '')), '');
    IF v_clean_note IS NULL THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_resolution_note_required: Debes ingresar una nota de resolución para resolver la incidencia.'
        USING ERRCODE = '23514',
              DETAIL = 'incident_resolution_note_required';
    END IF;

    UPDATE public.incidents
    SET status = 'resolved',
        assigned_to = COALESCE(v_incident.assigned_to, v_admin_uid),
        resolution_note = v_clean_note,
        resolved_at = v_now,
        resolved_by = v_admin_uid,
        updated_at = v_now
    WHERE id = v_incident.id
    RETURNING * INTO v_updated;

    v_log_action := 'ADMIN_RESOLVED_INCIDENT';
    v_log_desc := 'Se resolvió la incidencia "' || v_incident.titulo || '" (' || v_cub_label || ').';

  -- E) CERRAR INCIDENCIA ('close': resolved -> closed)
  ELSIF v_clean_action = 'close' THEN
    IF v_incident.status <> 'resolved' THEN
      PERFORM set_config('cubibook.incident_rpc_active', 'false', true);
      RAISE EXCEPTION 'incident_invalid_transition: Solo una incidencia previamente resuelta (resolved) puede cerrarse (estado actual: %).', v_incident.status
        USING ERRCODE = '23514',
              DETAIL = 'incident_invalid_transition';
    END IF;

    UPDATE public.incidents
    SET status = 'closed',
        updated_at = v_now
    WHERE id = v_incident.id
    RETURNING * INTO v_updated;

    v_log_action := 'ADMIN_CLOSED_INCIDENT';
    v_log_desc := 'Se cerró definitivamente la incidencia "' || v_incident.titulo || '" (' || v_cub_label || ').';
  END IF;

  PERFORM set_config('cubibook.incident_rpc_active', 'false', true);

  -- Registrar auditoría HU016 (HU039.12)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_uid,
    v_log_action,
    'incidents',
    v_updated.id::TEXT,
    jsonb_build_object(
      'description', v_log_desc,
      'incident_id', v_updated.id,
      'reporter_id', v_updated.reporter_id,
      'user_id', v_updated.reporter_id,
      'cubiculo_id', v_updated.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'reserva_id', v_updated.reserva_id,
      'old_status', v_incident.status,
      'new_status', v_updated.status,
      'old_prioridad', v_incident.prioridad,
      'new_prioridad', v_updated.prioridad,
      'assigned_to', v_updated.assigned_to,
      'resolution_note', v_updated.resolution_note,
      'resolved_at', v_updated.resolved_at,
      'resolved_by', v_updated.resolved_by
    )
  );

  -- Cuando la incidencia es resuelta y el usuario reportante sigue existiendo, notificarle de forma idempotente (HU039.13)
  IF v_clean_action = 'resolve'
     AND v_updated.reporter_id IS NOT NULL
     AND EXISTS (SELECT 1 FROM auth.users u WHERE u.id = v_updated.reporter_id) THEN
    BEGIN
      INSERT INTO public.notificaciones (
        user_id,
        incident_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        v_updated.reporter_id,
        v_updated.id,
        'incident_resolved',
        'Tu incidencia fue resuelta',
        'Tu incidencia "' || v_updated.titulo || '" en ' || v_cub_label ||
        ' fue resuelta por administración. Resolución: ' || v_updated.resolution_note,
        false
      )
      ON CONFLICT (user_id, incident_id, tipo)
      WHERE incident_id IS NOT NULL
        AND tipo = 'incident_resolved'
      DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'No se pudo generar la notificación de resolución para la incidencia %: %', v_updated.id, SQLERRM;
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'id', v_updated.id,
    'reporter_id', v_updated.reporter_id,
    'cubiculo_id', v_updated.cubiculo_id,
    'reserva_id', v_updated.reserva_id,
    'tipo', v_updated.tipo,
    'tipo_label', public.format_incident_type_es(v_updated.tipo),
    'titulo', v_updated.titulo,
    'descripcion', v_updated.descripcion,
    'prioridad', v_updated.prioridad,
    'prioridad_label', public.format_incident_priority_es(v_updated.prioridad),
    'status', v_updated.status,
    'assigned_to', v_updated.assigned_to,
    'resolution_note', v_updated.resolution_note,
    'resolved_at', v_updated.resolved_at,
    'resolved_by', v_updated.resolved_by,
    'created_at', v_updated.created_at,
    'updated_at', v_updated.updated_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_manage_incident(UUID, TEXT, TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_manage_incident(UUID, TEXT, TEXT, UUID, TEXT) TO authenticated;

-- 10. Ampliar public.get_admin_cubicle_history (HU035 + HU037 + HU039.14) para incluir incidencias del cubículo sin N+1
CREATE OR REPLACE FUNCTION public.get_admin_cubicle_history(
  p_cubiculo_id UUID,
  p_start_date  DATE DEFAULT NULL,
  p_end_date    DATE DEFAULT NULL,
  p_event_type  TEXT DEFAULT 'all'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                TIMESTAMPTZ := NOW();
  v_norm_type          TEXT;
  v_cubicle_obj        JSONB;
  v_resources          JSONB := '[]'::jsonb;
  v_total_res          INT := 0;
  v_pending_res        INT := 0;
  v_confirmed_res      INT := 0;
  v_completed_res      INT := 0;
  v_cancelled_res      INT := 0;
  v_no_show_res        INT := 0;
  v_reserved_hours     NUMERIC(10,2) := 0;
  v_maint_count        INT := 0;
  v_blocks_count       INT := 0;
  v_incidents_count    INT := 0;
  v_reservations_list  JSONB := '[]'::jsonb;
  v_maintenances_list  JSONB := '[]'::jsonb;
  v_admin_blocks_list  JSONB := '[]'::jsonb;
  v_incidents_list     JSONB := '[]'::jsonb;
  v_activity_list      JSONB := '[]'::jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'cubicle_history_forbidden: Acceso denegado. Solo los administradores pueden consultar el historial completo de un cubículo.'
      USING ERRCODE = '42501',
            DETAIL = 'cubicle_history_forbidden';
  END IF;

  IF p_cubiculo_id IS NULL THEN
    RAISE EXCEPTION 'cubicle_invalid_id: Debes proporcionar el identificador del cubículo.'
      USING ERRCODE = '22023';
  END IF;

  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'cubicle_history_invalid_date_range: La fecha final (%) no puede ser anterior a la fecha inicial (%).',
      p_end_date, p_start_date
      USING ERRCODE = '22007',
            DETAIL = 'cubicle_history_invalid_date_range';
  END IF;

  v_norm_type := LOWER(TRIM(COALESCE(p_event_type, 'all')));
  IF v_norm_type NOT IN (
    'all',
    'reservations', 'reservas',
    'maintenance', 'mantenimiento',
    'admin_block', 'bloqueo_administrativo', 'blocks',
    'incidents', 'incidencias',
    'activity', 'actividad', 'auditoria'
  ) THEN
    v_norm_type := 'all';
  END IF;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', res.id,
          'nombre', res.nombre,
          'icono', COALESCE(res.icono, 'Sparkles'),
          'descripcion', res.descripcion,
          'activo', COALESCE(res.activo, true)
        )
        ORDER BY res.nombre ASC
      ),
      '[]'::jsonb
    )
  INTO v_resources
  FROM public.cubicle_resources cr
  INNER JOIN public.resources res ON res.id = cr.resource_id
  WHERE cr.cubicle_id = p_cubiculo_id;

  SELECT
    jsonb_build_object(
      'id', c.id,
      'codigo', COALESCE(c.codigo, 'S/C'),
      'nombre', COALESCE(c.nombre, 'Cubículo'),
      'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
      'edificio_codigo', b.codigo,
      'building_id', c.building_id,
      'piso', COALESCE(
        f.nombre,
        CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
        'N/A'
      ),
      'piso_numero', f.numero,
      'floor_id', c.floor_id,
      'capacidad', c.capacidad,
      'estado', COALESCE(c.estado, 'available'),
      'ubicacion', c.ubicacion,
      'area', c.area,
      'descripcion', c.descripcion,
      'resources', v_resources
    )
  INTO v_cubicle_obj
  FROM public.cubiculos c
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE c.id = p_cubiculo_id;

  IF v_cubicle_obj IS NULL THEN
    RAISE EXCEPTION 'cubicle_not_found: No se encontró el cubículo solicitado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'cubicle_not_found';
  END IF;

  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE r.estado = 'pending')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'confirmed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'completed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'cancelled')::INT,
    COUNT(*) FILTER (WHERE r.no_show_at IS NOT NULL)::INT,
    COALESCE(
      ROUND(
        SUM(
          CASE
            WHEN r.estado IN ('pending', 'confirmed', 'completed')
                 AND r.hora_fin > r.hora_inicio
            THEN EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0
            ELSE 0
          END
        )::NUMERIC,
        2
      ),
      0
    )
  INTO
    v_total_res,
    v_pending_res,
    v_confirmed_res,
    v_completed_res,
    v_cancelled_res,
    v_no_show_res,
    v_reserved_hours
  FROM public.reservas r
  WHERE r.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  SELECT COUNT(*)::INT
  INTO v_maint_count
  FROM public.cubicle_maintenance m
  WHERE m.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR (m.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (m.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  SELECT COUNT(*)::INT
  INTO v_blocks_count
  FROM public.cubicle_admin_blocks b
  WHERE b.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR (b.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (b.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  SELECT COUNT(*)::INT
  INTO v_incidents_count
  FROM public.incidents inc
  WHERE inc.cubiculo_id = p_cubiculo_id
    AND (p_start_date IS NULL OR (inc.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (inc.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  IF v_norm_type IN ('all', 'reservations', 'reservas') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', r.id,
            'cubiculo_id', r.cubiculo_id,
            'user_id', r.user_id,
            'fecha', r.fecha,
            'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
            'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
            'estado', r.estado,
            'cantidad_estudiantes', r.cantidad_estudiantes,
            'motivo', r.motivo,
            'codigo_validacion', r.codigo_validacion,
            'checked_in_at', r.checked_in_at,
            'checked_out_at', r.checked_out_at,
            'no_show_at', r.no_show_at,
            'is_no_show', (r.no_show_at IS NOT NULL),
            'cancelled_at', r.cancelled_at,
            'cancelled_by', r.cancelled_by,
            'cancellation_reason', r.cancellation_reason,
            'cancellation_reason_label', CASE
              WHEN r.cancellation_reason IS NOT NULL THEN public.format_cancellation_reason_es(r.cancellation_reason)
              ELSE NULL
            END,
            'cancellation_note', r.cancellation_note,
            'cancelled_by_role', CASE
              WHEN r.estado = 'cancelled' THEN
                CASE
                  WHEN r.cancelled_by IS NOT NULL AND r.cancelled_by <> r.user_id THEN 'admin'
                  WHEN r.cancellation_reason IN ('policy_violation', 'operational_reason', 'administrative_decision', 'unconfirmed_timeout') THEN 'admin'
                  ELSE 'student'
                END
              ELSE NULL
            END,
            'duration_hours', CASE
              WHEN r.hora_fin > r.hora_inicio
              THEN ROUND((EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0)::NUMERIC, 2)
              ELSE 0
            END,
            'student_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
              NULLIF(TRIM(p.nombre), ''),
              'Estudiante'
            ),
            'student_email', COALESCE(
              NULLIF(TRIM(p.email), ''),
              NULLIF(TRIM(p.correo), '')
            ),
            'student_codigo', COALESCE(
              NULLIF(TRIM(p.codigo), ''),
              NULLIF(TRIM(p.carnet), '')
            ),
            'created_at', r.created_at
          )
          ORDER BY r.fecha DESC, r.hora_inicio DESC, r.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_reservations_list
    FROM public.reservas r
    LEFT JOIN public.profiles p ON p.id = r.user_id
    WHERE r.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR r.fecha >= p_start_date)
      AND (p_end_date IS NULL OR r.fecha <= p_end_date);
  END IF;

  IF v_norm_type IN ('all', 'maintenance', 'mantenimiento') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', m.id,
            'cubiculo_id', m.cubiculo_id,
            'start_at', m.start_at,
            'end_at', m.end_at,
            'motivo', m.motivo,
            'descripcion', m.descripcion,
            'status', m.status,
            'effective_status', public.get_effective_maintenance_status(m.status, m.start_at, m.end_at, v_now),
            'created_by', m.created_by,
            'created_by_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
              NULLIF(TRIM(p.nombre), ''),
              'Administrador'
            ),
            'created_at', m.created_at,
            'updated_at', m.updated_at,
            'cancelled_at', m.cancelled_at
          )
          ORDER BY m.start_at DESC, m.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_maintenances_list
    FROM public.cubicle_maintenance m
    LEFT JOIN public.profiles p ON p.id = m.created_by
    WHERE m.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR (m.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (m.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  IF v_norm_type IN ('all', 'admin_block', 'bloqueo_administrativo', 'blocks') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', b.id,
            'cubiculo_id', b.cubiculo_id,
            'start_at', b.start_at,
            'end_at', b.end_at,
            'motivo', b.motivo,
            'descripcion', b.descripcion,
            'status', b.status,
            'created_by', b.created_by,
            'created_by_name', COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
              NULLIF(TRIM(p.nombre), ''),
              'Administrador'
            ),
            'created_at', b.created_at,
            'cancelled_at', b.cancelled_at
          )
          ORDER BY b.start_at DESC, b.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_admin_blocks_list
    FROM public.cubicle_admin_blocks b
    LEFT JOIN public.profiles p ON p.id = b.created_by
    WHERE b.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR (b.end_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (b.start_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  IF v_norm_type IN ('all', 'incidents', 'incidencias') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', inc.id,
            'reporter_id', inc.reporter_id,
            'reporter_name', CASE
              WHEN inc.reporter_id IS NULL THEN 'Usuario eliminado'
              ELSE COALESCE(
                NULLIF(TRIM(CONCAT_WS(' ', rp.nombres, rp.apellidos)), ''),
                NULLIF(TRIM(rp.nombre), ''),
                'Estudiante'
              )
            END,
            'cubiculo_id', inc.cubiculo_id,
            'reserva_id', inc.reserva_id,
            'tipo', inc.tipo,
            'tipo_label', public.format_incident_type_es(inc.tipo),
            'titulo', inc.titulo,
            'descripcion', inc.descripcion,
            'prioridad', inc.prioridad,
            'prioridad_label', public.format_incident_priority_es(inc.prioridad),
            'status', inc.status,
            'assigned_to', inc.assigned_to,
            'resolution_note', inc.resolution_note,
            'resolved_at', inc.resolved_at,
            'resolved_by', inc.resolved_by,
            'created_at', inc.created_at,
            'updated_at', inc.updated_at
          )
          ORDER BY inc.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_incidents_list
    FROM public.incidents inc
    LEFT JOIN public.profiles rp ON rp.id = inc.reporter_id
    WHERE inc.cubiculo_id = p_cubiculo_id
      AND (p_start_date IS NULL OR (inc.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
      AND (p_end_date IS NULL OR (inc.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  IF v_norm_type IN ('all', 'activity', 'actividad', 'auditoria') THEN
    SELECT
      COALESCE(
        jsonb_agg(
          jsonb_build_object(
            'id', al.id,
            'user_id', al.user_id,
            'user_email', al.user_email,
            'accion', al.accion,
            'entidad', al.entidad,
            'entidad_id', al.entidad_id,
            'detalles', COALESCE(al.detalles, '{}'::jsonb),
            'created_at', al.created_at
          )
          ORDER BY al.created_at DESC
        ),
        '[]'::jsonb
      )
    INTO v_activity_list
    FROM public.activity_logs al
    WHERE (
      (LOWER(al.entidad) IN ('cubiculo', 'cubiculos') AND al.entidad_id = p_cubiculo_id::TEXT)
      OR (al.detalles ->> 'cubiculo_id' = p_cubiculo_id::TEXT)
      OR (al.detalles ->> 'cubicle_id' = p_cubiculo_id::TEXT)
    )
    AND (p_start_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
    AND (p_end_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);
  END IF;

  RETURN jsonb_build_object(
    'cubicle', v_cubicle_obj,
    'filters', jsonb_build_object(
      'start_date', p_start_date,
      'end_date', p_end_date,
      'event_type', v_norm_type,
      'timezone', 'America/El_Salvador'
    ),
    'summary', jsonb_build_object(
      'total_reservations', v_total_res,
      'pending', v_pending_res,
      'confirmed', v_confirmed_res,
      'completed', v_completed_res,
      'cancelled', v_cancelled_res,
      'no_show', v_no_show_res,
      'reserved_hours', v_reserved_hours,
      'maintenances_count', v_maint_count,
      'admin_blocks_count', v_blocks_count,
      'incidents_count', v_incidents_count
    ),
    'reservations', v_reservations_list,
    'maintenances', v_maintenances_list,
    'admin_blocks', v_admin_blocks_list,
    'incidents', v_incidents_list,
    'activity_logs', v_activity_list
  );
END;
$$;

-- 11. Ampliar public.get_admin_student_record (HU036 + HU037 + HU039.15) para incluir incidents_summary
CREATE OR REPLACE FUNCTION public.get_admin_student_record(
  p_user_id    UUID,
  p_start_date DATE DEFAULT NULL,
  p_end_date   DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now                   TIMESTAMPTZ := NOW();
  v_profile_json          JSONB;
  v_has_admin_role        BOOLEAN := FALSE;
  v_has_student_role      BOOLEAN := FALSE;
  v_role                  TEXT := NULL;
  v_student_obj           JSONB;
  v_total_res             INT := 0;
  v_pending_res           INT := 0;
  v_confirmed_res         INT := 0;
  v_completed_res         INT := 0;
  v_cancelled_res         INT := 0;
  v_no_show_res           INT := 0;
  v_checked_in_res        INT := 0;
  v_checked_out_res       INT := 0;
  v_reserved_hours        NUMERIC(10,2) := 0;
  v_active_res_count      INT := 0;
  v_active_res_list       JSONB := '[]'::jsonb;
  v_reservations_list     JSONB := '[]'::jsonb;
  v_restrictions_count    INT := 0;
  v_active_restriction    JSONB := NULL;
  v_restrictions_list     JSONB := '[]'::jsonb;
  v_waitlist_summary      JSONB := jsonb_build_object(
    'total', 0,
    'waiting', 0,
    'notified', 0,
    'converted', 0,
    'cancelled', 0,
    'expired', 0
  );
  v_incidents_summary     JSONB := jsonb_build_object(
    'total', 0,
    'open', 0,
    'in_progress', 0,
    'resolved', 0,
    'closed', 0
  );
  v_activity_list         JSONB := '[]'::jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'student_record_forbidden: Acceso denegado. Solo los administradores pueden consultar el expediente de un estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'student_record_forbidden';
  END IF;

  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'student_invalid_id: Debes proporcionar el identificador del usuario.'
      USING ERRCODE = '22023';
  END IF;

  IF p_start_date IS NOT NULL AND p_end_date IS NOT NULL AND p_end_date < p_start_date THEN
    RAISE EXCEPTION 'student_record_invalid_date_range: La fecha final (%) no puede ser anterior a la fecha inicial (%).',
      p_end_date, p_start_date
      USING ERRCODE = '22007',
            DETAIL = 'student_record_invalid_date_range';
  END IF;

  SELECT to_jsonb(p)
  INTO v_profile_json
  FROM public.profiles p
  WHERE p.id = p_user_id;

  IF v_profile_json IS NULL OR (v_profile_json ->> 'id') IS NULL THEN
    RAISE EXCEPTION 'student_not_found: No se encontró el estudiante solicitado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'student_not_found';
  END IF;

  SELECT
    COALESCE(
      BOOL_OR(
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('admin', 'administrador')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('admin', 'administrador')
      ),
      FALSE
    ),
    COALESCE(
      BOOL_OR(
        LOWER(TRIM(COALESCE(ur.role, ''))) IN ('student', 'estudiante')
        OR LOWER(TRIM(COALESCE(ur.rol, ''))) IN ('student', 'estudiante')
      ),
      FALSE
    )
  INTO v_has_admin_role, v_has_student_role
  FROM public.user_roles ur
  WHERE ur.user_id = p_user_id;

  IF v_has_admin_role OR NOT v_has_student_role THEN
    RAISE EXCEPTION 'student_record_target_not_student: El usuario solicitado no corresponde a un estudiante.'
      USING ERRCODE = '23514',
            DETAIL = 'student_record_target_not_student';
  END IF;

  v_role := 'student';

  v_student_obj := jsonb_build_object(
    'user_id', p_user_id,
    'nombre', COALESCE(
      NULLIF(TRIM(CONCAT_WS(' ', v_profile_json ->> 'nombres', v_profile_json ->> 'apellidos')), ''),
      NULLIF(TRIM(v_profile_json ->> 'nombre'), ''),
      NULLIF(TRIM(v_profile_json ->> 'full_name'), ''),
      'Estudiante'
    ),
    'nombres', NULLIF(TRIM(v_profile_json ->> 'nombres'), ''),
    'apellidos', NULLIF(TRIM(v_profile_json ->> 'apellidos'), ''),
    'email', COALESCE(
      NULLIF(TRIM(v_profile_json ->> 'email'), ''),
      NULLIF(TRIM(v_profile_json ->> 'correo'), '')
    ),
    'codigo', COALESCE(
      NULLIF(TRIM(v_profile_json ->> 'codigo'), ''),
      NULLIF(TRIM(v_profile_json ->> 'carnet'), ''),
      NULLIF(TRIM(v_profile_json ->> 'matricula'), '')
    ),
    'role', v_role,
    'created_at', v_profile_json -> 'created_at'
  );

  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE r.estado = 'pending')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'confirmed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'completed')::INT,
    COUNT(*) FILTER (WHERE r.estado = 'cancelled')::INT,
    COUNT(*) FILTER (WHERE r.no_show_at IS NOT NULL)::INT,
    COUNT(*) FILTER (WHERE r.checked_in_at IS NOT NULL)::INT,
    COUNT(*) FILTER (WHERE r.checked_out_at IS NOT NULL)::INT,
    COALESCE(
      ROUND(
        SUM(
          CASE
            WHEN r.estado IN ('pending', 'confirmed', 'completed')
                 AND r.hora_fin > r.hora_inicio
            THEN EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0
            ELSE 0
          END
        )::NUMERIC,
        2
      ),
      0
    )
  INTO
    v_total_res,
    v_pending_res,
    v_confirmed_res,
    v_completed_res,
    v_cancelled_res,
    v_no_show_res,
    v_checked_in_res,
    v_checked_out_res,
    v_reserved_hours
  FROM public.reservas r
  WHERE r.user_id = p_user_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  SELECT
    COUNT(*)::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'cubiculo_id', r.cubiculo_id,
          'cubiculo_codigo', COALESCE(c.codigo, 'S/C'),
          'cubiculo_nombre', COALESCE(c.nombre, 'Cubículo'),
          'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
          'piso', COALESCE(
            f.nombre,
            CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
            'N/A'
          ),
          'fecha', r.fecha,
          'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
          'estado', r.estado,
          'cantidad_estudiantes', r.cantidad_estudiantes,
          'motivo', r.motivo,
          'checked_in_at', r.checked_in_at,
          'checked_out_at', r.checked_out_at,
          'created_at', r.created_at
        )
        ORDER BY r.fecha ASC, r.hora_inicio ASC
      ),
      '[]'::jsonb
    )
  INTO v_active_res_count, v_active_res_list
  FROM public.reservas r
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.user_id = p_user_id
    AND r.estado IN ('pending', 'confirmed')
    AND ((r.fecha + r.hora_fin) AT TIME ZONE 'America/El_Salvador') > v_now;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'user_id', r.user_id,
          'cubiculo_id', r.cubiculo_id,
          'cubiculo_codigo', COALESCE(c.codigo, 'S/C'),
          'cubiculo_nombre', COALESCE(c.nombre, 'Cubículo'),
          'edificio', COALESCE(b.nombre, c.ubicacion, 'General'),
          'piso', COALESCE(
            f.nombre,
            CASE WHEN f.numero IS NOT NULL THEN 'Nivel ' || f.numero::TEXT ELSE NULL END,
            'N/A'
          ),
          'fecha', r.fecha,
          'hora_inicio', SUBSTRING(r.hora_inicio::TEXT FROM 1 FOR 5),
          'hora_fin', SUBSTRING(r.hora_fin::TEXT FROM 1 FOR 5),
          'estado', r.estado,
          'cantidad_estudiantes', r.cantidad_estudiantes,
          'motivo', r.motivo,
          'checked_in_at', r.checked_in_at,
          'checked_out_at', r.checked_out_at,
          'no_show_at', r.no_show_at,
          'is_no_show', (r.no_show_at IS NOT NULL),
          'cancelled_at', r.cancelled_at,
          'cancelled_by', r.cancelled_by,
          'cancellation_reason', r.cancellation_reason,
          'cancellation_reason_label', CASE
            WHEN r.cancellation_reason IS NOT NULL THEN public.format_cancellation_reason_es(r.cancellation_reason)
            ELSE NULL
          END,
          'cancellation_note', r.cancellation_note,
          'cancelled_by_role', CASE
            WHEN r.estado = 'cancelled' THEN
              CASE
                WHEN r.cancelled_by IS NOT NULL AND r.cancelled_by <> r.user_id THEN 'admin'
                WHEN r.cancellation_reason IN ('policy_violation', 'operational_reason', 'administrative_decision', 'unconfirmed_timeout') THEN 'admin'
                ELSE 'student'
              END
            ELSE NULL
          END,
          'duration_hours', CASE
            WHEN r.hora_fin > r.hora_inicio
            THEN ROUND((EXTRACT(EPOCH FROM (r.hora_fin - r.hora_inicio)) / 3600.0)::NUMERIC, 2)
            ELSE 0
          END,
          'created_at', r.created_at
        )
        ORDER BY r.fecha DESC, r.hora_inicio DESC, r.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_reservations_list
  FROM public.reservas r
  LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
  LEFT JOIN public.buildings b ON b.id = c.building_id
  LEFT JOIN public.floors f ON f.id = c.floor_id
  WHERE r.user_id = p_user_id
    AND (p_start_date IS NULL OR r.fecha >= p_start_date)
    AND (p_end_date IS NULL OR r.fecha <= p_end_date);

  SELECT
    COUNT(*)::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', ur.id,
          'user_id', ur.user_id,
          'reason', ur.reason,
          'source', ur.source,
          'no_show_count', ur.no_show_count,
          'starts_at', ur.starts_at,
          'ends_at', ur.ends_at,
          'created_at', ur.created_at,
          'is_active', (ur.starts_at <= v_now AND ur.ends_at > v_now)
        )
        ORDER BY ur.created_at DESC, ur.ends_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_restrictions_count, v_restrictions_list
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id;

  SELECT
    jsonb_build_object(
      'id', ur.id,
      'user_id', ur.user_id,
      'reason', ur.reason,
      'source', ur.source,
      'no_show_count', ur.no_show_count,
      'starts_at', ur.starts_at,
      'ends_at', ur.ends_at,
      'created_at', ur.created_at,
      'is_active', true
    )
  INTO v_active_restriction
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id
    AND ur.starts_at <= v_now
    AND ur.ends_at > v_now
  ORDER BY ur.ends_at DESC
  LIMIT 1;

  SELECT
    jsonb_build_object(
      'total', COUNT(*)::INT,
      'waiting', COUNT(*) FILTER (WHERE w.status = 'waiting')::INT,
      'notified', COUNT(*) FILTER (WHERE w.status = 'notified')::INT,
      'converted', COUNT(*) FILTER (WHERE w.status = 'converted')::INT,
      'cancelled', COUNT(*) FILTER (WHERE w.status = 'cancelled')::INT,
      'expired', COUNT(*) FILTER (WHERE w.status = 'expired')::INT
    )
  INTO v_waitlist_summary
  FROM public.reservation_waitlist w
  WHERE w.user_id = p_user_id;

  -- Resumen de incidencias reportadas por el estudiante (HU039.15)
  SELECT
    jsonb_build_object(
      'total', COUNT(*)::INT,
      'open', COUNT(*) FILTER (WHERE inc.status = 'open')::INT,
      'in_progress', COUNT(*) FILTER (WHERE inc.status = 'in_progress')::INT,
      'resolved', COUNT(*) FILTER (WHERE inc.status = 'resolved')::INT,
      'closed', COUNT(*) FILTER (WHERE inc.status = 'closed')::INT
    )
  INTO v_incidents_summary
  FROM public.incidents inc
  WHERE inc.reporter_id = p_user_id;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', al.id,
          'user_id', al.user_id,
          'user_email', al.user_email,
          'accion', al.accion,
          'entidad', al.entidad,
          'entidad_id', al.entidad_id,
          'detalles', COALESCE(al.detalles, '{}'::jsonb),
          'created_at', al.created_at
        )
        ORDER BY al.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_activity_list
  FROM public.activity_logs al
  WHERE (
    al.user_id = p_user_id
    OR (al.detalles ->> 'user_id' = p_user_id::TEXT)
    OR (al.detalles ->> 'reporter_id' = p_user_id::TEXT)
    OR (al.detalles ->> 'restricted_user_id' = p_user_id::TEXT)
    OR (al.detalles ->> 'notified_user_id' = p_user_id::TEXT)
    OR (
      LOWER(al.entidad) IN ('reserva', 'reservas')
      AND EXISTS (
        SELECT 1
        FROM public.reservas r
        WHERE r.id::TEXT = al.entidad_id
          AND r.user_id = p_user_id
      )
    )
  )
  AND (p_start_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE >= p_start_date)
  AND (p_end_date IS NULL OR (al.created_at AT TIME ZONE 'America/El_Salvador')::DATE <= p_end_date);

  RETURN jsonb_build_object(
    'student', v_student_obj,
    'filters', jsonb_build_object(
      'start_date', p_start_date,
      'end_date', p_end_date,
      'timezone', 'America/El_Salvador'
    ),
    'summary', jsonb_build_object(
      'total_reservations', v_total_res,
      'pending', v_pending_res,
      'confirmed', v_confirmed_res,
      'completed', v_completed_res,
      'cancelled', v_cancelled_res,
      'no_show', v_no_show_res,
      'checked_in_count', v_checked_in_res,
      'checked_out_count', v_checked_out_res,
      'reserved_hours', v_reserved_hours,
      'active_reservations_count', v_active_res_count,
      'restrictions_count', v_restrictions_count,
      'has_active_restriction', (v_active_restriction IS NOT NULL),
      'active_restriction', v_active_restriction
    ),
    'active_reservations', v_active_res_list,
    'reservations', v_reservations_list,
    'restrictions', v_restrictions_list,
    'waitlist_summary', v_waitlist_summary,
    'incidents_summary', v_incidents_summary,
    'activity_logs', v_activity_list
  );
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
