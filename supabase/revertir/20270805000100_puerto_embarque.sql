-- Reversión de I1 · Puerto de embarque. Quita la regla de emisión, la herencia, la función de guardado y la columna.
-- Se niega si alguna cotización ya tiene puerto de embarque (se perdería): primero hay que decidir qué hacer con ellas.
do $$
begin
  if exists (select 1 from public.cotizaciones where puerto_embarque_id is not null) then
    raise exception 'Hay cotizaciones con puerto de embarque: la reversión borraría ese dato. Revíselas antes de revertir.';
  end if;
end $$;

drop trigger if exists cotizacion_exige_puerto on public.cotizaciones;
drop trigger if exists cotizacion_puerto_heredar on public.cotizaciones;
drop function if exists public.cotizacion_exige_puerto();
drop function if exists public.cotizacion_puerto_heredar();
drop function if exists public.cotizacion_entrega(uuid, jsonb);
drop function if exists public.es_regla_maritima(text);
drop index if exists public.cotizaciones_puerto_embarque_idx;
alter table public.cotizaciones drop column if exists puerto_embarque_id;
