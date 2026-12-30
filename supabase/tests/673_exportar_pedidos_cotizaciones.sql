-- Excel de pedidos y cotizaciones (decisión 8): el archivo lee con la sesión de la persona y en páginas de 1.000. Aquí se comprueba
-- qué filas y qué precios entrega la base a cada perfil, y que las páginas unidas no pierden ni repiten. Se deshace todo.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.como(p uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true) $$;
-- Páginas de 1.000 en el orden de la pantalla: filas, distintas y suma por moneda.
create function pg_temp.cotizaciones_por_paginas() returns text language plpgsql as $$
declare v_ids uuid[] := '{}'; v_usd numeric := 0; v_bob numeric := 0; n int; k uuid[]; u numeric; b numeric;
begin
  for i in 0..20 loop
    select count(*), coalesce(array_agg(id), '{}'), coalesce(sum(precio_base * toneladas) filter (where moneda = 'USD'), 0), coalesce(sum(precio_base * toneladas) filter (where moneda = 'BOB'), 0)
      into n, k, u, b
      from (select * from public.cotizaciones where estado <> 'reemplazada' and nota_interna = 'prueba 673' order by creado_en desc, id limit 1000 offset i * 1000) x;
    v_ids := v_ids || k; v_usd := v_usd + u; v_bob := v_bob + b;
    exit when n < 1000;
  end loop;
  return format('%s/%s USD %s Bs %s', cardinality(v_ids), (select count(distinct x) from unnest(v_ids) x), v_usd::bigint, v_bob::bigint);
end $$;
grant execute on function pg_temp.cotizaciones_por_paginas(), pg_temp.como(uuid), pg_temp.verificar(boolean, text) to authenticated;

insert into auth.users (email) values ('ger673@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com673@reynales.test') returning id as com \gset
insert into auth.users (email) values ('log673@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pla673@reynales.test') returning id as pla \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'pla';
insert into auth.users (email) values ('otr673@reynales.test') returning id as otr \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otr';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente propio 673', 'PE', :'com') returning id as propio \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente ajeno 673', 'PE', :'otr') returning id as ajeno \gset
insert into public.productos (nombre, presentacion) values ('Harina 673', 'Sacos de 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset

-- 1.205 cotizaciones con la misma hora de creación (el orden lo decide el id): 200 en Bs; las 5 últimas, de otro comercial.
set local session_replication_role = replica;
insert into public.cotizaciones (anio, numero, estado, cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, moneda, tipo_cambio, terminos_pago, medio_pago, nota_interna)
select 2026, 967300 + g, 'enviada', case when g > 1200 then :'ajeno'::uuid else :'propio'::uuid end, :'prod', 10, 'FCA', :'dst', '2027-12-31', 100,
       case when g <= 200 then 'BOB' else 'USD' end, case when g <= 200 then 7 end, 'anticipado', 'transferencia', 'prueba 673'
  from generate_series(1, 1205) g;
insert into public.pedidos (codigo, cliente_id, producto, destino_id, incoterm, toneladas, entrega_hasta, estado)
select 'P673-' || g, case when g > 1200 then :'ajeno'::uuid else :'propio'::uuid end, 'Harina 673', :'dst', 'FCA', 10, '2027-12-31', 'confirmado' from generate_series(1, 1205) g;
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, medio_pago)
select id, 100, 'USD', 'anticipado', 'transferencia' from public.pedidos where codigo like 'P673-%';
set local session_replication_role = origin;

set local role authenticated;
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.cotizaciones_por_paginas() = '1205/1205 USD 1005000 Bs 200000', 'gerencia: 1.205 cotizaciones, cada una una vez, y cada moneda por separado');
select pg_temp.verificar((select count(*) = 1205 from public.condiciones_pedido k join public.pedidos p on p.id = k.pedido_id where p.codigo like 'P673-%'), 'gerencia ve el precio de los 1.205 pedidos');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.cotizaciones_por_paginas() = '1200/1200 USD 1000000 Bs 200000', 'el comercial recibe solo las cotizaciones de sus clientes');
select pg_temp.verificar((select count(*) = 1200 from public.pedidos where codigo like 'P673-%'), 'y solo los pedidos de sus clientes');
select pg_temp.verificar((select count(*) = 0 from public.pedidos p join public.condiciones_pedido k on k.pedido_id = p.id where p.cliente_id = :'ajeno'), 'sin precios ajenos');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) = 1205 from public.pedidos where codigo like 'P673-%'), 'logística recibe los pedidos');
select pg_temp.verificar((select count(*) = 0 from public.condiciones_pedido) and (select count(*) = 0 from public.cotizaciones), 'logística no recibe ningún precio ni cotización');
select pg_temp.como(:'pla');
select pg_temp.verificar((select count(*) = 0 from public.pedidos) and (select count(*) = 0 from public.cotizaciones), 'la tableta de planta no recibe nada');
rollback;
