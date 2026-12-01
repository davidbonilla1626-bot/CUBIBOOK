-- =============================================================================
-- CUBIBOOK - HU038: NOTIFICACIONES PARA ADMINISTRADORES
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente supabase_hu037_motivos_cancelacion.sql
--   (y las migraciones previas HU009, HU011, HU022, HU023, HU027).
-- Propósito:
--   1. Reutilizar íntegramente la tabla public.notificaciones (HU009) sin crear
--      tablas paralelas (admin_notifications).
--   2. Identificar destinatarios administradores desde la fuente canónica real
--      public.user_roles (columnas user_id, role, rol).
--   3. Notificar automáticamente a cada administrador sobre los 4 eventos
--      operativos clave del sistema:
--      - 'admin_reservation_created'   (Nueva reserva creada por estudiante)
--      - 'admin_reservation_cancelled' (Reserva cancelada por estudiante con motivo HU037)
--      - 'admin_no_show'               (Inasistencia No-Show detectada por HU022)
--      - 'admin_restriction_created'   (Restricción temporal automática aplicada por HU023)
--      (Nota de diseño HU038.10: se excluyen avisos redundantes cuando un
--       administrador cancela una reserva o gestiona mantenimientos/bloqueos
--       para evitar ruido operativo y auto-notificaciones).
--   4. Garantizar idempotencia estricta mediante índices únicos parciales por
--      (user_id, reserva_id, tipo) y (user_id, restriction_id, tipo) con
--      ON CONFLICT DO NOTHING, evitando duplicados ante reintentos de cron o triggers.
--   5. Preservar aislamiento RLS estricto:
--      - SELECT y UPDATE en public.notificaciones mantienen auth.uid() = user_id
--        (un estudiante jamás lee notificaciones admin y el Admin A no lee la
--         bandeja personal del Admin B).
--      - Se revoca INSERT y DELETE directo desde roles de cliente (anon, authenticated);
--        toda notificación se genera exclusivamente desde triggers/funciones
--        SECURITY DEFINER en PostgreSQL.
-- =============================================================================

BEGIN;

-- 1. Agregar columna opcional restriction_id a public.notificaciones para trazabilidad e idempotencia con HU023
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'notificaciones'
      AND column_name = 'restriction_id'
  ) THEN
    ALTER TABLE public.notificaciones
      ADD COLUMN restriction_id UUID NULL REFERENCES public.user_reservation_restrictions(id) ON DELETE SET NULL;
  END IF;
END $$;

-- 2. Ampliar constraint notificaciones_tipo_check conservando todos los tipos de HU009, HU011 y HU027 (HU038.4)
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
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

-- 3. Índices únicos parciales para idempotencia estricta de notificaciones administrativas (HU038.5)
CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_admin_reserva_tipo
  ON public.notificaciones (user_id, reserva_id, tipo)
  WHERE reserva_id IS NOT NULL
    AND tipo IN (
      'admin_reservation_created',
      'admin_reservation_cancelled',
      'admin_no_show'
    );

CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_admin_restriction_tipo
  ON public.notificaciones (user_id, restriction_id, tipo)
  WHERE restriction_id IS NOT NULL
    AND tipo = 'admin_restriction_created';

-- 4. Actualizar trigger de inmutabilidad en public.notificaciones para proteger también waitlist_id y restriction_id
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

-- 5. Endurecer RLS y privilegios en public.notificaciones (HU038.13, HU038.14):
--    - SELECT: exclusivamente auth.uid() = user_id (cada admin o estudiante lee solo su propia bandeja).
--    - UPDATE: exclusivamente auth.uid() = user_id (solo columna leida).
--    - INSERT / DELETE: revocados para clientes directos (anon, authenticated); solo triggers/RPCs SECURITY DEFINER insertan.
ALTER TABLE public.notificaciones ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, DELETE ON TABLE public.notificaciones FROM PUBLIC, anon, authenticated;
GRANT SELECT, UPDATE ON TABLE public.notificaciones TO authenticated;

DROP POLICY IF EXISTS "notificaciones_insert_policy" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_insert_admin_only" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_delete_own" ON public.notificaciones;

DROP POLICY IF EXISTS "notificaciones_select_own" ON public.notificaciones;
CREATE POLICY "notificaciones_select_own"
  ON public.notificaciones
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "notificaciones_update_own" ON public.notificaciones;
CREATE POLICY "notificaciones_update_own"
  ON public.notificaciones
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

-- 6. Función interna SECURITY DEFINER para distribuir de forma idempotente una notificación a todos los administradores
--    registrados en public.user_roles (HU038.2, HU038.5, HU038.12)
CREATE OR REPLACE FUNCTION public.notify_all_admins_event(
  p_tipo            TEXT,
  p_titulo          TEXT,
  p_mensaje         TEXT,
  p_reserva_id      UUID DEFAULT NULL,
  p_restriction_id  UUID DEFAULT NULL,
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

    IF p_reserva_id IS NOT NULL AND p_tipo IN ('admin_reservation_created', 'admin_reservation_cancelled', 'admin_no_show') THEN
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
      )
      ON CONFLICT (user_id, reserva_id, tipo)
      WHERE reserva_id IS NOT NULL
        AND tipo IN ('admin_reservation_created', 'admin_reservation_cancelled', 'admin_no_show')
      DO NOTHING
      RETURNING id INTO v_notif_id;

    ELSIF p_restriction_id IS NOT NULL AND p_tipo = 'admin_restriction_created' THEN
      INSERT INTO public.notificaciones (
        user_id,
        restriction_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        v_admin_rec.user_id,
        p_restriction_id,
        p_tipo,
        p_titulo,
        p_mensaje,
        false
      )
      ON CONFLICT (user_id, restriction_id, tipo)
      WHERE restriction_id IS NOT NULL
        AND tipo = 'admin_restriction_created'
      DO NOTHING
      RETURNING id INTO v_notif_id;
    END IF;

    IF v_notif_id IS NOT NULL THEN
      v_inserted_count := v_inserted_count + 1;
    END IF;
  END LOOP;

  RETURN v_inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_all_admins_event(TEXT, TEXT, TEXT, UUID, UUID, UUID) FROM PUBLIC, anon, authenticated;

-- 7. Trigger SECURITY DEFINER en public.reservas para generar notificaciones administrativas de:
--    - Nueva reserva creada (admin_reservation_created) (HU038.6)
--    - Cancelación de reserva por estudiante con motivo (admin_reservation_cancelled) (HU038.7)
--    - Inasistencia No-Show detectada (admin_no_show) (HU038.8)
CREATE OR REPLACE FUNCTION public.handle_admin_reserva_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_cub_codigo    TEXT;
  v_cub_nombre    TEXT;
  v_cub_label     TEXT;
  v_student_name  TEXT;
  v_student_code  TEXT;
  v_student_label TEXT;
  v_fecha_es      TEXT;
  v_hora_inicio   TEXT;
  v_hora_fin      TEXT;
  v_old_estado    TEXT;
  v_new_estado    TEXT;
  v_actor_type    TEXT;
  v_reason_label  TEXT;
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
    WHERE p.id = NEW.user_id
    LIMIT 1;

    v_student_name := COALESCE(v_student_name, 'Estudiante');
    IF v_student_code IS NOT NULL AND v_student_code <> '' THEN
      v_student_label := v_student_name || ' (' || v_student_code || ')';
    ELSE
      v_student_label := v_student_name;
    END IF;

    v_fecha_es := public.format_fecha_es(NEW.fecha);
    v_hora_inicio := SUBSTRING(NEW.hora_inicio::TEXT FROM 1 FOR 5);
    v_hora_fin := SUBSTRING(NEW.hora_fin::TEXT FROM 1 FOR 5);

    -- A) Nueva reserva creada (HU038.6)
    IF TG_OP = 'INSERT' THEN
      PERFORM public.notify_all_admins_event(
        'admin_reservation_created',
        'Nueva reserva creada',
        'El estudiante ' || v_student_label || ' registró una reserva en ' || v_cub_label ||
        ' para el ' || v_fecha_es || ' de ' || v_hora_inicio || ' a ' || v_hora_fin || '.',
        NEW.id,
        NULL,
        NEW.user_id
      );

    ELSIF TG_OP = 'UPDATE' THEN
      v_old_estado := LOWER(TRIM(COALESCE(OLD.estado, '')));
      v_new_estado := LOWER(TRIM(COALESCE(NEW.estado, '')));

      -- B) Reserva cancelada por estudiante (HU038.7 - Integración HU037 -> HU038)
      --    Si quien cancela es un administrador, NO se genera alerta redundante.
      IF v_old_estado IN ('pending', 'confirmed') AND v_new_estado = 'cancelled' THEN
        v_actor_type := COALESCE(NULLIF(current_setting('cubibook.cancellation_actor', true), ''), '');

        IF v_actor_type = 'student'
           OR (
             v_actor_type <> 'admin'
             AND (NEW.cancelled_by IS NULL OR NEW.cancelled_by = NEW.user_id)
             AND LOWER(TRIM(COALESCE(NEW.cancellation_reason, ''))) NOT IN (
               'policy_violation', 'operational_reason', 'administrative_decision', 'unconfirmed_timeout'
             )
             AND NOT public.is_admin()
           ) THEN
          v_reason_label := public.format_cancellation_reason_es(NEW.cancellation_reason);

          PERFORM public.notify_all_admins_event(
            'admin_reservation_cancelled',
            'Reserva cancelada por estudiante',
            'El estudiante ' || v_student_label || ' canceló su reserva del ' || v_cub_label ||
            ' para el ' || v_fecha_es || ' (' || v_hora_inicio || ' - ' || v_hora_fin || '). Motivo: ' ||
            v_reason_label || '.',
            NEW.id,
            NULL,
            NEW.user_id
          );
        END IF;
      END IF;

      -- C) Inasistencia (No-Show) detectada por HU022 (HU038.8)
      IF OLD.no_show_at IS NULL AND NEW.no_show_at IS NOT NULL THEN
        PERFORM public.notify_all_admins_event(
          'admin_no_show',
          'Inasistencia (No-Show) detectada',
          'La reserva del ' || v_cub_label || ' asignada a ' || v_student_label ||
          ' para el ' || v_fecha_es || ' (' || v_hora_inicio || ' - ' || v_hora_fin ||
          ') finalizó sin registro de asistencia (No-Show).',
          NEW.id,
          NULL,
          NULL
        );
      END IF;
    END IF;

  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación administrativa para la reserva %: %', NEW.id, SQLERRM;
  END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_reservas_admin_notifications ON public.reservas;
CREATE TRIGGER tr_reservas_admin_notifications
  AFTER INSERT OR UPDATE OF estado, no_show_at ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_admin_reserva_notifications();

-- 8. Trigger SECURITY DEFINER en public.user_reservation_restrictions para notificar a administradores
--    cuando HU023 aplica una restricción automática por inasistencias (HU038.9)
CREATE OR REPLACE FUNCTION public.handle_admin_restriction_notifications()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_student_name  TEXT;
  v_student_code  TEXT;
  v_student_label TEXT;
  v_ends_sv       TEXT;
BEGIN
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
    WHERE p.id = NEW.user_id
    LIMIT 1;

    v_student_name := COALESCE(v_student_name, 'Estudiante');
    IF v_student_code IS NOT NULL AND v_student_code <> '' THEN
      v_student_label := v_student_name || ' (' || v_student_code || ')';
    ELSE
      v_student_label := v_student_name;
    END IF;

    v_ends_sv := TO_CHAR(NEW.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI');

    PERFORM public.notify_all_admins_event(
      'admin_restriction_created',
      'Restricción automática aplicada',
      'Se aplicó una restricción temporal de reservas al estudiante ' || v_student_label ||
      ' hasta el ' || v_ends_sv || ' por acumular ' || COALESCE(NEW.no_show_count, 3) ||
      ' inasistencias (No-Shows).',
      NULL,
      NEW.id,
      NULL
    );

  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación administrativa para la restricción %: %', NEW.id, SQLERRM;
  END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_restrictions_admin_notifications ON public.user_reservation_restrictions;
CREATE TRIGGER tr_restrictions_admin_notifications
  AFTER INSERT ON public.user_reservation_restrictions
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_admin_restriction_notifications();

NOTIFY pgrst, 'reload schema';

COMMIT;
