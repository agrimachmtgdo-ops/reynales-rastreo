-- Seguimiento del cliente: datos del pedido (orden de compra, fecha comprometida, avance).
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm102@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into public.clientes (razon_social, pais) values ('Cliente 102', 'BO') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset

-- Pedido de 290 t en dos envíos de 145 t.
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-102', 'producto', 'Harina Integral',
  'toneladas', 290, 'entrega_hasta', (:'hoy'::date + 60)::text, 'destino_id', :'dest', 'incoterm', 'CPT')) as ped \gset
select public.guardar_programa(:'ped', jsonb_build_array(
  jsonb_build_object('toneladas', 145, 'entrega', (:'hoy'::date + 10)::text),
  jsonb_build_object('toneladas', 145, 'entrega', (:'hoy'::date + 20)::text))) \g /dev/null
select public.confirmar_pedido(:'ped') \g /dev/null
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', :'fab', :'dest', :'e1') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'fab', :'dest') returning id as msuelta \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'m1') as token \gset
select public.crear_enlace_seguimiento(:'msuelta') as token_suelta \gset
reset role;

set role anon;
select public.seguimiento_pedido_publico(:'token') as seg \gset
select pg_temp.verificar(public.seguimiento_pedido_publico(:'token_suelta') is null, 'una misión sin pedido no devuelve datos de pedido');
select pg_temp.verificar(public.seguimiento_pedido_publico('00000000000000000000000000000000') is null, 'un enlace inexistente no devuelve nada');
reset role;

select pg_temp.verificar(:'seg'::jsonb ->> 'orden_compra' = 'OC-102', 'el cliente ve su orden de compra');
select pg_temp.verificar((:'seg'::jsonb ->> 'envio_numero')::int = 1 and (:'seg'::jsonb ->> 'envios_total')::int = 2, 've el número de envío y el total');
select pg_temp.verificar((:'seg'::jsonb ->> 'entrega_comprometida')::date = :'hoy'::date + 10, 've la fecha comprometida del envío');
select pg_temp.verificar((:'seg'::jsonb ->> 'pedido_toneladas')::numeric = 290 and (:'seg'::jsonb ->> 'pedido_entregadas')::numeric = 0,
  've el total del pedido y lo entregado (aún nada)');

-- Enlace revocado: deja de responder.
update public.enlaces_seguimiento set estado = 'revocado' where token = :'token';
set role anon;
select pg_temp.verificar(public.seguimiento_pedido_publico(:'token') is null, 'un enlace revocado no devuelve datos');
reset role;
select pg_temp.verificar(not has_table_privilege('anon', 'public.pedidos', 'select'), 'anon sigue sin leer la tabla de pedidos');
