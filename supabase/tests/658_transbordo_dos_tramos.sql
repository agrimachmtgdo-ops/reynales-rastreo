-- T14 · Pedido de 60 t con transbordo y un cambio de camión en el camino: se rastrean los dos tramos por separado y lo comercial sigue en 60 t.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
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

begin;
insert into auth.users (email) values ('log658@reynales.test') returning id as log \gset
update public.usuarios set activo = true, nombre = 'Logística 658', perfiles = '{administrador}' where id = :'log';
insert into public.clientes (razon_social, pais) values ('Cliente 658', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 658') returning id as t \gset
create temp table cam (n int, conductor uuid, vehiculo uuid, asig uuid, tramo int);
do $$ declare c uuid; v uuid; begin
  for i in 1..6 loop
    insert into public.conductores (transportista_id, nombre) values ((select id from public.transportistas where razon_social = 'Trans 658'), 'Chofer 658-' || i) returning id into c;
    insert into public.vehiculos (transportista_id, placa) values ((select id from public.transportistas where razon_social = 'Trans 658'), '658' || chr(64 + i) || 'AA') returning id into v;
    insert into cam values (i, c, v);
  end loop; end $$;
insert into public.misiones (cliente_id, origen_id, destino_id, factura, tonelaje_objetivo) values (:'cli', :'fab', :'dest', 'F-658', 60) returning id as mis \gset
insert into public.tramos (mision_id, numero, transportista_id, lugar_inicio) values (:'mis', 2, :'t', 'El Alto');
-- Tramo 1: tres camiones de 20 t. Tramo 2: dos camiones (28 y 32 t). El sexto camión es el reemplazo.
with x as (insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas) select :'mis', :'t', conductor, vehiculo, 20 from cam where n <= 3 returning id, vehiculo_id)
update cam set asig = x.id, tramo = 1 from x where x.vehiculo_id = cam.vehiculo;
with x as (insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_declaradas) select :'mis', :'t', conductor, vehiculo, 2, case n when 4 then 28 else 32 end from cam where n in (4, 5) returning id, vehiculo_id)
update cam set asig = x.id, tramo = 2 from x where x.vehiculo_id = cam.vehiculo;
select asig as a1 from cam where n = 1 \gset
select asig as b1 from cam where n = 4 \gset
select conductor as c6, vehiculo as v6 from cam where n = 6 \gset
create function pg_temp.pos(p uuid, lat double precision, lon double precision, hace interval) returns void language sql as $$
  insert into public.posiciones (asignacion_id, capturado_en, punto) values (p, now() - hace, extensions.st_setsrid(extensions.st_makepoint(lon, lat), 4326)::extensions.geography);
  update public.asignaciones set ultima_lat = lat, ultima_lon = lon, ultima_senal = now() - hace where id = p $$;
select pg_temp.como(:'log');
select public.aplicar_etapa(asig, 'cargado', 'despacho', now() - interval '9 hours') from cam where tramo = 1 \g /dev/null
select public.aplicar_etapa(asig, 'en_ruta', 'despacho', now() - interval '8 hours') from cam where tramo = 1 \g /dev/null
select pg_temp.pos(:'a1', -17.80, -66.00, interval '7 hours') \g /dev/null

-- El primer camión se cambia en el camino: la carga y el recorrido siguen en el mismo viaje.
select public.cambiar_camion(:'a1', jsonb_build_object('tipo', 'camion', 'conductor_id', :'c6', 'vehiculo_id', :'v6', 'precinto_nuevo', 'PR-658', 'motivo', 'Falla mecánica')) \g /dev/null
select pg_temp.pos(:'a1', -16.541, -68.205, interval '6 hours') \g /dev/null
select pg_temp.verificar((select count(*) = 2 from public.posiciones where asignacion_id = :'a1') and (select vehiculo_id = :'v6' and toneladas_cargadas = 20 from public.asignaciones where id = :'a1'),
  'con el camión cambiado, el tramo 1 conserva su recorrido y sus 20 t');
select pg_temp.verificar((select sum(toneladas_cargadas) = 60 and count(*) = 3 from public.asignaciones where mision_id = :'mis' and coalesce(tramo, 1) = 1), 'el cambio no agrega un viaje ni toneladas');
select public.aplicar_etapa(asig, 'entregado', 'despacho', now() - interval '5 hours') from cam where tramo = 1 \g /dev/null
select public.crear_enlace_seguimiento(:'mis') as token \gset

-- Tramo 2.
select public.aplicar_etapa(asig, 'cargado', 'despacho', now() - interval '4 hours') from cam where tramo = 2 \g /dev/null
select public.aplicar_etapa(asig, 'en_ruta', 'despacho', now() - interval '3 hours') from cam where tramo = 2 \g /dev/null
select pg_temp.pos(:'b1', -16.30, -69.00, interval '2 hours') \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.posiciones where asignacion_id = :'b1') and (select count(*) = 2 from public.posiciones where asignacion_id = :'a1'), 'cada tramo guarda su propio recorrido');
select pg_temp.verificar((select ultima_lon = -69.00 from public.asignaciones where id = :'b1') and (select ultima_lon = -68.205 from public.asignaciones where id = :'a1'), 'y su última posición');
set role anon;
select public.seguimiento_publico(:'token') as seg \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'seg'::jsonb -> 'camiones') = 2 and (:'seg'::jsonb ->> 'toneladas_fabrica')::numeric = 60, 'el cliente ve los dos camiones que siguen en viaje y 60 t, no 120');
select public.aplicar_etapa(asig, 'entregado', 'despacho', now() - interval '1 minute') from cam where tramo = 2 \g /dev/null
select pg_temp.verificar((select etapa = 'entregado' from public.misiones where id = :'mis'), 'la misión se entrega con el último tramo');
select pg_temp.verificar((select sum(toneladas_declaradas) = 60 from public.asignaciones where mision_id = :'mis' and tramo = 2)
  and not exists (select 1 from public.eventos e join public.asignaciones a on a.id = e.asignacion_id where a.mision_id = :'mis' and e.detalle ->> 'motivo' = 'diferencia_peso_transbordo'), 'llegaron las mismas 60 t, sin diferencia de peso');
rollback;
