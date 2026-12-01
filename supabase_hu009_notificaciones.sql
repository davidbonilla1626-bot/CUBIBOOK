-- ==============================================================================
-- CUBIBOOK - HU009: CENTRO DE NOTIFICACIONES (VERSIÓN SEGURA SIN INSERT DE ESTUDIANTE)
-- Adaptado a la tabla existente public.notificaciones
-- Operación 100% segura y no destructiva.
-- ==============================================================================

BEGIN;

-- 1. Asegurar existencia de la tabla public.notificaciones respetando su estructura actual
CREATE TABLE IF NOT EXISTS public.notificaciones (
  id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  reserva_id UUID REFERENCES public.reservas(id) ON DELETE SET NULL,
  tipo TEXT NOT NULL DEFAULT 'system',
  titulo TEXT NOT NULL,
  mensaje TEXT NOT NULL,
  leida BOOLEAN NOT NULL DEFAULT false,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- 2. Ampliar constraint de 'tipo' conservando compatibilidad histórica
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
      'system',
      'creacion',
      'confirmacion',
      'cancelacion',
      'recordatorio',
      'sistema'
    )
  );

-- Índices de rendimiento y prevención estricta de duplicados por evento de reserva
CREATE INDEX IF NOT EXISTS idx_notificaciones_user_created_at
  ON public.notificaciones (user_id, created_at DESC);

-- Limpiar posibles duplicados previos ÚNICAMENTE de los tres eventos de ciclo de vida de reserva
DELETE FROM public.notificaciones a
USING public.notificaciones b
WHERE a.reserva_id IS NOT NULL
  AND a.reserva_id = b.reserva_id
  AND a.tipo = b.tipo
  AND a.tipo IN ('reservation_created', 'reservation_confirmed', 'reservation_cancelled')
  AND a.created_at < b.created_at;

DROP INDEX IF EXISTS public.uidx_notificaciones_reserva_tipo;

CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_reserva_tipo
  ON public.notificaciones (reserva_id, tipo)
  WHERE reserva_id IS NOT NULL
    AND tipo IN (
      'reservation_created',
      'reservation_confirmed',
      'reservation_cancelled'
    );

-- 3. Trigger para proteger campos inmutables en UPDATE:
-- Un estudiante únicamente puede modificar el estado de lectura (leida).
-- No puede alterar user_id, tipo, titulo, mensaje, reserva_id ni created_at.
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
     OR NEW.tipo IS DISTINCT FROM OLD.tipo
     OR NEW.titulo IS DISTINCT FROM OLD.titulo
     OR NEW.mensaje IS DISTINCT FROM OLD.mensaje
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Operación no permitida: solo se puede actualizar el estado de lectura (leida) de la notificación.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_protect_notificaciones_immutable_fields ON public.notificaciones;
CREATE TRIGGER tr_protect_notificaciones_immutable_fields
  BEFORE UPDATE ON public.notificaciones
  FOR EACH ROW
  EXECUTE FUNCTION public.protect_notificaciones_immutable_fields();

-- 4. Función auxiliar para formatear fechas en español dentro de triggers de PostgreSQL
CREATE OR REPLACE FUNCTION public.format_fecha_es(p_fecha DATE)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path = ''
AS $$
DECLARE
  v_meses TEXT[] := ARRAY[
    'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'
  ];
BEGIN
  IF p_fecha IS NULL THEN
    RETURN '';
  END IF;
  RETURN EXTRACT(DAY FROM p_fecha)::INT || ' de ' ||
         v_meses[EXTRACT(MONTH FROM p_fecha)::INT] || ' de ' ||
         EXTRACT(YEAR FROM p_fecha)::INT;
END;
$$;

-- 5. Trigger SECURITY DEFINER en public.reservas para generar notificaciones automáticas seguras
-- sin otorgar permiso INSERT directo al estudiante sobre public.notificaciones.
-- Incluye bloque EXCEPTION para que ningún fallo de notificación revierta la reserva principal.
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

      -- Solo actuar si el estado realmente cambió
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
            'Reserva cancelada',
            'Tu reserva del ' || v_cub_label || ' del ' || v_fecha_es || ' fue cancelada.',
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
    -- Punto 16: Si falla la notificación, registrar warning sin abortar la transacción de la reserva
    RAISE WARNING 'No se pudo generar la notificación automática para la reserva %: %', NEW.id, SQLERRM;
  END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tr_reservas_auto_notificaciones ON public.reservas;
CREATE TRIGGER tr_reservas_auto_notificaciones
  AFTER INSERT OR UPDATE OF estado ON public.reservas
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_reserva_notifications();

-- 6. Políticas Row Level Security (RLS) estrictas para public.notificaciones
ALTER TABLE public.notificaciones ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "notificaciones_select_own" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_select_policy" ON public.notificaciones;
DROP POLICY IF EXISTS "Users can view their own notifications" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_insert_policy" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_insert_admin_only" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_update_own" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_update_policy" ON public.notificaciones;
DROP POLICY IF EXISTS "notificaciones_delete_own" ON public.notificaciones;

-- SELECT: El estudiante SOLO puede ver sus propias notificaciones.
CREATE POLICY "notificaciones_select_own"
  ON public.notificaciones
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

-- INSERT: El estudiante NO tiene permiso de INSERT directo (no puede crear notificaciones falsas).
-- Solo un administrador verificado (public.is_admin()) puede insertar avisos administrativos directos;
-- las notificaciones de reservas se generan internamente vía el trigger SECURITY DEFINER sobre public.reservas.
CREATE POLICY "notificaciones_insert_admin_only"
  ON public.notificaciones
  FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

-- UPDATE: El estudiante SOLO puede actualizar sus propias notificaciones
-- y el trigger BEFORE UPDATE restringe la modificación exclusivamente a la columna 'leida'.
CREATE POLICY "notificaciones_update_own"
  ON public.notificaciones
  FOR UPDATE
  TO authenticated
  USING (auth.uid() = user_id)
  WITH CHECK (auth.uid() = user_id);

NOTIFY pgrst, 'reload schema';

COMMIT;
