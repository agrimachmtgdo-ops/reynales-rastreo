-- Producción · Fase 1: medir en lugar de deducir (consumo medido, punto de rechazo, factor por turno, kg/t sin aditivos, controles).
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

insert into auth.users (email) values ('adm483@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro483@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab483@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 483', 'terminado', 'YC', true, 90) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('soya_fase_uno', 'Soya por día 483', 483, false, :'prod', 'dia', :'ayer'::date - 1) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('M483', '03:00', '11:00', 1, :'lin'), ('T483', '11:00', '19:00', 2, :'lin'), ('N483', '19:00', '03:00', 3, :'lin');
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SY-483', 'Silo soya 483', 'silo', :'mp') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-483-A', :'ayer'::date - 9, 'granel', 'liberado', 8000, 'materia_prima', :'silo', 'recepcion') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, clase, silo_id, origen)
values (:'mp', 'SH-483-B', :'ayer'::date - 5, 'granel', 'liberado', 50000, 'materia_prima', :'silo', 'recepcion') returning id as lb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'YC-483', :'ayer', 'saco_50', 'liberado', 40000, 800) returning id as lote \gset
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
select public.guardar_jefe_turno(null, 'Jefe de día 483', '4831', true) as jefe \gset
reset role;

-- Tres turnos de ayer, cerrados, con envasado 10.950 / 9.550 / 10.350 (como el 11/12 real). Los abrió la tableta.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
select :'lin', :'ayer', p.id, :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', p.hora_inicio, p.hora_fin
  from public.turnos_plantilla p where p.linea_id = :'lin';
select id as tm from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'M483') \gset
select id as tt from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'T483') \gset
select id as tn from public.turnos_planta where linea_id = :'lin' and turno_id = (select id from public.turnos_plantilla where nombre = 'N483') \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tm', gen_random_uuid(), 'envasado', 10950, :'prod', 'saco_50', 219, :'lote', :'jefe', :'tab'),
  (:'tt', gen_random_uuid(), 'envasado', 9550, :'prod', 'saco_50', 191, :'lote', :'jefe', :'tab'),
  (:'tn', gen_random_uuid(), 'envasado', 10350, :'prod', 'saco_50', 207, :'lote', :'jefe', :'tab');
set session_replication_role = origin;


-- Etapas de la línea (puntos de rechazo).
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin', 1, 'Limpieza 483') returning id as et_limp \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin', 2, 'Selección electrónica 483') returning id as et_sel \gset
update public.motivos_planta set etapa_id = :'et_sel' where id = :'rechazo';

-- 1. Interruptores: nacen apagados; solo el administrador los cambia, con motivo y queda en el historial.
select pg_temp.verificar(not public.control_activo('cierre_dia_consumo_medido'), 'el control del consumo medido nace apagado');
select pg_temp.verificar(not public.control_activo('no_existe'), 'un control que no existe cuenta como apagado');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_control_produccion('cierre_dia_consumo_medido', true, 'prueba de producción')$q$) like 'Solo el administrador%', 'producción no enciende controles');
select pg_temp.verificar(jsonb_array_length(public.controles_produccion_lista()) >= 1, 'producción ve la lista de controles');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_control_produccion('cierre_dia_consumo_medido', true, 'x')$q$) like '%motivo%', 'encender pide motivo');
select pg_temp.verificar(public.fijar_control_produccion('cierre_dia_consumo_medido', true, 'Prueba: la tolva ya pesa') ->> 'estado' = 'ok', 'el administrador enciende el control');
reset role;
select pg_temp.verificar(public.control_activo('cierre_dia_consumo_medido'), 'el control queda encendido');
select pg_temp.verificar((select count(*) = 1 from public.controles_produccion_historial where clave = 'cierre_dia_consumo_medido' and activo and por = :'adm'), 'el historial guarda quién lo encendió');

-- 2. Con el control encendido, el cierre pide el consumo medido.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid())', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500)), :'jefe', '4831')) like 'Anote los kg de soya que salieron del silo%', 'con el control encendido, sin medición no hay cierre');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid(), %L)', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500)), :'jefe', '4831', '{"kg": 30000, "fuente": "tolva"}')) like 'La soya medida (30.000,0 kg) es menor%', 'lo medido no puede ser menos que lo que salió');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid(), %L)', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500)), :'jefe', '4831', '{"kg": 40000, "fuente": "otro"}')) like '%escriba cómo se midió%', 'una medición «otra» pide cómo se midió');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_cierre_dia(%L, %L, %L, %L, %L, %L, null, gen_random_uuid(), %L)', :'lin', :'ayer', :'silo',
  jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500, 'etapa_id', gen_random_uuid())), :'jefe', '4831', '{"kg": 40000, "fuente": "tolva"}')) like '%no es una etapa activa de la línea%', 'el punto de rechazo debe ser de la línea');
select gen_random_uuid() as uid1 \gset
-- Salida calculada: 30.850 envasado + 500 granillo (descarte) + 4.000 rechazo (his_ext) = 35.350. Medido en tolva: 36.100.
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(
  jsonb_build_object('motivo_id', :'granillo', 'kg', 500, 'etapa_id', :'et_limp'),
  jsonb_build_object('motivo_id', :'rechazo', 'kg', 4000)), :'jefe', '4831', null, :'uid1',
  jsonb_build_object('kg', 36100, 'fuente', 'tolva', 'nota', 'Báscula de tolva')) as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'estado') = 'ok' and (:'r1'::jsonb ->> 'salida_kg')::numeric = 35350 and (:'r1'::jsonb ->> 'consumo_kg')::numeric = 36100
                         and (:'r1'::jsonb ->> 'merma_no_explicada_kg')::numeric = 750, 'el cierre registra salida 35.350, consumo medido 36.100 y 750 kg sin explicar');
select id as cierre from public.cierres_dia_planta where uid = :'uid1' \gset
select pg_temp.verificar((select consumo_medido_kg = 36100 and consumo_fuente = 'tolva' and consumo_nota = 'Báscula de tolva' and merma_no_explicada_kg = 750 and salida_kg = 35350
                           from public.cierres_dia_planta where id = :'cierre'), 'el cierre guarda la medición y la merma no explicada');
select pg_temp.verificar((select sum(kg) = 36100 from public.eventos_turno where cierre_dia_id = :'cierre' and tipo = 'consumo'), 'del silo sale lo medido, no lo calculado');
select pg_temp.verificar((select saldo_kg = 0 from public.lotes_producidos where id = :'la') and (select saldo_kg = 50000 - 28100 from public.lotes_producidos where id = :'lb'), 'los lotes del silo bajan por lo medido');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar((public.diferencia_turno(:'tm') ->> 'diferencia_kg')::numeric > 0, 'el turno ya no cuadra por construcción: muestra la diferencia real');
-- 3. Punto de rechazo: el granillo en Limpieza (indicado), el rechazo en Selección (punto por defecto del motivo).
select pg_temp.verificar((select bool_and(etapa_id = :'et_limp') from public.eventos_turno where cierre_dia_id = :'cierre' and motivo_id = :'granillo')
                     and (select bool_and(etapa_id = :'et_sel') from public.eventos_turno where cierre_dia_id = :'cierre' and motivo_id = :'rechazo'), 'cada merma repartida lleva su punto de rechazo');
set role authenticated;
select public.rechazos_por_punto(:'lin', :'ayer', :'ayer') as rp \gset
reset role;
select pg_temp.verificar((select (x ->> 'kg')::numeric = 500 and round((x ->> 'pct_consumo')::numeric, 2) = 1.39 from jsonb_array_elements(:'rp'::jsonb -> 'puntos') x where x ->> 'etapa' = 'Limpieza 483')
                     and (select (x ->> 'kg')::numeric = 4000 from jsonb_array_elements(:'rp'::jsonb -> 'puntos') x where x ->> 'etapa' = 'Selección electrónica 483'), 'el informe da los kg y el % de la soya por punto');
-- Anular devuelve lo medido al silo.
set role authenticated;
select public.anular_cierre_dia(:'cierre', 'Prueba de anulación');
reset role;
select pg_temp.verificar((select saldo_kg = 8000 from public.lotes_producidos where id = :'la') and (select saldo_kg = 50000 from public.lotes_producidos where id = :'lb'), 'al anular, vuelve al silo todo lo medido');
-- Apagado el control, el cierre sin medición funciona como antes (la salida cuadra por construcción).
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_control_produccion('cierre_dia_consumo_medido', false, 'Fin de la prueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lin', :'ayer', :'silo', jsonb_build_array(jsonb_build_object('motivo_id', :'granillo', 'kg', 500)), :'jefe', '4831', null, gen_random_uuid()) as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'consumo_kg')::numeric = 31350 and (:'r2'::jsonb ->> 'merma_no_explicada_kg') is null
                     and (select consumo_medido_kg is null and merma_no_explicada_kg is null from public.cierres_dia_planta where id = (:'r2'::jsonb ->> 'cierre_id')::uuid), 'sin medición, el cierre funciona como antes');

-- 4. Factor de capacidad fijo por turno.
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_produccion, capacidad_kg_h, factor_capacidad)
values ('harina_fase_uno', 'Harina 483', 483, false, :'prod', 'estimado', 1000, 0.80) returning id as linh \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('H483', '07:00', '15:00', 1, :'linh') returning id as plh \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'linh', :'ayer', :'plh', :'jefe', now() - interval '20 hours', 'abierto', :'tab', '07:00', '15:00') returning id as th \gset
update public.lineas_planta set factor_capacidad = 0.95 where id = :'linh';
select pg_temp.verificar((select factor_capacidad = 0.80 from public.turnos_planta where id = :'th'), 'el turno guarda el factor vigente al abrirse');
select pg_temp.verificar((public.calcular_estimado_turno(:'th') ->> 'factor')::numeric = 0.80, 'el estimado del turno usa su factor, no el que cambió después');

-- 5. kg/t sin aditivos: 10.000 kg de producto con 9.000 de soya y 1.000 de aditivo = 1.000 kg/t de soya (antes 1.111).
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('aditivo_fase_uno', 'Con aditivo 483', 484, false, :'prod') returning id as lina \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('A483', '07:00', '15:00', 1, :'lina') returning id as pla \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
values (:'lina', :'ayer', :'pla', :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '12 hours', :'jefe', :'tab', '07:00', '15:00') returning id as ta \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id) values
  (:'ta', gen_random_uuid(), 'consumo', 9000, 'materia_prima', :'silo'), (:'ta', gen_random_uuid(), 'consumo', 1000, 'aditivo', :'silo');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id) values
  (:'ta', gen_random_uuid(), 'envasado', 10000, :'prod', 'saco_50', 200, :'lote', :'jefe');
set session_replication_role = origin;
select public.calcular_balance_planta(:'lina', array[:'ta']::uuid[]) as bal \gset
select pg_temp.verificar((:'bal'::jsonb #>> '{rendimiento,kg_t}')::numeric = 1000 and (:'bal'::jsonb #>> '{rendimiento,kg_t_con_aditivos}')::numeric = 1111
                     and (:'bal'::jsonb #>> '{rendimiento,kg_t_entrada_total}')::numeric = 1000, 'kg/t compara solo lo que salió de la soya');
update public.motivos_planta set etapa_id = null where id = :'rechazo';

-- 6. Harina medida: envasado + transferido + variación de los silos de la línea (conteos antes y dentro del período).
insert into public.silos (codigo, nombre, tipo, producto_id, linea_id) values ('EX-483', 'Silo harina 483', 'silo', :'prod', :'linh') returning id as sh \gset
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, estado, contado_en)
values (date_trunc('week', :'ayer'::date - 7)::date, :'sh', 5000, 5000, 'ok', ((:'ayer'::date)::timestamp at time zone 'America/La_Paz') - interval '2 hours'),
       (date_trunc('week', :'ayer'::date)::date, :'sh', 7000, 6200, 'ok', ((:'ayer'::date)::timestamp at time zone 'America/La_Paz') + interval '23 hours');
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, peso_origen) values
  (:'th', gen_random_uuid(), 'envasado', 3000, :'prod', 'saco_50', 60, :'lote', :'jefe', 'nominal');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, silo_id, lote_id, asiento_estimado) values
  (:'th', gen_random_uuid(), 'llenado', 4500, :'prod', :'sh', :'lote', true);
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.harina_medida(:'linh', :'ayer', :'ayer') as hm \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.harina_medida(%L, %L, %L)', :'linh', :'ayer', :'ayer'::date - 1)) like 'Elija un período%', 'el período debe ser válido');
reset role;
select pg_temp.verificar((:'hm'::jsonb ->> 'produccion_medida_kg')::numeric = 4200 and (:'hm'::jsonb ->> 'estimado_kg')::numeric = 4500
                     and (:'hm'::jsonb ->> 'diferencia_kg')::numeric = -300 and (:'hm'::jsonb ->> 'envasado_nominal_kg')::numeric = 3000,
                         'harina medida = 3.000 envasado + 1.200 que subió el silo; el estimado por horas (4.500) queda de referencia');

