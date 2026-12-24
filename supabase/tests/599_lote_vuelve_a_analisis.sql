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
select public.registrar_analisis(:'lote', 'laboratorio', '{"laboratorio":"Lab 599","numero_informe":"599-1","valores":{}}'::jsonb) as a1 \gset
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
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, %L, null)', :'lote', 'liberar', 'Intento 599')) like '%Análisis posterior a la producción agregada%',
                         'el análisis anterior no cubre lo agregado');
select public.registrar_analisis(:'lote', 'laboratorio', '{"laboratorio":"Lab 599","numero_informe":"599-2","valores":{}}'::jsonb) as a2 \gset
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599 bis', null);
select pg_temp.verificar((select count(*) = 0 from public.requisitos_liberar(:'lote') where requisito like 'Análisis posterior%'), 'liberado de nuevo: ya no queda producción sin analizar');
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

-- 6 · Turno abierto con llenado parcial al liberar: lo que entra después sí cuenta.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_analisis(:'lote', 'laboratorio', '{"laboratorio":"Lab 599","numero_informe":"599-3","valores":{}}'::jsonb) as a3 \gset
select public.decidir_lote(:'lote', 'liberar', 'Conforme 599 ter', null);
reset role;
begin;
update public.eventos_turno set detalle = jsonb_set(detalle, '{0,parcial}', 'true'), kg = 2000 where turno_id = :'t3' and tipo = 'llenado' and anulado_en is null;
select pg_temp.verificar((select kg = 0 from public.lote_agregado_tras_liberar(:'lote')), 'sin producción nueva no hay nada agregado');
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, detalle, registrado_en)
values (:'t3', gen_random_uuid(), 'llenado', 4000, :'x1', :'lote', :'prod', true, true, '[]', now() + interval '1 second');
select pg_temp.verificar((select kg = 4000 from public.lote_agregado_tras_liberar(:'lote')), 'lo que entra después de un llenado parcial cuenta como agregado');
set constraints all immediate;
select pg_temp.verificar((select estado from public.lotes_producidos where id = :'lote') = 'en_analisis', 'y el lote vuelve a análisis');
rollback;

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.lote_agregado_tras_liberar(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.lote_agregado_tras_liberar(uuid)', 'execute'), 'permisos: el cálculo es interno');

update public.motivos_planta set activo = true where id in (select id from his_activos_599);
