-- Análisis AN-08: recepción, proceso, dictamen, laboratorio, certificado, historial y fichas. Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 702', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'titular', 'Prueba 702');
update public.trabajadores set activo = false; update public.jefes_turno set activo = false;
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 702', 'x') returning id as j1 \gset
insert into public.trabajadores (nombre, usuario_id, jefe_turno_id, categoria, area) values ('Ficha Cal 702', :'cal', :'j1', 'supervisor', 'planta');
insert into public.trabajadores (nombre, usuario_id, categoria, area) values ('Ficha Sup 702', :'sup', 'otro', 'oficina'), ('Ficha Log 702', :'log', 'otro', 'oficina'), ('Ficha Pro 702', :'pro', 'otro', 'oficina');
select count(*) || '/' || coalesce(sum(saldo_kg), 0) || '/' || (select count(*) from public.movimientos_lote) as saldos from public.lotes_producidos \gset

-- Harina: humedad en planta y dos de laboratorio. Soya para leche: composición por pesos, sin informe externo.
insert into public.productos (nombre, presentacion) values ('Harina 702', 'Sacos de 50 kg') returning id as har \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values
  (:'har', 'planta', 'Humedad 702', '%', 'numero', null, 9, true, false, 1), (:'har', 'laboratorio', 'Proteína 702', '%', 'numero', 30, null, true, false, 2), (:'har', 'laboratorio', 'Ureasa 702', 'ΔpH', 'numero', 0.05, 0.20, true, true, 3);
select max(id::text) filter (where nombre like 'Hum%') as p_hum, max(id::text) filter (where nombre like 'Pro%') as p_pro, max(id::text) filter (where nombre like 'Ure%') as p_ure from public.parametros_analisis where producto_id = :'har' \gset
insert into public.productos (nombre, presentacion, control_fisico) values ('Soya leche 702', 'Sacos de 50 kg', true) returning id as soy \gset
insert into public.productos (nombre, presentacion, producto_base_id, clase_tamano) values ('Soya leche 702 C-2', 'Sacos de 50 kg', :'soy', 'C-2') returning id as soy2 \gset
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, clase_tamano, minimo, maximo, obligatorio, retiene, orden) values
  (:'soy', 'planta', 'Impurezas 702', '%', 'numero', null, null, 1, true, true, 1), (:'soy', 'planta', 'C1 702', '%', 'numero', 'C-1', null, null, false, false, 2), (:'soy', 'planta', 'C2 702', '%', 'numero', 'C-2', null, null, false, false, 3), (:'soy', 'planta', 'C3 702', '%', 'numero', 'C-3', null, null, false, false, 4);
select id as p_imp from public.parametros_analisis where producto_id = :'soy' and nombre like 'Imp%' \gset
set constraints all immediate; set constraints all deferred;
select pg_temp.verificar((select version = 1 and origen = 'inicial' and jsonb_array_length(definicion -> 'parametros') > 0 from public.ana_fichas where producto_id = :'har' and estado = 'vigente')
  or (select count(*) = 1 from public.ana_fichas where producto_id = :'har' and estado = 'vigente'), 'cada producto con plantilla tiene una sola ficha vigente');
create function pg_temp.lote_kg(p_codigo text, p_producto uuid, p_kg numeric) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave) values (p_producto, p_codigo, current_date - 1, public.erp__hoy() + 90, 'saco_50', 'en_analisis', 'inventario_inicial', p_kg / 50, p_kg, 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_kg / 50, p_kg); return v;
end $$;
create function pg_temp.ver(p uuid) returns text language sql as $$ select public.ana_lote(p) ->> 'version' $$;
create function pg_temp.muestra(p_lote uuid, p jsonb default '{}') returns uuid language sql as $$
  select public.ana_muestra_registrar(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'REF', 'tomada_en', now() - interval '5 minutes', 'version_lote', pg_temp.ver(p_lote)) || p) $$;
create function pg_temp.hoy() returns date language sql as $$ select (now() at time zone 'America/La_Paz')::date $$;
create function pg_temp.enviar(p uuid) returns uuid language sql as $$ select public.ana_envio_registrar(p, jsonb_build_object('uid', gen_random_uuid(), 'laboratorio', 'Laboratorio 702', 'enviado_en', pg_temp.hoy(), 'entrega_prevista', pg_temp.hoy() + 3)) $$;
create function pg_temp.informe(p_num text, p_muestras jsonb, p jsonb default '{}') returns uuid language sql as $$
  select public.ana_informe_registrar(jsonb_build_object('uid', gen_random_uuid(), 'numero', p_num, 'fecha', pg_temp.hoy(), 'alcance', true, 'muestras', p_muestras,
    'archivos', jsonb_build_array('calidad/' || (select lote_id from public.ana_muestras where id = (p_muestras -> 0 ->> 'muestra_id')::uuid) || '/informe.pdf')) || p) $$;
create function pg_temp.planta(p_lote uuid, p jsonb) returns uuid language sql as $$
  select public.ana_analisis_planta(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'PL', 'tomada_en', now() - interval '5 minutes', 'cubre_lote', true, 'version_lote', pg_temp.ver(p_lote)) || p) $$;
create function pg_temp.dictar(p_lote uuid, p_dec text, p jsonb default '{}') returns uuid language sql as $$
  select public.ana_dictaminar(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'decision', p_dec, 'motivo', 'Fundamento de la prueba 702', 'version_lote', v ->> 'version', 'estado', v ->> 'estado', 'evidencia', v ->> 'huella') || p) from (select public.ana_lote(p_lote) as v) q $$;
create function pg_temp.falta(p_lote uuid) returns text language sql as $$ select string_agg(requisito, ' | ') from public.requisitos_liberar(p_lote) where not cumple $$;
create function pg_temp.estado(p_lote uuid) returns text language sql as $$ select estado from public.lotes_producidos where id = p_lote $$;
create function pg_temp.fr(p uuid, p_dec text) returns uuid language sql as $$ select public.ana_fraccion_dictaminar(p, jsonb_build_object('uid', gen_random_uuid(), 'decision', p_dec, 'motivo', 'Fundamento parcial', 'evidencia', (select public.ana_lote(lote_id) ->> 'huella' from public.ana_fracciones where id = p))) $$;
create function pg_temp.emitir(p_lote uuid) returns uuid language sql as $$ select public.ana_certificado_emitir(p_lote, jsonb_build_object('uid', gen_random_uuid(), 'confirma', true, 'evidencia', public.ana_certificado_ver(p_lote) ->> 'huella')) $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.lote_kg('D01-702', :'har', 20000) as d1, pg_temp.lote_kg('D02-702', :'har', 12000) as d2, pg_temp.lote_kg('D03-702', :'soy2', 5000) as d3, pg_temp.lote_kg('D05-702', :'har', 6000) as d5 \gset
select count(*) || '/' || sum(saldo_kg) || '/' || (select count(*) from public.movimientos_lote) as antes from public.lotes_producidos \gset
select pg_temp.como(:'adm');
savepoint base;

-- ═════ C1 · 10.000 + 8.000 respaldados y 2.000 sin cubrir
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.muestra(%L, %L)', :'d1', '{"referencia": ""}')) like '%referencia de la muestra%', 'la muestra lleva su referencia');
select pg_temp.muestra(:'d1', '{"cubre_lote": false, "cobertura_nota": "Primeros 18.000 kg", "kg": 18000, "referencia": "Parcial"}') as m1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.informe(%L, %L)', 'INF 1', jsonb_build_array(jsonb_build_object('muestra_id', :'m1', 'valores', jsonb_build_object(:'p_ure', 0.1))))) like '%no se envió%', 'sin envío no hay informe');
select pg_temp.enviar(:'m1');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.enviar(%L)', :'m1')) like '%ya está registrado%', 'un solo envío por muestra');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.informe(%L, %L)', 'INF 1', jsonb_build_array(jsonb_build_object('muestra_id', :'m1', 'valores', '{}'::jsonb)))) like '%respaldo solo no constituye%', 'el respaldo sin resultados no es un análisis');
select pg_temp.informe('INF 1', jsonb_build_array(jsonb_build_object('muestra_id', :'m1', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)))) as i1 \gset
select pg_temp.verificar(pg_temp.falta(:'d1') like '%Informe por validar%', 'registrado y sin validar, todavía no respalda');
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_informe_validar(%L, true)', :'i1')) like '42501%', 'la transcripción la valida Calidad');
select pg_temp.como(:'sup'); select public.ana_informe_validar(:'i1', true);
select pg_temp.planta(:'d1', jsonb_build_object('valores', jsonb_build_object(:'p_hum', 8)));
select pg_temp.verificar(pg_temp.estado(:'d1') = 'en_analisis' and pg_temp.falta(:'d1') is not null, 'C1: validar no libera y falta cobertura');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d1', 'liberado')) like '%Para dictaminar falta%', 'C1: una mezcla sin cobertura completa no se libera');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.emitir(%L)', :'d1')) like '%no se emite%', 'ni se emite su certificado');
-- Cobertura nueva del conjunto.
select pg_temp.muestra(:'d1', '{"referencia": "Conjunto"}') as m2 \gset
select pg_temp.verificar((select archivada_en is not null from public.ana_muestras where id = :'m1'), 'la muestra anterior queda archivada, no borrada');
select pg_temp.enviar(:'m2');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.informe(%L, %L)', ' inf1 ', jsonb_build_array(jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.1))))) like '%Informe ya registrado%', 'L1: el mismo número escrito distinto es el mismo informe');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.informe(%L, %L)', 'inf-1', jsonb_build_array(jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.1))))) like '%ya %', 'L1: el mismo número con otra escritura no se duplica');
select pg_temp.informe('INF 2', jsonb_build_array(jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)))) as i2 \gset
select public.ana_informe_validar(:'i2', true);
select pg_temp.verificar(pg_temp.falta(:'d1') is null and pg_temp.estado(:'d1') = 'en_analisis', 'con cobertura completa queda listo y sigue sin liberar');
select public.ana_lote(:'d1') as v1 \gset
select pg_temp.dictar(:'d1', 'liberado') as dic \gset
select pg_temp.verificar(pg_temp.estado(:'d1') = 'liberado' and (select jsonb_array_length(evidencia -> 'resultados') = 3 from public.ana_dictamenes where id = :'dic'), 'el dictamen guarda la evidencia con que se dio');
select pg_temp.verificar(public.ana_coa_estado(:'d1') = 'sin_emitir', 'liberar no emite el certificado');
select pg_temp.emitir(:'d1') as c1 \gset
select pg_temp.verificar(public.ana_coa_estado(:'d1') = 'emitido' and pg_temp.error_de(format('select pg_temp.emitir(%L)', :'d1')) like '%ya tiene un certificado vigente%', 'un certificado vigente por lote');
savepoint emitido;

-- ═════ Evidencia desactualizada, doble clic y reintento
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_dictaminar(%L, %L)', :'d1', jsonb_build_object('uid', gen_random_uuid(), 'decision', 'retenido', 'motivo', 'Con pantalla vieja', 'version_lote', :'v1'::jsonb ->> 'version', 'estado', :'v1'::jsonb ->> 'estado', 'evidencia', :'v1'::jsonb ->> 'huella'))) like '%Cambió la evidencia%', 'E2: una pantalla desactualizada no decide');
select gen_random_uuid() as u \gset
select pg_temp.muestra(:'d2', jsonb_build_object('uid', :'u')) = pg_temp.muestra(:'d2', jsonb_build_object('uid', :'u'));
select pg_temp.verificar((select count(*) = 1 from public.ana_muestras where lote_id = :'d2'), 'repetir el envío no duplica');

-- ═════ L2 · Corregir reevalúa solo lo vinculado
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.informe(%L, %L, %L)', 'INF 2', jsonb_build_array(jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.1))), jsonb_build_object('corrige_id', :'i2'))) like '%motivo de la corrección%', 'corregir pide motivo');
select pg_temp.informe('X', jsonb_build_array(jsonb_build_object('muestra_id', :'m2', 'valores', jsonb_build_object(:'p_ure', 0.12, :'p_pro', 38))), jsonb_build_object('corrige_id', :'i2', 'motivo', 'Error de transcripción')) as i3 \gset
select pg_temp.verificar((select version = 2 and numero = 'INF 2' from public.ana_informes where id = :'i3') and exists (select 1 from public.ana_resultados where informe_id = :'i2'), 'la corrección es otra versión y la original se conserva');
select pg_temp.verificar(pg_temp.estado(:'d1') = 'en_analisis' and public.ana_coa_estado(:'d1') = 'sin_liberar' and (select sustituida_en is not null from public.coa_versiones v join public.ana_certificados c on c.coa_version_id = v.id where c.id = :'c1'), 'el dictamen y el certificado afectados pierden vigencia');
select public.ana_informe_validar(:'i3', true);
select pg_temp.verificar((select e ->> 'valor' = '0.12' from jsonb_array_elements(public.ana_lote(:'d1') -> 'evaluacion') e where e ->> 'parametro_id' = :'p_ure'), 'rige el valor corregido');
rollback to emitido;

-- ═════ Anular el certificado
select public.ana_certificado_anular(:'c1', 'Nombre del producto mal escrito');
select pg_temp.verificar(pg_temp.estado(:'d1') = 'en_analisis' and (select contenido ->> 'lote' = 'D01-702' and anulado_motivo is not null from public.ana_certificados where id = :'c1'), 'anular conserva el original y pide revisar el dictamen');
select pg_temp.dictar(:'d1', 'liberado') is not null;
select pg_temp.emitir(:'d1') is not null;
select pg_temp.verificar((select count(*) = 2 from public.ana_certificados where lote_id = :'d1'), 'con dictamen nuevo se emite la versión siguiente');
rollback to emitido;

-- ═════ C3 · Aumenta la producción de un lote liberado
reset role; update public.lotes_producidos set kg_producidos = kg_producidos + 1000, saldo_kg = saldo_kg where id = :'d1';
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'d1', 'produccion', 20, 1000);
set constraints all immediate; set constraints all deferred;
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.estado(:'d1') = 'en_analisis' and public.ana_coa_estado(:'d1') = 'sin_liberar' and pg_temp.falta(:'d1') is not null, 'C3: pierde vigencia el dictamen y pide cobertura nueva del conjunto');
select pg_temp.verificar(exists (select 1 from public.ana_dictamenes where id = :'dic') and exists (select 1 from public.ana_certificados where id = :'c1'), 'C3: la evidencia previa se conserva');
rollback to base;

-- ═════ C2 · Fracciones segregadas de 8.000 y 4.000
set role authenticated; select pg_temp.como(:'pro');
create function pg_temp.partir(p_lote uuid, a numeric, b numeric, p jsonb default '{}') returns void language sql as $$ select public.ana_fracciones_registrar(p_lote, jsonb_build_object('version_lote', pg_temp.ver(p_lote), 'acta', 'ACTA-702', 'motivo', 'Separación física', 'archivos', jsonb_build_array('calidad/' || p_lote || '/acta.pdf'),
  'fracciones', jsonb_build_array(jsonb_build_object('uid', gen_random_uuid(), 'kg', a, 'ubicacion', 'Nave 1 A'), jsonb_build_object('uid', gen_random_uuid(), 'kg', b, 'ubicacion', 'Nave 1 B'))) || p) $$;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.partir(%L, 8000, 4000)', :'d2')) like '42501%', 'segregar lo registra Calidad');
select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.partir(%L, 8000, 3000)', :'d2')) like '%sumar el saldo%', 'las fracciones suman el saldo exacto');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.partir(%L, 8000, 4000, %L)', :'d2', '{"archivos": []}')) like '%Adjunte el acta%', 'sin acta no hay fracción');
select pg_temp.partir(:'d2', 8000, 4000);
select max(id::text) filter (where nombre = 'A') as fa, max(id::text) filter (where nombre = 'B') as fb from public.ana_fracciones where lote_id = :'d2' \gset
select pg_temp.planta(:'d2', jsonb_build_object('valores', jsonb_build_object(:'p_hum', 8)));
select pg_temp.muestra(:'d2', jsonb_build_object('fraccion_id', :'fa', 'referencia', 'Frac A')) as ma \gset
select pg_temp.enviar(:'ma'); select pg_temp.informe('INF A', jsonb_build_array(jsonb_build_object('muestra_id', :'ma', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)))) as ia \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.fr(%L, %L)', :'fa', 'liberado')) like '%informe validado%', 'la fracción espera su informe validado');
select public.ana_informe_validar(:'ia', true);
select pg_temp.fr(:'fa', 'liberado') is not null;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.fr(%L, %L)', :'fb', 'liberado')) like '%fracción B no se dictamina%', 'C2: el informe de A no cubre a B');
select pg_temp.verificar(pg_temp.estado(:'d2') = 'en_analisis' and pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d2', 'liberado')) like '%separado en fracciones%', 'C2: el dictamen parcial no libera el conjunto');
rollback to base;

-- ═════ C4 · Contramuestra favorable y retención
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.muestra(:'d5') as m5 \gset
select pg_temp.enviar(:'m5'); select pg_temp.informe('INF 5', jsonb_build_array(jsonb_build_object('muestra_id', :'m5', 'valores', jsonb_build_object(:'p_ure', 0.5, :'p_pro', 38)))) as i5 \gset
select public.ana_informe_validar(:'i5', true); select pg_temp.planta(:'d5', jsonb_build_object('valores', jsonb_build_object(:'p_hum', 8)));
select pg_temp.verificar(pg_temp.estado(:'d5') = 'retenido', 'un resultado de rechazo retiene');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d5', 'evaluacion')) like '%sigue en rechazo%', 'no se levanta con el rechazo vigente');
select pg_temp.muestra(:'d5', jsonb_build_object('contramuestra_de', :'m5', 'motivo', 'Verificar ureasa', 'tomada_en', now() - interval '1 minute', 'referencia', 'Contra')) as m6 \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.muestra(%L, %L)', :'d5', jsonb_build_object('contramuestra_de', :'m5', 'motivo', 'Otra más', 'tomada_en', now()))) like '%ya tiene su contramuestra%', 'una contramuestra por muestra');
select pg_temp.enviar(:'m6'); select pg_temp.informe('INF 6', jsonb_build_array(jsonb_build_object('muestra_id', :'m6', 'valores', jsonb_build_object(:'p_ure', 0.1, :'p_pro', 38)))) as i6 \gset
select public.ana_informe_validar(:'i6', true);
select pg_temp.verificar(pg_temp.estado(:'d5') = 'retenido' and pg_temp.falta(:'d5') is null, 'C4: la contramuestra favorable no levanta la retención');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d5', 'liberado')) like '%primero se resuelve la retención%', 'ni permite saltarla con el dictamen');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null)', :'d5', 'liberar')) like '%Escriba el fundamento%', 'ni por la ficha del lote sin fundamento');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d5', 'evaluacion')) like '42501%', 'la resuelve quien está autorizado');
select pg_temp.como(:'sup'); select pg_temp.dictar(:'d5', 'evaluacion') is not null; select pg_temp.dictar(:'d5', 'liberado') is not null;
select pg_temp.verificar(pg_temp.estado(:'d5') = 'liberado', 'resuelta la retención, se dictamina');
rollback to base; set role authenticated; select pg_temp.como(:'sup');
select pg_temp.dictar(:'d5', 'contramuestra') is not null;
select pg_temp.verificar(pg_temp.estado(:'d5') = 'retenido' and public.ana_lote(:'d5') ->> 'situacion' = 'Contramuestra', 'pedir contramuestra deja el lote retenido');
rollback to base;

-- ═════ E1/E2 · Soya para leche: pesos, clasificación y ficha sin informe externo
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.planta(%L, %L)', :'d3', jsonb_build_object('pesos', '{"total": 500, "c1": 20, "c2": 450, "c3": 20, "fuera": 5}'::jsonb, 'valores', jsonb_build_object(:'p_imp', 0.5)))) like '%sumar el total%', 'E1: los pesos suman la muestra');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.planta(%L, %L)', :'d3', jsonb_build_object('pesos', '{"total": 500, "c1": 450, "c2": 20, "c3": 20, "fuera": 10}'::jsonb, 'valores', jsonb_build_object(:'p_imp', 0.5)))) like '%da C-1 y el lote es C-2%', 'E1: si la clase no coincide pide fundamento');
select pg_temp.planta(:'d3', jsonb_build_object('pesos', '{"total": 500, "c1": 20, "c2": 450, "c3": 20, "fuera": 10}'::jsonb, 'valores', jsonb_build_object(:'p_imp', 0.5))) as a3 \gset
select pg_temp.verificar((select clase_calculada = 'C-2' and pesos ->> 'c2' = '450' from public.ana_mediciones where analisis_id = :'a3'), 'guarda gramos y clase calculada');
select pg_temp.verificar(pg_temp.falta(:'d3') is null, 'L1: la ficha que no exige informe externo no lo pide');
select pg_temp.dictar(:'d3', 'liberado') is not null; select pg_temp.verificar(pg_temp.emitir(:'d3') is not null, 'y se certifica con su control de planta');
reset role;
select pg_temp.verificar(public.ana__clase(85, 10, 5) = 'C-1' and public.ana__clase(50, 25, 20) = 'C-1:C-2' and public.ana__clase(35, 35, 30) = 'Sin clase' and public.ana__clase(10, 70, 15) = 'Revisión por coincidencia' and public.ana__clase(5, 60, 28) = 'C-2:C-3', 'E1: combinaciones, empate y coincidencia');
rollback to base;

-- ═════ Restringido, reproceso y rechazo: sin mover existencias
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.planta(:'d3', jsonb_build_object('pesos', '{"total": 500, "c1": 20, "c2": 450, "c3": 20, "fuera": 10}'::jsonb, 'valores', jsonb_build_object(:'p_imp', 0.5))) is not null;
savepoint medido;
select pg_temp.dictar(:'d3', 'restringido', '{"motivo": "Solo alimento balanceado"}') is not null;
select pg_temp.verificar(pg_temp.estado(:'d3') = 'retenido' and public.ana_lote(:'d3') ->> 'situacion' = 'Restringido', 'restringido no carga: queda detenido con su alcance');
rollback to medido;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.dictar(%L, %L)', :'d3', 'rechazado')) is not null, 'rechazar pide ubicación y evidencia');
select pg_temp.dictar(:'d3', 'rechazado', jsonb_build_object('ubicacion', 'Nave 1', 'archivos', jsonb_build_array('calidad/' || :'d3' || '/foto.jpg'))) is not null;
select pg_temp.verificar(pg_temp.estado(:'d3') = 'rechazado', 'rechazado');
reset role;
select pg_temp.verificar((select count(*) || '/' || sum(saldo_kg) || '/' || (select count(*) from public.movimientos_lote) from public.lotes_producidos) = :'antes', 'ningún movimiento de inventario');
rollback to base;

-- ═════ P1/P2 · Proceso: acción correctiva y pesos
insert into public.lineas_planta (codigo, nombre) values ('prueba_analisis', 'Harina 702') returning id as lin \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'lin', 1, 'Extrusado') returning id as eta \gset
insert into public.equipos_planta (linea_id, etapa_id, nombre) values (:'lin', :'eta', 'Extrusora A') returning id as e1 \gset
select id as dia from public.turnos_plantilla order by 1 limit 1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, hora_inicio, hora_fin, abierto_en) select :'lin', (i at time zone 'America/La_Paz')::date, :'dia', :'j1', (i at time zone 'America/La_Paz')::time, ((i + interval '6 hours') at time zone 'America/La_Paz')::time, i from (select now() - interval '3 hours' as i) q returning id as tur \gset
create function pg_temp.pro(p jsonb) returns uuid language sql as $$ select public.ana_proceso_registrar(jsonb_build_object('uid', gen_random_uuid(), 'tomada_en', now() - interval '5 minutes') || p) $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated; select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('tipo', 'rojo_fenol', 'turno_id', :'tur', 'equipo_id', :'e1', 'resultado', 'crudo'))) like '%acción correctiva%', 'P1: lo observado pide la acción correctiva');
select pg_temp.pro(jsonb_build_object('tipo', 'rojo_fenol', 'turno_id', :'tur', 'equipo_id', :'e1', 'resultado', 'crudo', 'accion', 'Se subió la temperatura')) as pr \gset
select pg_temp.verificar((select count(*) = 1 from public.calidad_desviaciones d join public.calidad_seguimientos s on s.desviacion_id = d.id where d.prueba_id = :'pr' and s.accion like 'Se subió%') and (select ana_ficha_id is null from public.pruebas_rojo_fenol where id = :'pr'), 'P1: abre la desviación con su acción; sin lote no inventa la ficha');
select pg_temp.verificar((select x -> 'minutos' = 'null' and x -> 'tramos' = '[]' and x ->> 'equipo_id' = :'e1' from jsonb_array_elements(public.ana_marcha()) x where x ->> 'turno_id' = :'tur'), 'P1: sin arranque declarado la marcha no es verificable: no se inventan minutos');
select pg_temp.verificar(pg_temp.falta(:'d1') not like '%Crudo%' and pg_temp.estado(:'d1') = 'en_analisis' and pg_temp.estado(:'d2') = 'en_analisis', 'H2: la incidencia de un turno sin relación no toca los lotes');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('tipo', 'rojo_fenol', 'turno_id', :'tur', 'equipo_id', :'e1', 'lote_id', :'d1', 'resultado', 'crudo', 'accion', 'Se apartó el producto'))) like '%no recibió producción de este turno%', 'H2: no se vincula un lote ajeno al turno');
select pg_temp.pro(jsonb_build_object('tipo', 'seleccion', 'turno_id', :'tur', 'producto_id', :'soy', 'punto', 'Mesa', 'evaluacion', 'conforme', 'pesos', jsonb_build_object('total', 500, :'p_imp', 2))) as se \gset
select pg_temp.verificar((select (valores ->> :'p_imp')::numeric = 0.4 from public.calidad_seleccion where id = :'se') and (select pesos ->> 'total' = '500' from public.ana_mediciones where seleccion_id = :'se'), 'P2: el porcentaje sale de los gramos y se guardan los dos');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.pro(%L)', jsonb_build_object('tipo', 'seleccion', 'turno_id', :'tur', 'producto_id', :'soy', 'punto', 'Mesa', 'evaluacion', 'conforme', 'pesos', jsonb_build_object('total', 500, :'p_imp', 501)))) like '%sumar el total%', 'P2: no supera el peso de la muestra');
reset role; rollback to base;

-- ═════ R1 · Recepción de ingrediente
insert into public.proveedores (codigo, nombre) values ('P702', 'Proveedor 702') returning id as prov \gset
insert into public.productos (nombre, presentacion, tipo_material) values ('Ingrediente 702', 'Granel', 'aditivo') returning id as ing \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S702', 'Silo 702', 'silo', 50000) returning id as sil \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase) values (:'ing', 'ING-702', current_date, 'granel', 'en_analisis', 'recepcion', 1000, 'aditivo') returning id as li \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'li', 'recepcion', 1000);
insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, placa, bruto_kg, tara_kg, silo_id, lote_id, humedad_base, impurezas_base, estado, entrada_en) values ('aditivo', now() - interval '2 hours', :'prov', :'ing', '702AAA', 2000, 1000, :'sil', :'li', 0, 0, 'cerrada', now() - interval '2 hours') returning id as ri \gset
select count(*) || '/' || sum(saldo_kg) || '/' || (select count(*) from public.movimientos_lote) as antes_r from public.lotes_producidos \gset
create function pg_temp.rec(p_id uuid, p jsonb) returns uuid language sql as $$ select public.ana_recepcion_evaluar(p_id, jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'R-702', 'tomada_en', now() - interval '5 minutes', 'inspeccion', 'sin_observaciones', 'certificado', 'revisado', 'certificado_numero', 'CP-1', 'decision', 'aceptado') || p) $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rec(%L, %L)', :'ri', '{}')) like '%certificado del proveedor y su respaldo%', 'R1: el certificado revisado lleva su respaldo');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rec(%L, %L)', :'ri', '{"certificado": "pendiente"}')) like '%aceptación está bloqueada%', 'R1: sin certificado revisado no se acepta');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.rec(%L, %L)', :'ri', '{"decision": "retenido", "certificado": "pendiente"}')) like '%fundamento%', 'R1: retener lleva fundamento');
savepoint recep;
select pg_temp.rec(:'ri', '{"decision": "rechazado", "certificado": "pendiente", "motivo": "Humedad visible"}') is not null;
select pg_temp.verificar(pg_temp.estado(:'li') = 'retenido' and pg_temp.falta(:'li') like '%lo rechazó%', 'R1: rechazado queda detenido y sin mover su saldo');
rollback to recep;
select pg_temp.rec(:'ri', jsonb_build_object('archivos', jsonb_build_array('calidad/' || :'li' || '/cert.pdf'))) is not null;
select pg_temp.verificar(pg_temp.estado(:'li') = 'liberado' and (select tipo = 'planta' and numero_informe is null from public.analisis_lote where lote_id = :'li'), 'R1: aceptado; el certificado del proveedor no se hace pasar por informe de laboratorio');
reset role; select pg_temp.verificar((select count(*) || '/' || sum(saldo_kg) || '/' || (select count(*) from public.movimientos_lote) from public.lotes_producidos) = :'antes_r', 'R1: sin movimientos');
rollback to base;
-- Materia prima que Báscula dejó para Calidad: una sola evaluación.
insert into public.proveedores (codigo, nombre) values ('P702', 'Proveedor 702') returning id as prov \gset
insert into public.productos (nombre, presentacion, tipo_material) values ('Grano 702', 'Granel', 'materia_prima') returning id as gra \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('S702', 'Silo 702', 'silo', 50000) returning id as sil \gset
insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, placa, bruto_kg, silo_id, humedad_base, impurezas_base, estado, entrada_en, evalua_calidad) values ('materia_prima', now() - interval '2 hours', :'prov', :'gra', '702BBB', 20000, :'sil', 13, 1, 'en_planta', now() - interval '2 hours', true) returning id as rm \gset
create function pg_temp.mp(p_id uuid, p jsonb) returns uuid language sql as $$ select public.ana_recepcion_evaluar(p_id, jsonb_build_object('uid', gen_random_uuid(), 'referencia', 'R-702', 'tomada_en', now() - interval '5 minutes', 'humedad_pct', '12', 'impurezas_pct', '1', 'olor', 'normal', 'insectos_vivos', 'false', 'decision', 'aceptado') || p) $$;
grant execute on all functions in schema pg_temp to authenticated;
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.mp(%L, %L)', :'rm', jsonb_build_object('tomada_en', now() - interval '5 hours', 'tardio_motivo', 'Tarde'))) like '%anterior a la entrada%', 'R1: la muestra no es anterior a la entrada');
select pg_temp.mp(:'rm', '{"decision": "retenido", "motivo": "Se repite la muestra"}') is not null;
select pg_temp.verificar((select decision is null and estado = 'en_planta' from public.recepciones_planta where id = :'rm'), 'R1: retenido espera: no decide por Báscula');
select pg_temp.mp(:'rm', '{}') is not null;
select pg_temp.verificar((select decision = 'aceptada' and humedad_pct = 12 from public.recepciones_planta where id = :'rm') and (select count(*) = 2 from public.ana_recepciones where recepcion_id = :'rm'), 'R1: aceptado sobre el registro de Báscula, con las dos revisiones a la vista');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.mp(%L, %L)', :'rm', '{"decision": "rechazado", "motivo": "Otra vez"}')) like '%ya fue evaluada%', 'R1: una sola evaluación');
reset role; rollback to base;

-- ═════ F1 · Fichas técnicas
set role authenticated; select pg_temp.como(:'sup');
select pg_temp.verificar(pg_temp.error_de(format('update public.parametros_analisis set maximo = 12 where id = %L', :'p_hum')) is null and (select maximo = 9 from public.parametros_analisis where id = :'p_hum'), 'producción no cambia límites por la tabla');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('update public.parametros_analisis set maximo = 12 where id = %L', :'p_hum')) like '42501%Fichas técnicas%', 'ni el administrador: pasan por la ficha');
select pg_temp.como(:'sup');
select pg_temp.planta(:'d1', jsonb_build_object('valores', jsonb_build_object(:'p_hum', 8.5))) as viejo \gset
select public.ana_ficha_borrador(:'har') as f2 \gset
select pg_temp.verificar(public.ana_ficha_borrador(:'har') = :'f2', 'un solo borrador por producto');
create function pg_temp.con(p uuid, p_clave text, p_cambio jsonb) returns jsonb language sql as $$ select jsonb_set(definicion, '{parametros}', (select jsonb_agg(case when x ->> 'clave' = p_clave then x || p_cambio else x end order by o) from jsonb_array_elements(definicion -> 'parametros') with ordinality e (x, o))) from public.ana_fichas where id = p $$;
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_ficha_guardar(%L, 1, pg_temp.con(%L, %L, %L), null)', :'f2', :'f2', :'p_hum', '{"minimo": 20}')) like '%mínimo supera%', 'valida los límites');
select public.ana_ficha_guardar(:'f2', 1, pg_temp.con(:'f2', :'p_hum', '{"minimo": null, "maximo": null, "accion": "informativo"}'), 'Sin límite') = 2;
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_ficha_guardar(%L, 1, pg_temp.con(%L, %L, %L), null)', :'f2', :'f2', :'p_hum', '{"maximo": 8}')) like '%Otra persona%', 'dos personas a la vez no se pisan');
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_ficha_validar(%L, 2, %L, %L)', :'f2', 'Fuente', 'Motivo claro')) like '%Falta definir el límite de Humedad%', 'un límite obligatorio sin definir impide validar');
select public.ana_ficha_guardar(:'f2', 2, pg_temp.con(:'f2', :'p_hum', '{"maximo": 8, "accion": "evaluar", "metodo": "Estufa"}'), 'Límite 8') = 3;
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_ficha_validar(%L, 3, %L, %L)', :'f2', 'Fuente', 'Motivo claro')) like '%Simule el impacto%', 'pide simular el último cambio');
select pg_temp.verificar((select bool_or(x ->> 'resultado' = 'Evaluar') from jsonb_array_elements(public.ana_ficha_simular(:'f2', 3, jsonb_build_object('planta:' || :'p_hum', '8.5'))) x) and (select maximo = 9 from public.parametros_analisis where id = :'p_hum'), 'simular no toca lo vigente');
select public.ana_ficha_validar(:'f2', 3, 'Informe técnico 702', 'Se ajusta la humedad');
select pg_temp.verificar(pg_temp.error_de(format('select public.ana_ficha_decidir(%L, 3, %L, null)', :'f2', 'aprobar')) like '42501%', 'la aprueba Gerencia');
select pg_temp.como(:'ger'); select public.ana_ficha_decidir(:'f2', 3, 'aprobar', null);
select pg_temp.verificar((select maximo = 8 from public.parametros_analisis where id = :'p_hum') and (select count(*) = 1 from public.ana_fichas where producto_id = :'har' and estado = 'vigente') and (select version = (select max(version) from public.ana_fichas where producto_id = :'har') from public.ana_fichas where id = :'f2'), 'aprobada, rige en la plantilla y no crea otra versión');
reset role; set constraints all immediate; set constraints all deferred;
select pg_temp.verificar((select estado = 'vigente' from public.ana_fichas where id = :'f2') and (select dictamen = 'conforme' and maximo = 9 from public.calidad__evaluacion(:'d1') where parametro_id::text = :'p_hum'), 'F1: lo registrado conserva su límite: la ficha nueva no lo recalcula');
select pg_temp.verificar((select ana_ficha_id is not null and ana_ficha_id <> :'f2'::uuid from public.analisis_lote where id = :'viejo'), 'y su versión de ficha');
rollback to base;

-- ═════ E2 · La liberación general y la aptitud para un pedido son cosas distintas
reset role;
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, minimo, maximo, obligatorio, retiene, orden) values (:'prod', 'planta', 'Humedad E2', '%', 'numero', null, 13, true, false, 1) returning id as p_e2 \gset
set constraints all immediate; set constraints all deferred;
create function pg_temp.medir(p_lote uuid, p_valor numeric) returns void language sql as $$
  insert into public.analisis_lote (lote_id, tipo, valores, archivos, cubre_lote, version_lote, creado_en) values (p_lote, 'planta', jsonb_build_object((select id::text from public.parametros_analisis where nombre = 'Humedad E2'), p_valor), '{}', true, public.calidad__version_lote(p_lote), clock_timestamp()) $$;
select pg_temp.lote('E2-125', :'prod') as e125, pg_temp.lote('E2-110', :'prod') as e110, pg_temp.lote('E2-NADA', :'prod') as enada, pg_temp.lote('E2-LOCAL', :'ploc', 'liberado', 'saco_40') as eloc \gset
select pg_temp.medir(:'e125', 12.5); select pg_temp.medir(:'e110', 11);
insert into public.clientes (razon_social, pais) values ('Otro cliente 66', 'PE') returning id as cli2 \gset
update public.pedidos set producto_id = :'prod', presentacion = 'saco_50' where id = :'ped';
insert into public.pedidos (cliente_id, producto, producto_id, presentacion, destino_id, incoterm, estado, toneladas, entrega_hasta) values (:'cli2', 'Harina de prueba 66', :'prod', 'saco_50', :'dest', 'CPT', 'confirmado', 29, current_date + 30) returning id as ped2, codigo as cod2 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente) values (:'ped2', 1, 29, current_date, current_date + 3) returning id as env2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id) values (:'cli2', :'fab', :'dest', :'prod', 'F-67', :'env2') returning id as m2 \gset
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env2', :'t1', 1, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '3 hours') returning id as s2 \gset
select pg_temp.camion('066DDD', :'m2', (select transportista_id from public.conductores where nombre = 'Chofer 66'), (select id from public.conductores where nombre = 'Chofer 66'), :'s2') as b1 \gset
create function pg_temp.cargar(p_camion uuid, p_lote uuid) returns text language sql as $$ select pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 10)', p_camion, p_lote)) $$;
create function pg_temp.reservar(p_pedido uuid, p_lote uuid default null) returns text language sql as $$ select pg_temp.error_de(format('select public.exi_reservar(%L)', jsonb_build_object('uid', gen_random_uuid(), 'pedido_id', p_pedido, 'lote_id', p_lote, 'cantidad', 20))) $$;
create function pg_temp.condicion(p_tipo text, p_quien text) returns text language sql as $$
  select pg_temp.error_de(format('select public.ana_ficha_guardar(%L, %s, %L, null)', f.id, f.revision, f.definicion || jsonb_build_object('condiciones', jsonb_build_array(jsonb_build_object('tipo', p_tipo, 'quien', p_quien, 'clave', p.id, 'etapa', 'planta', 'maximo', 12, 'respaldo', 'Anexo técnico E2')))))
    from public.ana_fichas f join public.parametros_analisis p on p.producto_id = f.producto_id and p.nombre = 'Humedad E2' where f.estado = 'borrador' $$;
grant execute on all functions in schema pg_temp to authenticated;
savepoint e2;
set role authenticated; select pg_temp.como(:'sup');
select public.ana_ficha_borrador(:'prod') as fe2 \gset
select pg_temp.verificar(pg_temp.condicion('Cliente', 'Cliente que no existe') like '%No existe el cliente%', 'E2: la condición se vincula a un cliente real, no a un texto');
select pg_temp.verificar(pg_temp.condicion('Cliente', ' cliente de PRUEBA 66 ') is null, 'E2: la condición se guarda');
select pg_temp.verificar((select definicion -> 'condiciones' -> 0 ->> 'ref_id' = :'cli' and definicion -> 'condiciones' -> 0 ->> 'quien' = 'Cliente de prueba 66' from public.ana_fichas where id = :'fe2'), 'E2: guarda el identificador del cliente y su nombre registrado');
select pg_temp.como(:'log');
select pg_temp.verificar(public.ana_lote(:'e125') -> 'aptitud' = '[]' and pg_temp.reservar(:'ped', :'e125') is null, 'E2: un borrador todavía no exige nada');
reset role; rollback to e2;
set role authenticated; select pg_temp.como(:'sup');
select public.ana_ficha_borrador(:'prod') as fe2 \gset
select pg_temp.condicion('Cliente', 'Cliente de prueba 66') as nada \gset
select revision as rev from public.ana_fichas where id = :'fe2' \gset
select count(*) as nada from public.ana_ficha_simular(:'fe2', :rev, jsonb_build_object('planta:' || :'p_e2', '11')) \gset
select public.ana_ficha_validar(:'fe2', :rev, 'Anexo técnico E2', 'Requisito del cliente');
select pg_temp.como(:'ger'); select public.ana_ficha_decidir(:'fe2', :rev, 'aprobar', null);
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.estado(:'e125') = 'liberado' and (public.ana_lote(:'e125') -> 'aptitud' -> 0 ->> 'falta') like '%12,5 %, se pide máximo 12 %' and public.ana_lote(:'e110') -> 'aptitud' -> 0 ->> 'falta' is null and (public.ana_lote(:'enada') -> 'aptitud' -> 0 ->> 'falta') like '%sin resultado', 'E2: el lote sigue liberado y dice para quién no sirve');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'e125') like '%No apto para el pedido%E2-125%12,5 %Cliente de prueba 66%', 'E2: no se carga para el pedido cuyo requisito incumple');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'enada') like '%No apto%sin resultado%', 'E2: ni sin el respaldo requerido');
select pg_temp.verificar(pg_temp.reservar(:'ped', :'e125') like '%No apto%', 'E2: tampoco se reserva para ese pedido');
select pg_temp.verificar(pg_temp.reservar(:'ped') is null, 'E2: la reserva automática funciona');
reset role;
select pg_temp.verificar((select count(*) > 0 and bool_and(lote_id = :'e110') from public.exi_reservas where pedido_id = :'ped'), 'E2: la reserva automática toma solo el lote apto');
set role authenticated;
select pg_temp.verificar(pg_temp.cargar(:'b1', :'e125') is null and pg_temp.cargar(:'b1', :'enada') is null, 'E2: los mismos lotes se cargan para otro pedido');
select pg_temp.verificar(pg_temp.cargar(:'a1', :'e110') is null, 'E2: el lote que cumple se carga para el pedido especial');
reset role; savepoint e2b;
-- Las demás vías.
select pg_temp.verificar(pg_temp.error_de(format('insert into public.movimientos_lote (lote_id, tipo, unidades, kg, asignacion_id) values (%L, ''carga'', -1, -50, %L)', :'e125', :'a1')) like '%No apto%', 'E2: el libro no admite esa carga por otra vía');
insert into public.alm_preparaciones (uid, asignacion_id) values (gen_random_uuid(), :'a1') returning id as pre \gset
select pg_temp.verificar((select bool_and(case when codigo = 'E2-110' then situacion is null and libre > 0 when codigo in ('E2-125', 'E2-NADA') then situacion like 'No apto para este pedido: %' and libre = 0 else true end) and count(*) filter (where codigo like 'E2-1%') = 2 from public.alm__libres(:'pre')), 'E2: Preparación y carga muestra el lote no apto con su motivo y sin sacos para tomar');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.alm_apartados (preparacion_id, lote_id, unidades, kg) values (%L, %L, 1, 50)', :'pre', :'e125')) like '%No apto%', 'E2: no se aparta al preparar la carga');
-- El resultado se corrige con el lote ya en el camión.
select pg_temp.medir(:'e110', 12.8);
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set fin_carga = now() where id = %L', :'a1')) like '%No apto%' and pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_autorizada = true where id = %L', :'a1')) like '%No apto%', 'E2: con un resultado nuevo que incumple no se autoriza el cierre ni la salida');
rollback to e2b;
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'e110', 'produccion', 10, 500);
select pg_temp.verificar(public.ana__pedido_falta(:'a1', null, null, :'e110') like '%no cubre la producción vigente%', 'E2: con producción nueva el respaldo anterior no alcanza');
rollback to e2b;
-- Por contrato o pedido, por destino y por el cliente de una nota local.
create function pg_temp.regla(p_producto uuid, p_tipo text, p_quien text) returns void language sql as $$
  update public.ana_fichas f set definicion = f.definicion || jsonb_build_object('condiciones', jsonb_build_array(jsonb_build_object('tipo', p_tipo, 'quien', r.quien, 'ref_tipo', r.ref_tipo, 'ref_id', r.ref_id, 'clave', p.id, 'etapa', 'planta', 'nombre', 'Humedad E2', 'unidad', '%', 'maximo', 12)))
    from public.ana__condicion_ref(p_tipo, p_quien, null) r, public.parametros_analisis p where p.nombre = 'Humedad E2' and f.producto_id = p_producto and f.estado = 'vigente' $$;
select pg_temp.regla(:'prod', 'Contrato', :'cod2');
select pg_temp.verificar(public.ana__pedido_falta(:'b1', null, null, :'e125') like '%contrato%' and public.ana__pedido_falta(:'a1', null, null, :'e125') is null, 'E2: el requisito de un pedido no alcanza a otro');
select pg_temp.regla(:'prod', 'Destino', 'Puno');
select pg_temp.verificar(public.ana__pedido_falta(:'b1', null, null, :'e125') like '%destino Puno%' and public.ana__pedido_falta(:'a1', null, null, :'e125') is not null, 'E2: el requisito de un destino alcanza a todos sus pedidos');
insert into public.parametros_analisis (producto_id, momento, nombre, unidad, tipo, maximo, obligatorio, retiene, orden) values (:'ploc', 'planta', 'Humedad local', '%', 'numero', 13, true, false, 1);
set constraints all immediate; set constraints all deferred;
update public.clientes set tercero_id = :'ter' where id = :'cli';
select pg_temp.regla(:'ploc', 'Cliente', 'Cliente de prueba 66');
select pg_temp.nota('E2-NOTA', :'uni', :'ter', :'ploc') as nt \gset
select id as nl from public.vl_lineas where nota_id = :'nt' \gset
set role authenticated; select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'nt', jsonb_build_array(jsonb_build_object('linea_id', :'nl', 'lote_id', :'eloc', 'sacos', 10)))) like '%No apto para la nota E2-NOTA%', 'E2: la venta local sigue la misma regla por su cliente');
reset role; rollback to base;

-- ═════ H2/T · Historial, notas y permisos
set role authenticated; select pg_temp.como(:'pro');
select public.ana_nota_agregar(jsonb_build_object('uid', gen_random_uuid(), 'objeto', 'lote', 'objeto_id', :'d1', 'texto', 'Se pidió el informe')) is not null;
select pg_temp.verificar(pg_temp.estado(:'d1') = 'en_analisis' and (public.ana_expediente(:'d1') -> 'notas' -> 0 ->> 'texto') = 'Se pidió el informe' and jsonb_array_length(public.ana_expediente(:'d1') -> 'incidencias') > 0, 'la nota queda y no cierra el pendiente');
select pg_temp.verificar((public.ana_buscar_lotes('{"q": "d01-702"}') -> 'lotes' -> 0 ->> 'id')::uuid = :'d1', 'se busca por lote');
select pg_temp.verificar(jsonb_array_length(public.ana_lotes_terminado()) > 0 and public.ana_laboratorio() -> 'por_enviar' @> to_jsonb(:'d1'::text), 'el lote que exige informe figura por enviar');
select pg_temp.verificar(jsonb_array_length(public.ana_actividad()) > 0, 'hay actividad');
reset role; insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, unidades, kg) values (:'d1', 'ajuste', 'otro', 'Agotado', -400, -20000);
set role authenticated;
select pg_temp.verificar(public.ana_expediente(:'d1') -> 'incidencias' @> '[{"tipo": "dictamen"}]', 'H2: con saldo cero el pendiente documental sigue');
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de('select public.ana_lotes_terminado()') like '42501%' and pg_temp.error_de(format('select public.ana_lote(%L)', :'d1')) like '42501%' and pg_temp.error_de('select public.ana_laboratorio()') like '42501%', 'la cuenta de tableta no lee ni decide');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.muestra(%L)', :'d1')) like '42501%', 'comercial no registra');
select pg_temp.verificar(pg_temp.error_de('insert into public.ana_notas (uid, objeto, objeto_id, texto) values (gen_random_uuid(), ''lote'', gen_random_uuid(), ''directo'')') like '42501%', 'nadie escribe las tablas sin pasar por la regla');
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.ana_permisos()') like '42501%', 'sin sesión no hay acceso');
reset role;
rollback;
