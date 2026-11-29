-- G1: límite de 30 días para rutas de Google (renovación, limpieza y permisos).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;

-- En Supabase, service_role lee todas las tablas; aquí se simula.
grant select on public.rutas, public.ubicaciones to service_role;

insert into auth.users (email) values ('log108@reynales.test') returning id as log \gset
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
select id as fab, lon as fab_lon from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as lpz from public.ubicaciones where nombre = 'La Paz' \gset
select id as cbba from public.ubicaciones where nombre = 'Cochabamba' \gset
\set linea '[[-63.956,-19.805],[-65.2,-18.4],[-66.157,-17.389],[-68.134,-16.496]]'

select pg_temp.como(:'log');
set role authenticated;
select public.guardar_ruta('G aprobada', :'fab', :'lpz', array[:'cbba']::uuid[], :'linea', 900000, 50000, 'google-drive') as g1 \gset
select public.aprobar_ruta(:'g1');
select public.guardar_ruta('G borrador', :'fab', :'lpz', '{}', :'linea', 950000, 52000, 'google-drive') as g2 \gset
select public.guardar_ruta('ORS borrador', :'fab', :'lpz', '{}', :'linea', 960000, 53000, 'driving-hgv') as o1 \gset

-- El personal no puede usar las funciones internas.
select pg_temp.verificar(pg_temp.error_de('select * from public.rutas_por_renovar()') like '%permission denied%', 'logística no lista rutas por renovar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.renovar_trazado_ruta(%L, %L, 1, 1)$$, :'g1', :'linea')) like '%permission denied%', 'logística no renueva trazados directamente');
select pg_temp.verificar(pg_temp.error_de('select * from public.limpiar_rutas_google()') like '%permission denied%', 'logística no ejecuta la limpieza');
select pg_temp.verificar((select perfil = 'google-drive' and not trazado_vencido from public.rutas_para_mapa() where id = :'g1'), 'el mapa recibe perfil y estado del trazado');
reset role;

-- Recién calculadas: nada que renovar ni limpiar.
set role service_role;
select pg_temp.verificar((select count(*) = 0 from public.rutas_por_renovar()), 'nada que renovar el primer día');
select pg_temp.verificar((select borradas = 0 and vencidas = 0 from public.limpiar_rutas_google()), 'nada que limpiar el primer día');
reset role;

-- Pasan 26 días.
update public.rutas set trazado_en = now() - interval '26 days' where id in (:'g1', :'g2', :'o1');
set role service_role;
select pg_temp.verificar((select count(*) = 1 from public.rutas_por_renovar() where id = :'g1'), 'a los 26 días se renueva solo la aprobada de Google');
select pg_temp.verificar((select json_array_length(coordenadas) = 3 from public.rutas_por_renovar() where id = :'g1'), 'con sus puntos en orden: origen, paso y destino');
select pg_temp.verificar((select (coordenadas -> 0 ->> 0)::float8 = :'fab_lon'::float8 from public.rutas_por_renovar() where id = :'g1'), 'el primer punto es el origen en [lon, lat]');
select public.renovar_trazado_ruta(:'g1', '[[-63.9,-19.8],[-66.1,-17.4],[-68.1,-16.5]]', 1145800, 76500);
select pg_temp.verificar((select distancia_km = 1145.8 and duracion_min = 1275 and trazado_en > now() - interval '1 minute' and estado = 'aprobada'
                            from public.rutas where id = :'g1'), 'la renovación cambia trazado, km y fecha sin tocar la aprobación');
select pg_temp.verificar(pg_temp.error_de(format($$select public.renovar_trazado_ruta(%L, '[[-19.8,-63.9],[-16.4,-68.1]]', 1, 1)$$, :'g1')) like '%fuera de la región%', 'la renovación valida las coordenadas');
select pg_temp.verificar(pg_temp.error_de($$select public.renovar_trazado_ruta(gen_random_uuid(), '[[-63.9,-19.8],[-68.1,-16.5]]', 1, 1)$$) like '%no existe%', 'la renovación avisa si la ruta no existe');
reset role;

-- Pasan 31 días: el borrador de Google se borra; el de OpenRouteService se queda.
update public.rutas set trazado_en = now() - interval '31 days' where id in (:'g2', :'o1');
set role service_role;
select pg_temp.verificar((select borradas = 1 and vencidas = 0 from public.limpiar_rutas_google()), 'la limpieza borra un borrador de Google vencido');
reset role;
select pg_temp.verificar(not exists (select 1 from public.rutas where id = :'g2'), 'el borrador de Google ya no existe');
select pg_temp.verificar(exists (select 1 from public.rutas where id = :'o1'), 'el borrador de OpenRouteService no se toca');

-- Una aprobada que no se pudo renovar: pasa a línea recta entre sus puntos.
update public.rutas set trazado_en = now() - interval '31 days' where id = :'g1';
set role service_role;
select pg_temp.verificar((select vencidas = 1 from public.limpiar_rutas_google()), 'la limpieza marca la aprobada vencida');
reset role;
select pg_temp.verificar((select trazado_vencido and estado = 'aprobada' and extensions.st_npoints(trazado::extensions.geometry) = 3 from public.rutas where id = :'g1'),
  'la aprobada vencida queda con una línea recta de 3 puntos y sigue aprobada');
set role service_role;
select pg_temp.verificar((select vencidas = 0 from public.limpiar_rutas_google()), 'no se vuelve a marcar dos veces');
select public.renovar_trazado_ruta(:'g1', '[[-63.9,-19.8],[-66.1,-17.4],[-67.0,-17.0],[-68.1,-16.5]]', 1145800, 76500);
reset role;
select pg_temp.verificar((select not trazado_vencido from public.rutas where id = :'g1'), 'al renovarse deja de estar vencida');

delete from public.rutas where id in (:'g1', :'o1');

