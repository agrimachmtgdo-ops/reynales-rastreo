-- Versión 2.0 · Fase 0 · 0.4: tablero de adopción del piloto (metas y datos por camión y envío).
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

insert into auth.users (email) values ('adm145@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log145@reynales.test') returning id as log \gset
insert into auth.users (email) values ('ger145@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com145@reynales.test') returning id as com \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'despacho' where id = :'log';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select (now() at time zone 'America/La_Paz')::date as hoy \gset

insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Origen 145', 'fabrica', -19.5, -63.5) returning id as ori \gset
insert into public.ubicaciones (nombre, tipo, lat, lon) values ('Destino 145', 'destino', -18.5, -64.5) returning id as des \gset
insert into public.clientes (razon_social, pais) values ('Cliente 145', 'BO') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 145') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre, telefono) values (:'t1', 'Chofer 145', '+59170000145') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1450ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1451ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1452ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1453ABC') returning id as v4 \gset

-- Programa: dos envíos con carga hoy; solo el primero tiene misión.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
values (:'cli', 'Maní 145', :'des', 'CPT', 'confirmado', 87, :'hoy'::date + 60) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
values (:'ped', 1, 29, :'hoy', :'hoy'::date + 3) returning id as e1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
values (:'ped', 2, 29, :'hoy', :'hoy'::date + 3) returning id as e2 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
values (:'ped', 3, 29, :'hoy'::date + 30, :'hoy'::date + 33) returning id as e3 \gset

insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', :'ori', :'des', :'e1') returning id as m1 \gset
-- a1: salió hace 10 h con ticket, GPS cada 10 min, entregó hace 2 h con prueba y foto de guía.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
-- a2: salió hace 10 h sin ticket ni GPS, entregó hace 1 h con prueba «sin guía».
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as a2 \gset
-- a3: cancelado (no cuenta).
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v3') returning id as a3 \gset
-- a4: en ruta, salió hace 3 h, sin entregar.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v4') returning id as a4 \gset

select public.aplicar_etapa(:'a1', 'cargado', 'chofer', now() - interval '10 hours') \g /dev/null
select public.aplicar_etapa(:'a2', 'cargado', 'chofer', now() - interval '10 hours') \g /dev/null
select public.aplicar_etapa(:'a3', 'cargado', 'chofer', now() - interval '10 hours') \g /dev/null
select public.aplicar_etapa(:'a4', 'cargado', 'chofer', now() - interval '3 hours') \g /dev/null
update public.asignaciones set etapa = 'cancelado' where id = :'a3';
update public.asignaciones set ticket_balanza = 'T-145', toneladas_cargadas = 29 where id = :'a1';
insert into public.posiciones (asignacion_id, capturado_en, punto)
select :'a1', now() - interval '10 hours' + g * interval '10 minutes',
       extensions.st_setsrid(extensions.st_makepoint(-63.6, -19.4), 4326)::extensions.geography
  from generate_series(1, 47) g;
select public.aplicar_etapa(:'a1', 'entregado', 'chofer', now() - interval '2 hours') \g /dev/null
select public.aplicar_etapa(:'a2', 'entregado', 'chofer', now() - interval '1 hour') \g /dev/null
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, foto_guia, origen) values (:'a1', 'Ana', 29000, 'guia-145.jpg', 'chofer');
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, sin_guia, origen) values (:'a2', 'Luis', 29000, true, 'chofer');

-- Metas
select pg_temp.como(:'log');
set role authenticated;
select public.metas_adopcion() as metas \gset
select pg_temp.verificar((select (:'metas'::jsonb ->> 'viajes_pct')::numeric = 100 and (:'metas'::jsonb ->> 'gps_pct')::numeric = 90
                                 and (:'metas'::jsonb ->> 'ticket_pct')::numeric = 95 and (:'metas'::jsonb ->> 'prueba_pct')::numeric = 90
                                 and (:'metas'::jsonb ->> 'documentos_pct')::numeric = 100 and (:'metas'::jsonb ->> 'senal_viaje_pct')::numeric = 80),
  'las cinco metas del piloto con sus valores iniciales y el umbral de señal por viaje');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_adopcion(100, 90, 95, 90, 100)') like '%Solo el administrador%',
  'logística no cambia las metas');

-- Datos del tablero
select public.adopcion_piloto(:'hoy'::date - 6, :'hoy'::date) as j \gset
select pg_temp.verificar((select count(*) = 3 from jsonb_array_elements(:'j'::jsonb -> 'camiones') x where x ->> 'transportista_id' = :'t1'), 'cuenta los camiones que salieron en la semana, sin el cancelado');
select pg_temp.verificar((select (x ->> 'con_ticket')::boolean and (x ->> 'con_prueba')::boolean and (x ->> 'prueba_con_foto')::boolean
                                 and x ->> 'chofer' = 'Chofer 145' and x ->> 'placa' = '1450ABC' and x ->> 'etapa' = 'entregado'
                                 and (x ->> 'minutos_viaje')::numeric between 479 and 481 and (x ->> 'minutos_sin_senal')::numeric = 0
                            from jsonb_array_elements(:'j'::jsonb -> 'camiones') x where x ->> 'id' = :'a1'),
  'camión con ticket, prueba con foto y señal en todo el viaje');
select pg_temp.verificar((select not (x ->> 'con_ticket')::boolean and (x ->> 'con_prueba')::boolean and not (x ->> 'prueba_con_foto')::boolean
                                 and (x ->> 'minutos_sin_senal')::numeric = (x ->> 'minutos_viaje')::numeric
                            from jsonb_array_elements(:'j'::jsonb -> 'camiones') x where x ->> 'id' = :'a2'),
  'camión sin ticket, sin GPS y con prueba «sin guía»');
select pg_temp.verificar((select x ->> 'fin' is null and (x ->> 'minutos_viaje')::numeric between 179 and 181
                            from jsonb_array_elements(:'j'::jsonb -> 'camiones') x where x ->> 'id' = :'a4'),
  'un camión en viaje se mide hasta ahora');
select pg_temp.verificar((select count(*) filter (where x ->> 'cliente' = 'Cliente 145') = 2 and count(*) filter (where x ->> 'mision_id' = :'m1' and (x ->> 'id') = :'e1') = 1
                                 and count(*) filter (where x -> 'mision_id' = 'null'::jsonb and (x ->> 'id') = :'e2') = 1
                            from jsonb_array_elements(:'j'::jsonb -> 'envios') x),
  'envíos con carga en la semana: uno con misión y otro sin ella (el de dentro de 30 días no cuenta)');
select public.adopcion_piloto(:'hoy'::date - 60, :'hoy'::date - 30) as j2 \gset
select pg_temp.verificar((select count(*) = 0 from jsonb_array_elements(:'j2'::jsonb -> 'camiones') x where x ->> 'transportista_id' = :'t1'), 'fuera del período no hay camiones');
select pg_temp.verificar(pg_temp.error_de(format('select public.adopcion_piloto(%L, %L)', :'hoy'::date - 200, :'hoy')) like '%120 días%',
  'el período tiene un límite');
reset role;

-- Permisos
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(jsonb_typeof(public.adopcion_piloto(:'hoy'::date - 6, :'hoy'::date)) = 'object', 'gerencia ve el tablero');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.adopcion_piloto(%L, %L)', :'hoy'::date - 6, :'hoy')) like '%administración, logística y gerencia%',
  'el comercial no ve el tablero');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.adopcion_piloto(%L, %L)', :'hoy'::date - 6, :'hoy')) like '%permission denied%',
  'el público no ve el tablero');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_adopcion(100, 40, 95, 90, 100)') like '%entre 50 y 100%', 'metas fuera de rango se rechazan');
select public.fijar_metas_adopcion(100, 85, 95, 90, 100);
select pg_temp.verificar((public.metas_adopcion() ->> 'gps_pct')::numeric = 85, 'el administrador cambia una meta');
reset role;
