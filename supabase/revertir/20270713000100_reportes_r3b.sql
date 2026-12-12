-- Reversión de Reportes R3b (eventos y liquidación de transportistas).
-- La migración solo agregó 3 tablas y 4 funciones (no reemplazó ninguna existente): se quitan.
-- Se pierden las reglas fijadas y las revisiones de eventos (no tocan otros datos).
set search_path = public, extensions;

drop function if exists public.fijar_regla_liquidacion(text, text, numeric, numeric, date);
drop function if exists public.revisar_evento_liquidacion(text, text, text, text);
drop function if exists public.eventos_transportistas(date, date);
drop function if exists public.regla_liquidacion(text, date);
drop table if exists public.cambios_evento_liquidacion;
drop table if exists public.eventos_liquidacion;
drop table if exists public.reglas_liquidacion;
