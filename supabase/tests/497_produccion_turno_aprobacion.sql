-- Producción · Revisión y aprobación del turno (encargo B): una sola duración, alertas rojas que bloquean
-- (horómetro mayor que el turno, OEE sobre 100 %, balance en rojo), aprobación propia y datos para el costo.
-- Rehace el turno de prueba del 13/12 (harina, 21:42 a 22:03, horómetros 1,0 h y 0,7 h, 1.190 kg al silo).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm497@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro497@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab497@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

-- 1. Interruptores: el del horómetro nace encendido (datos imposibles); los demás, apagados.
select pg_temp.verificar((select activo and valor = 10 from public.controles_produccion where clave = 'aprobar_horometro_imposible'),
  'horómetro mayor que el turno: encendido, tolerancia 10 min (como el cierre en la tableta)');
select pg_temp.verificar((select count(*) = 3 and bool_and(not activo) from public.controles_produccion
                           where clave in ('aprobar_oee_imposible', 'aprobar_balance_fuera', 'aprobacion_propia_sin_rojas')),
  'OEE, balance y aprobación propia: apagados');
select pg_temp.verificar(exists (select 1 from public.controles_produccion_historial where clave = 'aprobar_horometro_imposible' and activo),
  'el encendido de origen queda en el historial');

-- Datos: línea de harina estimada con dos extrusoras con horómetro (1.000 kg/h).
select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 497', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 497', '4971', true) as jefe \gset
reset role;
insert into public.lineas_planta (codigo, nombre, orden, producto_id, capacidad_kg_h, registro_produccion, tolerancia_turno_pct)
values ('harina_aprobacion_b', 'Harina 497', 497, :'prod', 1000, 'estimado', 3) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora - 1', 1000, 130, true) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora - 2', 1000, 130, true) returning id as e2 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Tarde 497', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-497', 'Harina 497', :'prod', :'lin') returning id as sx \gset
insert into public.silos (codigo, nombre) values ('HIS-497', 'Integral 497') returning id as sh \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HZ-497-01', :'ayer', 'granel', 'en_produccion', 'produccion', 'terminado', 1190, :'sx') returning id as lote \gset
insert into public.motivos_planta (tipo, nombre, categoria, parada_tipo) values ('parada', 'Falla 497', 'mecanica', 'no_planificada') returning id as mpar \gset
insert into public.motivos_planta (tipo, nombre, destino) values ('merma', 'Barrido 497', 'descarte') returning id as mmer \gset

-- El turno: abierto 21:42, cerrado 22:03 (21 min). Lo registró la tableta.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, cerrado_en, jefe_cierre_id)
values (:'lin', :'ayer', :'pl', :'jefe', ((:'ayer'::date + time '21:42') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00', null, null)
returning id as t \gset
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, equipo_id, parada_inicio, parada_fin, minutos, registrado_por)
values (:'t', gen_random_uuid(), 'parada', :'mpar', 'no_planificada', :'e2', ((:'ayer'::date + time '21:30') at time zone 'America/La_Paz'),
        ((:'ayer'::date + time '21:45') at time zone 'America/La_Paz'), 15, :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, destino, kg, registrado_por) values (:'t', gen_random_uuid(), 'merma', :'mmer', 'descarte', 40, :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, silo_id, clase, kg, asiento_estimado) values (:'t', gen_random_uuid(), 'consumo', :'sh', 'subproducto', 1226.8, true);
insert into public.eventos_turno (turno_id, uid, tipo, producto_id, silo_id, lote_id, kg, asiento_estimado)
values (:'t', gen_random_uuid(), 'llenado', :'prod', :'sx', :'lote', 1190, true);
insert into public.lecturas_horometro_turno (turno_id, equipo_id, apertura, cierre) values (:'t', :'e1', 1250, 1251), (:'t', :'e2', 980, 980.7);
update public.turnos_planta set estado = 'cerrado', cerrado_en = ((:'ayer'::date + time '22:03') at time zone 'America/La_Paz'), jefe_cierre_id = :'jefe'
 where id = :'t';

-- 2. Una sola duración: 21 min, de la apertura al cierre.
select pg_temp.verificar((select minutos = 21 from public.turnos_planta x, public.periodo_turno_real(x) where x.id = :'t'), 'el turno duró 21 min (apertura a cierre)');

-- 3. OEE con la misma duración: la parada de 21:30 a 21:45 cuenta 3 min (desde la apertura).
select public.oee_turnos(array[:'t']::uuid[]) as o \gset
select pg_temp.verificar((:'o'::jsonb ->> 'real_min')::numeric = 21 and (:'o'::jsonb ->> 'no_planificada_min')::numeric = 3,
  'OEE: 21 min de turno y 3 min de parada (recortada a la apertura)');
select pg_temp.verificar((:'o'::jsonb ->> 'imposible')::boolean and (:'o'::jsonb ->> 'desempeno_pct')::numeric > 100, 'OEE: desempeño sobre 100 % marcado como imposible');

-- 4. Alertas rojas.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.alertas_turno(:'t') as al \gset
reset role;
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a
                                  where a ->> 'clave' = 'aprobar_horometro_imposible' and a ->> 'nivel' = 'rojo' and (a ->> 'bloquea')::boolean
                                    and a ->> 'texto' like '%Extrusora - 1 1,0 h, Extrusora - 2 0,7 h en un turno de 0,35 h (21 min, de 21:42 a 22:03)%'),
  'alerta roja que bloquea: horómetro mayor que el turno');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a
                                  where a ->> 'clave' = 'aprobar_oee_imposible' and a ->> 'nivel' = 'rojo' and not (a ->> 'bloquea')::boolean),
  'alerta roja sin bloqueo: OEE imposible');
select pg_temp.verificar((:'al'::jsonb ->> 'rojas')::int = 2 and (:'al'::jsonb ->> 'bloquea')::boolean and (:'al'::jsonb ->> 'pide_motivo')::boolean,
  'dos alertas rojas, una bloquea, pide motivo');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a where a ->> 'clave' = 'aprobar_balance_fuera'),
  'el balance cuadra: −3 kg (−0,2 %) no es alerta');
select pg_temp.verificar((select a ->> 'nivel' = 'aviso' from jsonb_array_elements(:'al'::jsonb -> 'alertas') a where a ->> 'clave' = 'turno_duracion_min_h'),
  'el turno corto sigue como aviso, con la misma duración');

-- 5. No se aprueba: ni producción, ni el administrador, ni con motivo, ni por otro camino.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'Prueba con motivo')) like 'No se puede aprobar: Horómetro mayor que el turno%',
  'producción no aprueba con el horómetro imposible, ni con motivo');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'PRUEBA DE REGISTRO GUIADA')) like 'No se puede aprobar: Horómetro%',
  'el administrador tampoco');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.turnos_planta set estado = %L where id = %L', 'aprobado', :'t')) like 'No se puede aprobar el turno Harina 497 · Tarde 497%Horómetro%',
  'el disparador frena cualquier otro camino (parte diario, cierre del día)');
select pg_temp.verificar((select estado = 'cerrado' from public.turnos_planta where id = :'t'), 'el turno sigue por aprobar');

-- 6. Con el bloqueo apagado, la alerta roja pide motivo.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_horometro_imposible', false, 'Prueba 497: apagar') is not null as fijado \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'t')) like '%escriba el motivo para aprobar%',
  'apagado: sin motivo no se aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_horometro_imposible', true, 'Prueba 497: encender') is not null as fijado \gset
reset role;

-- 7. Corregido el horómetro (0,3 h y 0,2 h): queda el OEE imposible (1.190 kg en 18 min de marcha).
update public.lecturas_horometro_turno set cierre = apertura + 0.3 where turno_id = :'t' and equipo_id = :'e1';
update public.lecturas_horometro_turno set cierre = apertura + 0.2 where turno_id = :'t' and equipo_id = :'e2';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_oee_imposible', true, 'Prueba 497: encender OEE') is not null as fijado \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'Con motivo')) like 'No se puede aprobar: OEE imposible: desempeño%',
  'OEE encendido: no se aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_oee_imposible', false, 'Prueba 497: apagar OEE') is not null as fijado \gset
reset role;

-- 8. Aprobación propia: con el interruptor encendido, quien registró no aprueba con alertas rojas.
update public.turnos_planta set abierto_por = :'adm' where id = :'t';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobacion_propia_sin_rojas', true, 'Prueba 497: encender propia') is not null as fijado \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'Aprobación propia')) like 'Usted registró este turno y tiene alertas rojas%',
  'aprobación propia con alertas rojas: no');
select public.fijar_control_produccion('aprobacion_propia_sin_rojas', false, 'Prueba 497: apagar propia') is not null as fijado \gset
reset role;
update public.turnos_planta set abierto_por = :'tab' where id = :'t';

-- 9. Datos para el costo: horas reales, paradas recortadas, horómetro y kg por hora con la salida al silo.
select public.datos_costo_turnos(array[:'t']::uuid[]) as dc \gset
select pg_temp.verificar((:'dc'::jsonb ->> 'horas_turno')::numeric = 0.35 and (:'dc'::jsonb ->> 'minutos_parada')::numeric = 3
                         and (:'dc'::jsonb ->> 'horas_efectivas')::numeric = 0.30, 'costo: 0,35 h de turno, 3 min de parada, 0,30 h efectivas');
select pg_temp.verificar((:'dc'::jsonb ->> 'horas_horometro')::numeric = 0.5 and (:'dc'::jsonb ->> 'salida_kg')::numeric = 1190
                         and (:'dc'::jsonb ->> 'kg_h_efectivo')::numeric = round(1190 / 0.3, 1), 'costo: 0,5 h de horómetro, 1.190 kg al silo, kg por hora efectiva');
select pg_temp.verificar((:'dc'::jsonb ->> 'horas_programadas')::numeric = 12, 'costo: las horas programadas siguen siendo las de la plantilla');

-- 10. Con la alerta roja sin bloqueo, producción aprueba con motivo y queda en el historial.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_turno(:'t', 'Capacidad de la línea por revisar');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_fuera_tolerancia from public.turnos_planta where id = :'t'), 'aprobado con motivo');
select pg_temp.verificar((select motivo like 'Alertas: OEE imposible%Capacidad de la línea por revisar' from public.turnos_historial where turno_id = :'t' and accion = 'aprobado_con_motivo'),
  'el historial guarda la alerta roja y el motivo');

-- 11. Balance en rojo (línea pesada): entró 1.000 kg, salió 100 kg de merma.
insert into public.lineas_planta (codigo, nombre, orden, capacidad_kg_h, tolerancia_turno_pct) values ('soya_aprobacion_b', 'Soya 497', 498, null, 3) returning id as lin2 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 497', '07:00', '15:00', 1, :'lin2') returning id as pl2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin2', :'ayer', :'pl2', :'jefe', ((:'ayer'::date + time '07:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '07:00', '15:00')
returning id as t2 \gset
insert into public.eventos_turno (turno_id, uid, tipo, silo_id, clase, kg, asiento_estimado) values (:'t2', gen_random_uuid(), 'consumo', :'sh', 'materia_prima', 1000, true);
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, destino, kg, registrado_por) values (:'t2', gen_random_uuid(), 'merma', :'mmer', 'descarte', 100, :'tab');
update public.turnos_planta set estado = 'cerrado', cerrado_en = ((:'ayer'::date + time '15:00') at time zone 'America/La_Paz'), jefe_cierre_id = :'jefe' where id = :'t2';
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.alertas_rojas_turno_interna(:'t2')) a
                                  where a ->> 'clave' = 'aprobar_balance_fuera' and a ->> 'texto' like 'Balance en rojo: diferencia +90,0 %%rojo desde ±5,0 %%'),
  'balance en rojo: +90 %, rojo desde ±5 %');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_balance_fuera', true, 'Prueba 497: encender balance') is not null as fijado \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t2', 'Con motivo')) like 'No se puede aprobar: Balance en rojo%',
  'balance encendido: no se aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('aprobar_balance_fuera', false, 'Prueba 497: apagar balance') is not null as fijado \gset
reset role;

-- 12. Permisos: las funciones internas no se llaman desde fuera.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.alertas_rojas_turno_interna(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.alertas_rojas_turno_interna(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.periodo_turno_real(public.turnos_planta)', 'execute')
  and not has_function_privilege('anon', 'public.alertas_turno(uuid)', 'execute'), 'funciones internas cerradas');
