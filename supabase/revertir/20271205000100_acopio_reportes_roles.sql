-- Reversión de 20271205000100_acopio_reportes_roles.sql (Fase 1 · E · reportes del acopio, tablero y permisos en un solo
-- lugar). Esa migración solo agregó funciones de lectura: no hay datos que perder. Quita los reportes, su resumen y sus ayudas
-- internas, el tablero, las opciones de los filtros y acopio_permisos(). Las Partes A a D no se tocan (el panel sin estas funciones muestra
-- «Los reportes del acopio no están disponibles en esta base» y la página del acopio sin tablero).
begin;

drop function if exists public.opciones_reportes_acopio();
drop function if exists public.resumen_reporte_acopio(text, date, date, uuid, text, uuid, text, integer);
drop function if exists public.acopio_resumen_pagos(date, date, uuid, text);
drop function if exists public.acopio_resumen_saldos(uuid, text);
drop function if exists public.acopio_resumen_liquidaciones(date, date, uuid, text, uuid);
drop function if exists public.acopio_resumen_microlotes(date, date, uuid, text, uuid, integer);
drop function if exists public.acopio_resumen_calidad(date, date, uuid, text, uuid);
drop function if exists public.acopio_resumen_recepcion(date, date, uuid, text, uuid, text);
drop function if exists public.tablero_acopio();
drop function if exists public.reporte_acopio_saldos(uuid, text);
drop function if exists public.reporte_acopio_pagos(date, date, uuid, text, uuid);
drop function if exists public.reporte_acopio_liquidaciones(date, date, uuid, text, uuid);
drop function if exists public.reporte_acopio_calidad(date, date, uuid, text, uuid);
drop function if exists public.reporte_acopio_microlotes(date, date, uuid, text, uuid);
drop function if exists public.reporte_acopio_recepcion(date, date, uuid, text, uuid);
drop function if exists public.acopio_reporte_completo(text, date, date, uuid, text, uuid);
drop function if exists public.acopio_filas_json(text, date, date, uuid, text, uuid, integer);
drop function if exists public.acopio_filas_saldos(uuid, text);
drop function if exists public.acopio_filas_pagos(date, date, uuid, text);
drop function if exists public.acopio_filas_liquidaciones(date, date, uuid, text, uuid);
drop function if exists public.acopio_filas_calidad(date, date, uuid, text, uuid);
drop function if exists public.acopio_filas_microlotes(date, date, uuid, text, uuid);
drop function if exists public.acopio_filas_recepcion(date, date, uuid, text, uuid);
drop function if exists public.acopio_texto_zona(text);
drop function if exists public.acopio_vencimiento(integer);
drop function if exists public.acopio_tramo_antiguedad(integer);
drop function if exists public.acopio_max_filas_reporte();
drop function if exists public.acopio_zona_normal(text);
drop function if exists public.acopio_exigir_reporte(text, date, date);
drop function if exists public.acopio_ve_reporte(text);
drop function if exists public.acopio_permisos();

commit;
