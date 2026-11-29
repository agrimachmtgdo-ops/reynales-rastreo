-- Reversión de M2 (avance sobre la ruta en la misión). Solo quita la función de lectura.
drop function if exists public.ruta_mision(uuid, numeric);
