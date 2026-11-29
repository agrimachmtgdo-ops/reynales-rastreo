-- Reversión de la estela del tablero (M3): solo quita la función de lectura.
drop function if exists public.estelas_en_vivo(numeric, numeric);
