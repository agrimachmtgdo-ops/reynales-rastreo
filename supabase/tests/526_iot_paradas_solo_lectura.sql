-- INDREY IoT · paradas solo de lectura: el ESP32 marca la parada (1 minuto o más) y no pasa nada al turno; el motivo y
-- el paso al turno ya no existen (el jefe anota las paradas en el módulo Turno).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Lote del ESP32: p = [[minutos antes de ahora, estado], ...].
create function pg_temp.lote(p jsonb) returns jsonb language sql as $$
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-526', 'samples',
           jsonb_agg(jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text || x.ord),
                                        'captured_at', to_char((now() - make_interval(secs => (x.v ->> 0)::numeric * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                                        'state', x.v ->> 1)))
    from jsonb_array_elements(p) with ordinality as x(v, ord)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.lote(jsonb) to authenticated, anon, service_role;

-- 1. Lo que se quitó.
select pg_temp.verificar(to_regprocedure('public.iot_asignar_motivo_parada(uuid,uuid,text)') is null
                         and to_regprocedure('public.iot_parada_a_turno(uuid)') is null
                         and to_regprocedure('public.iot_turno_de_parada(uuid,timestamptz)') is null,
  'ya no existen las funciones del motivo ni del paso al turno');
select pg_temp.verificar(not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'iot_paradas'
                                       and column_name in ('motivo_id','nota','motivo_por','motivo_en','turno_id','evento_turno_id','evento_propio','turno_aviso')),
  'iot_paradas ya no tiene columnas de motivo ni de turno');
select pg_temp.verificar(position('iot_parada_a_turno' in pg_get_functiondef('public.iot_detectar_paradas(uuid,timestamptz)'::regprocedure)) = 0,
  'detectar paradas no pasa nada al turno');

-- 2. Línea con turno abierto: el ESP32 marca una parada de 3 minutos y el turno no recibe nada.
insert into auth.users (email) values ('adm526@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab526@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 526', '5261', true) as jefe \gset
reset role;
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_solo_lectura', 'Harina 526', 526) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 526', 1000, 110) returning id as e1 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z526', ((now() at time zone 'America/La_Paz') - interval '3 hours')::time(0), ((now() at time zone 'America/La_Paz') + interval '9 hours')::time(0), 1, :'lin')
returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
select :'lin', ((now() at time zone 'America/La_Paz') - interval '3 hours')::date, :'pl', :'jefe', now() - interval '3 hours', 'abierto', :'tab',
       hora_inicio, hora_fin, false from public.turnos_plantilla where id = :'pl'
returning id as t1 \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T526-1') ->> 'clave' as k1 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T526-1' \gset

set role service_role;
select pg_temp.verificar(jsonb_array_length(public.iot_recibir_lote('T526-1', :'k1', pg_temp.lote(
  '[[30,"RUNNING"],[29,"RUNNING"],[28,"STOPPED"],[27,"STOPPED"],[25,"RUNNING"],[10,"RUNNING"],[9,"STOPPED"],[8.5,"STOPPED"],[8.1667,"RUNNING"]]')) -> 'aceptados') = 9,
  'el lote de 9 muestras se acepta');
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1') = 1
                         and (select round(extract(epoch from fin - inicio)) = 180 from public.iot_paradas where device_id = :'d1'),
  'queda la parada de 3 minutos; la de 50 segundos no cuenta');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno where turno_id = :'t1'),
  'con turno abierto, la parada del ESP32 no crea nada en el turno');

-- 3. Un lote atrasado trae marcha en medio: quedan dos tramos de 30 segundos y la parada se borra.
set role service_role;
select public.iot_recibir_lote('T526-1', :'k1', pg_temp.lote('[[27.5,"RUNNING"],[26.5,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1') = 0,
  'la parada que un lote atrasado deja en menos de 1 minuto se borra');

-- 4. Permisos: la API no rehace paradas; quien lee la planta ve las paradas.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$ begin
  perform public.iot_detectar_paradas(gen_random_uuid(), now());
  raise exception 'FALLÓ: authenticated pudo llamar iot_detectar_paradas';
exception when insufficient_privilege then null;
end $$;
reset role;
