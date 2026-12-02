-- Reversión de 20270128000100_estiba.sql (Almacén · Fase D2: estiba por saco).
-- Borra las cuadrillas, tarifas, ajustes y pagos de estiba y la cuadrilla de cada camión.
drop trigger if exists asignaciones_estiba_cierre on public.asignaciones;
drop function if exists public.pagar_estiba(date, uuid);
drop function if exists public.liquidacion_estiba(date);
drop function if exists public.calcular_estiba(date);
drop function if exists public.quitar_ajuste_estiba(uuid);
drop function if exists public.agregar_ajuste_estiba(date, uuid, numeric, text);
drop function if exists public.trg_estiba_cierre();
drop function if exists public.asignar_cuadrilla(uuid, uuid);
drop function if exists public.fijar_estiba_obligatoria(boolean);
drop function if exists public.fijar_tarifa_estiba(text, numeric);
drop function if exists public.guardar_cuadrilla(uuid, text, text, text, boolean);
drop function if exists public.estiba_pagada(date, uuid);
drop function if exists public.unidades_estiba(uuid);
drop function if exists public.semana_estiba(timestamptz);
drop function if exists public.estiba_cuadrilla_obligatoria();
drop table if exists public.pagos_estiba;
drop table if exists public.ajustes_estiba;
alter table public.asignaciones drop column if exists cuadrilla_id;
drop table if exists public.tarifas_estiba;
drop table if exists public.cuadrillas;
delete from public.configuracion where clave = 'estiba_cuadrilla_obligatoria';
