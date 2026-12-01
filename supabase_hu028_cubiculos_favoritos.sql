-- ==============================================================================
-- CUBIBOOK - HU028: CUBÍCULOS FAVORITOS POR ESTUDIANTE
-- Permite a cada estudiante marcar, desmarcar y consultar sus propios cubículos
-- favoritos en una entidad independiente sin modificar public.cubiculos ni
-- mezclarse con reservas o lista de espera.
--
-- Reglas de arquitectura y seguridad:
-- 1. Tabla dedicada public.user_favorite_cubicles:
--    - Clave primaria compuesta (user_id, cubiculo_id) que impide físicamente
--      duplicados para el mismo usuario y cubículo.
--    - Claves foráneas con ON DELETE CASCADE hacia auth.users(id) y public.cubiculos(id):
--      * Impide marcar un cubículo inexistente.
--      * Limpia automáticamente la relación si el cubículo es eliminado.
-- 2. Row Level Security (RLS) estricta basada en auth.uid() = user_id:
--    - SELECT: el estudiante solo ve sus propios favoritos.
--    - INSERT: el estudiante solo puede insertar con user_id = auth.uid().
--    - DELETE: el estudiante solo puede eliminar sus propios favoritos.
--    - UPDATE: revocado (la relación solo se crea o se elimina).
-- 3. Independencia total:
--    - Marcar un cubículo como favorito NO altera ninguna regla de reserva
--      (siguen aplicando HU023, HU024, HU025, HU026, HU012 y HU019).
-- ==============================================================================

BEGIN;

-- 1. Tabla de cubículos favoritos por estudiante: public.user_favorite_cubicles (HU028.2, HU028.3, HU028.6)
CREATE TABLE IF NOT EXISTS public.user_favorite_cubicles (
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  cubiculo_id UUID NOT NULL REFERENCES public.cubiculos(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT user_favorite_cubicles_pkey PRIMARY KEY (user_id, cubiculo_id)
);

CREATE INDEX IF NOT EXISTS idx_user_favorite_cubicles_user
  ON public.user_favorite_cubicles (user_id, created_at DESC);

-- 2. Privilegios y políticas Row Level Security (RLS) estrictas (HU028.4, HU028.5)
ALTER TABLE public.user_favorite_cubicles ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.user_favorite_cubicles FROM PUBLIC, anon;
REVOKE UPDATE ON TABLE public.user_favorite_cubicles FROM authenticated;
GRANT SELECT, INSERT, DELETE ON TABLE public.user_favorite_cubicles TO authenticated;

DROP POLICY IF EXISTS "user_favorites_select_own" ON public.user_favorite_cubicles;
CREATE POLICY "user_favorites_select_own"
  ON public.user_favorite_cubicles
  FOR SELECT
  TO authenticated
  USING (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_favorites_insert_own" ON public.user_favorite_cubicles;
CREATE POLICY "user_favorites_insert_own"
  ON public.user_favorite_cubicles
  FOR INSERT
  TO authenticated
  WITH CHECK (auth.uid() = user_id);

DROP POLICY IF EXISTS "user_favorites_delete_own" ON public.user_favorite_cubicles;
CREATE POLICY "user_favorites_delete_own"
  ON public.user_favorite_cubicles
  FOR DELETE
  TO authenticated
  USING (auth.uid() = user_id);

NOTIFY pgrst, 'reload schema';

COMMIT;
