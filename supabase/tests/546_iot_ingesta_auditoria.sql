-- INDREY IoT · auditoría del 20-dic: plazo de 48 h, límite de 30 lotes por minuto y paradas de turnos cerrados intactas.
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
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-546', 'samples',
           jsonb_agg(jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text || x.ord),
                                        'captured_at', to_char((now() - make_interval(secs => (x.v ->> 0)::numeric * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                                        'state', x.v ->> 1)))
    from jsonb_array_elements(p) with ordinality as x(v, ord)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.lote(jsonb) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm546@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab546@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 546', '5461', true) as jefe \gset
reset role;
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_auditoria', 'Harina 546', 546) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 546', 1000, 110) returning id as e1 \gset
set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T546-1') ->> 'clave' as k1 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T546-1' \gset

-- 1. Plazo de 48 h: una muestra de hace 3 días se rechaza de forma definitiva; una de hace 47 h entra.
set role service_role;
select public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote('[[4320,"RUNNING"],[2820,"RUNNING"]]')) as r1 \gset
reset role;
select pg_temp.verificar(jsonb_array_length((:'r1')::jsonb -> 'aceptados') = 1
                         and ((:'r1')::jsonb -> 'rechazados' -> 0 ->> 'motivo') like '%48 h%'
                         and ((:'r1')::jsonb -> 'rechazados' -> 0 ->> 'definitivo')::boolean,
  'una muestra de hace 3 días se rechaza (definitivo) y una de hace 47 h se acepta');

-- 2. Límite de 30 lotes por minuto: el 31 se rechaza con «frecuencia» y no guarda nada.
update public.iot_devices set lotes_desde = null, lotes_minuto = 0 where id = :'d1';
select set_config('prueba.k1', :'k1', false) \gset
set role service_role;
do $$
declare k text := current_setting('prueba.k1'); r jsonb;
begin
  for i in 1..30 loop
    r := public.iot_recibir_lote('T546-1', k, pg_temp.lote('[[0.1,"RUNNING"]]'));
    if r ? 'error' then raise exception 'FALLÓ: el lote % se rechazó: %', i, r; end if;
  end loop;
end $$;
set role service_role;
select public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote('[[0.05,"RUNNING"]]')) as r31 \gset
reset role;
select pg_temp.verificar(((:'r31')::jsonb ->> 'error') = 'frecuencia', 'el lote 31 del mismo minuto se rechaza por frecuencia');
select pg_temp.verificar((select count(*) from public.iot_telemetry_raw where device_id = :'d1') = 31,
  'los 30 lotes del minuto se guardaron y el 31 no');
-- Pasado el minuto, vuelve a recibir.
update public.iot_devices set lotes_desde = now() - interval '2 minutes' where id = :'d1';
set role service_role;
select pg_temp.verificar(not (public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote('[[0.04,"RUNNING"]]')) ? 'error'),
  'pasado el minuto, el dispositivo vuelve a enviar');
reset role;

-- 3. Paradas de un turno cerrado: un lote atrasado ya no las cambia ni las borra.
update public.iot_devices set lotes_desde = null, lotes_minuto = 0 where id = :'d1';
set role service_role;
select public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote(
  '[[40,"RUNNING"],[39,"RUNNING"],[38,"STOPPED"],[37,"STOPPED"],[35,"RUNNING"],[34,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1' and inicio > now() - interval '41 minutes') = 1,
  'el ESP32 marca la parada de 3 minutos');
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z546', ((now() at time zone 'America/La_Paz') - interval '1 hour')::time(0), ((now() at time zone 'America/La_Paz') + interval '11 hours')::time(0), 1, :'lin')
returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio,
                                  cerrado_en, jefe_cierre_id)
select :'lin', ((now() at time zone 'America/La_Paz') - interval '1 hour')::date, :'pl', :'jefe', now() - interval '1 hour', 'cerrado', :'tab',
       hora_inicio, hora_fin, false, now() - interval '20 minutes', :'jefe' from public.turnos_plantilla where id = :'pl';
set role service_role;
select public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote('[[37.5,"RUNNING"],[36.5,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1' and inicio > now() - interval '41 minutes'
                            and round(extract(epoch from fin - inicio)) = 180) = 1,
  'con el turno cerrado, un lote atrasado no parte ni borra la parada');
-- Una parada que termina después del cierre (turno ya no abierto) sí se marca.
set role service_role;
select public.iot_recibir_lote('T546-1', :'k1', pg_temp.lote('[[10,"STOPPED"],[9,"STOPPED"],[8,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1' and inicio > now() - interval '11 minutes') = 1,
  'una parada después del cierre del turno se registra');

-- 4. Permisos: la función auxiliar no la llama nadie desde la API, y la app no lee el contador.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.iot_parada_congelada(uuid,timestamptz)', 'execute')
                         and not has_function_privilege('anon', 'public.iot_parada_congelada(uuid,timestamptz)', 'execute'),
  'authenticated y anon no ejecutan iot_parada_congelada');
select pg_temp.verificar(not has_column_privilege('authenticated', 'public.iot_devices', 'lotes_minuto', 'select'),
  'authenticated no lee el contador de lotes');
