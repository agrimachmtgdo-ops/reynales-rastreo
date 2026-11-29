-- Llegada a destino automática (2 km) y anotada por logística.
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

insert into auth.users (email) values ('adm106@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger106@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
insert into public.clientes (razon_social, pais) values ('Cliente 106', 'PE') returning id as cli \gset
select id as dest, lat as dlat, lon as dlon from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 106') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 106') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1060ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1061ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1062ABC') returning id as v3 \gset
-- m1: directo a Puno. m2: con transbordo (el camión de fábrica no llega al destino final).
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'dest', 'F-106') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'dest', 'F-106B') returning id as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id) values (:'m2', 2, :'t1');
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m2', :'t1', :'c1', :'v3', 2) returning id as b2 \gset

create function pg_temp.punto(lat double precision, lon double precision) returns extensions.geography language sql as $$
  select extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography $$;

-- Programado: no se anota aunque esté en el destino.
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '5 hours', pg_temp.punto(:dlat, :dlon));
select pg_temp.verificar((select llegada_destino is null from public.asignaciones where id = :'a1'), 'un camión programado no marca llegada');

select public.aplicar_etapa(:'a1', 'en_ruta', 'despacho', now() - interval '4 hours') \g /dev/null
select public.aplicar_etapa(:'a2', 'en_ruta', 'despacho', now() - interval '4 hours') \g /dev/null
select public.aplicar_etapa(:'b2', 'en_ruta', 'despacho', now() - interval '4 hours') \g /dev/null

-- Lejos (≈ 50 km): nada. Simulada en el destino: nada.
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '3 hours', pg_temp.punto(:dlat + 0.45, :dlon));
insert into public.posiciones (asignacion_id, capturado_en, punto, simulada) values (:'a1', now() - interval '170 minutes', pg_temp.punto(:dlat, :dlon), true);
-- Ubicación en el destino de antes de iniciar el viaje, que llega tarde: no cuenta.
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '6 hours', pg_temp.punto(:dlat, :dlon));
select pg_temp.verificar((select llegada_destino is null from public.asignaciones where id = :'a1'), 'lejos del destino, con GPS simulado o antes de salir no marca llegada');

-- A ≈ 1,1 km: llega. Luego una ubicación anterior, también dentro del radio (llegó tarde por falta de señal).
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '60 minutes', pg_temp.punto(:dlat + 0.01, :dlon));
select pg_temp.verificar((select llegada_destino between now() - interval '61 minutes' and now() - interval '59 minutes' from public.asignaciones where id = :'a1'),
  'a menos de 2 km del destino se anota la llegada');
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '90 minutes', pg_temp.punto(:dlat + 0.005, :dlon));
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '30 minutes', pg_temp.punto(:dlat, :dlon));
select pg_temp.verificar((select llegada_destino between now() - interval '91 minutes' and now() - interval '89 minutes' from public.asignaciones where id = :'a1'),
  'si las ubicaciones llegan desordenadas, queda la más temprana');
select pg_temp.verificar((select count(*) from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'llegada_destino') = 1,
  'el historial muestra la llegada una sola vez');

-- Transbordo: el camión de fábrica no marca llegada al destino final; el del tramo 2 sí.
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a2', now() - interval '20 minutes', pg_temp.punto(:dlat, :dlon));
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'b2', now() - interval '10 minutes', pg_temp.punto(:dlat, :dlon));
select pg_temp.verificar((select llegada_destino is null from public.asignaciones where id = :'a2'), 'el camión del tramo 1 con transbordo no llega al destino final');
select pg_temp.verificar((select llegada_destino is not null from public.asignaciones where id = :'b2'), 'el camión del último tramo marca la llegada');

-- Anotada por logística.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada_destino(%L, now())', :'a1')) like 'Solo el administrador o logística%',
  'gerencia no anota llegadas');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada_destino(%L, now())', :'a2')) like 'La llegada a destino es solo%',
  'no se anota en un camión que no lleva la carga al cliente');
select public.registrar_llegada_destino(:'a1', now() - interval '100 minutes') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.trg_llegada_destino()')) is not null, 'la función del disparador es interna');
reset role;
select pg_temp.verificar((select llegada_destino between now() - interval '101 minutes' and now() - interval '99 minutes' from public.asignaciones where id = :'a1'),
  'logística corrige la llegada');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and origen = 'despacho' and detalle ->> 'motivo' = 'llegada_destino'
  and not (detalle ->> 'automatica')::boolean), 'la corrección queda en el historial');
