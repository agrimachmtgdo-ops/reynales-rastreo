-- Reversión de 20270301000100_planta_catalogos.sql (catálogos de planta).
-- Se detiene si ya hay productores cargados, para no perder datos reales.
do $$ begin
  if exists (select 1 from public.productores) then
    raise exception 'Hay productores registrados: respáldelos antes de revertir.';
  end if;
end $$;
drop function if exists public.guardar_catalogo_planta(text, uuid, jsonb);
drop table if exists public.turnos_plantilla;
drop table if exists public.motivos_planta;
drop table if exists public.silos;
drop table if exists public.equipos_planta;
drop table if exists public.etapas_planta;
drop table if exists public.lineas_planta;
drop table if exists public.productores;
drop function if exists public.puede_editar_planta();
alter table public.productos drop column if exists alergeno, drop column if exists tipo_material;
