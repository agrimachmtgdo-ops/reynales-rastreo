-- Decisión 10 · Viajes ya en ruta sin marca de Portería, salidas irregulares anteriores al registro y ventas locales que salieron sin cumplir.
\set QUIET on
\pset tuples_only on
\pset format unaligned
\ir apoyo/salidas_calidad_base.sql
update public.exi_politica set calidad_obligatoria = false;
select 'salidas/' || gen_random_uuid() || '.jpg' as foto \gset
insert into storage.objects (bucket_id, name) values ('erp', :'foto');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'lib', 20), public.cargar_lote_producido(:'a2', :'lib', 20) \g /dev/null
-- El camión 1 cerró la carga hace cinco días, inició el viaje, y nadie marcó la puerta.
update public.asignaciones set llegada_fabrica = now() - interval '6 days', liberado_en = now() - interval '5 days', liberado_motivo = 'Prueba 665' where id in (:'a1', :'a2');
select public.aplicar_etapa(:'a1', 'cargado', 'sistema', now() - interval '4 days 23 hours', '{}'), public.aplicar_etapa(:'a1', 'en_ruta', 'sistema', now() - interval '4 days 22 hours', '{}'), public.aplicar_etapa(:'a1', 'en_frontera', 'sistema', now() - interval '3 days', '{}') \g /dev/null
-- El camión 2 inició el viaje hace una hora: todavía lo marca Portería.
select public.aplicar_etapa(:'a2', 'en_ruta', 'sistema', now() - interval '1 hour', '{}') \g /dev/null
select md5(concat((select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m), (select string_agg(c::text, '|' order by c.id) from public.cargas_lote c), (select string_agg(l.id || ':' || l.saldo_kg, '|' order by l.id) from public.lotes_producidos l))) as inv \gset
select md5(string_agg(e::text, '|' order by e.id)) as horas from public.eventos e where e.asignacion_id = :'a1' \gset
select to_jsonb(a) as fila from public.asignaciones a where a.id = :'a1' \gset

set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar((select count(*) = 1 and bool_and(calculada and id is null and origen = 'viaje_sin_marca' and dias in (4, 5) and salida_efectiva is null and viaje is not null) from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'el viaje antiguo aparece como pendiente calculado');
select pg_temp.verificar(not exists (select 1 from public.salidas_irregulares_lista() where asignacion_id in (:'a2', :'a3')), 'el que salió hace una hora y el que no salió, no');
reset role;
select pg_temp.verificar(not exists (select 1 from public.salidas_irregulares where asignacion_id = :'a1') and (select to_jsonb(a) = :'fila'::jsonb from public.asignaciones a where a.id = :'a1'), 'mirarlo no escribe nada');
-- Un viaje ya entregado: solo si empezó o seguía en camino cuando Portería ya marcaba salidas.
savepoint entregado;
set local session_replication_role = replica;
update public.asignaciones set salida_porteria = null, salida_porteria_autorizada = null where salida_porteria is not null;
update public.asignaciones set etapa = 'entregado' where id = :'a1';
select count(*) as antes_de_porteria from public.asignaciones a where a.id = :'a1' and (select min(x.salida_porteria) from public.asignaciones x) is null \gset
select pg_temp.como(:'ger');
select pg_temp.verificar(:antes_de_porteria = 1 and not exists (select 1 from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'entregado antes de que Portería marcara salidas: no se lista');
update public.asignaciones set salida_porteria = now() - interval '20 days', salida_porteria_autorizada = true where id = :'a3';
select pg_temp.verificar((select calculada from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'entregado después: sí');
-- Seguía en camino cuando Portería empezó a marcar: también falta su marca.
update public.asignaciones set salida_porteria = now() - interval '1 day' where id = :'a3';
select pg_temp.verificar(not exists (select 1 from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'empezó antes y no consta cuándo se entregó: no se lista');
insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values (:'a1', 'cambio_etapa', 'entregado', now() - interval '2 hours', 'despacho');
select pg_temp.verificar((select calculada from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'entregado cuando Portería ya marcaba: se lista');
rollback to entregado;
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like '%hace más de 12 horas%hora real%', 'Portería no lo marca con la hora de ahora');
select jsonb_build_object('asignacion_id', :'a1', 'motivo', 'La garita no tenía turno ese día', 'responsable', 'Encargado de despacho', 'evidencia', jsonb_build_array(:'foto')) as reg \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', :'reg'::jsonb || jsonb_build_object('salida_efectiva', now() - interval '1 day'))) like '%posterior a la llegada%frontera%', 'la salida no puede ser posterior a la llegada a frontera');
select public.salida_irregular_registrar(:'reg'::jsonb || jsonb_build_object('salida_efectiva', now() - interval '4 days 21 hours')) ->> 'id' as s1 \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(not calculada and estado = 'abierto' and condiciones = array['Viaje iniciado sin marca de Portería'] and salida_efectiva = now() - interval '4 days 21 hours') from public.salidas_irregulares_lista() where asignacion_id = :'a1'), 'se regulariza por la misma vía y sigue siendo uno solo');
reset role;
select pg_temp.verificar((select md5(string_agg(e::text, '|' order by e.id)) = :'horas' from public.eventos e where e.asignacion_id = :'a1') and (select etapa = 'en_frontera' and not salida_porteria_autorizada from public.asignaciones where id = :'a1'), 'no cambia la etapa ni sus horas originales');
select pg_temp.verificar((select md5(concat((select string_agg(m::text, '|' order by m.id) from public.movimientos_lote m), (select string_agg(c::text, '|' order by c.id) from public.cargas_lote c), (select string_agg(l.id || ':' || l.saldo_kg, '|' order by l.id) from public.lotes_producidos l))) = :'inv'), 'ni mueve inventario');

-- Una salida irregular marcada antes de existir este registro.
set local session_replication_role = replica;
update public.asignaciones set salida_porteria = now() - interval '2 days', salida_porteria_por = :'gua', salida_porteria_autorizada = false, salida_porteria_motivo = 'Salió sin cierre de carga' where id = :'a3';
set local session_replication_role = origin;
select to_jsonb(a) as fila3 from public.asignaciones a where a.id = :'a3' \gset
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar((select calculada and origen = 'anterior' and motivo = 'Salió sin cierre de carga' from public.salidas_irregulares_lista() where asignacion_id = :'a3'), 'la anterior también se lista como calculada');
select public.salida_irregular_registrar(jsonb_build_object('asignacion_id', :'a3', 'evidencia', jsonb_build_array(:'foto'))) ->> 'id' as s3 \gset
select pg_temp.como(:'ger');
select public.salida_irregular_cerrar(:'s3', 'Revisada con el parte del día', null, 'Parte de prueba 665');
reset role;
select pg_temp.verificar((select to_jsonb(a) = :'fila3'::jsonb from public.asignaciones a where a.id = :'a3') and (select origen = 'anterior' and salida_efectiva = now() - interval '2 days' and registrada_por = :'gua' and estado = 'regularizado' from public.salidas_irregulares where id = :'s3'), 'se abre con lo que se anotó entonces, sin cambiarlo');

-- Venta local: el lote pasó a retenido con el camión cargado y la nota se fue igual.
select pg_temp.nota('VL-66-02', :'uni', :'ter', :'ploc') as n1 \gset
select id as li1 from public.vl_lineas where nota_id = :'n1' \gset
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.salida_irregular_registrar(%L)', jsonb_build_object('nota_id', :'n1', 'salida_efectiva', now(), 'motivo', 'Salió sin avisar a nadie', 'responsable', 'Encargado de despacho'))) like '%no figura cargada%', 'sin carga registrada no se inventa una salida');
select public.vl_cargar(:'n1', jsonb_build_array(jsonb_build_object('linea_id', :'li1', 'lote_id', :'loc', 'sacos', 10)));
reset role;
update public.lotes_producidos set estado = 'retenido' where id = :'loc';
select count(*) as movs from public.movimientos_lote where nota_venta_id = :'n1' \gset
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_salida(%L, %L, %L)', :'n1', '066VLO', 'Retira 66')) like '%Calidad objeta P66-LOC (retenido)%', 'la salida normal sigue impedida');
select public.salida_irregular_registrar(jsonb_build_object('nota_id', :'n1', 'salida_efectiva', now(), 'motivo', 'Salió sin avisar a nadie', 'responsable', 'Encargado de despacho')) ->> 'id' as s4 \gset
select pg_temp.verificar((select condiciones = array['Sin liberar por Calidad: lote P66-LOC retenido'] and documento_viaje = 'VL-66-02' and placa = '066VLO' and origen = 'venta_local' from public.salidas_irregulares_lista() where nota_id = :'n1'), 'el hecho queda registrado con lo que incumplió');
select pg_temp.verificar((public.salida_irregular_registrar(jsonb_build_object('nota_id', :'n1', 'salida_efectiva', now(), 'motivo', 'Segundo aviso del mismo caso', 'responsable', 'Otra persona')) ->> 'repetida')::boolean, 'una sola vez');
reset role;
select pg_temp.verificar((select estado = 'salio' and salida_en = now() from public.vl_notas where id = :'n1') and (select count(*) = :movs from public.movimientos_lote where nota_venta_id = :'n1') and (select estado = 'retenido' from public.lotes_producidos where id = :'loc'), 'la nota sale, el lote sigue retenido y no hay otro movimiento');
select pg_temp.verificar(exists (select 1 from public.exi_eventos where nota_id = :'n1' and accion = 'salida_retenida' and motivo = 'Salió retenido'), 'y el lote conserva el aviso, sin excepción');
select pg_temp.verificar((select count(*) = 1 from public.alarmas_fuentes(false) where tipo = 'salida_sin_autorizacion' and ref_id = :'n1'), 'avisa la misma alarma');
rollback;
