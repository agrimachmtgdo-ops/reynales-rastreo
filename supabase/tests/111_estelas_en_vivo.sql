-- M3: estela de las últimas horas de cada camión en curso (Tablero en vivo).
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
create function pg_temp.punto(lat double precision, lon double precision) returns extensions.geography language sql as $$
  select extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('log111@reynales.test') returning id as log \gset
insert into auth.users (email) values ('nadie111@reynales.test') returning id as nadie \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 111', 'BO') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 111') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 111') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1110EST') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1111EST') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1112EST') returning id as v3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'lpz', 'F-111') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v3') returning id as a3 \gset

-- a1: 3 h de viaje en línea recta hacia el norte (un punto cada 10 min) y un punto simulado.
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a1', now() - make_interval(mins => 180 - i * 10), pg_temp.punto(-19.0 + i * 0.01, -65.0) from generate_series(0, 18) i;
insert into public.posiciones (asignacion_id, capturado_en, punto, simulada) values (:'a1', now() - interval '1 minute', pg_temp.punto(-10, -60), true);
-- a2: un solo punto reciente (no alcanza para una línea).
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a2', now() - interval '5 minutes', pg_temp.punto(-17, -66));
-- a3: entregado, con recorrido reciente.
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a3', now() - make_interval(mins => 60 - i * 10), pg_temp.punto(-18.0 + i * 0.01, -64.0) from generate_series(0, 5) i;
update public.asignaciones set etapa = 'entregado' where id = :'a3';

-- Permisos.
select pg_temp.como(:'nadie');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.estelas_en_vivo()') like '%Sin permiso%', 'quien no es personal no ve las estelas');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.estelas_en_vivo()') like '%permission denied%', 'el público no puede llamar a la función');
reset role;

select pg_temp.como(:'log');
set role authenticated;
select public.estelas_en_vivo() as e \gset
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' = :'a1'), 'el camión en curso tiene estela');
select pg_temp.verificar((select jsonb_array_length(x -> 'puntos') between 2 and 5 from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' = :'a1'),
  'la línea recta se simplifica a pocos puntos');
select pg_temp.verificar((select (x -> 'puntos' -> 0 ->> 0)::numeric between -18.94 and -18.93 from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' = :'a1'),
  'solo entra lo de las últimas 2 h (empieza hace 2 h, no hace 3 h)');
select pg_temp.verificar((select (x -> 'puntos' -> -1 ->> 0)::numeric = -18.82 from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' = :'a1'),
  'termina en el último punto real, sin el punto simulado');
select pg_temp.verificar((select count(*) = 0 from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' in (:'a2', :'a3')),
  'sin estela con un solo punto ni para camiones entregados');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.estelas_en_vivo(4)) x
                          where x ->> 'asignacion_id' = :'a1' and (x -> 'puntos' -> 0 ->> 0)::numeric = -19.0),
  'con 4 horas entra todo el viaje');
reset role;
