-- Decisión 3 · Titular y suplente, comprobación antes de encender, avisos antes de cargar y de salir, y excepción de Gerencia por viaje y lote.
-- El control se enciende solo dentro de esta prueba.
\set QUIET on
\pset tuples_only on
\pset format unaligned
\ir apoyo/salidas_calidad_base.sql
update public.calidad_autorizados set retirado_en = now(), motivo_retiro = 'Datos de otra prueba' where retirado_en is null;
update public.exi_politica set calidad_obligatoria = false, proteger_reservas = false;

-- a) Titular y suplente.
set role authenticated;
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cargo_asignar(%L, %L, %L)', :'cal', 'titular', 'Prueba de permiso')) like '42501%', 'Gerencia no designa: lo hace el administrador');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cargo_asignar(%L, %L, %L)', :'cal', 'jefe', 'Prueba de cargo')) like '%titular o suplente%', 'solo hay dos cargos');
select public.calidad_autorizar(:'cal', true, 'Autorizado sin cargo') \g /dev/null
select public.calidad_cargo_asignar(:'cal', 'titular', 'Responsable de la planta') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cargo_asignar(%L, %L, %L)', :'sup', 'titular', 'Otra persona')) like '%titular vigente es Persona Cal66%retírelo antes%', 'un cargo ocupado no se reemplaza en silencio');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.calidad_autorizados_lista()) x where x ->> 'cargo' = 'titular' and x ->> 'id' = :'cal'), 'la lista de la pantalla dice el cargo');
select pg_temp.verificar(public.calidad_cargo_asignar(:'cal', 'titular', 'Otra vez lo mismo') ->> 'estado' = 'sin_cambio', 'repetir la designación no crea otra fila');
select pg_temp.como(:'cal'); reset role;
select pg_temp.verificar(public.autoriza_calidad(), 'el titular dictamina HIS-EXT como antes');
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where retirado_en is null) = 1 and bool_or(motivo_retiro like 'Pasa a titular%') from public.calidad_autorizados where usuario_id = :'cal'), 'la fila anterior se cierra y queda en la historia');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.calidad_autorizados (usuario_id, cargo, motivo) values (%L, %L, %L)', :'sup', 'titular', 'Directo en la base')) like '23505%', 'la base no admite dos titulares vigentes');

-- b) Encender exige a los dos; nada más cambia de criterio.
set role authenticated;
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de('select public.exi_politica_guardar(null, true)') like '%falta designar: suplente de Calidad%', 'sin suplente no se enciende');
select pg_temp.verificar(pg_temp.error_de('select public.exi_politica_guardar(true, null)') is null and pg_temp.error_de('select public.exi_politica_guardar(false, false)') is null, 'la protección de reservas y el apagado no piden titular');
select pg_temp.verificar((select not (x ->> 'puede_encender')::boolean and not (x ->> 'encendido')::boolean from public.calidad_activacion() x), 'la comprobación dice que todavía no se puede');
select pg_temp.como(:'gua');
select pg_temp.verificar(public.calidad_activacion() is null, 'Portería no ve la comprobación');
select pg_temp.como(:'adm'); select public.calidad_cargo_asignar(:'sup', 'suplente', 'Suplente de la planta') \g /dev/null
reset role; savepoint apagado;

-- c) Apagado: avisa y no impide.
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) = 4 and bool_and(not impide) filter (where codigo in ('P66-ANA', 'P66-RET', 'P66-VEN')) and bool_or(impide) filter (where codigo = 'P66-REC')
    and bool_or(admite_excepcion) filter (where codigo = 'P66-ANA') and not bool_or(admite_excepcion) filter (where codigo in ('P66-VEN', 'P66-REC')) from public.calidad_lotes_por_cargar(:'a1') where codigo like 'P66%'), 'Almacén ve los cuatro lotes objetados, cuáles impiden y cuáles admiten excepción');
select pg_temp.verificar((select causa = 'en análisis' and falta like 'Calidad debe liberarlo%' from public.calidad_lotes_por_cargar(:'a1') where codigo = 'P66-ANA'), 'dice el estado y lo que falta');
select public.cargar_lote_producido(:'a1', :'ana', 20) \g /dev/null
select public.cargar_lote_producido(:'a2', :'lib', 20) \g /dev/null
reset role;
update public.asignaciones set liberado_en = now() - interval '1 hour', liberado_motivo = 'Prueba 662' where id in (:'a1', :'a2');
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar((select count(*) = 1 and bool_and(asignacion_id = :'a1' and lote = 'P66-ANA' and not impide) from public.calidad_antes_de_salir(array[:'a1', :'a2']::uuid[])), 'Portería: solo el camión con el lote en análisis, como aviso');
select pg_temp.como(:'tes');
select pg_temp.verificar((select count(*) = 1 from public.calidad_antes_de_salir(array[:'a1']::uuid[])), 'el personal del panel también lee el aviso');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.calidad_lotes_por_cargar(%L)', :'a1')) like '42501%', 'Tesorería no consulta la carga');
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.calidad_antes_de_salir(array[%L]::uuid[])', :'a1')) like '42501%', 'el operador de planta no');
reset role;

-- Encendido.
set role authenticated; select pg_temp.como(:'ger');
select pg_temp.verificar((select (x ->> 'puede_encender')::boolean and jsonb_path_exists(x, '$.detenidos[*].lotes[*] ? (@ == "lote P66-ANA en análisis")') from public.calidad_activacion() x), 'con titular y suplente se puede; y avisa qué camión quedaría detenido');
select public.exi_politica_guardar(null, true);
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 5)', :'a2', :'ana')) like '%Calidad no lo liberó%', 'encendido: el lote en análisis no se carga');
select pg_temp.verificar((select impide from public.calidad_lotes_por_cargar(:'a2') where codigo = 'P66-ANA'), 'y la pantalla lo dice antes');

-- d) Excepción: la pide uno y la otorga otro de Gerencia.
select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'ana', 'Motivo de prueba largo')) like '42501%' and pg_temp.error_de('select * from public.calidad_excepciones_lista()') like '42501%', 'Portería no pide ni ve excepciones');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'rec', 'Motivo de prueba largo')) like '%está rechazado: no admite excepción%', 'un lote rechazado no admite excepción');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'ven', 'Motivo de prueba largo')) like '%está vencido: no admite excepción%', 'uno vencido tampoco');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'lib', 'Motivo de prueba largo')) like '%no necesita excepción%', 'uno liberado no la necesita');
select public.calidad_excepcion_pedir(:'a1', null, :'ana', 'El laboratorio entrega mañana') as x1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_pedir(%L, null, %L, %L)', :'a1', :'ana', 'Motivo de prueba largo')) like '%Ya hay una solicitud%', 'una sola solicitud por viaje y lote');
reset role;
\set datos '{"motivo": "Análisis preliminar conforme", "condiciones": "Descarga separada en destino", "referencia": "Acta de prueba 01"}'
select jsonb_set(:'datos', '{vence_en}', to_jsonb(now() + interval '1 day')) as bien \gset
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien')) like '42501%', 'Almacén no otorga');
select pg_temp.como(:'cal');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien')) like '42501%', 'el titular de Calidad tampoco: libera el lote o no');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien'::jsonb - 'condiciones')) like '%condiciones%', 'exige condiciones');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien'::jsonb - 'referencia')) like '%documento%', 'exige evidencia o referencia');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien'::jsonb - 'vence_en')) like '%hasta cuándo%', 'exige vencimiento');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', jsonb_set(:'bien', '{vence_en}', to_jsonb(now() + interval '8 days')))) like '%como máximo%', 'el plazo tiene un máximo (siete días; 24 horas desde 20280825000100)');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x1', :'bien'::jsonb || '{"evidencia": "excepciones-calidad/no-existe.pdf"}')) like '%no se subió bien%', 'el archivo citado debe existir');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'P0001 Falta: Calidad: lote P66-ANA%', 'una solicitud sin decidir no autoriza nada');
select public.calidad_excepcion_decidir(:'x1', true, :'bien');
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'ana'), 'el lote sigue en análisis: la excepción no lo libera');
select pg_temp.verificar(not exists (select 1 from public.exi_para_cargar(:'a1') where lote_id = :'ana'), 'ni pasa a contarse como disponible');
-- Gerencia que pide no se la da a sí misma.
select public.calidad_excepcion_pedir(:'a2', null, :'ret', 'Entrega comprometida hoy') as x2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_decidir(%L, true, %L)', :'x2', :'bien')) like '42501 Quien pide%', 'quien la pide no la otorga');
select pg_temp.verificar((select not puede_decidir and puede_anular from public.calidad_excepciones_lista() where id = :'x2'), 'la lista tampoco se lo ofrece');
select pg_temp.como(:'geb'); select public.calidad_excepcion_decidir(:'x2', true, :'bien');
select pg_temp.como(:'alm');
select public.cargar_lote_producido(:'a2', :'ret', 10) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 5)', :'a3', :'ret')) like '%Calidad no lo liberó%', 'vale para ese viaje: otro camión con el mismo lote no carga');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 5)', :'a2', :'ana')) like '%Calidad no lo liberó%', 'y para ese lote: otro lote en el mismo camión tampoco');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.exi_eventos where lote_id = :'ret' and accion = 'carga_sobre_retenido' and motivo like 'Con la excepción %'), 'la carga queda en el historial del lote con su excepción');

-- Inalterable.
select pg_temp.verificar(pg_temp.error_de(format('delete from public.calidad_excepciones where id = %L', :'x1')) like '%no se borra%', 'no se borra');
select pg_temp.verificar(pg_temp.error_de(format('update public.calidad_excepciones set condiciones = %L where id = %L', 'Otras condiciones', :'x1')) like '%no se modifica%' and pg_temp.error_de(format('update public.calidad_excepciones set vence_en = now() + interval ''3 days'' where id = %L', :'x1')) like '%no se modifica%', 'no se edita, ni siquiera el plazo');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.calidad_excepciones') like '42501%' and pg_temp.error_de('select * from public.salidas_irregulares') like '42501%', 'las tablas no se leen directo');
reset role; savepoint otorgada;

-- Anulada, vencida o con el lote en otra situación: deja de valer.
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_excepcion_anular(%L, %L)', :'x1', 'Ya no hace falta la excepción')) like '42501%', 'Almacén no anula la que Gerencia otorgó');
select pg_temp.como(:'geb'); select public.calidad_excepcion_anular(:'x1', 'El laboratorio pidió esperar');
select pg_temp.como(:'gua');
select pg_temp.verificar((select not puede_salir and faltantes = array['Calidad: lote P66-ANA en análisis'] from public.porteria_camiones(null) where asignacion_id = :'a1'), 'anulada: Portería vuelve a decir que falta');
reset role; rollback to otorgada;
update public.lotes_producidos set estado = 'retenido' where id = :'ana';
select pg_temp.verificar(public.calidad__excepcion(:'a1', null, :'ana') is null, 'si Calidad retiene el lote después, la excepción deja de valer');
update public.lotes_producidos set estado = 'rechazado' where id = :'ana';
select pg_temp.verificar(public.calidad__excepcion(:'a1', null, :'ana') is null, 'y si lo rechaza, también');
rollback to otorgada;
set local session_replication_role = replica; update public.calidad_excepciones set vence_en = now() - interval '1 minute' where id = :'x1'; set local session_replication_role = origin;
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'P0001 Falta: Calidad%', 'vencida: no autoriza la salida');
reset role; rollback to otorgada;

-- Sale «con excepción», y no como liberado.
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1') and (select array_to_string(excepciones, '; ') like '%Calidad, lote P66-ANA (excepción %' from public.porteria_excepciones(array[:'a1']::uuid[])), 'Portería: puede salir, con excepción');
select pg_temp.verificar((select not impide and excepcion ->> 'estado' = 'otorgada' from public.calidad_antes_de_salir(array[:'a1']::uuid[])), 'el lote sigue señalado sin liberar');
select pg_temp.verificar(public.porteria_marcar_salida(:'a1'), 'sale autorizado por la excepción');
reset role;
select pg_temp.verificar((select array_to_string(salida_porteria_excepciones, '; ') like '%Calidad, lote P66-ANA (excepción %' and salida_porteria_datos -> 'calidad' = '["lote P66-ANA en análisis"]' from public.asignaciones where id = :'a1'), 'la salida guarda la excepción y el estado del lote');
select pg_temp.verificar((select usada_en is not null from public.calidad_excepciones where id = :'x1') and (select estado = 'en_analisis' from public.lotes_producidos where id = :'ana') and not exists (select 1 from public.salidas_irregulares where asignacion_id = :'a1'), 'queda usada, el lote no cambia y no hay pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select set_config(''request.jwt.claims'', %L, false), public.calidad_excepcion_anular(%L, %L)', json_build_object('sub', :'ger', 'role', 'authenticated')::text, :'x1', 'Anular después de salir')) like '%ya salió con esta excepción%', 'después de salir no se anula');
rollback to otorgada;

-- Con el control encendido, un viaje ya en ruta y sin marca de puerta tampoco se marca como autorizado.
select public.calidad_excepcion_anular(:'x1', 'Prueba de viaje en ruta') from (select pg_temp.como(:'ger')) z \g /dev/null
select public.aplicar_etapa(:'a1', 'en_ruta', 'sistema', now() - interval '10 minutes', '{}') \g /dev/null
set role authenticated; select pg_temp.como(:'gua');
select pg_temp.verificar((select not puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1') and pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'P0001 Falta: Calidad%', 'en ruta con un lote sin liberar: no hay aprobación ficticia');
reset role; rollback to otorgada;

-- Venta local: con el control apagado sigue igual (nunca carga sin liberar); encendido, solo con excepción para esa nota y ese lote.
select pg_temp.nota('VL-66-01', :'uni', :'ter', :'ploc') as n1 \gset
select id as li1 from public.vl_lineas where nota_id = :'n1' \gset
select jsonb_build_array(jsonb_build_object('linea_id', :'li1', 'lote_id', :'loc', 'sacos', 10)) as carga1 \gset
update public.lotes_producidos set estado = 'en_analisis' where id = :'loc';
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar((select impide and admite_excepcion and causa = 'en análisis' from public.calidad_lotes_por_cargar(null, :'n1')), 'venta local: aviso antes de cargar');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'n1', :'carga1')) like '%no tiene liberación válida%', 'sin excepción no se carga');
select public.calidad_excepcion_pedir(null, :'n1', :'loc', 'Cliente en la puerta desde temprano') as x3 \gset
select pg_temp.como(:'ger'); select public.calidad_excepcion_decidir(:'x3', true, :'bien');
reset role; update public.exi_politica set calidad_obligatoria = false; set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'n1', :'carga1')) like '%no tiene liberación válida%', 'con el control apagado la excepción no abre la venta local: rige lo de siempre');
reset role; update public.exi_politica set calidad_obligatoria = true; set role authenticated; select pg_temp.como(:'alm');
select public.vl_cargar(:'n1', :'carga1');
select pg_temp.como(:'gua');
select pg_temp.verificar((select nota_id = :'n1' and not impide from public.calidad_antes_de_salir('{}', array[:'n1']::uuid[])), 'Portería ve el lote sin liberar y su excepción');
select public.vl_salida(:'n1', '066VLO', 'Retira 66');
reset role;
select pg_temp.verificar((select estado = 'salio' from public.vl_notas where id = :'n1') and (select usada_en is not null from public.calidad_excepciones where id = :'x3') and exists (select 1 from public.exi_eventos where nota_id = :'n1' and accion = 'salida_retenida' and motivo like 'Salió en análisis con la excepción %'), 'sale con excepción y queda dicho en el lote');
rollback to otorgada;

-- La excepción no toma lo reservado para otra venta.
update public.exi_politica set proteger_reservas = true;
insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta) values (:'cli', 'Harina de prueba 66', :'prod', :'dest', 'CPT', 'confirmado', 10, current_date + 30) returning id as ped2 \gset
insert into public.exi_reservas (pedido_id, lote_id, producto_id, presentacion, kg) values (:'ped2', :'ret', :'prod', 'saco_50', 4000);
set role authenticated; select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 20)', :'a2', :'ret')) like '%reservados para otra venta%', 'con la protección encendida, la reserva ajena se respeta');
reset role;
rollback;
