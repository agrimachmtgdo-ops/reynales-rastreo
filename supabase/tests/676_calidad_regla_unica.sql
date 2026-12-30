-- Cuarta ronda · Una sola regla de Calidad: excepción de 24 horas que solo cubre la falta de dictamen, y un solo interruptor para todos los puntos.
-- Datos inventados; el control se enciende solo dentro de esta prueba y todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
insert into public.ubicaciones (nombre, pais, tipo, lat, lon) select v.n, 'PE', v.t::public.tipo_ubicacion, -15.8, -70 from (values ('Puno', 'destino'), ('Fábrica 676', 'fabrica')) v (n, t)
 where not exists (select 1 from public.ubicaciones u where u.nombre = v.n or (v.t = 'fabrica' and u.tipo = 'fabrica'));
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
update public.exi_politica set calidad_obligatoria = false, proteger_reservas = false;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'cal', 'titular', 'Prueba 676'), (:'sup', 'suplente', 'Prueba 676');
create function pg_temp.decide(p_asig uuid, p_nota uuid, p_lote uuid) returns text language sql as $$ select concat_ws(' | ', d.causa, case when d.impide then 'impide' else 'no impide' end, d.motivo) from public.calidad__decide(p_asig, p_nota, p_lote) d $$;
\set datos '{"motivo": "Análisis conforme, falta la firma", "condiciones": "Entrega en destino único", "referencia": "Acta de prueba 676"}'
select jsonb_set(:'datos', '{vence_en}', to_jsonb(now() + interval '24 hours')) as dia, jsonb_set(:'datos', '{vence_en}', to_jsonb(now() + interval '24 hours 1 minute')) as pasado \gset

-- a) Un solo interruptor, apagado al migrar; el anterior es otro nombre del mismo.
select pg_temp.verificar(not public.exi_calidad_obligatoria() and not public.lotes_bloquear_no_liberado(), 'apagado en los dos nombres');
set role authenticated; select pg_temp.como(:'adm');
select pg_temp.verificar((public.exi_politica_ver() ->> 'calidad_obligatoria')::boolean is false, 'la pantalla lee apagado');
select public.fijar_lotes_bloquear_no_liberado(true);
select pg_temp.verificar((public.exi_politica_ver() ->> 'calidad_obligatoria')::boolean and public.lotes_bloquear_no_liberado(), 'el botón anterior enciende el mismo control');
reset role;
select pg_temp.verificar((select valor = 'true' from public.configuracion where clave = 'lotes_bloquear_no_liberado'), 'la clave anterior sigue al control');
set role authenticated; select pg_temp.como(:'ger'); select public.exi_politica_guardar(null, false); reset role;
select pg_temp.verificar(not public.lotes_bloquear_no_liberado() and (select valor = 'false' from public.configuracion where clave = 'lotes_bloquear_no_liberado'), 'apagarlo apaga los dos nombres');
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Prueba sin suplente' where usuario_id = :'sup' and retirado_en is null;
set role authenticated; select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_lotes_bloquear_no_liberado(true)') like '%falta designar: suplente%', 'por el botón anterior tampoco se enciende sin suplente');
reset role;
insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (:'sup', 'suplente', 'Prueba 676');

-- b) La misma respuesta para cada situación, con el control apagado y encendido.
select pg_temp.nota('VL-676-1', :'uni', :'ter', :'ploc') as n1 \gset
savepoint reglas;
update public.lotes_producidos set estado = 'en_reproceso' where id = :'loc';
select pg_temp.verificar(pg_temp.decide(:'a1', null, :'lib') = 'no impide' and pg_temp.decide(:'a1', null, :'ana') = 'en análisis | no impide | Falta el dictamen de Calidad' and pg_temp.decide(:'a1', null, :'ven') like 'vencido | no impide%'
  and pg_temp.decide(:'a1', null, :'rec') like 'rechazado | impide%' and pg_temp.decide(:'a1', null, :'loc') like 'en reproceso | impide%', 'camión, apagado: solo rechazado y en reproceso impiden');
select pg_temp.verificar(pg_temp.decide(null, :'n1', :'lib') = 'no impide' and pg_temp.decide(null, :'n1', :'ana') like 'en análisis | impide%' and pg_temp.decide(null, :'n1', :'ven') like 'vencido | impide%', 'venta local, apagado: todo lo no liberado impide');
update public.exi_politica set calidad_obligatoria = true;
select pg_temp.verificar(pg_temp.decide(:'a1', null, :'lib') = 'no impide' and pg_temp.decide(:'a1', null, :'ana') like '%| impide%' and pg_temp.decide(:'a1', null, :'ret') like '%| impide%' and pg_temp.decide(:'a1', null, :'ven') like '%| impide%', 'camión, encendido: igual que la venta local');
rollback to reglas;
-- Retenido y además vencido: todos lo llaman vencido y nadie ofrece excepción.
update public.lotes_producidos set vence = public.erp__hoy() - 1 where id = :'ret';
select pg_temp.verificar(public.calidad__causa(:'ret') = 'vencido' and (select impedimento = 'Vencido' from public.exi__lotes(array[:'ret']::uuid[])) and (select d.impedimento = 'Vencido' from public.vl__lotes_nota(:'n1', array[:'ret']::uuid[]) d), 'una sola lectura del estado en Existencias, ventas y cargas');
rollback to reglas;

-- c) Lote escrito a mano: la misma regla que el lote de inventario, también al corregir el número.
set role authenticated; select pg_temp.como(:'alm');
select format('{"producto_id":"%s","lote":"P66-REC","presentacion":"saco_50","unidades":5}', :'prod') as mano \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_lote(%L, null, %L)', :'a1', :'mano')) like '%«rechazado» y Calidad no lo liberó%', 'un rechazado tampoco se carga escrito a mano');
select public.guardar_lote(:'a1', null, jsonb_set(:'mano', '{lote}', '"P676-X"')) as cm \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_lote(%L, %L, %L)', :'a1', :'cm', :'mano')) like '%«rechazado» y Calidad no lo liberó%', 'ni entra corrigiendo el número de otro');
select public.guardar_lote(:'a1', null, jsonb_set(:'mano', '{lote}', '"P66-ANA"')) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) = 1 from public.exi_eventos where lote_id = :'ana' and accion = 'carga_sobre_retenido'), 'apagado: uno en análisis se carga y queda anotado');
rollback to reglas;

-- d) Ninguna excepción sustituye un requisito sanitario.
select pg_temp.lote('P676-SIN', :'prod', 'en_analisis') as sin \gset
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'sin', 'Cliente esperando el camión')) like '%requisito sanitario obligatorio (Informe del laboratorio)%solo cubre la falta de dictamen%', 'sin informe del laboratorio no hay excepción');
select pg_temp.verificar((select not admite_excepcion from public.calidad_lotes_por_cargar(:'a1') where lote_id = :'sin') and (select admite_excepcion from public.calidad_lotes_por_cargar(:'a1') where lote_id = :'ana'), 'la pantalla no la ofrece');
select public.calidad_excepcion_pedir(:'a1', null, :'ana', 'Falta solo la firma del dictamen') as x1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(null, %L, %L, %L)', :'n1', :'loc', 'Cliente esperando en la puerta')) like '%está liberado%', 'un lote liberado no la necesita');
reset role; update public.lotes_producidos set estado = 'en_analisis' where id = :'loc'; set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(null, %L, %L, %L)', :'n1', :'loc', 'Cliente esperando en la puerta')) like '%venta local no usa excepciones%', 'apagado: no se pide una excepción que no tendría efecto');
reset role; savepoint pedida;
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos, fuera_limite, creado_en) values (:'ana', 'laboratorio', 'Laboratorio 676', 'INF-676', '{}', '{Humedad}', clock_timestamp());
set role authenticated; select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'dia')) like '%requisito sanitario obligatorio (Valores dentro de límite)%', 'con un valor fuera de límite Gerencia no la otorga');
select public.calidad_excepcion_decidir(:'x1', false, '{"motivo": "Un valor quedó fuera de límite"}');
reset role; rollback to pedida;

-- e) 24 horas.
set role authenticated; select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'pasado')) like '%24 horas como máximo%', 'un minuto más de 24 horas se rechaza');
select public.calidad_excepcion_decidir(:'x1', true, :'dia');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.calidad_excepciones set vence_en = now() + interval ''2 days'' where id = %L', :'x1')) like '%no se modifica%', 'el plazo no se alarga');
update public.exi_politica set calidad_obligatoria = true;
set role authenticated; select pg_temp.como(:'alm');
select public.cargar_lote_producido(:'a1', :'ana', 10) \g /dev/null
reset role; update public.asignaciones set liberado_en = now() - interval '1 hour', liberado_motivo = 'Prueba 676' where id = :'a1';
savepoint cargada;
-- Una excepción anterior con siete días de plazo vale 24 horas desde que se otorgó.
set local session_replication_role = replica; update public.calidad_excepciones set decidida_en = now() - interval '25 hours', vence_en = now() + interval '5 days' where id = :'x1'; set local session_replication_role = origin;
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 5)', :'a1', :'ana')) like '%Calidad no lo liberó%', 'pasadas 24 horas no ampara más carga');
select pg_temp.verificar((select estado = 'vencida' and vence_en < now() from public.calidad_excepciones_lista() where id = :'x1'), 'la lista la muestra vencida');
select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'P0001 Falta: Calidad: lote P66-ANA en análisis%', 'ni la salida de lo que ya se cargó con ella');
reset role; rollback to cargada;
-- Un valor fuera de límite que llega después también la deja sin efecto; en la puerta se nota aunque el guardia no vea los análisis.
insert into public.analisis_lote (lote_id, tipo, laboratorio, numero_informe, archivos, fuera_limite, creado_en) values (:'ana', 'laboratorio', 'Laboratorio 676', 'INF-676', '{}', '{Humedad}', clock_timestamp());
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de('select * from public.requisitos_liberar(null)') like '42501%' and (select impide and not admite_excepcion from public.calidad_antes_de_salir(array[:'a1']::uuid[]))
  and pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'P0001 Falta: Calidad%', 'un análisis fuera de límite posterior detiene la salida');
reset role; rollback to cargada;
-- La inspección del camión y los demás controles de carga no se saltan con la excepción.
update public.configuracion set valor = 'true' where clave = 'inspeccion_obligatoria';
set role authenticated; select pg_temp.como(:'adm'); reset role;
select public.calidad_excepcion_pedir(:'a2', null, :'ana', 'Falta solo la firma del dictamen') as x2 from (select pg_temp.como(:'alm')) z \gset
set role authenticated; select pg_temp.como(:'ger'); select public.calidad_excepcion_decidir(:'x2', true, :'dia');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 10)', :'a2', :'ana')) like '%inspección aprobada%', 'sin inspección del camión no se carga, con excepción o sin ella');
reset role; rollback to cargada;
-- Escrito a mano con excepción: vale igual que el de inventario.
set role authenticated; select pg_temp.como(:'alm');
select public.guardar_lote(:'a1', null, replace(jsonb_set(:'mano', '{lote}', '"P66-ANA"')::text, 'saco_50', 'saco_40')::jsonb) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_lote(%L, null, %L)', :'a2', replace(jsonb_set(:'mano', '{lote}', '"P66-ANA"')::text, 'saco_50', 'saco_40')::jsonb)) like '%Calidad no lo liberó%', 'a mano: con excepción en su viaje, sin ella en otro');
reset role; rollback to cargada;

-- f) Sale con ella; en el transbordo la carga sigue amparada mientras el lote no cambie.
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(public.porteria_marcar_salida(:'a1'), 'sale dentro de las 24 horas');
reset role;
insert into public.vehiculos (transportista_id, placa) values (:'t1', '676TRA') returning id as v2 \gset
insert into public.tramos (mision_id, numero) select :'m1', 2 where not exists (select 1 from public.tramos where mision_id = :'m1' and numero = 2);
set local session_replication_role = replica;
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m1', :'t1', :'c1', :'v2', 2) returning id as b1 \gset
update public.calidad_excepciones set vence_en = now() - interval '1 hour', decidida_en = now() - interval '3 hours' where id = :'x1';
set local session_replication_role = origin;
select pg_temp.verificar(pg_temp.decide(:'b1', null, :'ana') = 'en análisis | no impide | Va con excepción de Gerencia', 'transbordo: la excepción usada en la salida sigue explicando la carga');
select pg_temp.verificar(pg_temp.decide(:'a2', null, :'ana') like '%| impide%', 'pero no ampara otro camión de la planta');
update public.lotes_producidos set estado = 'rechazado' where id = :'ana';
select pg_temp.verificar(pg_temp.decide(:'b1', null, :'ana') like 'rechazado | impide%', 'si el lote se rechaza en el camino, ya no');
rollback to reglas;

-- g) Retenido en parte: lo liberado se carga y la pantalla no dice lo contrario.
update public.exi_politica set calidad_obligatoria = true;
insert into public.exi_retenciones (lote_id, origen, kg, motivo) values (:'lib', 'calidad', 1000, 'Parte en duda 676');
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar((select causa = 'retenido en parte' and not impide from public.calidad_lotes_por_cargar(:'a1') where lote_id = :'lib') and public.cargar_lote_producido(:'a1', :'lib', 80) is not null
  and pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 1)', :'a1', :'lib')) like '%retenidos por Calidad%', 'se carga lo liberado y no lo retenido');
reset role;

-- h) Funciones internas cerradas.
select pg_temp.verificar(bool_and(not has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')), 'las funciones internas no se llaman desde fuera')
  from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('calidad__decide', 'calidad__sanitario', 'calidad__causa_de', 'calidad__requisitos', 'calidad__requisitos_base', 'calidad__produjo', 'calidad__exigir_ajeno', 'calidad__quien_puede', 'calidad__avisos_persona', 'calidad__trg_interruptor');
rollback;
