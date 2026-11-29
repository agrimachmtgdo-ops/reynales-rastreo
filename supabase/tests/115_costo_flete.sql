-- Reportes R6: costo del flete por camión (tarifa de la solicitud + ajuste), en bolivianos.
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

insert into auth.users (email) values ('adm115@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log115@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger115@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com115@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm115@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 115', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 115 A') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 115 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 115 A') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t2', 'Chofer 115 B') returning id as c2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1151AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '1152BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t2', '1153CCC') returning id as v3 \gset

-- Pedido con un envío y sus dos solicitudes de camiones (una por viaje en Bs, otra por tonelada en USD).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cli', 'orden_compra', 'OC-115', 'producto', 'Maní',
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
-- Ajuste por camión
-- ---------------------------------------------------------------------------
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_ajuste_costo(%L, 100, %L, %L)', :'a1', 'USD', 'estadía')) like '%Solo el administrador o logística%',
  'gerencia no anota ajustes');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_ajuste_costo(%L, 100, %L, null)', :'a1', 'USD')) like '%motivo%',
  'el ajuste lleva motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_ajuste_costo(%L, 100, %L, %L)', :'a1', 'EUR', 'x')) is not null,
  'la moneda es BOB o USD');
select public.fijar_ajuste_costo(:'a1', 100, 'USD', 'Estadía de 1 día') \g /dev/null
select public.fijar_ajuste_costo(:'a3', 500, 'BOB', 'Viaje sin solicitud') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_usd(7)')) like '%Solo el administrador%',
  'logística no cambia el tipo de cambio');
reset role;
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id in (:'a1', :'a3') and detalle ->> 'motivo' = 'ajuste_costo') = 2,
  'cada ajuste queda en el historial');
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id in (:'a1', :'a3') and detalle ->> 'motivo' = 'ajuste_costo' and detalle ? 'monto') = 0,
  'el historial no muestra montos');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_ajuste) = 0, 'comercial no lee los ajustes');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.costos_ajuste (asignacion_id, monto, motivo) values (%L, 1, %L)', :'a2', 'x')) is not null,
  'nadie escribe la tabla directamente');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_ajuste where asignacion_id in (:'a1', :'a3')) = 2, 'gerencia lee los ajustes');
reset role;

-- ---------------------------------------------------------------------------
-- Reporte de costos
-- ---------------------------------------------------------------------------
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reporte_costos(%L, %L)', :'hoy'::date - 7, :'hoy')) like '%Solo administración, logística y gerencia%',
  'comercial no ve costos');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reporte_costos(%L, %L)', :'hoy'::date - 7, :'hoy')) is not null,
  'almacén no ve costos');
reset role;

select pg_temp.como(:'ger');
set role authenticated;
select public.reporte_costos(:'hoy'::date - 7, :'hoy') as rep \gset
reset role;
create temp table filas as
  select (x ->> 'asignacion_id')::uuid as id, (x ->> 'costo_bs')::numeric as costo, (x ->> 'costo_tarifa_bs')::numeric as tarifa,
         (x ->> 'ajuste_bs')::numeric as ajuste, (x ->> 'sin_tarifa')::boolean as sin_tarifa
    from jsonb_array_elements((:'rep'::jsonb) -> 'camiones') x
   where (x ->> 'mision_id')::uuid = :'m1';
select pg_temp.verificar((:'rep'::jsonb ->> 'tipo_cambio')::numeric = 6.96, 'tipo de cambio inicial 6,96');
select pg_temp.verificar((select count(*) from filas) = 3, 'gerencia ve los 3 camiones de la misión');
select pg_temp.verificar((select tarifa = 3000 and ajuste = 696 and costo = 3696 from filas where id = :'a1'),
  'por viaje: tarifa 3.000 Bs más estadía de 100 USD (696 Bs)');
select pg_temp.verificar((select tarifa = 4036.80 and ajuste is null and costo = 4036.80 from filas where id = :'a2'),
  'por tonelada en USD: 20 × 29 t × 6,96 = 4.036,80 Bs');
select pg_temp.verificar((select sin_tarifa and costo = 500 from filas where id = :'a3'),
  'sin solicitud: solo el ajuste, y se marca sin tarifa');

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_tipo_cambio_usd(0.5)') is not null, 'el tipo de cambio debe ser razonable');
select public.fijar_tipo_cambio_usd(7) \g /dev/null
select pg_temp.verificar(((public.reporte_costos(:'hoy'::date - 7, :'hoy') -> 'camiones') @> jsonb_build_array(jsonb_build_object('asignacion_id', :'a2', 'costo_bs', 4060.00))),
  'con 7 Bs por dólar el costo se recalcula');
select public.fijar_ajuste_costo(:'a3', null, 'BOB', null) \g /dev/null
select pg_temp.verificar(((public.reporte_costos(:'hoy'::date - 7, :'hoy') -> 'camiones') @> jsonb_build_array(jsonb_build_object('asignacion_id', :'a3', 'costo_bs', null))),
  'un ajuste vacío lo borra');
select pg_temp.verificar(jsonb_array_length(public.reporte_costos(:'hoy'::date - 60, :'hoy'::date - 30) -> 'camiones') = 0,
  'fuera del período no aparece');
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.reporte_costos(%L, %L)', :'hoy'::date - 7, :'hoy')) is not null, 'el público no ve costos');
reset role;

\echo '✔ 115_costo_flete'
