-- Turnos · E3 (prueba de punta a punta del 13-dic-2026): datos de entrada.
-- M1 hora de marcha de un turno abierto tarde; M2 aditivos por receta; M5 período de Silos desde el corte y factor solo
-- con cierre de lote; M6 silo de soya de la línea; M7 envasado imposible pide confirmación.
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

insert into auth.users (email) values ('adm464@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro464@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab464@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com464@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 464', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 464', 'materia_prima', 'SZ') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 464', 'aditivo', 'AZ') returning id as padi \gset

create temp table his_activos_464 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_464);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 464', '4641', true) as jefe \gset
reset role;

-- ===========================================================================
-- Harina: una extrusora de 1.000 kg/h, factor 1,00, receta con 10 % de aditivos.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, aditivos_receta_pct)
values ('harina_entradas_prueba', 'Harina entradas 464', 464, false, :'prod', 1000, 'estimado', 1.00, 10) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 464', 1000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D464', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-464-1', 'Harina 464 uno', 30000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre) values ('SZ-464', 'Soya 464') returning id as ssy \gset
insert into public.silos (codigo, nombre) values ('AZ-464', 'Aditivos 464') returning id as sad \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-464-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'padi', 'AZ-464-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'aditivo', 5000, :'sad') returning id as aa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000), (:'aa', 'inventario_inicial', 5000);

-- Silo de aditivos de la línea: solo producción o el administrador.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_silo_aditivos(%L, %L)', :'lin', :'sad')) like 'Solo producción%', 'la tableta no cambia el silo de aditivos');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_silo_aditivos(:'lin', :'sad') is null as g \gset
reset role;
select pg_temp.verificar((select silo_aditivos_id = :'sad' from public.lineas_planta where id = :'lin'), 'producción elige el silo de aditivos de la línea');

-- Turno de ayer (15:00 a 03:00) abierto a las 19:40 (tarde); 500 kg de aditivo pesados a mano.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', ((:'ayer'::date + time '19:40') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00')
returning id as t \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values (:'t', gen_random_uuid(), 'consumo', 500, 'aditivo', :'sad', :'tab');
set session_replication_role = origin;
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id)
select :'aa', 'consumo', -500, id from public.eventos_turno where turno_id = :'t' and tipo = 'consumo';

-- ---------------------------------------------------------------------------
-- M1 · Hora de marcha
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.estimado_turno(:'t') as e0 \gset
select pg_temp.verificar((:'e0'::jsonb ->> 'abierto_tarde')::boolean and :'e0'::jsonb -> 'marcha_desde' = 'null'::jsonb, 'abierto 4 h 40 min tarde: el estimado lo avisa');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_marcha_turno(%L, %L)', :'t', '04:00')) like 'La hora de marcha debe estar dentro del turno (de 15:00 a 03:00).',
                         'la hora de marcha va dentro del turno');
select public.fijar_marcha_turno(:'t', '19:00') as m1 \gset
select public.cerrar_turno(:'t', :'jefe', '4641', null, '[]'::jsonb) as c \gset
select public.estimado_turno(:'t') as e1 \gset
reset role;
select pg_temp.verificar((select marcha_desde = ((:'ayer'::date + time '19:00') at time zone 'America/La_Paz') from public.turnos_planta where id = :'t'),
                         'marcha desde las 19:00 guardada');
-- 8 h (19:00 a 03:00) × 1.000 = 8.000 kg; receta 10 % = 800 kg de aditivos: 500 pesados + 300 por receta.
select pg_temp.verificar((:'c'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 8000 and (:'e1'::jsonb ->> 'turno_h')::numeric = 8,
                         'el estimado cuenta 8 h desde la hora de marcha (no las 12 h del horario)');

-- ---------------------------------------------------------------------------
-- M2 · Aditivos por receta
-- ---------------------------------------------------------------------------
select pg_temp.verificar((:'e1'::jsonb ->> 'aditivos_receta_kg')::numeric = 800 and (:'e1'::jsonb ->> 'aditivos_por_receta_kg')::numeric = 300
                         and :'e1'::jsonb ->> 'silo_aditivos' = 'AZ-464', 'receta: 800 kg de aditivos, 300 se descuentan por receta');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'aa') = 4200, 'el silo de aditivos baja 500 pesados + 300 por receta');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'sa') = 40000 - round((8000 - 800) * 1000 / 970.0, 1),
                         'la soya es (8.000 − 800 de aditivos) ÷ 0,97');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 300 from public.eventos_turno where turno_id = :'t' and tipo = 'consumo' and clase = 'aditivo' and asiento_estimado and anulado_en is null)
                         and (:'c'::jsonb -> 'asiento' ->> 'aditivos_kg')::numeric = 300, 'un consumo de aditivo estimado de 300 kg');

-- Corregir la hora de marcha con el turno cerrado reasienta: 18:00 → 9 h = 9.000 kg y 900 kg de aditivos.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_marcha_turno(:'t', '18:00') as m2 \gset
reset role;
select pg_temp.verificar((select sum(kg) = 9000 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null)
                         and (select saldo_kg from public.lotes_producidos where id = :'aa') = 4100,
                         'corregida la hora: 9.000 kg y 400 kg de aditivos por receta');

-- Sin aditivos suficientes queda como faltante.
update public.lineas_planta set aditivos_receta_pct = 50 where id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_marcha_turno(:'t', null) as m3 \gset
reset role;
select pg_temp.verificar((select (detalle -> 0 ->> 'aditivos_kg')::numeric = 4500 and (detalle -> 0 ->> 'faltante_kg')::numeric = 1000
                            from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null),
                         'sin hora de marcha: 12 h; receta 6.000 − 500 pesados = 5.500 kg, hay 4.500: faltan 1.000');
update public.lineas_planta set aditivos_receta_pct = 10 where id = :'lin';

-- ---------------------------------------------------------------------------
-- M5 · Silos: período desde el último corte y factor solo con cierre de lote
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 40,
                                                     'jefe_id', :'jefe', 'pin', '4641', 'silo_id', :'x1')) as en \gset
select public.estimado_real_silo(:'x1') as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'real_kg')::numeric = 2000 and :'r1'::jsonb -> 'factor_propuesto' = 'null'::jsonb,
                         'en curso: 2.000 envasados y sin factor (el silo no está vacío)');
set session_replication_role = replica;
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, medido_en, factor_actual, silos, estado, aprobado_en)
values (:'lin', (case when extract(day from :'ayer'::date) >= 16 then date_trunc('month', :'ayer'::date) + interval '15 days' else date_trunc('month', :'ayer'::date) end)::date, :'ayer', now() - interval '1 day', now(), 1.00,
        jsonb_build_array(jsonb_build_object('silo_id', :'x1', 'ajusta', false)), 'aprobado', now());
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.estimado_real_silo(:'x1') as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'estimado_kg')::numeric = 0 and (:'r2'::jsonb ->> 'real_kg')::numeric = 0
                         and (:'r2'::jsonb ->> 'desde')::timestamptz = (select max(medido_en) from public.cortes_quincena where linea_id = :'lin'),
                         'después del corte aprobado el período empieza en su medida');

-- ===========================================================================
-- M6 · Soya para leche: silo de la línea y aviso si el cierre del día usa otro.
-- ===========================================================================
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya C-1 464', 'terminado', 'YZ', true, 90) returning id as pl1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde, capacidad_kg_h)
values ('soya_silo_prueba', 'Soya silo 464', 465, false, :'pl1', 'dia', :'ayer'::date - 1, 1000) returning id as lle \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('U464', '03:00', '11:00', 1, :'lle') returning id as plu \gset
insert into public.silos (codigo, nombre) values ('SA-464', 'Soya A 464') returning id as s_a \gset
insert into public.silos (codigo, nombre) values ('SB-464', 'Soya B 464') returning id as s_b \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SB-464-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 20000, :'s_b') returning id as lsb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'pl1', 'YZ-464', :'ayer', 'saco_50', 'liberado', 5000, 100) returning id as lyz \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lsb', 'inventario_inicial', 20000);
update public.lineas_planta set silo_materia_prima_id = :'s_a' where id = :'lle';
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
values (:'lle', :'ayer', :'plu', :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', '03:00', '11:00')
returning id as tu \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
values (:'tu', gen_random_uuid(), 'envasado', 5000, :'pl1', 'saco_50', 100, :'lyz', :'jefe', :'tab');
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_cierre_dia(:'lle', :'ayer', :'s_b', '[]'::jsonb, :'jefe', '4641', null, gen_random_uuid()) as cd \gset
reset role;
select pg_temp.verificar(:'cd'::jsonb ->> 'estado' = 'ok' and :'cd'::jsonb ->> 'aviso_silo' = 'La soya salió de SB-464 y el silo de la línea es SA-464: revise que sea correcto.',
                         'cierre del día con otro silo: se registra y avisa');

-- ===========================================================================
-- M7 · Envasado imposible: 1.000 kg/h × 8 h × 1,2 = 9.600 kg como máximo sin confirmar.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, producto_id, capacidad_kg_h)
values ('pesada_envasado_prueba', 'Pesada envasado 464', 466, :'pl1', 1000) returning id as lpe \gset
select date_trunc('hour', (now() at time zone 'America/La_Paz') - interval '1 hour') as ini_pe \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('P464', :'ini_pe'::timestamp::time, (:'ini_pe'::timestamp + interval '8 hours')::time, 1, :'lpe') returning id as plpe \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lpe', :'ini_pe'::timestamp::date, :'plpe', :'jefe', now() - interval '30 minutes', 'abierto', :'tab', :'ini_pe'::timestamp::time, (:'ini_pe'::timestamp + interval '8 hours')::time)
returning id as tpe \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.envasar_turno(:'tpe', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'pl1', 'presentacion', 'saco_50', 'unidades', 150,
                           'jefe_id', :'jefe', 'pin', '4641')) ->> 'estado') = 'ok', '7.500 kg: dentro de lo posible');
select pg_temp.verificar(pg_temp.error_de(format('select public.envasar_turno(%L, %L)', :'tpe', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'pl1',
                           'presentacion', 'saco_50', 'unidades', 1874, 'jefe_id', :'jefe', 'pin', '4641')))
                         = 'Revise la cantidad: con este registro el turno llevaría 101.200 kg envasados y la línea da como máximo 9.600 kg en 8 h. Si es correcto, marque «Confirmo la cantidad» y registre de nuevo.',
                         '1.874 sacos más: pide revisar la cantidad');
select pg_temp.verificar((public.envasar_turno(:'tpe', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'pl1', 'presentacion', 'saco_50', 'unidades', 50,
                           'jefe_id', :'jefe', 'pin', '4641', 'confirmar_exceso', true)) ->> 'estado') = 'ok', 'confirmado, se registra igual');
reset role;

-- Permisos
select pg_temp.verificar(not has_function_privilege('anon', 'public.fijar_marcha_turno(uuid, time)', 'execute')
                         and has_function_privilege('authenticated', 'public.fijar_marcha_turno(uuid, time)', 'execute')
                         and not has_function_privilege('anon', 'public.guardar_silo_aditivos(uuid, uuid)', 'execute'), 'permisos de las funciones nuevas');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_marcha_turno(%L, %L)', :'t', '19:00')) like 'Solo la tableta%', 'comercial no anota la marcha');
reset role;

update public.motivos_planta set activo = true where id in (select id from his_activos_464);
