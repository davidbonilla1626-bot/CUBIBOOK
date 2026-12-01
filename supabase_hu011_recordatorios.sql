-- ==============================================================================
-- CUBIBOOK - HU011: RECORDATORIOS AUTOMÁTICOS DE RESERVA (24H Y 1H)
-- Reutiliza public.notificaciones (HU009) con tipo = 'reservation_reminder'
-- Zona horaria: America/El_Salvador (UTC-6)
-- Operación 100% segura y no destructiva.
-- ==============================================================================

BEGIN;

-- 1. Agregar columna opcional reminder_key ('24h' | '1h') en public.notificaciones
-- Justificación: Permite diferenciar el recordatorio de 24 horas y el de 1 hora
-- para una misma reserva mediante un índice único parcial, evitando duplicar el
-- mismo recordatorio pero permitiendo ambos (24h y 1h) para la misma reserva_id.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'notificaciones'
      AND column_name = 'reminder_key'
  ) THEN
    ALTER TABLE public.notificaciones ADD COLUMN reminder_key TEXT;
  END IF;
END $$;

ALTER TABLE public.notificaciones DROP CONSTRAINT IF EXISTS notificaciones_reminder_key_check;
ALTER TABLE public.notificaciones
  ADD CONSTRAINT notificaciones_reminder_key_check
  CHECK (reminder_key IS NULL OR reminder_key IN ('24h', '1h'));

-- 2. Índice único parcial para impedir duplicar el mismo recordatorio ('24h' o '1h') en una reserva,
-- permitiendo que una misma reserva tenga simultáneamente '24h' y '1h'.
CREATE UNIQUE INDEX IF NOT EXISTS uidx_notificaciones_reserva_reminder
  ON public.notificaciones (reserva_id, reminder_key)
  WHERE reserva_id IS NOT NULL
    AND tipo = 'reservation_reminder'
    AND reminder_key IS NOT NULL;

-- 3. Índice en public.reservas para optimizar la búsqueda de reservas activas por fecha y hora_inicio
CREATE INDEX IF NOT EXISTS idx_reservas_estado_fecha_hora
  ON public.reservas (estado, fecha, hora_inicio);

-- 4. Actualizar trigger de inmutabilidad en public.notificaciones para proteger también reminder_key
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
     OR NEW.reminder_key IS DISTINCT FROM OLD.reminder_key
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Operación no permitida: solo se puede actualizar el estado de lectura (leida) de la notificación.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

-- 5. Función backend SECURITY DEFINER para generar recordatorios automáticos (24h y 1h)
-- Interpretación estricta en zona horaria local de El Salvador (America/El_Salvador).
CREATE OR REPLACE FUNCTION public.process_reservation_reminders(
  p_now TIMESTAMPTZ DEFAULT NOW()
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_now TIMESTAMPTZ := COALESCE(p_now, NOW());
  v_rec RECORD;
  v_start_ts TIMESTAMPTZ;
  v_diff_minutes NUMERIC;
  v_lead_minutes_at_creation NUMERIC;
  v_cub_label TEXT;
  v_hora_short TEXT;
  v_created_24h INT := 0;
  v_created_1h INT := 0;
  v_inserted_id UUID;
BEGIN
  -- Seguridad: un estudiante autenticado no puede invocar manualmente el generador
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Operación no permitida: los estudiantes no pueden ejecutar la generación de recordatorios.'
      USING ERRCODE = '42501';
  END IF;

  -- Seleccionar únicamente reservas activas ('pending', 'confirmed')
  -- dentro del horizonte cercano de fechas en El Salvador (hoy y próximos 2 días)
  FOR v_rec IN
    SELECT
      r.id,
      r.user_id,
      r.cubiculo_id,
      r.fecha,
      r.hora_inicio,
      r.hora_fin,
      r.estado,
      r.created_at,
      c.codigo AS cub_codigo,
      c.nombre AS cub_nombre
    FROM public.reservas r
    LEFT JOIN public.cubiculos c ON c.id = r.cubiculo_id
    WHERE r.estado IN ('pending', 'confirmed')
      AND r.fecha >= ((v_now AT TIME ZONE 'America/El_Salvador')::DATE)
      AND r.fecha <= (((v_now AT TIME ZONE 'America/El_Salvador')::DATE) + 2)
  LOOP
    BEGIN
      -- Instante exacto de inicio de la reserva en zona horaria America/El_Salvador
      v_start_ts := ((v_rec.fecha + v_rec.hora_inicio) AT TIME ZONE 'America/El_Salvador');

      -- Minutos restantes desde el instante actual hasta el inicio de la reserva
      v_diff_minutes := EXTRACT(EPOCH FROM (v_start_ts - v_now)) / 60.0;

      -- Minutos de anticipación con los que fue creada originalmente la reserva
      v_lead_minutes_at_creation := EXTRACT(
        EPOCH FROM (v_start_ts - COALESCE(v_rec.created_at, v_now))
      ) / 60.0;

      -- Ignorar reservas ya iniciadas o vencidas
      IF v_diff_minutes <= 0 THEN
        CONTINUE;
      END IF;

      -- Construir etiqueta del cubículo (ej. "Cubículo C-04")
      IF v_rec.cub_codigo IS NOT NULL AND TRIM(v_rec.cub_codigo) <> '' THEN
        v_cub_label := 'Cubículo ' || TRIM(v_rec.cub_codigo);
      ELSIF v_rec.cub_nombre IS NOT NULL AND TRIM(v_rec.cub_nombre) <> '' THEN
        v_cub_label := TRIM(v_rec.cub_nombre);
      ELSE
        v_cub_label := 'Cubículo';
      END IF;

      v_hora_short := SUBSTRING(v_rec.hora_inicio::TEXT FROM 1 FOR 5);

      -- A) RECORDATORIO DE 24 HORAS (ventana controlada: entre 1425 y 1455 minutos antes del inicio)
      -- No se genera para reservas del mismo día o creadas con menos de ~24h de anticipación.
      IF v_diff_minutes BETWEEN 1425 AND 1455 AND v_lead_minutes_at_creation >= 1425 THEN
        v_inserted_id := NULL;
        INSERT INTO public.notificaciones (
          user_id,
          reserva_id,
          tipo,
          reminder_key,
          titulo,
          mensaje,
          leida
        )
        VALUES (
          v_rec.user_id,
          v_rec.id,
          'reservation_reminder',
          '24h',
          'Reserva mañana',
          'Recuerda que tienes reservado el ' || v_cub_label || ' mañana a las ' || v_hora_short || '.',
          false
        )
        ON CONFLICT (reserva_id, reminder_key)
        WHERE reserva_id IS NOT NULL
          AND tipo = 'reservation_reminder'
          AND reminder_key IS NOT NULL
        DO NOTHING
        RETURNING id INTO v_inserted_id;

        IF v_inserted_id IS NOT NULL THEN
          v_created_24h := v_created_24h + 1;
        END IF;
      END IF;

      -- B) RECORDATORIO DE 1 HORA (ventana controlada: entre 45 y 75 minutos antes del inicio)
      -- Requiere que la reserva haya sido creada con al menos 55 minutos de anticipación
      -- para no generar recordatorios retroactivos en reservas creadas a menos de 1 hora.
      IF v_diff_minutes BETWEEN 45 AND 75 AND v_lead_minutes_at_creation >= 55 THEN
        v_inserted_id := NULL;
        INSERT INTO public.notificaciones (
          user_id,
          reserva_id,
          tipo,
          reminder_key,
          titulo,
          mensaje,
          leida
        )
        VALUES (
          v_rec.user_id,
          v_rec.id,
          'reservation_reminder',
          '1h',
          'Tu reserva comienza pronto',
          'Tu reserva del ' || v_cub_label || ' comienza en aproximadamente 1 hora.',
          false
        )
        ON CONFLICT (reserva_id, reminder_key)
        WHERE reserva_id IS NOT NULL
          AND tipo = 'reservation_reminder'
          AND reminder_key IS NOT NULL
        DO NOTHING
        RETURNING id INTO v_inserted_id;

        IF v_inserted_id IS NOT NULL THEN
          v_created_1h := v_created_1h + 1;
        END IF;
      END IF;

    EXCEPTION WHEN OTHERS THEN
      -- Punto 20: Si falla un recordatorio, registrar warning sin alterar la reserva ni detener el lote
      RAISE WARNING 'Error al procesar recordatorio para reserva %: %', v_rec.id, SQLERRM;
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'success', true,
    'evaluated_at', v_now,
    'timezone', 'America/El_Salvador',
    'created_24h', v_created_24h,
    'created_1h', v_created_1h
  );
END;
$$;

REVOKE ALL ON FUNCTION public.process_reservation_reminders(TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_reservation_reminders(TIMESTAMPTZ) TO authenticated;

-- 6. Programar tarea automática en Supabase con pg_cron cada 5 minutos ('*/5 * * * *')
-- Sin silenciar errores: si pg_cron no está disponible o falla la programación,
-- aborta la transacción con un mensaje explícito.
DO $$
DECLARE
  v_job_id BIGINT;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_available_extensions WHERE name = 'pg_cron'
  ) THEN
    RAISE EXCEPTION 'La extensión pg_cron no está disponible en esta instancia de Supabase. Habilítala en Database -> Extensions -> pg_cron.';
  END IF;

  CREATE EXTENSION IF NOT EXISTS pg_cron;

  -- Eliminar programación previa si existiera para garantizar exactamente un único job activo
  FOR v_job_id IN
    SELECT jobid
    FROM cron.job
    WHERE jobname = 'cubibook_process_reservation_reminders'
  LOOP
    PERFORM cron.unschedule(v_job_id);
  END LOOP;

  PERFORM cron.schedule(
    'cubibook_process_reservation_reminders',
    '*/5 * * * *',
    $cron$SELECT public.process_reservation_reminders();$cron$
  );
END $$;

NOTIFY pgrst, 'reload schema';

COMMIT;
