-- Reportes R7a: costo directo por camión, viajes por fecha de carga y cifras en Bs y $us.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm116@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log116@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger116@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com116@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm116@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 116', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 116 A') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 116 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 116 A') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t2', 'Chofer 116 B') returning id as c2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1161AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '1162BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '1163CCC') returning id as v3 \gset

-- Pedido con un envío y sus dos solicitudes de camiones (una por viaje en Bs, otra por tonelada en USD).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-116', 'producto', 'Maní',
  'toneladas', 87, 'entrega_hasta', (:'hoy'::date + 60)::text, 'destino_id', :'puno', 'incoterm', 'CPT')) as pa \gset
select public.guardar_programa(:'pa', jsonb_build_array(jsonb_build_object('toneladas', 87, 'entrega', (:'hoy'::date + 30)::text))) \g /dev/null
select public.confirmar_pedido(:'pa') \g /dev/null
select public.confirmar_programa(:'pa') \g /dev/null
reset role;
select id as e1 from public.programa_envios where pedido_id = :'pa' \gset
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, camiones_confirmados, tarifa, tarifa_tipo, moneda, estado)
values (:'e1', :'t1', 1, 1, 3000, 'viaje', 'BOB', 'confirmado') returning id as s1 \gset
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, camiones_confirmados, tarifa, tarifa_tipo, moneda, estado)
values (:'e1', :'t2', 2, 1, 20, 'tonelada', 'USD', 'confirmado') returning id as s2 \gset

insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', :'fab', :'puno', :'e1') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id, toneladas_cargadas)
values (:'m1', :'t1', :'c1', :'v1', :'s1', 29) returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id, toneladas_cargadas)
values (:'m1', :'t2', :'c2', :'v2', :'s2', 29) returning id as a2 \gset
-- Tercer camión sin solicitud (se paga con un ajuste).
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas)
values (:'m1', :'t2', :'c2', :'v3', 29) returning id as a3 \gset
select public.aplicar_etapa(x, 'en_ruta', 'despacho', now() - interval '2 days'), public.aplicar_etapa(x, 'entregado', 'despacho', now() - interval '1 hour')
  from unnest(array[:'a1', :'a2', :'a3']::uuid[]) x \g /dev/null
select pg_temp.verificar((select etapa = 'entregado' from public.misiones where id = :'m1'), 'la misión quedó entregada');

-- ---------------------------------------------------------------------------

-- Cuarto camión de otra misión, en camino (salió hoy, sin solicitud).
insert into public.transportistas (razon_social) values ('Trans 116 C') returning id as t3 \gset
insert into public.conductores (transportista_id, nombre) values (:'t3', 'Chofer 116 C') returning id as c3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t3', '1164DDD') returning id as v4 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'fab', :'puno') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas)
values (:'m2', :'t3', :'c3', :'v4', 30) returning id as a4 \gset
-- «Hoy» en hora de Bolivia: entre las 00:00 y las 00:10 de La Paz, hace 10 minutos sería ayer.
select public.aplicar_etapa(:'a4', 'en_ruta', 'despacho',
  greatest(now() - interval '10 minutes', (:'hoy'::date)::timestamp at time zone 'America/La_Paz')) \g /dev/null

-- ---------------------------------------------------------------------------
-- Costo directo
-- ---------------------------------------------------------------------------
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_costo_viaje(%L, 100, %L, %L)', :'a3', 'viaje', 'BOB')) like '%Solo el administrador o logística%',
  'gerencia no anota el costo del viaje');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_costo_viaje(%L, 0, %L, %L)', :'a3', 'viaje', 'BOB')) is not null, 'la tarifa debe ser mayor que cero');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_costo_viaje(%L, 10, %L, %L)', :'a3', 'kilo', 'BOB')) is not null, 'por viaje o por tonelada');
select public.fijar_costo_viaje(:'a3', 3480, 'viaje', 'BOB') \g /dev/null
select public.fijar_costo_viaje(:'a4', 15, 'tonelada', 'USD') \g /dev/null
-- El costo directo manda sobre la solicitud.
select public.fijar_costo_viaje(:'a1', 3500, 'viaje', 'BOB') \g /dev/null
select public.fijar_ajuste_costo(:'a1', 100, 'USD', 'Estadía') \g /dev/null
reset role;
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a3' and detalle ->> 'motivo' = 'costo_viaje' and detalle::text not like '%3480%') = 1,
  'el historial registra el cambio sin el monto');

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_viaje) = 0, 'comercial no lee los costos del viaje');
select pg_temp.verificar(pg_temp.error_de(format('select public.viajes_costos(%L, %L)', :'hoy', :'hoy')) is not null, 'comercial no ve el detalle de viajes');
select pg_temp.verificar(pg_temp.error_de('select * from public.costos_camiones(6.96)') is not null, 'la función interna no se llama desde afuera');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_viaje) = 0, 'almacén no lee los costos del viaje');
reset role;

-- ---------------------------------------------------------------------------
-- reporte_costos con costo directo y dólares (tipo de cambio 6,96)
-- ---------------------------------------------------------------------------
select pg_temp.como(:'ger');
set role authenticated;
select public.reporte_costos(:'hoy'::date - 7, :'hoy') as rep \gset
select public.viajes_costos(:'hoy'::date - 3, :'hoy') as via \gset
select public.viajes_costos(:'hoy', :'hoy', null, 'en_camino') as hoy_camino \gset
select public.viajes_costos(:'hoy'::date - 3, :'hoy', :'t2') as via_t2 \gset
reset role;
create temp table r as
  select (x ->> 'asignacion_id')::uuid as id, x ->> 'origen_tarifa' as origen, (x ->> 'costo_bs')::numeric as bs, (x ->> 'costo_usd')::numeric as usd
    from jsonb_array_elements((:'rep'::jsonb) -> 'camiones') x where (x ->> 'mision_id')::uuid = :'m1';
select pg_temp.verificar((select origen = 'directo' and bs = 4196 and usd = 602.87 from r where id = :'a1'),
  'directo manda sobre la solicitud: 3.500 Bs + 100 USD = 4.196 Bs = 602,87 USD');
select pg_temp.verificar((select origen = 'solicitud' and bs = 4036.80 and usd = 580 from r where id = :'a2'),
  'solicitud 20 USD/t × 29 t = 580 USD = 4.036,80 Bs');
select pg_temp.verificar((select origen = 'directo' and bs = 3480 and usd = 500 from r where id = :'a3'),
  'camión sin solicitud: 3.480 Bs = 500 USD');

create temp table v as
  select (x ->> 'asignacion_id')::uuid as id, x ->> 'etapa' as etapa, x ->> 'chofer' as chofer, (x ->> 'costo_bs')::numeric as bs, (x ->> 'costo_usd')::numeric as usd
    from jsonb_array_elements((:'via'::jsonb) -> 'viajes') x where (x ->> 'asignacion_id')::uuid in (:'a1', :'a2', :'a3', :'a4');
select pg_temp.verificar((select count(*) from v) = 4, 'el detalle por fecha de carga trae los 4 camiones, también el que va en camino');
select pg_temp.verificar((select etapa = 'en_ruta' and bs = 3132 and usd = 450 and chofer = 'Chofer 116 C' from v where id = :'a4'),
  'camión en camino: 15 USD/t × 30 t = 450 USD = 3.132 Bs');
select pg_temp.verificar((select count(*) from jsonb_array_elements((:'hoy_camino'::jsonb) -> 'viajes') x where (x ->> 'asignacion_id')::uuid in (:'a1', :'a2', :'a3', :'a4')) = 1,
  'hoy y en camino: solo el camión que salió hoy');
select pg_temp.verificar((select count(*) from jsonb_array_elements((:'via_t2'::jsonb) -> 'viajes') x where (x ->> 'asignacion_id')::uuid in (:'a1', :'a2', :'a3', :'a4')) = 2,
  'filtro por transportista');

select pg_temp.como(:'log');
set role authenticated;
select public.fijar_costo_viaje(:'a3', null, 'viaje', 'BOB') \g /dev/null
select pg_temp.verificar(((public.viajes_costos(:'hoy'::date - 3, :'hoy') -> 'viajes') @> jsonb_build_array(jsonb_build_object('asignacion_id', :'a3', 'costo_bs', null))),
  'una tarifa vacía quita el costo directo');
select pg_temp.verificar(pg_temp.error_de(format('select public.viajes_costos(%L, %L, null, %L)', :'hoy', :'hoy', 'x')) is not null, 'estado no válido');
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.viajes_costos(%L, %L)', :'hoy', :'hoy')) is not null, 'el público no ve viajes con costo');
reset role;

\echo '✔ 116_costo_viaje'
