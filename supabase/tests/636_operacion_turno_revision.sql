-- Segunda revisión de la operación de turno: factor y procedencia, HIS-EXT con cuatro estados, paradas sin doble suma,
-- continuidad, recuperación sin señal y corte de inventario. Datos inventados; todo se deshace al final.
-- El corte se puede fijar desde afuera (psql -v corte='2026-12-28 15:00-04') para ensayarlo con un reloj simulado: lo hace 636_corte_simulado.sh.
\if :{?corte}
\else
  select now() - interval '100 minutes' as corte \gset
\endif
\ir apoyo/operacion_turno_base.sql
create function pg_temp.hc(corte timestamptz, m numeric) returns text language sql as $$ select to_char((corte + make_interval(mins => m::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
create function pg_temp.asiento(n int) returns bigint language sql security definer as $$ select count(*) from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.uid = pg_temp.u(n)::uuid $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.soy('administrador') \gset
set role authenticated;
select public.fijar_control_produccion('operacion_turno_v2', true, 'Ensayo en copia aislada') \gset x_

-- ═════ 1. Factor operativo y su procedencia ═════
select pg_temp.soy('planta') \gset
select pg_temp.verificar(public.op_turno_ver(:'t') -> 'factor' @> '{"valor": 0.85, "origen": "configuracion", "fijado": true}', '1 · sin corte ni cierre de lote aprobado, el factor sale de la configuración de la línea');
select pg_temp.verificar(public.op_turno_ver(:'tl') -> 'factor' = 'null', '1 · soya para leche pesa su producción: no lleva factor');
reset role; set session_replication_role = replica;
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, factor_actual, factor_aprobado, aprobado_en, estado) values (:'lin', date_trunc('month', current_date - 30)::date, date_trunc('month', current_date - 30)::date + 14, now() - interval '20 days', 0.80, 0.85, now() - interval '4 days', 'aprobado');
set session_replication_role = origin;
select pg_temp.verificar((select public.op_turno__factor(x) @> '{"valor": 0.85, "origen": "corte_quincenal"}' and public.op_turno__factor(x) ->> 'desde' is not null from public.turnos_planta x where id = :'t'), '1 · con un corte quincenal aprobado, dice cuál y desde cuándo');
update public.lineas_planta set factor_capacidad = 0.70 where id = :'lin';
select pg_temp.verificar((select public.op_turno__factor(x) @> '{"valor": 0.85, "linea": 0.70}' from public.turnos_planta x where id = :'t'), '1 · si la línea cambia de factor, el turno abierto conserva el suyo');
update public.lineas_planta set factor_capacidad = 0.85 where id = :'lin';

-- ═════ 2. HIS-EXT: cuatro estados y saldo aparte ═════
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['W-H1', 'W-D1']) x;
select id as h1 from public.silos where codigo = 'W-H1' \gset
select id as d1 from public.silos where codigo = 'W-D1' \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Partido 633', 'subproducto', 'WP') returning id as his \gset
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 633', 'his_ext', 992, :'h1', :'his');
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'his', 'WH-H1', current_date - 9, 'granel', 'liberado', 'recepcion', 'subproducto', 3000, :'h1'), (:'his', 'WD-D1', current_date - 9, 'granel', 'liberado', 'recepcion', 'subproducto', 4000, :'d1'),
  (:'soya', 'WS-RET', current_date - 12, 'granel', 'retenido', 'recepcion', 'materia_prima', 5000, :'s1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo in ('WH-H1', 'WD-D1', 'WS-RET') and saldo_kg = 0;
update public.lotes_producidos set creado_en = now() - interval '3 days' where codigo in ('WH-H1', 'WD-D1', 'WS-RET');
select pg_temp.verificar(public.op_turno__his_ext(:'t') ->> 'estado' = 'no_aplica', '2 · si la línea no declara HIS-EXT por registro, no se le pide nada');
update public.lineas_planta set his_ext_registro_desde = now() - interval '2 days' where id = :'lin';
select public.op_turno__his_ext(:'t') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'estado' = 'pendiente' and :'h'::jsonb -> 'consumo_kg' = 'null' and (:'h'::jsonb ->> 'saldo_kg')::numeric = 3000, '2 · sin declarar es «pendiente», nunca «0 kg», y el saldo del silo va aparte');
select pg_temp.verificar(not (pg_temp.nivel(:'t', 'his_ext_pendiente') ->> 'ok')::boolean, '2 · pendiente: conserva la protección de aprobación');
savepoint his;
select pg_temp.soy('planta') \gset
select public.his_ext__declarar(:'t', pg_temp.u(101)::uuid, '{"metodo":"pesado","kg":500,"es_total":false}') \gset x_
select public.op_turno__his_ext(:'t') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'estado' = 'pendiente' and (:'h'::jsonb ->> 'parcial')::boolean and (:'h'::jsonb ->> 'consumo_kg')::numeric = 500 and (:'h'::jsonb ->> 'saldo_kg')::numeric = 2500, '2 · una declaración parcial sigue pendiente y muestra lo ya consumido');
select public.his_ext__declarar(:'t', pg_temp.u(102)::uuid, '{"metodo":"pesado","kg":200,"es_total":true}') \gset x_
select public.op_turno__his_ext(:'t') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'estado' = 'confirmado' and (:'h'::jsonb ->> 'consumo_kg')::numeric = 700 and (:'h'::jsonb ->> 'saldo_kg')::numeric = 2300 and (pg_temp.nivel(:'t', 'his_ext_pendiente') ->> 'ok')::boolean, '2 · consumo confirmado: 700 kg del turno y 2.300 kg de saldo, por separado');
rollback to his;
select pg_temp.soy('planta') \gset
select public.his_ext__declarar(:'t', pg_temp.u(103)::uuid, '{"metodo":"no_usado","fundamento":"Big bags contados, sin movimiento"}') \gset x_
select public.op_turno__his_ext(:'t') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'estado' = 'no_utilizado' and :'h'::jsonb ->> 'confirmado_por' = 'planta' and :'h'::jsonb ->> 'nota' like 'Big bags%' and (pg_temp.nivel(:'t', 'his_ext_pendiente') ->> 'ok')::boolean, '2 · «no se utilizó» exige una confirmación con autor y fundamento');
rollback to his;
select pg_temp.soy('planta') \gset
select public.registrar_evento_turno_base(:'t', jsonb_build_object('uid', pg_temp.u(104), 'tipo', 'consumo', 'clase', 'subproducto', 'silo_id', :'h1', 'kg', 300)) \gset x_
select public.op_turno__his_ext(:'t') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'estado' = 'sin_respaldo' and (:'h'::jsonb ->> 'sin_respaldo_kg')::numeric = 300 and not (pg_temp.nivel(:'t', 'his_ext_pendiente') ->> 'ok')::boolean, '2 · un consumo sin método ni fundamento se distingue y también impide la aprobación');
rollback to his;

-- ═════ 3. Paradas: cada minuto en una sola clase ═════
set role authenticated; select pg_temp.soy('planta') \gset
select pg_temp.marcha(:'t', 1, :'eqa', 'inicio', 7) \gset x_
select pg_temp.marcha(:'t', 2, :'eqb', 'inicio', 7) \gset x_
select pg_temp.marcha(:'t', 3, :'eqa', 'parada', 5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'no_planificada')) \gset x_
select pg_temp.marcha(:'t', 4, :'eqb', 'parada', 4.5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa')) \gset x_
select pg_temp.marcha(:'t', 5, :'eqa', 'reanudacion', 4) \gset x_
select pg_temp.marcha(:'t', 6, :'eqb', 'reanudacion', 3) \gset x_
reset role; set session_replication_role = replica;
-- Parada de toda la línea en la bitácora, con una parada de la extrusora A encima: no se cuentan dos veces.
insert into public.eventos_turno (uid, turno_id, tipo, motivo_id, parada_inicio, parada_fin, minutos, parada_tipo, registrado_por) values
  (gen_random_uuid(), :'t', 'parada', :'mot', date_trunc('minute', now() - interval '2 hours'), date_trunc('minute', now() - interval '90 minutes'), 30, 'externa', pg_temp.uid('planta'));
insert into public.eventos_turno (uid, turno_id, tipo, motivo_id, equipo_id, parada_inicio, parada_fin, minutos, parada_tipo, registrado_por) values
  (gen_random_uuid(), :'t', 'parada', :'mot', :'eqa', date_trunc('minute', now() - interval '110 minutes'), date_trunc('minute', now() - interval '90 minutes'), 20, 'externa', pg_temp.uid('planta'));
set session_replication_role = origin;
set role authenticated;
select public.op_turno_desempeno(:'t') as d \gset
select pg_temp.verificar((:'d'::jsonb ->> 'parada_individual_min')::numeric = 90 and (:'d'::jsonb ->> 'parada_simultanea_min')::numeric = 30 and (:'d'::jsonb ->> 'parada_total_min')::numeric = 30, '3 · 90 min de una extrusora, 30 min de las dos a la vez y 30 min de toda la línea');
select pg_temp.verificar(abs((:'d'::jsonb ->> 'observado_min')::numeric - (:'d'::jsonb ->> 'marcha_completa_min')::numeric - 150 - (:'d'::jsonb ->> 'sin_registro_min')::numeric) <= 0.1 and (:'d'::jsonb ->> 'observado_min')::numeric between 420 and 421.1, '3 · las clases suman exactamente el tiempo observado (7 h): nada se cuenta dos veces');
select pg_temp.verificar((:'d'::jsonb ->> 'linea_detenida_min')::numeric = 60 and (:'d'::jsonb ->> 'capacidad_reducida_min')::numeric = 90 and (:'d'::jsonb ->> 'capacidad_reducida_equivalente_min')::numeric = 45, '3 · 60 min sin ninguna extrusora y 90 min a media capacidad, que equivalen a 45 min de línea');
select pg_temp.verificar(:'d'::jsonb -> 'oee' -> 'valor' = 'null' and not (:'d'::jsonb -> 'oee' ->> 'definitivo')::boolean and jsonb_array_length(:'d'::jsonb -> 'oee' -> 'faltan') >= 3, '3 · no presenta OEE: dice qué mediciones faltan');
select pg_temp.marcha(:'tl', 20, :'eql', 'inicio', 7) \gset x_
select pg_temp.marcha(:'tl', 21, :'eql', 'parada', 5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa')) \gset x_
select pg_temp.marcha(:'tl', 22, :'eql', 'reanudacion', 4) \gset x_
select pg_temp.verificar((public.op_turno_desempeno(:'tl') ->> 'parada_total_min')::numeric = 60 and (public.op_turno_desempeno(:'tl') ->> 'parada_individual_min')::numeric = 0, '3 · en leche, con una sola máquina, su parada es la de la línea');

-- ═════ 4. Alimentación: solo del silo y los lotes que corresponden ═════
reset role;
savepoint soya;
select pg_temp.soy('planta') \gset
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (:'t', :'eqa', 5, 'manual'), (:'t', :'eqb', 5, 'manual');
select pg_temp.cerrar(:'t', :'j1') \gset x_
select public.asentar_estimado_turno(:'t') \gset x_
select pg_temp.verificar((select count(*) > 0 and bool_and(l.codigo = 'WS-1') from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id join public.lotes_producidos l on l.id = m.lote_id where e.turno_id = :'t' and e.tipo = 'consumo')
  and (select bool_and(saldo_kg = kg_producidos) from public.lotes_producidos where codigo in ('WH-H1', 'WD-D1', 'WS-RET')), '4 · el consumo automático sale solo de soya liberada del silo de la línea: ni descarte, ni HIS-EXT sin declarar, ni lotes retenidos');
rollback to soya;

-- ═════ 5. Continuidad: ni un minuto ni un kilo dos veces ═════
savepoint continuidad;
set role authenticated; select pg_temp.soy('planta') \gset
select public.op_relevo_entregar(:'t', jsonb_build_object('uid', pg_temp.u(170), 'estado_linea', '{"equipos":"Sin novedad","materiales":"Sin novedad","silos":"Sin novedad","transito":"Sin novedad","calidad":"Sin novedad","mantenimiento":"Sin novedad"}'::jsonb, 'en_marcha', jsonb_build_array(:'eqa', :'eqb'), 'hora_entrega', pg_temp.hh(1)), :'j1', '6331') ->> 'id' as re \gset
reset role; select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.turno(:'lin', :'pl2', :'j1', 0.9, 12, -1) as t2 \gset
set role authenticated;
select public.op_relevo_continuar(:'re', :'t2', :'j1', '6331', 'El jefe entrante avisó que no llega', pg_temp.hh(0.9)) \gset x_
reset role;
create temp table tramos as select 1 as turno, * from public.op_turno__tramos(:'t') where en_marcha union all select 2, * from public.op_turno__tramos(:'t2') where en_marcha;
update tramos set hasta = date_trunc('minute', now()) where hasta is null;
select pg_temp.verificar((select count(*) = 0 from tramos a join tramos b on a.equipo_id = b.equipo_id and a.turno < b.turno and a.desde < b.hasta and b.desde < a.hasta), '5 · ningún minuto de marcha pertenece a los dos turnos');
-- Extrusora A: 7 h menos 1 h parada; B: 7 h menos 1,5 h parada. A 1.000 kg/h con factor 0,85.
select pg_temp.verificar((select round(sum(extract(epoch from hasta - desde)) / 3600 * 1000 * 0.85) = 9775 from tramos) and (select sum(extract(epoch from hasta - desde)) / 3600 = 11.5 from tramos), '5 · los dos turnos suman 11,5 h de extrusora y 9.775 kg estimados: lo mismo que un solo reloj');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 171, %L, ''parada'', 1.5, %L)', :'t2', :'eqa', jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa'))) <> '', '5 · el turno nuevo no puede anotar marcha dentro del anterior');
reset role;
rollback to continuidad;

-- ═════ 6. Recuperación del turno sin señal ═════
select '00000000-0000-4000-8000-0000000000d1' as tab1 \gset
select '00000000-0000-4000-8000-0000000000d2' as tab2 \gset
set role authenticated; select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_recuperacion(%L, %L)', :'t', :'tab1')) like 'Solo quien registra%', '6 · quien no registra en el turno no recibe permiso de recuperación');
select pg_temp.soy('planta') \gset
select public.op_turno_recuperacion(:'t', :'tab1') as rec \gset
select pg_temp.verificar((:'rec'::jsonb ->> 'activo')::boolean and (:'rec'::jsonb ->> 'vence')::timestamptz <= now() + interval '4 hours 1 minute' and not (:'rec'::jsonb::text ~* 'pin|saldo'), '6 · el permiso vence dos horas después del turno y no lleva PIN ni saldos');
select pg_temp.marcha(:'t', 60, :'eqa', 'fin', 0.3, jsonb_build_object('dispositivo', :'tab1', 'recuperado', 'true', 'anotado_en', now() + interval '1 second')) \gset x_
reset role;
select pg_temp.verificar((select recuperado and dispositivo = :'tab1' and recibido_por = pg_temp.uid('planta') from public.turno_origen_registros where uid = pg_temp.u(60)::uuid), '6 · lo anotado tras el reinicio entra con su equipo, su cuenta y la marca de recuperado');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 61, %L, ''fin'', 0.3, %L)', :'t', :'eqb', jsonb_build_object('dispositivo', :'tab2', 'recuperado', 'true', 'anotado_en', now()))) like '%fuera del permiso%', '6 · otro equipo sin permiso se rechaza y queda para revisar');
select pg_temp.soy('planta2') \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 61, %L, ''fin'', 0.3, %L)', :'t', :'eqb', jsonb_build_object('dispositivo', :'tab1', 'recuperado', 'true', 'anotado_en', now()))) like '%fuera del permiso%', '6 · el permiso no sirve a otra cuenta en el mismo equipo');
reset role; update public.turno_recuperaciones set autorizado_en = now() - interval '9 hours', vence_en = now() - interval '1 hour';
set role authenticated; select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 61, %L, ''fin'', 0.3, %L)', :'t', :'eqb', jsonb_build_object('dispositivo', :'tab1', 'recuperado', 'true', 'anotado_en', now()))) like '%fuera del permiso%', '6 · con el permiso vencido no entra');
select pg_temp.verificar(pg_temp.marcha(:'t', 61, :'eqb', 'fin', 0.3, jsonb_build_object('dispositivo', :'tab1', 'anotado_en', now())) ->> 'estado' = 'ok', '6 · en línea y con sesión, el mismo registro sigue el camino normal');

-- ═════ 7. Corte del inventario físico ═════
\echo '   corte ensayado:' :corte
select pg_temp.soy('produccion') \gset
select public.conteo_corte_abrir(:'corte', 'Conteo general ficticio') as co \gset
select pg_temp.soy('planta') \gset
select pg_temp.foto() as f0 \gset
select public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(80), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 60, 'hora_real', pg_temp.hc(:'corte', -20), 'anotado_en', :'corte'::timestamptz - interval '18 minutes', 'dispositivo', :'tab1'), '{"metodo":"sacos","unidades":2,"peso_unidad_kg":30}') as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'retenido')::boolean and pg_temp.foto() = :'f0', '7 · un consumo de 20 min antes del corte que llega después se recibe y no mueve existencias');
select public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(80), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 60, 'hora_real', pg_temp.hc(:'corte', -20), 'anotado_en', :'corte'::timestamptz - interval '18 minutes', 'dispositivo', :'tab1'), '{"metodo":"sacos","unidades":2,"peso_unidad_kg":30}') as r \gset
select public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(81), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 90, 'hora_real', pg_temp.hc(:'corte', -40), 'anotado_en', :'corte'::timestamptz - interval '38 minutes', 'dispositivo', :'tab1'), '{"metodo":"pesado"}') \gset x_
reset role;
select pg_temp.verificar(:'r'::jsonb ->> 'estado' = 'repetido' and (select count(*) = 2 from public.turno_por_regularizar), '7 · el reenvío no lo duplica');
select pg_temp.verificar((select ocurrido_en = date_trunc('minute', :'corte'::timestamptz) - interval '20 minutes' and anotado_en = :'corte'::timestamptz - interval '18 minutes' and registrado_en > :'corte'::timestamptz and registrado_por = pg_temp.uid('planta') and dispositivo = :'tab1' and conteo_id = :'co' from public.turno_por_regularizar where uid = pg_temp.u(80)::uuid), '7 · conserva hora real, hora en que se anotó, hora de recepción, cuenta, equipo y conteo');
set role authenticated;
select pg_temp.verificar(public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(82), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 25, 'hora_real', pg_temp.hc(:'corte', 10), 'dispositivo', :'tab1'), '{"metodo":"pesado"}') ->> 'retenido' is null and pg_temp.asiento(82) = 1, '7 · un consumo posterior al corte sigue su camino normal, una sola vez');
select pg_temp.verificar((public.op_turno_ver(:'t') ->> 'conteo_abierto')::boolean and (public.op_turno_mezcla(:'t') -> 'his_ext' ->> 'saldo_oculto')::boolean and public.op_turno_mezcla(:'t') -> 'his_ext' -> 'saldo_kg' = 'null' and public.op_turno_movimientos(:'t') ->> 'visible' = 'false', '7 · conteo ciego: la planta no recibe saldos');
select pg_temp.verificar(not (pg_temp.nivel(:'t', 'corte_por_regularizar') ->> 'ok')::boolean and pg_temp.nivel(:'t', 'corte_por_regularizar') ->> 'nivel' = 'C', '7 · mientras no se regularice, el turno no está listo para aprobarse');
select pg_temp.verificar(pg_temp.error_de('select public.op_corte_tardios()') like 'La regularización la consultan%', '7 · la planta no consulta la lista de regularización');
select pg_temp.soy('produccion') \gset
select public.op_corte_tardios() as ta \gset
select pg_temp.verificar((:'ta'::jsonb ->> 'conteo_abierto')::boolean and (select count(*) = 2 and bool_and(x -> 'kg' = 'null' and x ->> 'dispositivo' = :'tab1' and x ->> 'por' = 'planta' and not (x ->> 'puede')::boolean) from jsonb_array_elements(:'ta'::jsonb -> 'filas') x where x ->> 'clase' = 'retenido'), '7 · con el conteo abierto se ven los registros tardíos sin kilos y sin poder decidir');
reset role;
select id as r80 from public.turno_por_regularizar where uid = pg_temp.u(80)::uuid \gset
select id as r81 from public.turno_por_regularizar where uid = pg_temp.u(81)::uuid \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_corte_regularizar(%L, ''aplicar'', ''Comparado con la hoja de conteo'')', :'r80')) like '%sigue abierto%', '7 · no se regulariza con el conteo abierto');
reset role; update public.conteos_corte set estado = 'cerrado', cerrado_en = now() where id = :'co';
select pg_temp.foto() as f1 \gset
set role authenticated;
select md5(public.conteo_corte_ver(:'co')::text) as cv \gset
select pg_temp.soy('planta') \gset
select pg_temp.verificar((public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(83), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 15, 'hora_real', pg_temp.hc(:'corte', -5), 'dispositivo', :'tab1'), '{"metodo":"pesado"}') ->> 'retenido')::boolean and pg_temp.foto() = :'f1', '7 · con el conteo ya cerrado, lo anterior al corte también espera');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_corte_regularizar(%L, ''aplicar'', ''Comparado con la hoja de conteo'')', :'r80')) like 'La regularización la deciden%', '7 · la planta no decide sobre lo que ella envió');
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(md5(public.conteo_corte_ver(:'co')::text) = :'cv', '7 · el conteo conciliado queda idéntico');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_corte_regularizar(%L, ''aplicar'', ''corto'')', :'r80')) like 'Escriba cómo se comparó%', '7 · la decisión lleva su fundamento');
select public.op_corte_regularizar(:'r81', 'incluido', 'Los sacos ya no estaban al contar: figura en la hoja') \gset x_
select pg_temp.verificar(pg_temp.foto() = :'f1' and pg_temp.asiento(81) = 0, '7 · «ya estaba en lo contado» no mueve existencias');
select public.op_corte_regularizar(:'r80', 'aplicar', 'No figura en la hoja de conteo: sale de existencias') \gset x_
select pg_temp.verificar(pg_temp.asiento(80) = 1 and pg_temp.error_de(format('select public.op_corte_regularizar(%L, ''aplicar'', ''Segundo intento por error'')', :'r80')) like '%ya fue regularizado%', '7 · «aplicar» sale una sola vez de existencias');
reset role;
select pg_temp.verificar((select e.ocurrido_en = r.ocurrido_en and e.registrado_en >= :'corte'::timestamptz and r.decidido_por = pg_temp.uid('produccion') and r.registrado_por = pg_temp.uid('planta') and r.motivo like 'No figura%' from public.turno_por_regularizar r join public.eventos_turno e on e.id = r.evento_id where r.id = :'r80'), '7 · el asiento conserva la hora real y queda quién lo envió, quién decidió y por qué');
select pg_temp.verificar((select sum(m.kg) = -60 from public.movimientos_lote m join public.eventos_turno e on e.id = m.evento_turno_id where e.uid = pg_temp.u(80)::uuid), '7 · 60 kg anotados, 60 kg movidos');
-- Con la operación de turno apagada rige lo publicado: entra a libros y el conteo lo lista como tardío.
update public.controles_produccion set activo = false where clave = 'operacion_turno_v2';
set role authenticated; select pg_temp.soy('planta') \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', pg_temp.u(84), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 12, 'hora_real', pg_temp.hc(:'corte', -5))) \gset x_
reset role;
select pg_temp.verificar(pg_temp.asiento(84) = 1 and (select count(*) = 1 and min(p.clase) = 'tardio' from public.conteo_corte__posteriores(:'corte') p join public.movimientos_lote m on m.id = p.id join public.eventos_turno e on e.id = m.evento_turno_id where e.uid = pg_temp.u(84)::uuid), '7 · apagado, rige lo ya publicado: entra a libros y el conteo lo lista como tardío');
update public.controles_produccion set activo = true where clave = 'operacion_turno_v2';

-- ═════ 8. Permisos ═════
set role authenticated; select pg_temp.soy('comercial') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_desempeno(%L)', :'t')) like 'Sin permiso%' and pg_temp.error_de('select public.op_corte_tardios()') <> '' and pg_temp.error_de(format('select public.op_corte_retener(%L, ''{}'')', :'t')) <> '' and pg_temp.error_de(format('select public.op_corte_regularizar(%L, ''aplicar'', ''Intento sin permiso'')', :'r80')) like 'La regularización%', '8 · comercial no lee ni decide nada');
reset role;
select pg_temp.verificar((select bool_and(not has_table_privilege('authenticated', x, 'select,insert,update,delete') and not has_table_privilege('anon', x, 'select')) from unnest(array['public.turno_por_regularizar', 'public.turno_origen_registros', 'public.turno_recuperaciones']) x), '8 · las tablas nuevas no se leen ni se escriben por fuera');
select pg_temp.verificar((select count(*) = 0 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname ~ '^op_(turno|corte)' and has_function_privilege('anon', p.oid, 'execute')) and (select count(*) = 0 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname ~ '^op_(turno|corte)__' and has_function_privilege('authenticated', p.oid, 'execute')), '8 · sin sesión no se ejecuta nada y las funciones internas quedan cerradas');
rollback;
\echo ok - 636 operación de turno, segunda revisión
