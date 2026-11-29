-- M1 rutas de referencia: permisos, validación de coordenadas, aprobación única por trayecto,
-- borrado solo de borradores y lectura simplificada para el mapa.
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

insert into auth.users (email) values ('log105@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger105@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as cbba from public.ubicaciones where nombre = 'Cochabamba' \gset

-- Línea de prueba Monteagudo → Cochabamba → La Paz (coordenadas [lon, lat]) con puntos casi alineados.
\set linea '[[-63.956,-19.805],[-64.5,-19.0],[-64.50001,-19.00001],[-65.2,-18.4],[-66.157,-17.389],[-67.0,-17.2],[-68.134,-16.496]]'

-- Gerencia: lee, pero no guarda.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', %L, 900000, 50000)$$, :'fab', :'lpz', :'linea')) like 'Solo administración%',
  'gerencia no guarda rutas');
reset role;

-- Logística guarda borradores.
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('Fábrica → La Paz', :'fab', :'lpz', array[:'cbba']::uuid[], :'linea', 912345, 54321) as r1 \gset
select pg_temp.verificar((select estado = 'borrador' and distancia_km = 912.3 and duracion_min = 905 and puntos_paso = array[:'cbba']::uuid[]
                            from public.rutas where id = :'r1'), 'la ruta queda en borrador con km y minutos redondeados');
select pg_temp.verificar((select creado_por = :'log'::uuid from public.rutas where id = :'r1'), 'se registra quién la calculó');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', %L, 1, 1)$$, :'fab', :'fab', :'linea')) like 'Elija un origen%',
  'origen y destino deben ser distintos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', '[[-19.8,-63.9],[-16.4,-68.1]]', 1, 1)$$, :'fab', :'lpz')) like '%fuera de la región%',
  'rechaza lat/lon invertidos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', '[[-63.9,-19.8]]', 1, 1)$$, :'fab', :'lpz')) like '%suficientes puntos%',
  'rechaza una ruta de un solo punto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', '[["a","b"],[1,2]]', 1, 1)$$, :'fab', :'lpz')) like '%formato esperado%',
  'rechaza coordenadas que no son números');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, '{}', %L, 0, 10)$$, :'fab', :'lpz', :'linea')) like '%distancia o duración%',
  'rechaza distancia cero');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_ruta('X', %L, %L, array[gen_random_uuid()], %L, 1, 1)$$, :'fab', :'lpz', :'linea')) like 'Un punto de paso%',
  'rechaza un punto de paso inexistente');
select pg_temp.verificar(pg_temp.error_de($$update public.rutas set estado = 'aprobada'$$) is not null
                      or (select count(*) from public.rutas where estado = 'aprobada') = 0,
  'no se escribe directo en la tabla');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.rutas (nombre, origen_id, destino_id, trazado, distancia_km, duracion_min) values ('X', %L, %L, 'LINESTRING(-63 -19, -64 -18)', 1, 1)$$, :'fab', :'lpz')) is not null,
  'no se inserta directo en la tabla');

-- Aprobación: una sola vigente por trayecto; la anterior queda reemplazada.
select public.aprobar_ruta(:'r1');
select pg_temp.verificar((select estado = 'aprobada' and aprobada_por = :'log'::uuid and aprobada_en is not null from public.rutas where id = :'r1'), 'se aprueba la ruta');
select public.guardar_ruta('Fábrica → La Paz (alternativa)', :'fab', :'lpz', '{}', :'linea', 950000, 56000) as r2 \gset
select public.aprobar_ruta(:'r2');
select pg_temp.verificar((select estado from public.rutas where id = :'r1') = 'reemplazada', 'la anterior queda reemplazada');
select pg_temp.verificar((select count(*) from public.rutas where origen_id = :'fab' and destino_id = :'lpz' and estado = 'aprobada' and activo) = 1,
  'solo una aprobada por trayecto');
select public.aprobar_ruta(:'r2');
select pg_temp.verificar((select estado from public.rutas where id = :'r2') = 'aprobada', 'aprobar dos veces no cambia nada');

-- Borrado: solo borradores.
select pg_temp.verificar(pg_temp.error_de(format($$select public.borrar_ruta(%L)$$, :'r2')) like 'Solo se borran%', 'una aprobada no se borra');
select public.guardar_ruta('Borrador', :'fab', :'lpz', '{}', :'linea', 1000, 60) as r3 \gset
select public.borrar_ruta(:'r3');
select pg_temp.verificar(not exists (select 1 from public.rutas where id = :'r3'), 'un borrador se borra');

-- Activar/desactivar sin dejar dos vigentes.
select public.activar_ruta(:'r2', false);
select public.aprobar_ruta(:'r1');
select pg_temp.verificar((select estado from public.rutas where id = :'r1') = 'aprobada', 'con la vigente desactivada se puede aprobar otra');
select public.activar_ruta(:'r2', true);
select pg_temp.verificar((select estado = 'reemplazada' and activo from public.rutas where id = :'r2'), 'al reactivar, la antigua vuelve como reemplazada');
select public.activar_ruta(:'r1', false);
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_ruta(%L)$$, :'r1')) like '%desactivada%', 'una ruta desactivada no se aprueba');
select public.activar_ruta(:'r1', true);

-- Lectura para el mapa: coordenadas simplificadas.
select pg_temp.verificar((select json_array_length(coordenadas) between 2 and 6 from public.rutas_para_mapa() where id = :'r1'),
  'el mapa recibe la línea simplificada');
select pg_temp.verificar((select origen is not null and destino = 'La Paz' and aprobada_por is not null from public.rutas_para_mapa() where id = :'r1'),
  'el mapa recibe nombres de origen, destino y quién aprobó');
reset role;

select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.rutas_para_mapa()) >= 2, 'gerencia ve las rutas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_ruta(%L)$$, :'r2')) like 'Solo administración%', 'gerencia no aprueba');
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de($$select * from public.rutas_para_mapa()$$) is not null, 'el público no ve las rutas');
select pg_temp.verificar(pg_temp.error_de($$select * from public.rutas$$) is not null, 'el público no lee la tabla');
reset role;
