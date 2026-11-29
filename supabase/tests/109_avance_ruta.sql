-- M2: ruta aprobada de cada camión de la misión y su avance.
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

insert into auth.users (email) values ('log109@reynales.test') returning id as log \gset
insert into auth.users (email) values ('nadie109@reynales.test') returning id as nadie \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 109', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 109') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 109') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1090ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1091ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1092ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1093ABC') returning id as v4 \gset

-- Líneas [lon, lat]: fábrica → La Paz (≈ 790 km en línea) y La Paz → Puno.
\set l_fab_lpz '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496]]'
\set l_lpz_puno '[[-68.134,-16.496],[-69.039,-16.566],[-70.022,-15.840]]'
\set l_fab_puno '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496],[-69.039,-16.566],[-70.022,-15.840]]'

select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Fábrica → Puno', :'fab', :'puno', '{}', :'l_fab_puno', 1400000, 80000, 'google-drive') as r_puno \gset
select public.aprobar_ruta(:'r_puno');
select public.guardar_ruta('Fábrica → La Paz', :'fab', :'lpz', '{}', :'l_fab_lpz', 850000, 50000, 'google-drive') as r_lpz \gset
select public.aprobar_ruta(:'r_lpz');
select public.guardar_ruta('La Paz → Puno', :'lpz', :'puno', '{}', :'l_lpz_puno', 280000, 15000, 'driving-hgv') as r_lp \gset
select public.aprobar_ruta(:'r_lp');
-- Un borrador del mismo trayecto no se usa.
select public.guardar_ruta('Fábrica → Puno (borrador)', :'fab', :'puno', '{}', :'l_fab_lpz', 999000, 60000, 'google-drive') as r_borr \gset
reset role;

-- m1: directo a Puno, dos camiones (uno a mitad de camino, otro sin señal).
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-109') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
-- En Cochabamba (un punto del trazado) y 5 km al norte de la línea.
update public.asignaciones set ultima_lat = -17.389 + 0.045, ultima_lon = -66.157 where id = :'a1';

-- m2: con transbordo en La Paz.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-109B') returning id as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id, punto_inicio)
values (:'m2', 2, :'t1', extensions.st_setsrid(extensions.st_makepoint(-68.15, -16.50), 4326)::extensions.geography);
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v3') returning id as b1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m2', :'t1', :'c1', :'v4', 2) returning id as b2 \gset
update public.asignaciones set ultima_lat = -16.566, ultima_lon = -69.039 where id = :'b2';

-- Permisos.
select pg_temp.como(:'nadie');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.ruta_mision(%L)', :'m1')) like '%Sin permiso%', 'quien no es personal no ve la ruta de la misión');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.ruta_mision(%L)', :'m1')) like '%permission denied%', 'el público no puede llamar a la función');
reset role;

select pg_temp.como(:'log');
set role authenticated;
select public.ruta_mision(:'m1') as j1 \gset
select pg_temp.verificar((select jsonb_array_length(:'j1'::jsonb -> 'rutas') = 1), 'misión directa: una sola ruta en el mapa');
select pg_temp.verificar((select (:'j1'::jsonb -> 'rutas' -> 0 ->> 'id') = :'r_puno'), 'es la ruta aprobada origen → destino, no el borrador');
select pg_temp.verificar((select jsonb_array_length(:'j1'::jsonb -> 'rutas' -> 0 -> 'coordenadas') >= 2), 'la ruta trae su trazado');
select pg_temp.verificar((select (x ->> 'ruta_id') = :'r_puno' and (x ->> 'avance_pct')::int between 25 and 55
                                 and (x ->> 'recorrido_km')::numeric + (x ->> 'restante_km')::numeric between 1399.8 and 1400.2
                          from jsonb_array_elements(:'j1'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'a1'),
  'el camión en Cochabamba lleva un avance intermedio y recorrido + restante = distancia de la ruta');
select pg_temp.verificar((select (x ->> 'fuera_ruta_km')::numeric between 4 and 6
                          from jsonb_array_elements(:'j1'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'a1'),
  'informa a cuántos km está de la ruta (≈ 5 km)');
select pg_temp.verificar((select (x ->> 'ruta_id') = :'r_puno' and x -> 'avance_pct' = 'null'::jsonb
                          from jsonb_array_elements(:'j1'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'a2'),
  'el camión sin señal tiene ruta pero no avance');

select public.ruta_mision(:'m2') as j2 \gset
select pg_temp.verificar((select (x ->> 'ruta_id') = :'r_lpz'
                          from jsonb_array_elements(:'j2'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b1'),
  'transbordo: el tramo 1 usa la ruta que termina en el lugar de transbordo');
select pg_temp.verificar((select (x ->> 'ruta_id') = :'r_lp' and (x ->> 'restante_km')::numeric < 280
                          from jsonb_array_elements(:'j2'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b2'),
  'transbordo: el último tramo usa la ruta que llega al destino, la más cercana y corta');
select pg_temp.verificar((select jsonb_array_length(:'j2'::jsonb -> 'rutas') = 2), 'el mapa recibe las dos rutas de la misión con transbordo');
reset role;

-- Entregado: 100 %.
update public.asignaciones set etapa = 'entregado' where id = :'a1';
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select (x ->> 'avance_pct')::int = 100 and (x ->> 'restante_km')::numeric = 0
                          from jsonb_array_elements(public.ruta_mision(:'m1') -> 'avance') x where x ->> 'asignacion_id' = :'a1'),
  'un camión entregado figura con 100 % y 0 km restantes');

-- Sin ruta aprobada (se desactiva): el camión queda sin ruta.
reset role;
update public.rutas set activo = false where id = :'r_puno';
set role authenticated;
select pg_temp.verificar((select bool_and(x -> 'ruta_id' = 'null'::jsonb) and jsonb_array_length(public.ruta_mision(:'m1') -> 'rutas') = 0
                          from jsonb_array_elements(public.ruta_mision(:'m1') -> 'avance') x),
  'sin ruta aprobada y activa, la misión no muestra ruta');
select pg_temp.verificar(public.ruta_mision(gen_random_uuid()) is null, 'una misión inexistente devuelve vacío');
reset role;
update public.rutas set activo = true where id = :'r_puno';

-- Tablero en vivo: rutas_en_curso junta las misiones en curso sin repetir rutas.
select pg_temp.como(:'log');
set role authenticated;
select public.rutas_en_curso() as jt \gset
select pg_temp.verificar((select count(*) = count(distinct x ->> 'id') from jsonb_array_elements(:'jt'::jsonb -> 'rutas') x), 'el tablero no repite rutas');
select pg_temp.verificar((select count(*) >= 1 from jsonb_array_elements(:'jt'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b2' and x ->> 'ruta_id' = :'r_lp'),
  'el tablero trae el avance de cada camión en curso con su ruta');
select pg_temp.verificar((select bool_and(x ->> 'id' in (:'r_puno', :'r_lpz', :'r_lp')) from jsonb_array_elements(:'jt'::jsonb -> 'rutas') x), 'solo rutas aprobadas');
reset role;
select pg_temp.como(:'nadie');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.rutas_en_curso()') like '%Sin permiso%', 'quien no es personal no ve las rutas del tablero');
reset role;
