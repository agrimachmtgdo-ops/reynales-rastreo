-- Reversión de 20270801000100_llegada_estimada: quita la función de datos de llegada estimada.
-- Revertir junto con el PR del panel y la app (sin la función, esas pantallas muestran «Sin estimación»).
drop function if exists public.llegada_estimada_datos(uuid[], boolean);
