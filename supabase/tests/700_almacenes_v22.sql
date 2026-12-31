-- Almacenes V2.2: el circuito de aceptación en kilos y sus casos críticos. Datos inventados; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
\ir apoyo/almacenes_v22_base.sql
create temp table antes on commit drop as select id, lote_id, tipo, unidades, kg, creado_en from public.movimientos_lote;
create function pg_temp.fila(p_j uuid, p_cod text, p_lugar text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.alm_jornada_ver(p_j) -> 'filas') x where x ->> 'codigo' = p_cod and x ->> 'lugar' like '%' || p_lugar $$;
create function pg_temp.lee(p_fila jsonb, p_met text, p_c numeric, p_par jsonb default '[]', p_kg numeric default null) returns uuid language sql as $$ select public.alm_lectura(jsonb_build_object('uid', gen_random_uuid(), 'fila_id', p_fila ->> 'id', 'metodo', p_met, 'completos', p_c, 'parciales', p_par, 'kg', p_kg, 'respaldo', 'Planilla de prueba')) $$;
create function pg_temp.lotes(p_prep uuid) returns jsonb language sql as $$ select public.alm_preparacion_ver(p_prep) -> 'lotes' $$;
create function pg_temp.libre(p_prep uuid) returns numeric language sql as $$ select sum((x ->> 'libre')::numeric) from jsonb_array_elements(public.alm_preparacion_ver(p_prep) -> 'lotes') x $$;
create function pg_temp.kar(p_prod uuid) returns numeric language sql as $$ select coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(k -> 'apertura') x), 0) + coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(k -> 'lineas') x), 0) from (select public.alm_kardex(p_prod, current_date - 5, current_date + 1) as k) z $$;
grant execute on all functions in schema pg_temp to authenticated;

-- ═════ 0 y 1. Partida y transferencia
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/2740', '0. parte de 6.800 kg a granel y 2.740 kg envasados, con 500 kg en entrega fuera del saldo');
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.verificar(pg_temp.kar(:'har') = 9540, 'el Kardex empieza con el mismo saldo y sin la entrega pendiente');
select pg_temp.d('lote_id', :'h2', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '1') as t1 \gset
select public.alm_transferir(:'t1') \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/2740' and pg_temp.en(:'h2', :'sa') = '920/19' and pg_temp.en(:'h2', :'sb') = '50/1', '1. trasladar un saco cambia el lugar, no el saldo');
select pg_temp.verificar(public.alm_transferir(:'t1') ->> 'estado' = 'repetida', 'el mismo traslado no se registra dos veces');

-- ═════ A exacto. HIS-102: en A, libros 920 y físico 915; en B, libros 50 y físico 55. Un saco abierto pasó 5 kg de un parcial a otro. Se deshace al final.
savepoint a_exacto; reset role;
create function pg_temp.lugar(p_lote uuid, p_sector uuid) returns text language sql as $$ select pg_temp.en(p_lote, p_sector) || ' [' || coalesce((select string_agg(trim_scale(kg::numeric)::text, ',' order by kg) from public.alm_parciales where lote_id = p_lote and sector_id = p_sector and salida_en is null), '') || ']' $$;
update public.movimientos_lote set creado_en = creado_en - interval '3 hours' where creado_en = now(); update public.alm_ubicaciones set registrado_en = registrado_en - interval '3 hours' where registrado_en = now(); update public.alm_operaciones set registrado_en = registrado_en - interval '3 hours', ocurrido_en = ocurrido_en - interval '3 hours' where registrado_en = now();
select pg_temp.verificar(pg_temp.lugar(:'h2', :'sa') = '920/19 [20]' and pg_temp.lugar(:'h2', :'sb') = '50/1 []', 'A exacto. libros: A 920 kg (18 sacos y un parcial de 20) y B 50 kg (1 saco)');
set role authenticated; select pg_temp.como(:'pro') \gset
-- Con solo A en el alcance no hay ajuste de un lado: el lote también está en B.
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('lote_id', :'h2', 'sector_id', :'sa')))) as jx \gset
select pg_temp.como(:'alm') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector A'), 'nominal', 18, '[15]') \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_cerrar_conteo(:'jx') \gset
select pg_temp.como(:'al2') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector A'), 'nominal', 18, '[15]') \gset
select pg_temp.como(:'pro') \gset
select pg_temp.fila(:'jx', 'HIS-102', 'Sector A') as fx \gset
select pg_temp.verificar(:'fx'::jsonb ->> 'fuera_alcance' = 'Nave 1 · Sector B', 'A exacto. contar solo A avisa que el lote también está en B');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fx'::jsonb ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Acta 0', 'revisado', 'true')), 'también está en Nave 1 · Sector B', 'A exacto. y no permite ajustar A sin haber contado B');
select public.alm_jornada_terminar(:'jx') \gset
reset role; update public.alm_jornadas set corte = corte - interval '1 hour'; set role authenticated;
-- Los dos lugares.
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('lote_id', :'h2', 'sector_id', :'sa'), jsonb_build_object('lote_id', :'h2', 'sector_id', :'sb')))) as jx \gset
select pg_temp.como(:'alm') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector A'), 'nominal', 18, '[15]') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector B'), 'nominal', 1, '[5]') \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_cerrar_conteo(:'jx') \gset
select pg_temp.fila(:'jx', 'HIS-102', 'Sector A') as fx, pg_temp.fila(:'jx', 'HIS-102', 'Sector B') as fy \gset
select pg_temp.verificar((:'fx'::jsonb ->> 'comparable_kg')::numeric = 920 and (:'fx'::jsonb ->> 'kg')::numeric = 915 and (:'fx'::jsonb ->> 'diferencia_kg')::numeric = -5 and (:'fx'::jsonb ->> 'diferencia_u')::int = 0
  and (:'fy'::jsonb ->> 'comparable_kg')::numeric = 50 and (:'fy'::jsonb ->> 'kg')::numeric = 55 and (:'fy'::jsonb ->> 'diferencia_kg')::numeric = 5 and (:'fy'::jsonb ->> 'diferencia_u')::int = 1, 'A exacto. A 920 a 915 (−5 kg, 0 envases) y B 50 a 55 (+5 kg, 1 envase)');
select pg_temp.verificar(:'fx'::jsonb ->> 'estado' = 'Revisar origen' and :'fy'::jsonb ->> 'estado' = 'Revisar origen', 'A exacto. los dos lados quedan en «Revisar origen»');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fx'::jsonb ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Acta 1', 'revisado', 'true')), 'opuestas', 'A exacto. no se pide la baja de A');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fy'::jsonb ->> 'id', 'causa', 'Sobrante comprobado', 'respaldo', 'Acta 1', 'revisado', 'true')), 'opuestas', 'A exacto. ni el alta de B');
-- Aunque una solicitud llegara a existir, Gerencia tampoco puede aprobar un solo lado.
savepoint colada; reset role;
insert into public.alm_ajustes (uid, fila_id, unidades, kg, causa, respaldo, solicitado_por) values (gen_random_uuid(), (:'fx'::jsonb ->> 'id')::uuid, 0, -5, 'Merma documentada', 'Acta 1', :'pro') returning id as aja \gset
insert into public.alm_ajustes (uid, fila_id, unidades, kg, causa, respaldo, solicitado_por) values (gen_random_uuid(), (:'fy'::jsonb ->> 'id')::uuid, 1, 5, 'Sobrante comprobado', 'Acta 1', :'pro') returning id as ajb \gset
set role authenticated; select pg_temp.como(:'ger') \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-01'')', :'aja'), 'opuesta', 'A exacto. Gerencia no puede aprobar solo A');
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-01'')', :'ajb'), 'opuesta', 'A exacto. ni solo B');
rollback to colada; set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.d('fila_a', :'fx'::jsonb ->> 'id', 'fila_b', :'fy'::jsonb ->> 'id', 'justificacion', 'Hoja de traslado TR-05') as tx \gset
select pg_temp.pide(format('select public.alm_traslado_verificado(%L)', :'tx'), 'otra persona', 'A exacto. el traslado espera el reconteo de otra persona');
select pg_temp.como(:'al2') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector A'), 'nominal', 18, '[15]') \gset
select pg_temp.lee(pg_temp.fila(:'jx', 'HIS-102', 'Sector B'), 'nominal', 1, '[5]') \gset
select pg_temp.como(:'pro') \gset
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fx'::jsonb ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Acta 1', 'revisado', 'true')), 'opuestas', 'A exacto. el reconteo no habilita el ajuste de un lado');
select pg_temp.pide(format('select public.alm_traslado_verificado(%L)', :'tx'::jsonb || '{"justificacion": ""}'), 'referencia', 'A exacto. sin documento no hay traslado');
select public.alm_traslado_verificado(:'tx') as ox \gset
reset role;
select pg_temp.verificar(pg_temp.lugar(:'h2', :'sa') = '915/19 [15]' and pg_temp.lugar(:'h2', :'sb') = '55/2 [5]', 'A exacto. A queda en 915 kg (18 sacos y 15 kg) y B en 55 kg (1 saco y 5 kg)');
select pg_temp.verificar((select saldo_kg = 970 and saldo_unidades = 21 from public.lotes_producidos where id = :'h2') and (select sum(kg) = 0 and count(*) = 2 and bool_and(tipo = 'traslado') from public.movimientos_lote where lote_id = :'h2' and creado_en = now()), 'A exacto. el lote sigue en 970 kg: dos asientos de traslado que suman cero y ningún ajuste');
select pg_temp.verificar((select ubicado_kg = 5 and origen_sector_id = :'sa' and sector_id = :'sb' and observacion = 'Hoja de traslado TR-05' from public.alm_operaciones where id = :'ox'), 'A exacto. la operación guarda 5 kg de A a B con su documento');
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.kar(:'har') = 9540 and pg_temp.saldo(:'har') = '6800/2740' and public.alm_kardex(:'har', current_date - 5, current_date + 1) -> 'diferencias' = '[]', 'A exacto. el producto sigue en 9.540 kg y el Kardex cuadra');
select pg_temp.verificar(public.alm_traslado_verificado(:'tx') = :'ox' and public.alm_jornada_terminar(:'jx') = 'cerrada', 'A exacto. no se registra dos veces y la jornada se cierra sin pendientes');
rollback to a_exacto; set role authenticated; select pg_temp.como(:'alm') \gset

-- ═════ C y 2. Recepción con diferencia, devolución, corrección y una sola recepción
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '9', 'modalidad', 'dos', 'observacion', 'Falta un saco')), 'no coincide', 'recibir 450 kg de 500 no asienta nada');
select pg_temp.pide(format('select public.alm_recibir(%L)', jsonb_build_object('uid', gen_random_uuid(), 'documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', 9, 'parciales', '[25, 25]'::jsonb, 'modalidad', 'dos')), 'no coincide', '9 sacos y dos parciales de 25 kg pesan lo mismo, pero la presentación no coincide');
select pg_temp.pide(format('select public.alm_revisar_entrega(%L, false)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '9')), 'motivo', 'la diferencia exige motivo');
select public.alm_revisar_entrega(pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '9', 'motivo', 'Falta un saco en la entrega'), true) ->> 'id' as rev \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/2740', 'devolver a Producción no mueve existencias');
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')), 'Producción', 'mientras está devuelta no se recibe');
select pg_temp.pide(format('select public.alm_corregir_entrega(%L, ''ENV-204-R1'', ''Se agregó el saco'')', :'rev'), 'Producción', 'almacén no corrige por Producción');
select pg_temp.como(:'pro') \gset
select public.alm_corregir_entrega(:'rev', 'ENV-204-R1', 'Se agregó el saco que faltaba') \gset
select pg_temp.como(:'alm') \gset
select public.alm_recibir(pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')) \gset
select pg_temp.pide(format('select public.alm_recibir(%L)', pg_temp.d('documento_tipo', 'envasado', 'documento_id', :'env', 'sector_id', :'sb', 'metodo', 'nominal', 'completos', '10', 'modalidad', 'dos')), 'ya', 'la entrega corregida se recibe una sola vez');
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/3240' and pg_temp.kar(:'har') = 10040, '2. recibir ENV-204 sube a 10.040 kg');
select pg_temp.verificar((select x ->> 'estado' = 'recibida' and x ->> 'folio' = 'ENV-204-R1' and x #>> '{recibido,completos}' = '9' from jsonb_array_elements(public.alm_operaciones_ver() -> 'revisiones') x where x ->> 'id' = :'rev'), 'la revisión conserva lo contado la primera vez y el folio de la corrección');

-- ═════ D, E y 3. Exportación: apartar, liberar, controles y un solo egreso
select pg_temp.pide(format('select public.alm_preparar(''exportacion'', %L, gen_random_uuid())', :'e2'), 'contrato', 'sin contrato no se prepara');
select public.alm_preparar('exportacion', :'e1', gen_random_uuid()) as p1 \gset
select public.alm_preparar('local', :'v8', gen_random_uuid()) as p8 \gset
select pg_temp.verificar(public.alm_preparar('exportacion', :'e1', gen_random_uuid()) = :'p1', 'abrir dos veces la misma carga devuelve la misma preparación');
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 2, ''{}'')', :'p1'), 'orden', 'no se saltan pasos');
select pg_temp.verificar(public.alm_preparacion_paso(:'p1', 0, jsonb_build_object('llegada', now() - interval '2 hours', 'identidad', 'no', 'identidad_nota', 'Otra placa')) ->> 'estado' = 'detenida' and (public.alm_preparacion_ver(:'p1') ->> 'paso')::int = 0, 'identidad distinta detiene la carga');
select public.alm_preparacion_paso(:'p1', 0, jsonb_build_object('llegada', now() - interval '2 hours', 'identidad', 'coincide')) \gset
select pg_temp.verificar(public.alm_preparacion_paso(:'p1', 1, '{"puntos": {"limpieza": "observado", "carroceria": "conforme", "contaminantes": "conforme"}, "observacion": "Piso con polvo"}') ->> 'estado' = 'detenida', 'inspección observada detiene la carga');
reset role; update public.inspecciones_camion set realizada_en = now() - interval '1 minute' where asignacion_id = :'e1'; set role authenticated;
select public.alm_preparacion_paso(:'p1', 1, '{"puntos": {"limpieza": "conforme", "carroceria": "conforme", "contaminantes": "conforme"}}') \gset
reset role; update public.exi_politica set calidad_obligatoria = false; set role authenticated;
select pg_temp.verificar(pg_temp.libre(:'p1') = 64 and (select x ->> 'situacion' is not null from jsonb_array_elements(pg_temp.lotes(:'p1')) x where x ->> 'codigo' = 'HIS-104'), 'con el control de Calidad en advertencia, como hoy, el lote en análisis se ofrece con su aviso');
reset role; update public.exi_politica set calidad_obligatoria = true; set role authenticated;
select pg_temp.verificar(pg_temp.libre(:'p1') = 54, 'D. hay 54 sacos completos libres; los parciales, lo retenido y lo que está en análisis no cuentan');
select jsonb_build_object('inicio', now() - interval '1 hour', 'lineas', jsonb_build_array(jsonb_build_object('lote_id', :'h2', 'sector_id', :'sa', 'cantidad', 8), jsonb_build_object('lote_id', :'h3', 'sector_id', :'sb', 'cantidad', 12))) as lot \gset
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 2, %L)', :'p1', jsonb_set(:'lot', '{lineas,0,cantidad}', '9')), 'cantidad exacta', 'no se aparta de más');
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 2, %L)', :'p1', jsonb_set(:'lot', '{lineas,0,cantidad}', '19')), 'disponibles', 'un parcial no pasa por saco completo');
select public.alm_preparacion_paso(:'p1', 2, :'lot') \gset
select pg_temp.verificar(pg_temp.libre(:'p8') = 34 and pg_temp.saldo(:'har') = '6800/3240', 'apartar 20 deja 34 libres (1.700 kg) para otra carga y no descuenta');
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'h2', 'origen_sector_id', :'sa', 'sector_id', :'sc', 'completos', '15')), 'apartad', 'lo apartado no se traslada');
select pg_temp.pide(format('select public.alm_preparacion_liberar(%L, ''Cambio de turno'', ''Jefe de nave'', false)', :'p1'), 'vuelta', 'liberar exige comprobar el retorno');
select public.alm_preparacion_liberar(:'p1', 'Cambio de turno', 'Jefe de nave', true) \gset
select pg_temp.verificar(pg_temp.libre(:'p8') = 54, 'liberar restaura los 54 sacos');
select public.alm_preparar('exportacion', :'e1', gen_random_uuid()) as p1 \gset
select public.alm_preparacion_paso(:'p1', 0, jsonb_build_object('llegada', now() - interval '2 hours', 'identidad', 'coincide')) \gset
select public.alm_preparacion_paso(:'p1', 1, '{"puntos": {"limpieza": "conforme", "carroceria": "conforme", "contaminantes": "conforme"}}') \gset
select public.alm_preparacion_paso(:'p1', 2, :'lot') \gset
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 3, %L)', :'p1', jsonb_build_object('fin', now(), 'contados', 19, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1')))), 'conteo real', 'el conteo debe coincidir');
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 3, %L)', :'p1', jsonb_build_object('fin', now(), 'contados', 20, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1', 'cantidad', 12), jsonb_build_object('modalidad', 'planta', 'responsable', 'Equipo de planta', 'cantidad', 7)))), 'deben coincidir', 'el estibaje reparte todos los sacos');
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 3, %L)', :'p1', jsonb_build_object('fin', now(), 'contados', 20, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1', 'cantidad', 12), jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1', 'cantidad', 8)))), 'distinto', 'una cuadrilla no figura dos veces');
select public.alm_preparacion_paso(:'p1', 3, jsonb_build_object('fin', now(), 'contados', 20, 'extra', 'Etiquetado', 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1', 'cantidad', 12), jsonb_build_object('modalidad', 'planta', 'responsable', 'Equipo de planta', 'cantidad', 8)))) \gset
select pg_temp.verificar(public.alm_preparacion_paso(:'p1', 4, '{"ticket": "BAL-501", "bruto": 13500, "tara": 12000}') ->> 'estado' = 'peso', 'balanza fuera del margen pide autorización');
select pg_temp.pide(format('select public.alm_peso_autorizar(%L, ''Tara verificada'', ''GER-01'')', :'p1'), '', 'almacén no autoriza su propia diferencia de peso');
select public.alm_preparacion_paso(:'p1', 4, '{"ticket": "BAL-501", "bruto": 13002, "tara": 12000}') \gset
select pg_temp.pide(format('select public.alm_preparacion_cerrar(%L)', :'p1'), 'Complete los pasos', 'sin precintos ni muestra no se cierra');
select public.alm_preparacion_paso(:'p1', 5, '{"precintos": "PR-501A, PR-501B", "muestra": "MT-501"}') \gset
select public.alm_preparacion_cerrar(:'p1') ->> 'estado' as c1 \gset
select pg_temp.verificar(:'c1' = 'ok' and public.alm_preparacion_cerrar(:'p1') ->> 'estado' = 'repetida' and pg_temp.saldo(:'har') = '6800/2240' and pg_temp.kar(:'har') = 9040, '3. cerrar EX-501 baja 1.000 kg una sola vez: 9.040 kg');
reset role;
select pg_temp.verificar((select count(*) = 2 and sum(kg) = -1000 from public.movimientos_lote where asignacion_id = :'e1') and pg_temp.en(:'h2', :'sa') = '520/11' and pg_temp.en(:'h3', :'sb') = '1170/24', 'un egreso por lote, cada uno en su lugar');
select pg_temp.verificar((select count(*) = 1 and min(sacos) = 20 from public.alm_estibaje where asignacion_id = :'e1') and (select string_agg(cuadrilla_id::text || cantidad::int, ',') = :'cu1' || '12' from public.reparto_estiba(:'e1') where cuadrilla_id is not null), 'un solo parte de estibaje; a la cuadrilla se le liquidan sus 12 sacos');

-- ═════ E. Descarga autorizada: revierte una vez y vuelve a cargar
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_descargar(%L, ''GER-02'', ''Cambio de camión'')', :'p1'), 'Gerencia', 'almacén no descarga una carga cerrada');
select pg_temp.como(:'ger') \gset
select public.alm_descargar(:'p1', 'GER-02', 'Cambio de camión') \gset
select pg_temp.pide(format('select public.alm_descargar(%L, ''GER-02'', ''Cambio de camión'')', :'p1'), 'ya se descargó', 'la descarga se hace una vez');
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/3240' and pg_temp.en(:'h2', :'sa') = '920/19' and pg_temp.en(:'h3', :'sb') = '1770/36', 'la descarga devuelve cada saco a su lugar');
select pg_temp.como(:'alm') \gset
select public.alm_preparar('exportacion', :'e1', gen_random_uuid()) as p2 \gset
select public.alm_preparacion_paso(:'p2', 0, jsonb_build_object('llegada', now() - interval '2 hours', 'identidad', 'coincide')) \gset
select public.alm_preparacion_paso(:'p2', 1, '{"puntos": {"limpieza": "conforme", "carroceria": "conforme", "contaminantes": "conforme"}}') \gset
select public.alm_preparacion_paso(:'p2', 2, :'lot') \gset
select public.alm_preparacion_paso(:'p2', 3, jsonb_build_object('fin', now(), 'contados', 20, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'cuadrilla', 'cuadrilla_id', :'cu1')))) \gset
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 4, ''{"ticket": "bal-501", "bruto": 13002, "tara": 12000}'')', :'p2'), 'ya se usó', 'el ticket descargado no se reutiliza');
select public.alm_preparacion_paso(:'p2', 4, '{"ticket": "BAL-503", "bruto": 13300, "tara": 12000}') \gset
select pg_temp.pide(format('select public.alm_preparacion_paso(%L, 5, ''{"precintos": "PR-503", "muestra": "MT-503"}'')', :'p2'), 'orden', 'con el peso fuera de margen no se avanza');
select pg_temp.como(:'ger') \gset
select public.alm_peso_autorizar(:'p2', 'Tara verificada en segunda pesada', 'GER-03') \gset
select pg_temp.como(:'alm') \gset
select public.alm_preparacion_paso(:'p2', 4, '{"ticket": "BAL-503", "bruto": 13300, "tara": 12000}') \gset
select public.alm_preparacion_paso(:'p2', 5, '{"precintos": "PR-503", "muestra": "MT-503"}') \gset
select public.alm_preparacion_cerrar(:'p2') \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/2240', 'la segunda carga descuenta otra vez 1.000 kg: queda en 9.040 kg');

-- ═════ 4. Portería: sin segundo egreso
select pg_temp.como(:'gua') \gset
select pg_temp.pide(format('select public.alm_salida_fisica(''exportacion'', %L, true, false, now())', :'e1'), 'utoriza', 'Portería verifica identidad y autorización');
select public.alm_salida_fisica('exportacion', :'e1', true, true, now()) \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/2240', '4. la salida física no vuelve a descontar');
select pg_temp.como(:'ger') \gset
select pg_temp.pide(format('select public.alm_descargar(%L, ''GER-04'', ''Ya salió'')', :'p2'), 'ya salió', 'lo que salió de planta no se descarga: se devuelve');

-- ═════ 5 y 6. Venta local a pie
select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_preparar(''local'', %L, gen_random_uuid())', :'v7'), 'cobrada', 'una nota por cobrar no se prepara');
select public.alm_preparar('local', :'v6', gen_random_uuid()) as p6 \gset
select x ->> 'linea_id' as li6 from jsonb_array_elements(public.alm_preparacion_ver(:'p6') -> 'lineas') x \gset
select public.alm_preparacion_paso(:'p6', 0, jsonb_build_object('retiro', 'pie', 'responsable', 'Responsable de retiro', 'identificacion', 'CI-DEMO', 'llegada', now() - interval '30 minutes')) \gset
select public.alm_preparacion_paso(:'p6', 1, jsonb_build_object('inicio', now() - interval '10 minutes', 'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'li6', 'lote_id', :'h3', 'sector_id', :'sb', 'cantidad', 5)))) \gset
select public.alm_preparacion_paso(:'p6', 2, jsonb_build_object('fin', now(), 'contados', 5, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'comprador', 'responsable', 'Responsable de retiro')))) \gset
select public.alm_preparacion_cerrar(:'p6') \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/1990' and pg_temp.kar(:'har') = 8790, '5. cerrar VL-306 a pie baja 250 kg: 8.790 kg');
select public.alm_salida_fisica('local', :'v6', true, true, now()) \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6800/1990' and (select x ->> 'estado' = 'Salió' and x ->> 'placa' is null from jsonb_array_elements(public.alm_cargas() -> 'cargas') x where x ->> 'ref' = 'VL-306'), '6. la salida local no vuelve a descontar');
select public.alm_preparacion_liberar(:'p8', 'No llegó el cliente', 'Jefe de nave', true) \gset

-- ═════ F. Conteo: corte, protección y conteo ciego
reset role;
update public.movimientos_lote set creado_en = creado_en - interval '3 hours' where creado_en = now(); update public.alm_ubicaciones set registrado_en = registrado_en - interval '3 hours' where registrado_en = now(); update public.alm_operaciones set registrado_en = registrado_en - interval '3 hours', ocurrido_en = ocurrido_en - interval '3 hours' where registrado_en = now();
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_jornada_abrir(%L)', pg_temp.d('tipo', 'general')), 'Producción', 'almacén no abre jornadas');
select pg_temp.como(:'pro') \gset
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('silo_id', :'si1'))))  as j0 \gset
select pg_temp.como(:'alm') \gset
select pg_temp.verificar(public.alm_jornada_ver(:'j0')::text !~ '(libros_|diferencia|comparable)', 'quien cuenta no recibe libros ni diferencias');
select pg_temp.verificar(not exists (select 1 from public.movimientos_lote where lote_id = :'h1') and not exists (select 1 from public.lotes_producidos where id = :'h1') and (public.alm_panorama() ->> 'ocultos')::int = 1 and (public.alm_kardex(:'har', current_date - 5, current_date) ->> 'ocultos')::int = 1, 'el lote en conteo tampoco se ve en consultas, Existencias ni Kardex');
select public.alm_transferir(pg_temp.d('lote_id', :'h2', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', '1')) ->> 'id' as otra \gset
select public.alm_anular(:'otra', 'Prueba durante el conteo') \gset
select pg_temp.verificar(true, 'contar PTHIS-01 permite trasladar de A a B');
reset role;
select pg_temp.pide(format('insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id) values (%L, ''consumo'', -10, %L)', :'h1', :'env'), 'conteo físico', 'contar PTHIS-01 impide moverlo');
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.pide(format('select public.alm_jornada_cerrar_conteo(%L)', :'j0'), 'no equivale a cero', 'una casilla vacía no equivale a cero');
select public.alm_jornada_terminar(:'j0', 'Se abre otra con más lugares') \gset

-- ═════ Criterios de reconteo: nada autorizado al empezar; producto, método, porcentaje y kilos.
reset role; select pg_temp.verificar((select count(*) = 0 from public.alm_criterios_reconteo), 'la migración no fija ninguna tolerancia'); set role authenticated;
select pg_temp.pide(format('select public.alm_criterio_autorizar(%L)', pg_temp.d('pct', '1', 'referencia', 'Nota 1')), 'Gerencia', 'Producción no autoriza criterios');
select pg_temp.verificar((public.alm_criterios_ver() ->> 'autoriza')::boolean = false and public.alm_criterios_ver() -> 'criterios' = '[]', 'Producción los consulta y ve que no hay ninguno');
savepoint sin_criterio; reset role;
create function pg_temp.rige(p_prod uuid, p_met text) returns text language sql as $$ select referencia from public.alm__criterio(p_prod, p_met, now()) $$;
set role authenticated; select pg_temp.como(:'ger') \gset
select pg_temp.pide(format('select public.alm_criterio_autorizar(%L)', pg_temp.d('referencia', 'Nota 1')), 'porcentaje, los kilos', 'un criterio sin cifra no se guarda');
select pg_temp.pide(format('select public.alm_criterio_autorizar(%L)', pg_temp.d('pct', '1')), 'referencia', 'ni sin el documento que lo autoriza');
select pg_temp.pide(format('select public.alm_criterio_autorizar(%L)', pg_temp.d('pct', '1', 'metodo', 'volumetrico', 'referencia', 'Nota 1')), 'siempre se recuentan', 'la medición volumétrica no admite tolerancia');
select public.alm_criterio_autorizar(pg_temp.d('pct', '2', 'referencia', 'General')) as c1 \gset
select public.alm_criterio_autorizar(pg_temp.d('metodo', 'balanza', 'kg', '30', 'referencia', 'Balanza')) \gset
select public.alm_criterio_autorizar(pg_temp.d('producto_id', :'sle', 'pct', '1', 'referencia', 'Soya base')) \gset
select public.alm_criterio_autorizar(pg_temp.d('producto_id', :'har', 'pct', '1', 'kg', '20', 'referencia', 'Harina')) \gset
select public.alm_criterio_autorizar(pg_temp.d('producto_id', :'har', 'metodo', 'balanza', 'kg', '10', 'referencia', 'Harina en balanza')) \gset
reset role;
select pg_temp.verificar(pg_temp.rige(:'ses', 'nominal') = 'General' and pg_temp.rige(:'ses', 'balanza') = 'Balanza' and pg_temp.rige(:'har', 'nominal') = 'Harina' and pg_temp.rige(:'har', 'balanza') = 'Harina en balanza' and pg_temp.rige(:'sc3', 'balanza') = 'Soya base', 'rige el más específico: producto y método, producto (o su base), método y general');
set role authenticated; select pg_temp.como(:'ger') \gset
select public.alm_criterio_autorizar(pg_temp.d('pct', '3', 'referencia', 'General 2')) \gset
select pg_temp.pide(format('select public.alm_criterio_retirar(%L)', :'c1'), 'ya no está vigente', 'autorizar otro reemplaza al anterior');
select pg_temp.verificar((select count(*) = 6 and count(*) filter (where x ->> 'retirado_en' is null) = 5 from jsonb_array_elements(public.alm_criterios_ver() -> 'criterios') x), 'y el anterior queda en el historial');
rollback to sin_criterio; set role authenticated; select pg_temp.como(:'pro') \gset

-- ═════ A. Diferencias opuestas del mismo lote: traslado verificado, no dos ajustes
reset role; select pg_temp.en(:'h2', :'sa') as enA \gset
set role authenticated; select pg_temp.como(:'pro') \gset
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('lote_id', :'h2', 'sector_id', :'sa'), jsonb_build_object('lote_id', :'h2', 'sector_id', :'sb'), jsonb_build_object('silo_id', :'si1')))) as j1 \gset
select pg_temp.pide(format('select public.alm_jornada_abrir(%L)', pg_temp.d('tipo', 'general')), 'sin terminar', 'una jornada por vez');
select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'h2', 'origen_sector_id', :'sa', 'sector_id', :'sc', 'completos', '1')), 'conteo', 'el lugar en conteo no se mueve');
select pg_temp.pide(format('select pg_temp.lee(pg_temp.fila(%L, ''HIS-102'', ''Sector A''), ''nominal'', null)', :'j1'), 'no equivale a cero', 'el vacío se declara');
-- En A hay 10 completos y un parcial de 20; se cuenta un saco menos y en B uno más.
select pg_temp.lee(pg_temp.fila(:'j1', 'HIS-102', 'Sector A'), 'nominal', 9, '[20]') \gset
select pg_temp.lee(pg_temp.fila(:'j1', 'HIS-102', 'Sector B'), 'nominal', 2) \gset
select pg_temp.lee(pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01'), 'balanza', null, '[]', 6795) \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_cerrar_conteo(:'j1') \gset
select pg_temp.verificar(pg_temp.fila(:'j1', 'HIS-102', 'Sector A') ->> 'estado' = 'Revisar origen' and pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Revisar origen', 'las diferencias opuestas del producto bloquean el ajuste');
select pg_temp.fila(:'j1', 'HIS-102', 'Sector A') ->> 'id' as fa, pg_temp.fila(:'j1', 'HIS-102', 'Sector B') ->> 'id' as fb, pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'id' as fs \gset
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fa', 'causa', 'Merma documentada', 'respaldo', 'Acta 1', 'revisado', 'true')), 'opuestas', 'A. no se ajusta un lado solo');
select pg_temp.pide(format('select public.alm_traslado_verificado(%L)', pg_temp.d('fila_a', :'fa', 'fila_b', :'fb', 'justificacion', 'Traslado TR-22 sin registrar')), 'otra persona', 'el traslado exige reconteo independiente');
select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select pg_temp.lee(pg_temp.fila(%L, ''HIS-102'', ''Sector A''), ''nominal'', 9, ''[20]'')', :'j1'), 'distinta', 'quien contó no recuenta');
select pg_temp.como(:'al2') \gset
select pg_temp.lee(pg_temp.fila(:'j1', 'HIS-102', 'Sector A'), 'nominal', 9, '[20]') \gset
select pg_temp.lee(pg_temp.fila(:'j1', 'HIS-102', 'Sector B'), 'nominal', 2) \gset
select pg_temp.como(:'pro') \gset
select pg_temp.pide(format('select public.alm_traslado_verificado(%L)', pg_temp.d('fila_a', :'fa', 'fila_b', :'fs', 'justificacion', 'Traslado TR-22 sin registrar')), 'No se compensan', 'B. lotes distintos no se compensan');
select pg_temp.d('fila_a', :'fa', 'fila_b', :'fb', 'justificacion', 'Traslado TR-22 sin registrar') as tv \gset
select public.alm_traslado_verificado(:'tv') as opv \gset
select pg_temp.verificar(public.alm_traslado_verificado(:'tv') = :'opv' and pg_temp.saldo(:'har') = '6800/1990' and pg_temp.fila(:'j1', 'HIS-102', 'Sector A') ->> 'estado' = 'Aplicado' and pg_temp.kar(:'har') = 8790, 'el traslado verificado corrige los dos lugares y no cambia el consolidado');
reset role; select pg_temp.verificar(pg_temp.en(:'h2', :'sa') = '470/10' and pg_temp.en(:'h2', :'sb') = '100/2', 'cada lugar queda como se contó'); set role authenticated; select pg_temp.como(:'pro') \gset

-- ═════ F y G. Tardío, posterior, autorización y ajuste único
-- El silo tiene −5 kg sobre 6.800 (0,07 %).
select pg_temp.verificar(pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Recontar' and pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'criterio' is null, 'sin criterio autorizado, toda diferencia se recuenta');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fs', 'causa', 'Merma documentada', 'respaldo', 'Acta de limpieza 22', 'revisado', 'true')), 'Recontar', 'y no se pide el ajuste antes del reconteo');
create function pg_temp.con(p_j uuid, p_ger uuid, p_vuelve uuid, variadic p text[]) returns text language plpgsql as $$ declare v text; begin perform pg_temp.como(p_ger); perform public.alm_criterio_autorizar(pg_temp.d(variadic p || array['referencia', 'Acta 9'])); perform pg_temp.como(p_vuelve); v := pg_temp.fila(p_j, 'HIS-101', 'PTHIS-01') ->> 'estado'; raise exception 'sale:%', v; exception when raise_exception then perform pg_temp.como(p_vuelve); return replace(sqlerrm, 'sale:', ''); end $$;
select pg_temp.verificar(pg_temp.con(:'j1', :'ger', :'pro', 'pct', '1', 'kg', '4') = 'Recontar' and pg_temp.con(:'j1', :'ger', :'pro', 'pct', '0.05', 'kg', '50') = 'Recontar', 'supera los kilos o el porcentaje: basta uno para recontar');
select pg_temp.verificar(pg_temp.con(:'j1', :'ger', :'pro', 'pct', '1', 'kg', '5') = 'Investigar' and pg_temp.con(:'j1', :'ger', :'pro', 'metodo', 'balanza', 'kg', '10') = 'Investigar', 'dentro de los dos límites no hace falta recontar');
select pg_temp.verificar(pg_temp.con(:'j1', :'ger', :'pro', 'metodo', 'nominal', 'kg', '10') = 'Recontar', 'el criterio de otro método no se aplica');
select pg_temp.como(:'ger') \gset
select public.alm_criterio_autorizar(pg_temp.d('pct', '2', 'referencia', 'Acta 10 de prueba')) \gset
reset role; update public.alm_criterios_reconteo set autorizado_en = now() + interval '1 minute'; set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Recontar', 'un criterio autorizado después del corte no alcanza a esa jornada');
reset role; update public.alm_criterios_reconteo set autorizado_en = now() - interval '5 days'; set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Investigar', 'resuelto el traslado, el silo se puede investigar');
select public.alm_ajuste_pedir(pg_temp.d('fila_id', :'fs', 'causa', 'Merma documentada', 'respaldo', 'Acta de limpieza 22', 'revisado', 'true')) as aj \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-05'')', :'aj'), 'Gerencia', 'Producción no aprueba');
select pg_temp.pide(format('select public.alm_jornada_terminar(%L)', :'j1'), 'pendientes', 'no se archiva con una solicitud pendiente');
select pg_temp.como(:'ger') \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, '''')', :'aj'), 'referencia', 'sin referencia no se aprueba');
savepoint cambia; reset role;
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'h1', 'consumo', -100, now() + interval '1 minute');
set role authenticated; select pg_temp.como(:'ger') \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-05'')', :'aj'), 'Cambió el saldo', 'un movimiento posterior invalida la solicitud');
select pg_temp.verificar(pg_temp.fila(:'j1', 'HIS-101', 'PTHIS-01') ->> 'posterior_n' = '1', 'el movimiento posterior queda identificado');
rollback to cambia; set role authenticated; select pg_temp.como(:'ger') \gset
select public.alm_ajuste_resolver(:'aj', true, 'GER-05') \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-05'')', :'aj'), 'ya se resolvió', 'el doble clic no aplica dos veces');
select pg_temp.verificar(pg_temp.saldo(:'har') = '6795/1990' and pg_temp.kar(:'har') = 8785, '7. el ajuste aprobado de −5 kg deja 8.785 kg');
select pg_temp.verificar(public.alm_jornada_terminar(:'j1') = 'cerrada', 'sin pendientes la jornada se cierra');
reset role; update public.alm_jornadas set corte = corte - interval '1 hour';
update public.movimientos_lote set creado_en = creado_en - interval '40 minutes' where creado_en = now(); update public.alm_ubicaciones set registrado_en = registrado_en - interval '40 minutes' where registrado_en = now(); update public.alm_operaciones set registrado_en = registrado_en - interval '40 minutes', ocurrido_en = ocurrido_en - interval '40 minutes' where registrado_en = now();

-- Autoaprobación, estimación visual, hallazgo, vacío y tardío.
set role authenticated; select pg_temp.como(:'ger') \gset
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'ciclico', 'alcance', jsonb_build_array(jsonb_build_object('silo_id', :'si1'), jsonb_build_object('lote_id', :'h3', 'sector_id', :'sb'), jsonb_build_object('silo_id', :'si4'), jsonb_build_object('lote_id', :'g5', 'sector_id', :'sc')))) as j2 \gset
select pg_temp.como(:'alm') \gset
select public.alm_hallazgo(:'j2', :'ses', 'Sacos sin etiqueta', 'Pasillo de Nave 2') \gset
select pg_temp.lee(pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01'), 'balanza', null, '[]', 6700) \gset
select pg_temp.lee(pg_temp.fila(:'j2', 'HIS-103', 'Sector B'), 'nominal', 16, '[20]') \gset
select pg_temp.lee(pg_temp.fila(:'j2', 'SI-402', 'SI-04'), 'visual', null, '[]', 9000) \gset
select pg_temp.lee(pg_temp.fila(:'j2', 'SG-205', 'Sector A'), 'vacio', null) \gset
select pg_temp.lee(x, 'nominal', 3) from jsonb_array_elements(public.alm_jornada_ver(:'j2') -> 'filas') x where (x ->> 'hallazgo')::boolean \gset
reset role; update public.alm_jornadas set corte = now() - interval '5 minutes' where id = :'j2';
set role authenticated; select pg_temp.como(:'ger') \gset
select public.alm_jornada_cerrar_conteo(:'j2') \gset
reset role;
-- Se guarda ahora un envasado del silo que ocurrió antes del corte.
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, registrado_por) values (gen_random_uuid(), :'si1', :'lin', :'har', 'saco_50', 2, 95, now() - interval '20 minutes', :'pro') returning id as tar \gset
insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id) values (:'h1', 'consumo', -95, :'tar');
set role authenticated; select pg_temp.como(:'ger') \gset
select pg_temp.verificar(pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Revisar corte' and (pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01') ->> 'diferencia_kg')::numeric = 0 and (pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01') ->> 'libros_kg')::numeric = 6795, 'F. el registro tardío se suma a los libros del corte y la foto original no cambia');
select public.alm_tardios_reconocer((pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01') ->> 'id')::uuid) \gset
select pg_temp.verificar(pg_temp.fila(:'j2', 'HIS-101', 'PTHIS-01') ->> 'estado' = 'Conforme', 'revisado el tardío, la fila queda conforme');
select pg_temp.verificar(pg_temp.fila(:'j2', 'SI-402', 'SI-04') ->> 'estado' = 'Verificar' and pg_temp.fila(:'j2', 'SG-205', 'Sector A') ->> 'estado' = 'Restringido', 'la estimación visual y lo restringido no habilitan ajuste');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.alm_jornada_ver(:'j2') -> 'filas') x where x ->> 'estado' = 'Identificar'), 'un hallazgo no genera existencia');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', pg_temp.fila(:'j2', 'SI-402', 'SI-04') ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Foto 1', 'revisado', 'true')), 'Verificar', 'sin medición comprobable no hay solicitud');
select pg_temp.verificar(pg_temp.fila(:'j2', 'HIS-103', 'Sector B') ->> 'estado' = 'Recontar', 'una diferencia sobre el criterio vigente pide reconteo');
select pg_temp.como(:'al2') \gset
select pg_temp.lee(pg_temp.fila(:'j2', 'HIS-103', 'Sector B'), 'nominal', 16, '[20]') \gset
select pg_temp.como(:'ger') \gset
select public.alm_ajuste_pedir(pg_temp.d('fila_id', pg_temp.fila(:'j2', 'HIS-103', 'Sector B') ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Acta de rotura', 'revisado', 'true')) as aj2 \gset
select pg_temp.pide(format('select public.alm_ajuste_resolver(%L, true, ''GER-06'')', :'aj2'), 'otra persona', 'G. quien solicita no aprueba');
select pg_temp.como(:'adm') \gset
select public.alm_ajuste_resolver(:'aj2', false, 'GER-06') \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6700/1990', 'devolver el ajuste no mueve existencias');
select pg_temp.verificar(public.alm_jornada_terminar(:'j2') = 'archivada', 'archivar con pendientes no los resuelve');

-- ═════ Silo con varios lotes: el caso se abre desde Inventario, se resuelve en Producción › Silos y la resolución se consulta aquí.
savepoint silos; reset role;
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SI-09', 'Silo de grano 9', 'silo', :'ind') returning id as si9 \gset
select pg_temp.lote('SI-901', :'ind', 'materia_prima', 'granel', 6000, null, null, :'si9') as i9a, pg_temp.lote('SI-902', :'ind', 'materia_prima', 'granel', 4000, null, null, :'si9') as i9b \gset
set role authenticated; select pg_temp.como(:'adm') \gset
select public.guardar_jefe_turno(null, 'Jefe Demo', '2700', true) as jefe \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('silo_id', :'si9')))) as j9 \gset
select pg_temp.como(:'alm') \gset
select pg_temp.lee(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09'), 'balanza', null, '[]', 9500) \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_cerrar_conteo(:'j9') \gset
select pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') as fz \gset
select pg_temp.verificar(:'fz'::jsonb ->> 'estado' = 'Resolver en Silos' and (:'fz'::jsonb ->> 'varios_lotes')::boolean and :'fz'::jsonb ->> 'caso_silo' is null, 'silo con dos lotes y −500 kg: se resuelve en Silos y todavía no tiene caso');
select pg_temp.pide(format('select public.alm_ajuste_pedir(%L)', pg_temp.d('fila_id', :'fz'::jsonb ->> 'id', 'causa', 'Merma documentada', 'respaldo', 'Acta 9', 'revisado', 'true')), 'Producción › Silos', 'Almacenes no ajusta un silo con varios lotes');
-- El vínculo es explícito: un conteo del mismo silo registrado para otra cosa no resuelve, ni siquiera aprobado.
reset role;
create function pg_temp.antes() returns void language plpgsql as $$ begin -- Simula que lo de Silos pasó hace un rato: toda la prueba corre a la misma hora.
  set local session_replication_role = replica; update public.conteos_silo set contado_en = contado_en - interval '1 minute', aprobado_en = aprobado_en - interval '1 minute' where silo_id in (select id from public.silos where codigo = 'SI-09');
  update public.alm_casos_silo set contado_en = contado_en - interval '1 minute', aprobado_en = aprobado_en - interval '1 minute'; update public.movimientos_lote set creado_en = creado_en - interval '1 minute' where conteo_silo_id is not null; set local session_replication_role = origin; end $$;
set role authenticated; select pg_temp.como(:'pla') \gset
select jsonb_build_object('kg', 9500, 'jefe_id', :'jefe', 'pin', '2700') as kg9 \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(x ->> 'jornada' is not null and x ->> 'silo_id' = :'si9' and x ->> 'conteo_id' is null and x::text !~ 'kg') from jsonb_array_elements(public.alm_casos_silo_ver()) x), 'Silos ve el caso pendiente con su jornada, sin cifras');
savepoint ajeno;
select public.registrar_conteo_silo(:'si9', :'kg9') ->> 'conteo_id' as co8 \gset
select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resolver en Silos' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'caso_silo' is null, 'el conteo semanal del mismo silo, sin indicar el caso, no se vincula');
select public.aprobar_ajuste_silo(:'co8', 'Planilla 11 semanal') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resolver en Silos' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'caso_silo' is null, 'aprobado, tampoco resuelve la diferencia anterior');
select pg_temp.verificar(public.alm_jornada_terminar(:'j9') = 'archivada' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'resultado' = 'abierta', 'y la jornada queda archivada con ese pendiente');
rollback to ajeno; set role authenticated; select pg_temp.como(:'pla') \gset
select pg_temp.pide(format('select public.alm_caso_silo_contar(%L, %L, %L)', :'fz'::jsonb ->> 'id', :'si4', :'kg9'), 'otro silo', 'el caso no se atiende con el conteo de otro silo');
select pg_temp.pide(format('select public.alm_caso_silo_contar(%L, %L, %L)', :'fz'::jsonb ->> 'id', :'si9', :'kg9'::jsonb || '{"solo_anotar": true}'), 'solo anotar', 'una medida de «solo anotar» no resuelve');
select pg_temp.verificar(public.alm_caso_silo_contar((:'fz'::jsonb ->> 'id')::uuid, :'si9', :'kg9'::jsonb || '{"pin": "0000"}') ->> 'estado' = 'pin_incorrecto' and jsonb_array_length(public.alm_casos_silo_ver()) = 1 and public.alm_casos_silo_ver() #>> '{0,estado}' is null, 'con el PIN equivocado no queda conteo ni vínculo');
select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_caso_silo_contar(%L, %L, %L)', :'fz'::jsonb ->> 'id', :'si9', :'kg9'), 'Solo la tableta', 'los permisos de Silos no cambian');
select pg_temp.como(:'pla') \gset
select public.alm_caso_silo_contar((:'fz'::jsonb ->> 'id')::uuid, :'si9', :'kg9') ->> 'conteo_id' as co9 \gset
select pg_temp.como(:'pro') \gset
select pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') as fz \gset
select pg_temp.verificar(:'fz'::jsonb ->> 'estado' = 'Resolver en Silos' and :'fz'::jsonb #>> '{caso_silo,estado}' = 'por_aprobar' and (:'fz'::jsonb #>> '{caso_silo,diferencia_kg}')::numeric = -500 and public.alm_casos_silo_ver() #>> '{0,conteo_id}' = :'co9', 'contado para el caso, queda vinculado a su jornada y su fila, por aprobar');
reset role; select pg_temp.antes(); set role authenticated; select pg_temp.como(:'pla') \gset
savepoint encima;
select public.registrar_conteo_silo(:'si9', :'kg9') \gset
select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,estado}' = 'reemplazado', 'otro conteo encima, sin indicar el caso, corta el vínculo');
select public.aprobar_ajuste_silo(:'co9', 'Planilla 13 de otra operación') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resolver en Silos' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,estado}' = 'reemplazado', 'y su aprobación no resuelve el caso anterior');
rollback to encima; reset role;
update public.conteos_silo set estado = 'aprobado', aprobado_en = now(), aprobado_por = :'pro', motivo = 'Resuelto por el corte quincenal de prueba' where id = :'co9';
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resolver en Silos' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,estado}' = 'otra_operacion', 'cerrado por el corte quincenal, sin ajuste propio, tampoco resuelve');
rollback to encima; reset role;
update public.conteos_silo set estado = 'ok' where id = :'co9'; update public.conteos_silo set contado_en = now(), kg_contado = 9000, estado = 'por_aprobar' where id = :'co9';
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resuelto en Silos' and (pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,contado_kg}')::numeric = 9500, 'lo resuelto dentro de la tolerancia tampoco se reabre por un conteo posterior');
rollback to encima; set role authenticated; select pg_temp.como(:'pro') \gset
select public.pedir_recontar_silo(:'co9', 'Medir otra vez') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,estado}' = 'recontar', 'si Silos pide recontar, el caso lo muestra');
select pg_temp.como(:'pla') \gset
select public.alm_caso_silo_contar((:'fz'::jsonb ->> 'id')::uuid, :'si9', :'kg9') \gset
select pg_temp.como(:'pro') \gset
select public.aprobar_ajuste_silo(:'co9', 'Planilla 12 de medición') \gset
select pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') as fz \gset
select pg_temp.verificar(:'fz'::jsonb ->> 'estado' = 'Resuelto en Silos' and :'fz'::jsonb #>> '{caso_silo,aprobo}' = 'Producción Demo' and :'fz'::jsonb #>> '{caso_silo,motivo}' = 'Planilla 12 de medición', 'aprobado el conteo del caso, Inventario muestra quién, cuándo y con qué motivo');
select pg_temp.pide(format('select public.alm_caso_silo_contar(%L, %L, %L)', :'fz'::jsonb ->> 'id', :'si9', :'kg9'), 'por resolver', 'un caso resuelto no se atiende otra vez');
reset role; select pg_temp.verificar((select sum(saldo_kg) = 9500 from public.lotes_producidos where silo_id = :'si9') and (select count(*) = 0 from public.alm_ajustes a where a.fila_id = (:'fz'::jsonb ->> 'id')::uuid), 'el saldo lo movió Silos una sola vez, sin ajuste de Almacenes');
select pg_temp.verificar((select count(*) = 1 and bool_and(m.conteo_silo_id = :'co9') from public.movimientos_lote m join public.alm_casos_silo c on c.conteo_silo_id = m.conteo_silo_id and c.aprobado_en = m.creado_en where c.fila_id = (:'fz'::jsonb ->> 'id')::uuid), 'del movimiento se llega al conteo, a la fila y a la jornada');
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(public.alm_jornada_terminar(:'j9') = 'cerrada' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'resultado' = 'en_silos', 'la jornada se cierra sin pendientes y conserva la resolución');
-- Después: otro conteo del silo no cambia el acta, y el conteo de este caso no resuelve la jornada siguiente.
reset role; select pg_temp.antes();
update public.conteos_silo set contado_en = now(), kg_contado = 9000, estado = 'por_aprobar', aprobado_en = null, aprobado_por = null, motivo = null where id = :'co9';
set role authenticated; select pg_temp.como(:'pro') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resuelto en Silos' and (pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,contado_kg}')::numeric = 9500 and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') #>> '{caso_silo,motivo}' = 'Planilla 12 de medición', 'un conteo posterior del silo no altera la resolución guardada');
select public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('silo_id', :'si9')))) as j9 \gset
select pg_temp.como(:'alm') \gset
select pg_temp.lee(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09'), 'balanza', null, '[]', 9400) \gset
select pg_temp.como(:'pro') \gset
select public.alm_jornada_cerrar_conteo(:'j9') \gset
select pg_temp.verificar(pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'estado' = 'Resolver en Silos' and pg_temp.fila(:'j9', 'Varios lotes', 'SI-09') ->> 'caso_silo' is null, 'el conteo de un caso no resuelve la jornada siguiente del mismo silo');
rollback to silos; set role authenticated;

-- ═════ I. Cobertura: salida especial, reenvasado, sin ubicación
select pg_temp.como(:'alm') \gset
select pg_temp.pide(format('select public.alm_transferir(%L)', pg_temp.d('lote_id', :'g5', 'origen_sector_id', :'sc', 'sector_id', :'sc', 'completos', '1')), 'distinto', 'origen y destino iguales no') ;
select public.alm_transferir(pg_temp.d('lote_id', :'s7', 'sector_id', :'sc', 'completos', '12')) \gset
reset role; select pg_temp.verificar(pg_temp.en(:'s7', :'sc') = '600/12', 'un lote sin ubicación se confirma sin cambiar su saldo'); set role authenticated; select pg_temp.como(:'alm') \gset
select public.alm_salida_pedir(pg_temp.d('lote_id', :'h3', 'tipo', 'muestra', 'cantidad', '1', 'destinatario', 'Laboratorio de prueba', 'motivo', 'Contramuestra del mes')) as sal \gset
select pg_temp.pide(format('select public.alm_salida_entregar(%L)', pg_temp.d('salida_id', :'sal', 'origen_sector_id', :'sb')), 'no está autorizada', 'sin autorización no se entrega');
select pg_temp.como(:'ger') \gset
select public.alm_salida_autorizar(:'sal', 'GER-07') \gset
select pg_temp.como(:'alm') \gset
select public.alm_salida_entregar(pg_temp.d('salida_id', :'sal', 'origen_sector_id', :'sb')) \gset
select pg_temp.verificar(pg_temp.saldo(:'har') = '6700/1940' and pg_temp.kar(:'har') = 8640, 'la salida especial descuenta una vez, al entregarse');
select public.alm_reenvasar(pg_temp.d('lote_id', :'h3', 'origen_sector_id', :'sb', 'sector_id', :'sc', 'completos', '4', 'presentacion', 'saco_40')) as ree \gset
select pg_temp.verificar(:'ree'::jsonb ->> 'completos' = '5' and pg_temp.saldo(:'har') = '6700/1940' and pg_temp.kar(:'har') = 8640, 'reenvasar 4 sacos de 50 en 5 de 40 conserva los kilos');
select pg_temp.verificar((select count(*) = 1 from public.lotes_producidos where codigo = 'HIS-103-R1' and producto_id = :'har' and estado = 'liberado' and vence is not null and saldo_unidades = 5), 'el lote nuevo hereda producto, vencimiento y habilitación');
select pg_temp.pide(format('select public.alm_reenvasar(%L)', pg_temp.d('lote_id', :'g5', 'origen_sector_id', :'sc', 'sector_id', :'sc', 'completos', '4', 'presentacion', 'saco_40')), 'no se reenvasa', 'lo retenido no se reenvasa');

-- ═════ H y J. Kardex coherente e históricos intactos
select pg_temp.verificar(public.alm_kardex(null, current_date, current_date) -> 'productos' @> jsonb_build_array(jsonb_build_object('id', :'har')) and jsonb_array_length(public.alm_kardex(:'har', current_date, current_date) -> 'diferencias') = 0, 'Kardex: la lista de productos sale de los lotes y ningún lote difiere de su saldo guardado');
select pg_temp.verificar((select bool_and((k ->> 'libros_kg')::numeric = (k ->> 'movimientos_kg')::numeric and pg_temp.kar(p.id) + (k ->> 'entrega_kg')::numeric = (k ->> 'libros_kg')::numeric) from public.productos p cross join lateral public.alm_kardex(p.id, current_date - 5, current_date + 1) k where p.id in (:'har', :'sc3', :'ind', :'ses', :'gpa')), 'H. en cada producto, apertura más movimientos es igual a libros');
select pg_temp.verificar((select jsonb_array_length(k -> 'lineas') = 0 and (select sum((x ->> 'kg')::numeric) from jsonb_array_elements(k -> 'apertura') x) is null from (select public.alm_kardex(:'har', current_date - 60, current_date - 50) as k) z), 'un período anterior no trae movimientos');
reset role;
select pg_temp.verificar(not exists (select 1 from antes a left join public.movimientos_lote m on m.id = a.id where m.id is null or m.kg <> a.kg or m.unidades is distinct from a.unidades or m.lote_id <> a.lote_id), 'J. ningún movimiento anterior cambió');
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos l where l.producto_id in (:'har', :'sc3', :'ind', :'ses', :'gpa') and l.saldo_kg <> (select sum(m.kg) from public.movimientos_lote m where m.lote_id = l.id)), 'el saldo de cada lote es la suma de su libro');
-- Las tablas nuevas no se leen ni se escriben sin sus funciones.
set role authenticated; select pg_temp.como(:'alm') \gset
select pg_temp.pide('select 1 from public.' || t, 'permission denied', t || ' no se lee directamente') from unnest(array['alm_preparaciones', 'alm_apartados', 'alm_estibaje', 'alm_revisiones', 'alm_salidas', 'alm_jornadas', 'alm_jornada_filas', 'alm_lecturas', 'alm_ajustes', 'alm_jornada_bitacora', 'alm_v22_previas']) t;
select pg_temp.como(:'com') \gset
select pg_temp.pide('select public.alm_operaciones_ver()', '', 'Comercial no entra en Operaciones');
select pg_temp.pide(format('select public.alm_preparar(''local'', %L, gen_random_uuid())', :'v8'), 'almacén', 'Comercial no prepara cargas');
reset role;
rollback;
