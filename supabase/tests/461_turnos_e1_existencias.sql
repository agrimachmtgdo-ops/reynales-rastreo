-- Turnos · E1 (prueba de punta a punta del 13-dic-2026): existencias correctas de harina y de los silos.
--  A2 · envasar con el turno abierto no cuenta dos veces; A3 · corte quincenal y conteo semanal no ajustan dos veces;
--  A1 · el cierre avisa cuando el silo pasa su capacidad y sugiere el siguiente.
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

insert into auth.users (email) values ('adm461@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro461@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab461@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 461', 'terminado', 'HV', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 461', 'materia_prima', 'SV') returning id as psoya \gset

-- Solo cuenta lo de esta prueba: los motivos HIS-EXT de otras pruebas se apagan y se restauran al final.
create temp table his_activos_461 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_461);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 461', '4611', true) as jefe \gset
reset role;

-- ===========================================================================
-- A2 y A1 · Línea con una extrusora de 1.000 kg/h y factor 1,00; silo en uso de 9.000 kg.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_existencias_prueba', 'Harina E1 461', 461, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 461', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-461-1', 'Harina 461 uno', 9000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-461-2', 'Harina 461 dos', 17000, :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre) values ('SV-461', 'Soya 461') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SV-461-A', current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);

-- Turno de 12 h que empezó hace 4 h (abierto).
select ((now() at time zone 'America/La_Paz') - interval '4 hours')::date as f_ini,
       date_trunc('minute', (now() at time zone 'America/La_Paz') - interval '4 hours')::time as h_ini \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('E461', :'h_ini'::time, :'h_ini'::time + interval '12 hours', 1, :'lin') returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'f_ini', :'pl', :'jefe', now() - interval '4 hours', 'abierto', :'tab', :'h_ini'::time, :'h_ini'::time + interval '12 hours')
returning id as t \gset

-- A2 · Envasar 40 sacos (2.000 kg) del silo en uso con el turno abierto: primero se asienta el llenado hasta ahora.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.asentar_estimado(:'t') ->> 'aplica')::boolean = false, 'turno abierto: no se asienta solo');
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 40,
                                                     'jefe_id', :'jefe', 'pin', '4611', 'silo_id', :'x1')) as en1 \gset
reset role;
select kg as parcial from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null \gset
select pg_temp.verificar(:'en1'::jsonb ->> 'estado' = 'ok', 'se envasa con el turno abierto');
select pg_temp.verificar((select count(*) = 1 and bool_and((detalle -> 0 ->> 'parcial')::boolean) from public.eventos_turno
                           where turno_id = :'t' and tipo = 'llenado' and anulado_en is null)
                         and :parcial between 3950 and 4100, 'llenado parcial hasta ahora (≈ 4 h × 1.000 kg/h)');
select pg_temp.verificar(abs(public.saldo_silo(:'x1') - (:parcial - 2000)) < 0.05
                         and not exists (select 1 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                                          where l.silo_id = :'x1' and m.tipo = 'ajuste'),
                         'el envasado sale del llenado parcial, sin ajuste «envasado mayor que lo estimado»');

-- Otro envasado de 20 sacos: el llenado parcial se pone al día y sigue siendo uno solo.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 20,
                                                     'jefe_id', :'jefe', 'pin', '4611', 'silo_id', :'x1')) as en2 \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null)
                         and (select count(distinct lote_id) = 1 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado'),
                         'un solo llenado vigente, siempre en el mismo lote');

-- Cerrar: el llenado pasa a las 12 h (12.000 kg); lo envasado (3.000 kg) cuenta una sola vez.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t', :'jefe', '4611', null, '[]'::jsonb) as c \gset
reset role;
select pg_temp.verificar(:'c'::jsonb ->> 'estado' = 'ok' and (:'c'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 12000
                         and not (:'c'::jsonb -> 'asiento' ->> 'parcial')::boolean, 'al cerrar se asientan las 12 h: 12.000 kg');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 12000 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null),
                         'un solo llenado vigente de 12.000 kg (los parciales quedan anulados)');
select pg_temp.verificar(public.saldo_silo(:'x1') = 9000
                         and (select sum(m.kg) = 12000 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                               where l.silo_id = :'x1' and m.tipo in ('produccion', 'anulacion_envasado')),
                         'EX-461-1: 12.000 producidos − 3.000 envasados = 9.000 (antes se contaban 3.000 de más)');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'sa') = 40000 - round(12000 * 1000 / 970.0, 1),
                         'la soya sale una sola vez por la receta del llenado total');

-- A1 · El cierre devuelve capacidad, saldo y silo siguiente; pasa la capacidad cuando el saldo la supera.
select pg_temp.verificar((:'c'::jsonb -> 'asiento' ->> 'capacidad_kg')::numeric = 9000 and (:'c'::jsonb -> 'asiento' ->> 'saldo_silo_kg')::numeric = 9000
                         and not (:'c'::jsonb -> 'asiento' ->> 'sobre_capacidad')::boolean and :'c'::jsonb -> 'asiento' ->> 'silo_siguiente' = 'EX-461-2',
                         'al cerrar: capacidad 9.000, saldo 9.000 (justo), siguiente sugerido EX-461-2');
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'f_ini'::date - 1, :'pl', :'jefe', now() - interval '30 hours', 'abierto', :'tab', :'h_ini'::time, :'h_ini'::time + interval '12 hours')
returning id as t2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefe', '4611', null, '[]'::jsonb) as c2 \gset
reset role;
select pg_temp.verificar((:'c2'::jsonb -> 'asiento' ->> 'sobre_capacidad')::boolean and (:'c2'::jsonb -> 'asiento' ->> 'saldo_silo_kg')::numeric = 21000
                         and :'c2'::jsonb -> 'asiento' ->> 'silo_siguiente' = 'EX-461-2', 'pasa la capacidad: avisa y sugiere EX-461-2 (no frena el cierre)');

-- Un silo que no es el del llenado del turno sigue como antes (no asienta nada nuevo).
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cambiar_silo_llenado(:'lin', :'x2');
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'f_ini'::date + 1, :'pl', :'jefe', now() - interval '1 hour', 'abierto', :'tab', :'h_ini'::time, :'h_ini'::time + interval '12 hours')
returning id as t3 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t3', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 10,
                                                     'jefe_id', :'jefe', 'pin', '4611', 'silo_id', :'x1')) as en3 \gset
reset role;
select pg_temp.verificar(:'en3'::jsonb ->> 'estado' = 'ok' and public.saldo_silo(:'x1') = 20500
                         and not exists (select 1 from public.eventos_turno where turno_id = :'t3' and tipo = 'llenado'),
                         'envasar de otro silo con el turno abierto: no se asienta llenado');

-- ===========================================================================
-- A3 · Corte quincenal y conteo semanal sobre el mismo silo de soya.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_existencias_corte', 'Harina E1 corte 461', 462, true, :'prod', 1000, 'estimado', 1.00) returning id as lc \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-461-C', 'Harina 461 corte', 17000, :'prod', :'lc') returning id as xc \gset
insert into public.silos (codigo, nombre, capacidad_kg) values ('SW-461', 'Soya 461 corte', 50000) returning id as sw \gset
update public.lineas_planta set silo_llenado_id = :'xc', silo_materia_prima_id = :'sw' where id = :'lc';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SW-461-A', current_date - 40, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 20000, :'sw') returning id as wa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'wa', 'inventario_inicial', 20000);

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Conteo de la semana pasada, antes de la medida del corte: −1.000 kg (por aprobar).
select public.registrar_conteo_silo(:'sw', jsonb_build_object('kg', 19000, 'jefe_id', :'jefe', 'pin', '4611', 'fecha', current_date - 7)) as ka \gset
-- Corte: la soya mide 19.000 (−1.000).
select public.registrar_corte_quincena(:'lc', jsonb_build_object('jefe_id', :'jefe', 'pin', '4611', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'xc', 'vacio', true),
    jsonb_build_object('silo_id', :'sw', 'kg', 19000, 'motivo', 'Medido con sonda')))) as rc \gset
-- Conteo de esta semana, después de la medida del corte: también −1.000 kg.
select public.registrar_conteo_silo(:'sw', jsonb_build_object('kg', 19000, 'jefe_id', :'jefe', 'pin', '4611')) as kb \gset
reset role;
select pg_temp.verificar(:'ka'::jsonb ->> 'estado' = 'por_aprobar' and :'kb'::jsonb ->> 'estado' = 'por_aprobar' and :'rc'::jsonb ->> 'estado' = 'por_aprobar',
                         'preparación: dos conteos y un corte por aprobar, los tres con −1.000 kg en la soya');
select id as corte from public.cortes_quincena where linea_id = :'lc' \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_corte_quincena(:'corte', false) as ap \gset
reset role;
select pg_temp.verificar(:'ap'::jsonb ->> 'estado' = 'aprobado' and public.saldo_silo(:'sw') = 19000, 'el corte ajusta la soya una vez: 19.000');
select pg_temp.verificar((select estado = 'aprobado' and motivo like 'Resuelto por el corte quincenal%' and aprobado_por = :'pro'
                            from public.conteos_silo where id = (:'ka'::jsonb ->> 'conteo_id')::uuid)
                         and not exists (select 1 from public.movimientos_lote where conteo_silo_id = (:'ka'::jsonb ->> 'conteo_id')::uuid),
                         'el conteo anterior a la medida queda resuelto por el corte, sin otro ajuste');
select pg_temp.verificar((select estado = 'por_aprobar' from public.conteos_silo where id = (:'kb'::jsonb ->> 'conteo_id')::uuid),
                         'el conteo posterior a la medida sigue por aprobar');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'kb'::jsonb ->> 'conteo_id', 'Merma'))
                         = 'El silo SW-461 ya se ajustó con el corte quincenal aprobado después de este conteo: pida recontar.',
                         'el conteo contado antes de aprobar el corte no ajusta otra vez: pide recontar');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, %L)', :'ka'::jsonb ->> 'conteo_id', 'Merma'))
                         = 'Este conteo no tiene un ajuste por aprobar.', 'el conteo resuelto ya no se aprueba');
-- Recontado después del corte: sin diferencia, queda al día.
select public.pedir_recontar_silo((:'kb'::jsonb ->> 'conteo_id')::uuid, 'Contar después del corte');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.registrar_conteo_silo(:'sw', jsonb_build_object('kg', 19000, 'jefe_id', :'jefe', 'pin', '4611')) ->> 'estado' = 'ok',
                         'recontado tras el corte: 19.000, al día');
reset role;
select pg_temp.verificar(public.saldo_silo(:'sw') = 19000, 'la soya queda en 19.000 (antes del arreglo quedaba en 18.000)');

-- Al revés: un conteo aprobado después de la medida frena la aprobación del corte.
delete from public.movimientos_lote where corte_quincena_id = :'corte';
set session_replication_role = replica;
update public.lotes_producidos set saldo_kg = 20000 where id = :'wa';
update public.cortes_quincena set estado = 'por_aprobar', aprobado_en = null, aprobado_por = null where id = :'corte';
update public.conteos_silo set estado = 'por_aprobar', kg_sistema = 20000, kg_contado = 19000, diferencia_pct = -5, motivo = null,
       aprobado_en = null, aprobado_por = null, contado_en = now()
 where id = (:'kb'::jsonb ->> 'conteo_id')::uuid;
set session_replication_role = origin;
select pg_temp.verificar(public.saldo_silo(:'sw') = 20000, 'preparación: el corte vuelve a por aprobar (soya en 20.000)');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_ajuste_silo((:'kb'::jsonb ->> 'conteo_id')::uuid, 'Merma de la semana') as ajb \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, false)', :'corte'))
                         = 'El conteo semanal ya ajustó SW-461 después de esta medida: registre el corte de nuevo para no ajustar dos veces.',
                         'el corte no ajusta otra vez lo que el conteo ya ajustó');
reset role;
select pg_temp.verificar(public.saldo_silo(:'sw') = 19000, 'la soya queda en 19.000 (un solo ajuste)');

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.asentar_estimado_turno(uuid, boolean)', 'execute')
                         and not has_function_privilege('anon', 'public.asentar_estimado_turno(uuid, boolean)', 'execute')
                         and not has_function_privilege('authenticated', 'public.asentar_estimado_turno(uuid)', 'execute')
                         and has_function_privilege('authenticated', 'public.envasar_turno(uuid, jsonb)', 'execute')
                         and not has_function_privilege('anon', 'public.aprobar_ajuste_silo(uuid, text)', 'execute'),
                         'permisos: el asiento sigue siendo interno');

update public.motivos_planta set activo = true where id in (select id from his_activos_461);
