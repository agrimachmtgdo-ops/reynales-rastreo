-- Auditoría del módulo de turnos (19-dic) · Fase A: sin horas no entra producción al stock, horas vacías no vuelven al
-- horario, horas y marcha de un turno cerrado solo en corrección (con historial), cierre con horas en una sola operación
-- y horas del sensor por turno.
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
  return '';
exception when others then return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;
grant execute on function pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm548@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab548@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select coalesce((select activo from public.controles_produccion where clave = 'cierre_con_datos_reales'), false) as control_antes \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 548', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 548', 'materia_prima', 'SZ') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 548', 'materia_prima', 'AZ') returning id as padit \gset
create temp table his_activos_548 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_548);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 548', '5481', true) as jefe \gset
reset role;

insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_auditoria_turnos_a', 'Harina 548', 548, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 548', 1000) returning id as ea \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('HZ-548', 'Harina 548', 200000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre) values ('SZ-548', 'Soya 548') returning id as ssy \gset
insert into public.silos (codigo, nombre, producto_id) values ('AZ-548', 'Aditivo 548', :'padit') returning id as sad \gset
update public.lineas_planta set silo_llenado_id = :'ya', silo_materia_prima_id = :'ssy', silos_aditivos = array[:'sad'::uuid] where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-548-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z548', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('W548', '18:00', '06:00', 2, :'lin') returning id as pl2 \gset
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';

-- Turno cargado tarde (cerrado, en corrección) sin horas.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id,
                                  abierto_por, hora_inicio, hora_fin, registro_tardio, correccion_hasta)
values (:'lin', current_date - 2, :'pl', :'jefe', ((current_date - 2) + time '06:00') at time zone 'America/La_Paz', 'cerrado',
        ((current_date - 2) + time '18:00') at time zone 'America/La_Paz', :'jefe', :'tab', '06:00', '18:00', true,
        now() + interval '2 hours') returning id as t1 \gset

-- 1. Sin horas no entra producción al stock.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.asentar_estimado(:'t1') as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'faltan_horas')::boolean
    and not exists (select 1 from public.eventos_turno where turno_id = :'t1' and asiento_estimado and anulado_en is null),
  'sin horas anotadas el turno no se asienta (no se supone el horario)');

-- 2. Horas vacías ya no vuelven al horario.
set role authenticated;
select pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L::jsonb)', :'t1',
  jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', ''))::text)) as e2 \gset
reset role;
select pg_temp.verificar(:'e2' like 'Escriba las horas de Extrusora 548%', 'horas vacías: se piden, no se supone el horario');

-- 3. En corrección se anotan, se asienta con ellas y queda en el historial.
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t1', jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '6'))) ->> 'cambios' as c3 \gset
reset role;
select pg_temp.verificar((select sum(kg) from public.eventos_turno where turno_id = :'t1' and tipo = 'llenado' and asiento_estimado and anulado_en is null) = 6000,
  'con 6 h anotadas entran 6.000 kg al silo');
select pg_temp.verificar(:'c3' = '1' and exists (select 1 from public.turnos_historial where turno_id = :'t1' and accion = 'horas'
    and motivo = 'Extrusora 548: sin anotar → 6 h'), 'el historial guarda el cambio de horas');

-- 4. Terminada la corrección, horas y marcha no se cambian sin devolverlo.
update public.turnos_planta set correccion_hasta = now() - interval '1 minute' where id = :'t1';
set role authenticated;
select pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L::jsonb)', :'t1',
  jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '12'))::text)) as e4 \gset
select pg_temp.error_de(format('select public.fijar_marcha_turno(%L, %L::time)', :'t1', '07:00')) as e5 \gset
reset role;
select pg_temp.verificar(:'e4' like 'El turno ya está cerrado: las horas se cambian solo en corrección%'
    and (select horas from public.horas_efectivas_turno where turno_id = :'t1' and equipo_id = :'ea') = 6,
  'turno cerrado fuera de corrección: las horas no cambian');
select pg_temp.verificar(:'e5' like 'El turno ya está cerrado: la hora de marcha se cambia solo en corrección%',
  'turno cerrado fuera de corrección: la marcha no cambia');

-- 5. «Asentar» no toca un turno aprobado.
set session_replication_role = replica;
update public.turnos_planta set estado = 'aprobado', aprobado_por = :'adm', aprobado_en = now() where id = :'t1';
set session_replication_role = origin;
set role authenticated;
select pg_temp.error_de(format('select public.asentar_estimado(%L)', :'t1')) as e6 \gset
reset role;
select pg_temp.verificar(:'e6' like 'El turno ya está aprobado%', 'un turno aprobado no se vuelve a asentar');

-- 6. Cerrar con horas: PIN incorrecto o cierre que falla no dejan nada guardado.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', current_date - 1, :'pl2', :'jefe', ((current_date - 1) + time '18:00') at time zone 'America/La_Paz', 'abierto',
        :'tab', '18:00', '06:00') returning id as t2 \gset
set role authenticated;
select public.cerrar_turno_con_horas(:'t2', :'jefe', '0000', null, '[]'::jsonb, gen_random_uuid(), null, false, null,
  jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '5'))) ->> 'estado' as p1 \gset
reset role;
select pg_temp.verificar(:'p1' = 'pin_incorrecto' and not exists (select 1 from public.horas_efectivas_turno where turno_id = :'t2'),
  'PIN incorrecto: las horas no se guardan');
set role authenticated;
select pg_temp.error_de(format('select public.cerrar_turno_con_horas(%L, %L, %L, null, %L::jsonb, gen_random_uuid(), null, false, null, %L::jsonb)',
  :'t2', :'jefe', '5481', '[]', jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '5'))::text)) as e7 \gset
reset role;
select pg_temp.verificar(:'e7' like 'Falta el peso real de Aditivo 548%'
    and not exists (select 1 from public.horas_efectivas_turno where turno_id = :'t2')
    and (select estado = 'abierto' from public.turnos_planta where id = :'t2'),
  'el cierre que falla deshace también las horas');
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase) values (:'t2', gen_random_uuid(), 'consumo', 250, :'sad', 'aditivo');
set role authenticated;
select public.cerrar_turno_con_horas(:'t2', :'jefe', '5481', null, '[]'::jsonb, gen_random_uuid(), null, false, null,
  jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '5'))) ->> 'estado' as p2 \gset
select pg_temp.error_de(format('select public.cerrar_turno_con_horas(%L, %L, %L, null, %L::jsonb, gen_random_uuid(), null, false, null, %L::jsonb)',
  :'t2', :'jefe', '5481', '[]', jsonb_build_array(jsonb_build_object('equipo_id', :'ea', 'horas', '11'))::text)) as e8 \gset
reset role;
select pg_temp.verificar(:'p2' = 'ok' and (select estado = 'cerrado' from public.turnos_planta where id = :'t2')
    and (select horas from public.horas_efectivas_turno where turno_id = :'t2' and equipo_id = :'ea') = 5,
  'con PIN y datos completos cierra con las horas anotadas');
select pg_temp.verificar(:'e8' = 'El turno ya está cerrado.'
    and (select horas from public.horas_efectivas_turno where turno_id = :'t2' and equipo_id = :'ea') = 5,
  'un cierre que llega tarde no reescribe las horas');

-- 7. Horas del sensor en el horario del turno.
insert into public.iot_devices (codigo, equipo_id, clave_hash) values ('EXT-548', :'ea', repeat('a', 64));
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s)
select :'ea', ((current_date - 1) + time '18:00') at time zone 'America/La_Paz' + make_interval(mins => g), 12, 12, 0, 1, 60
  from generate_series(0, 89) g;
set role authenticated;
select public.marcha_sensor_turno(:'t2') as s1 \gset
reset role;
select pg_temp.verificar((:'s1'::jsonb -> 0 ->> 'marcha_h')::numeric = 1.5 and (:'s1'::jsonb -> 0 ->> 'turno_h')::numeric = 12,
  'el sensor marca 1,5 h de marcha en el turno de 12 h');

select pg_temp.verificar(not has_function_privilege('anon', 'public.cerrar_turno_con_horas(uuid, uuid, text, text, jsonb, uuid, jsonb, boolean, time, jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.marcha_sensor_turno(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'public.faltan_horas_turno(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'public.asentar_estimado_turno_base(uuid, boolean)', 'execute'),
  'permisos: anon no cierra ni lee el sensor; las funciones internas no se llaman desde la app');

update public.controles_produccion set activo = :'control_antes'::boolean where clave = 'cierre_con_datos_reales';
update public.motivos_planta set activo = true where id in (select id from his_activos_548);
select set_config('request.jwt.claims', '', false) \gset
