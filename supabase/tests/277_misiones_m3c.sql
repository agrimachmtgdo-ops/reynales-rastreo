-- Misiones · Entrega M3c: bloqueos de ruta.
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

insert into auth.users (email) values ('adm277@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com277@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais) values ('Cliente 277', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 277') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer A 277') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer B 277') returning id as c2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer C 277') returning id as c3 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer D 277') returning id as c4 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2770AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2770BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2770CCC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '2770DDD') returning id as v4 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, fuera_programa_motivo)
  values (:'cli', :'fab', :'puno', 'Prueba 277') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c2', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c3', :'v3') returning id as a3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c4', :'v4') returning id as a4 \gset
select public.aplicar_etapa(x, 'en_ruta', 'despacho') from unnest(array[:'a1', :'a2', :'a3', :'a4']::uuid[]) x \g /dev/null
update public.eventos set ocurrido_en = now() - interval '8 hours'
 where asignacion_id in (:'a1', :'a2', :'a3', :'a4') and tipo = 'cambio_etapa';
-- Tres camiones cerca del bloqueo (-17.5, -67.5); el cuarto a unos 110 km.
update public.asignaciones set ultima_lat = -17.5, ultima_lon = -67.5, ultima_senal = now() - interval '6 hours', tel_estado_en = null
 where id in (:'a1', :'a2');
update public.asignaciones set ultima_lat = -17.55, ultima_lon = -67.55, ultima_senal = now() - interval '5 minutes',
       demora_motivo = 'bloqueo', demora_desde = now() - interval '50 minutes', demora_hasta = now() + interval '70 minutes'
 where id = :'a3';
update public.asignaciones set ultima_lat = -16.5, ultima_lon = -67.5, ultima_senal = now() where id = :'a4';

-- Permisos.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_bloqueo('{"lugar":"Caracollo","causa":"social","lat":-17.5,"lon":-67.5}')$$) like 'Solo el administrador o logística%',
  'comercial no registra bloqueos');
select pg_temp.verificar(pg_temp.error_de($$insert into public.bloqueos (lugar, causa, lat, lon, inicio) values ('Xxx', 'social', 0, 0, now())$$) is not null,
  'los bloqueos no se escriben directo');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_bloqueo('{}')$$) is not null, 'anónimo no registra bloqueos');
select pg_temp.verificar(pg_temp.error_de($$select * from public.camiones_cerca_bloqueo(-17.5, -67.5)$$) is not null, 'anónimo no ve camiones cercanos');
reset role;

-- Sugerencia de camiones cercanos (30 km).
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select array_agg(placa order by placa) from public.camiones_cerca_bloqueo(-17.5, -67.5)) = array['2770AAA', '2770BBB', '2770CCC'],
  'sugiere los 3 camiones a 30 km o menos, no el de 110 km');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_bloqueo('{"lugar":"Caracollo","causa":"social"}')$$) like 'Indique dónde es el bloqueo%',
  'pide el punto del bloqueo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_bloqueo(%L::jsonb)$$, jsonb_build_object('lugar', 'Caracollo', 'causa', 'social', 'lat', -17.5, 'lon', -67.5, 'inicio', now() + interval '2 hours'))) like '%no puede ser futura%',
  'el inicio no puede ser futuro');

-- Registrar el bloqueo con el camión 1, iniciado hace 3 horas.
select public.registrar_bloqueo(jsonb_build_object('lugar', 'Caracollo, carretera La Paz–Oruro', 'causa', 'social',
         'nota', 'Bloqueo de vecinos', 'desde_asignacion', :'a1', 'inicio', now() - interval '3 hours',
         'asignaciones', jsonb_build_array(:'a1'))) as blq \gset
reset role;
select pg_temp.verificar((select bloqueo_id from public.asignaciones where id = :'a1') = :'blq'::uuid, 'el camión 1 queda en el bloqueo');
select pg_temp.verificar((select abs(extract(epoch from desde - (now() - interval '3 hours'))) < 5 from public.bloqueo_camiones where asignacion_id = :'a1'),
  'el camión 1 está detenido desde el inicio del bloqueo');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a1' and tipo = 'nota' and detalle ->> 'motivo' = 'bloqueo'),
  'queda la nota del bloqueo en el historial del camión');
select pg_temp.verificar((select lat = -17.5 and lon = -67.5 from public.bloqueos where id = :'blq'), 'toma el punto de la última ubicación del camión');

-- Sin contacto: el camión 1 (en bloqueo) no genera incidencia; el 2 sí.
select public.revisar_sin_contacto() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'sin_contacto'),
  'sin incidencia de «sin contacto» para el camión en bloqueo');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a2' and detalle ->> 'motivo' = 'sin_contacto'),
  'el camión fuera del bloqueo sí tiene la incidencia');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'sin_contacto' and ref_id = :'a1'),
  'sin alarma de «sin contacto» para el camión en bloqueo');
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(true) where tipo = 'sin_contacto' and ref_id = :'a2'),
  'el camión fuera del bloqueo sí tiene la alarma');

-- Aviso del chofer (Avisar demora → Bloqueo de ruta): alarma para despacho hasta confirmarlo.
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(false) where tipo = 'bloqueo_reportado' and ref_id = :'a3'),
  'el aviso de bloqueo del chofer crea la alarma para despacho');

-- Detención larga: el camión 1 (en bloqueo) parado 4 h no genera alerta; el 4 parado igual sí.
insert into public.posiciones (asignacion_id, capturado_en, punto)
select x, now() - make_interval(mins => m), extensions.st_setsrid(extensions.st_makepoint(-67.5, -17.5), 4326)::extensions.geography
  from unnest(array[:'a1', :'a4']::uuid[]) x, unnest(array[240, 120, 1]) m;
select pg_temp.verificar(not exists (select 1 from public.eventos where asignacion_id = :'a1' and detalle ->> 'motivo' = 'detencion_larga'),
  'sin alerta de detención larga para el camión en bloqueo');
select pg_temp.verificar(exists (select 1 from public.eventos where asignacion_id = :'a4' and detalle ->> 'motivo' = 'detencion_larga'),
  'el camión fuera del bloqueo sí tiene la alerta de detención larga');

-- Agregar el camión 3: toma la hora en que avisó el chofer; la alarma se cierra.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.bloqueo_agregar_camiones(:'blq', array[:'a3']::uuid[]) = 1, 'agrega el camión 3');
select pg_temp.verificar(public.bloqueo_agregar_camiones(:'blq', array[:'a3']::uuid[]) = 0, 'agregarlo de nuevo no duplica');
select public.registrar_bloqueo(jsonb_build_object('lugar', 'Desaguadero', 'causa', 'frontera', 'lat', -16.56, 'lon', -69.04)) as blq2 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.bloqueo_agregar_camiones(%L, array[%L]::uuid[])$$, :'blq2', :'a1')) like '%ya está en otro bloqueo%',
  'un camión no puede estar en dos bloqueos');
reset role;
select pg_temp.verificar((select abs(extract(epoch from desde - (now() - interval '50 minutes'))) < 5 from public.bloqueo_camiones where asignacion_id = :'a3'),
  'el camión 3 cuenta desde que el chofer avisó');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'bloqueo_reportado' and ref_id = :'a3'),
  'la alarma del aviso se cierra al confirmarlo');

-- Bloqueo de más de 24 h: alarma para gerencia.
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'bloqueo_largo' and ref_id = :'blq'),
  'un bloqueo de 3 h no avisa a gerencia');
update public.bloqueos set inicio = now() - interval '25 hours' where id = :'blq';
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(false) where tipo = 'bloqueo_largo' and ref_id = :'blq'),
  'un bloqueo de más de 24 h avisa a gerencia');
update public.bloqueos set inicio = now() - interval '3 hours' where id = :'blq';

-- Quitar el camión 3 y cerrar el bloqueo.
select pg_temp.como(:'adm');
set role authenticated;
select public.bloqueo_quitar_camion(:'blq', :'a3', 'Rodeó por otro camino') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_bloqueo(%L, %L)$$, :'blq', now() - interval '5 hours')) like '%anterior al inicio%',
  'el fin no puede ser antes del inicio');
select pg_temp.verificar(public.cerrar_bloqueo(:'blq', now() - interval '1 hour', 'Se levantó el bloqueo') = 1, 'cerrar libera el camión que quedaba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_bloqueo(%L)$$, :'blq')) like '%ya está cerrado%', 'no se cierra dos veces');
reset role;
select pg_temp.verificar((select bloqueo_id is null from public.asignaciones where id = :'a3')
  and exists (select 1 from public.eventos where asignacion_id = :'a3' and detalle ->> 'motivo' = 'bloqueo_fin'),
  'el camión 3 sale del bloqueo con nota');
select pg_temp.verificar((select bloqueo_id is null from public.asignaciones where id = :'a1'), 'el camión 1 sale del bloqueo al cerrarlo');
select pg_temp.verificar(public.horas_bloqueo(:'a1') = 2, 'el camión 1 estuvo 2 horas detenido');
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(true) where tipo = 'sin_contacto' and ref_id = :'a1'),
  'al cerrar el bloqueo vuelve la alarma de «sin contacto»');

-- Entregar un camión que está en un bloqueo lo libera solo.
select pg_temp.como(:'adm');
set role authenticated;
select public.bloqueo_agregar_camiones(:'blq2', array[:'a2']::uuid[]) \g /dev/null
reset role;
select public.aplicar_etapa(:'a2', 'entregado', 'despacho') \g /dev/null
select pg_temp.verificar((select bloqueo_id is null from public.asignaciones where id = :'a2')
  and (select hasta is not null from public.bloqueo_camiones where asignacion_id = :'a2'),
  'al entregarse, el camión sale solo del bloqueo');

-- Lectura: comercial sin cartera ve el bloqueo, pero no los camiones de clientes ajenos.
select pg_temp.verificar(has_table_privilege('authenticated', 'public.bloqueo_camiones', 'select')
  and not has_table_privilege('authenticated', 'public.bloqueo_camiones', 'insert'), 'bloqueo_camiones solo lectura');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.bloqueo_liberar(uuid, timestamptz, uuid, text)', 'execute'),
  'bloqueo_liberar es interna');

select pg_temp.verificar(true, 'M3c: bloqueos de ruta');
