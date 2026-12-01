-- Recorrido por tramos (precisión del GPS, opción 2): sobre la ruta, GPS, huecos punteados y puntos imposibles.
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
-- Punto a una fracción s del primer segmento de la ruta (fábrica → Cochabamba), corrido d grados al norte.
create function pg_temp.en_ruta(s double precision, d double precision default 0) returns extensions.geography language sql as $$
  select extensions.st_setsrid(extensions.st_makepoint(-63.956 - s * 2.201, -19.805 + s * 2.416 + d), 4326)::extensions.geography
$$;
create function pg_temp.tipos(j jsonb) returns text language sql as $$
  select string_agg(x ->> 'tipo', ',' order by n) from jsonb_array_elements(j) with ordinality as t(x, n)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('log132@reynales.test') returning id as log \gset
insert into auth.users (email) values ('nadie132@reynales.test') returning id as nadie \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.clientes (razon_social, pais) values ('Cliente 132', 'BO') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 132') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 132') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1320TRM') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1321TRM') returning id as v2 \gset

\set l_fab_lpz '[[-63.956,-19.805],[-66.157,-17.389],[-68.134,-16.496]]'
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Fábrica → La Paz 132', :'fab', :'lpz', '{}', :'l_fab_lpz', 850000, 50000, 'google-drive') as r1 \gset
select public.aprobar_ruta(:'r1');
reset role;

-- a1: con ruta aprobada. a2: hacia Puno, sin ruta aprobada.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'lpz', 'F-132') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'fab', :'puno', 'F-132B') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as a2 \gset

-- A: 21 puntos cada 30 s, unos 80 m al costado de la ruta.
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a1', now() - interval '3 hours' + make_interval(secs => i * 30), pg_temp.en_ruta(0.01 + i * 0.0019, 0.001) from generate_series(0, 20) i;
-- Un punto imposible (5 grados al norte, 30 s después).
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a1', now() - interval '3 hours' + interval '615 seconds', pg_temp.en_ruta(0.05, 5));
-- B: 15 minutos sin señal y 13 km más adelante; C: sigue por la ruta.
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a1', now() - interval '3 hours' + interval '25 minutes' + make_interval(secs => (i - 40) * 30), pg_temp.en_ruta(0.01 + i * 0.0019, -0.0005) from generate_series(40, 50) i;
-- D: se aparta de la ruta poco a poco (hasta ≈ 1,6 km).
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a1', now() - interval '3 hours' + interval '31 minutes' + make_interval(secs => k * 30), pg_temp.en_ruta(0.01 + (50 + k) * 0.0019, k * 0.002) from generate_series(1, 10) k;
-- Un punto simulado no cuenta.
insert into public.posiciones (asignacion_id, capturado_en, punto, simulada) values (:'a1', now() - interval '1 minute', pg_temp.en_ruta(0.9), true);
-- a2: tres puntos seguidos y uno tras 40 minutos (hueco).
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a2', now() - interval '2 hours' + make_interval(secs => i * 30), pg_temp.en_ruta(0.2 + i * 0.002, 0.3) from generate_series(0, 2) i;
insert into public.posiciones (asignacion_id, capturado_en, punto) values (:'a2', now() - interval '80 minutes', pg_temp.en_ruta(0.25, 0.3));

-- Permisos.
select pg_temp.como(:'nadie');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.recorrido_por_tramos(%L)', :'a1')) like '%Sin permiso%', 'quien no es personal no ve el recorrido');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.recorrido_por_tramos(%L)', :'a1')) like '%permission denied%', 'el público no puede llamar a la función');
reset role;

select pg_temp.como(:'log');
set role authenticated;
select public.recorrido_por_tramos(:'a1') as t1 \gset
select pg_temp.verificar(pg_temp.tipos(:'t1'::jsonb) = 'ruta,hueco,ruta,gps', 'tramos en orden: ruta, hueco sin señal, ruta, fuera de ruta (' || coalesce(pg_temp.tipos(:'t1'::jsonb), '—') || ')');
select pg_temp.verificar(not exists (
    select 1 from jsonb_array_elements(:'t1'::jsonb) x, jsonb_array_elements(x -> 'puntos') p where (p ->> 0)::numeric > -18),
  'el punto imposible y el simulado no se dibujan');
-- Los tramos sobre la ruta caen sobre el trazado (no al costado, donde estaba el GPS).
select pg_temp.verificar((
    -- (en grados, sobre el dibujo: esta ruta de prueba tiene muy pocos vértices)
    select max(extensions.st_distance(extensions.st_setsrid(extensions.st_makepoint((p ->> 1)::float8, (p ->> 0)::float8), 4326), r.trazado::extensions.geometry))
      from jsonb_array_elements(:'t1'::jsonb) x, jsonb_array_elements(x -> 'puntos') p, public.rutas r
     where r.id = :'r1' and x ->> 'tipo' in ('ruta', 'hueco')) < 0.0002,
  'los tramos sobre la ruta siguen el trazado');
select pg_temp.verificar((select (x -> 'puntos' -> -1 ->> 0)::numeric from jsonb_array_elements(:'t1'::jsonb) with ordinality t(x, n) order by n desc limit 1)
                         = round((-19.805 + 0.01 * 2.416 + 60 * 0.0019 * 2.416 + 0.02)::numeric, 5),
  'el último tramo termina en el último punto GPS real');
-- Los tramos se tocan: donde termina uno empieza el siguiente.
select pg_temp.verificar((
    select bool_and(a.x -> 'puntos' -> -1 = b.x -> 'puntos' -> 0)
      from jsonb_array_elements(:'t1'::jsonb) with ordinality a(x, n)
      join jsonb_array_elements(:'t1'::jsonb) with ordinality b(x, n) on b.n = a.n + 1),
  'los tramos quedan unidos, sin saltos entre uno y otro');

-- Desde una hora dada: solo lo posterior.
select pg_temp.verificar(pg_temp.tipos(public.recorrido_por_tramos(:'a1', now() - interval '3 hours' + interval '24 minutes')) = 'ruta,gps',
  'con «desde» solo entra lo posterior (sin el primer tramo ni el hueco)');

-- Sin ruta aprobada: puntos GPS y el hueco largo.
select pg_temp.verificar(pg_temp.tipos(public.recorrido_por_tramos(:'a2')) = 'gps,hueco', 'sin ruta aprobada: GPS y hueco');
-- Camión sin puntos: lista vacía.
select pg_temp.verificar(public.recorrido_por_tramos(gen_random_uuid()) = '[]'::jsonb, 'sin puntos, sin tramos');

-- Estelas: traen los tramos de las últimas horas.
select public.estelas_en_vivo(4) as e \gset
select pg_temp.verificar((select pg_temp.tipos(x -> 'tramos') = 'ruta,hueco,ruta,gps' and jsonb_array_length(x -> 'puntos') >= 2
                            from jsonb_array_elements(:'e'::jsonb) x where x ->> 'asignacion_id' = :'a1'),
  'la estela trae los puntos de antes y los tramos nuevos');
reset role;
