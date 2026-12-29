-- Cancelar un turno teniendo en cuenta la operación de turno (20280813000300): qué registros lo impiden y qué se guarda.
-- Usa la base inventada de la operación de turno; todo se deshace al final.
\ir apoyo/operacion_turno_base.sql
select pg_temp.soy('administrador') \gset
set role authenticated;
select public.fijar_control_produccion('operacion_turno_v2', true, 'Ensayo en copia aislada') \gset x_
reset role;
create function pg_temp.impide(t uuid) returns text language sql security definer as $$ select public.turno_cancelar_impide(x) from public.turnos_planta x where id = t $$;
create function pg_temp.cancela(t uuid) returns text language plpgsql as $$ begin perform public.cancelar_turno(t, 'Se abrió por error, ensayo'); return 'ok'; exception when others then return sqlerrm; end $$;
create function pg_temp.lista() returns jsonb language sql as $$ select '{"limpieza":{"estado":"conforme"},"seguridad":{"estado":"conforme"},"epp":{"estado":"conforme"},"equipos":{"estado":"conforme"},"insumos":{"estado":"conforme"}}'::jsonb $$;
create function pg_temp.seis() returns jsonb language sql as $$ select '{"equipos":"Sin novedad","materiales":"Sin novedad","silos":"Sin novedad","transito":"Sin novedad","calidad":"Sin novedad","mantenimiento":"Sin novedad"}'::jsonb $$;
grant execute on all functions in schema pg_temp to authenticated;
insert into public.controles_tecnicos (linea_id, nombre, unidad, instrumento, procedimiento) values (:'lin', 'Temperatura 642', '°C', 'Termómetro', 'Leer en la salida') returning id as c1 \gset

-- ═════ 1. Marcha y controles impiden cancelar; anulados, dejan de impedirlo ═════
select pg_temp.verificar(pg_temp.impide(:'t') is null, '1 · el turno sin registros se puede cancelar');
select pg_temp.soy('planta') \gset
set role authenticated;
select pg_temp.marcha(:'t', 1, :'eqa', 'inicio', 7) \gset x_
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(2), 'tipo', 'op_control', 'control_id', :'c1', 'valor', 25)) \gset x_
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.cancela(:'t') like 'El turno tiene 2 registros:%Marcha · Extrusora A633 · inicio, planta a las%Control · Temperatura 642 · 25 °C%', '1 · con marcha y un control no se cancela, y dice cuáles y de quién');
select pg_temp.verificar((select count(*) = 2 and bool_and(x ->> 'usuario' = 'planta') from jsonb_array_elements(public.turno_cancelar_ver(:'t') -> 'registros') x), '1 · la pantalla recibe los dos, con su usuario');
select public.op_turno_anular(:'t', pg_temp.u(1)::uuid, 'Se anotó por error') \gset x_
select pg_temp.verificar(pg_temp.cancela(:'t') like 'El turno tiene 1 registro: Control%', '1 · anulada la marcha, queda el control');
select public.op_turno_anular(:'t', pg_temp.u(2)::uuid, 'Se anotó por error') \gset x_
reset role;
select pg_temp.verificar(pg_temp.impide(:'t') is null and (select count(*) = 1 from public.turno_marcha where turno_id = :'t'), '1 · anulados los dos, se puede cancelar y nada se borró');

-- ═════ 2. Entrega firmada y continuidad ═════
savepoint relevo;
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_entregar(:'t', jsonb_build_object('uid', pg_temp.u(70), 'estado_linea', pg_temp.seis(), 'hora_entrega', pg_temp.hh(1)), :'j1', '6331') ->> 'id' as re \gset
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.cancela(:'t') like 'El turno ya se entregó con la firma del jefe%', '2 · entregado con firma: no se cancela');
reset role;
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.turno(:'lin', :'pl2', :'j1', 0.9, 12, -1) as t2 \gset
select pg_temp.verificar(pg_temp.impide(:'t2') is null, '2 · el turno siguiente, vacío, se podría cancelar');
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_continuar(:'re', :'t2', :'j1', '6331', 'El jefe entrante avisó que no llega', pg_temp.hh(0.9)) \gset x_
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.cancela(:'t2') like 'El jefe firmó que continuaba en este turno%', '2 · con la continuidad firmada, tampoco');
reset role;
rollback to relevo;
-- Turno nocturno, dos firmas: entrega un jefe, recibe otro, y el turno de la noche se abrió por error.
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_entregar(:'t', jsonb_build_object('uid', pg_temp.u(71), 'estado_linea', pg_temp.seis(), 'hora_entrega', pg_temp.hh(1)), :'j1', '6331') ->> 'id' as re \gset
reset role;
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.turno(:'lin', :'pl2', :'j2', 0.9, 12, -1) as t2 \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_recibir(%L, %L, ''6331'', true, null)', :'re', :'j1')) like 'Quien entregó no puede recibir%', '2 · dos firmas: quien entrega no recibe');
select public.op_relevo_recibir(:'re', :'j2', '6332', true, null) \gset x_
select pg_temp.verificar(pg_temp.cancela(:'t2') like 'Solo producción o el administrador%', '2 · la cuenta de planta no cancela el turno de la noche');
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.cancela(:'t2') = 'ok', '2 · producción cancela el turno de la noche, vacío');
reset role;
select pg_temp.verificar((select recibio_id = :'j2' and anulado_en is null from public.turno_relevos where id = :'re') and (select estado = 'cerrado' from public.turnos_planta where id = :'t'), '2 · la entrega y la recepción del turno anterior se conservan con sus dos firmas');
rollback to relevo;

-- ═════ 3. Consumo anterior a un conteo, sin decidir ═════
savepoint corte;
select pg_temp.soy('planta') \gset
insert into public.conteos_corte (corte, nota) values (now() - interval '1 hour', 'Conteo ficticio') returning id as co \gset
insert into public.turno_por_regularizar (uid, turno_id, conteo_id, evento, ocurrido_en) values (pg_temp.u(80)::uuid, :'t', :'co', '{"tipo":"consumo","kg":60}', now() - interval '80 minutes') returning id as r80 \gset
select pg_temp.verificar(pg_temp.impide(:'t') like '%anteriores a un conteo, sin decidir%', '3 · un ingrediente retenido sin decidir impide cancelar');
update public.turno_por_regularizar set decision = 'incluido', motivo = 'Figura en la hoja del conteo', decidido_en = now(), decidido_por = pg_temp.uid('produccion') where id = :'r80';
select pg_temp.verificar(pg_temp.impide(:'t') like 'El conteo físico ya incluyó%', '3 · si el conteo ya lo incluyó, el consumo fue real: no se cancela');
update public.turno_por_regularizar set decision = 'descartar' where id = :'r80';
select pg_temp.verificar(pg_temp.impide(:'t') is null, '3 · descartado, deja de impedirlo');
rollback to corte;

-- ═════ 4. Desconexión: una tableta con registros sin enviar ═════
select '00000000-0000-4000-8000-0000000000d1' as d1 \gset
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_turno_cola_informar(:'d1', jsonb_build_object(:'t', 2)) \gset x_
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.cancela(:'t') like 'Una tableta tiene registros de este turno sin enviar%', '4 · con registros sin enviar no se cancela');
select public.op_turno_cola_descartar(:'t', :'d1', 'La tableta se rompió y no enciende') \gset x_
reset role;
select pg_temp.verificar(pg_temp.impide(:'t') is null, '4 · descartados con su motivo, sí');

-- ═════ 5. Lo que no mueve existencias se guarda y deja de contar ═════
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(30), 'tipo', 'op_proceso', 'etapa_id', :'et1', 'momento', 'apertura', 'metodo', 'medido', 'kg', 300)) \gset x_
select public.op_turno_registrar(:'t', jsonb_build_object('uid', pg_temp.u(60), 'tipo', 'op_lista', 'puntos', pg_temp.lista())) \gset x_
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(pg_temp.cancela(:'t') like 'Solo producción o el administrador%', '5 · gerencia no cancela');
select pg_temp.soy('produccion') \gset
reset role; select pg_temp.foto() as f1 \gset
set role authenticated;
select pg_temp.verificar(pg_temp.cancela(:'t') = 'ok', '5 · con solo producto en proceso y revisión de apertura se cancela');
reset role;
select pg_temp.verificar((select count(*) = 1 and bool_and(motivo_anulacion = 'Turno cancelado' and anulado_por = pg_temp.uid('produccion')) from public.turno_en_proceso where turno_id = :'t')
  and (select count(*) = 1 and bool_and(motivo_anulacion = 'Turno cancelado') from public.turno_lista_apertura where turno_id = :'t'), '5 · los dos quedan anulados, con motivo y cuenta: nada se borra');
select pg_temp.verificar(pg_temp.foto() = :'f1' and (select count(*) = 1 from public.turnos_historial where turno_id = :'t' and accion = 'cancelado'), '5 · no movió existencias y quedó en el historial');

-- ═════ 6. Un turno cancelado no admite nada más, ni por la pantalla ni directo ═════
select pg_temp.soy('planta') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.marcha(%L, 90, %L, ''inicio'', 3)', :'t', :'eqa')) = 'El turno está cancelado: no admite registros.', '6 · la marcha que llega tarde se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.op_relevo_entregar(%L, %L, %L, ''6331'')', :'t', jsonb_build_object('uid', pg_temp.u(91), 'estado_linea', pg_temp.seis()), :'j1')) like '%cancelado%', '6 · la entrega también');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.turno_marcha (uid, turno_id, equipo_id, accion, ocurrido_en) values (gen_random_uuid(), %L, %L, ''inicio'', now())', :'t', :'eqa')) like '%cancelado%', '6 · la base lo impide aunque se escriba directo');
select pg_temp.verificar((select count(*) = 8 from pg_trigger where tgfoid = 'public.turno_cancelado_no_admite()'::regprocedure and tgname like '%\_turno\_cancelado' and tgrelid::regclass::text in ('turno_marcha', 'turno_en_proceso', 'turno_controles', 'turno_lista_apertura', 'turno_evidencias', 'turno_relevos', 'turno_justificaciones', 'turno_por_regularizar')), '6 · las ocho tablas de la operación lo revisan');
select pg_temp.soy('planta') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.op_turno_cola_informar(%L, %L)', :'d1', jsonb_build_object(:'t', 1))) = '', '6 · una tableta puede seguir informando sus pendientes sin error');
reset role;

-- ═════ 7. Permisos y consultas de la corrección estructural ═════
select pg_temp.verificar((select bool_and(not has_function_privilege('authenticated', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute')) from pg_proc p where proname in ('turno_cancelado_operacion', 'turno_registros_vigentes', 'turno_cancelar_impide')), '7 · las funciones internas no se ejecutan por fuera');
update public.lineas_planta set his_ext_registro_desde = now() - interval '40 hours' where id = :'lin';
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Partido 642', 'his_ext', 995, (select id from public.silos where codigo = 'W-L1'), :'ses');
select pg_temp.soy('gerencia') \gset
create function pg_temp.sin_decir() returns text language sql as $$ select (public.turnos_02b_preparacion() -> 'his_ext_al_entregar' -> 3 ->> 'texto') $$;
set role authenticated;
select pg_temp.sin_decir() as antes \gset
reset role;
select pg_temp.turno(:'lin', :'pl2', :'j1', 0.9, 12, -1) as t3 \gset
select pg_temp.cerrar(:'t3', :'j1') \gset x_
set role authenticated;
select pg_temp.sin_decir() as con \gset
reset role;
select pg_temp.soy('produccion') \gset
set role authenticated;
select pg_temp.verificar(:'con' <> :'antes' and pg_temp.cancela(:'t3') = 'ok', '7 · un turno cerrado sin registros se cancela');
select pg_temp.verificar(pg_temp.sin_decir() = :'antes', '7 · un turno cancelado no figura entre los entregados sin declarar el HIS-EXT');
reset role;
rollback;
\echo 'Cancelar con la operación de turno: correcto'
