-- Dispositivos en pruebas y en servicio (Gerencia, 23-dic-2026): lo de un dispositivo en pruebas se recibe y se
-- conserva, pero no bloquea turnos, no cuenta horas ni avisa; solo es oficial lo medido después de validarlo.
-- Todo se deshace al final. Datos inventados.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return '';
exception when others then return sqlerrm;
end $$;
create function pg_temp.bloqueo(c jsonb, k text) returns boolean language sql as $$
  select not (x ->> 'ok')::boolean from jsonb_array_elements(c -> 'items') x where x ->> 'clave' = k
$$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (email) values ('adm591@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab591@ficticio.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 591', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_dispositivos', 'Harina 591', 591, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 591', 1000) returning id as eq \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Z591', '06:00', '18:00', 1, :'lin') returning id as pl \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 591', '5910', true) as jefe \gset
select public.iot_alta_dispositivo(:'eq', 'PRB-591') as alta \gset
reset role;
select id as dev from public.iot_devices where codigo = 'PRB-591' \gset

-- El turno terminó a esta hora y duró 12 h (como si hubiera empezado hace 12).
set session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id,
                                  abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica, correccion_hasta)
values (:'lin', current_date - 1, :'pl', :'jefe', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz', 'cerrado',
        ((current_date - 1) + time '18:00') at time zone 'America/La_Paz', :'jefe', :'tab', '06:00', '18:00', true, true, now() + interval '2 hours') returning id as t \gset
set session_replication_role = origin;
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s)
select :'eq', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz' + make_interval(mins => g), 12, 12, 0, 1, 60 from generate_series(0, 599) g;
insert into public.iot_paradas (device_id, equipo_id, inicio, fin)
values (:'dev', :'eq', ((current_date - 1) + time '10:00') at time zone 'America/La_Paz', ((current_date - 1) + time '11:00') at time zone 'America/La_Paz');

-- 1. En pruebas (estado inicial): conserva, no bloquea, no cuenta, no avisa.
select pg_temp.verificar((select estado from public.iot_devices where id = :'dev') = 'en_pruebas', 'un dispositivo nuevo nace «en pruebas»');
select pg_temp.verificar(not exists (select 1 from public.iot_devices d where d.estado <> 'en_pruebas'), 'todos los existentes quedan «en pruebas»');
set role authenticated;
select public.controles_cierre_turno(:'t') as c1 \gset
select public.marcha_sensor_turno(:'t') as m1 \gset
select public.iot_horas_marcha(:'eq', now() - interval '3 days') as h1 \gset
select coalesce(public.iot_horas_motor(:'eq')::text, 'sin dato') as hm1 \gset
select pg_temp.verificar(not pg_temp.bloqueo(:'c1'::jsonb, 'paradas_sensor'), 'su parada de una hora no pide motivo ni bloquea el turno');
select pg_temp.verificar(:'c1' like '%Sin dispositivos en servicio: las paradas se registran a mano%', 'el control dice que no hay dispositivos en servicio');
select pg_temp.verificar(:'m1'::jsonb = '[]'::jsonb, 'el turno no recibe horas del sensor en pruebas');
select pg_temp.verificar(:'h1'::numeric = 0 and :'hm1' = 'sin dato', 'mantenimiento no cuenta horas de prueba y el horómetro queda sin dato (no cero)');
reset role;
select pg_temp.verificar((select count(*) = 600 from public.iot_telemetry_minute where equipo_id = :'eq')
  and (select count(*) = 1 from public.iot_paradas where device_id = :'dev'), 'las lecturas y paradas de prueba se conservan completas');
insert into public.iot_latest_state (equipo_id, device_id, captured_at, received_at, state, estado_desde)
values (:'eq', :'dev', now(), now(), 'FAULT', now() - interval '1 hour');
select pg_temp.verificar(not exists (select 1 from public.iot_alarmas_fuentes(true) where datos ->> 'equipo_id' = :'eq'), 'una falla de ensayo no avisa al personal');
set role authenticated;
select pg_temp.verificar((select x ->> 'estado_dispositivo' = 'en_pruebas' from jsonb_array_elements(public.iot_centro_control()) x where x ->> 'equipo_id' = :'eq'),
  'el Centro de control sigue mostrando el dispositivo, rotulado en pruebas');

-- 2. Permisos y requisitos de la puesta en servicio.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L)', :'dev', 'mantenimiento')) like 'Solo Gerencia o el administrador%', 'la tableta no cambia el estado');
select pg_temp.verificar(pg_temp.error_de(format('update public.iot_devices set estado = %L where id = %L', 'operativo_validado', :'dev')) <> ''
  or (select estado from public.iot_devices where id = :'dev') = 'en_pruebas', 'nadie cambia el estado por fuera de la función');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L)', :'dev', 'operativo_validado')) like 'Primero registre la instalación%', 'no se salta de pruebas a operativo');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L)', :'dev', 'instalado_por_validar')) like 'Escriba la fecha y hora de instalación%', 'instalar pide fecha y hora');
select public.iot_cambiar_estado(:'dev', 'instalado_por_validar', jsonb_build_object('instalado_en', to_char((now() - interval '2 hours') at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI'))) \gset
select pg_temp.verificar(not public.iot_medicion_oficial(:'eq', now()), 'instalado sin validar todavía no es oficial');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L, %L)', :'dev', 'operativo_validado', '{"motivo":"Contraste con reloj patrón"}')) like 'Falta la lectura inicial%', 'validar pide la lectura inicial');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L, %L)', :'dev', 'operativo_validado', '{"lectura_inicial":"12,5"}')) like 'Escriba el respaldo%', 'validar pide el respaldo');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L, %L)', :'dev', 'operativo_validado',
  jsonb_build_object('lectura_inicial', '12,5', 'motivo', 'Contraste con reloj patrón', 'activado_en', to_char((now() - interval '1 hour') at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI')))) like 'La activación oficial no puede ser anterior%',
  'la activación no se fecha hacia atrás');
select public.iot_cambiar_estado(:'dev', 'operativo_validado', '{"lectura_inicial":"12,5","motivo":"Contraste con reloj patrón"}') \gset

-- 3. En servicio: oficial solo desde la activación.
reset role;
select pg_temp.verificar((select count(*) = 1 from public.iot_puestas_servicio where device_id = :'dev' and equipo_id = :'eq' and codigo = 'PRB-591'
  and lectura_inicial_h = 12.5 and validado_por = :'adm' and instalado_en < activado_en and hasta is null), 'la puesta en servicio guarda dispositivo, máquina, fechas, lectura y responsable');
set role authenticated;
select public.controles_cierre_turno(:'t') as c2 \gset
select pg_temp.verificar(not pg_temp.bloqueo(:'c2'::jsonb, 'paradas_sensor') and public.marcha_sensor_turno(:'t') = '[]'::jsonb
  and public.iot_horas_marcha(:'eq', now() - interval '3 days') = 0, 'validar hoy no vuelve oficial lo de ayer');
reset role;
-- Se corre la activación a anteayer para comprobar que un dispositivo en servicio sí controla el turno.
update public.iot_puestas_servicio set instalado_en = now() - interval '4 days', activado_en = now() - interval '3 days' where device_id = :'dev';
set role authenticated;
select public.controles_cierre_turno(:'t') as c3 \gset
select pg_temp.verificar(pg_temp.bloqueo(:'c3'::jsonb, 'paradas_sensor'), 'en servicio, una parada de una hora sin motivo sí se pide');
select pg_temp.verificar((public.marcha_sensor_turno(:'t') -> 0 ->> 'marcha_h')::numeric = 10 and round(public.iot_horas_marcha(:'eq', now() - interval '3 days'), 2) = 10,
  'en servicio, las horas medidas se comparan');
reset role;
select pg_temp.verificar(exists (select 1 from public.iot_alarmas_fuentes(true) where datos ->> 'equipo_id' = :'eq'), 'en servicio, la falla de motor sí avisa');

-- 4. Salir de servicio cierra el período; lo medido en él sigue siendo oficial y volver exige validar otra vez.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L)', :'dev', 'mantenimiento')) like 'Escriba el motivo%', 'salir de servicio pide motivo');
select public.iot_cambiar_estado(:'dev', 'mantenimiento', '{"motivo":"Cambio de sensor"}') \gset
select pg_temp.verificar(not public.iot_medicion_oficial(:'eq', now()) and public.iot_medicion_oficial(:'eq', now() - interval '1 day'), 'en mantenimiento deja de medir; lo anterior no se pierde');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_cambiar_estado(%L, %L)', :'dev', 'operativo_validado')) like 'Primero registre%', 'volver exige instalar y validar otra vez');
reset role;
select pg_temp.verificar((select count(*) = 3 from public.iot_dispositivos_historial where device_id = :'dev' and usuario_id = :'adm'), 'cada cambio queda en el historial con su usuario');

-- 5. Registro manual por máquina.
insert into public.eventos_turno (turno_id, uid, tipo, minutos, equipo_id, parada_inicio, parada_fin, motivo_id, parada_tipo)
select :'t', gen_random_uuid(), 'parada', 30, :'eq', ((current_date - 1) + time '09:00') at time zone 'America/La_Paz', ((current_date - 1) + time '09:30') at time zone 'America/La_Paz',
       (select id from public.motivos_planta where tipo = 'parada' and activo order by nombre limit 1), 'no_planificada';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'horas', '', 'arranque', '07:00')))) like 'Escriba la hora de arranque y la de parada%', 'arranque sin parada no se acepta');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'horas', '5', 'arranque', '07:00', 'parada', '11:00')))) like 'Las horas de Extrusora 591 (5%) pasan el tiempo%', 'no se anotan más horas que entre arranque y parada');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'horas', '', 'arranque', '07:00', 'parada', '20:00')))) like 'La hora de parada de Extrusora 591 queda fuera%', 'la hora debe caer dentro del turno');
select public.fijar_horas_efectivas_turno(:'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'horas', '', 'arranque', '07:00', 'parada', '15:00'))) \gset
reset role;
select pg_temp.verificar((select horas = 7.5 and origen = 'manual' and registrado_por = :'tab' from public.horas_efectivas_turno where turno_id = :'t'),
  'arranque 07:00, parada 15:00 y media hora detenida dan 7,5 h, a nombre de quien registró');
select pg_temp.verificar((select x ->> 'arranque' is not null and x ->> 'fuente' = 'manual' from jsonb_array_elements(public.horas_equipos_turno(:'t') -> 'equipos') x where x ->> 'id' = :'eq'), 'el turno muestra arranque, parada y origen manual');
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'horas', '7'))) \gset
reset role;
select pg_temp.verificar((select horas = 7 and arranque is not null from public.horas_efectivas_turno where turno_id = :'t'), 'corregir solo las horas conserva el arranque y la parada');
rollback;
