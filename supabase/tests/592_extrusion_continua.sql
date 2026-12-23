-- Extrusión continua (Gerencia, 23-dic-2026): fórmulas por línea, ingredientes con peso conocido, soya estimada y HIS-EXT
-- descontado solo por lo registrado. Compara existencias antes y después. Todo se deshace al final. Datos inventados.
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
create function pg_temp.lote(l uuid) returns numeric language sql security definer as $$ select saldo_kg from public.lotes_producidos where id = l $$;
create function pg_temp.hace(h numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
grant execute on all functions in schema pg_temp to authenticated;

insert into auth.users (email) values ('adm592@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('tab592@ficticio.test') returning id as tab \gset
insert into auth.users (email) values ('con592@ficticio.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'con';
insert into public.erp_cargos (usuario_id, cargo) values (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 592', 'terminado', 'HZ', 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 592', 'materia_prima', 'ZS') returning id as soya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 592', 'aditivo', 'ZE') returning id as ses \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Expeller 592', 'aditivo', 'ZX') returning id as expe \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Subproducto 592', 'subproducto', 'ZH') returning id as his \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Z-S1','Z-S2','Z-G1','Z-G3','Z-H1']) x;
select id as s1 from public.silos where codigo = 'Z-S1' \gset
select id as s2 from public.silos where codigo = 'Z-S2' \gset
select id as g1 from public.silos where codigo = 'Z-G1' \gset
select id as g3 from public.silos where codigo = 'Z-G3' \gset
select id as h1 from public.silos where codigo = 'Z-H1' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, materia_prima_id, silo_materia_prima_id, silos_aditivos)
values ('harina_continua', 'Harina 592', 592, true, :'prod', 2000, 'estimado', 1.00, :'soya', :'s1', array[:'g1', :'g3']::uuid[]) returning id as lin \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E1', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e1 \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'Z-E2', (select tipo from public.silos limit 1), :'lin', :'prod', 50000 returning id as e2 \gset
update public.lineas_planta set silo_llenado_id = :'e1' where id = :'lin';
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 592', 'his_ext', 992, :'h1', :'his');
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora A592', 1000) returning id as eqa \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora B592', 1000) returning id as eqb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Z592', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'ZS-592-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s1'),
  (:'soya', 'ZS-592-2', current_date - 8, 'granel', 'liberado', 'recepcion', 'materia_prima', 50000, :'s2'),
  (:'ses', 'ZE-592-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 1000, :'g1'),
  (:'expe', 'ZX-592-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'expe', 'ZX-592-2', current_date - 7, 'granel', 'retenido', 'recepcion', 'aditivo', 5000, :'g3'),
  (:'his', 'ZH-592-1', current_date - 2, 'granel', 'liberado', 'produccion', 'subproducto', 9000, :'h1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo like 'Z_-592-_' and saldo_kg = 0;
select id as lse from public.lotes_producidos where codigo = 'ZE-592-1' \gset
select id as lret from public.lotes_producidos where codigo = 'ZX-592-2' \gset
select id as lhis from public.lotes_producidos where codigo = 'ZH-592-1' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 592', '5920', true) as jefe \gset
reset role;

-- 0. Antes de activar: el cálculo anterior no cambia y no se registran ingredientes.
set session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica, correccion_hasta)
values (:'lin', current_date - 3, :'pl', :'jefe', now() - interval '60 hours', 'cerrado', now() - interval '48 hours', :'jefe', :'tab', '06:00', '18:00', false, true, now() + interval '2 hours') returning id as viejo \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (:'viejo', :'eqa', 4, 'manual'), (:'viejo', :'eqb', 4, 'manual');
set session_replication_role = origin;
select public.calcular_estimado_turno(:'viejo') as v0 \gset
select pg_temp.verificar((:'v0'::jsonb ->> 'his_ext_kg')::numeric = 8247.4 and (:'v0'::jsonb ->> 'soya_kg')::numeric = 0, 'cálculo anterior: con 9.000 kg de HIS-EXT disponibles el sistema los supone todos usados y nada de soya');
set role authenticated;
select pg_temp.verificar(not (public.turno_ingredientes_ver(:'viejo') ->> 'activo')::boolean, 'un turno anterior no usa el registro de ingredientes');
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'viejo', '{"uid":"00000000-0000-4000-8000-000000000592"}')) like 'Este turno usa el cálculo anterior%', 'y no admite incorporaciones');

-- 1. Fórmulas y rendimiento: versiones y autorización.
select pg_temp.verificar(pg_temp.error_de(format('select public.linea_ingredientes_activar(%L, true, array[%L]::uuid[], %L)', :'lin', :'s1', 'Prueba de activación')) like 'Primero apruebe el rendimiento%', 'no se activa sin rendimiento aprobado');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_guardar(null, %L)', '{}')) like 'Solo Producción%', 'la tableta no crea fórmulas');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select public.rendimiento_mezcla_proponer(:'lin', '{"rendimiento_pct":80,"respaldo":"Ensayo ficticio de prueba"}') as rend \gset
select public.rendimiento_mezcla_decidir(:'rend', true, 'Aprobado para la prueba') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_guardar(null, %L)', jsonb_build_object('linea_id', :'lin', 'codigo', 'z-a', 'nombre', 'Mala', 'ingredientes', jsonb_build_array(jsonb_build_object('producto_id', :'soya', 'pct', 90))))) like 'Los porcentajes suman 90%', 'los porcentajes deben sumar 100');
select public.formulacion_guardar(null, jsonb_build_object('linea_id', :'lin', 'codigo', 'z-a', 'nombre', 'Fórmula A', 'cantidad_objetivo_kg', 10000, 'ingredientes', jsonb_build_array(
  jsonb_build_object('producto_id', :'soya', 'pct', 70), jsonb_build_object('producto_id', :'his', 'pct', 10), jsonb_build_object('producto_id', :'ses', 'pct', 5), jsonb_build_object('producto_id', :'expe', 'pct', 15)))) as va \gset
select public.formulacion_guardar(null, jsonb_build_object('linea_id', :'lin', 'codigo', 'z-b', 'nombre', 'Fórmula B', 'ingredientes', jsonb_build_array(
  jsonb_build_object('producto_id', :'soya', 'pct', 90), jsonb_build_object('producto_id', :'expe', 'pct', 10)))) as vb \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_decidir(%L, %L, %L, %L)', :'va', 'aprobar', current_date - 5, 'Hacia atrás')) like 'La vigencia empieza hoy%', 'una fórmula no se aprueba hacia atrás');
select public.formulacion_decidir(:'va', 'aprobar', (now() at time zone 'America/La_Paz')::date, 'Aprobada en prueba') \gset
select public.formulacion_decidir(:'vb', 'aprobar', (now() at time zone 'America/La_Paz')::date, 'Aprobada en prueba') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_guardar(%L, %L)', :'va', '{}')) like '%cree una versión nueva%', 'una versión aprobada no se edita');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.formulacion_ingredientes set pct = 60 where version_id = %L and producto_id = %L', :'va', :'soya')) like 'La versión ya se decidió%', 'ni siquiera directamente en la base');
set role authenticated;
select public.formulacion_guardar(null, jsonb_build_object('formulacion_id', (select formulacion_id from public.formulacion_versiones where id = :'va'), 'ingredientes', jsonb_build_array(
  jsonb_build_object('producto_id', :'soya', 'pct', 80), jsonb_build_object('producto_id', :'expe', 'pct', 20)))) as va2 \gset
select pg_temp.verificar((select version = 2 and estado = 'borrador' from public.formulacion_versiones where id = :'va2'), 'un cambio crea la versión 2 en borrador');
select public.presentacion_guardar(null, jsonb_build_object('producto_id', :'ses', 'tipo', 'saco', 'nombre', 'Saco 50 kg', 'kg_unidad', 50, 'rapidas', '[1,2,5]'::jsonb)) as saco \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.presentacion_guardar(null, %L)', jsonb_build_object('producto_id', :'ses', 'tipo', 'balde', 'nombre', 'Balde', 'kg_unidad', 20))) like 'Un balde se usa solo con su peso verificado%', 'un balde sin verificar no se acepta');
select public.linea_ingredientes_activar(:'lin', true, array[:'s1', :'s2']::uuid[], 'Activación de prueba') \gset
reset role;
select pg_temp.verificar(public.calcular_estimado_turno(:'viejo') = :'v0'::jsonb, 'activar no cambia el cálculo de un turno anterior');

-- 2. El turno: fórmula, silo, ingredientes. (Se abre 8 h atrás; la activación se corre para que lo alcance.)
set session_replication_role = replica;
update public.lineas_planta set ingredientes_desde = now() - interval '9 hours' where id = :'lin';
update public.rendimientos_mezcla set vigente_desde = now() - interval '9 hours' where id = :'rend';
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica)
values (:'lin', (now() at time zone 'America/La_Paz')::date, :'pl', :'jefe', now() - interval '8 hours', 'abierto', :'tab', ((now() - interval '8 hours') at time zone 'America/La_Paz')::time, ((now() + interval '4 hours') at time zone 'America/La_Paz')::time, false, true) returning id as t \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (:'t', :'eqa', 5, 'manual'), (:'t', :'eqb', 3, 'manual');
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_fijar_formula(%L, %L, null)', :'t', :'va2')) like '%no está aprobada%', 'una fórmula en borrador no se usa');
select public.turno_fijar_formula(:'t', :'va', null) \gset
select pg_temp.verificar((select count(*) = 1 from public.turno_formulas where turno_id = :'t' and hasta is null and desde <= now() - interval '7 hours'), 'la fórmula del turno rige desde su inicio');

select public.incorporar_ingrediente(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'ses', 'presentacion_id', :'saco', 'unidades', 4, 'hora', pg_temp.hace(1.9), 'responsable', 'Operador uno')) as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'kg')::numeric = 200 and pg_temp.saldo('Z-G1') = 800, 'cuatro sacos de 50 kg descuentan 200 kg al momento, una vez para toda la línea');
\set u2 '00000000-0000-4000-8000-000000005920'
select public.incorporar_ingrediente(:'t', jsonb_build_object('uid', :'u2', 'producto_id', :'ses', 'presentacion_id', :'saco', 'unidades', 4, 'hora', pg_temp.hace(1.5), 'responsable', 'Operador uno')) \gset
select pg_temp.verificar(public.incorporar_ingrediente(:'t', jsonb_build_object('uid', :'u2', 'producto_id', :'ses', 'presentacion_id', :'saco', 'unidades', 4, 'hora', pg_temp.hace(1.5), 'responsable', 'Operador uno')) ->> 'estado' = 'repetido'
  and pg_temp.saldo('Z-G1') = 600, 'el reenvío de la tableta no descuenta dos veces');
select pg_temp.verificar(public.incorporar_ingrediente(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'ses', 'presentacion_id', :'saco', 'unidades', 4, 'hora', pg_temp.hace(1.5), 'responsable', 'Operador uno')) ->> 'estado' = 'posible_duplicado'
  and pg_temp.saldo('Z-G1') = 600, 'la misma cantidad en menos de 3 minutos pide confirmación');
select public.incorporar_ingrediente(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'expe', 'kg', '1000', 'hora', pg_temp.hace(1.4), 'responsable', 'Operador dos')) \gset
select pg_temp.verificar(pg_temp.saldo('Z-G3') = 9000 and pg_temp.lote(:'lret') = 5000, 'el expeller sale del lote liberado; el retenido no se toca');
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'expe', 'lote_id', :'lret', 'kg', 10, 'responsable', 'Operador dos'))) like '%no está liberado%', 'un lote retenido no se incorpora aunque la fórmula lo pida');
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'soya', 'kg', 10, 'responsable', 'Operador dos'))) like 'La soya industrial no se pesa%', 'la soya industrial no se registra como pesada');
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'ses', 'kg', 10))) like 'Escriba quién incorporó%', 'cada incorporación lleva responsable');

-- 3. Big bags de HIS-EXT: ubicación virtual, consumo parcial y aptitud.
select public.big_bag_registrar(jsonb_build_object('lote_id', :'lhis', 'contenido', 'grano_partido', 'kg_neto', '900')) ->> 'id' as bb \gset
select public.big_bag_registrar(jsonb_build_object('lote_id', :'lhis', 'contenido', 'rechazo_electronico', 'kg_neto', '800')) ->> 'id' as bb2 \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 9000, 'identificar big bags no crea existencias');
select public.incorporar_ingrediente(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'his', 'big_bag_id', :'bb', 'kg', '600', 'hora', pg_temp.hace(1.3), 'responsable', 'Operador uno')) as rb \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 8400 and :'rb' like '%no tiene evaluación de aptitud%', 'medio big bag descuenta 600 kg y avisa que falta la aptitud');
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'his', 'big_bag_id', :'bb', 'kg', '400', 'responsable', 'Operador uno'))) like '%le quedan 300 kg%', 'no se saca más de lo que queda en la bolsa');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select public.big_bag_evaluar(:'bb2', false, 'Exceso de grano con hongos') \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'his', 'big_bag_id', :'bb2', 'kg', '100', 'responsable', 'Operador uno'))) like '%no apto%', 'un big bag no apto no se incorpora');

-- 4. Cambio de fórmula y de silo de soya en marcha.
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_fijar_formula(%L, %L, %L)', :'t', :'vb', pg_temp.hace(2))) like 'Escriba por qué cambia%', 'cambiar la fórmula pide motivo');
select public.turno_fijar_formula(:'t', :'vb', pg_temp.hace(1), 'Cambio de cliente') \gset
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where hasta is null) = 1 from public.turno_formulas where turno_id = :'t'), 'dos fórmulas en el mismo turno, cada una con su período');
select public.incorporar_ingrediente(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'expe', 'kg', '100', 'hora', pg_temp.hace(0.5), 'responsable', 'Operador dos')) \gset
select public.turno_fijar_silo_soya(:'t', :'s2', pg_temp.hace(4)) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_fijar_silo_destino(%L, %L, %L)', :'t', :'s1', pg_temp.hace(2))) like 'Elija un silo de producto%', 'el destino solo puede ser un silo de producto de la línea');
select public.turno_fijar_silo_destino(:'t', :'e2', pg_temp.hace(2)) \gset
select public.turno_ingredientes_ver(:'t') as ver \gset
select pg_temp.verificar((:'ver'::jsonb -> 'soya' ->> 'kg')::numeric = 7900, 'soya estimada = 8.000 ÷ 80 % − 400 sésamo − 1.100 expeller − 600 HIS-EXT = 7.900 kg');
select pg_temp.verificar(abs((select sum((x ->> 'soya_estimada_kg')::numeric) from jsonb_array_elements(:'ver'::jsonb -> 'periodos') x) - 7900) <= 0.2
  and (select sum((x ->> 'incorporado_kg')::numeric) from jsonb_array_elements(:'ver'::jsonb -> 'periodos') x) = 2100, 'los dos períodos suman lo del turno, sin repetir ingredientes');
select pg_temp.verificar(pg_temp.saldo('Z-S1') = 50000 and pg_temp.saldo('Z-S2') = 50000, 'con el turno abierto la soya todavía no se descuenta');

-- 5. Corrección trazable.
select id as malo from public.eventos_turno where turno_id = :'t' and uid = :'u2' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select public.corregir_incorporacion(:'malo', jsonb_build_object('uid', gen_random_uuid(), 'unidades', 2, 'hora', pg_temp.hace(1.5)), 'Eran dos sacos') as rc \gset
select pg_temp.verificar(:'rc'::jsonb ->> 'estado' = 'ok' and pg_temp.saldo('Z-G1') = 700, 'corregir devuelve 200 kg y descuenta 100');
select pg_temp.verificar((select count(*) = 1 from public.incorporaciones_ingrediente where corrige_evento_id = :'malo') and (select anulado_en is not null and motivo_anulacion = 'Eran dos sacos' from public.eventos_turno where id = :'malo'), 'el registro equivocado queda anulado y enlazado al correcto');

select e.id as evb from public.eventos_turno e join public.incorporaciones_ingrediente i on i.evento_id = e.id where e.turno_id = :'t' and i.big_bag_id = :'bb' and e.anulado_en is null \gset
select public.corregir_incorporacion(:'evb', jsonb_build_object('uid', gen_random_uuid(), 'kg', '500', 'lote_id', null, 'hora', pg_temp.hace(1.3)), 'Quedó más en la bolsa') \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 8500 and (select (x ->> 'saldo_kg')::numeric = 400 from jsonb_array_elements(public.big_bags_ver() -> 'bolsas') x where x ->> 'id' = :'bb'), 'corregir los kg de un big bag sigue en la misma bolsa y deja su saldo correcto');
select e.id as evb from public.eventos_turno e join public.incorporaciones_ingrediente i on i.evento_id = e.id where e.turno_id = :'t' and i.big_bag_id = :'bb' and e.anulado_en is null \gset
select public.corregir_incorporacion(:'evb', jsonb_build_object('uid', gen_random_uuid(), 'kg', '600', 'hora', pg_temp.hace(1.3)), 'Se revisó: eran 600') \gset

-- 6. Cierre: el sistema solo asienta la soya, repartida entre los silos usados.
reset role;
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'t';
select public.asentar_estimado_turno(:'t') as a1 \gset
select pg_temp.verificar(pg_temp.saldo('Z-H1') = 8400, 'HIS-EXT: al cerrar no se descuenta nada más que lo registrado (8.400 kg siguen en existencias)');
select pg_temp.verificar(pg_temp.saldo('Z-S1') + pg_temp.saldo('Z-S2') = 92000 and pg_temp.saldo('Z-S1') between 45900 and 46100, 'la soya estimada (8.000 kg) sale de los dos silos por el tiempo de cada uno');
select pg_temp.verificar(pg_temp.saldo('Z-E1') + pg_temp.saldo('Z-E2') = 8000 and pg_temp.saldo('Z-E2') between 1950 and 2050 and (select count(*) = 2 and bool_and(asiento_estimado and clase = 'materia_prima') from public.eventos_turno where turno_id = :'t' and tipo = 'consumo' and asiento_estimado and anulado_en is null), 'entran 8.000 kg: 6.000 al silo anterior y 2.000 al nuevo, por el tiempo de cada uno; lo asentado por el sistema es solo soya y queda marcado como estimado');
create temp table antes as select l.id, l.saldo_kg, l.estado from public.lotes_producidos l;
select count(*) as nmov from public.movimientos_lote \gset
select public.asentar_estimado_turno(:'t') \gset
select pg_temp.verificar((select count(*) from public.movimientos_lote) = :nmov, 'repetir el asiento no duplica movimientos');
update public.turnos_planta set estado = 'aprobado', aprobado_en = now(), aprobado_por = :'adm' where id = :'t';
select pg_temp.verificar((select count(*) from public.movimientos_lote) = :nmov and not exists (select 1 from antes a join public.lotes_producidos l using (id) where l.saldo_kg <> a.saldo_kg or l.estado <> a.estado), 'aprobar no mueve existencias ni libera lotes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.incorporar_ingrediente(%L, %L)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'ses', 'kg', 10, 'responsable', 'Operador uno'))) like '%aprobado%', 'un turno aprobado no admite incorporaciones');

-- 7. Balance, trazabilidad y conciliación.
select public.turno_balance_extrusion(:'t') as b \gset
select pg_temp.verificar((:'b'::jsonb ->> 'incorporado_kg')::numeric = 10000 and (:'b'::jsonb ->> 'produccion_kg')::numeric = 8000 and not (:'b'::jsonb ->> 'independiente')::boolean and :'b'::jsonb ->> 'diferencia_kg' is null,
  'balance: 10.000 kg incorporados, 8.000 producidos; se declara estimado y no inventa una diferencia física');
select public.turno_trazabilidad_mezcla(:'t') as tr \gset
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(:'tr'::jsonb -> 'entradas') x) = 10000 and (select count(*) = 5 from jsonb_array_elements(:'tr'::jsonb -> 'entradas')) and jsonb_array_length(:'tr'::jsonb -> 'periodos') = 2,
  'la trazabilidad enlaza cinco lotes de entrada, dos fórmulas y el lote del silo');
select public.silos_conciliacion((now() at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date) as cn \gset
select pg_temp.verificar((select (x ->> 'consumo_estimado_kg')::numeric < 0 and (x ->> 'consumo_registrado_kg')::numeric = 0 and (x ->> 'conteo') is null from jsonb_array_elements(:'cn'::jsonb) x where x ->> 'silo' = 'Z-S1')
  and (select (x ->> 'consumo_registrado_kg')::numeric = -600 and (x ->> 'consumo_estimado_kg')::numeric = 0 and (x ->> 'virtual')::boolean from jsonb_array_elements(:'cn'::jsonb) x where x ->> 'silo' = 'Z-H1'), 'la conciliación separa consumo registrado y estimado por silo');
select pg_temp.verificar((select bool_and((x ->> 'inicial_kg')::numeric + (x ->> 'recepciones_kg')::numeric + (x ->> 'ingresos_internos_kg')::numeric + (x ->> 'consumo_registrado_kg')::numeric + (x ->> 'consumo_estimado_kg')::numeric + (x ->> 'despachos_kg')::numeric + (x ->> 'ajustes_kg')::numeric = (x ->> 'teorico_kg')::numeric) from jsonb_array_elements(:'cn'::jsonb) x), 'en cada silo, inicial más movimientos da el saldo teórico');

-- 8. Composición: promedio ponderado en base consistente; lo que falta no vale cero.
select public.composicion_registrar(jsonb_build_object('producto_id', :'soya', 'parametro', 'Proteína', 'valor', 36, 'unidad', '%', 'fuente', 'laboratorio', 'documento', 'Informe 1', 'fecha', current_date)) \gset
select pg_temp.verificar((select not (x ->> 'completo')::boolean and x ->> 'tal_cual' is null and jsonb_array_length(x -> 'faltan') = 1 from jsonb_array_elements(public.formulacion_composicion(:'vb')) x), 'si falta el análisis de un ingrediente, la proteína queda sin calcular y dice cuál falta');
select public.composicion_registrar(jsonb_build_object('producto_id', :'soya', 'parametro', 'Humedad', 'valor', 10, 'unidad', '%', 'fuente', 'laboratorio', 'documento', 'Informe 1', 'fecha', current_date)) \gset
select public.composicion_registrar(jsonb_build_object('producto_id', :'expe', 'parametro', 'Humedad', 'valor', 10, 'unidad', '%', 'fuente', 'laboratorio', 'documento', 'Informe 2', 'fecha', current_date)) \gset
select public.composicion_registrar(jsonb_build_object('producto_id', :'expe', 'parametro', 'Proteína', 'valor', 50, 'unidad', '%', 'base', 'seca', 'fuente', 'laboratorio', 'documento', 'Informe 2', 'fecha', current_date)) \gset
select pg_temp.verificar((select (x ->> 'tal_cual')::numeric = 36.9 and (x ->> 'base_seca')::numeric = 41 from jsonb_array_elements(public.formulacion_composicion(:'vb')) x where x ->> 'parametro' = 'Proteína'),
  '90 % × 36 + 10 % × (50 seca × 0,90) = 36,9 % tal cual y 41 % en base seca');

-- 9. Costos: un subproducto sin validar por Contabilidad deja el costo incompleto.
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_costo(%L)', :'va')) = '', 'el administrador ve el costo');
select public.valoracion_guardar(jsonb_build_object('producto_id', :'soya', 'bs_kg', 3, 'metodo', 'Compra ficticia', 'vigente_desde', current_date)) \gset
select public.valoracion_guardar(jsonb_build_object('producto_id', :'ses', 'bs_kg', 5, 'metodo', 'Compra ficticia', 'vigente_desde', current_date)) \gset
select public.valoracion_guardar(jsonb_build_object('producto_id', :'expe', 'bs_kg', 2, 'metodo', 'Compra ficticia', 'vigente_desde', current_date)) \gset
select public.valoracion_guardar(jsonb_build_object('producto_id', :'his', 'bs_kg', 1, 'metodo', 'Valor propuesto', 'vigente_desde', current_date)) as vh \gset
select pg_temp.verificar(not (public.formulacion_costo(:'va') ->> 'completo')::boolean, 'HIS-EXT sin valor validado deja el costo incompleto');
select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
select public.valoracion_decidir(:'vh', true) \gset
select pg_temp.verificar((public.formulacion_costo(:'va') ->> 'mezcla_bs_kg')::numeric = 2.75 and (public.formulacion_costo(:'va') ->> 'producto_bs_t')::numeric = 3437.5, 'con Contabilidad validando: mezcla Bs 2,75/kg y materia prima Bs 3.437,50 por tonelada');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.formulacion_costo(%L)', :'va')) like 'El costo lo ven%' and pg_temp.error_de('select 1 from public.valoraciones_ingrediente') like 'permission denied%', 'la tableta no ve costos');
select pg_temp.verificar(pg_temp.error_de(format('select public.linea_ingredientes_activar(%L, false, null, %L)', :'lin', 'Apagar')) like 'Solo Gerencia%', 'la tableta no activa ni apaga la línea');
rollback;
