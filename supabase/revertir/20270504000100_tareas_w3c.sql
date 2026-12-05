-- Reversión de 20270504000100_tareas_w3c.sql.
-- Se detiene si el equipo ya cargó o cerró tareas (manuales, hechas o canceladas a mano): solo se pueden
-- quitar las que la migración copió de las cotizaciones, porque su fecha sigue en cada cotización.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.tareas_comerciales where origen <> 'cotizacion' or estado = 'hecha') then
    raise exception 'Hay tareas comerciales del equipo; la reversión se detiene para no perderlas.';
  end if;
end $$;

drop trigger if exists tareas_desde_cotizacion on public.cotizaciones;
drop function if exists public.tarea_desde_cotizacion();
drop function if exists public.tarea_titulo_cotizacion(public.cotizaciones);
drop function if exists public.tareas_equipo_hoy();
drop function if exists public.tarea_avisada(uuid);
drop function if exists public.tarea_cancelar(uuid, text);
drop function if exists public.tarea_posponer(uuid, integer);
drop function if exists public.tarea_hecha(uuid, text, text, timestamptz);
drop function if exists public.tarea_guardar(uuid, jsonb);
drop function if exists public.tarea_a_cotizacion(uuid, timestamptz);
drop function if exists public.tarea_responsable_valido(uuid);
drop function if exists public.tarea_exigir(uuid);
drop table if exists public.tareas_comerciales;
drop function if exists public.tarea_puede_ver(uuid);
