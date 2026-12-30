-- INDREY IoT · paso 3 (Gerencia, 30-dic-2026): horas y kWh del ESP32 al turno, solo con el dispositivo puesto en
-- servicio durante todo el turno y con señal suficiente. Las paradas las sigue anotando el jefe de turno.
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
grant execute on all functions in schema pg_temp to authenticated, anon;

insert into auth.users (email) values ('adm695@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab695@ficticio.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 695', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_paso_tres', 'Harina 695', 695, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 695', 1000, 110) returning id as eq \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Z695', '06:00', '18:00', 1, :'lin') returning id as pl \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 695', '6950', true) as jefe \gset
select public.iot_alta_dispositivo(:'eq', 'PRB-695') as alta \gset
reset role;
select id as dev from public.iot_devices where codigo = 'PRB-695' \gset

-- Turno de ayer, 06:00 a 18:00, cargado tarde y todavía en corrección.
set session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id,
                                  abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica, correccion_hasta)
values (:'lin', current_date - 1, :'pl', :'jefe', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz', 'cerrado',
        ((current_date - 1) + time '18:00') at time zone 'America/La_Paz', :'jefe', :'tab', '06:00', '18:00', true, true, now() + interval '2 hours') returning id as t \gset
set session_replication_role = origin;
-- Señal los 720 minutos; marcha de 07:00 a 16:00 (9 h); el contador sube 0,5 kWh por minuto en marcha desde 5.000.
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s, energia_kwh_min, energia_kwh_max)
select :'eq', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz' + make_interval(mins => g), 12,
       case when g between 60 and 599 then 12 else 0 end, 0, 1,
       case when g between 60 and 599 then 60 else 0 end,
       5000 + 0.5 * least(greatest(g - 60, 0), 540), 5000 + 0.5 * least(greatest(g - 59, 0), 540)
  from generate_series(0, 719) g;
create function pg_temp.horas(p_h text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('equipo_id', (select id from public.equipos_planta where nombre = 'Extrusora 695'), 'horas', p_h))
$$;
grant execute on function pg_temp.horas(text) to authenticated;

-- 1. En pruebas: el turno no recibe nada del ESP32; quedan las horas anotadas.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.iot_medicion_turno(:'t') = '[]'::jsonb, 'un dispositivo en pruebas no mide el turno');
select public.fijar_horas_efectivas_turno(:'t', pg_temp.horas('8')) \gset
reset role;
select pg_temp.verificar((select horas = 8 and origen = 'manual' and kwh is null from public.horas_efectivas_turno where turno_id = :'t'),
  'en pruebas quedan las 8 h anotadas, sin kWh medido');

-- 2. Puesto en servicio antes del turno: mandan las horas y los kWh del ESP32.
insert into public.iot_puestas_servicio (device_id, codigo, equipo_id, instalado_en, activado_en, lectura_inicial_h, validado_por, respaldo)
values (:'dev', 'PRB-695', :'eq', now() - interval '4 days', now() - interval '3 days', 0, :'adm', 'Contraste con reloj patrón 695');
update public.iot_devices set estado = 'operativo_validado' where id = :'dev';
set role authenticated;
select public.iot_medicion_turno(:'t') -> 0 as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'marcha_h')::numeric = 9 and (:'m'::jsonb ->> 'senal_pct')::int = 100 and (:'m'::jsonb ->> 'completa')::boolean
  and (:'m'::jsonb ->> 'kwh')::numeric = 270, 'la medición del turno da 9 h de marcha, señal completa y 270 kWh');
select pg_temp.verificar(to_char((:'m'::jsonb ->> 'arranque')::timestamptz at time zone 'America/La_Paz', 'HH24:MI') = '07:00'
  and to_char((:'m'::jsonb ->> 'parada')::timestamptz at time zone 'America/La_Paz', 'HH24:MI') = '16:00', 'arranque 07:00 y parada 16:00 salen del ESP32');
select public.fijar_horas_efectivas_turno(:'t', pg_temp.horas('8')) \gset
reset role;
select pg_temp.verificar((select horas = 9 and origen = 'horometro' and kwh = 270 and motivo_sin_reloj is null
  and to_char(arranque at time zone 'America/La_Paz', 'HH24:MI') = '07:00' from public.horas_efectivas_turno where turno_id = :'t'),
  'con medición completa, las 8 h escritas a mano se reemplazan por 9 h medidas y 270 kWh');
select pg_temp.verificar((select x ->> 'fuente' = 'horometro' and (x ->> 'marcha_h')::numeric = 9 from jsonb_array_elements(public.horas_equipos_turno(:'t') -> 'equipos') x where x ->> 'id' = :'eq'),
  'el turno muestra las horas como medidas por el horómetro');
select public.energia_turno_interna(:'t') as en \gset
select pg_temp.verificar((:'en'::jsonb ->> 'kwh')::numeric = 270 and (:'en'::jsonb ->> 'kwh_esp32')::numeric = 270
  and (:'en'::jsonb -> 'equipos' -> 0 ->> 'kwh_medido')::boolean, 'la energía del turno usa los 270 kWh medidos y no 110 kW × 9 h');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno where turno_id = :'t'), 'no se crea ninguna parada: las anota el jefe de turno');

-- 3. Sin señal más del 5 % del turno: vuelven las horas anotadas y no hay kWh medido (nunca cero).
delete from public.iot_telemetry_minute where equipo_id = :'eq' and minuto >= ((current_date - 1) + time '10:00') at time zone 'America/La_Paz'
   and minuto < ((current_date - 1) + time '11:00') at time zone 'America/La_Paz';
set role authenticated;
select pg_temp.verificar((public.iot_medicion_turno(:'t') -> 0 ->> 'senal_pct')::int = 91 and not (public.iot_medicion_turno(:'t') -> 0 ->> 'completa')::boolean,
  'con una hora sin señal la medición queda incompleta (91 %)');
select public.fijar_horas_efectivas_turno(:'t', pg_temp.horas('8,5')) \gset
reset role;
select pg_temp.verificar((select horas = 8.5 and origen = 'manual' and kwh is null from public.horas_efectivas_turno where turno_id = :'t'),
  'medición incompleta: quedan las 8,5 h anotadas y sin kWh medido');
select public.energia_turno_interna(:'t') as en2 \gset
select pg_temp.verificar((:'en2'::jsonb ->> 'kwh')::numeric = round(110 * 8.5 * (:'en2'::jsonb ->> 'factor_carga')::numeric, 1) and :'en2'::jsonb ->> 'kwh_esp32' is null,
  'sin kWh medido, la energía vuelve a estimarse: 110 kW × 8,5 h × factor de carga');

-- 4. Una puesta en servicio que empezó a mitad del turno no lo mide.
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s)
select :'eq', ((current_date - 1) + time '10:00') at time zone 'America/La_Paz' + make_interval(mins => g), 12, 12, 0, 1, 60 from generate_series(0, 59) g;
update public.iot_puestas_servicio set activado_en = ((current_date - 1) + time '09:00') at time zone 'America/La_Paz', instalado_en = now() - interval '4 days' where device_id = :'dev';
set role authenticated;
select pg_temp.verificar(public.iot_medicion_turno(:'t') = '[]'::jsonb, 'si la puesta en servicio empezó a las 09:00, el turno de las 06:00 no se mide');
reset role;

-- 5. El resumen por minuto guarda el contador de energía y deja fuera lecturas sin tensión o en cero.
insert into public.iot_telemetry_raw (device_id, equipo_id, message_id, captured_at, state, payload, motor_voltage_v, motor_energy_kwh)
select :'dev', :'eq', 'm695-' || g, date_trunc('minute', now() - interval '3 hours') + make_interval(secs => g * 5), 'RUNNING', '{}'::jsonb,
       case when g = 2 then 2.1 else 392 end, case g when 0 then 0 when 2 then 9999 else 7000 + g end
  from generate_series(0, 11) g;
select public.iot_resumir_minutos_equipo(:'eq', now() - interval '3 hours', now() - interval '3 hours') \gset
select pg_temp.verificar((select energia_kwh_min = 7001 and energia_kwh_max = 7011 from public.iot_telemetry_minute
  where equipo_id = :'eq' and minuto = date_trunc('minute', now() - interval '3 hours')),
  'el minuto guarda 7.001 a 7.011 kWh, sin la lectura en cero ni la de 2,1 V');

-- 6. Permisos.
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_medicion_turno(%L)', :'t')) <> '', 'sin sesión no se lee la medición del turno');
reset role;
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_medicion_turno_interna(%L)', :'t')) <> '', 'la función interna no se llama desde la aplicación');
reset role;
rollback;
