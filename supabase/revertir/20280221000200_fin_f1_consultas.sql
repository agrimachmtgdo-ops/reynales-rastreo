-- Reversión de 20280221000200_fin_f1_consultas.sql (Finanzas · F1: consultas del libro). Solo quita funciones.
set search_path = public, extensions;
drop function if exists public.fin_antiguedad(text);
drop function if exists public.fin_estado_cuenta(uuid, date, date);
drop function if exists public.fin_terceros_saldos(text, text);
drop function if exists public.fin_tercero_roles(uuid);
