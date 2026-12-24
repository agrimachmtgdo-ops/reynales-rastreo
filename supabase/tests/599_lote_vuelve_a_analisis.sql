-- Un lote de harina liberado que recibe producción de otro turno vuelve a análisis; una corrección no quita la liberación.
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

insert into auth.users (email) values ('adm599@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro599@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab599@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 599', 'terminado', 'HW', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 599', 'materia_prima', 'SW') returning id as psoya \gset

-- Solo cuenta lo de esta prueba: los motivos HIS-EXT de otras pruebas se apagan y se restauran al final.
create temp table his_activos_599 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_599);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 599', '5991', true) as jefe \gset
reset role;

-- ===========================================================================
-- Línea con una extrusora de 1.000 kg/h y factor 1,00; silo de 90.000 kg.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_reanalisis_prueba', 'Harina 599', 599, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 599', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-599-1', 'Harina 599 uno', 90000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-599-2', 'Harina 599 dos', 17000, :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre) values ('SV-599', 'Soya 599') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SV-599-A', current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);

select (now() at time zone 'America/La_Paz')::date - 2 as ayer \gset

-- 1 · Primer turno del día: crea el lote; Calidad lo analiza y libera.
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T1-599', '03:00', '09:00', 1, :'lin') returning id as p1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p1', :'jefe', (:'ayer'::date + time '03:00') at time zone 'America/La_Paz', 'abierto', :'tab', '03:00', '09:00') returning id as t1 \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) select :'t1', id, 6, 'manual' from public.equipos_planta where linea_id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '5991', null, '[]'::jsonb) as c \gset
reset role;
select lote_id as lote from public.eventos_turno where turno_id = :'t1' and tipo = 'llenado' and anulado_en is null \gset
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'en_produccion', 'el lote del primer turno nace en producción');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_analisis(:'lote', 'laboratorio', ('{"laboratorio":"Lab 599","numero_informe":"599-1","fecha_muestra":"' || :'ayer' || '","valores":{}}')::jsonb) as a1 \gset
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599', null);
reset role;
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'liberado', 'liberado con su análisis');

-- 2 · Recalcular el turno ya cerrado no es producto nuevo: sigue liberado.
update public.horas_efectivas_turno set horas = 5.5 where turno_id = :'t1';
select public.asentar_estimado_turno(:'t1', true) as r \gset
update public.horas_efectivas_turno set horas = 6 where turno_id = :'t1';
select public.asentar_estimado_turno(:'t1', true) as r \gset
select kg as kg1 from public.eventos_turno where turno_id = :'t1' and tipo = 'llenado' and anulado_en is null \gset
select pg_temp.verificar(:kg1 = 6000 and (select count(*) > 1 from public.eventos_turno where turno_id = :'t1' and tipo = 'llenado') and (select estado from public.lotes_producidos where id = :'lote') = 'liberado', 'una corrección del mismo turno cerrado conserva la liberación');

-- 3 · Otro turno suma al mismo lote: vuelve a análisis solo, con su motivo y sin tocar los kilos.
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T2-599', '09:00', '15:00', 2, :'lin') returning id as p2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p2', :'jefe', (:'ayer'::date + time '09:00') at time zone 'America/La_Paz', 'abierto', :'tab', '09:00', '15:00') returning id as t2 \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) select :'t2', id, 6, 'manual' from public.equipos_planta where linea_id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefe', '5991', null, '[]'::jsonb) as c \gset
reset role;
select pg_temp.verificar((select lote_id = :'lote' from public.eventos_turno where turno_id = :'t2' and tipo = 'llenado' and anulado_en is null), 'el segundo turno suma al mismo lote');
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'en_analisis', 'el lote liberado vuelve a análisis');
select pg_temp.verificar((select automatico and estado_anterior = 'liberado' and motivo = 'Recibió 6.000 kg de producción después de liberado'
                            from public.cambios_estado_lote where lote_id = :'lote' order by creado_en desc limit 1), 'queda en el historial con los kilos agregados');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'lote') = :kg1 + 6000, 'el saldo no cambia por el estado');

-- 4 · Con el análisis anterior no se libera; con uno nuevo, sí.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L, null)', :'lote', 'liberar', 'Intento 599')) like '%falta informe de laboratorio con muestra desde el%',
                         'el análisis anterior no cubre lo agregado');
select public.registrar_analisis(:'lote', 'laboratorio', ('{"laboratorio":"Lab 599","numero_informe":"599-V","fecha_muestra":"' || (:'ayer'::date - 1) || '","valores":{}}')::jsonb) as av \gset
select public.registrar_analisis(:'lote', 'laboratorio', '{"laboratorio":"Lab 599","numero_informe":"599-S","valores":{}}'::jsonb) as asf \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L, null)', :'lote', 'liberar', 'Intento 599')) like '%falta informe de laboratorio%',
                         'un informe cargado hoy con muestra anterior, o sin fecha de muestra, no sirve');
select public.registrar_analisis(:'lote', 'planta', '{"valores":{}}'::jsonb) as apl \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L, null)', :'lote', 'liberar', 'Intento 599')) like '%falta informe de laboratorio%',
                         'un control de planta no reemplaza al informe de laboratorio');
select pg_temp.verificar(not public.lotes_bloquear_no_liberado(), 'todo esto con el bloqueo general de Calidad apagado');
select public.registrar_analisis(:'lote', 'laboratorio', ('{"laboratorio":"Lab 599","numero_informe":"599-2","fecha_muestra":"' || :'ayer' || '","valores":{}}')::jsonb) as a2 \gset
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599 bis', null);
select pg_temp.verificar((select count(*) = 0 from public.requisitos_liberar(:'lote') where requisito like 'Controles posteriores%'), 'liberado de nuevo: ya no queda producción sin analizar');
reset role;
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'liberado', 'se libera con el análisis nuevo');

-- 5 · Retenido por «Crudo» y con producción agregada mientras tanto: al resolverlo no vuelve directo a liberado.
update public.productos set control_rojo_fenol = true where id = :'prod';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_rojo_fenol(:'lote', 'crudo', '{}', null) as rf \gset
reset role;
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T3-599', '15:00', '21:00', 3, :'lin') returning id as p3 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p3', :'jefe', (:'ayer'::date + time '15:00') at time zone 'America/La_Paz', 'abierto', :'tab', '15:00', '21:00') returning id as t3 \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) select :'t3', id, 6, 'manual' from public.equipos_planta where linea_id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t3', :'jefe', '5991', null, '[]'::jsonb) as c \gset
reset role;
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'retenido', 'la producción agregada no levanta una retención');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_rojo_fenol(:'lote', 'adecuado', '{}', null) as rf \gset
reset role;
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'en_analisis', 'resuelto el «Crudo», espera el análisis de lo agregado');

-- 6 · Varias incorporaciones parciales del mismo turno con análisis y liberaciones intermedias: cuenta la ÚLTIMA.
create function pg_temp.llenar(p_turno uuid, p_lote uuid, p_kg numeric, p_parcial boolean) returns void language plpgsql as $$
begin
  update public.eventos_turno set anulado_en = now(), motivo_anulacion = 'Recalculado 599' where turno_id = p_turno and lote_id = p_lote and tipo = 'llenado' and anulado_en is null;
  insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, detalle)
  select p_turno, gen_random_uuid(), 'llenado', p_kg, l.silo_id, l.id, l.producto_id, true, true, jsonb_build_array(jsonb_build_object('parcial', p_parcial))
    from public.lotes_producidos l where l.id = p_lote;
end $$;
create function pg_temp.analizar(p_lote uuid, p_dia date, p_fenol boolean default true) returns void language plpgsql as $$
begin
  perform public.registrar_analisis(p_lote, 'laboratorio', jsonb_build_object('laboratorio', 'Lab 599', 'fecha_muestra', p_dia, 'valores', '{}'::jsonb));
  if p_fenol then perform public.registrar_rojo_fenol(p_lote, 'adecuado', '{}', null); end if;
end $$;
create function pg_temp.puede(p_lote uuid) returns boolean language sql as $$ select not exists (select 1 from public.requisitos_liberar(p_lote) where not cumple and not exige_motivo) $$;
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T4-599', '21:00', '22:00', 4, :'lin') returning id as p4 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p4', :'jefe', now() - interval '20 hours', :'jefe', now() - interval '18 hours', 'cerrado', :'tab', '21:00', '22:00') returning id as t4 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.analizar(:'lote', :'ayer', false);
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599 ter', null);
select pg_temp.llenar(:'t4', :'lote', 1000, true);
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'en_analisis', 'llenado parcial de otro turno: vuelve a análisis');
select pg_temp.analizar(:'lote', :'ayer', false);
select pg_temp.verificar(not pg_temp.puede(:'lote'), 'con informe nuevo pero rojo fenol anterior, no se libera');
select public.registrar_rojo_fenol(:'lote', 'adecuado', '{}', null) as rf \gset
select pg_temp.verificar(pg_temp.puede(:'lote'), 'con informe y rojo fenol posteriores, se puede liberar');
select pg_temp.llenar(:'t4', :'lote', 2500, true);
select pg_temp.verificar(not pg_temp.puede(:'lote'), 'segunda incorporación parcial: el análisis intermedio ya no la cubre');
select pg_temp.verificar((select kg = 2500 and desde = (select max(registrado_en) from public.eventos_turno where turno_id = :'t4' and anulado_en is null)
                            from public.lote_agregado_tras_liberar(:'lote')), 'la hora exigida es la de la última incorporación, no la primera');
select pg_temp.analizar(:'lote', :'ayer');
select pg_temp.llenar(:'t4', :'lote', 2500, true);
select pg_temp.verificar(pg_temp.puede(:'lote'), 'recalcular el parcial sin sumar kilos conserva el análisis');
select pg_temp.llenar(:'t4', :'lote', 6000, false);
select pg_temp.verificar(not pg_temp.puede(:'lote'), 'el cierre suma más: hace falta otro análisis');
select pg_temp.analizar(:'lote', :'ayer');
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599 final', null);
select pg_temp.llenar(:'t4', :'lote', 6600, false);
select pg_temp.llenar(:'t4', :'lote', 5400, false);
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'liberado', 'correcciones del turno cerrado, hacia arriba y hacia abajo: conserva la liberación');
-- Retenido a mano y con producción agregada: sigue retenido y exige lo mismo para liberarse.
select public.decidir_lote(:'lote', 'retener', 'Retención 599', null);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T5-599', '22:00', '23:00', 5, :'lin') returning id as p5 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p5', :'jefe', now() - interval '20 hours', :'jefe', now() - interval '18 hours', 'cerrado', :'tab', '22:00', '23:00') returning id as t5 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.llenar(:'t5', :'lote', 3000, false);
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'retenido' and not pg_temp.puede(:'lote'), 'el lote retenido sigue retenido y tampoco se libera con análisis anteriores');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L, null)', :'lote', 'liberar', 'Intento 599')) like 'Para liberar falta:%', 'ni con motivo escrito');

-- 7 · Lote analizado y aún sin liberar que recibe otro turno: el informe anterior tampoco alcanza.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HW-599-7', :'ayer', 'granel', 'en_produccion', 'produccion', 'terminado', 9000, :'x1') returning id as l7 \gset
select pg_temp.llenar(:'t4', :'l7', 3000, false);
select pg_temp.analizar(:'l7', :'ayer');
select pg_temp.verificar(pg_temp.puede(:'l7'), 'analizado después de su único turno: se puede liberar');
select pg_temp.llenar(:'t5', :'l7', 6000, false);
select pg_temp.verificar(not pg_temp.puede(:'l7'), 'nunca liberado: lo que entra después del informe exige otro');

-- 8 · Trazabilidad: ningún análisis, prueba, movimiento ni cambio de estado se borra.
select pg_temp.verificar((select count(*) from public.cambios_estado_lote where lote_id = :'lote' and motivo like 'Recibió % kg de producción después de liberado') = 2
                         and (select count(*) from public.analisis_lote where lote_id = :'lote') = 9
                         and (select count(*) from public.eventos_turno where lote_id = :'lote' and tipo = 'llenado' and anulado_en is not null) >= 6,
                         'el historial conserva análisis, llenados anulados y cambios de estado');

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.lote_agregado_tras_liberar(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.lote_agregado_tras_liberar(uuid)', 'execute'), 'permisos: el cálculo es interno');

update public.motivos_planta set activo = true where id in (select id from his_activos_599);
