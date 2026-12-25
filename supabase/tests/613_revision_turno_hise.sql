-- Revisión y aprobación de turnos de harina: balance provisional, HIS-EXT con vista previa, método de cada consumo y avances.
-- Datos inventados: 9.350 kg estimados, 1.100 kg de ingredientes y 4.900 kg de HIS-EXT sin declarar. Todo se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return '';
exception when others then return sqlerrm;
end $$;
create function pg_temp.saldo(c text) returns numeric language sql security definer as $$ select public.saldo_silo(id) from public.silos where codigo = c $$;
create function pg_temp.pend(t uuid) returns numeric language sql security definer as $$ select (public.calcular_estimado_turno(t) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric $$;
create function pg_temp.soya(t uuid) returns numeric language sql security definer as $$ select coalesce(sum(kg), 0) from public.eventos_turno where turno_id = t and tipo = 'consumo' and asiento_estimado and anulado_en is null and clase = 'materia_prima' $$;
create function pg_temp.asentar(t uuid) returns jsonb language sql security definer as $$ select public.asentar_estimado_turno(t) $$;
create function pg_temp.rojas(t uuid) returns jsonb language sql security definer as $$ select public.alertas_rojas_turno_interna(t) $$;
-- Huella de todo lo que cambia existencias.
create function pg_temp.foto() returns text language sql security definer as $$
  select md5(coalesce((select string_agg(m.id::text || m.kg, ',' order by m.id) from public.movimientos_lote m), '') || coalesce((select string_agg(l.id::text || l.saldo_kg || l.estado, ',' order by l.id) from public.lotes_producidos l), '')
    || coalesce((select string_agg(e.id::text || coalesce(e.anulado_en::text, ''), ',' order by e.id) from public.eventos_turno e), '') || (select count(*) from public.turno_his_ext_confirmaciones)) $$;
create function pg_temp.usar(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false) $$;

insert into auth.users (email) values ('adm613@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab613@ficticio.test') returning id as tab \gset
insert into auth.users (email) values ('ger613@ficticio.test') returning id as ger \gset
insert into auth.users (email) values ('pro613@ficticio.test') returning id as pro \gset
insert into auth.users (email) values ('com613@ficticio.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{porteria}' where id = :'com';
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 613', 'terminado', 'QH', 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya industria 613', 'materia_prima', 'QS') returning id as soya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 613', 'aditivo', 'QE') returning id as ses \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Poroto mungo 613', 'aditivo', 'QM') returning id as mun \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Expeller 613', 'aditivo', 'QX') returning id as expe \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('HIS-EXT 613', 'subproducto', 'QP') returning id as his \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Q-S1','Q-G1','Q-G2','Q-G3','Q-H1']) x;
select id as s1 from public.silos where codigo = 'Q-S1' \gset
select id as g1 from public.silos where codigo = 'Q-G1' \gset
select id as g2 from public.silos where codigo = 'Q-G2' \gset
select id as g3 from public.silos where codigo = 'Q-G3' \gset
select id as h1 from public.silos where codigo = 'Q-H1' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, tolerancia_turno_pct, materia_prima_id, silo_materia_prima_id, silos_aditivos)
values ('harina_qrev', 'Harina 613', 613, true, :'prod', 2000, 'estimado', 0.85, 1, :'soya', :'s1', array[:'g1', :'g2', :'g3']::uuid[]) returning id as lin \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Q-E1', (select tipo from public.silos limit 1), :'lin', :'prod', 21700 returning id as e1 \gset
update public.lineas_planta set silo_llenado_id = :'e1', his_ext_registro_desde = now() - interval '40 hours' where id = :'lin';
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 613', 'his_ext', 993, :'h1', :'his');
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Polvo 613', 'descarte', 994) returning id as polvo \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora A613', 1000, 110, true) returning id as eqa \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora B613', 1000, 132, true) returning id as eqb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Q613', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T613', '18:00', '06:00', 2, :'lin') returning id as pl2 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'QS-613-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s1'),
  (:'ses', 'QE-613-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 9000, :'g1'),
  (:'mun', 'QM-613-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 9000, :'g2'),
  (:'expe', 'QX-613-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 9000, :'g3'),
  (:'his', 'QP-613-1', current_date - 2, 'granel', 'liberado', 'produccion', 'subproducto', 4900, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo like 'Q_-613-_' and saldo_kg = 0;
update public.lotes_producidos set creado_en = now() - interval '3 days' where codigo like 'Q_-613-_';
select pg_temp.usar(:'adm') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 613', '6130', true) as jefe \gset
reset role;

create function pg_temp.turno(h numeric, est text, lin uuid, pl uuid, je uuid, tab uuid, a uuid, b uuid) returns uuid language plpgsql security definer as $$
declare v uuid;
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica, factor_capacidad)
  values (lin, (now() at time zone 'America/La_Paz')::date - (select count(*) from public.turnos_planta t where t.linea_id = lin and t.turno_id = pl)::int, pl, je, now() - make_interval(hours => h::int), est, case when est = 'cerrado' then now() end, case when est = 'cerrado' then je end, tab,
          ((now() - interval '8 hours') at time zone 'America/La_Paz')::time, ((now() + interval '4 hours') at time zone 'America/La_Paz')::time, false, true, 0.85) returning id into v;
  insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (v, a, 5.5, 'manual'), (v, b, 5.5, 'manual');
  perform set_config('session_replication_role', 'origin', true);
  return v;
end $$;
-- Ingredientes registrados como hoy: 150 + 250 + 700, sin método.
create function pg_temp.ingredientes(t uuid, g1 uuid, g2 uuid, g3 uuid) returns void language plpgsql as $$
begin
  perform public.registrar_evento_turno(t, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', g1, 'kg', 150));
  perform public.registrar_evento_turno(t, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', g2, 'kg', 250));
  perform public.registrar_evento_turno(t, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', g3, 'kg', 700));
end $$;
grant execute on all functions in schema pg_temp to authenticated;

select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.ingredientes(:'t', :'g1', :'g2', :'g3') \gset

-- ═════ 1. HIS-EXT pendiente: el caso tal cual ═════
reset role;
select public.calcular_estimado_turno(:'t') as e \gset
select pg_temp.verificar((:'e'::jsonb ->> 'total_kg')::numeric = 9350 and (:'e'::jsonb ->> 'materia_prima_kg')::numeric = 8505.2, '1 · 11 h × 1.000 × 0,85 = 9.350 kg; (9.350 − 1.100) ÷ 0,97 = 8.505,2 kg de materia prima');
select pg_temp.verificar(pg_temp.soya(:'t') = 3605.2 and pg_temp.pend(:'t') = 4900, '1 · solo se asientan 3.605,2 kg de soya: 4.900 kg quedan por declarar');
select pg_temp.verificar(round(9350 / (1100 + pg_temp.soya(:'t')) * 100, 1) = 198.7, '1 · de ahí salía un «rendimiento» de 198,7 %: producción completa entre materia prima incompleta');
select pg_temp.verificar(jsonb_array_length(pg_temp.rojas(:'t')) = 1 and pg_temp.rojas(:'t') -> 0 ->> 'clave' = 'his_ext_por_declarar', '1 · con el consumo pendiente no se juzga el balance');
select pg_temp.foto() as f0 \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.turno_revision_ver(:'t') as v \gset
select pg_temp.verificar((:'v'::jsonb ->> 'aplica')::boolean and :'v'::jsonb -> 'his_ext' ->> 'pendiente_kg' = '4900.0' and jsonb_array_length(:'v'::jsonb -> 'consumos') = 4, '1 · el formulario recibe los cuatro consumos y lo pendiente');
select pg_temp.verificar((select string_agg(c ->> 'producto', ', ' order by c ->> 'producto' collate "C") from jsonb_array_elements(:'v'::jsonb -> 'consumos') c) = 'Expeller 613, Poroto mungo 613, Soya industria 613, Sésamo 613', '1 · cada ingrediente con su nombre, no «Aditivo»');
select pg_temp.verificar((select count(*) = 3 from jsonb_array_elements(:'v'::jsonb -> 'consumos') c where c -> 'metodo' = 'null' and not (c ->> 'calculada')::boolean), '1 · sin método anotado, no se inventa uno');

-- ═════ 6. Sin horómetro instalado ═════
select pg_temp.verificar((select bool_and(not (q ->> 'oficial')::boolean and not (q ->> 'lectura')::boolean) from jsonb_array_elements(:'v'::jsonb -> 'equipos') q), '6 · ningún equipo tiene medición oficial: no se lee como cero horas');

-- ═════ Vista previa: exacta y sin rastro ═════
select public.his_ext_declaracion_previa(:'t', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}') as p \gset
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0', 'la vista previa no deja movimientos, registros ni constancias');
select pg_temp.verificar((:'p'::jsonb -> 'antes' ->> 'soya_kg')::numeric = 3605.2 and (:'p'::jsonb -> 'despues' ->> 'soya_kg')::numeric = 5805.2 and (:'p'::jsonb -> 'despues' ->> 'pendiente_kg')::numeric = 0, 'muestra el recálculo de la soya: 3.605,2 → 5.805,2 kg');
select pg_temp.verificar((select jsonb_object_agg(m ->> 'silo', (m ->> 'kg')::numeric) from jsonb_array_elements(:'p'::jsonb -> 'movimientos') m) = '{"Q-H1": -2700, "Q-S1": -2200}', 'y los movimientos netos: 2.700 de HIS-EXT y 2.200 más de soya; la harina no se mueve');
set role authenticated;

-- ═════ 3 y 12. Uso parcial por big bags, doble envío ═════
savepoint s3;
\set u1 '00000000-0000-4000-8000-000000006131'
select pg_temp.verificar(pg_temp.error_de(format('select public.declarar_his_ext_turno(%L, %L, %L, %L)', :'t', :'u1', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}', 'otra')) like '%cambiaron después de la vista previa%' and pg_temp.saldo('Q-H1') = 4900, '12 · con otra huella no registra nada');
select public.declarar_his_ext_turno(:'t', :'u1', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}', :'p'::jsonb ->> 'huella') as d \gset
select pg_temp.verificar(:'d'::jsonb ->> 'estado' = 'ok' and pg_temp.saldo('Q-H1') = 2200 and pg_temp.soya(:'t') = 5805.2 and pg_temp.saldo('Q-S1') = 50000 - 5805.2, '3 · uso parcial: salen 2.700 kg de HIS-EXT y el resto se asienta como soya, igual que en la vista previa');
select pg_temp.verificar(pg_temp.saldo('Q-E1') = 9350, '3 · la producción que entró al silo no cambia');
select pg_temp.verificar(public.declarar_his_ext_turno(:'t', :'u1', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"es_total":true}', 'x') ->> 'estado' = 'repetido' and pg_temp.saldo('Q-H1') = 2200, '12 · el mismo envío dos veces no descuenta dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado","kg":100}')) like '%ya está confirmado%', '12 · con la constancia puesta no se agrega otra cantidad');
select pg_temp.verificar((select c -> 'metodo' ->> 'metodo' = 'big_bags' and (c -> 'metodo' ->> 'unidades')::numeric = 3 and c -> 'metodo' ->> 'fundamento' = 'Tres big bags pesados al llenarse' from jsonb_array_elements(public.turno_revision_ver(:'t') -> 'consumos') c where c ->> 'clase' = 'subproducto'), '3 · queda el número de big bags, el peso y su fundamento');
select pg_temp.verificar(pg_temp.rojas(:'t') = '[]', '3 · con todo declarado no queda ninguna alerta roja: la pérdida prevista del 3 % no es una diferencia');

-- ═════ 13. Anular y recuperar ═════
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_confirmacion_his_ext(%L, %L)', :'t', 'x')) like 'Escriba por qué%', '13 · anular pide motivo');
select public.anular_confirmacion_his_ext(:'t', 'Faltaba un big bag') \gset
select pg_temp.verificar(pg_temp.pend(:'t') = 2200 and pg_temp.saldo('Q-S1') = 46394.8, '13 · al anular la constancia vuelve lo pendiente y la soya se devuelve');
select (:'d'::jsonb ->> 'evento_id') as ev \gset
select public.anular_evento_turno(:'ev', 'Se contó mal') \gset
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 4900 and pg_temp.saldo('Q-S1') = 46394.8 and pg_temp.pend(:'t') = 4900, '13 · anulado el consumo, HIS-01 y SI-01 quedan como al principio');
select pg_temp.verificar(jsonb_array_length(public.turno_revision_ver(:'t') -> 'constancias') = 1 and public.turno_revision_ver(:'t') -> 'constancias' -> 0 ->> 'motivo' = 'Faltaba un big bag', '13 · la constancia anulada queda en el historial con su motivo');
rollback to savepoint s3;

-- ═════ 4. Consumo pesado ═════
savepoint s4;
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado"}')) like 'Escriba los kilos usados%', '4 · vacío no es cero');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado","kg":4900.1}')) like '%no alcanza%', '4 · no se declara más de lo que hay');
select public.his_ext_declaracion_previa(:'t', '{"metodo":"pesado","kg":3180.5}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"pesado","kg":3180.5}', :'p'::jsonb ->> 'huella') as d \gset
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 1719.5 and pg_temp.pend(:'t') = 1719.5 and pg_temp.soya(:'t') = 3605.2, '4 · pesado sin decir que es todo: baja una vez y el resto sigue por declarar, sin pasar a soya');
savepoint s4b;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"pesado","kg":700}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"pesado","kg":700}', :'p'::jsonb ->> 'huella') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado","kg":700}')) like 'Ya hay una declaración igual%' and pg_temp.saldo('Q-H1') = 1019.5, '12 · repetir la misma carga desde otra pantalla se detiene');
rollback to savepoint s4b;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"no_usado"}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"no_usado"}', :'p'::jsonb ->> 'huella') \gset
select pg_temp.verificar(pg_temp.pend(:'t') = 0 and pg_temp.soya(:'t') = 5324.7, '4 · «no se usó más» asienta el resto como soya: 8.505,2 − 3.180,5');
rollback to savepoint s4;

-- ═════ 2. Confirmado que no se usó ═════
savepoint s2;
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"no_usado"}')) like 'Escriba cómo se comprobó%', '2 · «no se usó» pide cómo se comprobó');
select public.his_ext_declaracion_previa(:'t', '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}', :'p'::jsonb ->> 'huella') \gset
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 4900 and pg_temp.soya(:'t') = 8505.2 and pg_temp.pend(:'t') = 0, '2 · HIS-EXT intacto y 8.505,2 kg de soya');
select pg_temp.verificar(public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}', 'x') ->> 'estado' = 'repetido', '2 · confirmarlo dos veces no duplica');
-- ═════ 14. Calculada frente a física ═════
select pg_temp.verificar(public.turno_origen_produccion(:'t') -> 'silos' -> 0 -> 'control' = 'null' and (public.turno_origen_produccion(:'t') ->> 'calculada_kg')::numeric = 9350, '7 y 14 · la producción sigue calculada mientras no haya un control físico del silo');
reset role;
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, estado, contado_en) values
  (date_trunc('week', now())::date - 7, :'e1', 0, 0, 'ok', now() - interval '9 hours'), (date_trunc('week', now())::date, :'e1', 9350, 9100, 'ok', now() + interval '1 minute');
select pg_temp.verificar(public.turno_origen_produccion(:'t') -> 'silos' -> 0 -> 'control' ->> 'tipo' = 'conteo', '14 · con conteo antes y después, el silo del turno tiene control físico');
select pg_temp.verificar((select (x -> 'comprobado' ->> 'calculada_kg')::numeric = 9350 and (x -> 'comprobado' ->> 'comprobada_kg')::numeric = 9100 from jsonb_array_elements(public.produccion_calculada_comprobada()) x where x ->> 'silo' = 'Q-E1')
  and pg_temp.saldo('Q-E1') = 9350, '14 · calculada 9.350 kg, comprobada 9.100 kg: se muestran por separado y el saldo no se ajusta solo');
rollback to savepoint s2;

-- ═════ 5. Ingredientes sin respaldo y método de cada consumo ═════
savepoint s5;
select c ->> 'id' as cse from jsonb_array_elements(:'v'::jsonb -> 'consumos') c where c ->> 'producto' = 'Sésamo 613' \gset
select c ->> 'id' as cso from jsonb_array_elements(:'v'::jsonb -> 'consumos') c where (c ->> 'calculada')::boolean \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.indicar_metodo_consumo(%L, %L)', :'cse', '{"metodo":"sacos","unidades":5,"peso_unidad_kg":50}')) like '5 × 50 kg son 250 kg y el registro dice 150 kg%', '5 · la cuenta de sacos debe dar lo registrado');
select public.indicar_metodo_consumo(:'cse', '{"metodo":"sacos","unidades":3,"peso_unidad_kg":50}') \gset
select public.indicar_metodo_consumo(:'cse', '{"metodo":"sacos","unidades":3,"peso_unidad_kg":50}') \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from public.consumo_determinaciones where evento_id = :'cse') and pg_temp.foto() = :'f0', '5 · el método se anota una vez y no cambia existencias');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.indicar_metodo_consumo(%L, %L)', :'cso', '{"metodo":"pesado"}')) like 'Esta cantidad la calcula%', '5 · lo calculado no se puede presentar como pesado');
select pg_temp.verificar(pg_temp.error_de(format('select public.indicar_metodo_consumo(%L, %L)', :'cse', '{"metodo":"sin_respaldo"}')) like 'Escriba qué se buscó%', '5 · «sin respaldo» lleva explicación');
select public.indicar_metodo_consumo(:'cse', '{"metodo":"sin_respaldo","fundamento":"No aparece la boleta de balanza"}') \gset
select pg_temp.verificar((select bool_or(a ->> 'clave' = 'consumo_sin_respaldo' and (a ->> 'bloquea')::boolean and a ->> 'texto' like '%Sésamo 613 150%') from jsonb_array_elements(pg_temp.rojas(:'t')) a), '5 · una cantidad sin respaldo impide aprobar y dice cuál es');
select public.indicar_metodo_consumo(:'cse', '{"metodo":"estimado","fundamento":"Tres sacos a ojo, sin balanza"}') \gset
select pg_temp.verificar(pg_temp.rojas(:'t')::text not like '%consumo_sin_respaldo%' and (select estimada from public.eventos_turno where id = :'cse'), '5 · estimada con su fundamento deja de bloquear y queda marcada como estimada');
rollback to savepoint s5;

-- ═════ Avances y dato histórico sin respaldo ═════
savepoint s6;
\set a1 '00000000-0000-4000-8000-000000006132'
select public.guardar_avance_revision(:'t', :'a1', '{"clave":"his_ext","estado":"borrador","datos":{"metodo":"big_bags","unidades":"3"}}') \gset
select pg_temp.verificar(public.guardar_avance_revision(:'t', :'a1', '{"clave":"his_ext","estado":"borrador","datos":{}}') ->> 'estado' = 'repetido', 'un avance repetido no se guarda dos veces');
select pg_temp.usar(:'ger') \gset
select public.guardar_avance_revision(:'t', gen_random_uuid(), '{"clave":"his_ext","estado":"en_gestion","responsable":"Jefe 613","nota":"Buscar la planilla de big bags"}') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_avance_revision(%L, %L, %L)', :'t', gen_random_uuid(), '{"clave":"his_ext","estado":"sin_respaldo","nota":"no hay"}')) like 'Escriba qué se buscó%', 'dato histórico sin respaldo: pide explicación');
select public.guardar_avance_revision(:'t', gen_random_uuid(), '{"clave":"his_ext","estado":"sin_respaldo","nota":"No hay planilla ni testigos de ese turno"}') \gset
select pg_temp.verificar(pg_temp.rojas(:'t') -> 0 ->> 'texto' like 'HIS-EXT sin respaldo: hasta 4.900,0 kg%' and pg_temp.pend(:'t') = 4900, 'marcado sin respaldo sigue bloqueado: no se convierte en cero');
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0', 'guardar avances no mueve inventario');
select pg_temp.verificar(jsonb_array_length(public.revision__silos(:'t')) = 1 and (select count(*) = 3 from public.turno_revision_avances where turno_id = :'t'), 'los tres avances quedan en el historial');
set role authenticated;

-- ═════ Permisos: los de siempre ═════
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado","kg":10}')) like 'Solo la tableta%' and pg_temp.error_de(format('select public.indicar_metodo_consumo(%L, %L)', :'cse', '{"metodo":"pesado"}')) like 'Solo la tableta%', 'Gerencia guarda avances pero no registra consumos, igual que hoy');
select pg_temp.usar(:'com') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_revision_ver(%L)', :'t')) like 'No tiene acceso%' and pg_temp.error_de(format('select public.guardar_avance_revision(%L, %L, %L)', :'t', gen_random_uuid(), '{"clave":"his_ext","estado":"en_gestion","nota":"hola"}')) like 'Solo planta%', 'Portería no ve ni guarda');
select pg_temp.verificar(pg_temp.error_de('insert into public.consumo_determinaciones (evento_id, metodo) values (gen_random_uuid(), ''pesado'')') like '%permission denied%' and pg_temp.error_de('insert into public.turno_revision_avances (id, turno_id, clave, estado) values (gen_random_uuid(), gen_random_uuid(), ''x'', ''borrador'')') like '%permission denied%', 'las tablas no se escriben por fuera');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.turno_revision_ver(uuid)', 'execute') and not has_function_privilege('authenticated', 'public.his_ext__declarar(uuid, uuid, jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.consumo__guardar_metodo(uuid, numeric, jsonb)', 'execute'), 'sin acceso anónimo ni a las funciones internas');
rollback to savepoint s6;

-- ═════ 11. Turno devuelto y corregido fuera de las 2 horas ═════
savepoint s7;
reset role;
select set_config('session_replication_role', 'replica', true) \gset
update public.turnos_planta set cerrado_en = now() - interval '3 hours' where id = :'t';
select set_config('session_replication_role', 'origin', true) \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t', '{"metodo":"pesado","kg":10}')) like 'Pasaron más de 2 horas%' and public.turno_revision_ver(:'t') ->> 'rechaza' like 'Pasaron más de 2 horas%', '11 · cerrado hace más de 2 horas no acepta la declaración y dice por qué');
select pg_temp.usar(:'pro') \gset
select public.devolver_turno(:'t', 'Declare el HIS-EXT usado: hasta 4.900 kg en Q-H1') \gset
select pg_temp.usar(:'tab') \gset
select public.his_ext_declaracion_previa(:'t', '{"metodo":"estimado","kg":3000,"fundamento":"Medio big bag por hora, según el jefe","es_total":true}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"estimado","kg":3000,"fundamento":"Medio big bag por hora, según el jefe","es_total":true}', :'p'::jsonb ->> 'huella') \gset
reset role;
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 1900 and pg_temp.pend(:'t') = 0 and (select count(*) = 1 from public.turnos_historial where turno_id = :'t' and accion = 'devuelto'), '11 · devuelto, se declara y queda en el historial');
rollback to savepoint s7;

-- ═════ 8, 9 y 10. Silo compartido, envasados y capacidad ═════
savepoint s8;
reset role;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.asentar(:'t2') \gset
select public.revision__silos(:'t') -> 0 as q \gset
select pg_temp.verificar((:'q'::jsonb ->> 'turno_kg')::numeric = 9350 and (:'q'::jsonb ->> 'otros_turnos_kg')::numeric = 9350 and (:'q'::jsonb ->> 'saldo_kg')::numeric = 18700 and jsonb_array_length(:'q'::jsonb -> 'turnos') = 2, '8 · silo compartido: 9.350 kg de este turno y 9.350 de otro, por separado');
select pg_temp.verificar(pg_temp.pend(:'t') = 4900 and pg_temp.pend(:'t2') = 4900, '8 · los dos turnos esperan el mismo saldo de HIS-EXT…');
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.turno_revision_ver(:'t') -> 'conciliacion' -> 'turnos') = 2 and (public.turno_revision_ver(:'t') -> 'conciliacion' ->> 'his_max_kg')::numeric = 4900, '8 · …y el formulario los concilia juntos para no contarlo dos veces');
reset role;
-- Envasado: sale del silo a un lote en sacos. No es otra producción.
create function pg_temp.envasar(silo uuid, lin uuid, prod uuid, sacos int, est text) returns uuid language plpgsql security definer as $$
declare v_env uuid; v_lote uuid; v_origen public.lotes_producidos;
begin
  select * into v_origen from public.lotes_producidos where silo_id = silo and clase = 'terminado' and saldo_kg > 0 order by creado_en limit 1;
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos)
  values (prod, 'QH-613-S' || sacos, current_date, 'saco_50', est, 'produccion', 'terminado', sacos, sacos * 50) returning id into v_lote;
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en, detalle)
  values (gen_random_uuid(), silo, lin, prod, 'saco_50', sacos, sacos * 50, 'nominal', now(), jsonb_build_object('partes', jsonb_build_array(jsonb_build_object('origen_id', v_origen.id, 'lote_id', v_lote, 'kg', sacos * 50)))) returning id into v_env;
  insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id) values (v_origen.id, 'consumo', -sacos * 50, v_env);
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (v_lote, 'produccion', sacos, sacos * 50, v_env);
  return v_lote;
end $$;
select pg_temp.envasar(:'e1', :'lin', :'prod', 100, 'liberado') as l1 \gset
select public.revision__silos(:'t') -> 0 as q \gset
select public.revision__lotes(:'t') -> 0 as l \gset
select pg_temp.verificar((:'q'::jsonb ->> 'envasado_kg')::numeric = -5000 and (:'q'::jsonb ->> 'saldo_kg')::numeric = 13700 and (:'q'::jsonb ->> 'turno_kg')::numeric = 9350, '9 · envasado parcial: sale del silo como transferencia y la producción del turno sigue en 9.350 kg');
select pg_temp.verificar((:'q'::jsonb ->> 'antes_kg')::numeric + (:'q'::jsonb ->> 'turno_kg')::numeric + (:'q'::jsonb ->> 'otros_turnos_kg')::numeric + (:'q'::jsonb ->> 'envasado_kg')::numeric + (:'q'::jsonb ->> 'ajustes_kg')::numeric = (:'q'::jsonb ->> 'saldo_kg')::numeric, '9 · antes + turno + otros + envasado + ajustes = saldo del silo');
select pg_temp.verificar((:'l'::jsonb ->> 'turnos')::int = 2 and (:'l'::jsonb ->> 'envasado_kg')::numeric = 5000 and (:'l'::jsonb -> 'envasados' -> 0 ->> 'disponible_kg')::numeric = 5000, '8 · el lote es de dos turnos: lo envasado se muestra del lote, no de un turno');
select pg_temp.envasar(:'e1', :'lin', :'prod', 274, 'en_analisis') as l2 \gset
select public.revision__lotes(:'t') -> 0 as l \gset
select pg_temp.verificar((public.revision__silos(:'t') -> 0 ->> 'saldo_kg')::numeric = 0 and (:'l'::jsonb ->> 'envasado_kg')::numeric = 18700, '9 · envasado total: el silo queda en cero');
select pg_temp.verificar((select sum((b ->> 'disponible_kg')::numeric) = 5000 and bool_or(b ->> 'impedimento' = 'En análisis') from jsonb_array_elements(:'l'::jsonb -> 'envasados') b), '9 · solo lo liberado por Calidad queda disponible para despacho');
rollback to savepoint s8;
savepoint s10;
reset role;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t3 \gset
select pg_temp.asentar(:'t2') \gset
select pg_temp.asentar(:'t3') \gset
select pg_temp.verificar((public.revision__silos(:'t') -> 0 ->> 'saldo_kg')::numeric = 28050 and (public.revision__silos(:'t') -> 0 ->> 'capacidad_kg')::numeric = 21700, '10 · silo sobre su capacidad: 28.050 kg calculados en 21.700');
-- Aprobar exige la revisión escrita; registrar y cerrar no.
create function pg_temp.exceso(t uuid) returns boolean language sql security definer as $$ select coalesce(bool_or(a ->> 'clave' = 'silo_sobre_capacidad' and (a ->> 'bloquea')::boolean), false) from jsonb_array_elements(public.alertas_rojas_turno_interna(t)) a $$;
create function pg_temp.justificar(t uuid, nota text) returns text language plpgsql as $$ begin perform public.guardar_avance_revision(t, gen_random_uuid(), jsonb_build_object('clave', 'silo:Q-E1', 'estado', 'justificado', 'nota', nota)); return ''; exception when others then return sqlerrm; end $$;
grant execute on function pg_temp.exceso(uuid), pg_temp.justificar(uuid, text) to authenticated;
select pg_temp.foto() as fx \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(silo = 'Q-E1' and saldo_kg = 28050 and capacidad_kg = 21700 and not justificado) from public.revision__silos_excedidos(:'t')), '10 · el exceso se detecta en el silo que llenó el turno');
select pg_temp.usar(:'tab') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.exceso(:'t') and pg_temp.exceso(:'t2') and not (public.turno_revision_ver(:'t') ->> 'justifica')::boolean and pg_temp.justificar(:'t', 'Contado: faltan sacos por registrar') like 'Solo producción, gerencia%', '10 · el exceso impide aprobar y la tableta de planta no lo justifica');
select public.his_ext_declaracion_previa(:'t', '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}') as p \gset
savepoint s10a;
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}', :'p'::jsonb ->> 'huella') \gset
select pg_temp.verificar(pg_temp.pend(:'t') = 0, '10 · con el silo excedido se sigue registrando en el turno');
select pg_temp.usar(:'pro') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'t', 'Con motivo')) like 'No se puede aprobar: Q-E1 figura con 28.050,0 kg y caben 21.700,0 kg%', '10 · ni con motivo se aprueba sin la justificación, y dice cuánto figura y cuánto cabe');
select pg_temp.verificar(pg_temp.justificar(:'t', 'muy corta') like 'Escriba qué se revisó%' and pg_temp.error_de(format('select public.guardar_avance_revision(%L, gen_random_uuid(), %L)', :'t', '{"clave":"silo:Q-S1","estado":"justificado","nota":"Silo que no está excedido"}')) like 'Ese silo ya no supera%', '10 · la justificación lleva explicación y es del silo excedido');
select pg_temp.verificar(pg_temp.justificar(:'t', 'Contado: faltan 130 sacos por registrar') = '' and not pg_temp.exceso(:'t') and pg_temp.exceso(:'t2'), '10 · con la justificación deja de impedir, solo en ese turno');
select pg_temp.verificar((select a -> 'datos' ->> 'saldo_kg' = '28050.0' and a -> 'datos' ->> 'capacidad_kg' = '21700.0' and a ->> 'por' is not null and a ->> 'en' is not null from jsonb_array_elements(public.turno_revision_ver(:'t') -> 'avances') a where a ->> 'estado' = 'justificado'), '10 · queda con autor, fecha y los kilos que figuraban');
select pg_temp.verificar(pg_temp.saldo('Q-E1') = 28050, '10 · justificar no ajusta el silo');
select public.aprobar_turno(:'t', 'Revisado con el conteo del silo') \gset
reset role;
select pg_temp.verificar((select estado = 'aprobado' from public.turnos_planta where id = :'t') and pg_temp.saldo('Q-E1') = 28050, '10 · justificado, el turno se aprueba y las existencias quedan igual');
rollback to savepoint s10a;
-- El exceso crece después de justificar: se revisa de nuevo. Si el silo baja de su capacidad, ya no hace falta.
reset role;
select pg_temp.usar(:'ger') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.justificar(:'t', 'Contado: faltan 130 sacos por registrar') = '' and not pg_temp.exceso(:'t'), '10 · Gerencia también justifica');
reset role;
select pg_temp.verificar(pg_temp.foto() = :'fx', '10 · la justificación no mueve inventario');
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg) select id, 'ajuste', 'conteo', 'Conteo de prueba', 500 from public.lotes_producidos where silo_id = :'e1' and saldo_kg > 0 order by creado_en limit 1;
select pg_temp.verificar(pg_temp.exceso(:'t'), '10 · si el exceso crece, la justificación anterior ya no alcanza');
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg) select id, 'ajuste', 'conteo', 'Conteo de prueba', -7000 from public.lotes_producidos where silo_id = :'e1' and saldo_kg > 7000 order by creado_en limit 1;
select pg_temp.verificar(not pg_temp.exceso(:'t') and not pg_temp.exceso(:'t2'), '10 · con el silo dentro de su capacidad no se pide nada');
rollback to savepoint s10;
-- Cerrar un turno con el silo excedido, y regularizar uno anterior a la declaración de HIS-EXT.
savepoint s10;
reset role;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.turno(1, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as t3 \gset
select pg_temp.asentar(:'t2') \gset
select pg_temp.asentar(:'t3') \gset
select pg_temp.turno(3, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as ta \gset
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'ta';
select pg_temp.asentar(:'ta') \gset
select pg_temp.verificar((select estado = 'cerrado' from public.turnos_planta where id = :'ta') and exists (select 1 from public.eventos_turno where turno_id = :'ta' and tipo = 'llenado' and anulado_en is null), '10 · con el silo excedido el turno se cierra y asienta su producción');
select set_config('session_replication_role', 'replica', true) \gset
update public.lineas_planta set his_ext_registro_desde = now() + interval '1 day' where id = :'lin';
select set_config('session_replication_role', 'origin', true) \gset
create function pg_temp.exceso(t uuid) returns boolean language sql security definer as $$ select coalesce(bool_or(a ->> 'clave' = 'silo_sobre_capacidad' and (a ->> 'bloquea')::boolean), false) from jsonb_array_elements(public.alertas_rojas_turno_interna(t)) a $$;
select pg_temp.verificar(not public.his_ext_por_registro(:'lin', now()) and pg_temp.exceso(:'t'), '10 · un turno anterior a la regla de HIS-EXT también pide la justificación');
select pg_temp.usar(:'ger') \gset
set role authenticated;
select public.guardar_avance_revision(:'t', gen_random_uuid(), '{"clave":"silo:Q-E1","estado":"justificado","nota":"Turno histórico: el silo se contó después y se envasó"}') \gset
reset role;
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(public.alertas_rojas_turno_interna(:'t')) a where a ->> 'clave' = 'silo_sobre_capacidad'), '10 · y con ella se puede regularizar');
rollback to savepoint s10;

-- ═════ 15. Balance completo con desviación real ═════
savepoint s15;
reset role;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values (:'his', 'QP-613-2', current_date - 1, 'granel', 'liberado', 'produccion', 'subproducto', 9000, :'h1', now() - interval '1 day');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo = 'QP-613-2' and saldo_kg = 0;
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"pesado","kg":11000,"es_total":true}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"pesado","kg":11000,"es_total":true}', :'p'::jsonb ->> 'huella') \gset
select pg_temp.verificar((select bool_or(a ->> 'clave' = 'aprobar_balance_fuera' and a ->> 'texto' like '%+20,0 \%%') from jsonb_array_elements(pg_temp.rojas(:'t')) a), '15 · con todo declarado y 11.000 kg de HIS-EXT, sobran 2.420 kg: se muestra la desviación de +20,0 %');
select pg_temp.usar(:'adm') \gset
select pg_temp.verificar((public.alertas_turno(:'t') ->> 'pide_motivo')::boolean, '15 · y aprobar exige explicarla');
reset role;
-- Sin soya suficiente: faltan kilos por asentar y también es una desviación.
rollback to savepoint s15;
savepoint s15b;
reset role;
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg) select id, 'ajuste', 'conteo', 'Conteo de prueba', -46000 from public.lotes_producidos where codigo = 'QS-613-1';
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}') as p \gset
select pg_temp.verificar((:'p'::jsonb -> 'despues' ->> 'faltante_kg')::numeric > 0, '15 · la vista previa avisa si no hay soya suficiente en el silo');
reset role;
rollback to savepoint s15b;

-- ═════ 16. Dos mañanas seguidas pendientes sobre un solo saldo de HIS-EXT ═════
savepoint s18;
reset role;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g3', 'kg', 1300)) \gset
reset role;
-- La prueba corre en una sola transacción: el cierre va un minuto antes para que las declaraciones sean posteriores.
select set_config('session_replication_role', 'replica', true) \gset
update public.turnos_planta set cerrado_en = now() - interval '1 minute' where id in (:'t', :'t2');
select set_config('session_replication_role', 'origin', true) \gset
select pg_temp.saldo('Q-S1') as ss \gset
select pg_temp.foto() as f18 \gset
create function pg_temp.con() returns jsonb language sql as $$ select public.his_ext_conciliacion() $$;
create function pg_temp.fila(t uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.his_ext_conciliacion() -> 'turnos') x where x ->> 'turno_id' = t::text $$;
create function pg_temp.declarar(t uuid, d jsonb) returns text language plpgsql as $$ begin return public.declarar_his_ext_turno(t, gen_random_uuid(), d, public.his_ext_declaracion_previa(t, d) ->> 'huella') ->> 'estado'; exception when others then return sqlerrm; end $$;
grant execute on function pg_temp.con(), pg_temp.fila(uuid), pg_temp.declarar(uuid, jsonb) to authenticated;
set role authenticated;
select pg_temp.con() as c \gset
select pg_temp.verificar((:'c'::jsonb -> 'his' ->> 'saldo_kg')::numeric = 4900 and (:'c'::jsonb ->> 'total_kg')::numeric = 9800 and (:'c'::jsonb ->> 'his_max_kg')::numeric = 4900 and (:'c'::jsonb -> 'soya' ->> 'saldo_kg')::numeric = :ss, '16 · lo que falta asignar (9.800 kg) se muestra aparte del saldo de HIS-EXT (4.900 kg)');
select pg_temp.verificar(:'c'::jsonb -> 'turnos' -> 0 ->> 'turno_id' = :'t' and :'c'::jsonb -> 'turnos' -> 1 ->> 'turno_id' = :'t2' and (select bool_and((x ->> 'pendiente_kg')::numeric = 4900) from jsonb_array_elements(:'c'::jsonb -> 'turnos') x), '16 · los dos turnos en orden, cada uno con lo suyo');
select pg_temp.verificar((:'c'::jsonb -> 'proyeccion' ->> 'his_min')::numeric = 0 and (:'c'::jsonb -> 'proyeccion' ->> 'soya_max')::numeric = :ss - 4900 and (:'c'::jsonb -> 'proyeccion' ->> 'soya_min')::numeric = :ss - 9800 and (:'c'::jsonb -> 'proyeccion' ->> 'suma')::numeric = :ss + 4900 - 9800, '16 · saldos proyectados de los dos silos y su suma, que no depende de quién lo usó');
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f18' and pg_temp.soya(:'t2') = pg_temp.soya(:'t') - 206.2, '16 · conciliar no reserva ni descuenta, y lo desconocido no pasó a soya');
set role authenticated;
-- El primero usa todo: el segundo sigue pendiente y ya no tiene de dónde declarar HIS-EXT.
savepoint s18a;
select pg_temp.verificar(pg_temp.declarar(:'t', '{"metodo":"pesado","kg":4900,"es_total":true}') = 'ok', '16 · el primer turno declara los 4.900 kg');
select pg_temp.verificar(pg_temp.pend(:'t2') = 4900 and (pg_temp.fila(:'t2') ->> 'his_max_kg')::numeric = 0 and (pg_temp.con() ->> 'total_kg')::numeric = 4900, '16 · el segundo conserva sus 4.900 kg por asignar y ve que no queda HIS-EXT');
select pg_temp.verificar(pg_temp.rojas(:'t2') -> 0 ->> 'texto' like '%4.900,0 kg de consumo por asignar; quedan 0,0 kg de HIS-EXT%', '16 · no se aprueba ni desaparece el pendiente al agotarse el saldo');
select pg_temp.verificar(pg_temp.declarar(:'t2', '{"metodo":"pesado","kg":100}') like 'Quedan 0,0 kg de HIS-EXT para este turno%', '16 · no puede declarar lo que ya usó el otro');
select pg_temp.verificar(pg_temp.soya(:'t2') = 3605.2 - 206.2, '16 · y nada pasó a soya sin que alguien lo confirme');
select pg_temp.verificar(pg_temp.declarar(:'t2', '{"metodo":"no_usado","fundamento":"El saldo salió completo en el turno anterior"}') = 'ok', '16 · el segundo confirma que no usó HIS-EXT');
select pg_temp.verificar(pg_temp.saldo('Q-S1') = :ss - 4900 and pg_temp.saldo('Q-H1') = 0 and pg_temp.con() -> 'turnos' = '[]', '16 · confirmado, el resto sale de soya y los silos quedan en lo proyectado');
select pg_temp.verificar((select count(*) = 2 and min((r -> 'datos' -> 'antes' ->> 'his_kg')::numeric) = 0 and max((r -> 'datos' -> 'antes' ->> 'his_kg')::numeric) = 4900 and bool_or((r -> 'datos' -> 'antes' ->> 'soya_kg')::numeric = :ss and (r -> 'datos' -> 'despues' ->> 'soya_kg')::numeric = :ss - 4900) from jsonb_array_elements(pg_temp.con() -> 'regularizados') r), '16 · cada declaración guarda los saldos de antes y después');
rollback to savepoint s18a;
-- El primero usa una parte; anular devuelve la disponibilidad.
savepoint s18b;
select pg_temp.verificar(pg_temp.declarar(:'t', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":1000,"fundamento":"Pesados al llenarse","es_total":true}') = 'ok', '16 · el primero declara tres big bags');
select pg_temp.verificar(pg_temp.pend(:'t2') = 4900 and (pg_temp.fila(:'t2') ->> 'his_max_kg')::numeric = 1900, '16 · con 3.000 kg declarados, al segundo le quedan 1.900 de HIS-EXT para sus 4.900 kg');
select pg_temp.verificar(pg_temp.saldo('Q-S1') = :ss - 1900 and (pg_temp.con() -> 'proyeccion' ->> 'suma')::numeric = :ss + 4900 - 9800, '16 · la suma proyectada no cambia');
select e.id as ev from public.eventos_turno e where e.turno_id = :'t' and e.tipo = 'consumo' and e.clase = 'subproducto' and e.anulado_en is null \gset
select public.anular_evento_turno(:'ev', 'Cantidad mal anotada') \gset
select pg_temp.verificar((pg_temp.fila(:'t2') ->> 'his_max_kg')::numeric = 4900 and pg_temp.pend(:'t2') = 4900, '16 · al anularla, la disponibilidad vuelve');
rollback to savepoint s18b;
-- Fechas: vale el HIS-EXT producido hasta ese día aunque se registre después; el de otro día, no.
savepoint s18c;
reset role;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values
  (:'his', 'QP-613-8', current_date - 3, 'granel', 'liberado', 'produccion', 'subproducto', 700, :'h1', now() + interval '1 minute'), (:'his', 'QP-613-9', current_date + 1, 'granel', 'liberado', 'produccion', 'subproducto', 800, :'h1', now() + interval '1 minute');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'produccion', kg_producidos from public.lotes_producidos where codigo in ('QP-613-8', 'QP-613-9') and saldo_kg = 0;
select pg_temp.verificar(public.his_ext__saldo_turno(:'t') = 5600 and pg_temp.pend(:'t') = 4900, '16 · suma el lote de días anteriores registrado tarde y no el de un día posterior');
rollback to savepoint s18c;
-- Un ajuste de conteo posterior al cierre no borra lo pendiente.
savepoint s18d;
reset role;
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg, creado_en) select id, 'ajuste', 'conteo', 'Conteo de prueba', -4900, now() + interval '1 minute' from public.lotes_producidos where codigo = 'QP-613-1';
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 0 and pg_temp.pend(:'t') = 4900 and pg_temp.pend(:'t2') = 4900, '16 · un ajuste por conteo no convierte lo pendiente en cero ni en soya');
rollback to savepoint s18d;
select pg_temp.usar(:'com') \gset
set role authenticated;
select pg_temp.verificar(public.his_ext_conciliacion() is null, '16 · Portería no ve la conciliación');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.his_ext_conciliacion()', 'execute') and not has_function_privilege('authenticated', 'public.his_ext__saldo_turno(uuid)', 'execute'), '16 · sin acceso anónimo ni a la función interna');
rollback to savepoint s18;

-- ═════ Con el turno todavía abierto: el cálculo avanza con las horas y la declaración vale igual ═════
savepoint s17;
reset role;
select pg_temp.turno(3, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as ta \gset
select set_config('session_replication_role', 'replica', true) \gset
delete from public.horas_efectivas_turno where turno_id = :'ta';
select set_config('session_replication_role', 'origin', true) \gset
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.his_ext_declaracion_previa(:'ta', '{"metodo":"pesado","kg":500}') as p \gset
reset role;
select set_config('session_replication_role', 'replica', true) \gset
update public.turnos_planta set abierto_en = abierto_en - interval '20 minutes' where id = :'ta';
select set_config('session_replication_role', 'origin', true) \gset
set role authenticated;
select pg_temp.verificar(public.declarar_his_ext_turno(:'ta', gen_random_uuid(), '{"metodo":"pesado","kg":500}', :'p'::jsonb ->> 'huella') ->> 'estado' = 'ok' and pg_temp.saldo('Q-H1') = 4400, 'con el turno abierto se declara aunque las horas avancen, y baja una vez');
reset role;
rollback to savepoint s17;

-- ═════ Merma comprobada: es parte de la pérdida prevista, no se crea sola ═════
savepoint s16;
reset role;
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}', :'p'::jsonb ->> 'huella') \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'motivo_id', :'polvo', 'kg', 120)) \gset
select pg_temp.verificar(pg_temp.rojas(:'t') = '[]' and (select count(*) = 1 from public.eventos_turno where turno_id = :'t' and tipo = 'merma'), 'la merma registrada no se duplica con la pérdida prevista y el sistema no agrega ninguna');
reset role;
rollback to savepoint s16;

-- ═════ Un turno anterior a la declaración conserva su regla ═════
reset role;
select set_config('session_replication_role', 'replica', true) \gset
update public.lineas_planta set his_ext_registro_desde = now() where id = :'lin';
select set_config('session_replication_role', 'origin', true) \gset
select pg_temp.verificar(not (select public.his_ext_por_registro(:'lin', now() - interval '8 hours')), 'antes de la fecha de HIS-EXT, la regla de balance es la anterior');
rollback;
