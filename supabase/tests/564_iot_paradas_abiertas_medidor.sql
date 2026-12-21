-- INDREY IoT · auditoría del 21-dic: parada abierta al cerrar el turno y lecturas del analizador sin tensión.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Lote del ESP32: p = [[minutos antes de ahora, estado, tensión V o null, corriente A o null], ...].
create function pg_temp.lote(p jsonb) returns jsonb language sql as $$
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-564', 'samples',
           jsonb_agg(jsonb_strip_nulls(jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text || x.ord),
                                        'captured_at', to_char((now() - make_interval(secs => (x.v ->> 0)::numeric * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                                        'state', x.v ->> 1,
                                        'motor_voltage_v', x.v -> 2, 'motor_current_a', x.v -> 3,
                                        'motor_pf', case when x.v -> 2 is not null and jsonb_typeof(x.v -> 2) = 'number' then to_jsonb(1) end))))
    from jsonb_array_elements(p) with ordinality as x(v, ord)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.lote(jsonb) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm564@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab564@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 564', '5641', true) as jefe \gset
reset role;
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_auditoria_dos', 'Harina 564', 564) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 564', 1000, 110) returning id as e1 \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T564-1') ->> 'clave' as k1 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T564-1' \gset

-- 1. Parada abierta cuando el jefe cierra el turno: el fin que llega después la cierra, no la borra.
set role service_role;
select public.iot_recibir_lote('T564-1', :'k1', pg_temp.lote('[[40,"RUNNING"],[39,"RUNNING"],[38,"STOPPED"],[37,"STOPPED"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1' and fin is null) = 1,
  'el ESP32 marca la parada y sigue abierta');
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z564', ((now() at time zone 'America/La_Paz') - interval '1 hour')::time(0), ((now() at time zone 'America/La_Paz') + interval '11 hours')::time(0), 1, :'lin')
returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio,
                                  cerrado_en, jefe_cierre_id)
select :'lin', ((now() at time zone 'America/La_Paz') - interval '1 hour')::date, :'pl', :'jefe', now() - interval '1 hour', 'cerrado', :'tab',
       hora_inicio, hora_fin, false, now() - interval '20 minutes', :'jefe' from public.turnos_plantilla where id = :'pl';
set role service_role;
select public.iot_recibir_lote('T564-1', :'k1', pg_temp.lote('[[36.5,"STOPPED"],[35,"RUNNING"],[34,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1') = 1
                         and (select round(extract(epoch from fin - inicio)) from public.iot_paradas where device_id = :'d1') = 180,
  'la parada abierta al cerrar el turno se cierra con su fin (3 min) y no se borra');
-- Otro lote atrasado del mismo tramo ya no la cambia.
set role service_role;
select public.iot_recibir_lote('T564-1', :'k1', pg_temp.lote('[[36,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select round(extract(epoch from fin - inicio)) from public.iot_paradas where device_id = :'d1') = 180,
  'cerrada en un turno cerrado, un lote atrasado ya no la cambia');

-- 2. Lecturas del analizador sin tensión: quedan sin valor, marcadas, con el original guardado; las buenas no se tocan.
update public.iot_devices set lotes_desde = null, lotes_minuto = 0 where id = :'d1';
set role service_role;
select public.iot_recibir_lote('T564-1', :'k1', pg_temp.lote('[[12,"RUNNING",2.1,0],[5,"RUNNING",392.2,14.1]]')) is not null as x \gset
reset role;
select public.iot_marcar_lecturas_sin_tension() as marcadas \gset
select pg_temp.verificar(:'marcadas'::int = 1, 'se marca solo la lectura con menos de 300 V');
select pg_temp.verificar(exists (select 1 from public.iot_telemetry_raw where device_id = :'d1' and quality ->> 'medidor' = 'sin_tension'
                                   and motor_current_a is null and motor_voltage_v is null and motor_pf is null
                                   and (quality -> 'medidor_original' ->> 'motor_voltage_v')::numeric = 2.1
                                   and (quality -> 'medidor_original' ->> 'motor_current_a')::numeric = 0),
  'la lectura sin tensión queda vacía, marcada y con su original');
select pg_temp.verificar(exists (select 1 from public.iot_telemetry_raw where device_id = :'d1' and motor_voltage_v = 392.2 and motor_current_a = 14.1
                                   and not quality ? 'medidor'),
  'la lectura con tensión no se toca');
select pg_temp.verificar((select corriente_prom from public.iot_telemetry_minute where equipo_id = :'e1'
                           and minuto = date_trunc('minute', (select captured_at from public.iot_telemetry_raw where device_id = :'d1' and quality ? 'medidor'))) is null,
  'el resumen por minuto ya no cuenta 0 A en ese minuto');
select pg_temp.verificar(public.iot_marcar_lecturas_sin_tension() = 0, 'volver a marcar no cambia nada');

-- 3. Permisos: la marca no se llama desde la API.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.iot_marcar_lecturas_sin_tension()', 'execute')
                         and not has_function_privilege('anon', 'public.iot_marcar_lecturas_sin_tension()', 'execute'),
  'authenticated y anon no ejecutan iot_marcar_lecturas_sin_tension');
