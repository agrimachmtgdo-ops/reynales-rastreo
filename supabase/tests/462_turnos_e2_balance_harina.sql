-- Turnos · E2 (prueba de punta a punta del 13-dic-2026): balance de harina que sirva, una sola tolerancia y
-- capacidad de la línea estimada = suma de las extrusoras.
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

insert into auth.users (email) values ('adm462@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro462@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab462@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 462', 'terminado', 'HW', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 462', 'materia_prima', 'SX') returning id as psoya \gset

create temp table his_activos_462 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_462);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 462', '4621', true) as jefe \gset
reset role;

-- ===========================================================================
-- M3 · Capacidad de la línea estimada = suma de sus extrusoras activas.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad,
                                  tolerancia_turno_pct, rendimiento_min_pct, rendimiento_max_pct)
values ('harina_balance_prueba', 'Harina balance 462', 462, false, :'prod', 2500, 'estimado', 0.50, 1.00, 90, 99) returning id as lin \gset
select pg_temp.verificar((select capacidad_kg_h from public.lineas_planta where id = :'lin') = 2500, 'sin extrusoras: queda la capacidad escrita');
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 1 · 462', 1000) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 2 · 462', 1000) returning id as e2 \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lin', 'Envasadora · 462');
select pg_temp.verificar((select capacidad_kg_h from public.lineas_planta where id = :'lin') = 2000, 'con dos extrusoras de 1.000 kg/h la línea queda en 2.000 kg/h');
update public.equipos_planta set activo = false where id = :'e2';
select pg_temp.verificar((select capacidad_kg_h from public.lineas_planta where id = :'lin') = 1000, 'una extrusora apagada: 1.000 kg/h');
update public.equipos_planta set activo = true where id = :'e2';
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_capacidad_linea(:'lin', 2500);
reset role;
select pg_temp.verificar((select capacidad_kg_h from public.lineas_planta where id = :'lin') = 2000, 'escribir 2.500 a mano no cambia la suma de las extrusoras');

-- Silos y soya.
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-462-1', 'Harina 462 uno', 17000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre) values ('SX-462', 'Soya 462') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SX-462-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);

-- ===========================================================================
-- A4 · Turno de harina de ayer (15:00 a 03:00): 24 h de extrusora × 1.000 × 0,50 = 12.000 kg.
-- ===========================================================================
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D462', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', now() - interval '20 hours', 'abierto', :'tab', '15:00', '03:00')
returning id as t \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t', :'jefe', '4621', null, '[]'::jsonb) as c \gset
-- Se envasan 4.000 kg del silo: menos que el llenado (el resto queda en el silo).
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 80,
                                                     'jefe_id', :'jefe', 'pin', '4621', 'silo_id', :'x1')) as en \gset
reset role;
select pg_temp.verificar((:'c'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 12000 and :'en'::jsonb ->> 'estado' = 'ok',
                         'preparación: 12.000 kg de llenado y 4.000 kg envasados del silo');
select round(12000 * 1000 / 970.0, 1) as mp \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.diferencia_turno(:'t') as d \gset
select public.rendimiento_turno(:'t') as r \gset
select public.balance_turno(:'t') as b \gset
reset role;
select pg_temp.verificar((:'d'::jsonb ->> 'estimado')::boolean and not (:'d'::jsonb ->> 'fuera')::boolean
                         and (:'d'::jsonb ->> 'llenado_kg')::numeric = 12000 and (:'d'::jsonb ->> 'entra_kg')::numeric = :mp
                         and (:'d'::jsonb ->> 'diferencia_kg')::numeric = :mp - 12000,
                         'diferencia: el llenado cuenta como salida (no lo envasado) y la harina estimada no queda fuera');
select pg_temp.verificar((:'r'::jsonb ->> 'estimado')::boolean and not (:'r'::jsonb ->> 'pide_motivo')::boolean
                         and (:'r'::jsonb ->> 'rendimiento_pct')::numeric = 97 and :'r'::jsonb -> 'aviso' = 'null'::jsonb,
                         'rendimiento = llenado ÷ consumo (97 %), sin motivo aunque la línea tenga rango y no haya mermas');
select pg_temp.verificar(:'b'::jsonb ->> 'semaforo' = 'estimado' and (:'b'::jsonb ->> 'llenado_kg')::numeric = 12000
                         and (:'b'::jsonb ->> 'rendimiento_pct')::numeric = 97
                         and exists (select 1 from jsonb_array_elements(:'b'::jsonb -> 'avisos') a where a ->> 'tipo' = 'estimado'),
                         'balance: semáforo «estimado» con el aviso del corte quincenal');
select pg_temp.verificar((:'b'::jsonb -> 'oee' ->> 'envasado_kg')::numeric = 12000 and (:'b'::jsonb -> 'oee' ->> 'capacidad_kg_h')::numeric = 2000,
                         'OEE: producido = llenado, a 2.000 kg/h');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'t')) is null, 'producción aprueba el turno de harina sin motivo');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and not aprobado_fuera_tolerancia and motivo_aprobacion is null from public.turnos_planta where id = :'t'),
                         'aprobado sin marca de fuera de tolerancia');

-- ===========================================================================
-- M4 · Una sola tolerancia: la de la línea (2,5 %), no la de Configuración (3 %).
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, producto_id, tolerancia_turno_pct)
values ('pesada_tolerancia_prueba', 'Pesada 462', 463, :'prod', 2.5) returning id as lp \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('P462', '15:00', '03:00', 1, :'lp') returning id as plp \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lp', :'ayer', :'plp', :'jefe', now() - interval '20 hours', 'abierto', :'tab', '15:00', '03:00')
returning id as tp \gset
set session_replication_role = replica;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos)
values (:'prod', 'HW-462-P', :'ayer', 'granel', 'en_produccion', 'produccion', 'terminado', 972) returning id as lpp \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values (:'tp', gen_random_uuid(), 'consumo', 1000, 'materia_prima', :'ssy', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, lote_id, jefe_id, registrado_por)
values (:'tp', gen_random_uuid(), 'envasado', 972, :'prod', 'granel', :'lpp', :'jefe', :'tab');
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tp', :'jefe', '4621', null, '[]'::jsonb) as cp \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.diferencia_turno(:'tp') as dp \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tp')) = 'La diferencia del turno está fuera de la tolerancia (±2,5 %): escriba el motivo para aprobar.',
                         'aprobar usa la tolerancia de la línea en el mensaje');
reset role;
select pg_temp.verificar((:'dp'::jsonb ->> 'tolerancia_pct')::numeric = 2.5 and (:'dp'::jsonb ->> 'diferencia_pct')::numeric = 2.8
                         and (:'dp'::jsonb ->> 'fuera')::boolean and not (:'dp'::jsonb ->> 'estimado')::boolean,
                         'línea pesada: 2,8 % queda fuera de ±2,5 % (con la de Configuración, ±3 %, pasaba)');

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.capacidad_extrusoras(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.capacidad_extrusoras(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.diferencia_turno(uuid)', 'execute')
                         and has_function_privilege('authenticated', 'public.rendimiento_turno(uuid)', 'execute'),
                         'permisos: la suma de extrusoras es interna');

update public.motivos_planta set activo = true where id in (select id from his_activos_462);
