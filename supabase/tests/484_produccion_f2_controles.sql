-- Producción · Fase 2: umbrales, hora real de los eventos, alertas del turno, aprobación por otra persona,
-- parte diario con las reglas del turno, cierre del día tras el último turno y con tolerancia, soya en cuarentena.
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

insert into auth.users (email) values ('adm484@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro484@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab484@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 484', 'terminado', 'YD', true, 90) returning id as prod \gset
-- Línea por turno con capacidad 1.000 kg/h; turno de 8 h.
insert into public.lineas_planta (codigo, nombre, orden, producto_id, registro_consumo, capacidad_kg_h)
values ('soya_fase_dos', 'Soya por turno 484', 484, :'prod', 'turno', 1000) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('P484', '06:00', '14:00', 1, :'lin') returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Q484', '14:00', '22:00', 2, :'lin') returning id as pl2 \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-484', 'Silo soya 484', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-484-A', :'hoy'::date - 5, 'granel', 'liberado', 50000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'la', 'recepcion', 50000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YD-484', :'hoy', 'saco_50', 'liberado', 20000, 400) returning id as lote \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 484', '4841', true) as jefe \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'hoy', :'pl', :'jefe', now() - interval '6 hours', 'abierto', :'tab', '06:00', '14:00') returning id as ta \gset

-- 1. Umbrales: nacen con su valor y apagados; solo el administrador los cambia, con motivo.
select pg_temp.verificar((select count(*) = 9 and bool_and(not activo) from public.controles_produccion where fase = 2), 'los nueve controles de la fase 2 nacen apagados');
select pg_temp.verificar(public.control_valor('turno_duracion_max_h', 0) = 14 and public.control_valor('no_existe', 7) = 7, 'cada umbral tiene su valor y uno que no existe usa el de respaldo');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_valor_control_produccion('turno_duracion_max_h', 12, 'Prueba de producción')$q$) like 'Solo el administrador%', 'producción no cambia umbrales');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_valor_control_produccion('turno_duracion_max_h', 12, 'x')$q$) like '%motivo%', 'el cambio de umbral pide motivo');
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_valor_control_produccion('aprobacion_otra_persona', 3, 'Prueba sin valor')$q$) like '%no lleva un valor%', 'un interruptor sin umbral no acepta valor');
select pg_temp.verificar((public.fijar_valor_control_produccion('turno_duracion_max_h', 12, 'Turnos de 12 h como máximo') ->> 'estado') = 'ok', 'el administrador cambia el umbral');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.controles_produccion_lista()) c where c ->> 'clave' = 'turno_duracion_max_h' and (c ->> 'valor')::numeric = 12 and c ->> 'unidad' = 'h'
                          and (c -> 'ultimo' ->> 'valor')::numeric = 12), 'la lista muestra el valor, la unidad y el último cambio');
reset role;

-- 2. Hora real y hora de carga.
select to_char((now() - interval '3 hours') at time zone 'America/La_Paz', 'HH24:MI') as hace3 \gset
select to_char((now() - interval '8 hours') at time zone 'America/La_Paz', 'HH24:MI') as hace8 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 3000, 'hora_real', :'hace3')) ->> 'evento_id' as e1 \gset
select public.registrar_evento_turno(:'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 4000)) ->> 'evento_id' as e2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L)', :'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Prueba', 'hora_real', '25:10'))) like '%09:15%', 'una hora real mal escrita se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L)', :'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Prueba', 'hora_real', :'hace8'))) like '%anterior a la apertura%', 'la hora real no va antes de la apertura del turno');
reset role;
select pg_temp.verificar((select abs(extract(epoch from (registrado_en - ocurrido_en)) - 10800) < 120 from public.eventos_turno where id = :'e1'), 'el evento guarda la hora real (hace 3 h) y la hora de carga (ahora)');
select pg_temp.verificar((select ocurrido_en = registrado_en from public.eventos_turno where id = :'e2'), 'sin hora real, la hora real es la de carga');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('eventos_hora_real', true, 'Registros tardíos con nota');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L)', :'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 3000, 'hora_real', :'hace3'))) like '%tardío%', 'con el control encendido, un registro tardío pide nota');
select public.registrar_evento_turno(:'ta', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'silo_id', :'silo', 'clase', 'materia_prima', 'kg', 3000, 'hora_real', :'hace3', 'nota', 'Se cayó la red de la tableta')) ->> 'estado' as e3 \gset
select pg_temp.verificar(:'e3' = 'ok', 'con nota, el registro tardío entra');
reset role;

-- 3. Alertas: consumo 10.000 kg > 1.000 kg/h × 8 h × 1,10 = 8.800; dos registros cargados 3 h tarde.
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
values (:'ta', gen_random_uuid(), 'envasado', 9800, :'prod', 'saco_50', 196, :'lote', :'jefe', :'tab');
set session_replication_role = origin;
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'ta';
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.alertas_turno(:'ta') as al \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a where a ->> 'clave' = 'turno_capacidad_margen_pct' and a ->> 'texto' like '%10.000 kg%8.800 kg%'), 'alerta de consumo sobre la capacidad');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a where a ->> 'clave' = 'eventos_hora_real' and a ->> 'texto' like '2 registros%'), 'alerta de registros cargados tarde');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'al'::jsonb -> 'alertas') a where a ->> 'clave' like 'turno_duracion%'), 'un turno de 6 h no tiene alerta de duración');
select pg_temp.verificar((:'al'::jsonb ->> 'pide_motivo')::boolean, 'con su control encendido, la alerta pide motivo');

-- 4. Aprobar: con la alerta encendida, solo con motivo.
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'ta')) like '%registros cargados tarde%escriba el motivo%', 'sin motivo no se aprueba un turno con alertas');
select public.aprobar_turno(:'ta', 'La red se cayó y la tolva estaba al tope');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_fuera_tolerancia and motivo_aprobacion like 'La red%' from public.turnos_planta where id = :'ta'), 'aprobado con motivo y marcado fuera de tolerancia');
select pg_temp.verificar((select motivo like 'Alertas: %' from public.turnos_historial where turno_id = :'ta' and accion = 'aprobado_con_motivo'), 'el historial guarda las alertas con el motivo');

-- 5. Aprueba otra persona; duración; parte diario (en una fecha sin otros turnos).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
values (:'lin', date '2031-03-04', :'pl2', :'jefe', now() - interval '16 hours', 'cerrado', now() - interval '1 hour', :'jefe', :'adm', '14:00', '22:00') returning id as tb \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.alertas_turno(:'tb') -> 'alertas') a where a ->> 'clave' = 'turno_duracion_max_h' and a ->> 'texto' like '%15,0 h (máximo 12 h)%'), 'un turno de 15 h pasa el máximo de 12 h');
select pg_temp.verificar(not (public.alertas_turno(:'tb') ->> 'pide_motivo')::boolean, 'con el control de duración apagado, la alerta solo avisa');
select public.fijar_control_produccion('aprobacion_otra_persona', true, 'Cada turno lo aprueba otra persona');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'tb', 'Aprobación propia de prueba')) like '%lo aprueba otra persona%', 'con el control encendido, ni el administrador aprueba lo que registró');
select public.fijar_control_produccion('parte_diario_mismas_reglas', true, 'Mismas reglas en el parte');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de($q$select public.aprobar_parte_diario(date '2031-03-04', '{}', '{}')$q$) like '%fuera de tolerancia o tiene alertas%', 'el parte diario no aprueba un turno fuera de tolerancia');
reset role;
select pg_temp.verificar((select estado = 'cerrado' from public.turnos_planta where id = :'tb'), 'el turno sigue por aprobar');

-- 6. Cierre del día después del último turno.
insert into public.lineas_planta (codigo, nombre, orden, producto_id, registro_consumo, cierre_dia_desde, tolerancia_dia_pct, rendimiento_min_pct, rendimiento_max_pct)
values ('soya_dia_dos', 'Soya por día 484', 485, :'prod', 'dia', :'hoy'::date - 10, 1.5, 80, 95) returning id as lind \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D484', '06:00', '14:00', 1, :'lind'), ('N484', '22:00', '06:00', 2, :'lind');
select pg_temp.verificar(public.fin_ultimo_turno(:'lind', :'hoy') = (((:'hoy'::date + 1) + time '06:00') at time zone 'America/La_Paz'), 'el último turno cruza la medianoche: termina mañana a las 06:00');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('cierre_dia_tras_ultimo_turno', true, 'Cierre después del último turno');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid())', :'lind', :'hoy', :'silo', '[]', :'jefe', '4841'))
  like 'El último turno del día termina%06:00%', 'el cierre de hoy espera al fin del último turno');
reset role;

-- 7. Aprobar el cierre del día con tolerancia: 300 kg sin explicar de 10.000 = 3 % > 1,5 %; rendimiento 9.000/10.000 = 90 % (en rango).
insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, salida_kg, consumo_medido_kg, consumo_fuente, merma_no_explicada_kg, registrado_por)
values (gen_random_uuid(), :'lind', :'hoy'::date - 1, :'silo', :'jefe', 9000, 9700, 10000, 'tolva', 300, :'tab') returning id as cierre \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('cierre_dia_tolerancia', true, 'Cierre del día con tolerancia');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_cierre_dia(%L)', :'cierre')) like 'Merma no explicada 3%tolerancia del día 1,5%motivo%', 'merma no explicada sobre la tolerancia pide motivo');
select public.aprobar_cierre_dia(:'cierre', 'Humedad del lote más alta que lo anotado');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and motivo_aprobacion like 'Humedad%' from public.cierres_dia_planta where id = :'cierre'), 'el cierre se aprueba con su motivo');

-- 8. Soya en cuarentena hasta laboratorio.
select id as t_soya from public.tipos_proveedor where recepcion = 'materia_prima' order by orden limit 1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('mp_cuarentena_laboratorio', true, 'Soya en cuarentena hasta laboratorio');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select public.guardar_proveedor(null, '{"codigo":"PR-484","nombre":"Productor 484"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'mp', 'silo_id', :'silo', 'codigo', 'RS-484',
  'placa', '4844-AAA', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 13, 'impurezas_pct', 1)) as rec \gset
reset role;
select pg_temp.verificar((select l.estado = 'en_analisis' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'rec'), 'con el control encendido, la soya recibida queda en análisis');

-- Todo apagado al final.
update public.controles_produccion set activo = false where fase = 2;
