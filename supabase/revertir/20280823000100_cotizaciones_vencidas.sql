-- Revierte 20280823000100. Antes de quitar la columna, si hay fechas anotadas quedan copiadas en el esquema respaldos.
do $$
declare v_copia text := 'cotizaciones_perdida_en_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS');
begin
  if exists (select 1 from public.cotizaciones where perdida_en is not null) then
    create schema if not exists respaldos;
    execute format('create table respaldos.%I as select id, perdida_en from public.cotizaciones where perdida_en is not null', v_copia);
    execute format('alter table respaldos.%I enable row level security', v_copia);
    execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  end if;
end $$;
drop trigger cotizacion_perdida_en on public.cotizaciones;
drop function public.cotizacion_perdida_en();
alter table public.cotizaciones drop column perdida_en;
