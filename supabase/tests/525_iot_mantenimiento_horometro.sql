-- INDREY IoT · mantenimiento con el horómetro real: marcha por minuto desde los avances del horómetro, datos del motor
-- al dar de alta, tareas de 500 h y 1.000 h con horas del ESP32, centro de control y avisos (falla y por vencer).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.m(p numeric, estado text, extra jsonb default '{}'::jsonb) returns jsonb language sql as $$
  select jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text),
           'captured_at', to_char((now() - make_interval(secs => p * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
           'state', estado) || extra
$$;
create function pg_temp.lote(muestras jsonb) returns jsonb language sql as $$
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-525', 'samples', muestras)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.m(numeric, text, jsonb), pg_temp.lote(jsonb) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm525@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab525@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_mant_a', 'Línea 525', 526) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 525', 1000, 110) returning id as e1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T525-1') ->> 'clave' as k1 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T525-1' \gset

-- 1. Marcha por minuto: avances del horómetro, sin restar un reinicio y sin pasar el tiempo entre muestras (+10 s).
set role service_role;
select public.iot_recibir_lote('T525-1', :'k1', pg_temp.lote(jsonb_build_array(
  pg_temp.m(10, 'RUNNING', '{"run_seconds_total": 1000}'), pg_temp.m(9, 'RUNNING', '{"run_seconds_total": 1060}'),
  pg_temp.m(8, 'RUNNING', '{"run_seconds_total": 1120}'), pg_temp.m(7, 'RUNNING', '{"run_seconds_total": 1180}'),
  pg_temp.m(6, 'RUNNING', '{"run_seconds_total": 0}'), pg_temp.m(5, 'RUNNING', '{"run_seconds_total": 60}'),
  pg_temp.m(4, 'RUNNING', '{"run_seconds_total": 100000}')))) is not null as x \gset
reset role;
select pg_temp.verificar((select sum(marcha_s) = 310 from public.iot_telemetry_minute where equipo_id = :'e1'),
  'la marcha por minuto suma 60+60+60+0+60+70 = 310 s (reinicio no resta; salto limitado)');
-- Un lote que llega tarde, entre muestras ya guardadas, rehace también el minuto de la muestra siguiente.
set role service_role;
select public.iot_recibir_lote('T525-1', :'k1', pg_temp.lote(jsonb_build_array(
  pg_temp.m(9.5, 'RUNNING', '{"run_seconds_total": 1030}')))) is not null as x \gset
reset role;
select pg_temp.verificar((select sum(marcha_s) = 310 from public.iot_telemetry_minute where equipo_id = :'e1'),
  'una muestra atrasada no cambia el total (30 + 30 en lugar de 60)');
select pg_temp.verificar(round(public.iot_horas_marcha(:'e1', now() - interval '1 hour') * 3600) = 310,
  'iot_horas_marcha devuelve las horas medidas por el ESP32');

-- 2. Datos del motor: permisos y validaciones.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$ begin
  perform public.iot_datos_motor((select id from public.iot_devices where codigo = 'T525-1'), '{"horometro_h": "100"}');
  raise exception 'FALLÓ: la tableta de planta no debe cargar los datos del motor';
exception when insufficient_privilege then raise notice 'ok - la tableta de planta no carga los datos del motor';
end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$ begin
  perform public.iot_datos_motor((select id from public.iot_devices where codigo = 'T525-1'),
                                 jsonb_build_object('horometro_h', '100', 'ultimo_engrase', (current_date + 2)::text));
  raise exception 'FALLÓ: una fecha futura debe rechazarse';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - una fecha de servicio futura se rechaza';
end $$;
select public.iot_datos_motor(:'d1', jsonb_build_object('horometro_h', '12345,5',
         'ultimo_engrase', (current_date - 20)::text, 'ultimo_aceite', (current_date - 40)::text)) as r1 \gset
reset role;
select pg_temp.verificar(((:'r1')::jsonb ->> 'ok')::boolean, 'el administrador carga horómetro de placa y fechas');
select pg_temp.verificar((select horometro_placa_h = 12345.5 and ultimo_engrase = current_date - 20 and ultimo_aceite = current_date - 40
                            and datos_motor_por = :'adm' from public.iot_devices where id = :'d1'),
  'quedan el horómetro (con coma decimal), las fechas y quién los cargó');
select pg_temp.verificar((select count(*) = 2 from public.tareas_mantenimiento where equipo_id = :'e1' and horas_iot
                            and ((nombre = 'Engrase de motor' and cada_horas = 500) or (nombre = 'Cambio de aceite' and cada_horas = 1000))),
  'se crean «Engrase de motor» cada 500 h y «Cambio de aceite» cada 1.000 h con horas del ESP32');
select pg_temp.verificar((select count(*) = 2 from public.mantenimientos_hechos h join public.tareas_mantenimiento t on t.id = h.tarea_id
                           where t.equipo_id = :'e1' and h.nota like 'Último servicio cargado%'),
  'cada último servicio queda anotado como hecho');
select pg_temp.verificar((select (h.hecho_en at time zone 'America/La_Paz')::date = current_date - 20
                            from public.mantenimientos_hechos h join public.tareas_mantenimiento t on t.id = h.tarea_id
                           where t.equipo_id = :'e1' and t.nombre = 'Engrase de motor'),
  'el engrase anotado tiene la fecha cargada');

-- 3. Corregir una fecha reemplaza la anotación y no mueve el inicio del conteo; las horas del motor suman al ESP32.
update public.iot_devices set horometro_placa_en = now() - interval '1 hour' where id = :'d1';
set role authenticated;
select public.iot_datos_motor(:'d1', jsonb_build_object('horometro_h', '12345.5',
         'ultimo_engrase', (current_date - 10)::text, 'ultimo_aceite', (current_date - 40)::text)) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) = 1 and min((h.hecho_en at time zone 'America/La_Paz')::date) = current_date - 10
                            from public.mantenimientos_hechos h join public.tareas_mantenimiento t on t.id = h.tarea_id
                           where t.equipo_id = :'e1' and t.nombre = 'Engrase de motor'),
  'corregir la fecha del engrase reemplaza la anotación (no la duplica)');
select pg_temp.verificar((select horometro_placa_en < now() - interval '50 minutes' from public.iot_devices where id = :'d1'),
  'corregir solo una fecha no mueve la lectura de placa');
select pg_temp.verificar(public.iot_horas_motor(:'e1') = round(12345.5 + 310 / 3600.0, 1),
  'horas del motor = horómetro de placa + horas del ESP32 desde la lectura');

-- 4. Mantenimiento con horas del ESP32: antes de la lectura de placa cuentan los turnos (aquí no hay: 0 h).
select id as t_eng from public.tareas_mantenimiento where equipo_id = :'e1' and nombre = 'Engrase de motor' \gset
select pg_temp.verificar((select e ->> 'fuente' = 'esp32' and (e ->> 'horas')::numeric = 0.1 and e ->> 'estado' = 'al_dia'
                            from (select public.estado_tarea_mantenimiento(:'t_eng') as e) x),
  'el estado de la tarea cuenta con el ESP32 (310 s ≈ 0,1 h) y dice la fuente');
select pg_temp.verificar(round(public.horas_marcha_tarea(:'t_eng', now() - interval '30 days') * 3600) = 310,
  'horas_marcha_tarea: turnos antes de la instalación (ninguno) + ESP32 después');

-- 5. Centro de control: horas del motor y tareas con avance, para la tableta de planta.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select x as fila from jsonb_array_elements(public.iot_centro_control()) x where x ->> 'dispositivo' = 'T525-1' \gset
reset role;
select pg_temp.verificar(((:'fila')::jsonb ->> 'horas_motor')::numeric = 12345.6 and ((:'fila')::jsonb ->> 'horometro_placa_h')::numeric = 12345.5,
  'el centro de control trae las horas del motor');
select pg_temp.verificar(jsonb_array_length((:'fila')::jsonb -> 'mantenimiento') = 2
                         and (:'fila')::jsonb -> 'mantenimiento' -> 0 ->> 'nombre' = 'Engrase de motor',
  'y las dos tareas de mantenimiento, la de 500 h primero');

-- 6. Avisos del ERP: falla de motor de 2 min o más y mantenimiento por vencer (falta el 10 %).
update public.iot_latest_state set state = 'FAULT', estado_desde = now() - interval '1 minute' where equipo_id = :'e1';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'falla_motor' and ref_id like :'e1' || ':%'),
  'una falla de 1 minuto todavía no avisa');
update public.iot_latest_state set estado_desde = now() - interval '3 minutes' where equipo_id = :'e1';
select pg_temp.verificar((select titulo = 'Falla de motor · Extrusora 525' and enlace = '/produccion/centro-control/extrusora/525'
                            from public.alarmas_fuentes(false) where tipo = 'falla_motor' and ref_id like :'e1' || ':%'),
  'una falla de 3 minutos avisa al momento (también en la revisión de cada minuto)');
select pg_temp.verificar((select nivel = 'urgente' and perfiles = '{produccion}' from public.alarma_tipos where tipo = 'falla_motor'),
  'la falla de motor es urgente y le llega a producción');
update public.iot_latest_state set state = 'RUNNING', estado_desde = now() where equipo_id = :'e1';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'falla_motor' and ref_id like :'e1' || ':%'),
  'al salir de falla deja de avisar');

select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mantenimiento_proximo' and ref_id like :'t_eng' || ':%'),
  'con 0,1 h de 500 no hay aviso de mantenimiento');
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s)
values (:'e1', date_trunc('minute', now() - interval '20 minutes'), 1, 1, 0, 0.1, 460 * 3600);
select pg_temp.verificar((select detalle like 'Engrase de motor · 40 h de 500 por hacer'
                            from public.alarmas_fuentes(true) where tipo = 'mantenimiento_proximo' and ref_id like :'t_eng' || ':%'),
  'con 460 h de 500 avisa «mantenimiento por vencer» con lo que falta');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'mantenimiento_proximo'),
  'el aviso por vencer va en la revisión de cada 5 minutos, no en la de cada minuto');
update public.iot_telemetry_minute set marcha_s = 520 * 3600 where equipo_id = :'e1' and marcha_s = 460 * 3600;
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mantenimiento_proximo' and ref_id like :'t_eng' || ':%')
                         and exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mantenimiento_vencido' and ref_id = :'t_eng'),
  'vencido ya no es «por vencer»: avisa como mantenimiento vencido');
delete from public.iot_telemetry_minute where equipo_id = :'e1' and marcha_s = 520 * 3600;
