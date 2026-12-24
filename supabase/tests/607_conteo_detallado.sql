-- Conteo físico detallado: sacos por muestra, big bags uno por uno, silos calibrados, reconteo aparte. Se deshace al final.
begin;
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
insert into auth.users (email) values ('adm607@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab607@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com607@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 607', 'terminado', 'HW', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 607', 'materia_prima', 'SW') returning id as psoya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_det_prueba', 'Harina 607', 607, true, :'prod', 1000, 'estimado', 1) returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-607', 'Harina 607', 20000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg) values ('SW-607', 'Soya 607', 100000) returning id as s1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SW-607-A', current_date, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'s1') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HW-607-G', current_date, 'granel', 'liberado', 'produccion', 'terminado', 30000, :'x1') returning id as lg \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos)
values (:'prod', 'HW-607-S', current_date, 'saco_50', 'liberado', 'produccion', 'terminado', 100, 5000) returning id as ls \gset
insert into public.movimientos_lote (lote_id, tipo, kg, unidades, creado_en) values (:'la', 'inventario_inicial', 40000, null, now() - interval '3 hours'), (:'lg', 'produccion', 30000, null, now() - interval '30 hours'),
  (:'ls', 'produccion', 5000, 100, now() - interval '3 hours'), (:'la', 'consumo', -4000, null, now() - interval '30 minutes');
create function pg_temp.control(p_clave text, p_ref text) returns jsonb language sql as $$
  select d from jsonb_array_elements(public.confiabilidad_planta() -> 'controles') c, jsonb_array_elements(c -> 'detalle') d where c ->> 'clave' = p_clave and d ->> 'referencia' like p_ref limit 1 $$;
create function pg_temp.silo(p_silo text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.confiabilidad_planta() -> 'silos') x where x ->> 'silo' = p_silo $$;
grant execute on function pg_temp.control(text, text), pg_temp.silo(text) to authenticated;

insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos)
values (:'prod', 'HW-607-B', current_date, 'big_bag_1200', 'liberado', 'produccion', 'terminado', 3, 3600) returning id as lb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos)
values (:'prod', 'HW-607-Z', current_date, 'saco_50', 'liberado', 'produccion', 'terminado', 4, 200) returning id as lz \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SW-607-R', current_date, 'granel', 'retenido', 'inventario_inicial', 'materia_prima', 1000, :'s1') returning id as lr \gset
insert into public.movimientos_lote (lote_id, tipo, kg, unidades, creado_en) values (:'lb', 'produccion', 3600, 3, now() - interval '3 hours'), (:'lr', 'inventario_inicial', 1000, null, now() - interval '3 hours'),
  (:'lz', 'produccion', 200, 4, now() - interval '4 hours'), (:'lz', 'consumo', -200, -4, now() - interval '3 hours');
select count(*) as nlot, sum(saldo_kg) as saldo from public.lotes_producidos \gset
select count(*) as nmov from public.movimientos_lote \gset
create function pg_temp.anota(p_conteo uuid, d jsonb) returns text language plpgsql as $$
begin perform public.conteo_corte_anotar(p_conteo, jsonb_build_object('responsable', 'Contador uno') || d); return 'ok'; exception when others then return sqlerrm; end $$;
create function pg_temp.bolsa(p_conteo uuid, d jsonb) returns text language plpgsql as $$
begin perform public.conteo_corte_big_bag(p_conteo, jsonb_build_object('responsable', 'Contador uno', 'estado_calidad', 'liberado', 'ubicacion', 'Nave 2') || d); return 'ok'; exception when others then return sqlerrm; end $$;
create function pg_temp.partida(n text, p_conteo uuid default null) returns jsonb language sql as $$ select p from jsonb_array_elements(public.conteo_corte_ver(p_conteo) -> 'partidas') p where p ->> 'nombre' = n $$;
grant execute on function pg_temp.anota(uuid, jsonb), pg_temp.bolsa(uuid, jsonb), pg_temp.partida(text, uuid) to authenticated;

-- 1 · Permisos.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.bolsa(gen_random_uuid(), '{}') like 'El conteo lo anotan%' and pg_temp.error_de('select * from public.conteos_corte_big_bags') like '%permission denied%'
  and pg_temp.error_de('select public.conteo_corte__libros(null, null, now())') like '%permission denied%', 'comercial no anota y las tablas no se leen directamente');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conteo_corte_abrir(now() - interval '1 hour', 'Prueba 607') as co \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;

-- 2 · Sacos: sanos, rotos y muestra de diez.
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'metodo', 'muestra', 'saco_vacio_kg', 0.1, 'muestras', '[50,50,50]'::jsonb)) = 'Pese 10 sacos y anote cada peso: hay 3.', 'pide los diez pesos');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'metodo', 'muestra', 'muestras', '[50,50,50,50,50,50,50,50,50,50]'::jsonb)) like 'Escriba cuánto pesa el saco vacío%', 'pide el saco vacío');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'metodo', 'muestra', 'saco_vacio_kg', 0.1, 'muestras', '[50,50,50,50,50,50,50,50,50,500]'::jsonb)) like 'Revise los pesos de la muestra%', 'rechaza un peso imposible');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'metodo', 'unidades', 'retenidos', 99)) like 'Los retenidos y los reservados están dentro%', 'retenidos y reservados no pueden pasar el total');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'metodo', 'unidades')) = 'ok' and pg_temp.partida('HW-607-S') ->> 'confiabilidad' = 'baja' and pg_temp.partida('HW-607-S') ->> 'resultado' = 'estimada', 'contado sin pesar queda estimado con el peso nominal');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'ls', 'sanos', 96, 'rotos', 2, 'retenidos', 5, 'reservados', 10, 'metodo', 'muestra', 'saco_vacio_kg', 0.1, 'muestras', '[49.1,49.1,49.1,49.1,49.1,50.1,50.1,50.1,50.1,50.1]'::jsonb)) = 'ok', 'muestra completa');
select pg_temp.verificar((p ->> 'contado_kg')::numeric = 4851 and (p ->> 'unidades')::int = 98 and p ->> 'resultado' = 'estimada' and p ->> 'confiabilidad' = 'media' and (p #>> '{detalle,promedio_neto_kg}')::numeric = 49.5
  and (p #>> '{detalle,nominal_kg}')::numeric = 4900 and jsonb_array_length(p #> '{detalle,muestras_kg}') = 10 and (p #>> '{detalle,retenidos}')::int = 5, 'kg por muestra; guarda cada peso, y retenidos y reservados no se suman') from pg_temp.partida('HW-607-S') p;
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('hallazgo', 'hw-607-z', 'sanos', 4, 'metodo', 'muestra', 'saco_vacio_kg', 0, 'muestras', '[50,50,50]'::jsonb)) = 'Pese 4 sacos y anote cada peso: hay 3.', 'con menos de diez sacos se pesan todos; el código escrito a mano encuentra el lote con saldo cero');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('hallazgo', 'hw-607-z', 'sanos', 4, 'metodo', 'balanza', 'peso_real_kg', 198)) = 'ok' and pg_temp.partida('HW-607-Z') ->> 'resultado' = 'fisica', 'con pesaje completo el peso es real');

-- 3 · Big bags uno por uno.
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'lb', 'sanos', 3, 'metodo', 'unidades')) like 'Los big bags se anotan uno por uno%', 'un big bag no se cuenta como saco');
select pg_temp.verificar(pg_temp.bolsa(:'co', jsonb_build_object('lote_id', :'lb', 'etiqueta', 'BB-1', 'bruto_kg', 1000)) like 'Escriba el peso bruto y la tara%' and pg_temp.bolsa(:'co', jsonb_build_object('lote_id', :'ls', 'etiqueta', 'BB-1', 'bruto_kg', 1000, 'tara_kg', 2)) like 'Ese lote no está en big bags%', 'pide bruto y tara, y un lote en big bags');
select pg_temp.verificar(pg_temp.bolsa(:'co', jsonb_build_object('lote_id', :'lb', 'etiqueta', 'BB-1', 'bruto_kg', 1002, 'tara_kg', 2)) = 'ok' and pg_temp.bolsa(:'co', jsonb_build_object('lote_id', :'lb', 'etiqueta', 'BB-2', 'bruto_kg', 982.5, 'tara_kg', 2.5, 'reservado', true, 'estado_calidad', 'retenido')) = 'ok', 'dos big bags');
select pg_temp.verificar(pg_temp.bolsa(:'co', jsonb_build_object('silo_id', :'s1', 'etiqueta', 'bb-1 ', 'bruto_kg', 900, 'tara_kg', 2)) = 'La etiqueta bb-1 ya se contó.', 'la misma etiqueta no se cuenta dos veces, ni en otra ubicación');
select pg_temp.verificar((p ->> 'contado_kg')::numeric = 1980 and (p ->> 'unidades')::int = 2 and p ->> 'resultado' = 'fisica', 'la partida suma los netos') from pg_temp.partida('HW-607-B') p;
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('lote_id', :'lb', 'unidades', 0, 'metodo', 'vacio')) like 'Esta ubicación se está contando big bag por big bag%', 'no se pisa el detalle con un total');
select x ->> 'id' as bb2 from jsonb_array_elements(public.conteo_corte_ver() -> 'big_bags') x where x ->> 'etiqueta' = 'BB-2' \gset
select pg_temp.verificar(pg_temp.bolsa(:'co', jsonb_build_object('anular_id', :'bb2')) like 'Escriba el motivo%' and pg_temp.bolsa(:'co', jsonb_build_object('anular_id', :'bb2', 'motivo', 'Etiqueta mal leída')) = 'ok' and (pg_temp.partida('HW-607-B') ->> 'contado_kg')::numeric = 1000, 'anular un big bag pide motivo y vuelve a sumar');

-- 4 · Silos: medido o estimado.
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'kg', 100, 'metodo', 'muestra')) like 'La muestra de sacos%' and pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'metodo', 'altura', 'kg', 18000, 'tabla_calibracion', 'T-1')) = 'ok', 'altura con dato incompleto');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'metodo', 'altura', 'altura_m', 3.2, 'kg', 18000)) = 'ok' and pg_temp.partida('EX-607') ->> 'resultado' = 'estimada' and pg_temp.partida('EX-607') ->> 'confiabilidad' = 'baja', 'sin tabla de calibración: estimada');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'metodo', 'altura', 'altura_m', 3.2, 'tabla_calibracion', 'T-1 del 20/12', 'volumen_m3', 30, 'densidad_kg_m3', 600, 'densidad_fuente', 'referencia')) = 'ok'
  and pg_temp.partida('EX-607') ->> 'resultado' = 'estimada' and pg_temp.partida('EX-607') ->> 'confiabilidad' = 'media', 'con densidad de referencia sigue estimada');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'metodo', 'altura', 'altura_m', 5, 'tabla_calibracion', 'T-1 del 20/12', 'volumen_m3', 50, 'densidad_kg_m3', 600, 'densidad_fuente', 'medida')) like 'El conteo pasa la capacidad de EX-607%', 'sobre la capacidad pide explicación');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'x1', 'metodo', 'altura', 'altura_m', 3.2, 'tabla_calibracion', 'T-1 del 20/12', 'volumen_m3', 30, 'densidad_kg_m3', 600, 'densidad_fuente', 'medida')) = 'ok', 'calibrado');
select pg_temp.verificar((p ->> 'contado_kg')::numeric = 18000 and p ->> 'resultado' = 'fisica' and p ->> 'confiabilidad' = 'media' and p #>> '{detalle,tabla_calibracion}' like 'T-1%' and (p #>> '{detalle,capacidad_kg}')::numeric = 20000, 'tabla y densidad medida: existencia física') from pg_temp.partida('EX-607') p;
select pg_temp.verificar((select (x ->> 'estados')::boolean from jsonb_array_elements(public.conteo_corte_ver() -> 'silos') x where x ->> 'nombre' = 'SW-607'), 'avisa que el silo guarda producto de más de un estado');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('silo_id', :'s1', 'metodo', 'balanza', 'estados', jsonb_build_object('liberado', 39900, 'otro', 1))) like 'Revise los kg por estado%' and pg_temp.anota(:'co', jsonb_build_object('silo_id', :'s1', 'metodo', 'balanza', 'estados', jsonb_build_object('liberado', 39900, 'retenido', 900))) = 'ok', 'cada estado de Calidad se anota aparte');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('hallazgo', 'Sacos sin etiqueta, nave 3', 'kg', 250, 'metodo', 'visual')) = 'ok' and pg_temp.partida('Sacos sin etiqueta, nave 3') ->> 'categoria' = 'sin_identificar', 'lo hallado sin código queda registrado');
select pg_temp.verificar((select bool_and(p -> 'teorico_kg' = 'null' and p -> 'recontar' = 'null' and p -> 'libros_detalle' = 'null') from jsonb_array_elements(public.conteo_corte_ver() -> 'partidas') p), 'abierto: nadie ve los libros');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('partida_id', pg_temp.partida('EX-607') ->> 'id', 'kg', 1, 'metodo', 'balanza', 'responsable', 'Contador dos')) like 'El reconteo se anota después de cerrar%', 'no hay reconteo antes de comparar');

-- 5 · Cierre, comparación y reconteo.
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conteo_corte_terminar(:'co');
select pg_temp.verificar((p ->> 'diferencia_kg')::numeric = -12000 and (p ->> 'recontar')::boolean, 'más del 2 %: pide recontar') from pg_temp.partida('EX-607') p;
select pg_temp.verificar((p ->> 'diferencia_kg')::numeric = -200 and not (p ->> 'recontar')::boolean and (p #>> '{libros_detalle,estados,retenido}')::numeric = 1000 and (p #>> '{libros_detalle,estados,liberado}')::numeric = 40000 and (p #>> '{detalle,estados,retenido}')::numeric = 900, 'compara también por estado; 0,5 % no pide recontar, pero la diferencia queda') from pg_temp.partida('SW-607') p;
select pg_temp.verificar((pg_temp.partida('HW-607-Z') ->> 'teorico_kg')::numeric = 0 and (pg_temp.partida('HW-607-Z') ->> 'recontar')::boolean and (pg_temp.partida('Sacos sin etiqueta, nave 3') ->> 'recontar')::boolean, 'producto con libros en cero: siempre se recuenta');
select pg_temp.partida('EX-607') ->> 'id' as pex, pg_temp.partida('Sacos sin etiqueta, nave 3') ->> 'id' as pha \gset
reset role;
select pg_temp.verificar((select fisico_kg = 18000 from public.controles_fisicos_silo(:'x1')) and (select count(*) = 1 from public.controles_fisicos_silo(:'s1')), 'lo medido cuenta como control físico');
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'lg', 'consumo', -500, now() - interval '20 minutes');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(p -> 'contado_kg' = 'null' and p -> 'teorico_kg' = 'null' and p -> 'detalle' = '{}' and (p ->> 'recontar')::boolean and jsonb_array_length(public.conteo_corte_ver(:'co') -> 'big_bags') = 0, 'quien recuenta ve qué repetir, no los resultados') from pg_temp.partida('EX-607', :'co') p;
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('partida_id', :'pex', 'kg', 18100, 'metodo', 'balanza', 'responsable', ' contador UNO')) like 'El reconteo lo hace otra persona%', 'lo hace otra persona');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('partida_id', :'pex', 'kg', 18100, 'metodo', 'balanza', 'responsable', 'Contador dos', 'contado_en', now() - interval '3 hours')) like 'La hora del reconteo%', 'con hora posterior al corte');
select pg_temp.verificar(pg_temp.anota(:'co', jsonb_build_object('partida_id', :'pex', 'kg', 18100, 'metodo', 'balanza', 'responsable', 'Contador dos', 'contado_en', now() - interval '10 minutes')) = 'ok' and pg_temp.anota(:'co', jsonb_build_object('partida_id', :'pha', 'kg', 240, 'metodo', 'balanza', 'responsable', 'Contador dos')) = 'ok', 'reconteo anotado');
select pg_temp.verificar(pg_temp.partida('EX-607', :'co') #> '{reconteo,contado_kg}' = 'null' and pg_temp.partida('EX-607', :'co') #>> '{reconteo,responsable}' = 'Contador dos', 'el reconteo tampoco muestra resultados en la tableta');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((p ->> 'contado_kg')::numeric = 18000 and (p ->> 'teorico_kg')::numeric = 30000 and (p #>> '{reconteo,contado_kg}')::numeric = 18100 and (p #>> '{reconteo,teorico_kg}')::numeric = 29500, 'el primer conteo se conserva; el reconteo se compara con los libros de su hora') from pg_temp.partida('EX-607', :'co') p;
select pg_temp.verificar((select count(*) = 1 and max((x ->> 'fisico_kg')::numeric) = 18100 from jsonb_array_elements(public.confiabilidad_planta() -> 'silos') x where x ->> 'silo' = 'EX-607' and x ->> 'control' = 'conteo'), 'el panel usa el reconteo');
select public.conteo_corte_abrir(now() - interval '1 minute') as c2 \gset
select pg_temp.verificar(pg_temp.anota(:'c2', jsonb_build_object('lote_id', :'ls', 'unidades', 98, 'metodo', 'unidades')) = 'ok' and pg_temp.anota(:'c2', jsonb_build_object('silo_id', :'s1', 'metodo', 'altura', 'kg', 36900)) = 'ok', 'el formulario anterior sigue funcionando');
select public.conteo_corte_terminar(:'c2');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.conteo_corte_ver(:'c2') -> 'sin_contar') x where x ->> 'nombre' = 'EX-607' and (x ->> 'teorico_kg')::numeric = 29500) and pg_temp.silo('SW-607') ->> 'control' = 'a la vista', 'lo que no se contó queda dicho; una altura sin tabla no comprueba el silo');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.controles_fisicos_silo(:'x1')) and (select count(*) = 1 from public.controles_fisicos_silo(:'s1')), 'un control por silo: el estimado no suma');
select pg_temp.verificar((select count(*) = :nlot and sum(saldo_kg) = :saldo - 500 from public.lotes_producidos) and (select count(*) = :nmov + 1 from public.movimientos_lote), 'contar y recontar no crea movimientos ni cambia saldos');
select pg_temp.verificar((select count(*) = 1 from public.conteos_corte_partidas where corte_id = :'co' and lote_id = :'ls' and anulada_en is not null) and (select count(*) = 1 from public.conteos_corte_big_bags where corte_id = :'co' and motivo_anulacion is not null), 'lo corregido queda guardado');
rollback;
