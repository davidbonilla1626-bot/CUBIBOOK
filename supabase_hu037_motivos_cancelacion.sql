-- =============================================================================
-- CUBIBOOK - HU037: MOTIVOS DE CANCELACIÓN DE RESERVAS
-- =============================================================================
-- Propósito:
--   1. Incorporar trazabilidad completa de cancelación en public.reservas sin
--      crear tablas adicionales ni alterar los 4 estados válidos de reservas.estado
--      ('pending', 'confirmed', 'cancelled', 'completed'):
--      - cancelled_at        TIMESTAMPTZ NULL
--      - cancelled_by        UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL
--      - cancellation_reason TEXT NULL
--      - cancellation_note   TEXT NULL
--   2. Imponer catálogo controlado de motivos de cancelación:
--      - Estudiante:
--        'change_of_plans', 'schedule_conflict', 'no_longer_needed',
--        'personal_reason', 'other'
--      - Administrador:
--        'policy_violation', 'operational_reason', 'administrative_decision',
--        'unconfirmed_timeout', 'other'
--      - Cuando el motivo es 'other', exigir cancellation_note obligatoria.
--      - No incluye cancelación automática por mantenimiento/bloqueo (HU033/HU034).
--   3. Proveer RPCs seguras SECURITY DEFINER:
--      - public.cancel_my_reservation(p_reserva_id UUID, p_reason TEXT, p_note TEXT DEFAULT NULL)
--      - public.admin_cancel_reservation(p_reserva_id UUID, p_reason TEXT, p_note TEXT DEFAULT NULL)
--   4. Garantizar inmutabilidad posterior a la cancelación y bloquear cancelaciones
--      directas desde cliente sin motivo mediante el trigger BEFORE INSERT OR UPDATE
--      tr_g_protect_reserva_cancellation_fields.
--   5. Preservar intacta la promoción automática FIFO de lista de espera (HU027)
--      mediante tr_reservas_release_slot_waitlist sin doble promoción.
--   6. Notificar al estudiante (HU009) indicando motivo público cuando la reserva
--      es cancelada por administración, sin exponer notas internas administrativas.
--   7. Registrar auditoría (HU016):
--      - USER_CANCELLED_RESERVATION
--      - ADMIN_CANCELLED_RESERVATION
--   8. Integrar motivo y actor de cancelación en Historial de Cubículo (HU035) y
--      Expediente del Estudiante (HU036).
-- =============================================================================

BEGIN;

-- 1. Agregar columnas de cancelación a public.reservas si no existen (HU037.1)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'cancelled_at'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN cancelled_at TIMESTAMPTZ NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'cancelled_by'
  ) THEN
    ALTER TABLE public.reservas
      ADD COLUMN cancelled_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'cancellation_reason'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN cancellation_reason TEXT NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'reservas' AND column_name = 'cancellation_note'
  ) THEN
    ALTER TABLE public.reservas ADD COLUMN cancellation_note TEXT NULL;
  END IF;
END $$;

-- 2. Constraint de motivos controlados en public.reservas (HU037.2)
ALTER TABLE public.reservas DROP CONSTRAINT IF EXISTS reservas_cancellation_reason_check;
ALTER TABLE public.reservas
  ADD CONSTRAINT reservas_cancellation_reason_check
  CHECK (
    cancellation_reason IS NULL
    OR cancellation_reason IN (
      'change_of_plans',
      'schedule_conflict',
      'no_longer_needed',
      'personal_reason',
      'policy_violation',
      'operational_reason',
      'administrative_decision',
      'unconfirmed_timeout',
      'other'
    )
  );

-- 3. Función auxiliar para traducir el código de motivo controlado a etiqueta legible en español
CREATE OR REPLACE FUNCTION public.format_cancellation_reason_es(p_reason TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_reason, '')))
    WHEN 'change_of_plans' THEN 'Cambio de planes'
    WHEN 'schedule_conflict' THEN 'Conflicto de horario'
    WHEN 'no_longer_needed' THEN 'Ya no necesito el cubículo'
    WHEN 'personal_reason' THEN 'Motivo personal'
    WHEN 'policy_violation' THEN 'Incumplimiento de normas de uso'
    WHEN 'operational_reason' THEN 'Motivo operativo de biblioteca'
    WHEN 'administrative_decision' THEN 'Disposición administrativa'
    WHEN 'unconfirmed_timeout' THEN 'Solicitud no confirmada / vencida'
    WHEN 'other' THEN 'Otro motivo'
    ELSE 'Motivo no especificado'
  END;
$$;

-- 4. Trigger BEFORE INSERT OR UPDATE tr_g_protect_reserva_cancellation_fields (HU037.5, HU037.6, HU037.13)
--    Orden alfabético BEFORE en public.reservas:
--    1° tr_a_check_user_reservation_restriction (HU023)
--    2° tr_b_check_user_active_reservation_limit (HU024)
--    3° tr_c_check_reservation_duration (HU025)
--    4° tr_d_check_reservation_advance (HU026)
--    5° tr_e_check_reservation_maintenance (HU033)
--    6° tr_f_check_reservation_admin_block (HU034)
--    7° tr_g_protect_reserva_cancellation_fields (HU037)
--    8° tr_check_reserva_capacity
--    9° tr_check_reserva_overlap (HU012)
--   10° tr_handle_reserva_codigo_validacion (HU019)
--   11° tr_protect_reserva_attendance_fields (HU021/HU022)
--   12° tr_restrict_student_reserva_update
CREATE OR REPLACE FUNCTION public.protect_reserva_cancellation_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_old_estado TEXT;
  v_new_estado TEXT;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_new_estado := LOWER(TRIM(COALESCE(NEW.estado, 'pending')));
    IF v_new_estado = 'cancelled'
       OR NEW.cancelled_at IS NOT NULL
       OR NEW.cancelled_by IS NOT NULL
       OR NEW.cancellation_reason IS NOT NULL
       OR NEW.cancellation_note IS NOT NULL THEN
      RAISE EXCEPTION 'cancellation_fields_forbidden: No se puede crear una reserva en estado cancelado ni establecer campos de cancelación al insertar.'
        USING ERRCODE = '42501',
              DETAIL = 'cancellation_fields_forbidden';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    v_old_estado := LOWER(TRIM(COALESCE(OLD.estado, '')));
    v_new_estado := LOWER(TRIM(COALESCE(NEW.estado, '')));

    -- A) Si la reserva YA estaba cancelada: todos los campos de cancelación y el estado son inmutables (HU037.6)
    IF v_old_estado = 'cancelled' THEN
      -- Permitir únicamente el ON DELETE SET NULL automático de FKs cuando un usuario se elimina de auth.users
      IF v_new_estado = 'cancelled'
         AND NEW.cancelled_at IS NOT DISTINCT FROM OLD.cancelled_at
         AND NEW.cancellation_reason IS NOT DISTINCT FROM OLD.cancellation_reason
         AND NEW.cancellation_note IS NOT DISTINCT FROM OLD.cancellation_note
         AND OLD.cancelled_by IS NOT NULL
         AND NEW.cancelled_by IS NULL
         AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.cancelled_by) THEN
        RETURN NEW;
      END IF;

      IF v_new_estado IS DISTINCT FROM 'cancelled'
         OR NEW.cancelled_at IS DISTINCT FROM OLD.cancelled_at
         OR NEW.cancelled_by IS DISTINCT FROM OLD.cancelled_by
         OR NEW.cancellation_reason IS DISTINCT FROM OLD.cancellation_reason
         OR NEW.cancellation_note IS DISTINCT FROM OLD.cancellation_note THEN
        RAISE EXCEPTION 'cancellation_immutable: Los datos de cancelación de una reserva son inmutables y no pueden modificarse.'
          USING ERRCODE = '42501',
                DETAIL = 'cancellation_immutable';
      END IF;

      RETURN NEW;
    END IF;

    -- B) Si la reserva pasa a estado 'cancelled' (OLD.estado <> 'cancelled' -> NEW.estado = 'cancelled')
    IF v_new_estado = 'cancelled' THEN
      IF v_old_estado NOT IN ('pending', 'confirmed') THEN
        RAISE EXCEPTION 'cancellation_invalid_status: Solo se pueden cancelar reservas en estado pendiente o confirmada.'
          USING ERRCODE = '23514',
                DETAIL = 'cancellation_invalid_status';
      END IF;

      IF current_setting('cubibook.cancellation_rpc_active', true) IS DISTINCT FROM 'true' THEN
        RAISE EXCEPTION 'cancellation_rpc_required: La cancelación de reservas debe realizarse indicando un motivo válido a través del flujo oficial.'
          USING ERRCODE = '42501',
                DETAIL = 'cancellation_rpc_required';
      END IF;

      IF NEW.cancelled_at IS NULL
         OR NEW.cancelled_by IS NULL
         OR NULLIF(TRIM(COALESCE(NEW.cancellation_reason, '')), '') IS NULL THEN
        RAISE EXCEPTION 'cancellation_reason_required: Debes proporcionar un motivo válido para cancelar la reserva.'
          USING ERRCODE = '23514',
                DETAIL = 'cancellation_reason_required';
      END IF;

      RETURN NEW;
    END IF;

    -- C) Si la reserva NO está en estado 'cancelled', los campos de cancelación deben permanecer NULL
    IF NEW.cancelled_at IS NOT NULL
       OR NEW.cancelled_by IS NOT NULL
       OR NEW.cancellation_reason IS NOT NULL
       OR NEW.cancellation_note IS NOT NULL THEN
      RAISE EXCEPTION 'cancellation_fields_forbidden: Los campos de cancelación solo pueden establecerse cuando la reserva pasa a estado cancelado.'
        USING ERRCODE = '42501',
              DETAIL = 'cancellation_fields_forbidden';
    END IF;

    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_g_protect_reserva_cancellation_fields ON public.reservas;
CREATE TRIGGER tr_g_protect_reserva_cancellation_fields
  BEFORE INSERT OR UPDATE ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_reserva_cancellation_fields();

-- 5. Actualizar restrict_student_reserva_update() para integrar los campos de cancelación controlados por RPC
CREATE OR REPLACE FUNCTION public.restrict_student_reserva_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  IF auth.uid() IS NULL
     AND current_setting('cubibook.hu019_backfill', true) = 'true'
     AND OLD.codigo_validacion IS NULL
     AND NEW.codigo_validacion IS NOT NULL
     AND NEW.user_id IS NOT DISTINCT FROM OLD.user_id
     AND NEW.cubiculo_id IS NOT DISTINCT FROM OLD.cubiculo_id
     AND NEW.fecha IS NOT DISTINCT FROM OLD.fecha
     AND NEW.hora_inicio IS NOT DISTINCT FROM OLD.hora_inicio
     AND NEW.hora_fin IS NOT DISTINCT FROM OLD.hora_fin
     AND NEW.cantidad_estudiantes IS NOT DISTINCT FROM OLD.cantidad_estudiantes
     AND NEW.motivo IS NOT DISTINCT FROM OLD.motivo
     AND NEW.estado IS NOT DISTINCT FROM OLD.estado
     AND NEW.checked_in_at IS NOT DISTINCT FROM OLD.checked_in_at
     AND NEW.checked_out_at IS NOT DISTINCT FROM OLD.checked_out_at
     AND NEW.checked_in_by IS NOT DISTINCT FROM OLD.checked_in_by
     AND NEW.checked_out_by IS NOT DISTINCT FROM OLD.checked_out_by
     AND NEW.no_show_at IS NOT DISTINCT FROM OLD.no_show_at
     AND NEW.cancelled_at IS NOT DISTINCT FROM OLD.cancelled_at
     AND NEW.cancelled_by IS NOT DISTINCT FROM OLD.cancelled_by
     AND NEW.cancellation_reason IS NOT DISTINCT FROM OLD.cancellation_reason
     AND NEW.cancellation_note IS NOT DISTINCT FROM OLD.cancellation_note THEN
    RETURN NEW;
  END IF;

  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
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
       OR NEW.codigo_validacion IS DISTINCT FROM OLD.codigo_validacion
       OR NEW.checked_in_at IS DISTINCT FROM OLD.checked_in_at
       OR NEW.checked_out_at IS DISTINCT FROM OLD.checked_out_at
       OR NEW.checked_in_by IS DISTINCT FROM OLD.checked_in_by
       OR NEW.checked_out_by IS DISTINCT FROM OLD.checked_out_by
       OR NEW.no_show_at IS DISTINCT FROM OLD.no_show_at
       OR NEW.estado <> 'cancelled' THEN
      RAISE EXCEPTION 'Operación no permitida: un estudiante únicamente puede cancelar su propia reserva (estado = cancelled).'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- 6. Actualizar enforce_activity_log_actor() (HU016) para permitir eventos de usuario, administrador y sistema sin perder trazabilidad
CREATE OR REPLACE FUNCTION public.enforce_activity_log_actor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
BEGIN
  IF NEW.accion IN (
    'SYSTEM_MARKED_RESERVATION_NO_SHOW',
    'SYSTEM_CREATED_NO_SHOW_RESTRICTION',
    'SYSTEM_NOTIFIED_WAITLIST_USER'
  ) THEN
    NEW.user_id := NULL;
    NEW.user_email := COALESCE(NULLIF(TRIM(NEW.user_email), ''), 'SISTEMA');
    NEW.created_at := COALESCE(NEW.created_at, NOW());
    RETURN NEW;
  END IF;

  IF v_uid IS NOT NULL THEN
    NEW.user_id := v_uid;

    SELECT COALESCE(
      NULLIF(TRIM(p.email), ''),
      NULLIF(TRIM(p.correo), ''),
      NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
      NULLIF(TRIM(p.nombre), '')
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

-- 7. Actualizar handle_reserva_notifications() (HU009 + HU037.8)
--    Cuando un administrador cancela una reserva, el estudiante recibe la notificación
--    'reservation_cancelled' con mensaje claro ("Tu reserva ... fue cancelada por administración")
--    y el motivo público en español, SIN exponer notas internas administrativas.
CREATE OR REPLACE FUNCTION public.handle_reserva_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_cub_codigo TEXT;
  v_cub_nombre TEXT;
  v_cub_label TEXT;
  v_fecha_es TEXT;
  v_hora_inicio TEXT;
  v_hora_fin TEXT;
  v_old_estado TEXT;
  v_new_estado TEXT;
  v_actor_type TEXT;
  v_reason_es TEXT;
  v_cancel_title TEXT;
  v_cancel_msg TEXT;
BEGIN
  BEGIN
    SELECT codigo, nombre
    INTO v_cub_codigo, v_cub_nombre
    FROM public.cubiculos
    WHERE id = NEW.cubiculo_id;

    IF v_cub_codigo IS NOT NULL AND TRIM(v_cub_codigo) <> '' THEN
      v_cub_label := 'Cubículo ' || TRIM(v_cub_codigo);
    ELSIF v_cub_nombre IS NOT NULL AND TRIM(v_cub_nombre) <> '' THEN
      v_cub_label := TRIM(v_cub_nombre);
    ELSE
      v_cub_label := 'Cubículo';
    END IF;

    v_fecha_es := public.format_fecha_es(NEW.fecha);
    v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
    v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);
    v_new_estado := LOWER(TRIM(COALESCE(NEW.estado, 'pending')));

    -- A) Creación de reserva
    IF TG_OP = 'INSERT' THEN
      INSERT INTO public.notificaciones (
        user_id,
        reserva_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        NEW.user_id,
        NEW.id,
        'reservation_created',
        'Reserva creada',
        'Tu reserva del ' || v_cub_label || ' para el ' || v_fecha_es || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || ' fue registrada correctamente.',
        false
      )
      ON CONFLICT (reserva_id, tipo)
      WHERE reserva_id IS NOT NULL
        AND tipo IN ('reservation_created', 'reservation_confirmed', 'reservation_cancelled')
      DO NOTHING;

    -- B) Cambio de estado de reserva (Confirmación o Cancelación)
    ELSIF TG_OP = 'UPDATE' THEN
      v_old_estado := LOWER(TRIM(COALESCE(OLD.estado, '')));

      IF v_old_estado IS DISTINCT FROM v_new_estado THEN
        IF v_new_estado IN ('confirmed', 'confirmada') AND v_old_estado NOT IN ('confirmed', 'confirmada') THEN
          INSERT INTO public.notificaciones (
            user_id,
            reserva_id,
            tipo,
            titulo,
            mensaje,
            leida
          )
          VALUES (
            NEW.user_id,
            NEW.id,
            'reservation_confirmed',
            'Reserva confirmada',
            'Tu reserva del ' || v_cub_label || ' ha sido confirmada.',
            false
          )
          ON CONFLICT (reserva_id, tipo)
          WHERE reserva_id IS NOT NULL
            AND tipo IN ('reservation_created', 'reservation_confirmed', 'reservation_cancelled')
          DO NOTHING;

        ELSIF v_new_estado IN ('cancelled', 'cancelada') AND v_old_estado NOT IN ('cancelled', 'cancelada') THEN
          v_actor_type := COALESCE(NULLIF(current_setting('cubibook.cancellation_actor', true), ''), '');
          v_reason_es := public.format_cancellation_reason_es(NEW.cancellation_reason);

          IF v_actor_type = 'admin'
             OR (NEW.cancelled_by IS NOT NULL AND NEW.cancelled_by IS DISTINCT FROM NEW.user_id)
             OR LOWER(TRIM(COALESCE(NEW.cancellation_reason, ''))) IN (
               'policy_violation', 'operational_reason', 'administrative_decision', 'unconfirmed_timeout'
             ) THEN
            v_cancel_title := 'Reserva cancelada por administración';
            IF NEW.cancellation_reason IS NOT NULL THEN
              v_cancel_msg := 'Tu reserva del ' || v_cub_label || ' del ' || v_fecha_es ||
                              ' fue cancelada por administración. Motivo: ' || v_reason_es || '.';
            ELSE
              v_cancel_msg := 'Tu reserva del ' || v_cub_label || ' del ' || v_fecha_es ||
                              ' fue cancelada por administración.';
            END IF;
          ELSE
            v_cancel_title := 'Reserva cancelada';
            IF NEW.cancellation_reason IS NOT NULL THEN
              v_cancel_msg := 'Tu reserva del ' || v_cub_label || ' del ' || v_fecha_es ||
                              ' fue cancelada. Motivo: ' || v_reason_es || '.';
            ELSE
              v_cancel_msg := 'Tu reserva del ' || v_cub_label || ' del ' || v_fecha_es || ' fue cancelada.';
            END IF;
          END IF;

          INSERT INTO public.notificaciones (
            user_id,
            reserva_id,
            tipo,
            titulo,
            mensaje,
            leida
          )
          VALUES (
            NEW.user_id,
            NEW.id,
            'reservation_cancelled',
            v_cancel_title,
            v_cancel_msg,
            false
          )
          ON CONFLICT (reserva_id, tipo)
          WHERE reserva_id IS NOT NULL
            AND tipo IN ('reservation_created', 'reservation_confirmed', 'reservation_cancelled')
          DO NOTHING;
        END IF;
      END IF;
    END IF;

  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación automática para la reserva %: %', NEW.id, SQLERRM;
  END;

  RETURN NEW;
END;
$$;

-- 8. Actualizar log_admin_reservas_activity() (HU016 + HU037.9)
--    Registra en public.activity_logs:
--    - ADMIN_CONFIRMED_RESERVATION (cuando admin confirma)
--    - ADMIN_CANCELLED_RESERVATION (cuando admin cancela con motivo)
--    - USER_CANCELLED_RESERVATION  (cuando el estudiante propietario cancela con motivo)
CREATE OR REPLACE FUNCTION public.log_admin_reservas_activity()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT;
  v_cub_codigo TEXT;
  v_fecha_ddmmyyyy TEXT;
  v_hora_inicio TEXT;
  v_hora_fin TEXT;
  v_actor_type TEXT;
  v_reason_es TEXT;
  v_action TEXT;
  v_desc TEXT;
  v_details JSONB;
BEGIN
  IF OLD.estado IS NOT DISTINCT FROM NEW.estado THEN
    RETURN NEW;
  END IF;

  v_actor_type := COALESCE(NULLIF(current_setting('cubibook.cancellation_actor', true), ''), '');

  SELECT COALESCE(NULLIF(TRIM(c.codigo), ''), c.nombre, 'Cubículo')
  INTO v_cub_codigo
  FROM public.cubiculos c
  WHERE c.id = NEW.cubiculo_id;

  v_cub_codigo := COALESCE(v_cub_codigo, 'Cubículo');
  v_fecha_ddmmyyyy := TO_CHAR(NEW.fecha, 'DD/MM/YYYY');
  v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
  v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

  SELECT COALESCE(
    NULLIF(TRIM(p.email), ''),
    NULLIF(TRIM(p.correo), ''),
    NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
    NULLIF(TRIM(p.nombre), '')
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
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'old_status', OLD.estado,
      'new_status', NEW.estado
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
      'cubiculo_id', NEW.cubiculo_id,
      'cubiculo_codigo', v_cub_codigo,
      'user_id', NEW.user_id,
      'fecha', NEW.fecha,
      'hora_inicio', v_hora_inicio,
      'hora_fin', v_hora_fin,
      'old_status', OLD.estado,
      'new_status', NEW.estado,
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

-- 9. RPC SEGURA PARA CANCELACIÓN POR ESTUDIANTE: public.cancel_my_reservation (HU037.3, HU037.5, HU037.7, HU037.13)
CREATE OR REPLACE FUNCTION public.cancel_my_reservation(
  p_reserva_id UUID,
  p_reason     TEXT,
  p_note       TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid          UUID := auth.uid();
  v_now          TIMESTAMPTZ := NOW();
  v_clean_reason TEXT;
  v_clean_note   TEXT;
  v_reserva      RECORD;
  v_updated      RECORD;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'unauthenticated: Debes iniciar sesión para cancelar una reserva.'
      USING ERRCODE = '42501',
            DETAIL = 'unauthenticated';
  END IF;

  IF p_reserva_id IS NULL THEN
    RAISE EXCEPTION 'invalid_parameters: Debes indicar el identificador de la reserva.'
      USING ERRCODE = '22023',
            DETAIL = 'invalid_parameters';
  END IF;

  v_clean_reason := LOWER(TRIM(COALESCE(p_reason, '')));
  v_clean_note := NULLIF(TRIM(COALESCE(p_note, '')), '');

  IF v_clean_reason = '' THEN
    RAISE EXCEPTION 'cancellation_reason_required: Debes seleccionar un motivo de cancelación.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_reason_required';
  END IF;

  IF v_clean_reason NOT IN (
    'change_of_plans',
    'schedule_conflict',
    'no_longer_needed',
    'personal_reason',
    'other'
  ) THEN
    RAISE EXCEPTION 'cancellation_invalid_reason: El motivo de cancelación seleccionado no es válido para estudiantes.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_invalid_reason';
  END IF;

  IF v_clean_reason = 'other' AND v_clean_note IS NULL THEN
    RAISE EXCEPTION 'cancellation_note_required_for_other: Debes ingresar una nota explicativa cuando seleccionas el motivo "Otro".'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_note_required_for_other';
  END IF;

  SELECT *
  INTO v_reserva
  FROM public.reservas r
  WHERE r.id = p_reserva_id
  FOR UPDATE;

  IF NOT FOUND OR v_reserva.id IS NULL THEN
    RAISE EXCEPTION 'reservation_not_found: No se encontró la reserva solicitada.'
      USING ERRCODE = 'P0002',
            DETAIL = 'reservation_not_found';
  END IF;

  -- Verificar propiedad: auth.uid() = reserva.user_id
  IF v_reserva.user_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'cancellation_forbidden_owner: No tienes permiso para cancelar la reserva de otro estudiante.'
      USING ERRCODE = '42501',
            DETAIL = 'cancellation_forbidden_owner';
  END IF;

  -- Validar estado actual permitido ('pending' o 'confirmed')
  IF LOWER(TRIM(COALESCE(v_reserva.estado, ''))) NOT IN ('pending', 'confirmed') THEN
    RAISE EXCEPTION 'cancellation_invalid_status: No es posible cancelar una reserva que ya se encuentra cancelada o completada.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_invalid_status';
  END IF;

  PERFORM set_config('cubibook.cancellation_rpc_active', 'true', true);
  PERFORM set_config('cubibook.cancellation_actor', 'student', true);

  -- Actualizar reserva: dispara automáticamente tr_reservas_release_slot_waitlist (HU027),
  -- tr_log_admin_reservas_activity (HU016 -> USER_CANCELLED_RESERVATION),
  -- tr_reservas_auto_notificaciones (HU009) y tr_reservas_admin_notifications (HU038).
  UPDATE public.reservas
  SET estado = 'cancelled',
      cancelled_at = v_now,
      cancelled_by = v_uid,
      cancellation_reason = v_clean_reason,
      cancellation_note = v_clean_note,
      updated_at = v_now
  WHERE id = v_reserva.id
  RETURNING * INTO v_updated;

  PERFORM set_config('cubibook.cancellation_rpc_active', 'false', true);
  PERFORM set_config('cubibook.cancellation_actor', '', true);

  RETURN jsonb_build_object(
    'success', true,
    'id', v_updated.id,
    'user_id', v_updated.user_id,
    'cubiculo_id', v_updated.cubiculo_id,
    'fecha', v_updated.fecha,
    'hora_inicio', SUBSTRING(v_updated.hora_inicio::TEXT FROM 1 FOR 5),
    'hora_fin', SUBSTRING(v_updated.hora_fin::TEXT FROM 1 FOR 5),
    'estado', v_updated.estado,
    'cancelled_at', v_updated.cancelled_at,
    'cancelled_by', v_updated.cancelled_by,
    'cancelled_by_role', 'student',
    'cancellation_reason', v_updated.cancellation_reason,
    'cancellation_reason_label', public.format_cancellation_reason_es(v_updated.cancellation_reason),
    'cancellation_note', v_updated.cancellation_note
  );
END;
$$;

REVOKE ALL ON FUNCTION public.cancel_my_reservation(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancel_my_reservation(UUID, TEXT, TEXT) TO authenticated;

-- 10. RPC SEGURA PARA CANCELACIÓN POR ADMINISTRADOR: public.admin_cancel_reservation (HU037.4, HU037.5, HU037.8, HU037.13)
CREATE OR REPLACE FUNCTION public.admin_cancel_reservation(
  p_reserva_id UUID,
  p_reason     TEXT,
  p_note       TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid    UUID := auth.uid();
  v_now          TIMESTAMPTZ := NOW();
  v_clean_reason TEXT;
  v_clean_note   TEXT;
  v_reserva      RECORD;
  v_updated      RECORD;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'admin_cancellation_forbidden: Acceso denegado. Solo un administrador puede ejecutar la cancelación administrativa.'
      USING ERRCODE = '42501',
            DETAIL = 'admin_cancellation_forbidden';
  END IF;

  IF p_reserva_id IS NULL THEN
    RAISE EXCEPTION 'invalid_parameters: Debes indicar el identificador de la reserva.'
      USING ERRCODE = '22023',
            DETAIL = 'invalid_parameters';
  END IF;

  v_clean_reason := LOWER(TRIM(COALESCE(p_reason, '')));
  v_clean_note := NULLIF(TRIM(COALESCE(p_note, '')), '');

  IF v_clean_reason = '' THEN
    RAISE EXCEPTION 'cancellation_reason_required: Debes seleccionar un motivo de cancelación administrativa.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_reason_required';
  END IF;

  IF v_clean_reason NOT IN (
    'policy_violation',
    'operational_reason',
    'administrative_decision',
    'unconfirmed_timeout',
    'other'
  ) THEN
    RAISE EXCEPTION 'cancellation_invalid_reason: El motivo de cancelación seleccionado no es válido para administración.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_invalid_reason';
  END IF;

  IF v_clean_reason = 'other' AND v_clean_note IS NULL THEN
    RAISE EXCEPTION 'cancellation_note_required_for_other: Debes ingresar una nota explicativa cuando seleccionas el motivo "Otro".'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_note_required_for_other';
  END IF;

  SELECT *
  INTO v_reserva
  FROM public.reservas r
  WHERE r.id = p_reserva_id
  FOR UPDATE;

  IF NOT FOUND OR v_reserva.id IS NULL THEN
    RAISE EXCEPTION 'reservation_not_found: No se encontró la reserva solicitada.'
      USING ERRCODE = 'P0002',
            DETAIL = 'reservation_not_found';
  END IF;

  IF LOWER(TRIM(COALESCE(v_reserva.estado, ''))) NOT IN ('pending', 'confirmed') THEN
    RAISE EXCEPTION 'cancellation_invalid_status: No es posible cancelar una reserva que ya se encuentra cancelada o completada.'
      USING ERRCODE = '23514',
            DETAIL = 'cancellation_invalid_status';
  END IF;

  PERFORM set_config('cubibook.cancellation_rpc_active', 'true', true);
  PERFORM set_config('cubibook.cancellation_actor', 'admin', true);

  -- Actualizar reserva registrando al administrador real (auth.uid()) sin suplantar al estudiante
  UPDATE public.reservas
  SET estado = 'cancelled',
      cancelled_at = v_now,
      cancelled_by = v_admin_uid,
      cancellation_reason = v_clean_reason,
      cancellation_note = v_clean_note,
      updated_at = v_now
  WHERE id = v_reserva.id
  RETURNING * INTO v_updated;

  PERFORM set_config('cubibook.cancellation_rpc_active', 'false', true);
  PERFORM set_config('cubibook.cancellation_actor', '', true);

  RETURN jsonb_build_object(
    'success', true,
    'id', v_updated.id,
    'user_id', v_updated.user_id,
    'cubiculo_id', v_updated.cubiculo_id,
    'fecha', v_updated.fecha,
    'hora_inicio', SUBSTRING(v_updated.hora_inicio::TEXT FROM 1 FOR 5),
    'hora_fin', SUBSTRING(v_updated.hora_fin::TEXT FROM 1 FOR 5),
    'estado', v_updated.estado,
    'cancelled_at', v_updated.cancelled_at,
    'cancelled_by', v_updated.cancelled_by,
    'cancelled_by_role', 'admin',
    'cancellation_reason', v_updated.cancellation_reason,
    'cancellation_reason_label', public.format_cancellation_reason_es(v_updated.cancellation_reason),
    'cancellation_note', v_updated.cancellation_note
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_cancel_reservation(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_cancel_reservation(UUID, TEXT, TEXT) TO authenticated;

-- 11. Ampliar public.get_admin_cubicle_history (HU035 + HU037.10) para exponer motivos y actor de cancelación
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
  v_reservations_list  JSONB := '[]'::jsonb;
  v_maintenances_list  JSONB := '[]'::jsonb;
  v_admin_blocks_list  JSONB := '[]'::jsonb;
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
      'admin_blocks_count', v_blocks_count
    ),
    'reservations', v_reservations_list,
    'maintenances', v_maintenances_list,
    'admin_blocks', v_admin_blocks_list,
    'activity_logs', v_activity_list
  );
END;
$$;

-- 12. Ampliar public.get_admin_student_record (HU036 + HU037.10) para exponer motivos y actor de cancelación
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
    'activity_logs', v_activity_list
  );
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
