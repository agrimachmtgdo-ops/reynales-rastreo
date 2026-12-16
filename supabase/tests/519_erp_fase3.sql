-- ERP · Fase 3 · Pagos, caja y bancos (20280310000100). Propuesta de pagos del día fijo y pagos urgentes con las mismas
-- firmas, pago desde una cuenta de la empresa, saldos iniciales, traspasos y cambio de dólares, caja chica (tope, rendición,
-- reposición, arqueo) y conciliación mensual por la contadora. Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ger518@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef518@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('aux518@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('con518@reynales.test') returning id as con \gset
insert into auth.users (email) values ('com518@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'aux', :'con', :'com');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'aux', 'auxiliar_adm'),
                                                        (:'com', 'comercial');
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date, 6.97);
insert into public.terceros (nombre, documento) values ('Bolsas 518', '5180001') returning id as bol \gset

-- 1. Permisos: nadie escribe directo en las tablas; anon no llama funciones; el cargo contadora existe.
select pg_temp.verificar(not has_function_privilege('anon', 'public.erp_pago_hacer(uuid, uuid, text)', 'execute')
                         and has_function_privilege('authenticated', 'public.erp_pago_hacer(uuid, uuid, text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.erp__movimientos()', 'execute')
                         and not has_table_privilege('authenticated', 'public.erp_cc_gastos', 'insert')
                         and not has_table_privilege('authenticated', 'public.erp_traspasos', 'update'),
                         'solo se escribe por las funciones; las internas no se llaman desde la app');
select public.erp_cargo_asignar(:'con', 'contadora') from (select pg_temp.como(:'ger')) x;
select pg_temp.verificar((select cargo from public.erp_cargos where usuario_id = :'con') = 'contadora', 'el Gerente General asigna el cargo de contadora');

-- 2. Cuentas de la empresa.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.falla($$select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco X","moneda":"BOB","ultimos4":"1111"}')$$)
                         like '%Gerente General o el Jefe%', 'Comercial no registra cuentas de la empresa');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla($$select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 518","moneda":"BOB","ultimos4":"12"}')$$)
                         like '%4 últimos dígitos%', 'banco: pide los 4 últimos dígitos');
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 518","moneda":"BOB","ultimos4":"5181"}') as bob \gset
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 518 USD","moneda":"USD","ultimos4":"5182"}') as usd \gset
select public.erp_cuenta_propia_guardar('{"clase":"caja","nombre":"Caja 518","moneda":"BOB","caja_cobros":true}') as caja \gset
select pg_temp.verificar(pg_temp.falla($$select public.erp_cuenta_propia_guardar('{"clase":"caja","nombre":"Caja chica 518","moneda":"BOB","fondo_fijo":10000}')$$)
                         like '%custodia%', 'la caja chica lleva custodio');
select public.erp_cuenta_propia_guardar(format('{"clase":"caja","nombre":"Caja chica 518","moneda":"BOB","fondo_fijo":10000,"custodio_id":"%s"}', :'aux')::jsonb) as cc \gset
select pg_temp.verificar((select count(*) = 4 and bool_and(saldo = 0) from public.erp_cuentas_propias() where id in (:'bob', :'usd', :'caja', :'cc'))
                         and (select caja_cobros from public.erp_cuentas_propias() where id = :'caja'), 'cuatro cuentas, en cero; la caja recibe el efectivo cobrado');

-- 3. Saldo inicial: lo firma el Gerente General (si lo registró él, el Jefe adm. financiero).
select public.erp_saldo_inicial_registrar(:'bob', current_date - 1, 100000);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_saldo_inicial_decidir(%L, true, null)', :'bob')) like '%Gerente General%',
                         'el Jefe adm. financiero no aprueba el saldo inicial que registró');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 and bool_and(puedo_aprobar) from public.erp_pendientes_caja() where clase = 'saldo_inicial'),
                         'el saldo inicial llega a la bandeja del Gerente General');
select public.erp_saldo_inicial_decidir(:'bob', true, null);
select public.erp_saldo_inicial_registrar(:'cc', current_date - 1, 10000);
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_saldo_inicial_decidir(:'cc', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_saldo_inicial_registrar(%L, current_date, 5)', :'bob')) like '%ya tiene saldo inicial%',
                         'un saldo inicial aprobado no se cambia');
select public.erp_cuenta_registrar(:'bol', 'BNB', '1000518', 'Bolsas 518', 'BOB');
reset role;

-- 4. Propuesta del día fijo.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":5000,"medio":"transferencia"}', :'bol')::jsonb) as p1 \gset
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":25000,"medio":"transferencia"}', :'bol')::jsonb) as p2 \gset
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":300,"medio":"efectivo"}', :'bol')::jsonb) as p3 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_decidir(%L, true, null)', :'p1')) like '%propuesta del día de pagos%',
                         'un pago se firma en la propuesta o como urgente');
select pg_temp.verificar(pg_temp.falla('select public.erp_dia_pagos_fijar(2)') like '%Gerente General%', 'el día de pagos lo fija el Gerente General');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_dia_pagos_fijar(extract(isodow from current_date + 1)::int);
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla('select public.erp_propuesta_crear(current_date, null)') like '%día fijo de pagos%',
                         'la propuesta va en el día fijo');
select public.erp_propuesta_crear(current_date + 1, 'Semana 518') as prop \gset
select pg_temp.verificar(public.erp_propuesta_pagos(:'prop', array[:'p1', :'p3']::uuid[]) = 2, 'se agregan pagos registrados a la propuesta');
select public.erp_pago_urgente(:'p2', 'El proveedor no entrega sin anticipo');
select pg_temp.verificar(public.erp_propuesta_pagos(:'prop', array[:'p1', :'p2', :'p3']::uuid[]) = 2, 'un pago urgente no entra en la propuesta');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_propuesta_firmar(%L)', :'prop')) like '%Primero se presenta%', 'se firma una propuesta presentada');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_propuesta_presentar(:'prop');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_propuesta_pagos(%L, ''{}'')', :'prop')) like '%ya fue presentada%',
                         'una propuesta presentada no se cambia');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar((select me_toca = 2 and total_bob = 5300 from public.erp_propuestas_lista() where id = :'prop'), 'la propuesta muestra total y lo que le toca firmar');
select pg_temp.verificar(public.erp_propuesta_firmar(:'prop') = 2, 'el Jefe adm. financiero firma la propuesta de una vez');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_decidir(%L, true, null)', :'p2')) like '%desde Bs 20.000%',
                         'urgente: las mismas firmas (desde Bs 20.000, el Gerente General)');

-- 5. Pagar desde una cuenta de la empresa.
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_pagado(%L, ''T1'')', :'p1')) like '%cuenta de la que sale%',
                         'ya no se marca pagado sin elegir la cuenta de salida');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, ''T1'')', :'p1', :'usd')) like '%debe ser en BOB%', 'la cuenta de salida va en la moneda del pago');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, ''T1'')', :'p1', :'caja')) like '%cuenta de banco%', 'una transferencia sale del banco');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, null)', :'p3', :'cc')) like '%caja chica no paga%', 'la caja chica no paga deudas');
select public.erp_pago_hacer(:'p1', :'bob', 'T1');
select public.erp_pago_hacer(:'p3', :'caja', null);
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_pago_decidir(:'p2', true, null);
select public.erp_pago_hacer(:'p2', :'bob', 'T2');
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'bob') = 70000
                         and (select saldo from public.erp_cuentas_propias() where id = :'caja') = -300,
                         'cada pago baja la cuenta de la que salió');
select pg_temp.verificar((select bool_and(cuenta_salida like 'Banco 518%' or cuenta_salida like 'Caja 518%') and bool_or(urgente) from public.erp_pagos_fase3() where id in (:'p1', :'p2', :'p3')),
                         'la lista de pagos muestra urgente y cuenta de salida');
reset role;

-- 6. Traspasos y cambio de dólares.
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_traspaso_registrar(format('{"origen_id":"%s","destino_id":"%s","monto":2000,"referencia":"Retiro 1"}', :'bob', :'caja')::jsonb) as tr1 \gset
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'caja') = 1700, 'traspaso en la misma moneda: queda hecho');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_traspaso_registrar(''{"origen_id":"%s","destino_id":"%s","monto":6960}'')', :'bob', :'usd')) like '%banco o en una casa%',
                         'el cambio indica dónde se hace');
select public.erp_traspaso_registrar(format('{"origen_id":"%s","destino_id":"%s","monto":6960,"lugar":"casa_cambio"}', :'bob', :'usd')::jsonb) as cam \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cambio_hecho(%L, 6.90, null)', :'cam')) like '%aprobado por el Gerente General%',
                         'el cambio de dólares lo decide el Gerente General');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cambio_decidir(:'cam', true, null);
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cambio_hecho(:'cam', 6.90, 'Casa 518');
select pg_temp.verificar((select monto_destino = 1008.70 and tc_oficial = 6.97 and dif_cambio_bs = 70.61 from public.erp_traspasos_lista() where id = :'cam'),
                         'cambio: dólares al TC real, diferencia con el oficial anotada');
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'usd') = 1008.70, 'el cambio entra a la cuenta en dólares');
select public.erp_mov_banco_registrar(:'bob', current_date, 'comision', 15, 'Comisión por transferencia') as comi \gset
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'bob') = 70000 - 2000 - 6960 - 15, 'comisión del banco baja el saldo');
reset role;

-- 7. Caja chica.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(''{"caja_id":"%s","concepto":"Café","monto":50,"comprobante":"recibo","comprobante_numero":"1"}'')', :'cc')) like '%custodio%',
                         'solo el custodio registra gastos');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(''{"caja_id":"%s","concepto":"Repuesto","monto":1200,"comprobante":"factura","comprobante_numero":"9"}'')', :'cc')) like '%Bs 1.000%',
                         'tope de Bs 1.000 por gasto');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(''{"caja_id":"%s","concepto":"Repuesto","monto":800,"comprobante":"factura"}'')', :'cc')) like '%número del comprobante%',
                         'cada gasto con su comprobante');
select public.erp_cc_gasto_registrar(format('{"caja_id":"%s","concepto":"Repuesto","monto":800,"comprobante":"factura","comprobante_numero":"9"}', :'cc')::jsonb);
select public.erp_cc_gasto_registrar(format('{"caja_id":"%s","concepto":"Taxi","monto":200,"comprobante":"sin_comprobante"}', :'cc')::jsonb);
select pg_temp.verificar((select saldo = 9000 and por_rendir = 1000 and soy_custodio from public.erp_cc_estado() where caja_id = :'cc'), 'la caja chica muestra saldo y lo por rendir');
select public.erp_cc_rendir(:'cc') as ren \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_rendicion_decidir(%L, true, %L, null)', :'ren', :'bob')) like '%custodio no aprueba%',
                         'el custodio no aprueba su reposición');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_rendicion_decidir(%L, true, %L, null)', :'ren', :'bob')) like '%Jefe administrativo financiero%',
                         'la reposición la aprueba el Jefe adm. financiero');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cc_rendicion_decidir(:'ren', true, :'bob', null);
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'cc') = 10000, 'la reposición devuelve el fondo a Bs 10.000');

-- 8. Arqueo sorpresa.
select pg_temp.verificar(pg_temp.falla(format('select public.erp_arqueo_registrar(%L, 9990, null)', :'cc')) like '%diferencia%', 'con diferencia, se explica');
select public.erp_arqueo_registrar(:'cc', 9990, 'Faltan 10 Bs de cambio') as arq \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_arqueo_decidir(%L, true, null)', :'arq')) like '%Gerente General%', 'quien contó no aprueba el ajuste');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_arqueo_registrar(%L, 9990, ''x'')', :'cc')) like '%Gerente General%' , 'el custodio no hace el arqueo');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_arqueo_decidir(:'arq', true, null);
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'cc') = 9990, 'el ajuste aprobado entra como movimiento de la caja');
reset role;

-- 9. Conciliación mensual por la contadora.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_abrir(%L, current_date)', :'bob')) like '%contadora%', 'la conciliación la hace la contadora');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select public.erp_conciliacion_abrir(:'bob', current_date) as k \gset
select array_agg(origen_tipo || '|' || origen_id) as marcas from public.erp_movimientos_cuenta(:'bob', null, null) where origen_tipo <> 'banco' \gset
select public.erp_conciliacion_guardar(:'k', 60025, :'marcas');
select pg_temp.verificar((select conciliado = 60040 and saldo_sistema = 60025 from public.erp_conciliacion_ver(:'k')), 'marcas: saldo conciliado y saldo del sistema');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_cerrar(%L, null)', :'k')) like '%diferencia de -15%', 'con diferencia no se cierra sin explicación');
select public.erp_conciliacion_pendiente(:'k', current_date, 'Cargo del banco sin registrar', -40);
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select id as pend from public.erp_conciliacion_pendientes_lista() where not resuelto \gset
select public.erp_mov_banco_registrar(:'bob', current_date, 'otro_cargo', 40, 'Cargo según extracto', :'pend');
select pg_temp.verificar((select bool_and(resuelto) from public.erp_conciliacion_pendientes_lista()), 'lo que trae el extracto se registra y queda resuelto');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select array_agg(origen_tipo || '|' || origen_id) as marcas from public.erp_movimientos_cuenta(:'bob', null, null) \gset
select public.erp_conciliacion_guardar(:'k', 59985, :'marcas');
select public.erp_conciliacion_cerrar(:'k', null);
select pg_temp.verificar((select estado = 'cerrada' and diferencia_cierre = 0 from public.erp_conciliacion_ver(:'k')), 'todo marcado y cuadrado: se cierra el mes');
select pg_temp.verificar((select bool_and(conciliado) from public.erp_movimientos_cuenta(:'bob', null, null)), 'los movimientos quedan conciliados');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_mov_banco_anular(%L, ''error'')', :'comi')) like '%conciliado%', 'un movimiento conciliado no se anula');
select pg_temp.verificar((select saldo from public.erp_movimientos_cuenta(:'bob', null, null) order by fecha desc, saldo limit 1) is not null
                         and (select saldo from public.erp_cuentas_propias() where id = :'bob') = 59985, 'saldo corrido y saldo de la cuenta coinciden');
reset role;
rollback;
