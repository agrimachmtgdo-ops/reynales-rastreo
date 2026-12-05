-- Versión 2.0 · Fase 0: rutas encadenadas, aproximadas, tramo intermedio y desactivación protegida.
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

insert into auth.users (email) values ('log144@reynales.test') returning id as log \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
-- Ubicaciones propias de la prueba (lejos de las del catálogo de ejemplo).
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Origen 144', 'fabrica', -19.0, -64.0) returning id as ori \gset
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Cruce 144', 'punto_ruta', -17.0, -66.0) returning id as cru \gset
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) values ('Destino 144', 'PE', 'destino', -15.0, -68.0) returning id as des \gset
-- 10 km al norte del cruce: un destino «aproximado».
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Cerca del cruce 144', 'destino', -16.91, -66.0) returning id as cerca \gset
-- Punto intermedio entre el cruce y el destino (para 3 tramos).
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Medio 144', 'punto_ruta', -16.0, -67.0) returning id as medio \gset
insert into public.clientes (razon_social, pais) values ('Cliente 144', 'PE') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 144') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 144') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1440ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1441ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1442ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1443ABC') returning id as v4 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1444ABC') returning id as v5 \gset

\set l_ori_cru '[[-64.0,-19.0],[-65.0,-18.0],[-66.0,-17.0]]'
\set l_cru_des '[[-66.0,-17.0],[-67.0,-16.0],[-68.0,-15.0]]'
\set l_cru_medio '[[-66.0,-17.0],[-66.5,-16.5],[-67.0,-16.0]]'

select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Origen → Cruce', :'ori', :'cru', '{}', :'l_ori_cru', 300000, 300, 'google-drive') as r1 \gset
select public.aprobar_ruta(:'r1');
select public.guardar_ruta('Cruce → Destino', :'cru', :'des', '{}', :'l_cru_des', 310000, 310, 'google-drive') as r2 \gset
select public.aprobar_ruta(:'r2');
select public.guardar_ruta('Cruce → Medio', :'cru', :'medio', '{}', :'l_cru_medio', 150000, 150, 'google-drive') as r3 \gset
select public.aprobar_ruta(:'r3');
reset role;

-- m1: Origen → Destino, sin ruta directa: se unen Origen → Cruce + Cruce → Destino.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'ori', :'des', 'F-144') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
update public.asignaciones set ultima_lat = -18.0, ultima_lon = -65.0, etapa = 'en_ruta' where id = :'a1';

-- m2: Origen → «Cerca del cruce» (10 km del final de Origen → Cruce): ruta aproximada.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'ori', :'cerca', 'F-144B') returning id as m2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t1', :'c1', :'v2') returning id as a2 \gset

-- m3: tres tramos Origen → (Cruce) → (Medio) → Destino.
insert into public.misiones (cliente_id, origen_id, destino_id, factura) values (:'cli', :'ori', :'des', 'F-144C') returning id as m3 \gset
insert into public.tramos (mision_id, numero, transportista_id, punto_inicio)
values (:'m3', 2, :'t1', extensions.st_setsrid(extensions.st_makepoint(-66.0, -17.0), 4326)::extensions.geography),
       (:'m3', 3, :'t1', extensions.st_setsrid(extensions.st_makepoint(-67.0, -16.0), 4326)::extensions.geography);
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m3', :'t1', :'c1', :'v3') returning id as b1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m3', :'t1', :'c1', :'v4', 2) returning id as b2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m3', :'t1', :'c1', :'v5', 3) returning id as b3 \gset
update public.asignaciones set ultima_lat = -16.5, ultima_lon = -66.5 where id = :'b2';

select pg_temp.como(:'log');
set role authenticated;
select public.ruta_mision(:'m1') as j1 \gset
select pg_temp.verificar((select jsonb_array_length(:'j1'::jsonb -> 'rutas') = 1
                                 and :'j1'::jsonb -> 'rutas' -> 0 ->> 'tipo' = 'encadenada'),
  '0.1: sin ruta directa, la misión une dos rutas aprobadas');
select pg_temp.verificar((select :'j1'::jsonb -> 'rutas' -> 0 -> 'partes' = jsonb_build_array(:'r1', :'r2')),
  'la ruta unida dice qué rutas aprobadas la forman, en orden');
select pg_temp.verificar((select (:'j1'::jsonb -> 'rutas' -> 0 ->> 'distancia_km')::numeric = 610
                                 and :'j1'::jsonb -> 'rutas' -> 0 ->> 'nombre' = 'Origen 144 → Cruce 144 → Destino 144'),
  'la distancia es la suma y el nombre muestra el punto de unión');
select pg_temp.verificar((select (x ->> 'avance_pct')::int between 15 and 35
                                 and (x ->> 'recorrido_km')::numeric + (x ->> 'restante_km')::numeric between 609.8 and 610.2
                          from jsonb_array_elements(:'j1'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'a1'),
  'el avance se mide sobre la ruta unida completa');

select pg_temp.verificar((select :'j1'::jsonb -> 'rutas' -> 0 ->> 'id' = (public.ruta_mision(:'m1') -> 'rutas' -> 0 ->> 'id')),
  'el id de la ruta unida es estable entre consultas');

select public.ruta_mision(:'m2') as j2 \gset
select pg_temp.verificar((select :'j2'::jsonb -> 'rutas' -> 0 ->> 'tipo' = 'aproximada'
                                 and :'j2'::jsonb -> 'rutas' -> 0 ->> 'id' = :'r1'),
  '0.1: destino a 10 km del final de una ruta aprobada: se usa como aproximada');

select public.ruta_mision(:'m3') as j3 \gset
select pg_temp.verificar((select x ->> 'ruta_id' = :'r1' from jsonb_array_elements(:'j3'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b1'),
  '3 tramos: el tramo 1 usa la ruta hasta el primer transbordo');
select pg_temp.verificar((select x ->> 'ruta_id' = :'r3' and (x ->> 'avance_pct')::int between 30 and 70
                          from jsonb_array_elements(:'j3'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b2'),
  '0.3: el tramo intermedio recibe ruta y avance');
select pg_temp.verificar((select x -> 'ruta_id' = 'null'::jsonb from jsonb_array_elements(:'j3'::jsonb -> 'avance') x where x ->> 'asignacion_id' = :'b3'),
  'el último tramo sin ruta aprobada desde el segundo transbordo queda sin ruta (no inventa)');

-- El tablero no repite rutas y trae la unida.
select public.rutas_en_curso() as jt \gset
select pg_temp.verificar((select count(*) = count(distinct x ->> 'id') from jsonb_array_elements(:'jt'::jsonb -> 'rutas') x), 'el tablero no repite rutas');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(:'jt'::jsonb -> 'rutas') x where x ->> 'tipo' = 'encadenada'),
  'el tablero dibuja la ruta unida');

-- 0.2: no se desactiva una ruta que usan camiones en viaje.
select pg_temp.verificar(pg_temp.error_de(format('select public.activar_ruta(%L, false)', :'r2')) like '%La usan 1 camión%',
  '0.2: desactivar una ruta usada por un camión en viaje se rechaza con explicación');
reset role;

-- La función interna no es pública.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select * from public.ruta_del_camion(%L)', :'a1')) like '%permission denied%',
  'ruta_del_camion es de uso interno');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.ruta_mision(%L)', :'m1')) like '%permission denied%', 'el público no ve rutas');
reset role;

-- Alerta de desvío y recorrido usan la ruta unida.
select pg_temp.verificar((select r ->> 'base' = 'ruta' and (r ->> 'fuera')::boolean = false
                          from public.fuera_de_corredor(:'a1', extensions.st_setsrid(extensions.st_makepoint(-65.0, -18.0), 4326)::extensions.geography) r),
  'el corredor de desvío se mide contra la ruta unida (sobre la ruta: dentro)');
select pg_temp.verificar((select (r ->> 'fuera')::boolean = true
                          from public.fuera_de_corredor(:'a1', extensions.st_setsrid(extensions.st_makepoint(-64.0, -17.0), 4326)::extensions.geography) r),
  'lejos de la ruta unida: fuera del corredor');
select pg_temp.verificar(public.ruta_referencia_camion(:'a1') = (:'j1'::jsonb -> 'rutas' -> 0 ->> 'id')::uuid,
  'la referencia de desvío es la misma ruta que ve el mapa');
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(jsonb_typeof(public.recorrido_por_tramos(:'a1')) = 'array', 'el recorrido se arma sin error con la ruta unida');

-- Entregado: ya se puede desactivar.
reset role;
update public.asignaciones set etapa = 'entregado' where mision_id = :'m1';
set role authenticated;
select public.activar_ruta(:'r2', false);
select pg_temp.verificar((select not activo from public.rutas where id = :'r2'), 'sin camiones en viaje, la ruta se desactiva');
reset role;
