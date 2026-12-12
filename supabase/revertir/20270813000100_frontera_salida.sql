-- Reversión de O4 · Frontera de salida. Vuelve generar_pedido_cotizacion sin frontera, quita funciones, disparador
-- y columnas. Se niega si alguna cotización o pedido ya tiene frontera de salida (se perdería): revíselos antes.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones where frontera_salida_id is not null)
     or exists (select 1 from public.pedidos where frontera_salida_id is not null) then
    raise exception 'Hay cotizaciones o pedidos con frontera de salida: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text := replace(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure), E'\r\n', E'\n');
  v_de text := 'frontera_salida_id = c.frontera_salida_id, lugar_carga_id = c.lugar_carga_id';
  v_a text := 'lugar_carga_id = c.lugar_carga_id';
begin
  if position(v_de in v_src) > 0 then execute replace(v_src, v_de, v_a); end if;
end $$;

drop trigger if exists cotizacion_frontera_heredar on public.cotizaciones;
drop function if exists public.cotizacion_frontera_heredar();
drop function if exists public.cotizacion_frontera_salida(uuid, uuid);
alter table public.cotizaciones drop column if exists frontera_salida_id;
alter table public.pedidos drop column if exists frontera_salida_id;
