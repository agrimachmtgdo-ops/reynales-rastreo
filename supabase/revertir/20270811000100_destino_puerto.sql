-- Reversión de O1 · Destino del camión en reglas marítimas. Vuelve generar_pedido_cotizacion a llevar el pedido al
-- lugar Incoterm y quita pedidos.lugar_incoterm_id.
-- Se niega si algún pedido ya tiene lugar Incoterm guardado (se perdería): revíselos antes.
-- Los pedidos que nacieron con destino en el puerto de embarque conservan ese destino.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.pedidos where lugar_incoterm_id is not null) then
    raise exception 'Hay pedidos con lugar Incoterm guardado: la reversión borraría ese dato. Revíselos antes de revertir.';
  end if;
end $$;

do $$
declare
  v_src text := replace(pg_get_functiondef('public.generar_pedido_cotizacion(uuid,date)'::regprocedure), E'\r\n', E'\n');
  v_de1 text := '''destino_id'', case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.puerto_embarque_id else c.lugar_id end,';
  v_a1 text := '''destino_id'', c.lugar_id,';
  v_de2 text := 'lugar_carga_id = c.lugar_carga_id, lugar_incoterm_id = case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.lugar_id end where id = v_pedido;';
  v_a2 text := 'lugar_carga_id = c.lugar_carga_id where id = v_pedido;';
begin
  if position(v_de1 in v_src) > 0 or position(v_de2 in v_src) > 0 then
    execute replace(replace(v_src, v_de1, v_a1), v_de2, v_a2);
  end if;
end $$;

alter table public.pedidos drop column if exists lugar_incoterm_id;
