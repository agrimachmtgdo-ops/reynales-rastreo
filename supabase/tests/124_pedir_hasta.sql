-- Pedir camiones T1: «va hasta» (transbordo del catálogo) y pedido de camiones del tramo 2.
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
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated;

insert into auth.users (email) values ('adm124@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com124@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.clientes (razon_social, pais) values ('Cliente 124', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 124 A') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 124 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t2', 'Chofer 124') returning id as c2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '1240BBB') returning id as v2 \gset

select pg_temp.como(:'com');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-124', 'producto', 'Maní',
  'toneladas', 58, 'entrega_hasta', '2026-12-31', 'destino_id', :'puno', 'incoterm', 'CPT')) as ped \gset
select public.guardar_programa(:'ped', '[{"toneladas": 29, "entrega": "2026-12-10", "carga": "2026-12-07"}, {"toneladas": 29, "entrega": "2026-12-17", "carga": "2026-12-14"}]'::jsonb) \g /dev/null
select public.confirmar_pedido(:'ped');
select public.confirmar_programa(:'ped') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'ped' and numero = 1 \gset
select id as e2 from public.programa_envios where pedido_id = :'ped' and numero = 2 \gset

select pg_temp.como(:'adm');
set role authenticated;
-- Validaciones del punto de transbordo.
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_hasta => %L)', :'e1', :'t1', :'fab')) like 'Elija el punto de transbordo%',
  'el transbordo no puede ser una fábrica');
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_hasta => %L)', :'e1', :'t1', :'puno')) like 'El punto de transbordo es el mismo destino final%',
  'el transbordo no puede ser el destino final');
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_tramo => 2::smallint)', :'e1', :'t2')) like 'Primero pida los camiones del tramo 1 con transbordo%',
  'no se pide el tramo 2 sin transbordo en el tramo 1');

-- Tramo 1 hasta La Paz (transbordo).
select public.pedir_camiones(:'e1', :'t1', 1, null, 1200, 'viaje', 'BOB', null, 1::smallint, :'lpz') as s1 \gset
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1)', :'e1', :'t2')) like 'Los otros camiones de este envío van hasta La Paz%',
  'todos los camiones del tramo 1 van al mismo lugar');
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_tramo => 2::smallint, p_hasta => %L)', :'e1', :'t2', :'lpz')) like 'El tramo 2 va siempre al destino final%',
  'el tramo 2 no lleva «va hasta»');
-- Tramo 2: otra empresa, y el mismo transportista del tramo 1 también puede.
select public.pedir_camiones(:'e1', :'t2', 1, null, 900, 'viaje', 'BOB', null, 2::smallint) as s2 \gset
select pg_temp.verificar(
  pg_temp.error_de(format('select public.pedir_camiones(%L, %L, 1, p_tramo => 2::smallint)', :'e1', :'t2')) like 'Ese transportista ya tiene un pedido abierto para este tramo%',
  'no se duplica el pedido abierto en el mismo tramo');
select public.pedir_camiones(:'e1', :'t1', 1, null, null, 'viaje', 'BOB', null, 2::smallint) as s3 \gset
select public.anular_solicitud(:'s3');
select pg_temp.verificar(
  (select camiones_pedidos = 1 from public.resumen_programa(null, null, :'e1')),
  'el programa cuenta solo los camiones del tramo 1');
select pg_temp.verificar(
  (select presentacion is null and hasta_id is null and tramo = 2 from public.solicitudes_camiones where id = :'s2'),
  'el tramo 2 no hereda la hora de presentación en fábrica');

-- La misión nace con su tramo 2 en el punto del catálogo y la empresa del tramo 2.
select public.crear_mision_envio(:'e1', :'fab') as m1 \gset
reset role;
select pg_temp.verificar(
  (select ubicacion_id = :'lpz'::uuid and lugar_inicio = 'La Paz' and transportista_id = :'t2'::uuid
     from public.tramos where mision_id = :'m1' and numero = 2),
  'al crear la misión se crea el tramo 2 con el punto de transbordo y su empresa');

-- Placas del tramo 2 quedan en el tramo 2 y con costo.
select pg_temp.como(:'adm');
set role authenticated;
select public.responder_solicitud(:'s2', 1);
select public.agregar_camion_solicitud(:'s2', :'c2', :'v2') as a2 \gset
select public.responder_solicitud(:'s1', 1);
reset role;
select pg_temp.verificar((select tramo = 2 and solicitud_id = :'s2'::uuid from public.asignaciones where id = :'a2'),
  'el camión cargado desde un pedido del tramo 2 queda en el tramo 2');
select pg_temp.verificar(
  (select costo ->> 'BOB' = '2100.00' from public.resumen_programa(null, null, :'e1')),
  'el costo del flete suma los dos tramos (1.200 + 900 Bs)');

-- Envío 2: con la misión ya creada, el primer pedido de transbordo le agrega el tramo 2.
select pg_temp.como(:'adm');
set role authenticated;
select public.crear_mision_envio(:'e2', :'fab') as m2 \gset
select public.pedir_camiones(:'e2', :'t1', 1, null, null, 'viaje', 'BOB', null, 1::smallint, :'lpz') \g /dev/null
reset role;
select pg_temp.verificar(exists (select 1 from public.tramos where mision_id = :'m2' and numero = 2 and ubicacion_id = :'lpz'),
  'un pedido con transbordo agrega el tramo 2 a la misión que ya existía');
