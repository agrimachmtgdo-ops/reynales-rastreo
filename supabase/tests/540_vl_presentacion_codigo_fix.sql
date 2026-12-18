-- Venta local · corrección 20280401000100: productos.presentacion es texto libre («Sacos de 50 kg»). La lista de precios y la
-- nota de venta la leen con presentacion_codigo(), la línea guarda el código y sus kg, y el expeller no se vende por nota.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ven540@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('ger540@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias)
values ('Harina 540', 'terminado', 'HA', 'Sacos de 50 kg', 180) returning id as ha \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias)
values ('Expeller 540', 'terminado', 'XP', 'Sacos de 40 kg', 180) returning id as xp \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias)
values ('Grano 540', 'terminado', 'GR', 'A granel', 180) returning id as gr \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 540', 'BO', '5400001') returning tercero_id as t1 \gset

select pg_temp.verificar(public.presentacion_codigo('Sacos de 50 kg') = 'saco_50' and public.presentacion_codigo('Sacos de 40 kg') = 'saco_40',
                         'presentacion_codigo lee el texto libre');

-- Precios: gerencia fija los tres; la lista muestra solo la harina.
select pg_temp.como(:'ger');
set role authenticated;
select public.vl_precio_fijar(:'yac', :'ha', 200, null);
select public.vl_precio_fijar(:'yac', :'xp', 150, null);
select public.vl_precio_fijar(:'yac', :'gr', 100, null);
select pg_temp.verificar((select count(*) = 1 from public.vl_precios_lista(:'yac') where producto_id = :'ha'),
                         'la lista de precios incluye el producto con «Sacos de 50 kg»');
select pg_temp.verificar((select count(*) = 0 from public.vl_precios_lista(:'yac') where producto_id in (:'xp', :'gr')),
                         'la lista de precios deja fuera el expeller y el granel');
reset role;

-- Nota: se vende la harina, se rechaza el expeller y el granel.
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1',
                           'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'xp', 'sacos', 5))))) like '%no se vende por saco%',
                         'el expeller no se vende por nota de venta');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1',
                           'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'gr', 'sacos', 5))))) like '%no se vende por saco%',
                         'el granel no se vende por nota de venta');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1', 'modalidad', 'retiro', 'forma_pago', 'contado',
  'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'ha', 'sacos', 10)))) as n1 \gset
reset role;
select pg_temp.verificar((select presentacion = 'saco_50' and kg_unidad = 50 and importe = 2000 from public.vl_lineas where nota_id = :'n1'),
                         'la línea guarda el código saco_50 y 50 kg por saco');
rollback;
