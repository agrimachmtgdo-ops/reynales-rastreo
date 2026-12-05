-- Reversión de 20270502000100_mantenimiento_t3b.sql. Se pierden las tareas de mantenimiento y su historial.
drop function if exists public.registrar_mantenimiento(uuid, jsonb);
drop function if exists public.guardar_tarea_mantenimiento(uuid, jsonb);
drop function if exists public.paradas_planificadas_equipo(uuid);
drop function if exists public.historial_mantenimiento(uuid);
drop function if exists public.mantenimiento_vencido_linea(uuid);
drop function if exists public.mantenimiento_planta();
drop function if exists public.estado_tarea_mantenimiento(uuid);
drop function if exists public.minutos_marcha_linea(uuid, timestamptz, timestamptz);
drop table if exists public.mantenimientos_hechos;
drop table if exists public.tareas_mantenimiento;
