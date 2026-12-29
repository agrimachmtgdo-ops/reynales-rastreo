-- Venta al contado con el cobro rechazado e impaga: no se carga ni sale, salvo autorización de Gerencia; se resuelve solo al cobrar. Datos inventados; se deshace al final.
\ir apoyo/682_contado.sql
select pg_temp.lote('HU-682', :'hi', 400) as l \gset
create function pg_temp.fila(p uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.contado_rechazados()) x where x ->> 'id' = p::text $$;
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.contado_autorizaciones', 'select,insert,update,delete') and not has_function_privilege('anon', 'public.contado_autorizar(text,uuid,text,text)', 'execute') and not has_function_privilege('authenticated', 'public.contado__impago(uuid,uuid)', 'execute'), 'permisos: las autorizaciones solo se escriben por su función');

-- ═════ Nunca cobrada, pagada y a crédito: todo como antes ═════
select pg_temp.como(:'con');
select pg_temp.nota(:'ter', :'yac', :'hi', 682001, 10) as n1 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n1', :'l')) like '%todavía no está cobrada%', 'nunca cobrada: la detiene su propia regla');
select pg_temp.como(:'con'); select pg_temp.cobrar(:'n1', :'bs') as k1 \gset
savepoint pagada;
select pg_temp.como(:'alm'); select pg_temp.vl_carga(:'n1', :'l'); select public.vl_salida(:'n1', 'TEST123', 'Conductor de prueba');
select pg_temp.verificar((select estado = 'salio' from public.vl_notas where id = :'n1') and not exists (select 1 from public.contado_autorizacion_usos), 'cobrada: carga y sale sin cambios');
rollback to pagada;
select pg_temp.nota(:'terb', :'yac', :'hi', 682002, 10, 'credito') as n2 \gset
select pg_temp.cobro_nuevo(:'terb', :'bs', 500, :'con', :'gg') as k2 \gset
select public.erp_cobro_rechazar(:'k2', 'Devuelto por el banco');
select pg_temp.como(:'alm'); select pg_temp.vl_carga(:'n2', :'l');
select pg_temp.verificar((select estado = 'cargada' from public.vl_notas where id = :'n2') and pg_temp.fila(:'n2') is null, 'a crédito: un cobro rechazado no detiene la carga');

-- ═════ Rechazado antes de cargar ═════
select pg_temp.como(:'gg'); select public.erp_cobro_revertir(:'k1', 'El banco devolvió la transferencia', null, 'DEV-1');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n1', :'l')) like '%cobro fue rechazado y sigue impaga: no se carga%' and not exists (select 1 from public.vl_cargas where nota_id = :'n1'), 'rechazado: no se carga y el lote no se mueve');
select pg_temp.verificar((select f ->> 'bloqueada' = 'true' and not f ? 'falta' and not f ? 'cobro' and f ->> 'puede_autorizar' = 'false' from pg_temp.fila(:'n1') f), 'Almacén ve que está bloqueada, sin importes');
select pg_temp.verificar(pg_temp.error_de(format('select public.contado_autorizar(''nota'', %L, ''Cliente de confianza'', ''Correo 1'')', :'n1')) like '42501%', 'Almacén no autoriza');
select pg_temp.como(:'con');
select pg_temp.verificar((select (f ->> 'falta')::numeric = 500 from pg_temp.fila(:'n1') f) and pg_temp.error_de(format('select public.contado_autorizar(''nota'', %L, ''Cliente de confianza'', ''Correo 1'')', :'n1')) like '42501%', 'administración ve lo que falta y tampoco autoriza');
-- Pago parcial, cobro sin confirmar y pago completo.
savepoint pagos;
select pg_temp.cobro_nuevo(:'ter', :'bs', 200, :'con', :'gg') as kp \gset
select pg_temp.verificar((select (f ->> 'falta')::numeric = 300 and f ->> 'bloqueada' = 'true' from pg_temp.fila(:'n1') f), 'pago parcial: sigue bloqueada por los 300 que faltan');
select pg_temp.cobro_nuevo(:'ter', :'bs', 300, :'con', :'gg', null, false) as kq \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n1', :'l')) like '%no se carga%', 'un cobro sin confirmar no habilita');
select pg_temp.como(:'gg'); select public.erp_cobro_confirmar(:'kq');
select pg_temp.verificar(pg_temp.fila(:'n1') is null, 'confirmado el resto, se resuelve sola');
select pg_temp.como(:'alm'); select pg_temp.vl_carga(:'n1', :'l');
-- Ya cargada, rechazan también el cobro nuevo: no puede salir.
select pg_temp.como(:'gg'); select public.erp_cobro_rechazar(:'kq', 'También devuelto');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_salida(%L, ''TEST123'', ''Conductor de prueba'')', :'n1')) like '%sigue impaga: no puede salir%' and (select estado = 'cargada' from public.vl_notas where id = :'n1'), 'cargada y rechazada después: Portería no la deja salir');
savepoint irregular;
select public.salida_irregular_registrar(jsonb_build_object('nota_id', :'n1', 'salida_efectiva', now(), 'motivo', 'Salió sin avisar a Portería', 'responsable', 'Turno de prueba', 'placa', 'TEST123', 'conductor', 'Conductor de prueba')) as r \gset
select pg_temp.verificar((select estado = 'salio' from public.vl_notas where id = :'n1') and (select f ->> 'bloqueada' = 'false' and f ->> 'estado' = 'salio' from pg_temp.fila(:'n1') f), 'si ya salió, se registra como irregular y sigue en la lista como impaga');
rollback to irregular;
select pg_temp.cobro_nuevo(:'ter', :'bs', 300, :'con', :'gg') as kr \gset
select pg_temp.como(:'alm'); select public.vl_salida(:'n1', 'TEST123', 'Conductor de prueba');
select pg_temp.verificar((select estado = 'salio' from public.vl_notas where id = :'n1'), 'cobrado lo que faltaba, sale');
rollback to pagos;
-- Autorización de Gerencia: para esa venta y ese rechazo.
select pg_temp.como(:'con'); select pg_temp.nota(:'ter', :'yac', :'hi', 682003, 10) as n3 \gset
select pg_temp.cobrar(:'n3', :'bs') as k3 \gset
select pg_temp.como(:'gg'); select public.erp_cobro_rechazar(:'k3', 'Devuelto');
select pg_temp.verificar(pg_temp.error_de(format('select public.contado_autorizar(''nota'', %L, ''corto'', ''Correo 1'')', :'n1')) like '%motivo%' and pg_temp.error_de(format('select public.contado_autorizar(''nota'', %L, ''Cliente de confianza'', '''')', :'n1')) like '%referencia%', 'sin motivo o sin referencia no se autoriza');
select public.contado_autorizar('nota', :'n1', 'Cliente de confianza, paga mañana', 'Carta 12') as a1 \gset
select pg_temp.verificar(public.contado_autorizar('nota', :'n1', 'Cliente de confianza, paga mañana', 'Carta 12') = :'a1' and (select autorizado_por = :'gg' and autorizado_en is not null and falta = 500 and referencia = 'Carta 12' and cobro_id = :'k1' from public.contado_autorizaciones where id = :'a1'), 'queda quién, cuándo, por qué, con qué y cuánto; repetir no crea otra');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n3', :'l')) like '%no se carga%', 'no es general: la otra nota del mismo cliente sigue bloqueada');
select pg_temp.vl_carga(:'n1', :'l'); select public.vl_salida(:'n1', 'TEST123', 'Conductor de prueba');
select pg_temp.verificar((select array_agg(uso order by id) = array['carga', 'salida'] from public.contado_autorizacion_usos where autorizacion_id = :'a1'), 'autorizada, carga y sale una vez y cada uso queda anotado');
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.contado_autorizar(''nota'', %L, ''Cliente de confianza'', ''Carta 13'')', :'n2')) like '%no hace falta%', 'no se autoriza lo que no está bloqueado');
-- Una autorización no cubre el rechazo siguiente.
select public.contado_autorizar('nota', :'n3', 'Cliente de confianza, paga mañana', 'Carta 14') as a3 \gset
select pg_temp.cobro_nuevo(:'ter', :'bs', 1000, :'con', :'gg') as k4 \gset
select pg_temp.verificar(pg_temp.fila(:'n3') is null and pg_temp.fila(:'n1') is null, 'un solo cobro paga las dos');
update public.erp_cobros set rechazado_en = rechazado_en - interval '1 minute' where id = :'k3';
select public.erp_cobro_rechazar(:'k4', 'También devuelto');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n3', :'l')) like '%no se carga%', 'si rechazan otro cobro, hace falta otra autorización');

-- ═════ Anteriores a la regla: solo se listan ═════
savepoint antes;
update public.configuracion set valor = to_jsonb(now() + interval '1 hour') where clave = 'contado_rechazo_desde';
select pg_temp.verificar((select f ->> 'rige' = 'false' and f ->> 'bloqueada' = 'false' from pg_temp.fila(:'n3') f), 'lo rechazado antes de la regla se lista sin bloquear');
select pg_temp.vl_carga(:'n3', :'l');
select pg_temp.verificar((select estado = 'cargada' from public.vl_notas where id = :'n3'), 'y se carga como hasta ahora');
rollback to antes;

-- ═════ Venta al contado con camión ═════
select tercero_id as tc from public.clientes where id = :'cli' \gset
select pg_temp.pedido(:'cli', :'hi', :'dst', 200, 10) as pe \gset
select pg_temp.camion(:'pe', :'cli', :'org', :'dst', :'tr', :'ch', '682AAA') as ca \gset
select pg_temp.camion(:'pe', :'cli', :'org', :'dst', :'tr', :'ch', '682BBB') as cb \gset
insert into public.erp_ventas (tipo, documento, tercero_id, pedido_id, producto_id, toneladas, moneda, precio_t, forma_pago, estado) values ('nacional', 'pedido', :'tc', :'pe', :'hi', 10, 'BOB', 1000, 'contado', 'aprobada') returning id as ve \gset
select pg_temp.como(:'alm');
select pg_temp.cargar(:'ca', :'l', 20, gen_random_uuid()::text) as r \gset
select pg_temp.verificar((select sum(unidades) = 20 from public.cargas_lote where asignacion_id = :'ca'), 'venta con camión nunca cobrada: la regla nueva no la toca');
select pg_temp.cobro_nuevo(:'tc', :'bs', 5000, :'con', :'gg', :'ve') as ka \gset
select public.erp_cobro_rechazar(:'ka', 'Devuelto');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cargar(%L, %L, 20, gen_random_uuid()::text)', :'cb', :'l')) like '%no se carga%' and pg_temp.error_de(format('select pg_temp.cargar(%L, %L, 5, gen_random_uuid()::text)', :'ca', :'l')) like '%no se carga%' and (select sum(unidades) = 20 from public.cargas_lote where asignacion_id in (:'ca', :'cb')), 'cobro rechazado: no se suma nada a ninguno de sus camiones');
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 682' where id = :'ca';
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L, ''Sale igual, prueba 682'')', :'ca')) like '%no puede salir%' and (select salida_porteria is null from public.asignaciones where id = :'ca'), 'el camión ya cargado no pasa por Portería, ni escribiendo un motivo');
select pg_temp.verificar((select f -> 'camiones' @> to_jsonb(array[:'ca', :'cb']) and jsonb_array_length(f -> 'camiones') = 2 from pg_temp.fila(:'ve') f), 'la lista dice qué camiones suyos siguen en planta');
select pg_temp.cobro_nuevo(:'tc', :'bs', 2000, :'con', :'gg', :'ve') as kb \gset
select pg_temp.verificar((select (f ->> 'falta')::numeric = 3000 from pg_temp.fila(:'ve') f), 'pago parcial: faltan 3.000');
select pg_temp.cobro_nuevo(:'tc', :'bs', 3000, :'con', :'gg', :'ve') as kc \gset
select pg_temp.como(:'alm');
select pg_temp.cargar(:'cb', :'l', 20, gen_random_uuid()::text) as r \gset
select public.porteria_marcar_salida(:'ca', 'Prueba 682, sin documentos') as r \gset
select pg_temp.verificar((select salida_porteria is not null from public.asignaciones where id = :'ca') and (select sum(unidades) = 20 from public.cargas_lote where asignacion_id = :'cb'), 'cobrado todo, carga y sale');
-- Facturado un camión con ese dinero y rechazado: falta lo de la factura y lo adelantado, sin contar dos veces.
select pg_temp.como(:'gg');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '682', 'camiones', jsonb_build_array(:'ca'))) as fa \gset
select pg_temp.verificar(public.erp__saldo_factura(:'fa') = 0 and pg_temp.fila(:'ve') is null, 'la factura de 1.000 queda pagada con lo cobrado');
select public.erp_cobro_rechazar(:'kc', 'Devuelto');
select pg_temp.verificar((select (f ->> 'falta')::numeric = 3000 from pg_temp.fila(:'ve') f), 'de 5.000 quedan 2.000 buenos: faltan 3.000');
select public.contado_autorizar('venta', :'ve', 'Contrato firmado, paga contra entrega', 'Contrato 682') as a4 \gset
select pg_temp.como(:'alm'); update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 682' where id = :'cb'; select public.porteria_marcar_salida(:'cb', 'Prueba 682, sin documentos') as r \gset
select pg_temp.verificar((select uso = 'salida' and asignacion_id = :'cb' from public.contado_autorizacion_usos where autorizacion_id = :'a4'), 'con autorización sale y queda qué camión');

-- ═════ Regla 6: reversión en el período vigente ═════
select date_trunc('month', public.erp__hoy() - interval '1 month')::date as mp, public.erp__hoy() as hoy \gset
select pg_temp.como(:'con');
select pg_temp.nota(:'terb', :'yac', :'hi', 682005, 10) as n5 \gset
update public.vl_notas set fecha = :'mp'::date + 3 where id = :'n5';
select pg_temp.cobrar(:'n5', :'bs') as k5 \gset
update public.erp_cobros set fecha = :'mp'::date + 3, confirmado_en = :'mp'::date + 3 + interval '12 hours' where id = :'k5';
update public.erp_cobro_aplicaciones set fecha = :'mp'::date + 3, creado_en = :'mp'::date + 3 + interval '12 hours' where cobro_id = :'k5';
insert into public.erp_meses (mes, estado) select g::date, 'cerrado' from generate_series(public.erp__primer_mes(), :'mp'::date, interval '1 month') g on conflict (mes) do update set estado = 'cerrado' where erp_meses.estado <> 'cerrado';
create temp table cierre as select public.erp__cierre_paquete(:'mp') - 'generado_en' as p, public.erp__saldo_cuenta(:'bs', (:'mp'::date + interval '1 month - 1 day')::date) as s;
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', %L, null)', :'k5', :'mp'::date + 5)) like '%ya está cerrado%' and public.erp_cobro_revertir(:'k5', 'Devuelto', null, 'DEV-5') = :'hoy', 'un cobro de un mes cerrado se revierte hoy, nunca dentro del cierre');
select pg_temp.verificar((select array_agg(monto || ' ' || fecha order by monto desc) = array['500.00 ' || (:'mp'::date + 3), '-500.00 ' || :'hoy'] from public.erp__movimientos() where origen_id = :'k5')
  and (select p = public.erp__cierre_paquete(:'mp') - 'generado_en' and s = public.erp__saldo_cuenta(:'bs', (:'mp'::date + interval '1 month - 1 day')::date) from cierre), 'el cierre y el banco del mes anterior quedan idénticos');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.vl_carga(%L, %L)', :'n5', :'l')) like '%no se carga%', 'y la venta de aquel mes, sin cargar, queda bloqueada desde hoy');
select pg_temp.como(null);
select pg_temp.verificar(public.contado_rechazados() = '[]', 'sin permiso no hay lista');
rollback;
