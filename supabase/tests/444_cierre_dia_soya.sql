-- Turnos · E1: Cierre del día (línea con consumo y mermas por día).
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

insert into auth.users (email) values ('adm444@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro444@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab444@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 444', 'terminado', 'YC', true, 90) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('soya_por_dia_prueba', 'Soya por día 444', 444, false, :'prod', 'dia', :'ayer'::date - 1) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M444', '03:00', '11:00', 1, :'lin'), ('T444', '11:00', '19:00', 2, :'lin'), ('N444', '19:00', '03:00', 3, :'lin');
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-444', 'Silo soya 444', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-444-A', :'ayer'::date - 9, 'granel', 'liberado', 8000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-444-B', :'ayer'::date - 5, 'granel', 'liberado', 50000, 'materia_prima', :'silo', 'recepcion') returning id as lb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YC-444', :'ayer', 'saco_50', 'liberado', 40000, 800) returning id as lote \gset
-- La existencia sale de los movimientos (como una recepción).
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos
 where id in (:'la', :'lb') and saldo_kg = 0;
select id as granillo from public.motivos_planta where nombre = 'Granillo' \gset
select id as partido from public.motivos_planta where nombre = 'Grano partido' \gset
select id as rechazo from public.motivos_planta where nombre = 'Rechazo electrónica' \gset
select id as sacos from public.motivos_planta where nombre = 'Sacos rotos' \gset
select coalesce(sum(saldo_kg), 0) as his_antes from public.lotes_producidos where silo_id = (select id from public.silos where codigo = 'HIS-01') \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe de día 444', '4441', true) as jefe \gset
reset role;

-- Tres turnos de ayer, cerrados, con envasado 10.950 / 9.550 / 10.350 (como el 11/12 real). Los abrió la tableta.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer', p.id, :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', p.hora_inicio, p.hora_fin
  from public.turnos_plantilla p where p.linea_id = :'lin';
select id as tm from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'M444') \gset
select id as tt from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'T444') \gset
select id as tn from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'N444') \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tm', gen_random_uuid(), 'envasado', 10950, :'prod', 'saco_50', 219, :'lote', :'jefe', :'tab'),
  (:'tt', gen_random_uuid(), 'envasado', 9550, :'prod', 'saco_50', 191, :'lote', :'jefe', :'tab'),
  (:'tn', gen_random_uuid(), 'envasado', 10350, :'prod', 'saco_50', 207, :'lote', :'jefe', :'tab');
set session_replication_role = origin;

-- En una línea por día, el turno no registra consumo ni merma, y no se aprueba solo.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.linea_cierre_dia(:'lin', :'ayer') and not public.linea_cierre_dia(:'lin', :'ayer'::date - 2), 'la línea cierra por día desde su fecha de inicio');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tm')) like 'Este turno se aprueba junto con el Cierre del día%', 'el turno se aprueba con el cierre del día');
reset role;
select pg_temp.verificar(pg_temp.error_de(format($q$insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino) values (%L, gen_random_uuid(), 'merma', 10, %L, 'descarte')$q$, :'tm', :'granillo')) like '%se registran una vez al día, en el Cierre del día%', 'el turno no acepta mermas');

-- Registrar el cierre (la tableta, con el PIN del jefe de día).
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 100)), :'jefe', '0000', null, gen_random_uuid()) ->> 'estado' <> 'ok', 'un PIN errado no registra');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid())', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 1), jsonb_build_object('motivo_id', :'granillo', 'kg', 2)), :'jefe', '4441')) like '%está dos veces%', 'un motivo no va dos veces');
select gen_random_uuid() as uid1 \gset
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(
  jsonb_build_object('motivo_id', :'granillo', 'kg', 597.3),
  jsonb_build_object('motivo_id', :'partido', 'kg', 3100.4),
  jsonb_build_object('motivo_id', :'rechazo', 'kg', 4180),
  jsonb_build_object('motivo_id', :'sacos', 'kg', 25),
  jsonb_build_object('motivo_id', :'sacos', 'kg', '')), :'jefe', '4441', 'Cambio de criba en la Tarde', :'uid1') as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'estado') = 'ok' and (:'r1'::jsonb ->> 'salida_kg')::numeric = 38727.7, 'salida = 30.850 + 597,3 + 7.280,4 = 38.727,7 kg (el reproceso no suma)');
select pg_temp.verificar(public.registrar_cierre_dia(:'lin', :'ayer', :'silo', '[]', :'jefe', '4441', null, :'uid1') ->> 'estado' = 'repetido', 'el mismo envío no registra dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid())', :'lin', :'ayer', :'silo', '[]', :'jefe', '4441')) like '%ya está registrado%', 'un día tiene un solo cierre vigente');
select id as cierre from public.cierres_dia_planta where uid = :'uid1' \gset
reset role;

select pg_temp.verificar((select envasado_kg = 30850 and descarte_kg = 597.3 and his_ext_kg = 7280.4 and reproceso_kg = 25 and estado = 'registrado' and registrado_por = :'tab' and novedades = 'Cambio de criba en la Tarde' from public.cierres_dia_planta where id = :'cierre'), 'el cierre guarda envasado, descarte, HIS-EXT, reproceso y novedades');
select pg_temp.verificar((select string_agg((x ->> 'codigo') || ':' || (x ->> 'kg'), ',' order by x ->> 'codigo') = 'SH-444-A:8000.0,SH-444-B:30727.7' from public.cierres_dia_planta, jsonb_array_elements(lotes) x where id = :'cierre'), 'la soya sale por orden de llegada: primero el lote más antiguo');
select pg_temp.verificar((select saldo_kg = 0 from public.lotes_producidos where id = :'la') and (select saldo_kg = 50000 - 30727.7 from public.lotes_producidos where id = :'lb'), 'los saldos de los lotes del silo bajan');
-- Reparto proporcional a lo envasado: 35,5 % / 31,0 % / 33,5 %.
select pg_temp.verificar((select array_agg(kg order by t.hora_inicio) = '{13746.1,11988.6,12993.0}' from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                           where e.cierre_dia_id = :'cierre' and e.tipo = 'consumo'), 'la salida se reparte por turno según lo envasado (el último lleva el resto)');
select pg_temp.verificar((select sum(kg) = 38727.7 from public.eventos_turno where cierre_dia_id = :'cierre' and tipo = 'consumo'), 'el reparto suma exactamente la salida');
select pg_temp.verificar((select count(distinct e.lote_id) = 1 and sum(e.kg) = 7280.4 from public.eventos_turno e join public.motivos_planta m on m.id = e.motivo_id
                           where e.cierre_dia_id = :'cierre' and m.destino = 'his_ext'), 'el HIS-EXT del día entra a HIS-01 en un solo lote');
select pg_temp.verificar((select sum(saldo_kg) from public.lotes_producidos where silo_id = (select id from public.silos where codigo = 'HIS-01')) = :'his_antes'::numeric + 7280.4, 'HIS-01 sube 7.280,4 kg');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar((public.diferencia_turno(:'tm') ->> 'diferencia_pct')::numeric between -0.1 and 0.1, 'cada turno queda cuadrado con su parte repartida');

-- Con cierre registrado, el envasado del día queda fijo y lo repartido no se anula suelto.
select pg_temp.verificar(pg_temp.error_de(format($q$insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id) values (%L, gen_random_uuid(), 'envasado', 50, %L, 'saco_50', 1, %L, %L)$q$, :'tn', :'prod', :'lote', :'jefe')) like '%anule primero el cierre del día%', 'no se agrega envasado a un día cerrado');
select pg_temp.verificar(pg_temp.error_de(format($q$update public.eventos_turno set anulado_en = now(), motivo_anulacion = 'prueba' where cierre_dia_id = %L and tipo = 'consumo'$q$, :'cierre')) like '%se corrige anulando el cierre del día%', 'lo repartido no se anula por separado');

-- Aprobar el día: la tableta no; el administrador que no registró, sí y aprueba los 3 turnos.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_cierre_dia(%L)', :'cierre')) like 'Solo producción o el administrador%', 'la tableta no aprueba el día');
reset role;

-- Anular (producción, antes de aprobar) devuelve todo; se registra de nuevo y se aprueba.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_cierre_dia(:'cierre', 'Granillo mal pesado');
reset role;
select pg_temp.verificar((select estado = 'anulado' and motivo_anulacion = 'Granillo mal pesado' from public.cierres_dia_planta where id = :'cierre'), 'el cierre queda anulado con su motivo');
select pg_temp.verificar((select saldo_kg = 8000 from public.lotes_producidos where id = :'la') and (select saldo_kg = 50000 from public.lotes_producidos where id = :'lb'), 'la soya vuelve al silo');
select pg_temp.verificar((select sum(saldo_kg) from public.lotes_producidos where silo_id = (select id from public.silos where codigo = 'HIS-01')) = :'his_antes'::numeric, 'el HIS-EXT sale de HIS-01');
select pg_temp.verificar((select count(*) = 0 from public.eventos_turno where cierre_dia_id = :'cierre' and anulado_en is null), 'todo lo repartido queda anulado');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 487.2)), :'jefe', '4441', null, gen_random_uuid()) ->> 'cierre_id' as cierre2 \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_cierre_dia(:'cierre2');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_cierre_dia(%L, %L)', :'cierre2', 'otra vez')) like '%solo el administrador lo anula%', 'aprobado, solo el administrador anula');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' from public.cierres_dia_planta where id = :'cierre2'), 'día aprobado');
select pg_temp.verificar((select count(*) = 3 and bool_and(estado = 'aprobado' and aprobado_por = :'pro') from public.turnos_planta where linea_id = :'lin' and fecha = :'ayer'), 'los 3 turnos quedan aprobados con el día');
select pg_temp.verificar((select count(*) = 3 from public.turnos_historial h join public.turnos_planta t on t.id = h.turno_id where t.linea_id = :'lin' and h.accion = 'aprobado'), 'el historial de cada turno registra la aprobación');

-- El administrador anula un día aprobado: los turnos vuelven a «Por aprobar».
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_cierre_dia(:'cierre2', 'Revisión de mermas');
reset role;
select pg_temp.verificar((select bool_and(estado = 'cerrado' and aprobado_por is null) from public.turnos_planta where linea_id = :'lin' and fecha = :'ayer'), 'al anular un día aprobado los turnos vuelven a Por aprobar');

-- Quien registró el día: producción no lo aprueba; el administrador sí, con motivo.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 487.2)), :'jefe', '4441', null, gen_random_uuid()) ->> 'cierre_id' as cierre3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_cierre_dia(%L)', :'cierre3')) like 'Usted registró este día: escriba el motivo%', 'el administrador que registró necesita motivo');
select public.aprobar_cierre_dia(:'cierre3', 'Jefe de día ausente');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and motivo_aprobacion = 'Jefe de día ausente' from public.cierres_dia_planta where id = :'cierre3'), 'aprobado con motivo');
select pg_temp.verificar((select count(*) = 3 from public.turnos_historial h join public.turnos_planta t on t.id = h.turno_id
                           where t.linea_id = :'lin' and h.accion = 'aprobado_con_motivo' and h.motivo like 'Aprobación propia (cierre del día)%'), 'el historial dice «Aprobación propia (cierre del día)»');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_cierre_dia(uuid,date,uuid,jsonb,uuid,text,text,uuid)', 'execute')
  and not has_function_privilege('anon', 'public.aprobar_cierre_dia(uuid,text)', 'execute') and not has_function_privilege('anon', 'public.anular_cierre_dia(uuid,text)', 'execute')
  and not has_function_privilege('authenticated', 'public.repartir_kg(numeric,numeric[])', 'execute')
  and not has_table_privilege('authenticated', 'public.cierres_dia_planta', 'insert') and not has_table_privilege('anon', 'public.cierres_dia_planta', 'select'), 'permisos: nada para anon; el cierre solo se escribe desde las funciones');
