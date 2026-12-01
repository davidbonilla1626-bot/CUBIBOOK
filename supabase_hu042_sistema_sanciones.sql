-- =============================================================================
-- CUBIBOOK - HU042: SISTEMA DE SANCIONES
-- =============================================================================
-- Dependencia:
--   Requiere haber ejecutado previamente hasta supabase_hu041_disponibilidad_tiempo_real.sql
--   (incluyendo HU009, HU016, HU022, HU023, HU027, HU036, HU038, HU039 y HU040).
-- Propósito:
--   1. Evolucionar el modelo existente public.user_reservation_restrictions (HU023)
--      para soportar el Sistema de Sanciones completo sin crear una tabla paralela
--      redundante, preservando todas las relaciones existentes (notificaciones,
--      lista de espera, triggers de reservas y expediente HU036).
--   2. Implementar la política de 3 oportunidades por inasistencia (No-Show)
--      parametrizada desde HU040 (public.system_settings: no_show_threshold = 3,
--      no_show_restriction_days = 7) sin hardcodear valores:
--      - 1.ª inasistencia: registra No-Show, el estudiante mantiene permiso para reservar.
--      - 2.ª inasistencia: registra No-Show, el estudiante mantiene permiso para reservar
--        y recibe advertencia preventiva en su vista.
--      - 3.ª inasistencia: registra No-Show, activa automáticamente sanción de 7 días
--        (type = 'no_show', source = 'automatic', status = 'active') y notifica:
--        "Has alcanzado el límite de {threshold} inasistencias. No podrás realizar
--         nuevas reservas durante {restriction_days} días."
--   3. Soportar tipos controlados de sanción (HU042.6):
--      - Automática: 'no_show'
--      - Manuales por administrador: 'misuse', 'repeated_cancellation',
--        'policy_violation', 'damage', 'administrative'
--        (Nota: 'repeated_cancellation' existe en catálogo para uso manual, sin
--         sanción automática por cancelaciones).
--   4. Soportar estados controlados ('active', 'expired', 'revoked') y orígenes
--      ('automatic', 'admin'), prohibiendo DELETE físico y permitiendo expiración
--      automática por fecha (ends_at <= NOW()) sin requerir intervención manual.
--   5. Proveer RPCs seguras SECURITY DEFINER:
--      - public.admin_create_user_sanction(p_user_id, p_type, p_reason, p_duration_days)
--      - public.admin_revoke_user_sanction(p_sanction_id, p_reason)
--      - public.get_admin_sanctions(p_status, p_type, p_source, p_user_id)
--      - public.get_my_sanctions()
--   6. Integrar auditoría en public.activity_logs (HU016):
--      - Reutilizar SYSTEM_CREATED_NO_SHOW_RESTRICTION para sanciones automáticas No-Show
--      - ADMIN_CREATED_USER_SANCTION
--      - ADMIN_REVOKED_USER_SANCTION
--   7. Integrar notificaciones idempotentes en public.notificaciones (HU009/HU038)
--      y resumen sanctions_summary en public.get_admin_student_record (HU036).
-- =============================================================================

BEGIN;

CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. Evolución idempotente de public.user_reservation_restrictions (HU042.6 - HU042.9)
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'type'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN type TEXT NOT NULL DEFAULT 'no_show';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'status'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN status TEXT NOT NULL DEFAULT 'active';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'created_by'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN created_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'revoked_at'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN revoked_at TIMESTAMPTZ NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'revoked_by'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN revoked_by UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'user_reservation_restrictions'
      AND column_name = 'revocation_reason'
  ) THEN
    ALTER TABLE public.user_reservation_restrictions
      ADD COLUMN revocation_reason TEXT NULL;
  END IF;
END $$;

-- Permitir que no_show_count sea NULL en sanciones manuales creadas por administrador
ALTER TABLE public.user_reservation_restrictions
  ALTER COLUMN no_show_count DROP NOT NULL;

ALTER TABLE public.user_reservation_restrictions
  ALTER COLUMN source SET DEFAULT 'automatic';

-- Preservar sanciones históricas aunque posteriormente se elimine la cuenta en auth.users:
-- Migrar user_id de NOT NULL ON DELETE CASCADE (HU023) a UUID NULL REFERENCES auth.users(id) ON DELETE SET NULL
ALTER TABLE public.user_reservation_restrictions
  ALTER COLUMN user_id DROP NOT NULL;

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_user_id_fkey;

ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_user_id_fkey
  FOREIGN KEY (user_id)
  REFERENCES auth.users(id)
  ON DELETE SET NULL;

-- Desactivar temporalmente el trigger de inmutabilidad para normalizar filas históricas de HU023
DROP TRIGGER IF EXISTS tr_protect_user_reservation_restrictions ON public.user_reservation_restrictions;

UPDATE public.user_reservation_restrictions
SET type = CASE
      WHEN LOWER(TRIM(COALESCE(source, ''))) = 'admin'
           AND LOWER(TRIM(COALESCE(type, ''))) IN (
             'misuse',
             'repeated_cancellation',
             'policy_violation',
             'damage',
             'administrative'
           )
      THEN LOWER(TRIM(type))
      ELSE 'no_show'
    END,
    source = CASE
      WHEN LOWER(TRIM(COALESCE(source, ''))) = 'admin'
           AND LOWER(TRIM(COALESCE(type, ''))) IN (
             'misuse',
             'repeated_cancellation',
             'policy_violation',
             'damage',
             'administrative'
           )
      THEN 'admin'
      ELSE 'automatic'
    END,
    status = COALESCE(NULLIF(TRIM(status), ''), 'active');

-- Constraints de catálogo controlado para type, source, consistencia type/source, status y revocación (HU042.6, HU042.7, HU042.9)
ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_type_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_type_check
  CHECK (
    type IN (
      'no_show',
      'misuse',
      'repeated_cancellation',
      'policy_violation',
      'damage',
      'administrative'
    )
  );

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_source_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_source_check
  CHECK (
    source IN ('automatic', 'admin')
  );

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_type_source_consistency_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_type_source_consistency_check
  CHECK (
    (type = 'no_show' AND source = 'automatic')
    OR (
      type IN (
        'misuse',
        'repeated_cancellation',
        'policy_violation',
        'damage',
        'administrative'
      )
      AND source = 'admin'
    )
  );

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_status_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_status_check
  CHECK (
    status IN ('active', 'expired', 'revoked')
  );

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_no_show_count_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_no_show_count_check
  CHECK (
    no_show_count IS NULL OR no_show_count >= 1
  );

ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_reservation_restrictions_revocation_check;
ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_reservation_restrictions_revocation_check
  CHECK (
    (status <> 'revoked')
    OR (
      revoked_at IS NOT NULL
      AND NULLIF(TRIM(COALESCE(revocation_reason, '')), '') IS NOT NULL
    )
  );

-- Actualizar Exclusion Constraint GiST para aplicar sobre sanciones automáticas No-Show activas con user_id presente
ALTER TABLE public.user_reservation_restrictions
  DROP CONSTRAINT IF EXISTS user_restrictions_no_overlapping_no_show_excl;

ALTER TABLE public.user_reservation_restrictions
  ADD CONSTRAINT user_restrictions_no_overlapping_no_show_excl
  EXCLUDE USING gist (
    user_id WITH =,
    tstzrange(starts_at, ends_at, '[)') WITH &&
  )
  WHERE (user_id IS NOT NULL AND type = 'no_show' AND status = 'active');

CREATE INDEX IF NOT EXISTS idx_user_restrictions_status_ends
  ON public.user_reservation_restrictions (status, ends_at DESC);

CREATE INDEX IF NOT EXISTS idx_user_restrictions_type_source
  ON public.user_reservation_restrictions (type, source, created_at DESC);

-- 2. Funciones auxiliares de formato y estado efectivo por tiempo (HU042.5, HU042.6, HU042.7, HU042.9)
CREATE OR REPLACE FUNCTION public.format_sanction_type_es(p_type TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_type, '')))
    WHEN 'no_show' THEN 'Inasistencia'
    WHEN 'misuse' THEN 'Uso indebido'
    WHEN 'repeated_cancellation' THEN 'Cancelación reiterada'
    WHEN 'policy_violation' THEN 'Incumplimiento de normas'
    WHEN 'damage' THEN 'Daño a instalaciones o equipo'
    WHEN 'administrative' THEN 'Sanción administrativa'
    ELSE 'Sanción administrativa'
  END;
$$;

CREATE OR REPLACE FUNCTION public.format_sanction_source_es(p_source TEXT)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE LOWER(TRIM(COALESCE(p_source, '')))
    WHEN 'automatic' THEN 'Automática'
    WHEN 'no_show_policy' THEN 'Automática'
    WHEN 'admin' THEN 'Administrativa'
    ELSE 'Automática'
  END;
$$;

CREATE OR REPLACE FUNCTION public.get_effective_sanction_status(
  p_status    TEXT,
  p_starts_at TIMESTAMPTZ,
  p_ends_at   TIMESTAMPTZ,
  p_now       TIMESTAMPTZ DEFAULT NOW()
)
RETURNS TEXT
LANGUAGE sql
IMMUTABLE
SET search_path = ''
AS $$
  SELECT CASE
    WHEN LOWER(TRIM(COALESCE(p_status, ''))) = 'revoked' THEN 'revoked'
    WHEN LOWER(TRIM(COALESCE(p_status, ''))) = 'expired' OR p_now >= p_ends_at THEN 'expired'
    ELSE 'active'
  END;
$$;

-- 3. RLS y Trigger de protección e inmutabilidad en public.user_reservation_restrictions (HU042.9, HU042.11, HU042.24)
ALTER TABLE public.user_reservation_restrictions ENABLE ROW LEVEL SECURITY;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.user_reservation_restrictions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.user_reservation_restrictions TO authenticated;

DROP POLICY IF EXISTS "user_restrictions_select_own" ON public.user_reservation_restrictions;
CREATE POLICY "user_restrictions_select_own"
  ON public.user_reservation_restrictions
  FOR SELECT
  TO authenticated
  USING (
    auth.uid() IS NOT NULL
    AND user_id IS NOT NULL
    AND auth.uid() = user_id
  );

DROP POLICY IF EXISTS "user_restrictions_select_admin" ON public.user_reservation_restrictions;
CREATE POLICY "user_restrictions_select_admin"
  ON public.user_reservation_restrictions
  FOR SELECT
  TO authenticated
  USING (public.is_admin());

CREATE OR REPLACE FUNCTION public.protect_user_reservation_restrictions()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
  -- Prohibir TODO DELETE físico sobre sanciones históricas en cualquier circunstancia (HU042.11)
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'sanction_delete_forbidden: Operación no permitida. Los registros históricos de sanciones no pueden eliminarse.'
      USING ERRCODE = '42501',
            DETAIL = 'sanction_delete_forbidden';
  END IF;

  -- En UPDATE, permitir únicamente transiciones referenciales ON DELETE SET NULL de user_id, created_by o revoked_by
  -- cuando el usuario referenciado ya fue eliminado de auth.users y ningún otro campo de negocio cambia
  IF TG_OP = 'UPDATE' THEN
    IF NEW.id IS NOT DISTINCT FROM OLD.id
       AND NEW.type IS NOT DISTINCT FROM OLD.type
       AND NEW.reason IS NOT DISTINCT FROM OLD.reason
       AND NEW.source IS NOT DISTINCT FROM OLD.source
       AND NEW.no_show_count IS NOT DISTINCT FROM OLD.no_show_count
       AND NEW.starts_at IS NOT DISTINCT FROM OLD.starts_at
       AND NEW.ends_at IS NOT DISTINCT FROM OLD.ends_at
       AND NEW.status IS NOT DISTINCT FROM OLD.status
       AND NEW.revoked_at IS NOT DISTINCT FROM OLD.revoked_at
       AND NEW.revocation_reason IS NOT DISTINCT FROM OLD.revocation_reason
       AND NEW.created_at IS NOT DISTINCT FROM OLD.created_at
       AND (
         NEW.user_id IS NOT DISTINCT FROM OLD.user_id
         OR (OLD.user_id IS NOT NULL AND NEW.user_id IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.user_id))
       )
       AND (
         NEW.created_by IS NOT DISTINCT FROM OLD.created_by
         OR (OLD.created_by IS NOT NULL AND NEW.created_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.created_by))
       )
       AND (
         NEW.revoked_by IS NOT DISTINCT FROM OLD.revoked_by
         OR (OLD.revoked_by IS NOT NULL AND NEW.revoked_by IS NULL AND NOT EXISTS (SELECT 1 FROM auth.users u WHERE u.id = OLD.revoked_by))
       )
       AND (
         NEW.user_id IS DISTINCT FROM OLD.user_id
         OR NEW.created_by IS DISTINCT FROM OLD.created_by
         OR NEW.revoked_by IS DISTINCT FROM OLD.revoked_by
       ) THEN
      RETURN NEW;
    END IF;
  END IF;

  IF current_setting('cubibook.restriction_rpc_active', true) IS DISTINCT FROM 'true' THEN
    RAISE EXCEPTION 'sanction_rpc_required: Operación no permitida. Las sanciones solo pueden crearse o revocarse mediante las funciones oficiales del sistema.'
      USING ERRCODE = '42501',
            DETAIL = 'sanction_rpc_required';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.user_id IS NULL THEN
      RAISE EXCEPTION 'sanction_user_required: Toda sanción nueva debe estar asociada a un usuario válido.'
        USING ERRCODE = '23514',
              DETAIL = 'sanction_user_required';
    END IF;

    IF NOT (
      (NEW.type = 'no_show' AND NEW.source = 'automatic')
      OR (
        NEW.type IN ('misuse', 'repeated_cancellation', 'policy_violation', 'damage', 'administrative')
        AND NEW.source = 'admin'
      )
    ) THEN
      RAISE EXCEPTION 'sanction_invalid_type_source: Combinación inválida entre el tipo y el origen de la sanción.'
        USING ERRCODE = '23514',
              DETAIL = 'sanction_invalid_type_source';
    END IF;

    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    -- Campos de origen inmutables siempre
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.type IS DISTINCT FROM OLD.type
       OR NEW.reason IS DISTINCT FROM OLD.reason
       OR NEW.source IS DISTINCT FROM OLD.source
       OR NEW.no_show_count IS DISTINCT FROM OLD.no_show_count
       OR NEW.starts_at IS DISTINCT FROM OLD.starts_at
       OR NEW.ends_at IS DISTINCT FROM OLD.ends_at
       OR NEW.created_by IS DISTINCT FROM OLD.created_by
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'sanction_immutable_fields: Los datos de origen de la sanción son inmutables.'
        USING ERRCODE = '42501',
              DETAIL = 'sanction_immutable_fields';
    END IF;

    IF OLD.status = 'revoked' THEN
      RAISE EXCEPTION 'sanction_already_revoked: Esta sanción ya fue revocada y no puede modificarse.'
        USING ERRCODE = '23514',
              DETAIL = 'sanction_already_revoked';
    END IF;

    IF NEW.status = 'revoked' THEN
      IF NEW.revoked_at IS NULL
         OR NEW.revoked_by IS NULL
         OR NULLIF(TRIM(COALESCE(NEW.revocation_reason, '')), '') IS NULL THEN
        RAISE EXCEPTION 'sanction_revocation_reason_required: Debes proporcionar el motivo de revocación de la sanción.'
          USING ERRCODE = '23514',
                DETAIL = 'sanction_revocation_reason_required';
      END IF;
      RETURN NEW;
    END IF;

    IF NEW.status = 'expired' THEN
      RETURN NEW;
    END IF;

    RAISE EXCEPTION 'sanction_invalid_transition: Transición de estado inválida para la sanción.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_invalid_transition';
  END IF;

  RETURN NULL;
END;
$$;

CREATE TRIGGER tr_protect_user_reservation_restrictions
  BEFORE INSERT OR UPDATE OR DELETE ON public.user_reservation_restrictions
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_user_reservation_restrictions();

-- 4. Integración con public.notificaciones (HU009 / HU038 / HU042.19)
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
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

-- Índice único parcial para idempotencia estricta de notificaciones de sanción al estudiante
CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_student_sanction_tipo
  ON public.notificaciones (user_id, restriction_id, tipo)
  WHERE restriction_id IS NOT NULL
    AND tipo IN ('sanction_created', 'sanction_revoked');

-- Actualizar trigger de notificaciones administrativas (HU038) para que solo envíe
-- 'admin_restriction_created' cuando se trata de una restricción automática por No-Show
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
  IF LOWER(TRIM(COALESCE(NEW.source, 'automatic'))) NOT IN ('automatic', 'no_show_policy') THEN
    RETURN NEW;
  END IF;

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

-- 5. Actualizar public.evaluate_no_show_restriction_for_user(p_user_id UUID) (HU023 + HU042.1 - HU042.3, HU042.18 - HU042.21)
--    - Obtiene no_show_threshold y no_show_restriction_days desde HU040 (public.get_no_show_policy_config()).
--    - 1.ª y 2.ª inasistencia: no crea sanción, mantiene permiso para reservar.
--    - 3.ª inasistencia (al alcanzar threshold): activa automáticamente sanción de 7 días
--      con type = 'no_show', source = 'automatic', status = 'active'.
--    - Reutiliza SYSTEM_CREATED_NO_SHOW_RESTRICTION en public.activity_logs sin duplicar logs.
--    - Envía notificación idempotente al estudiante: "Sanción por inasistencias".
CREATE OR REPLACE FUNCTION public.evaluate_no_show_restriction_for_user(
  p_user_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now            TIMESTAMPTZ := NOW();
  v_threshold      INT;
  v_window_days    INT;
  v_block_days     INT;
  v_no_show_count  INT := 0;
  v_existing       RECORD;
  v_starts_at      TIMESTAMPTZ;
  v_ends_at        TIMESTAMPTZ;
  v_new_id         UUID;
  v_ends_sv        TEXT;
  v_public_reason  TEXT;
  v_notif_msg      TEXT;
  v_desc           TEXT;
  v_details        JSONB;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Acceso denegado: los estudiantes no pueden evaluar ni aplicar restricciones.'
      USING ERRCODE = '42501';
  END IF;

  IF p_user_id IS NULL THEN
    RETURN jsonb_build_object('restricted', false, 'created_new', false);
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtext('cubibook_no_show_restriction::' || p_user_id::TEXT)
  );

  -- Leer valores efectivos desde HU040 system_settings vía get_no_show_policy_config()
  SELECT threshold, window_days, block_days
  INTO v_threshold, v_window_days, v_block_days
  FROM public.get_no_show_policy_config()
  LIMIT 1;

  -- Comprobar si el estudiante ya posee una sanción activa por No-Show
  SELECT id, starts_at, ends_at, no_show_count
  INTO v_existing
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = p_user_id
    AND r.type = 'no_show'
    AND r.status = 'active'
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF FOUND AND v_existing.id IS NOT NULL THEN
    RETURN jsonb_build_object(
      'restricted', true,
      'created_new', false,
      'restriction_id', v_existing.id,
      'type', 'no_show',
      'source', 'automatic',
      'starts_at', v_existing.starts_at,
      'ends_at', v_existing.ends_at,
      'no_show_count', v_existing.no_show_count,
      'threshold', v_threshold,
      'restriction_days', v_block_days
    );
  END IF;

  -- Contar reservas con no_show_at IS NOT NULL dentro de la ventana vigente de HU023 (30 días)
  SELECT COUNT(*)::INT
  INTO v_no_show_count
  FROM public.reservas r
  WHERE r.user_id = p_user_id
    AND r.no_show_at IS NOT NULL
    AND r.no_show_at >= (v_now - make_interval(days => v_window_days))
    AND r.no_show_at <= v_now;

  -- 1.ª y 2.ª inasistencia (< threshold): el estudiante mantiene permiso para reservar
  IF v_no_show_count < v_threshold THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'created_new', false,
      'no_show_count', v_no_show_count,
      'threshold', v_threshold,
      'restriction_days', v_block_days
    );
  END IF;

  -- 3.ª inasistencia (>= threshold): activar automáticamente sanción por No-Show
  v_starts_at := v_now;
  v_ends_at   := v_now + make_interval(days => v_block_days);
  v_notif_msg := FORMAT(
    'Has alcanzado el límite de %s inasistencias. No podrás realizar nuevas reservas durante %s días.',
    v_threshold,
    v_block_days
  );
  v_public_reason := v_notif_msg;

  PERFORM set_config('cubibook.restriction_rpc_active', 'true', true);

  INSERT INTO public.user_reservation_restrictions (
    user_id,
    type,
    reason,
    source,
    no_show_count,
    starts_at,
    ends_at,
    status,
    created_by
  )
  VALUES (
    p_user_id,
    'no_show',
    v_public_reason,
    'automatic',
    v_no_show_count,
    v_starts_at,
    v_ends_at,
    'active',
    NULL
  )
  RETURNING id INTO v_new_id;

  PERFORM set_config('cubibook.restriction_rpc_active', 'false', true);

  -- Auditoría HU016: Reutilizar SYSTEM_CREATED_NO_SHOW_RESTRICTION (HU042.18)
  v_ends_sv := TO_CHAR(v_ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI');
  v_desc := 'Se aplicó restricción temporal de reservas hasta el ' || v_ends_sv ||
            ' por acumular ' || v_no_show_count || ' inasistencias (No-Shows) en los últimos ' || v_window_days || ' días.';

  v_details := jsonb_build_object(
    'description', v_desc,
    'user_id', p_user_id,
    'restricted_user_id', p_user_id,
    'sanction_id', v_new_id,
    'type', 'no_show',
    'source', 'automatic',
    'no_show_count', v_no_show_count,
    'threshold', v_threshold,
    'restriction_days', v_block_days,
    'starts_at', v_starts_at,
    'ends_at', v_ends_at,
    'reason', v_public_reason
  );

  INSERT INTO public.activity_logs (user_id, user_email, accion, entidad, entidad_id, detalles)
  VALUES (NULL, 'SISTEMA', 'SYSTEM_CREATED_NO_SHOW_RESTRICTION', 'user_reservation_restrictions', v_new_id::TEXT, v_details);

  -- Notificación idempotente al estudiante: "Sanción por inasistencias" (HU042.3, HU042.19)
  BEGIN
    INSERT INTO public.notificaciones (
      user_id,
      restriction_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      p_user_id,
      v_new_id,
      'sanction_created',
      'Sanción por inasistencias',
      v_notif_msg,
      false
    )
    ON CONFLICT (user_id, restriction_id, tipo)
    WHERE restriction_id IS NOT NULL
      AND tipo IN ('sanction_created', 'sanction_revoked')
    DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación de sanción por inasistencias para %: %', p_user_id, SQLERRM;
  END;

  RETURN jsonb_build_object(
    'restricted', true,
    'created_new', true,
    'restriction_id', v_new_id,
    'type', 'no_show',
    'source', 'automatic',
    'starts_at', v_starts_at,
    'ends_at', v_ends_at,
    'no_show_count', v_no_show_count,
    'threshold', v_threshold,
    'restriction_days', v_block_days,
    'message', v_notif_msg
  );
END;
$$;

REVOKE ALL ON FUNCTION public.evaluate_no_show_restriction_for_user(UUID) FROM PUBLIC, anon, authenticated;

-- 6. Trigger BEFORE INSERT en public.reservas (tr_a_check_user_reservation_restriction) (HU042.4, HU042.5, HU042.12, HU042.13)
--    Preserva el primer lugar en el orden de triggers BEFORE INSERT (tr_a -> tr_b -> tr_c -> tr_d -> tr_e -> tr_f)
--    y bloquea nuevas reservas si existe cualquier sanción activa (status = 'active' AND starts_at <= NOW() AND ends_at > NOW()).
CREATE OR REPLACE FUNCTION public.check_user_reservation_restriction_before_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now      TIMESTAMPTZ := NOW();
  v_restr    RECORD;
  v_date_sv  TEXT;
BEGIN
  IF NEW.user_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT
    r.id,
    r.type,
    r.source,
    r.reason,
    r.starts_at,
    r.ends_at,
    r.no_show_count
  INTO v_restr
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = NEW.user_id
    AND r.status = 'active'
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF FOUND AND v_restr.id IS NOT NULL THEN
    v_date_sv := TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY');

    IF LOWER(TRIM(COALESCE(v_restr.type, 'no_show'))) = 'no_show' THEN
      RAISE EXCEPTION 'active_sanction: No puedes realizar nuevas reservas porque tienes una sanción activa por inasistencias hasta %.', v_date_sv
        USING ERRCODE = '42501',
              DETAIL = 'active_sanction';
    ELSE
      RAISE EXCEPTION 'active_sanction: No puedes realizar nuevas reservas porque tienes una sanción activa hasta %.', v_date_sv
        USING ERRCODE = '42501',
              DETAIL = 'active_sanction';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_a_check_user_reservation_restriction ON public.reservas;
CREATE TRIGGER tr_a_check_user_reservation_restriction
  BEFORE INSERT ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.check_user_reservation_restriction_before_insert();

-- 7. RPC ADMINISTRATIVA PARA CREAR SANCIÓN MANUAL (HU042.10, HU042.18, HU042.19, HU042.23)
CREATE OR REPLACE FUNCTION public.admin_create_user_sanction(
  p_user_id       UUID,
  p_type          TEXT,
  p_reason        TEXT,
  p_duration_days INT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid        UUID := auth.uid();
  v_now              TIMESTAMPTZ := NOW();
  v_clean_type       TEXT := LOWER(TRIM(COALESCE(p_type, '')));
  v_clean_reason     TEXT := TRIM(COALESCE(p_reason, ''));
  v_profile          RECORD;
  v_has_admin_role   BOOLEAN := FALSE;
  v_has_student_role BOOLEAN := FALSE;
  v_starts_at        TIMESTAMPTZ;
  v_ends_at          TIMESTAMPTZ;
  v_ends_date_sv     TEXT;
  v_ends_at_sv       TEXT;
  v_type_es          TEXT;
  v_student_label    TEXT;
  v_created          RECORD;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'sanction_forbidden: Acceso denegado. Solo los administradores pueden aplicar sanciones.'
      USING ERRCODE = '42501',
            DETAIL = 'sanction_forbidden';
  END IF;

  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'sanction_invalid_user: Debes seleccionar un estudiante válido.'
      USING ERRCODE = '22023',
            DETAIL = 'sanction_invalid_user';
  END IF;

  IF v_clean_type = 'no_show' THEN
    RAISE EXCEPTION 'sanction_no_show_automatic_only: Las sanciones por inasistencia se generan automáticamente mediante la política de No-Show y no pueden aplicarse manualmente.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_no_show_automatic_only';
  END IF;

  IF v_clean_type = '' OR v_clean_type NOT IN (
    'misuse',
    'repeated_cancellation',
    'policy_violation',
    'damage',
    'administrative'
  ) THEN
    RAISE EXCEPTION 'sanction_invalid_type: Debes seleccionar un tipo de sanción válido.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_invalid_type';
  END IF;

  IF LENGTH(v_clean_reason) < 5 THEN
    RAISE EXCEPTION 'sanction_reason_required: Debes ingresar un motivo claro para la sanción (mínimo 5 caracteres).'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_reason_required';
  END IF;

  IF p_duration_days IS NULL OR p_duration_days < 1 OR p_duration_days > 365 THEN
    RAISE EXCEPTION 'sanction_invalid_duration: La duración de la sanción debe ser de al menos 1 día (máximo 365 días).'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_invalid_duration';
  END IF;

  -- Verificar que el usuario objetivo exista en public.profiles
  SELECT
    p.id,
    p.nombre,
    p.nombres,
    p.apellidos,
    p.codigo,
    p.carnet,
    p.email,
    p.correo
  INTO v_profile
  FROM public.profiles p
  WHERE p.id = p_user_id;

  IF NOT FOUND OR v_profile.id IS NULL THEN
    RAISE EXCEPTION 'student_not_found: No se encontró el usuario indicado.'
      USING ERRCODE = 'P0002',
            DETAIL = 'student_not_found';
  END IF;

  -- Verificar roles reales en public.user_roles: prohibido sancionar a un administrador (HU042.10, HU042.23)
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
    RAISE EXCEPTION 'sanction_target_not_student: No es posible aplicar una sanción a un administrador o a un usuario que no sea estudiante.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_target_not_student';
  END IF;

  v_starts_at    := v_now;
  v_ends_at      := v_now + make_interval(days => p_duration_days);
  v_ends_date_sv := TO_CHAR(v_ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY');
  v_ends_at_sv   := TO_CHAR(v_ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI');
  v_type_es      := public.format_sanction_type_es(v_clean_type);

  v_student_label := COALESCE(
    NULLIF(TRIM(CONCAT_WS(' ', v_profile.nombres, v_profile.apellidos)), ''),
    NULLIF(TRIM(v_profile.nombre), ''),
    'Estudiante'
  );

  PERFORM set_config('cubibook.restriction_rpc_active', 'true', true);

  INSERT INTO public.user_reservation_restrictions (
    user_id,
    type,
    reason,
    source,
    no_show_count,
    starts_at,
    ends_at,
    status,
    created_by,
    created_at
  )
  VALUES (
    p_user_id,
    v_clean_type,
    v_clean_reason,
    'admin',
    NULL,
    v_starts_at,
    v_ends_at,
    'active',
    v_admin_uid,
    v_now
  )
  RETURNING * INTO v_created;

  PERFORM set_config('cubibook.restriction_rpc_active', 'false', true);

  -- Auditoría HU016: ADMIN_CREATED_USER_SANCTION (HU042.18)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_uid,
    'ADMIN_CREATED_USER_SANCTION',
    'user_reservation_restrictions',
    v_created.id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'Se aplicó una sanción (%s) por %s día(s) al estudiante %s hasta el %s. Motivo: %s.',
        v_type_es,
        p_duration_days,
        v_student_label,
        v_ends_date_sv,
        v_clean_reason
      ),
      'sanction_id', v_created.id,
      'user_id', p_user_id,
      'restricted_user_id', p_user_id,
      'student_name', v_student_label,
      'type', v_created.type,
      'type_label', v_type_es,
      'source', 'admin',
      'reason', v_created.reason,
      'duration_days', p_duration_days,
      'starts_at', v_created.starts_at,
      'ends_at', v_created.ends_at,
      'created_by', v_admin_uid
    )
  );

  -- Notificación idempotente al estudiante: "Sanción aplicada" (HU042.19)
  BEGIN
    INSERT INTO public.notificaciones (
      user_id,
      restriction_id,
      tipo,
      titulo,
      mensaje,
      leida
    )
    VALUES (
      p_user_id,
      v_created.id,
      'sanction_created',
      'Sanción aplicada',
      FORMAT(
        'Se ha registrado una sanción en tu cuenta (%s) vigente hasta el %s. Motivo: %s.',
        v_type_es,
        v_ends_date_sv,
        v_clean_reason
      ),
      false
    )
    ON CONFLICT (user_id, restriction_id, tipo)
    WHERE restriction_id IS NOT NULL
      AND tipo IN ('sanction_created', 'sanction_revoked')
    DO NOTHING;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'No se pudo generar la notificación de sanción manual para %: %', p_user_id, SQLERRM;
  END;

  RETURN jsonb_build_object(
    'success', true,
    'id', v_created.id,
    'user_id', v_created.user_id,
    'student_name', v_student_label,
    'type', v_created.type,
    'type_label', v_type_es,
    'reason', v_created.reason,
    'source', v_created.source,
    'source_label', public.format_sanction_source_es(v_created.source),
    'duration_days', p_duration_days,
    'starts_at', v_created.starts_at,
    'ends_at', v_created.ends_at,
    'ends_date_sv', v_ends_date_sv,
    'ends_at_sv', v_ends_at_sv,
    'status', 'active',
    'created_by', v_created.created_by,
    'created_at', v_created.created_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_create_user_sanction(UUID, TEXT, TEXT, INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_user_sanction(UUID, TEXT, TEXT, INT) TO authenticated;

-- 8. RPC ADMINISTRATIVA PARA REVOCAR SANCIÓN SIN DELETE FÍSICO (HU042.11, HU042.18, HU042.19)
CREATE OR REPLACE FUNCTION public.admin_revoke_user_sanction(
  p_sanction_id UUID,
  p_reason      TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_admin_uid    UUID := auth.uid();
  v_now          TIMESTAMPTZ := NOW();
  v_clean_reason TEXT := TRIM(COALESCE(p_reason, ''));
  v_existing     RECORD;
  v_updated      RECORD;
  v_type_es      TEXT;
  v_student_name TEXT;
BEGIN
  IF v_admin_uid IS NULL OR NOT public.is_admin() THEN
    RAISE EXCEPTION 'sanction_forbidden: Acceso denegado. Solo los administradores pueden revocar sanciones.'
      USING ERRCODE = '42501',
            DETAIL = 'sanction_forbidden';
  END IF;

  IF p_sanction_id IS NULL THEN
    RAISE EXCEPTION 'sanction_invalid_id: Debes indicar el identificador de la sanción.'
      USING ERRCODE = '22023',
            DETAIL = 'sanction_invalid_id';
  END IF;

  IF LENGTH(v_clean_reason) < 3 THEN
    RAISE EXCEPTION 'sanction_revocation_reason_required: Debes ingresar el motivo de revocación de la sanción (mínimo 3 caracteres).'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_revocation_reason_required';
  END IF;

  SELECT *
  INTO v_existing
  FROM public.user_reservation_restrictions r
  WHERE r.id = p_sanction_id
  FOR UPDATE;

  IF NOT FOUND OR v_existing.id IS NULL THEN
    RAISE EXCEPTION 'sanction_not_found: No se encontró la sanción solicitada.'
      USING ERRCODE = 'P0002',
            DETAIL = 'sanction_not_found';
  END IF;

  IF v_existing.status = 'revoked' THEN
    RAISE EXCEPTION 'sanction_already_revoked: Esta sanción ya fue revocada anteriormente.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_already_revoked';
  END IF;

  IF v_existing.status = 'expired' OR v_existing.ends_at <= v_now THEN
    RAISE EXCEPTION 'sanction_already_expired: No es posible revocar una sanción cuyo período ya expiró.'
      USING ERRCODE = '23514',
            DETAIL = 'sanction_already_expired';
  END IF;

  PERFORM set_config('cubibook.restriction_rpc_active', 'true', true);

  UPDATE public.user_reservation_restrictions
  SET status = 'revoked',
      revoked_at = v_now,
      revoked_by = v_admin_uid,
      revocation_reason = v_clean_reason
  WHERE id = p_sanction_id
  RETURNING * INTO v_updated;

  PERFORM set_config('cubibook.restriction_rpc_active', 'false', true);

  v_type_es := public.format_sanction_type_es(v_updated.type);

  IF v_updated.user_id IS NULL THEN
    v_student_name := 'Usuario eliminado';
  ELSE
    SELECT
      COALESCE(
        NULLIF(TRIM(CONCAT_WS(' ', p.nombres, p.apellidos)), ''),
        NULLIF(TRIM(p.nombre), ''),
        'Estudiante'
      )
    INTO v_student_name
    FROM public.profiles p
    WHERE p.id = v_updated.user_id
    LIMIT 1;

    v_student_name := COALESCE(v_student_name, 'Estudiante');
  END IF;

  -- Auditoría HU016: ADMIN_REVOKED_USER_SANCTION (HU042.18)
  INSERT INTO public.activity_logs (
    user_id,
    accion,
    entidad,
    entidad_id,
    detalles
  )
  VALUES (
    v_admin_uid,
    'ADMIN_REVOKED_USER_SANCTION',
    'user_reservation_restrictions',
    v_updated.id::TEXT,
    jsonb_build_object(
      'description', FORMAT(
        'Se revocó la sanción (%s) del estudiante %s. Motivo de revocación: %s.',
        v_type_es,
        v_student_name,
        v_clean_reason
      ),
      'sanction_id', v_updated.id,
      'user_id', v_updated.user_id,
      'restricted_user_id', v_updated.user_id,
      'student_name', v_student_name,
      'type', v_updated.type,
      'type_label', v_type_es,
      'source', v_updated.source,
      'revoked_by', v_admin_uid,
      'revoked_at', v_updated.revoked_at,
      'revocation_reason', v_updated.revocation_reason
    )
  );

  -- Notificación idempotente al estudiante: "Sanción revocada" solo si user_id sigue existiendo (HU042.19)
  IF v_updated.user_id IS NOT NULL AND EXISTS (SELECT 1 FROM auth.users u WHERE u.id = v_updated.user_id) THEN
    BEGIN
      INSERT INTO public.notificaciones (
        user_id,
        restriction_id,
        tipo,
        titulo,
        mensaje,
        leida
      )
      VALUES (
        v_updated.user_id,
        v_updated.id,
        'sanction_revoked',
        'Sanción revocada',
        FORMAT(
          'Tu sanción (%s) ha sido revocada por administración y tu cuenta se encuentra habilitada nuevamente para reservar. Motivo: %s.',
          v_type_es,
          v_clean_reason
        ),
        false
      )
      ON CONFLICT (user_id, restriction_id, tipo)
      WHERE restriction_id IS NOT NULL
        AND tipo IN ('sanction_created', 'sanction_revoked')
      DO NOTHING;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'No se pudo generar la notificación de revocación de sanción para %: %', v_updated.user_id, SQLERRM;
    END;
  END IF;

  RETURN jsonb_build_object(
    'success', true,
    'id', v_updated.id,
    'user_id', v_updated.user_id,
    'student_name', v_student_name,
    'type', v_updated.type,
    'type_label', v_type_es,
    'reason', v_updated.reason,
    'source', v_updated.source,
    'source_label', public.format_sanction_source_es(v_updated.source),
    'starts_at', v_updated.starts_at,
    'ends_at', v_updated.ends_at,
    'status', 'revoked',
    'revoked_at', v_updated.revoked_at,
    'revoked_by', v_updated.revoked_by,
    'revocation_reason', v_updated.revocation_reason
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_revoke_user_sanction(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_revoke_user_sanction(UUID, TEXT) TO authenticated;

-- 9. RPC ADMINISTRATIVA PARA LISTAR Y FILTRAR SANCIONES (HU042.16)
CREATE OR REPLACE FUNCTION public.get_admin_sanctions(
  p_status  TEXT DEFAULT NULL,
  p_type    TEXT DEFAULT NULL,
  p_source  TEXT DEFAULT NULL,
  p_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now          TIMESTAMPTZ := NOW();
  v_clean_status TEXT := NULLIF(LOWER(TRIM(COALESCE(p_status, ''))), '');
  v_clean_type   TEXT := NULLIF(LOWER(TRIM(COALESCE(p_type, ''))), '');
  v_clean_source TEXT := NULLIF(LOWER(TRIM(COALESCE(p_source, ''))), '');
  v_items        JSONB := '[]'::jsonb;
  v_total        INT := 0;
  v_active       INT := 0;
  v_expired      INT := 0;
  v_revoked      INT := 0;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'sanction_forbidden: Acceso denegado. Solo los administradores pueden consultar el listado general de sanciones.'
      USING ERRCODE = '42501',
            DETAIL = 'sanction_forbidden';
  END IF;

  IF v_clean_status = 'all' THEN v_clean_status := NULL; END IF;
  IF v_clean_type = 'all' THEN v_clean_type := NULL; END IF;
  IF v_clean_source = 'all' THEN v_clean_source := NULL; END IF;

  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now) = 'active')::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now) = 'expired')::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now) = 'revoked')::INT
  INTO v_total, v_active, v_expired, v_revoked
  FROM public.user_reservation_restrictions r;

  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'user_id', r.user_id,
          'student_name', CASE
            WHEN r.user_id IS NULL THEN 'Usuario eliminado'
            ELSE COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', sp.nombres, sp.apellidos)), ''),
              NULLIF(TRIM(sp.nombre), ''),
              'Estudiante'
            )
          END,
          'student_codigo', CASE
            WHEN r.user_id IS NULL THEN NULL
            ELSE COALESCE(
              NULLIF(TRIM(sp.codigo), ''),
              NULLIF(TRIM(sp.carnet), '')
            )
          END,
          'student_email', CASE
            WHEN r.user_id IS NULL THEN NULL
            ELSE COALESCE(
              NULLIF(TRIM(sp.email), ''),
              NULLIF(TRIM(sp.correo), '')
            )
          END,
          'type', COALESCE(r.type, 'no_show'),
          'type_label', public.format_sanction_type_es(COALESCE(r.type, 'no_show')),
          'reason', r.reason,
          'source', CASE
            WHEN r.source IN ('no_show_policy', 'automatic') THEN 'automatic'
            ELSE COALESCE(r.source, 'automatic')
          END,
          'source_label', public.format_sanction_source_es(r.source),
          'no_show_count', r.no_show_count,
          'starts_at', r.starts_at,
          'ends_at', r.ends_at,
          'ends_date_sv', TO_CHAR(r.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY'),
          'ends_at_sv', TO_CHAR(r.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI'),
          'status', public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now),
          'created_by', r.created_by,
          'created_by_name', CASE
            WHEN r.created_by IS NOT NULL THEN COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', cp.nombres, cp.apellidos)), ''),
              NULLIF(TRIM(cp.nombre), ''),
              'Administrador'
            )
            ELSE 'SISTEMA'
          END,
          'revoked_at', r.revoked_at,
          'revoked_by', r.revoked_by,
          'revoked_by_name', CASE
            WHEN r.revoked_by IS NOT NULL THEN COALESCE(
              NULLIF(TRIM(CONCAT_WS(' ', rp.nombres, rp.apellidos)), ''),
              NULLIF(TRIM(rp.nombre), ''),
              'Administrador'
            )
            ELSE NULL
          END,
          'revocation_reason', r.revocation_reason,
          'created_at', r.created_at
        )
        ORDER BY
          CASE public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now)
            WHEN 'active' THEN 1
            WHEN 'expired' THEN 2
            WHEN 'revoked' THEN 3
            ELSE 4
          END ASC,
          r.created_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_items
  FROM public.user_reservation_restrictions r
  LEFT JOIN public.profiles sp ON sp.id = r.user_id
  LEFT JOIN public.profiles cp ON cp.id = r.created_by
  LEFT JOIN public.profiles rp ON rp.id = r.revoked_by
  WHERE (v_clean_status IS NULL OR public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now) = v_clean_status)
    AND (v_clean_type IS NULL OR LOWER(COALESCE(r.type, 'no_show')) = v_clean_type)
    AND (
      v_clean_source IS NULL
      OR (v_clean_source = 'automatic' AND r.source IN ('automatic', 'no_show_policy'))
      OR (v_clean_source = 'admin' AND r.source = 'admin')
    )
    AND (p_user_id IS NULL OR r.user_id = p_user_id);

  RETURN jsonb_build_object(
    'summary', jsonb_build_object(
      'total', v_total,
      'active', v_active,
      'expired', v_expired,
      'revoked', v_revoked
    ),
    'sanctions', v_items
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_admin_sanctions(TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_admin_sanctions(TEXT, TEXT, TEXT, UUID) TO authenticated;

-- 10. RPC SEGURA PARA QUE EL ESTUDIANTE CONSULTE SUS SANCIONES Y CONTEO DE INASISTENCIAS (HU042.14, HU042.15)
--     Devuelve únicamente datos públicos propios (tipo, motivo público, source, inicio, fin, estado,
--     conteo actual X de {threshold} en la ventana de HU023 y advertencia preventiva si lleva 1 o 2).
--     NO expone notas internas, IDs de administradores ni datos de otros usuarios.
CREATE OR REPLACE FUNCTION public.get_my_sanctions()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid             UUID := auth.uid();
  v_now             TIMESTAMPTZ := NOW();
  v_threshold       INT;
  v_window_days     INT;
  v_block_days      INT;
  v_no_show_count   INT := 0;
  v_active_rec      RECORD;
  v_active_obj      JSONB := NULL;
  v_remaining_days  INT := 0;
  v_date_sv         TEXT;
  v_rejection_msg   TEXT := NULL;
  v_warning_msg     TEXT := NULL;
  v_warning_level   TEXT := 'none';
  v_items           JSONB := '[]'::jsonb;
BEGIN
  SELECT threshold, window_days, block_days
  INTO v_threshold, v_window_days, v_block_days
  FROM public.get_no_show_policy_config()
  LIMIT 1;

  v_threshold   := COALESCE(v_threshold, 3);
  v_window_days := COALESCE(v_window_days, 30);
  v_block_days  := COALESCE(v_block_days, 7);

  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'has_active_sanction', false,
      'active_sanction', NULL,
      'no_show_status', jsonb_build_object(
        'no_show_count', 0,
        'threshold', v_threshold,
        'restriction_days', v_block_days,
        'window_days', v_window_days,
        'counter_label', FORMAT('Inasistencias acumuladas: 0 de %s', v_threshold),
        'has_warning', false,
        'warning_level', 'none',
        'warning_message', NULL
      ),
      'sanctions', '[]'::jsonb
    );
  END IF;

  -- Contar No-Shows del estudiante en la ventana vigente de HU023 (sin duplicar lógica)
  SELECT COUNT(*)::INT
  INTO v_no_show_count
  FROM public.reservas r
  WHERE r.user_id = v_uid
    AND r.no_show_at IS NOT NULL
    AND r.no_show_at >= (v_now - make_interval(days => v_window_days))
    AND r.no_show_at <= v_now;

  -- Buscar sanción activa vigente (si existe más de una, toma la de mayor ends_at sin sumarlas - HU042.22)
  SELECT
    r.id,
    COALESCE(r.type, 'no_show') AS type,
    r.reason,
    CASE WHEN r.source IN ('no_show_policy', 'automatic') THEN 'automatic' ELSE 'admin' END AS source,
    r.no_show_count,
    r.starts_at,
    r.ends_at
  INTO v_active_rec
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = v_uid
    AND r.status = 'active'
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF FOUND AND v_active_rec.id IS NOT NULL THEN
    v_remaining_days := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_active_rec.ends_at - v_now)) / 86400.0)::INT);
    v_date_sv := TO_CHAR(v_active_rec.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY');

    IF v_active_rec.type = 'no_show' THEN
      v_rejection_msg := FORMAT(
        'No puedes realizar nuevas reservas porque tienes una sanción activa por inasistencias hasta %s.',
        v_date_sv
      );
    ELSE
      v_rejection_msg := FORMAT(
        'No puedes realizar nuevas reservas porque tienes una sanción activa hasta %s.',
        v_date_sv
      );
    END IF;

    v_active_obj := jsonb_build_object(
      'id', v_active_rec.id,
      'type', v_active_rec.type,
      'type_label', public.format_sanction_type_es(v_active_rec.type),
      'reason', CASE
        WHEN v_active_rec.reason = 'no_show_policy' THEN FORMAT(
          'Has alcanzado el límite de %s inasistencias. No podrás realizar nuevas reservas durante %s días.',
          v_threshold,
          v_block_days
        )
        ELSE v_active_rec.reason
      END,
      'source', v_active_rec.source,
      'source_label', public.format_sanction_source_es(v_active_rec.source),
      'no_show_count', v_active_rec.no_show_count,
      'starts_at', v_active_rec.starts_at,
      'ends_at', v_active_rec.ends_at,
      'ends_date_sv', v_date_sv,
      'ends_at_sv', TO_CHAR(v_active_rec.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI'),
      'status', 'active',
      'remaining_days', v_remaining_days,
      'rejection_message', v_rejection_msg
    );
  ELSE
    -- Si no tiene sanción activa pero acumula inasistencias previas al umbral (1 o 2 de 3), generar aviso informativo (HU042.15)
    IF v_no_show_count > 0 AND v_no_show_count < v_threshold THEN
      IF v_no_show_count = (v_threshold - 1) THEN
        v_warning_level := 'critical';
        v_warning_msg := FORMAT(
          'Tienes %s de %s inasistencias registradas. Una inasistencia adicional activará una restricción temporal de %s días.',
          v_no_show_count,
          v_threshold,
          v_block_days
        );
      ELSE
        v_warning_level := 'info';
        v_warning_msg := FORMAT(
          'Tienes %s de %s inasistencias registradas.',
          v_no_show_count,
          v_threshold
        );
      END IF;
    END IF;
  END IF;

  -- Historial propio de sanciones con lista blanca estricta de campos públicos (HU042.14)
  SELECT
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', r.id,
          'type', COALESCE(r.type, 'no_show'),
          'type_label', public.format_sanction_type_es(COALESCE(r.type, 'no_show')),
          'reason', CASE
            WHEN r.reason = 'no_show_policy' THEN FORMAT(
              'Has alcanzado el límite de %s inasistencias. No podrás realizar nuevas reservas durante %s días.',
              v_threshold,
              v_block_days
            )
            ELSE r.reason
          END,
          'source', CASE
            WHEN r.source IN ('no_show_policy', 'automatic') THEN 'automatic'
            ELSE 'admin'
          END,
          'source_label', public.format_sanction_source_es(r.source),
          'no_show_count', r.no_show_count,
          'starts_at', r.starts_at,
          'ends_at', r.ends_at,
          'ends_date_sv', TO_CHAR(r.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY'),
          'ends_at_sv', TO_CHAR(r.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI'),
          'status', public.get_effective_sanction_status(r.status, r.starts_at, r.ends_at, v_now),
          'revoked_at', r.revoked_at,
          'revocation_reason', r.revocation_reason,
          'created_at', r.created_at
        )
        ORDER BY r.created_at DESC, r.ends_at DESC
      ),
      '[]'::jsonb
    )
  INTO v_items
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = v_uid;

  RETURN jsonb_build_object(
    'has_active_sanction', (v_active_obj IS NOT NULL),
    'active_sanction', v_active_obj,
    'no_show_status', jsonb_build_object(
      'no_show_count', v_no_show_count,
      'threshold', v_threshold,
      'restriction_days', v_block_days,
      'window_days', v_window_days,
      'counter_label', FORMAT('Inasistencias acumuladas: %s de %s', v_no_show_count, v_threshold),
      'has_warning', (v_warning_msg IS NOT NULL),
      'warning_level', v_warning_level,
      'warning_message', v_warning_msg
    ),
    'sanctions', v_items
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_sanctions() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_sanctions() TO authenticated;

-- 11. Actualizar public.get_my_reservation_restriction() (HU023) para respetar status = 'active'
--     y exponer tipo, origen y estado de inasistencias de HU042 manteniendo compatibilidad total con HU023
CREATE OR REPLACE FUNCTION public.get_my_reservation_restriction()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_uid            UUID := auth.uid();
  v_now            TIMESTAMPTZ := NOW();
  v_threshold      INT;
  v_window_days    INT;
  v_block_days     INT;
  v_no_show_count  INT := 0;
  v_restr          RECORD;
  v_remaining_days INT;
  v_date_sv        TEXT;
BEGIN
  SELECT threshold, window_days, block_days
  INTO v_threshold, v_window_days, v_block_days
  FROM public.get_no_show_policy_config()
  LIMIT 1;

  v_threshold   := COALESCE(v_threshold, 3);
  v_window_days := COALESCE(v_window_days, 30);
  v_block_days  := COALESCE(v_block_days, 7);

  IF v_uid IS NULL THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'reason', NULL,
      'starts_at', NULL,
      'ends_at', NULL,
      'remaining_days', 0,
      'no_show_count_current_window', 0,
      'no_show_threshold', v_threshold,
      'no_show_restriction_days', v_block_days
    );
  END IF;

  SELECT COUNT(*)::INT
  INTO v_no_show_count
  FROM public.reservas r
  WHERE r.user_id = v_uid
    AND r.no_show_at IS NOT NULL
    AND r.no_show_at >= (v_now - make_interval(days => v_window_days))
    AND r.no_show_at <= v_now;

  SELECT
    r.id,
    COALESCE(r.type, 'no_show') AS type,
    r.reason,
    CASE WHEN r.source IN ('no_show_policy', 'automatic') THEN 'automatic' ELSE 'admin' END AS source,
    r.no_show_count,
    r.starts_at,
    r.ends_at
  INTO v_restr
  FROM public.user_reservation_restrictions r
  WHERE r.user_id = v_uid
    AND r.status = 'active'
    AND r.starts_at <= v_now
    AND r.ends_at > v_now
  ORDER BY r.ends_at DESC
  LIMIT 1;

  IF NOT FOUND OR v_restr.id IS NULL THEN
    RETURN jsonb_build_object(
      'restricted', false,
      'reason', NULL,
      'starts_at', NULL,
      'ends_at', NULL,
      'remaining_days', 0,
      'no_show_count_current_window', v_no_show_count,
      'no_show_threshold', v_threshold,
      'no_show_restriction_days', v_block_days
    );
  END IF;

  v_remaining_days := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_restr.ends_at - v_now)) / 86400.0)::INT);
  v_date_sv := TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY');

  RETURN jsonb_build_object(
    'restricted', true,
    'id', v_restr.id,
    'type', v_restr.type,
    'type_label', public.format_sanction_type_es(v_restr.type),
    'reason', v_restr.reason,
    'source', v_restr.source,
    'source_label', public.format_sanction_source_es(v_restr.source),
    'no_show_count', COALESCE(v_restr.no_show_count, v_no_show_count),
    'no_show_count_current_window', v_no_show_count,
    'no_show_threshold', v_threshold,
    'no_show_restriction_days', v_block_days,
    'starts_at', v_restr.starts_at,
    'ends_at', v_restr.ends_at,
    'ends_at_sv', TO_CHAR(v_restr.ends_at AT TIME ZONE 'America/El_Salvador', 'DD/MM/YYYY HH24:MI'),
    'ends_date_sv', v_date_sv,
    'remaining_days', v_remaining_days
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_my_reservation_restriction() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_reservation_restriction() TO authenticated;

-- 12. Actualizar public.get_admin_student_record (HU036 + HU037 + HU039 + HU042.17)
--     para incluir sanctions_summary (total, active, expired, revoked,
--     no_show_count_current_window, no_show_threshold, no_show_restriction_days)
--     y enriquecer restrictions con type, source, status y datos de revocación sin N+1.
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
  v_active_sanctions_cnt  INT := 0;
  v_expired_sanctions_cnt INT := 0;
  v_revoked_sanctions_cnt INT := 0;
  v_no_show_threshold     INT := 3;
  v_no_show_window_days   INT := 30;
  v_no_show_block_days    INT := 7;
  v_no_show_window_count  INT := 0;
  v_active_restriction    JSONB := NULL;
  v_restrictions_list     JSONB := '[]'::jsonb;
  v_sanctions_summary     JSONB;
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

  -- Configuración HU040 y conteo de No-Show en la ventana actual de HU023 (HU042.17)
  SELECT threshold, window_days, block_days
  INTO v_no_show_threshold, v_no_show_window_days, v_no_show_block_days
  FROM public.get_no_show_policy_config()
  LIMIT 1;

  v_no_show_threshold   := COALESCE(v_no_show_threshold, 3);
  v_no_show_window_days := COALESCE(v_no_show_window_days, 30);
  v_no_show_block_days  := COALESCE(v_no_show_block_days, 7);

  SELECT COUNT(*)::INT
  INTO v_no_show_window_count
  FROM public.reservas r
  WHERE r.user_id = p_user_id
    AND r.no_show_at IS NOT NULL
    AND r.no_show_at >= (v_now - make_interval(days => v_no_show_window_days))
    AND r.no_show_at <= v_now;

  -- Sanciones y restricciones del estudiante (HU023 / HU036.5 / HU042.17)
  SELECT
    COUNT(*)::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(ur.status, ur.starts_at, ur.ends_at, v_now) = 'active')::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(ur.status, ur.starts_at, ur.ends_at, v_now) = 'expired')::INT,
    COUNT(*) FILTER (WHERE public.get_effective_sanction_status(ur.status, ur.starts_at, ur.ends_at, v_now) = 'revoked')::INT,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', ur.id,
          'user_id', ur.user_id,
          'type', COALESCE(ur.type, 'no_show'),
          'type_label', public.format_sanction_type_es(COALESCE(ur.type, 'no_show')),
          'reason', ur.reason,
          'source', CASE
            WHEN ur.source IN ('no_show_policy', 'automatic') THEN 'automatic'
            ELSE COALESCE(ur.source, 'automatic')
          END,
          'source_label', public.format_sanction_source_es(ur.source),
          'no_show_count', ur.no_show_count,
          'starts_at', ur.starts_at,
          'ends_at', ur.ends_at,
          'status', public.get_effective_sanction_status(ur.status, ur.starts_at, ur.ends_at, v_now),
          'created_by', ur.created_by,
          'revoked_at', ur.revoked_at,
          'revoked_by', ur.revoked_by,
          'revocation_reason', ur.revocation_reason,
          'created_at', ur.created_at,
          'is_active', (public.get_effective_sanction_status(ur.status, ur.starts_at, ur.ends_at, v_now) = 'active')
        )
        ORDER BY ur.created_at DESC, ur.ends_at DESC
      ),
      '[]'::jsonb
    )
  INTO
    v_restrictions_count,
    v_active_sanctions_cnt,
    v_expired_sanctions_cnt,
    v_revoked_sanctions_cnt,
    v_restrictions_list
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id;

  SELECT
    jsonb_build_object(
      'id', ur.id,
      'user_id', ur.user_id,
      'type', COALESCE(ur.type, 'no_show'),
      'type_label', public.format_sanction_type_es(COALESCE(ur.type, 'no_show')),
      'reason', ur.reason,
      'source', CASE
        WHEN ur.source IN ('no_show_policy', 'automatic') THEN 'automatic'
        ELSE COALESCE(ur.source, 'automatic')
      END,
      'source_label', public.format_sanction_source_es(ur.source),
      'no_show_count', ur.no_show_count,
      'starts_at', ur.starts_at,
      'ends_at', ur.ends_at,
      'status', 'active',
      'created_at', ur.created_at,
      'is_active', true
    )
  INTO v_active_restriction
  FROM public.user_reservation_restrictions ur
  WHERE ur.user_id = p_user_id
    AND ur.status = 'active'
    AND ur.starts_at <= v_now
    AND ur.ends_at > v_now
  ORDER BY ur.ends_at DESC
  LIMIT 1;

  v_sanctions_summary := jsonb_build_object(
    'total', v_restrictions_count,
    'active', v_active_sanctions_cnt,
    'expired', v_expired_sanctions_cnt,
    'revoked', v_revoked_sanctions_cnt,
    'no_show_count_current_window', v_no_show_window_count,
    'no_show_threshold', v_no_show_threshold,
    'no_show_restriction_days', v_no_show_block_days
  );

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
    OR (al.detalles ->> 'target_user_id' = p_user_id::TEXT)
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
    'sanctions_summary', v_sanctions_summary,
    'waitlist_summary', v_waitlist_summary,
    'incidents_summary', v_incidents_summary,
    'activity_logs', v_activity_list
  );
END;
$$;

NOTIFY pgrst, 'reload schema';

COMMIT;
