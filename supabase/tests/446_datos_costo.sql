-- Etapa 2: control de rendimiento al aprobar y datos para el costo (turno y lote).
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

select pg_temp.verificar((select rendimiento_min_pct = 85 and rendimiento_max_pct = 98 from public.lineas_planta where codigo = 'harina'), 'Harina integral queda con rango de rendimiento 85 % a 98 %');
select pg_temp.verificar((select bool_and(rendimiento_min_pct is null and rendimiento_max_pct is null) from public.lineas_planta where codigo <> 'harina'), 'las otras líneas quedan sin control de rendimiento');

insert into auth.users (email) values ('adm446@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro446@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab446@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('ger446@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select (now() at time zone 'America/La_Paz')::date - 400 as dia \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 446', 'terminado', 'HZ', true, 180) returning id as prod \gset
select id as mp from public.productos where tipo_material = 'materia_prima' limit 1 \gset
-- Línea con rango (como la harina) y línea sin rango (como Soya para leche).
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, rendimiento_min_pct, rendimiento_max_pct)
values ('harina_prueba_costo', 'Harina 446', 446, false, :'prod', 85, 98) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id)
values ('leche_prueba_costo', 'Leche 446', 447, false, :'prod') returning id as lin2 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values
  ('D446', '03:00', '15:00', 1, :'lin'), ('N446', '15:00', '03:00', 2, :'lin'), ('M446', '03:00', '11:00', 1, :'lin2');
select id as pd from public.turnos_plantilla where nombre = 'D446' \gset
select id as pn from public.turnos_plantilla where nombre = 'N446' \gset
select id as pm from public.turnos_plantilla where nombre = 'M446' \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SC-446', 'Silo 446', 'silo', :'mp') returning id as silo \gset
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'lin', 'Extrusora 446', true) returning id as equipo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'HZ-446', :'dia', 'saco_50', 'liberado', 19800, 396) returning id as lote \gset
select id as descarte from public.motivos_planta where tipo = 'merma' and destino = 'descarte' limit 1 \gset
select id as mparada from public.motivos_planta where tipo = 'parada' limit 1 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 446', '4461', true) as jefe \gset
reset role;

-- Tres turnos cerrados, abiertos por la tableta: N (como el 11-dic: 10.500 = 10.500, sin merma), D (con merma, en rango)
-- y la línea sin rango (consumo = envasado, sin merma).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin) values
  (:'lin', :'dia', :'pn', :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '8 hours', :'jefe', :'tab', '15:00', '03:00'),
  (:'lin', :'dia', :'pd', :'jefe', now() - interval '32 hours', 'cerrado', now() - interval '20 hours', :'jefe', :'tab', '03:00', '15:00'),
  (:'lin2', :'dia', :'pm', :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '12 hours', :'jefe', :'tab', '03:00', '11:00');
select id as tn from public.turnos_planta where turno_id = :'pn' \gset
select id as td from public.turnos_planta where turno_id = :'pd' \gset
select id as tm from public.turnos_planta where turno_id = :'pm' \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, registrado_por) values
  (:'tn', gen_random_uuid(), 'consumo', 9475, :'silo', 'subproducto', :'tab'),
  (:'tn', gen_random_uuid(), 'consumo', 1025, :'silo', 'aditivo', :'tab'),
  (:'td', gen_random_uuid(), 'consumo', 10000, :'silo', 'materia_prima', :'tab'),
  (:'tm', gen_random_uuid(), 'consumo', 5000, :'silo', 'materia_prima', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por) values
  (:'tn', gen_random_uuid(), 'envasado', 10500, :'prod', 'saco_50', 210, :'lote', :'jefe', :'tab'),
  (:'td', gen_random_uuid(), 'envasado', 9300, :'prod', 'saco_50', 186, :'lote', :'jefe', :'tab'),
  (:'tm', gen_random_uuid(), 'envasado', 5000, :'prod', 'saco_50', 100, :'lote', :'jefe', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino, registrado_por) values
  (:'td', gen_random_uuid(), 'merma', 500, :'descarte', 'descarte', :'tab');
-- Un consumo anulado no cuenta.
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, registrado_por, anulado_en, motivo_anulacion) values
  (:'tn', gen_random_uuid(), 'consumo', 777, :'silo', 'materia_prima', :'tab', now(), 'Prueba anulado');
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo, registrado_por) values
  (:'tn', gen_random_uuid(), 'parada', 30, :'mparada', 'no_planificada', :'tab'),
  (:'tn', gen_random_uuid(), 'parada', 45, :'mparada', 'planificada', :'tab');
set session_replication_role = origin;
insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura) values
  (:'tn', :'equipo', 'apertura', 1000), (:'tn', :'equipo', 'cierre', 1850.5),
  (:'td', :'equipo', 'apertura', 400), (:'td', :'equipo', 'cierre', 1000);

-- Rendimiento y aprobación (producción, que no registró nada).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.rendimiento_turno(:'tn') ->> 'rendimiento_pct')::numeric = 100 and (public.rendimiento_turno(:'tn') ->> 'pide_motivo')::boolean,
  'consumo = envasado y sin merma: rendimiento 100 % y pide motivo (lo anulado no cuenta)');
select pg_temp.verificar(public.rendimiento_turno(:'tn') ->> 'aviso' like 'Rendimiento de 100 %: revise consumo y mermas antes de aprobar%', 'el aviso dice el rendimiento');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tn')) like 'Rendimiento de 100 %: revise consumo y mermas antes de aprobar%escriba el motivo%', 'sin motivo no se aprueba');
-- El parte diario no aprueba en bloque un turno con el rendimiento por revisar.
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_parte_diario(%L, null, null)', :'dia')) like 'Revise el rendimiento de Harina 446 · N446%', 'el parte diario no se salta el control de rendimiento');
select public.aprobar_turno(:'tn', 'Consumo confirmado con la báscula');
select pg_temp.verificar((public.rendimiento_turno(:'td') ->> 'rendimiento_pct')::numeric = 93 and not (public.rendimiento_turno(:'td') ->> 'pide_motivo')::boolean, 'con merma y 93 %: no pide motivo');
select public.aprobar_turno(:'td');
select pg_temp.verificar(not (public.rendimiento_turno(:'tm') ->> 'pide_motivo')::boolean, 'línea sin rango: no pide motivo');
select public.aprobar_turno(:'tm');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_fuera_tolerancia and motivo_aprobacion = 'Consumo confirmado con la báscula' from public.turnos_planta where id = :'tn'), 'con motivo se aprueba y queda marcado');
select pg_temp.verificar((select motivo = 'Rendimiento 100 %: Consumo confirmado con la báscula' and accion = 'aprobado_con_motivo' from public.turnos_historial where turno_id = :'tn'), 'el historial guarda el rendimiento y el motivo');
select pg_temp.verificar((select estado = 'aprobado' and not aprobado_fuera_tolerancia and motivo_aprobacion is null from public.turnos_planta where id = :'td'), 'en rango se aprueba sin motivo');
select pg_temp.verificar((select estado = 'aprobado' and not aprobado_fuera_tolerancia from public.turnos_planta where id = :'tm'), 'sin rango se aprueba como hoy');

-- Permisos de los datos para el costo.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_datos_costo(%L)', :'tn')) like 'Los datos para el costo los ven%', 'producción no ve los datos del turno');
select pg_temp.verificar(pg_temp.error_de(format('select public.lote_datos_costo(%L)', :'lote')) like 'Los datos para el costo los ven%', 'producción no ve los datos del lote');
select pg_temp.verificar(pg_temp.error_de(format('select public.datos_costo_turnos(array[%L]::uuid[])', :'tn')) like 'permission denied%', 'la función interna no se llama desde fuera');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.turno_datos_costo(uuid)', 'execute') and not has_function_privilege('anon', 'public.lote_datos_costo(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.rendimiento_turno(uuid)', 'execute'), 'anon no ejecuta las funciones nuevas');

-- Cifras del turno (gerencia).
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.turno_datos_costo(:'tn') as dn \gset
reset role;
select pg_temp.verificar((:'dn'::jsonb ->> 'horas_programadas')::numeric = 12 and (:'dn'::jsonb ->> 'minutos_parada')::numeric = 75
  and (:'dn'::jsonb ->> 'horas_efectivas')::numeric = 10.75, 'horas: 12 programadas − 75 min de parada = 10,75 efectivas');
select pg_temp.verificar((:'dn'::jsonb ->> 'kwh')::numeric = 850.5, 'kWh = cierre − apertura (1.850,5 − 1.000)');
select pg_temp.verificar((:'dn'::jsonb ->> 'consumo_kg')::numeric = 10500 and jsonb_array_length(:'dn'::jsonb -> 'consumo') = 2, 'consumo 10.500 kg en dos filas (subproducto y aditivo)');
select pg_temp.verificar((:'dn'::jsonb ->> 'envasado_kg')::numeric = 10500 and (:'dn'::jsonb ->> 'bolsas')::numeric = 210 and (:'dn'::jsonb ->> 'liberado_kg')::numeric = 10500, 'envasado 10.500 kg, 210 bolsas, liberado');
select pg_temp.verificar((:'dn'::jsonb ->> 'kg_h_efectivo')::numeric = round(10500 / 10.75, 1) and (:'dn'::jsonb ->> 'rendimiento_pct')::numeric = 100, 'kg/h efectivo y rendimiento');

-- Cifras del lote: suma de los turnos que lo produjeron.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.lote_datos_costo(:'lote') as dl \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'dl'::jsonb -> 'turnos') = 3 and (:'dl'::jsonb ->> 'consumo_kg')::numeric = 25500
  and (:'dl'::jsonb ->> 'merma_kg')::numeric = 500 and (:'dl'::jsonb ->> 'envasado_kg')::numeric = 24800, 'el lote suma sus 3 turnos');
select pg_temp.verificar((:'dl'::jsonb ->> 'horas_programadas')::numeric = 32 and (:'dl'::jsonb ->> 'kwh')::numeric = 1450.5, 'horas y energía del lote (el turno sin medidor no tiene lecturas)');
select pg_temp.verificar((:'dl'::jsonb -> 'lote' ->> 'bolsas')::numeric = 496 and (:'dl'::jsonb -> 'lote' ->> 'liberado_kg')::numeric = 24800, 'el lote dice lo envasado y liberado');
