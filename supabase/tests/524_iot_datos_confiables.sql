-- INDREY IoT · datos confiables: campos E2/E3 con el nombre del encargo, rechazos definitivos y pasajeros, horas de
-- marcha que no se inflan ni se pierden con un reinicio del ESP32, edad del dato por la hora de llegada, resumen y
-- limpieza solo del propio equipo y search_path con pg_temp al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Muestra «hace p minutos» (negativo: en el futuro) con estado y campos extra.
create function pg_temp.m(p numeric, estado text, extra jsonb default '{}'::jsonb) returns jsonb language sql as $$
  select jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text),
           'captured_at', to_char((now() - make_interval(secs => p * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
           'state', estado) || extra
$$;
create function pg_temp.lote(muestras jsonb) returns jsonb language sql as $$
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-524', 'samples', muestras)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.m(numeric, text, jsonb), pg_temp.lote(jsonb) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm524@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab524@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_datos_a', 'Línea 524', 525) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 524', 1000, 110) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 524 B', 1000, 132) returning id as e2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T524-1') ->> 'clave' as k1 \gset
select public.iot_alta_dispositivo(:'e2', 'T524-2') ->> 'clave' as k2 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T524-1' \gset
select id as d2 from public.iot_devices where codigo = 'T524-2' \gset

-- 1. Campos de E2 y E3: con el nombre del encargo del firmware y con el anidado anterior.
set role service_role;
select public.iot_recibir_lote('T524-2', :'k2', pg_temp.lote(jsonb_build_array(
  pg_temp.m(30, 'RUNNING', '{"motor_current_a": 150.5, "extruder_temp_c": 141.2, "feeder_hz": 38}'),
  pg_temp.m(29.9, 'RUNNING', '{"motor": {"power_kw": 90}, "extruder": {"temp_c": 139}}')))) as r1 \gset
reset role;
select pg_temp.verificar(jsonb_array_length((:'r1')::jsonb -> 'aceptados') = 2, 'el lote con campos E2/E3 se acepta');
select pg_temp.verificar((select motor_current_a = 150.5 and extruder_temp_c = 141.2 and feeder_hz = 38
                            from public.iot_telemetry_raw where device_id = :'d2' and motor_current_a is not null),
  'los campos con el nombre del encargo (motor_current_a, extruder_temp_c, feeder_hz) se guardan');
select pg_temp.verificar((select motor_power_kw = 90 and extruder_temp_c = 139 from public.iot_telemetry_raw where device_id = :'d2' and motor_power_kw is not null),
  'el formato anidado anterior sigue sirviendo');

-- 2. Rechazos: definitivos (se descartan) y pasajeros (hora adelantada: el ESP32 ajusta su reloj y reintenta).
set role service_role;
select public.iot_recibir_lote('T524-2', :'k2', pg_temp.lote(jsonb_build_array(
  pg_temp.m(-10, 'RUNNING'), pg_temp.m(8 * 24 * 60, 'RUNNING'), pg_temp.m(1, 'ANDANDO'),
  jsonb_build_object('message_id', 'sin-hora-524', 'state', 'RUNNING')))) as r2 \gset
reset role;
select pg_temp.verificar(jsonb_array_length((:'r2')::jsonb -> 'rechazados') = 4, 'las 4 muestras malas se rechazan');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements((:'r2')::jsonb -> 'rechazados') x
                           where (x ->> 'definitivo')::boolean = false and x ->> 'motivo' like 'Hora de captura adelantada%'),
  'la hora adelantada es un rechazo pasajero');
select pg_temp.verificar((select count(*) = 3 from jsonb_array_elements((:'r2')::jsonb -> 'rechazados') x where (x ->> 'definitivo')::boolean),
  'hora vieja, hora ausente y estado no válido son rechazos definitivos');

-- 3. Horas de marcha de hoy con un reinicio del ESP32 (el horómetro vuelve a 0) y un salto imposible del horómetro.
--    Avances: 60 + 60 + 60, el retroceso a 0 no resta, +60, y el salto a 100.000 s cuenta solo 60 s + 10 s de margen.
set role service_role;
select public.iot_recibir_lote('T524-1', :'k1', pg_temp.lote(jsonb_build_array(
  pg_temp.m(10, 'RUNNING', '{"run_seconds_total": 1000}'), pg_temp.m(9, 'RUNNING', '{"run_seconds_total": 1060}'),
  pg_temp.m(8, 'RUNNING', '{"run_seconds_total": 1120}'), pg_temp.m(7, 'RUNNING', '{"run_seconds_total": 1180}'),
  pg_temp.m(6, 'RUNNING', '{"run_seconds_total": 0}'), pg_temp.m(5, 'RUNNING', '{"run_seconds_total": 60}'),
  pg_temp.m(4, 'RUNNING', '{"run_seconds_total": 100000}')))) is not null as x \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select x as fila1 from jsonb_array_elements(public.iot_centro_control()) x where x ->> 'equipo_id' = :'e1' \gset
select x as fila2 from jsonb_array_elements(public.iot_centro_control()) x where x ->> 'equipo_id' = :'e2' \gset
reset role;
select ((now() at time zone 'America/La_Paz')::time >= '00:12') as dia_lleno \gset
select pg_temp.verificar(not :'dia_lleno'::boolean or ((:'fila1')::jsonb ->> 'marcha_hoy_s')::int = 310,
  'marcha de hoy = 310 s: el reinicio no resta ni el salto suma de más');
select pg_temp.verificar(not :'dia_lleno'::boolean or ((:'fila1')::jsonb ->> 'horas_hoy')::numeric = 0.09, 'horas de hoy salen de la misma suma');

-- 4. Edad del dato por la hora de llegada: una muestra con el reloj del ESP32 4 min adelantado no da edad negativa.
set role service_role;
select public.iot_recibir_lote('T524-2', :'k2', pg_temp.lote(jsonb_build_array(pg_temp.m(-4, 'RUNNING')))) is not null as x \gset
reset role;
set role authenticated;
select x as fila2 from jsonb_array_elements(public.iot_centro_control()) x where x ->> 'equipo_id' = :'e2' \gset
reset role;
select pg_temp.verificar(((:'fila2')::jsonb ->> 'edad_s')::numeric between 0 and 5, 'la edad se mide desde la llegada al ERP');

-- 5. Cada lote resume solo los minutos de su equipo y borra solo las muestras viejas de su dispositivo.
insert into public.iot_telemetry_raw (device_id, equipo_id, message_id, captured_at, received_at, state, payload)
values (:'d2', :'e2', 'suelta-524', date_trunc('minute', now()) - interval '3 minutes' + interval '10 seconds', now(), 'STOPPED', '{}'),
       (:'d1', :'e1', 'vieja-524-1', now() - interval '6 days', now() - interval '8 days', 'STOPPED', '{}'),
       (:'d2', :'e2', 'vieja-524-2', now() - interval '6 days', now() - interval '8 days', 'STOPPED', '{}');
set role service_role;
select public.iot_recibir_lote('T524-1', :'k1', pg_temp.lote(jsonb_build_array(pg_temp.m(3, 'STOPPED')))) is not null as x \gset
reset role;
select pg_temp.verificar(not exists (select 1 from public.iot_telemetry_minute
                                      where equipo_id = :'e2' and minuto = date_trunc('minute', now()) - interval '3 minutes'),
  'el lote de un equipo no rehace los minutos de otro');
select pg_temp.verificar(exists (select 1 from public.iot_telemetry_minute
                                  where equipo_id = :'e1' and minuto = date_trunc('minute', now() - interval '3 minutes')),
  'el lote rehace su propio minuto');
select pg_temp.verificar(not exists (select 1 from public.iot_telemetry_raw where message_id = 'vieja-524-1')
                         and exists (select 1 from public.iot_telemetry_raw where message_id = 'vieja-524-2'),
  'cada lote borra solo las muestras de más de 7 días de su propio dispositivo');

-- 6. Un lote a la vez por dispositivo y pg_temp al final del search_path.
select pg_temp.verificar(position('pg_advisory_xact_lock' in pg_get_functiondef('public.iot_recibir_lote(text,text,jsonb)'::regprocedure)) > 0,
  'iot_recibir_lote toma un bloqueo por dispositivo');
select pg_temp.verificar(not exists (
  select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname like 'iot\_%' and p.prosecdef
     and not exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%pg_temp')),
  'toda función IoT con permisos del dueño termina su search_path en pg_temp');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.iot_resumir_minutos_equipo(uuid,timestamptz,timestamptz)', 'execute'),
  'nadie de la API puede rehacer minutos a mano');
