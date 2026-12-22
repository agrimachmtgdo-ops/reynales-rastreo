-- Jefe de turno · J2b: controles del cierre (equipo, paradas del sensor, tramos de 2 h, cierre tardío) y aviso
-- de 2 h 30 sin registrar envasado.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

insert into auth.users (email) values ('pro542@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('jef542@reynales.test') returning id as jefu \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'jefu';
insert into public.lineas_planta (codigo, nombre, orden) values ('soya_jtres', 'Soya 542', 542) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lin', 'Envasadora 542') returning id as maq \gset
insert into public.iot_devices (codigo, equipo_id, clave_hash) values ('ESP542', :'maq', repeat('a', 64)) returning id as dev \gset
select id as motivo from public.motivos_planta where tipo = 'parada' and categoria = 'operacion' limit 1 \gset
select id as prod from public.productos limit 1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, unidades_producidas)
values (:'prod', 'SG-542', current_date - 1, 'saco_50', 'liberado', 'inventario_inicial', 'terminado', 10000, 200) returning id as lote \gset
-- Turno que ya terminó ayer (07:00 a 15:00) y uno en curso (empezó hace 3 h, dura 8 h).
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Mañana 542', '07:00', '15:00', 1, :'lin') returning id as pl \gset
select to_char((now() at time zone 'America/La_Paz') - interval '3 hours', 'HH24:MI') as ini_c,
       to_char((now() at time zone 'America/La_Paz') + interval '5 hours', 'HH24:MI') as fin_c,
       ((now() at time zone 'America/La_Paz') - interval '3 hours')::date as fecha_c \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 542', '5421', true) as pin \gset
select public.guardar_trabajador(null, 'Jefe Cinco', null, null, 'planta', :'lin', 'Jefe de turno', 'jefe_turno', 'planta', null, true, :'jefu', :'pin', null) as j \gset
select public.guardar_trabajador(null, 'Ayu Cinco', null, null, 'planta', :'lin', 'Ayudante', 'operario', 'planta', null, true, null, null, null) as o1 \gset
select public.guardar_equipo_turno(null, :'lin', 'Grupo 1', :'j', array[:'o1']::uuid[]) as eq \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', current_date - 1, :'pl', :'pin', ((current_date - 1) + time '07:00') at time zone 'America/La_Paz', 'abierto', :'jefu', '07:00', '15:00')
returning id as t1 \gset

-- 1. Controles: sin equipo no cierra.
select set_config('request.jwt.claims', json_build_object('sub', :'jefu', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar(jsonb_array_length(:'c'::jsonb -> 'tramos') = 4, 'turno de 8 h: 4 tramos de 2 h');
select pg_temp.verificar((:'c'::jsonb -> 'tramos' -> 0 ->> 'desde') = '07:00' and (:'c'::jsonb -> 'tramos' -> 3 ->> 'hasta') = '15:00', 'tramos 07:00 a 15:00');
select pg_temp.verificar((:'c'::jsonb ->> 'tardio')::boolean, 'terminó ayer: el cierre sería tardío');
select pg_temp.verificar(:'c'::jsonb -> 'bloqueos' ? 'Falta anotar el equipo y las horas', 'sin equipo: bloquea');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno(%L, %L, '5421', null, '[]')$$, :'t1', :'pin')) like 'No se puede cerrar todavía: Falta anotar el equipo%',
  'cerrar_turno se frena sin equipo');

-- 2. Con equipo, una parada del sensor de 40 min sin motivo bloquea; registrada con motivo, deja cerrar.
select public.fijar_personal_turno(:'t1', :'eq', jsonb_build_array(jsonb_build_object('trabajador', :'j', 'rol', 'jefe'),
  jsonb_build_object('trabajador', :'o1'))) \gset
reset role;
insert into public.iot_paradas (device_id, equipo_id, inicio, fin)
values (:'dev', :'maq', ((current_date - 1) + time '10:00') at time zone 'America/La_Paz', ((current_date - 1) + time '10:40') at time zone 'America/La_Paz');
insert into public.iot_paradas (device_id, equipo_id, inicio, fin)
values (:'dev', :'maq', ((current_date - 1) + time '12:00') at time zone 'America/La_Paz', ((current_date - 1) + time '12:05') at time zone 'America/La_Paz');
set role authenticated;
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar((select (x ->> 'ok')::boolean from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' = 'equipo'), 'equipo anotado: ok');
select pg_temp.verificar(:'c'::jsonb -> 'bloqueos' ? '1 parada del sensor sin motivo', 'la parada de 40 min bloquea; la de 5 min no cuenta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno(%L, %L, '5421', null, '[]')$$, :'t1', :'pin')) like '%parada del sensor sin motivo%',
  'cerrar_turno se frena con la parada del sensor sin motivo');
reset role;
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, parada_inicio, parada_fin, minutos)
values (:'t1', gen_random_uuid(), 'parada', :'motivo', 'no_planificada',
        ((current_date - 1) + time '09:55') at time zone 'America/La_Paz', ((current_date - 1) + time '10:45') at time zone 'America/La_Paz', 50);
insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, registrado_en)
values (:'t1', gen_random_uuid(), 'envasado', 2500, 50, 'saco_50', :'prod', :'lote', :'pin', ((current_date - 1) + time '08:30') at time zone 'America/La_Paz');
set role authenticated;
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar(jsonb_array_length(:'c'::jsonb -> 'bloqueos') = 0, 'parada registrada con motivo: sin bloqueos');
select pg_temp.verificar((:'c'::jsonb -> 'tramos' -> 0 ->> 'bolsas')::int = 50 and (:'c'::jsonb -> 'tramos' -> 1 ->> 'parada_min')::int = 50,
  'tramo 07–09: 50 bolsas; tramo 09–11: 50 min de parada');
select public.cerrar_turno(:'t1', :'pin', '5421', null, '[]') as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'estado') = 'ok' and (:'r'::jsonb ->> 'cierre_tardio')::boolean, 'cierra y queda «cierre tardío»');
reset role;
select pg_temp.verificar((select cierre_tardio from public.turnos_planta where id = :'t1'), 'la marca queda en el turno');

-- 3. Turno en curso: no es tardío; sin registrar envasado 3 h → aviso; con una parada abierta, no.
-- Con plantilla propia: entre las 00:00 y las 03:00 el turno en curso empezó ayer y chocaría con el del punto 1.
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id, activo)
values ('Turno en curso 542', :'ini_c', :'fin_c', 542, :'lin', false) returning id as pl2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'fecha_c', :'pl2', :'pin', now() - interval '3 hours', 'abierto', :'jefu', :'ini_c', :'fin_c') returning id as t2 \gset
set role authenticated;
select pg_temp.verificar(not (public.controles_cierre_turno(:'t2') ->> 'tardio')::boolean, 'turno en curso: el cierre no sería tardío');
reset role;
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(true) f where f.tipo = 'envasado_sin_registro' and f.ref_id like :'t2' || ':%'),
  '3 h sin registrar envasado: aviso a producción');
insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, registrado_en)
values (:'t2', gen_random_uuid(), 'envasado', 1000, 20, 'saco_50', :'prod', :'lote', :'pin', now() - interval '20 minutes');
select pg_temp.verificar(not exists (select 1 from public.turnos_alarmas_fuentes(true) f where f.ref_id like :'t2' || ':%'),
  'con un envasado reciente se cierra sola');
update public.eventos_turno set registrado_en = now() - interval '2 hours 40 minutes' where turno_id = :'t2';
insert into public.iot_paradas (device_id, equipo_id, inicio) values (:'dev', :'maq', now() - interval '30 minutes');
select pg_temp.verificar(not exists (select 1 from public.turnos_alarmas_fuentes(true) f where f.ref_id like :'t2' || ':%'),
  'con la línea parada (sensor) no avisa');

-- Limpieza.
delete from public.alarmas where tipo = 'envasado_sin_registro' and ref_id like :'t2' || ':%';
delete from public.iot_paradas where device_id = :'dev';
delete from public.eventos_turno where turno_id in (:'t1', :'t2');
delete from public.turnos_planta where id in (:'t1', :'t2');
delete from public.movimientos_lote where lote_id = :'lote';
delete from public.lotes_producidos where id = :'lote';
delete from public.equipos_turno where linea_id = :'lin';
delete from public.trabajadores where id in (:'j', :'o1');
delete from public.jefes_turno where id = :'pin';
delete from public.turnos_plantilla where id in (:'pl', :'pl2');
delete from public.iot_devices where id = :'dev';
delete from public.equipos_planta where id = :'maq';
delete from public.lineas_planta where id = :'lin';
