-- IA1 · Revisor del cierre de turno: horas anotadas frente a la marcha del ESP32, paradas cortas del sensor,
-- motivo del jefe, diferencias guardadas al cerrar, funciones de la nota de la IA y alarma.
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

insert into auth.users (email) values ('pro545@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into public.lineas_planta (codigo, nombre, orden) values ('harina_revisor', 'Harina 545', 545) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lin', 'Extrusora 545') returning id as maq \gset
insert into public.iot_devices (codigo, equipo_id, clave_hash) values ('ESP545', :'maq', repeat('b', 64)) returning id as dev \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Día 545', '00:00', '23:59', 1, :'lin') returning id as pl \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 545', '5451', true) as jefe \gset
reset role;

-- Turno abierto hace 3 h (duración única, marcha anotada al minuto): 180 minutos del ESP32, 150 en marcha (2,5 h).
select date_trunc('minute', now()) - interval '3 hours' as desde \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin,
                                  duracion_unica, marcha_desde)
values (:'lin', (now() at time zone 'America/La_Paz')::date, :'pl', :'jefe', :'desde', 'abierto', :'pro', '00:00', '23:59', true, :'desde')
returning id as t1 \gset
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura)
select :'maq', :'desde'::timestamptz + make_interval(mins => i), 12, case when i < 150 then 12 else 0 end, 0, 1
  from generate_series(0, 179) i;
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas) values (:'t1', :'maq', 3);
-- Paradas del sensor: una de 7 min (aviso), una de 3 min (no cuenta).
insert into public.iot_paradas (device_id, equipo_id, inicio, fin)
values (:'dev', :'maq', :'desde'::timestamptz + interval '150 minutes', :'desde'::timestamptz + interval '157 minutes'),
       (:'dev', :'maq', :'desde'::timestamptz + interval '20 minutes', :'desde'::timestamptz + interval '23 minutes');

select 'revisor_horas_' || :'maq' as clave \gset

-- 1. Con el interruptor apagado no hay controles del revisor.
select pg_temp.verificar((select activo from public.controles_produccion where clave = 'revisor_turno') = false, 'el revisor nace apagado');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' like 'revisor_%'),
  'apagado: la lista «Antes de cerrar» no cambia');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_motivo_revisor(%L, %L, 'Corte de luz')$$, :'t1', :'clave')) = 'El revisor del cierre de turno está apagado.',
  'apagado: no se anotan motivos');
reset role;

-- 2. Encendido: 30 min de diferencia (3 h anotadas, 2,5 h del ESP32) frenan el cierre; la parada de 7 min solo avisa.
update public.controles_produccion set activo = true where clave = 'revisor_turno';
set role authenticated;
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar((select (x ->> 'bloquea')::boolean and not (x ->> 'ok')::boolean
                            from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' = :'clave'),
  'horas fuera de margen: bloquea sin motivo');
select pg_temp.verificar((select x ->> 'texto' from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' = :'clave')
                         = 'Horas de Extrusora 545: 30 min más que el ESP32', 'texto con la diferencia en minutos');
select pg_temp.verificar(:'c'::jsonb -> 'bloqueos' ? 'Horas de Extrusora 545: 30 min más que el ESP32', 'la diferencia está entre los bloqueos');
select pg_temp.verificar((select not (x ->> 'ok')::boolean and not (x ->> 'bloquea')::boolean and x ->> 'texto' = '1 parada corta del sensor sin registrar'
                            from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' = 'revisor_paradas_cortas'),
  'parada de 7 min: aviso que no bloquea (la de 3 min no cuenta)');

-- 3. Motivo del jefe.
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_motivo_revisor(%L, %L, 'luz')$$, :'t1', :'clave')) = 'Escriba el motivo (de 5 a 300 letras).',
  'motivo demasiado corto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_motivo_revisor(%L, 'revisor_otra', 'Corte de luz')$$, :'t1')) = 'La diferencia no existe.',
  'clave inventada');
select public.guardar_motivo_revisor(:'t1', :'clave', '  Corte de luz de 30 min, el ESP32 quedó sin energía  ') as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'estado') = 'ok', 'motivo guardado');
select public.controles_cierre_turno(:'t1') as c \gset
select pg_temp.verificar((select (x ->> 'ok')::boolean and x ->> 'detalle' like '%motivo: Corte de luz de 30 min%'
                            from jsonb_array_elements(:'c'::jsonb -> 'items') x where x ->> 'clave' = :'clave'),
  'con motivo: el control queda bien y muestra el motivo');
select pg_temp.verificar(not (:'c'::jsonb -> 'bloqueos' ? 'Horas de Extrusora 545: 30 min más que el ESP32'), 'con motivo: ya no bloquea');
select pg_temp.verificar(pg_temp.error_de('select public.revision_turno_tomar(5)') like 'permission denied%', 'la sesión no toma notas de la IA');
select pg_temp.verificar(pg_temp.error_de(format($$select public.revisor_items_turno(%L)$$, :'t1')) like 'permission denied%', 'revisor_items_turno es solo interna');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_motivo_revisor(%L, %L, 'Corte de luz')$$, :'t1', :'clave')) like 'permission denied%',
  'anon no anota motivos');
reset role;

-- 4. Al cerrar: diferencias guardadas con el motivo, nota pendiente.
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'t1';
select pg_temp.verificar((select estado from public.revision_turno where turno_id = :'t1') = 'pendiente', 'cerrado con diferencias: nota pendiente');
select pg_temp.verificar((select x -> 'revisor' ->> 'motivo' from public.revision_turno r, jsonb_array_elements(r.diferencias) x
                           where r.turno_id = :'t1' and x ->> 'clave' = :'clave') = 'Corte de luz de 30 min, el ESP32 quedó sin energía',
  'las diferencias guardan el motivo del jefe');
select pg_temp.verificar(public.revision_turno_hay_pendientes(), 'hay notas pendientes');

-- 5. Nota de la IA: tomar, error que se reintenta, guardar y alarma.
select public.revision_turno_tomar(5) as lote \gset
select pg_temp.verificar(jsonb_array_length(:'lote'::jsonb) = 1 and (:'lote'::jsonb -> 0 ->> 'linea') = 'Harina 545'
                         and jsonb_array_length(:'lote'::jsonb -> 0 -> 'controles') = 2 and (:'lote'::jsonb -> 0 ->> 'jefe') = 'Jefe 545',
  'tomar: línea, jefe y los dos controles');
select pg_temp.verificar(position(:'t1' in :'lote') > 0 and position(:'pro' in :'lote') = 0, 'tomar: no manda el usuario que anotó el motivo');
select pg_temp.verificar((select intentos from public.revision_turno where turno_id = :'t1') = 1, 'tomar cuenta un intento');
select public.revision_turno_error(:'t1', 'La IA está saturada');
select pg_temp.verificar((select estado = 'pendiente' and error = 'La IA está saturada' from public.revision_turno where turno_id = :'t1'), 'un error con intentos libres se reintenta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.revision_turno_guardar(%L, ' ', 'm', 1, 1, 0)$$, :'t1')) = 'La nota de la IA llegó vacía.', 'nota vacía');
select public.revision_turno_guardar(:'t1', 'Horas de Extrusora 545 con 30 min de más frente al ESP32; el jefe lo explica por un corte de luz.', 'claude-opus-5-5', 900, 120, 0.006);
select pg_temp.verificar((select estado = 'hecha' and error is null and redactada_en is not null from public.revision_turno where turno_id = :'t1'), 'nota guardada');
select pg_temp.verificar((select count(*) from public.turnos_alarmas_fuentes() f where f.tipo = 'turno_con_diferencias' and f.ref_id = :'t1') = 1,
  'alarma «turno con diferencias» mientras no se aprueba');
update public.turnos_planta set estado = 'aprobado', aprobado_en = now() where id = :'t1';
select pg_temp.verificar((select count(*) from public.turnos_alarmas_fuentes() f where f.tipo = 'turno_con_diferencias' and f.ref_id = :'t1') = 0,
  'aprobado: la alarma se cierra');

-- 6. Sin diferencias: no se consulta a la IA (otro turno de la línea; con la fecha del día anterior para no repetir).
select date_trunc('minute', now()) - interval '2 hours' as desde2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin,
                                  duracion_unica, marcha_desde)
values (:'lin', (now() at time zone 'America/La_Paz')::date - 1, :'pl', :'jefe', :'desde2', 'abierto', :'pro', '00:00', '23:59', true, :'desde2')
returning id as t2 \gset
delete from public.iot_paradas where equipo_id = :'maq';
update public.iot_telemetry_minute set muestras_marcha = 12 where equipo_id = :'maq' and minuto >= :'desde2';
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas) values (:'t2', :'maq', 2);
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'t2';
select pg_temp.verificar((select estado from public.revision_turno where turno_id = :'t2') = 'sin_diferencias', 'sin diferencias: no hay nota que redactar');
select pg_temp.verificar(not public.revision_turno_hay_pendientes(), 'no quedan pendientes');

update public.controles_produccion set activo = false where clave = 'revisor_turno';
