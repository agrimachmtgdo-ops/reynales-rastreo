-- INDREY IoT · E1: el ESP32 envía lotes de muestras; la base valida la clave, guarda sin repetir, mantiene el último
-- estado («Detenida desde») y resume por minuto para el Centro de control.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm521@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab521@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('ina521@reynales.test') returning id as ina \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

insert into public.lineas_planta (codigo, nombre, orden) values ('iot_prueba', 'Harina 521', 521) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora - 1', 1000, 130) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora - 2', 1000, 130) returning id as e2 \gset

-- Alta: solo el administrador; la clave sale una vez y en la base queda la huella.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$ begin
  perform public.iot_alta_dispositivo((select id from public.equipos_planta where nombre = 'Extrusora - 1' and linea_id = (select id from public.lineas_planta where codigo = 'iot_prueba')), 'EXT-001');
  raise exception 'FALLÓ: la tableta pudo dar de alta un dispositivo';
exception when others then
  if sqlerrm like 'FALLÓ%' then raise; end if;
end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'ext-001') ->> 'clave' as clave \gset
select pg_temp.verificar(length(:'clave') = 64, 'el alta devuelve una clave de 32 bytes en hexadecimal');
do $$ begin
  perform clave_hash from public.iot_devices;
  raise exception 'FALLÓ: el personal puede leer la huella de la clave';
exception when insufficient_privilege then null;
end $$;
reset role;
select pg_temp.verificar((select codigo = 'EXT-001' and clave_hash <> '' and activo from public.iot_devices where equipo_id = :'e1'),
  'el código se guarda en mayúsculas, activo y con huella');

-- La API con sesión no puede enviar muestras: solo la función iot-ingesta (service_role).
set role authenticated;
do $$ begin
  perform public.iot_recibir_lote('EXT-001', 'x', '{}');
  raise exception 'FALLÓ: authenticated pudo llamar iot_recibir_lote';
exception when insufficient_privilege then null;
end $$;
reset role;

set role service_role;
select pg_temp.verificar(public.iot_recibir_lote('EXT-001', 'clave-mala', '{"schema_version":1,"samples":[]}') ->> 'error' = 'clave',
  'una clave mala se rechaza');
select pg_temp.verificar(public.iot_recibir_lote('EXT-001', :'clave', '{"schema_version":2,"samples":[{}]}') ->> 'error' = 'formato',
  'otra versión del formato se rechaza');

-- Lote de cuatro muestras: dos en marcha, una con corriente imposible, una en falla y una del futuro.
select public.iot_recibir_lote('EXT-001', :'clave', jsonb_build_object('schema_version', 1, 'firmware', '1.1.0', 'samples', jsonb_build_array(
  jsonb_build_object('message_id', 'm1', 'sequence', 1, 'captured_at', now() - interval '50 seconds', 'state', 'RUNNING', 'run_seconds_total', 36000),
  jsonb_build_object('message_id', 'm2', 'sequence', 2, 'captured_at', now() - interval '45 seconds', 'state', 'RUNNING', 'run_seconds_total', 36005,
                     'motor', jsonb_build_object('current_a', 99999, 'voltage_v', 381)),
  jsonb_build_object('message_id', 'm3', 'sequence', 3, 'captured_at', now() - interval '40 seconds', 'state', 'FAULT', 'run_seconds_total', 36005),
  jsonb_build_object('message_id', 'm4', 'sequence', 4, 'captured_at', now() + interval '1 hour', 'state', 'RUNNING')
))) as r1 \gset
reset role;
select pg_temp.verificar((:'r1')::jsonb -> 'aceptados' = '["m1","m2","m3"]'::jsonb, 'se aceptan las tres muestras válidas');
select pg_temp.verificar(jsonb_array_length((:'r1')::jsonb -> 'rechazados') = 1, 'la muestra del futuro se rechaza con motivo');
select pg_temp.verificar((select motor_current_a is null and motor_voltage_v = 381 and quality ->> 'motor_current_a' = 'fuera_de_rango'
                            from public.iot_telemetry_raw where message_id = 'm2'),
  'un valor fuera de rango queda vacío y anotado; los demás se guardan');
select pg_temp.verificar((select motor_power_kw is null and extruder_temp_c is null from public.iot_telemetry_raw where message_id = 'm1'),
  'lo que no se mide queda vacío, nunca en cero');

-- El mismo lote otra vez: nada se duplica.
set role service_role;
select public.iot_recibir_lote('EXT-001', :'clave', jsonb_build_object('schema_version', 1, 'samples', jsonb_build_array(
  jsonb_build_object('message_id', 'm1', 'captured_at', now() - interval '50 seconds', 'state', 'RUNNING')))) as r2 \gset
reset role;
select pg_temp.verificar((:'r2')::jsonb -> 'repetidos' = '["m1"]'::jsonb and (select count(*) from public.iot_telemetry_raw where message_id = 'm1') = 1,
  'un message_id repetido no se guarda dos veces');

-- Un lote atrasado (respaldo del ESP32) no pisa una lectura más nueva.
set role service_role;
select public.iot_recibir_lote('EXT-001', :'clave', jsonb_build_object('schema_version', 1, 'samples', jsonb_build_array(
  jsonb_build_object('message_id', 'm0', 'captured_at', now() - interval '2 hours', 'state', 'STOPPED')))) as r3 \gset
reset role;
select pg_temp.verificar((select state = 'FAULT' and run_seconds_total = 36005 from public.iot_latest_state where equipo_id = :'e1'),
  'el último estado es la muestra más nueva (falla), no la atrasada');
select pg_temp.verificar((select estado_desde = (select captured_at from public.iot_telemetry_raw where message_id = 'm3')
                            from public.iot_latest_state where equipo_id = :'e1'),
  '«Detenida desde» es la hora en que empezó la falla');
select pg_temp.verificar((select firmware = '1.1.0' and ultimo_contacto is not null from public.iot_devices where equipo_id = :'e1'),
  'se anotan el firmware y el último contacto');

-- Sigue en falla: «desde» no se mueve.
set role service_role;
select public.iot_recibir_lote('EXT-001', :'clave', jsonb_build_object('schema_version', 1, 'samples', jsonb_build_array(
  jsonb_build_object('message_id', 'm5', 'captured_at', now() - interval '30 seconds', 'state', 'FAULT', 'run_seconds_total', 36005)))) as r4 \gset
reset role;
select pg_temp.verificar((select estado_desde = (select captured_at from public.iot_telemetry_raw where message_id = 'm3')
                            from public.iot_latest_state where equipo_id = :'e1'),
  'otra muestra en el mismo estado no cambia «desde»');

-- Resumen por minuto y Centro de control.
select pg_temp.verificar(public.iot_resumir_minutos() >= 1, 'el resumen por minuto rehace los minutos recibidos');
select pg_temp.verificar((select sum(muestras) = 5 and sum(muestras_falla) = 2 from public.iot_telemetry_minute where equipo_id = :'e1'),
  'el resumen cuenta las muestras y las fallas');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_centro_control() as cc \gset
reset role;
select pg_temp.verificar(
  (select (x ->> 'state') = 'FAULT' and (x ->> 'dispositivo') = 'EXT-001' and (x ->> 'horas_total')::numeric = 10.0
          and (x ->> 'potencia_actual_kw') is null and (x ->> 'edad_s')::numeric >= 0
     from jsonb_array_elements((:'cc')::jsonb) x where (x ->> 'equipo_id')::uuid = :'e1'),
  'el Centro de control muestra estado, horas totales y vacío lo que no se mide');

select set_config('request.jwt.claims', json_build_object('sub', :'ina', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.iot_centro_control() = '[]'::jsonb, 'quien no es personal activo no ve nada');
reset role;

-- Desactivar: el ESP32 ya no puede enviar.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_activar_dispositivo((select id from public.iot_devices where codigo = 'EXT-001'), false);
reset role;
set role service_role;
select pg_temp.verificar(public.iot_recibir_lote('EXT-001', :'clave', '{"schema_version":1,"samples":[{}]}') ->> 'error' = 'inactivo',
  'un dispositivo desactivado no puede enviar');
reset role;

-- Una clave nueva reemplaza a la anterior.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'EXT-001') ->> 'clave' as clave2 \gset
reset role;
set role service_role;
select pg_temp.verificar(public.iot_recibir_lote('EXT-001', :'clave', '{"schema_version":1,"samples":[{}]}') ->> 'error' = 'clave',
  'la clave anterior deja de servir');
reset role;
