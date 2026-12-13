-- ERP · E2a (20280202000100): libro de tesorería. Movimientos manuales, transferencias (misma moneda y cambio de
-- moneda, comisión aparte), revisión y aprobación por otra persona, fondos en tránsito, reversa y saldos.
-- Todo dentro de una transacción que se deshace.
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
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('tes483@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes483b@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger483@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('ger483b@reynales.test') returning id as ger2 \gset
insert into auth.users (email) values ('adm483@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com483@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'ger', :'ger2');
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
-- Tipo de cambio de referencia fijo para la prueba: 12,05 Bs por dólar.
delete from public.tipos_cambio where fecha between date '2026-11-01' and date '2026-12-31';
insert into public.tipos_cambio (fecha, bs_por_usd) values (date '2026-11-01', 12.05);

select id as c_otros from public.conceptos_financieros where nombre = 'Otros ingresos' \gset
select id as c_rep from public.conceptos_financieros where nombre = 'Repuestos y mantenimiento' \gset
select id as c_ofi from public.conceptos_financieros where nombre = 'Gastos de oficina y varios' \gset
select id as c_trf from public.conceptos_financieros where nombre = 'Transferencia entre cuentas propias' \gset
select id as cc_adm from public.centros_costo where codigo = 'ADM-001' \gset
select id as cc_man from public.centros_costo where codigo = 'MAN-001' \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select count(*) from public.conceptos_financieros where clave_sistema is not null) = 4,
                         '4 conceptos del sistema (transferencia, cambio de moneda, tránsito, comisión)');
select pg_temp.verificar(public.tesoreria_limites() = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb,
                         'límites iniciales: Bs 1.000 / 20.000 / 100.000');
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_movimiento_tesoreria(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.tesoreria_saldo_cuenta(uuid,date)', 'execute')
                     and not has_function_privilege('authenticated', 'public.tesoreria_revisar_cajas(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.tesoreria_saldos()', 'execute')
                     and not has_table_privilege('authenticated', 'public.tesoreria_movimientos', 'insert')
                     and not has_table_privilege('authenticated', 'public.tesoreria_operaciones', 'update')
                     and not has_table_privilege('anon', 'public.tesoreria_operaciones', 'select'), 'permisos de E2a');

-- 2. Corte de prueba (30-nov), cuentas y saldos iniciales.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(date '2026-11-30');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Towerbank 483","moneda":"USD","ultimos4":"4410","uso":"cobros"}') as usd \gset
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco Unión 483","moneda":"BOB","ultimos4":"5997","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja Yacuiba 483","moneda":"BOB","fondo_fijo":3000}') as caja \gset
select public.cargar_saldo_apertura(:'usd', 61200, 'Extracto al 30-nov') \gset
select public.cargar_saldo_apertura(:'bob', 50000, 'Extracto al 30-nov') \gset
select public.cargar_saldo_apertura(:'caja', 900, 'Arqueo del 30-nov') \gset
reset role;
create function pg_temp.saldo(c uuid) returns numeric language sql as $$ select saldo from public.tesoreria_saldos() where cuenta_id = c $$;
grant execute on function pg_temp.saldo(uuid) to authenticated;

-- 3. El comercial no lleva el libro.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'entra', 'cuenta_id', :'usd', 'fecha', '2026-12-01', 'monto', 10, 'concepto_id', :'c_otros', 'centro_id', :'cc_adm', 'referencia', 'x'))) like 'El libro lo llevan%',
  'el comercial no registra en el libro');
select pg_temp.verificar((select count(*) from public.tesoreria_operaciones) = 0, 'el comercial no lee el libro');
reset role;

-- 4. Cobro manual: queda por revisar, no suma; la misma clave no lo duplica.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_movimiento_tesoreria(json_build_object('clave', 'k-cobro-1', 'direccion', 'entra', 'cuenta_id', :'usd', 'fecha', '2026-12-01',
  'monto', 500, 'concepto_id', :'c_otros', 'centro_id', :'cc_adm', 'referencia', 'Transf 1001')::jsonb) as op_cobro \gset
select pg_temp.verificar(public.registrar_movimiento_tesoreria(json_build_object('clave', 'k-cobro-1', 'direccion', 'entra', 'cuenta_id', :'usd', 'fecha', '2026-12-01',
  'monto', 500, 'concepto_id', :'c_otros', 'centro_id', :'cc_adm', 'referencia', 'Transf 1001')::jsonb) = :'op_cobro'
  and (select count(*) from public.tesoreria_operaciones) = 1, 'el mismo envío del formulario devuelve el mismo hecho (sin duplicar)');
select pg_temp.verificar((select estado from public.tesoreria_operaciones where id = :'op_cobro') = 'por_revisar'
                     and (select numero from public.tesoreria_operaciones where id = :'op_cobro') like 'MOV-%', 'un cobro queda por revisar (MOV-…)');
select pg_temp.verificar(pg_temp.saldo(:'usd') = 61200
                     and (select pendiente_entra from public.tesoreria_saldos() where cuenta_id = :'usd') = 500, 'por revisar no suma: se muestra aparte');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_operacion_tesoreria(%L)', :'op_cobro')) like 'Lo revisa otra persona%',
                         'quien registró no revisa lo suyo');
-- Validaciones.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'entra', 'cuenta_id', :'usd', 'fecha', '2026-12-01', 'monto', 10, 'concepto_id', :'c_rep', 'centro_id', :'cc_man', 'referencia', 'x'))) like 'El concepto%',
  'un concepto de egreso no sirve para dinero que entra');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'usd', 'fecha', '2026-12-01', 'monto', 10, 'concepto_id', :'c_trf', 'referencia', 'x'))) like '%se registra como transferencia%',
  'un concepto neutro pide registrar una transferencia');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'usd', 'fecha', '2026-12-01', 'monto', 10, 'concepto_id', :'c_rep', 'referencia', 'x'))) = 'Elija el centro de costo.',
  'un gasto pide centro de costo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'usd', 'fecha', '2026-12-01', 'monto', 10, 'concepto_id', :'c_rep', 'centro_id', :'cc_man'))) like 'Anote la referencia%',
  'sin referencia ni comprobante no se registra');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'usd', 'fecha', '2026-11-30', 'monto', 10, 'concepto_id', :'c_rep', 'centro_id', :'cc_man', 'referencia', 'x'))) like '%posterior al corte%',
  'una fecha del corte o anterior va en el saldo inicial');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'usd', 'fecha', public.tesoreria_hoy() + 1, 'monto', 10, 'concepto_id', :'c_rep', 'centro_id', :'cc_man', 'referencia', 'x'))) = 'La fecha no puede ser futura.',
  'no se registran fechas futuras');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select public.revisar_operacion_tesoreria(:'op_cobro');
select pg_temp.verificar(pg_temp.saldo(:'usd') = 61700, 'revisado por otra persona: confirmado y suma (61.200 + 500)');
reset role;

-- 5. Pago de caja sobre el tope: por aprobar; la caja no queda en negativo.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_movimiento_tesoreria(json_build_object('direccion', 'sale', 'cuenta_id', :'caja', 'fecha', '2026-12-02',
  'monto', 1250, 'concepto_id', :'c_rep', 'centro_id', :'cc_man', 'referencia', 'Recibo 004512')::jsonb) as op_rep \gset
select pg_temp.verificar((select estado = 'por_aprobar' and aprobaciones_requeridas = 1 from public.tesoreria_operaciones where id = :'op_rep'),
                         'pago de Bs 1.250: por aprobar (una aprobación)');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_operacion_tesoreria(%L)', :'op_rep')) like 'Aprueban administración o gerencia%',
                         'tesorería no aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_operacion_tesoreria(%L)', :'op_rep')) like 'La caja «Caja Yacuiba 483» quedaría en negativo%',
                         'la caja no queda en negativo (900 − 1.250)');
reset role;
select pg_temp.verificar((select estado from public.tesoreria_operaciones where id = :'op_rep') = 'por_aprobar'
                     and not exists (select 1 from public.tesoreria_aprobaciones where operacion_id = :'op_rep'), 'la aprobación fallida no deja rastro');

-- 6. Reposición de caja: transferencia en la misma moneda, neutra.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_transferencia_tesoreria(json_build_object('cuenta_origen', :'bob', 'cuenta_destino', :'caja', 'fecha', '2026-12-02',
  'monto', 2000, 'referencia', 'Cheque 77')::jsonb) as op_rep_caja \gset
select pg_temp.verificar((select numero like 'TRF-%' and estado = 'por_aprobar' from public.tesoreria_operaciones where id = :'op_rep_caja')
                     and (select count(*) from public.tesoreria_movimientos m join public.conceptos_financieros c on c.id = m.concepto_id
                           where m.operacion_id = :'op_rep_caja' and c.clave_sistema = 'transferencia_propia') = 2,
                         'transferencia: dos líneas con el concepto neutro «Transferencia entre cuentas propias»');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_operacion_tesoreria(:'op_rep_caja') = 'confirmado', 'reposición aprobada');
select pg_temp.verificar(public.aprobar_operacion_tesoreria(:'op_rep') = 'confirmado', 'con la reposición, el pago de caja se aprueba');
select pg_temp.verificar(pg_temp.saldo(:'caja') = 1650 and pg_temp.saldo(:'bob') = 48000,
                         'caja 900 + 2.000 − 1.250 = 1.650; banco 50.000 − 2.000 = 48.000');
reset role;

-- 7. Cambio de moneda con comisión, en tránsito, ≥ Bs 100.000: dos aprobaciones y una del propietario.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_limites_tesoreria(json_build_object('una_aprobacion', 1000, 'dos_aprobaciones', 20000, 'propietario', 100000,
                                                          'propietarios', json_build_array(:'ger'))::jsonb);
select pg_temp.verificar(pg_temp.error_de('select public.guardar_limites_tesoreria(''{"una_aprobacion": 5000, "dos_aprobaciones": 2000, "propietario": 100000}'')') like 'Los límites van de menor a mayor%',
                         'los límites van de menor a mayor');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_limites_tesoreria(''{"una_aprobacion": 1, "dos_aprobaciones": 2, "propietario": 3}'')') like 'Los límites los cambian%',
                         'tesorería no cambia los límites');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_transferencia_tesoreria(%L)',
  json_build_object('cuenta_origen', :'usd', 'cuenta_destino', :'bob', 'fecha', '2026-12-08', 'monto', 20000, 'tc', 0.083, 'referencia', 'x'))) like '%parece invertido%',
  'un tipo de cambio invertido se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_transferencia_tesoreria(%L)',
  json_build_object('cuenta_origen', :'usd', 'cuenta_destino', :'bob', 'fecha', '2026-12-08', 'monto', 20000, 'tc', 13, 'referencia', 'x'))) like '%se aleja más de 3 %',
  'un tipo de cambio lejos del de referencia pide confirmarlo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_transferencia_tesoreria(%L)',
  json_build_object('cuenta_origen', :'usd', 'cuenta_destino', :'usd', 'fecha', '2026-12-08', 'monto', 20000, 'referencia', 'x'))) = 'Elija dos cuentas distintas.',
  'no se transfiere a la misma cuenta');
select public.registrar_transferencia_tesoreria(json_build_object('cuenta_origen', :'usd', 'cuenta_destino', :'bob', 'fecha', '2026-12-08',
  'monto', 20000, 'tc', 12.05, 'comision', 25, 'comision_en', 'origen', 'fecha_esperada', '2026-12-09', 'referencia', 'SWIFT 8890')::jsonb) as op_fx \gset
select pg_temp.verificar((select estado = 'por_aprobar' and aprobaciones_requeridas = 2 and requiere_propietario and equivalente_bs = 241000
                            from public.tesoreria_operaciones where id = :'op_fx')
                     and (select monto from public.tesoreria_movimientos where operacion_id = :'op_fx' and linea = 2) = 241000
                     and (select fecha_valor is null from public.tesoreria_movimientos where operacion_id = :'op_fx' and linea = 2),
                         'USD 20.000 × 12,05 = Bs 241.000; llega otro día (en tránsito); pide 2 aprobaciones y propietario');
reset role;
select pg_temp.como(:'ger2');
set role authenticated;
select pg_temp.verificar(public.aprobar_operacion_tesoreria(:'op_fx') = 'falta_otra', 'primera aprobación (gerencia, no propietario)');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_operacion_tesoreria(%L)', :'op_fx')) like 'Usted ya lo aprobó%', 'la misma persona no aprueba dos veces');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_operacion_tesoreria(%L)', :'op_fx')) like '%la última aprobación la da el propietario%',
                         'desde Bs 100.000 la segunda aprobación es del propietario');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_operacion_tesoreria(:'op_fx') = 'confirmado', 'el propietario completa la aprobación');
select pg_temp.verificar(pg_temp.saldo(:'usd') = 41675 and pg_temp.saldo(:'bob') = 48000
                     and (select transito_entra from public.tesoreria_saldos() where cuenta_id = :'bob') = 241000
                     and (select count(*) from public.tesoreria_transito()) = 1,
                         'sale USD 20.025 (con comisión); los Bs 241.000 están en tránsito y no suman en ninguna cuenta');
select public.marcar_llegada_tesoreria((select id from public.tesoreria_movimientos where operacion_id = :'op_fx' and linea = 2), date '2026-12-09');
select pg_temp.verificar(pg_temp.saldo(:'bob') = 289000 and (select count(*) from public.tesoreria_transito()) = 0,
                         'al marcar «Llegó» suman los Bs 241.000 (48.000 + 241.000)');
select pg_temp.verificar(pg_temp.error_de(format('select public.marcar_llegada_tesoreria(%L, %L)',
  (select id from public.tesoreria_movimientos where operacion_id = :'op_fx' and linea = 2), '2026-12-09')) = 'Ese movimiento no está en tránsito.',
  'no se marca dos veces la llegada');
reset role;

-- 8. Transferencia que no llegó: se revierte conservando la comisión.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_transferencia_tesoreria(json_build_object('cuenta_origen', :'bob', 'cuenta_destino', :'caja', 'fecha', '2026-12-10',
  'monto', 5000, 'comision', 10, 'fecha_esperada', '2026-12-11', 'referencia', 'Transf 55')::jsonb) as op_no \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_operacion_tesoreria(:'op_no');
select pg_temp.verificar(pg_temp.saldo(:'bob') = 283990, 'sale Bs 5.010 del banco (5.000 + 10 de comisión)');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_operacion_tesoreria(%L, %L)', :'op_no', 'No llegó a la caja')) like 'Anulan administración o gerencia%',
                         'tesorería no anula');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_operacion_tesoreria(%L, %L)', :'op_no', 'corto')) like 'Escriba el motivo%', 'anular pide motivo');
select public.anular_operacion_tesoreria(:'op_no', 'El banco devolvió la transferencia', date '2026-12-11', true) as rev_no \gset
select pg_temp.verificar(pg_temp.saldo(:'bob') = 288990 and pg_temp.saldo(:'caja') = 1650
                     and (select anulado from public.tesoreria_movimientos where operacion_id = :'op_no' and linea = 2)
                     and (select estado from public.tesoreria_operaciones where id = :'op_no') = 'anulado'
                     and (select numero like 'REV-%' and reversa_de = :'op_no' from public.tesoreria_operaciones where id = :'rev_no')
                     and (select count(*) from public.tesoreria_transito()) = 0,
                         'reversa: vuelven los Bs 5.000, la comisión queda, el tránsito queda sin efecto');
-- Anular el cobro manual: la reversa resta lo que había sumado.
select public.anular_operacion_tesoreria(:'op_cobro', 'Cobro registrado en la cuenta equivocada', date '2026-12-11') as rev_cobro \gset
select pg_temp.verificar(pg_temp.saldo(:'usd') = 41175, 'anular el cobro de USD 500 lo resta (reversa unida)');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_operacion_tesoreria(%L, %L)', :'op_cobro', 'Segunda anulación')) = 'Este movimiento ya no se puede anular.',
                         'no se anula dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_operacion_tesoreria(%L, %L)', :'rev_cobro', 'Anular la reversa')) like 'Una reversa no se anula%',
                         'una reversa no se anula');
reset role;

-- 9. Devolver con motivo: no suma nunca.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_movimiento_tesoreria(json_build_object('direccion', 'sale', 'cuenta_id', :'caja', 'fecha', '2026-12-10',
  'monto', 200, 'concepto_id', :'c_ofi', 'centro_id', :'cc_adm', 'referencia', 'Recibo 9')::jsonb) as op_dev \gset
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.rechazar_operacion_tesoreria(%L, %L)', :'op_dev', 'no')) like 'Escriba el motivo%', 'devolver pide motivo');
select public.rechazar_operacion_tesoreria(:'op_dev', 'El recibo dice Bs 120, no 200');
select pg_temp.verificar((select estado from public.tesoreria_operaciones where id = :'op_dev') = 'rechazado' and pg_temp.saldo(:'caja') = 1650
                     and (select pendiente_sale from public.tesoreria_saldos() where cuenta_id = :'caja') = 0, 'devuelto: no suma ni queda pendiente');
reset role;

-- 10. Un comprobante no se registra dos veces.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_movimiento_tesoreria(json_build_object('direccion', 'sale', 'cuenta_id', :'bob', 'fecha', '2026-12-10', 'monto', 300,
  'concepto_id', :'c_ofi', 'centro_id', :'cc_adm', 'comprobante_ruta', 'mov/2026/a.pdf', 'comprobante_sha256', repeat('a', 64))::jsonb) as op_comp \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_movimiento_tesoreria(%L)',
  json_build_object('direccion', 'sale', 'cuenta_id', :'bob', 'fecha', '2026-12-10', 'monto', 300, 'concepto_id', :'c_ofi', 'centro_id', :'cc_adm',
                    'comprobante_ruta', 'mov/2026/b.pdf', 'comprobante_sha256', repeat('a', 64)))) = 'Ese comprobante ya está registrado en el libro.',
  'el mismo comprobante no se registra dos veces');

-- 11. Lecturas del panel.
select pg_temp.verificar((select count(*) from public.tesoreria_pendientes()) = 1
                     and (select not puede_revisar and es_mio from public.tesoreria_pendientes() where operacion_id = :'op_comp'),
                         'pendientes: quien registró ve lo suyo sin poder revisarlo');
select pg_temp.verificar((select count(*) from public.libro_cuenta(:'usd', date '2026-12-01', date '2026-12-31')) = 4
                     and (select max(saldo_anterior) from public.libro_cuenta(:'usd', date '2026-12-01', date '2026-12-31')) = 61200
                     and (select count(*) from public.libro_cuenta(:'usd', date '2026-12-01', date '2026-12-31') where cuenta) = 4
                     and (select reversa_numero from public.libro_cuenta(:'usd', date '2026-12-01', date '2026-12-01') where operacion_id = :'op_cobro') like 'REV-%',
                         'libro de la cuenta USD: cobro, reversa, cambio y comisión, con saldo anterior');
select pg_temp.verificar((select contraparte from public.libro_cuenta(:'usd', date '2026-12-08', date '2026-12-08') where direccion = 'sale' and monto = 20000) = 'Banco Unión 483 · Bs',
                         'la transferencia muestra la otra cuenta');
-- Una cuenta con movimientos no cambia de moneda.
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Fortaleza 483","moneda":"BOB","ultimos4":"1111","uso":"cobros"}') as fort \gset
select public.registrar_movimiento_tesoreria(json_build_object('direccion', 'entra', 'cuenta_id', :'fort', 'fecha', '2026-12-10', 'monto', 100,
  'concepto_id', :'c_otros', 'centro_id', :'cc_adm', 'referencia', 'Dep 1')::jsonb) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(%L, %L)', :'fort',
  '{"nombre":"Fortaleza 483","moneda":"USD","ultimos4":"1111"}')) like '%ya tiene movimientos en el libro%', 'una cuenta con movimientos no cambia de moneda');
reset role;

-- 12. Bitácora.
select pg_temp.verificar((select count(*) from public.tesoreria_bitacora where entidad = 'operacion' and accion = 'aprobar') >= 5
                     and exists (select 1 from public.tesoreria_bitacora where entidad = 'operacion' and accion = 'anular')
                     and exists (select 1 from public.tesoreria_bitacora where entidad = 'operacion' and accion = 'llego')
                     and exists (select 1 from public.tesoreria_bitacora where entidad = 'limites'), 'bitácora de registrar, aprobar, llegar, anular y límites');
rollback;
