-- Operación de turno (etapa 02): marcha, en proceso, controles, lista, evidencia, relevo, continuidad y tres niveles.
-- Dos líneas y datos inventados. Todo se deshace al final.
\ir apoyo/operacion_turno_base.sql

-- ═════ 1. Apagado: nada cambia ═════
select pg_temp.soy('planta') \gset
set role authenticated;
select pg_temp.verificar(public.op_turno_ver(:'t') = '{"activo": false}' and public.op_turno_controles(:'t') = '{"activo": false}' and public.op_turno_mezcla(:'t') = '{"activo": false}', '1 · apagado, la pantalla sigue como antes');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 1, %L, ''inicio'', 7)', :'t', :'eqa')) like '%no está habilitada%', '1 · apagado, no se registra nada');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_control_produccion(''operacion_turno_v2'', true, ''prueba'')') like '%administrador%', '1 · la cuenta de planta no enciende el control');
select pg_temp.soy('administrador') \gset
select public.fijar_control_produccion('operacion_turno_v2', true, 'Ensayo en copia aislada') \gset x_

-- ═════ 2. Permisos ═════
select pg_temp.soy('comercial') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_ver(%L)', :'t')) like 'Sin permiso%' and pg_temp.error_de(format('select public.op_turno_controles(%L)', :'t')) like 'Sin permiso%' and pg_temp.error_de('select public.op_lineas_ahora()') like 'Sin permiso%', '2 · comercial no ve la operación');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.turno_marcha') like '%permission denied%' and pg_temp.error_de(format('select public.op_turno__controles(%L)', :'t')) like '%permission denied%', '2 · las tablas y las funciones internas no se leen directo');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar((public.op_turno_ver(:'t') ->> 'puede')::boolean = false and pg_temp.error_de(format('select pg_temp.marcha(%L, 1, %L, ''inicio'', 7)', :'t', :'eqa')) like 'Solo la cuenta%', '2 · gerencia ve pero no registra');
reset role; set role anon;
select pg_temp.verificar((select has_function_privilege('anon', p.oid, 'execute') is false from pg_proc p where proname = 'op_turno_ver'), '2 · sin sesión no se ejecuta nada');
reset role; set role authenticated;

-- ═════ 3. Marcha de dos extrusoras (harina) ═════
select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.marcha(:'t', 1, :'eqa', 'inicio', 7) ->> 'estado' = 'ok' and pg_temp.marcha(:'t', 1, :'eqa', 'inicio', 7) ->> 'estado' = 'repetido', '3 · el mismo registro dos veces se guarda una vez');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 2, %L, ''inicio'', 6)', :'t', :'eqa')) like '%ya estaba en marcha%', '3 · no arranca dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 2, %L, ''parada'', 5)', :'t', :'eqa')) = 'Elija la causa de la parada.', '3 · la parada lleva causa y tipo');
select pg_temp.marcha(:'t', 2, :'eqa', 'parada', 5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'no_planificada')) \gset x_
select pg_temp.marcha(:'t', 3, :'eqb', 'inicio', 6.5) \gset x_
select pg_temp.marcha(:'t', 4, :'eqb', 'parada', 4.5, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa')) \gset x_
select pg_temp.marcha(:'t', 5, :'eqa', 'reanudacion', 4) \gset x_
select pg_temp.verificar(jsonb_array_length(public.op_turno_ver(:'t') -> 'marcha') = 5, '3 · las dos máquinas estuvieron paradas a la vez y cada una conserva su tramo');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 6, %L, ''reanudacion'', 7.5)', :'t', :'eqb')) like '%no tiene un inicio%', '3 · una hora que rompe la secuencia se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 6, %L, ''reanudacion'', 11)', :'t', :'eqb')) like '%anterior al inicio%', '3 · no se anota antes del turno');
select pg_temp.marcha(:'t', 6, :'eqa', 'inicio', 7.5, jsonb_build_object('corrige_uid', pg_temp.u(1), 'justificacion', 'Se escribió mal la hora')) \gset x_
select pg_temp.verificar((select count(*) filter (where x ->> 'anulado_en' is not null) = 1 and count(*) filter (where x ->> 'antes_en' is not null) = 1 from jsonb_array_elements(public.op_turno_ver(:'t') -> 'marcha') x), '3 · la corrección conserva el valor anterior y su motivo');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 7, %L, ''reanudacion'', 3, %L)', :'t', :'eqb', jsonb_build_object('usuario', pg_temp.uid('planta2')))) like '%otra cuenta%', '3 · otra cuenta no envía lo que anotó esta tableta');
select pg_temp.marcha(:'t', 7, :'eqb', 'reanudacion', 3) \gset x_

-- ═════ 4. Soya para leche: la misma marcha, otra máquina ═════
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 20, %L, ''inicio'', 7)', :'tl', :'eqa')) = 'Elija una máquina de esta línea.', '4 · leche no usa las extrusoras');
select pg_temp.marcha(:'tl', 20, :'eql', 'inicio', 7) \gset x_
select pg_temp.marcha(:'tl', 21, :'eql', 'fin', 1) \gset x_
select pg_temp.verificar(jsonb_array_length(public.op_turno_ver(:'tl') -> 'marcha') = 2 and public.op_turno_mezcla(:'tl') = '{"activo": false}', '4 · leche anota su marcha y no tiene mezcla');

-- ═════ 5. En proceso ═════
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_registrar(%L, %L)', :'t', jsonb_build_object('uid', pg_temp.u(30), 'tipo', 'op_proceso', 'etapa_id', :'et1', 'momento', 'apertura', 'metodo', 'estimado', 'kg', 300))) like '%en qué se basa%', '5 · una estimación lleva fundamento');
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(30), 'tipo', 'op_proceso', 'etapa_id', :'et1', 'momento', 'apertura', 'metodo', 'estimado', 'kg', 300, 'nota', 'Nivel de la tolva')) \gset x_
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(31), 'tipo', 'op_proceso', 'etapa_id', :'et2', 'momento', 'apertura', 'metodo', 'sin_medir')) \gset x_
reset role;
select pg_temp.verificar((select count(*) = 0 from public.en_proceso_turno where turno_id = :'t'), '5 · con una etapa sin medir no se completa el balance con ceros');
set role authenticated;
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(32), 'tipo', 'op_proceso', 'etapa_id', :'et2', 'momento', 'apertura', 'metodo', 'vacio', 'nota', 'Revisado a la vista')) \gset x_
reset role;
select pg_temp.verificar((select sum(kg) = 300 and count(*) = 2 from public.en_proceso_turno where turno_id = :'t'), '5 · con todas las etapas, el balance recibe 300 kg y un vacío confirmado');
set role authenticated;

-- ═════ 6. Catálogo de controles: sin rangos inventados ═════
select pg_temp.verificar((select count(*) = 0 from jsonb_array_elements(public.op_controles_lista()) c where c ->> 'linea' like '%633'), '6 · el catálogo nace vacío');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_control_guardar(%L)', jsonb_build_object('linea_id', :'lin', 'nombre', 'Temperatura', 'unidad', '°C', 'instrumento', 'Termómetro', 'procedimiento', 'Ficticio 1'))) like '%configuran producción%', '6 · la tableta no configura rangos');
select pg_temp.soy('produccion') \gset
select public.op_control_guardar(jsonb_build_object('linea_id', :'lin', 'equipo_id', :'eqa', 'nombre', 'Temperatura', 'unidad', '°C', 'instrumento', 'Termómetro ficticio', 'procedimiento', 'Documento ficticio', 'frecuencia_min', 60, 'minimo', 10, 'maximo', 20)) ->> 'id' as c1 \gset
select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_registrar(%L, %L)', :'t', jsonb_build_object('uid', pg_temp.u(40), 'tipo', 'op_control', 'control_id', :'c1', 'valor', 25))) like '%fuera del rango%', '6 · fuera de rango pide la acción tomada');
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(40), 'tipo', 'op_control', 'control_id', :'c1', 'valor', 25, 'nota', 'Se bajó la alimentación')) \gset x_
select pg_temp.soy('produccion') \gset
select public.op_control_guardar(jsonb_build_object('reemplaza_id', :'c1', 'linea_id', :'lin', 'equipo_id', :'eqa', 'nombre', 'Temperatura', 'unidad', '°C', 'instrumento', 'Termómetro ficticio', 'procedimiento', 'Documento ficticio 2', 'minimo', 10, 'maximo', 30)) \gset x_
select pg_temp.soy('planta') \gset
select pg_temp.verificar((select (x ->> 'fuera')::boolean and (x ->> 'maximo')::numeric = 20 from jsonb_array_elements(public.op_turno_ver(:'t') -> 'lecturas') x), '6 · cambiar el rango no reescribe la lectura anterior');

-- ═════ 7. Mezcla común: un consumo por incorporación ═════
select pg_temp.foto() as f1 \gset
select pg_temp.verificar(:'f0' = :'f1', '7 · marcha, en proceso y controles no movieron existencias');
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', pg_temp.u(50), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 250, 'consumo', jsonb_build_object('metodo', 'sacos', 'unidades', 5, 'peso_unidad_kg', 50))) \gset x_
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', pg_temp.u(50), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 250)) \gset x_
select public.op_turno_mezcla(:'t') as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'incorporado_kg')::numeric = 250 and jsonb_array_length(:'m'::jsonb -> 'registros') = 1 and :'m'::jsonb -> 'registros' -> 0 ->> 'ingrediente' = 'Sésamo 633' and :'m'::jsonb -> 'registros' -> 0 -> 'lotes' = '["WE-1"]' and :'m'::jsonb -> 'registros' -> 0 ->> 'ubicacion' = 'W-G1', '7 · el reenvío no duplica: 250 kg de un lote y una ubicación');
select pg_temp.verificar(not (:'m'::jsonb ->> 'suficiente')::boolean and :'m'::jsonb -> 'proporciones' -> 0 -> 'pct' = 'null' and :'m'::jsonb -> 'formula' = 'null', '7 · sin horas declaradas ni fórmula vigente, no inventa proporciones');
select pg_temp.verificar(public.op_turno_movimientos(:'t') = '{"motivo": "permiso", "visible": false}', '7 · la tableta no ve saldos');
select pg_temp.soy('produccion') \gset
select pg_temp.verificar((select (x ->> 'registrado_kg')::numeric = 250 and (x ->> 'diferencia_kg')::numeric = 0 and (x ->> 'registros')::int = 1 from jsonb_array_elements(public.op_turno_movimientos(:'t') -> 'conciliacion') x where x ->> 'clase' = 'aditivo'), '7 · conciliación: 250 kg registrados y 250 kg movidos');
reset role;
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (:'t', :'eqa', 5, 'manual'), (:'t', :'eqb', 5, 'manual');
insert into public.formulaciones (linea_id, producto_id, codigo, nombre) values (:'lin', :'prod', 'FW-633', 'Fórmula 633') returning id as fo \gset
insert into public.formulacion_versiones (formulacion_id, version, cantidad_objetivo_kg, tolerancia_pts, estado, vigente_desde) values (:'fo', 1, 1000, 1, 'borrador', current_date - 5) returning id as ve \gset
insert into public.formulacion_ingredientes (version_id, producto_id, pct, estimado) values (:'ve', :'soya', 90, true), (:'ve', :'ses', 10, false);
update public.formulacion_versiones set estado = 'aprobada', decidido_en = now(), decidido_por = pg_temp.uid('gerencia') where id = :'ve';
set role authenticated;
select pg_temp.soy('planta') \gset
select public.op_turno_mezcla(:'t') as m \gset
select pg_temp.verificar((:'m'::jsonb ->> 'suficiente')::boolean and :'m'::jsonb -> 'formula' ->> 'codigo' = 'FW-633' and (:'m'::jsonb -> 'proporciones' -> 0 ->> 'fuera')::boolean and (:'m'::jsonb -> 'proporciones' -> 0 ->> 'pct')::numeric = round(250 / (:'m'::jsonb ->> 'mezcla_kg')::numeric * 100, 1), '7 · con horas y fórmula vigente muestra la proporción y la desviación');

-- El consumo y su método entran juntos o no entra ninguno; el mismo envío no descuenta dos veces.
savepoint ingrediente;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_ingrediente_registrar(%L, %L, %L)', :'t', jsonb_build_object('uid', pg_temp.u(55), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 100), '{"metodo":"sacos","unidades":3,"peso_unidad_kg":25}')) like '%revise la cuenta%'
  and jsonb_array_length(public.op_turno_mezcla(:'t') -> 'registros') = 1, '7 · si el método no cuadra tampoco queda el consumo');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_ingrediente_registrar(%L, %L, %L)', :'t', jsonb_build_object('uid', pg_temp.u(55), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 100, 'usuario', pg_temp.uid('planta2')), '{"metodo":"pesado"}')) like '%otra cuenta%', '7 · otra cuenta no envía el ingrediente');
select public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(55), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 100, 'usuario', pg_temp.uid('planta')), '{"metodo":"sacos","unidades":4,"peso_unidad_kg":25}') \gset x_
select pg_temp.verificar(public.op_ingrediente_registrar(:'t', jsonb_build_object('uid', pg_temp.u(55), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 100), '{"metodo":"sacos","unidades":4,"peso_unidad_kg":25}') ->> 'estado' = 'repetido'
  and (select count(*) = 2 and bool_or(x ->> 'metodo' = 'sacos') from jsonb_array_elements(public.op_turno_mezcla(:'t') -> 'registros') x), '7 · el ingrediente se guarda una vez, con su método');
rollback to savepoint ingrediente;

-- ═════ 8. Lista de apertura y evidencia ═════
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(60), 'tipo', 'op_lista', 'puntos', '{"limpieza":{"estado":"conforme"},"seguridad":{"estado":"conforme"},"epp":{"estado":"observado","nota":"Faltan guantes"},"equipos":{"estado":"conforme"},"insumos":{"estado":"conforme"}}'::jsonb)) \gset x_
select public.op_evidencia_reservar(:'t', jsonb_build_object('uid', pg_temp.u(61), 'asunto', 'incidencia', 'tipo_archivo', 'image/jpeg', 'bytes', 1000, 'referencia_uid', pg_temp.u(2))) ->> 'ruta' as ruta \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_evidencia_confirmar(%L)', pg_temp.u(61))) like '%todavía no llegó%', '8 · una foto no se da por guardada antes de llegar');
insert into storage.objects (bucket_id, name) values ('erp', :'ruta');
select pg_temp.verificar(public.op_evidencia_confirmar(pg_temp.u(61)::uuid) ->> 'estado' = 'confirmada', '8 · llega el archivo y recién se confirma');
select pg_temp.verificar(pg_temp.error_de(format('insert into storage.objects (bucket_id, name) values (''erp'', %L)', 'evidencias-turno/otro/x.jpg')) like '%row-level security%', '8 · no se sube un archivo sin reservar');

-- ═════ 9. Relevo con dos personas ═════
create temp table linea_ok as select '{"equipos":"Sin novedad","materiales":"Sin novedad","silos":"Sin novedad","transito":"Sin novedad","calidad":"Sin novedad","mantenimiento":"Sin novedad"}'::jsonb as j;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_entregar(%L, %L, %L, ''6331'')', :'t', (select jsonb_build_object('uid', pg_temp.u(70), 'estado_linea', j) from linea_ok), :'j1')) like '%figura en marcha%', '9 · no se entrega sin decir que la extrusora sigue en marcha');
select pg_temp.verificar(public.op_relevo_entregar(:'t', (select jsonb_build_object('uid', pg_temp.u(70), 'estado_linea', j, 'en_marcha', jsonb_build_array(:'eqa', :'eqb')) from linea_ok), :'j1', '0000') ->> 'estado' <> 'ok', '9 · con el PIN equivocado no se entrega');
select public.op_relevo_entregar(:'t', (select jsonb_build_object('uid', pg_temp.u(70), 'estado_linea', j, 'en_marcha', jsonb_build_array(:'eqa', :'eqb'), 'hora_entrega', pg_temp.hh(1)) from linea_ok), :'j1', '6331') ->> 'id' as re \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_recibir(%L, %L, ''6331'', true, null)', :'re', :'j1')) like '%Continuidad del mismo responsable%', '9 · el mismo jefe no firma como segunda persona');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.turno_relevos set recibio_id = entrego_id, recibido_en = now(), conforme = true where id = %L', :'re')) like '%check constraint%', '9 · la base lo impide aunque falle la pantalla');

-- ═════ 10. Continuidad del mismo responsable ═════
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.turno(:'lin', :'pl2', :'j1', 0.9, 12, -1) as t2 \gset
set role authenticated;
select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_continuar(%L, %L, %L, ''6331'', ''corto'', %L)', :'re', :'t2', :'j1', pg_temp.hh(0.9))) like '%por qué continúa%', '10 · la continuidad lleva motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_continuar(%L, %L, %L, ''6331'', ''El jefe entrante avisó que no llega'', '''')', :'re', :'t2', :'j1')) like '%hora real%', '10 · y hora real');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_continuar(%L, %L, %L, ''6332'', ''El jefe entrante avisó que no llega'', %L)', :'re', :'t2', :'j2', pg_temp.hh(0.9))) like '%mismo jefe que entregó%', '10 · otro jefe usa la recepción normal');
select pg_temp.verificar((public.op_relevo_continuar(:'re', :'t2', :'j1', '6331', 'El jefe entrante avisó que no llega', pg_temp.hh(0.9)) ->> 'maquinas')::int = 2, '10 · se registra y las dos extrusoras siguen');
select pg_temp.verificar((public.op_relevo_continuar(:'re', :'t2', :'j1', '6331', 'El jefe entrante avisó que no llega', pg_temp.hh(0.9)) ->> 'repetido')::boolean, '10 · el reenvío no la repite');
select public.op_turno_ver(:'t2') as v2 \gset
select pg_temp.verificar((select bool_and(x ->> 'accion' = 'continua') and count(*) = 2 from jsonb_array_elements(:'v2'::jsonb -> 'marcha') x), '10 · sin parada ficticia: solo dos continuaciones');
reset role;
select pg_temp.verificar((select count(*) = 2 from public.turno_marcha a join public.turno_marcha b on b.equipo_id = a.equipo_id and b.ocurrido_en = a.ocurrido_en where a.turno_id = :'t' and a.accion = 'entrega' and b.turno_id = :'t2' and b.accion = 'continua'), '10 · los turnos se dividen en el mismo minuto, sin hueco ni doble conteo');
select pg_temp.verificar((select recibio_id is null and continua_turno_id = :'t2' from public.turno_relevos where id = :'re'), '10 · queda como continuidad, nunca como segunda firma');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_ratificar(%L, true, null)', :'re')) like '%ratifica producción%', '10 · la tableta no ratifica');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(pg_temp.nivel(:'t', 'relevo') ->> 'texto' like '%sin ratificar' and public.op_relevo_ratificar(:'re', true, 'Verificado con el jefe') ->> 'estado' = 'ok', '10 · gerencia la ratifica después');
select pg_temp.verificar(public.op_turno_ver(:'t2') -> 'relevo_anterior' -> 'continuidad' ->> 'ratifico' = 'gerencia' and (pg_temp.nivel(:'t', 'relevo') ->> 'ok')::boolean, '10 · queda quién ratificó');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_ratificar(%L, true, null)', :'re')) like '%ya fue revisada%', '10 · una sola ratificación');

-- ═════ 11. Procedencia del producto en proceso ═════
select pg_temp.soy('planta') \gset
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(33), 'tipo', 'op_proceso', 'etapa_id', :'et1', 'momento', 'cierre', 'metodo', 'medido', 'kg', 420)) \gset x_
select x -> 'heredado' as h from jsonb_array_elements(public.op_turno_ver(:'t2') -> 'etapas') x where x ->> 'id' = :'et1' \gset
select pg_temp.verificar((:'h'::jsonb ->> 'kg')::numeric = 420 and :'h'::jsonb ->> 'metodo' = 'medido' and :'h'::jsonb ->> 'turno_id' = :'t' and :'h'::jsonb ->> 'jefe' = 'Jefe Uno 633' and :'h'::jsonb ->> 'turno' like 'Mañana 633%', '11 · el siguiente ve 420 kg medidos, de qué turno y de qué jefe');
select pg_temp.verificar((select x -> 'declarado' = '{}' from jsonb_array_elements(public.op_turno_ver(:'t2') -> 'etapas') x where x ->> 'id' = :'et1'), '11 · es una referencia: no se declara solo');

-- ═════ 12. Tres niveles ═════
select public.op_turno_controles(:'t') as k \gset
select pg_temp.verificar(not (:'k'::jsonb ->> 'impide_cierre')::boolean and not (:'k'::jsonb ->> 'impide_aprobacion')::boolean, '12 · los impedimentos nacen apagados: solo se ven');
select pg_temp.verificar((pg_temp.nivel(:'t', 'silo_sin_confirmar') ->> 'ok')::boolean = false and pg_temp.nivel(:'t', 'silo_sin_confirmar') ->> 'nivel' = 'C', '12 · dos silos posibles y ninguno confirmado');
select pg_temp.verificar((pg_temp.nivel(:'t', 'en_proceso') ->> 'ok')::boolean = false and pg_temp.nivel(:'t', 'en_proceso') ->> 'texto' like '%Extrusado (sin declarar al entregar)%', '12 · balance incompleto con la etapa que falta');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_justificar(%L, ''silo_sin_confirmar'', ''No se sabe de qué silo salió'')', :'t')) like '%hay que corregirlo%', '12 · un silo sin confirmar no se justifica');
select public.op_turno_justificar(:'t', 'en_proceso', 'No hubo balanza disponible para medir la etapa') \gset x_
select pg_temp.verificar((pg_temp.nivel(:'t', 'en_proceso') ->> 'ok')::boolean and pg_temp.nivel(:'t', 'en_proceso') -> 'justificacion' ->> 'por' = 'planta', '12 · un balance incompleto se justifica por escrito, con autor');
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(34), 'tipo', 'op_proceso', 'etapa_id', :'et2', 'momento', 'cierre', 'metodo', 'sin_medir')) \gset x_
select pg_temp.verificar(not (pg_temp.nivel(:'t', 'en_proceso') ->> 'ok')::boolean, '12 · si el dato cambia, la justificación anterior ya no vale');
select pg_temp.soy('administrador') \gset
select public.fijar_control_produccion('op_impide_aprobacion', true, 'Ensayo en copia aislada') \gset x_
select public.fijar_control_produccion('op_impide_cierre', true, 'Ensayo en copia aislada') \gset x_
reset role;
select pg_temp.verificar(not public.op_turno__rige('op_impide_aprobacion', now() - interval '1 minute'), '12 · no cae sobre turnos abiertos antes de encenderlo');
update public.controles_produccion set actualizado_en = now() - interval '2 days' where clave like 'op_impide%';
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) like 'No se puede aprobar%silo%', '12 · C: no se aprueba con el silo sin confirmar');
insert into public.turno_silos_soya (turno_id, silo_id, desde) values (:'t', :'s1', now() - interval '8 hours');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) like 'No se puede aprobar%Balance incompleto%' and pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) not like '%qué silo%', '12 · C: confirmado el silo, queda solo el balance');
set role authenticated; select pg_temp.soy('planta') \gset
select public.op_turno_justificar(:'t', 'en_proceso', 'No hubo balanza disponible para medir la etapa') \gset x_
reset role;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) like 'No se puede aprobar%W-G1 250%', '12 · C: el consumo sin método ni respaldo impide la aprobación');
select id as ev from public.eventos_turno where uid = pg_temp.u(50)::uuid \gset
set role authenticated;
select public.indicar_metodo_consumo(:'ev', '{"metodo":"sacos","unidades":5,"peso_unidad_kg":50}') \gset x_
reset role;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) like 'No se puede aprobar: Balance en rojo%', '12 · C: una diferencia fuera de tolerancia sin justificar impide la aprobación');
set role authenticated;
select public.op_turno_justificar(:'t', 'diferencia', 'El llenado del silo ficticio no se asentó en este ensayo') \gset x_
reset role;
savepoint aprobacion;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'t')) = '', '12 · C: con todo resuelto se aprueba');
rollback to aprobacion;

-- B: cierre
set role authenticated;
select '00000000-0000-4000-8000-0000000000d1' as d1 \gset
select public.op_turno_cola_informar(:'d1', jsonb_build_object(:'t2', 3)) \gset x_
reset role;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cerrar(%L, %L)', :'t2', :'j1')) like 'No se puede cerrar todavía%3 registros sin enviar%', '12 · B: con registros sin enviar no se cierra');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cerrar(%L, null)', :'t2')) like '%firma no corresponde%', '12 · B: sin una firma válida no se cierra');
set role authenticated;
select pg_temp.marcha(:'t2', 80, :'eqa', 'fin', 0.2) \gset x_
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_cola_descartar(%L, %L, ''La tableta se rompió y no enciende'')', :'t2', :'d1')) like '%autoriza producción%', '12 · B: la tableta no se descarta a sí misma');
select public.op_turno_cola_informar(:'d1', jsonb_build_object(:'t2', 0)) \gset x_
reset role;
insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (:'t2', :'eqa', 9, 'manual');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cerrar(%L, %L)', :'t2', :'j1')) like '%Horas imposibles%', '12 · B: 9 h en un turno de menos de una hora no se cierra');
select pg_temp.verificar((select estado = 'abierto' from public.turnos_planta where id = :'t2') and (select count(*) = 3 from public.turno_marcha where turno_id = :'t2'), '12 · B: el borrador se conserva completo');
update public.horas_efectivas_turno set horas = 0.5 where turno_id = :'t2';
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cerrar(%L, %L)', :'t2', :'j1')) = '', '12 · B: corregido, se cierra');
-- Leche: el nivel C también alcanza al cierre del día.
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'tl')) like '%borrador de mermas%', '12 · leche conserva su control del borrador de subproductos');
update public.turnos_planta set borrador_mermas_en = now() where id = :'tl';
select pg_temp.cerrar(:'tl', :'j1') \gset x_
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.aprobar(%L)', :'tl')) like '%Falta el cierre del día%', '12 · C en leche: sin cierre del día no hay aprobación');

-- ═════ 13. Conteo físico abierto y registros anteriores al corte que llegan después ═════
set role authenticated; select pg_temp.soy('produccion') \gset
select public.conteo_corte_abrir(now() - interval '30 minutes', 'Conteo ficticio 633') as co \gset
select pg_temp.verificar(public.op_turno_movimientos(:'t') ->> 'motivo' = 'conteo', '13 · con un conteo abierto no se ven saldos');
select pg_temp.soy('planta') \gset
reset role; select pg_temp.foto() as f2 \gset
set role authenticated;
select pg_temp.marcha(:'t2', 81, :'eqb', 'parada', 0.8, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa', 'anotado_en', now() - interval '45 minutes')) \gset x_
select pg_temp.verificar(pg_temp.marcha(:'t2', 81, :'eqb', 'parada', 0.8, jsonb_build_object('motivo_id', :'mot', 'parada_tipo', 'externa')) ->> 'estado' = 'repetido' and pg_temp.foto() = :'f2', '13 · un registro anterior al corte que llega después no mueve existencias ni se repite');
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', pg_temp.u(82), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 60, 'hora_real', pg_temp.hh(0.75))) \gset x_
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', pg_temp.u(82), 'tipo', 'consumo', 'clase', 'aditivo', 'silo_id', :'g1', 'kg', 60, 'hora_real', pg_temp.hh(0.75))) \gset x_
reset role;
select pg_temp.verificar((select count(*) = 1 and sum(p.kg) = -60 from public.conteo_corte__posteriores(now() - interval '30 minutes') p join public.movimientos_lote m on m.id = p.id join public.eventos_turno e on e.id = m.evento_turno_id where e.uid = pg_temp.u(82)::uuid), '13 · un consumo anterior al corte recibido después figura una sola vez en la conciliación del conteo');
rollback;
\echo ok - 633 operación de turno
