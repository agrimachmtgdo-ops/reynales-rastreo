-- ERP · E2b (20280203000100): Cobranzas, Acopio y Estiba llegan solos al libro de tesorería.
-- Cuenta elegida al registrar (y su validación), por revisar / visto bueno / confirmado, anulación en el módulo
-- (retiro o reversa), bloqueo desde Tesorería, caja sin saldo, pagos sin cuenta, reclasificar y enlaces.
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
insert into auth.users (email) values ('tes484@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes484b@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger484@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com484@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
delete from public.tipos_cambio where fecha between date '2026-11-01' and date '2026-12-31';
insert into public.tipos_cambio (fecha, bs_por_usd) values (date '2026-11-01', 12.05);

-- 1. Estructura y permisos.
select pg_temp.verificar((select count(*) from public.conceptos_financieros
                           where clave_sistema in ('cobro_exportacion', 'cobro_nacional', 'materia_prima_mani', 'estiba')) = 4,
                         '4 conceptos nuevos del sistema');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.tesoreria_retirar_modulo(text,text,text)', 'execute')
                     and not has_function_privilege('authenticated', 'public.tesoreria_hecho_modulo(text,text,text,uuid,date,numeric,uuid,uuid,uuid,text,text,text,smallint,uuid,uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.registrar_pago_acopio_libro(jsonb)', 'execute')
                     and has_function_privilege('authenticated', 'public.asignar_cuenta_pago_tesoreria(text,uuid,uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.tesoreria_pagos_sin_cuenta()', 'execute')
                     and not has_table_privilege('authenticated', 'public.pagos_acopio', 'update'), 'permisos de E2b');

-- 2. Corte de prueba (30-nov), cuentas y saldos iniciales.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(date '2026-11-30');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Towerbank 484","moneda":"USD","ultimos4":"4410","uso":"cobros"}') as usd \gset
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco Unión 484","moneda":"BOB","ultimos4":"5997","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja Yacuiba 484","moneda":"BOB","fondo_fijo":3000}') as caja \gset
select public.cargar_saldo_apertura(:'usd', 61200, 'Extracto al 30-nov') \gset
select public.cargar_saldo_apertura(:'bob', 50000, 'Extracto al 30-nov') \gset
select public.cargar_saldo_apertura(:'caja', 900, 'Arqueo del 30-nov') \gset
select pg_temp.verificar((select count(*) from public.cuentas_para_pagos()) >= 3, 'tesorería ve las cuentas para pagar');
reset role;
create function pg_temp.saldo(c uuid) returns numeric language sql as $$ select saldo from public.tesoreria_saldos() where cuenta_id = c $$;
grant execute on function pg_temp.saldo(uuid) to authenticated;
create function pg_temp.hecho(o text, r text) returns public.tesoreria_operaciones language sql as $$
  select * from public.tesoreria_operaciones where origen = o and origen_ref = r $$;

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.cuentas_para_pagos()') is not null,
                         'el comercial no ve las cuentas para pagar');
reset role;

-- Datos de los módulos.
insert into public.proveedores (codigo, nombre) values ('P484', 'Juan Mamani 484') returning id as prov \gset
insert into public.cuadrillas (nombre, jefe) values ('Flores 484', 'Pedro Flores') returning id as cua \gset
insert into public.clientes (razon_social, pais) values ('Molicentro 484', 'PE') returning id as cli_pe \gset
insert into public.clientes (razon_social, pais) values ('Cari 484', 'BO') returning id as cli_bo \gset

-- 3. Acopio: la cuenta elegida y su validación.
select pg_temp.como(:'tes');
select pg_temp.verificar(pg_temp.error_de(format(
  $q$select set_config('tesoreria.cuenta_pago', %L, true); insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, registrado_por) values (98401, 'pago', %L, date '2026-12-05', 'BOB', 100000, 'efectivo', %L)$q$,
  :'bob', :'prov', :'tes')) like '%efectivo sale de una caja%', 'efectivo no sale de un banco');
select pg_temp.verificar(pg_temp.error_de(format(
  $q$select set_config('tesoreria.cuenta_pago', %L, true); insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, registrado_por) values (98402, 'pago', %L, date '2026-12-05', 'BOB', 100000, 'transferencia', %L)$q$,
  :'caja', :'prov', :'tes')) like '%pasa por un banco%', 'una transferencia no sale de una caja');
select pg_temp.verificar(pg_temp.error_de(format(
  $q$select set_config('tesoreria.cuenta_pago', %L, true); insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, registrado_por) values (98403, 'pago', %L, date '2026-12-05', 'USD', 100000, 'transferencia', %L)$q$,
  :'bob', :'prov', :'tes')) like '%misma moneda%', 'la cuenta debe ser de la moneda del pago');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_pago_acopio_libro(%L)',
  json_build_object('tipo', 'anticipo', 'proveedor_id', :'prov', 'fecha', '2026-12-05', 'moneda', 'BOB', 'monto', '100', 'medio', 'transferencia', 'referencia', 'x')))
  like '%Elija de qué cuenta o caja sale%', 'el formulario de Acopio exige la cuenta después del corte');
reset role;

-- 4. Pago de acopio: por revisar, concepto y centro automáticos; no suma hasta revisarlo.
select set_config('tesoreria.cuenta_pago', :'bob', false);
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, registrado_por)
values (98410, 'pago', :'prov', date '2026-12-05', 'BOB', 1840000, 'transferencia', '88231', :'tes') returning id as pago \gset
select set_config('tesoreria.cuenta_pago', '', false);
select (pg_temp.hecho('acopio', 'pago:' || :'pago')).id as op_pago \gset
select pg_temp.verificar((select estado = 'por_revisar' and equivalente_bs = 18400 and tercero_id is not null and registrado_por = :'tes'
                            from public.tesoreria_operaciones where id = :'op_pago'), 'el pago de acopio llega por revisar, con tercero');
select pg_temp.verificar((select m.direccion = 'sale' and m.cuenta_id = :'bob' and m.monto = 18400 and k.clave_sistema = 'materia_prima_mani'
                                 and c.codigo = 'MON-003'
                            from public.tesoreria_movimientos m join public.conceptos_financieros k on k.id = m.concepto_id
                            left join public.centros_costo c on c.id = m.centro_id where m.operacion_id = :'op_pago'),
                         'sale del banco elegido: materia prima maní, MON-003');
select pg_temp.verificar((select cuenta_id = :'bob' from public.pagos_acopio where id = :'pago'), 'el pago guarda su cuenta');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.saldo(:'bob') = 50000, 'por revisar no suma');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_operacion_tesoreria(%L)', :'op_pago')) like '%otra persona%',
                         'quien registró en Acopio no lo revisa en Tesorería');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select public.revisar_operacion_tesoreria(:'op_pago');
select pg_temp.verificar(pg_temp.saldo(:'bob') = 31600, 'revisado: sale del saldo (50.000 − 18.400)');
reset role;

-- 5. Desde Tesorería no se anula ni se devuelve lo que viene de un módulo.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_operacion_tesoreria(%L, %L)', :'op_pago', 'No corresponde este pago'))
                         like '%viene de Acopio%', 'Tesorería no anula un pago de Acopio');
reset role;

-- 6. Se anula en Acopio: el libro registra la reversa y el saldo vuelve.
select pg_temp.como(:'ger');
update public.pagos_acopio set anulado_en = now(), anulado_por = :'ger', anulado_motivo = 'Monto equivocado' where id = :'pago';
select pg_temp.verificar((select estado = 'anulado' and motivo_anulacion like 'Anulado en Acopio: Monto equivocado%'
                            from public.tesoreria_operaciones where id = :'op_pago')
                     and exists (select 1 from public.tesoreria_operaciones where reversa_de = :'op_pago' and estado = 'confirmado' and origen = 'acopio'),
                         'anulado en Acopio: el original queda anulado con su reversa');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.saldo(:'bob') = 50000, 'con la reversa el saldo vuelve a 50.000');
reset role;

-- 7. Anticipo de acopio grande sin liquidación: visto bueno de gerencia (no de quien lo registró).
select set_config('tesoreria.cuenta_pago', :'bob', false);
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, registrado_por)
values (98411, 'anticipo', :'prov', date '2026-12-06', 'BOB', 4500000, 'transferencia', '88232', :'tes') returning id as ant_ac \gset
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, registrado_por)
values (98412, 'anticipo', :'prov', date '2026-12-06', 'BOB', 500000, 'transferencia', '88233', :'tes') returning id as ant_ac2 \gset
select set_config('tesoreria.cuenta_pago', '', false);
select (pg_temp.hecho('acopio', 'pago:' || :'ant_ac')).id as op_ant \gset
select pg_temp.verificar((select estado = 'por_aprobar' and aprobaciones_requeridas = 1 from public.tesoreria_operaciones where id = :'op_ant')
                     and (pg_temp.hecho('acopio', 'pago:' || :'ant_ac2')).estado = 'por_revisar',
                         'anticipo de Bs 45.000 pide visto bueno; uno de Bs 5.000 solo revisión');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_operacion_tesoreria(:'op_ant') = 'confirmado', 'gerencia da el visto bueno: confirmado');
select pg_temp.verificar(pg_temp.saldo(:'bob') = 5000, 'sale del saldo (50.000 − 45.000)');
reset role;
-- Un anticipo pendiente anulado en Acopio queda sin efecto (sin reversa).
update public.pagos_acopio set anulado_en = now(), anulado_por = :'ger', anulado_motivo = 'Se registró dos veces' where id = :'ant_ac2';
select pg_temp.verificar((pg_temp.hecho('acopio', 'pago:' || :'ant_ac2')).estado = 'rechazado'
                     and not exists (select 1 from public.tesoreria_operaciones where reversa_de = (pg_temp.hecho('acopio', 'pago:' || :'ant_ac2')).id),
                         'pendiente anulado en el módulo: queda sin efecto, sin reversa');

-- 8. Estiba: pago de la semana en efectivo desde una caja sin saldo suficiente.
select pg_temp.como(:'ger');
select set_config('tesoreria.cuenta_pago', :'caja', false);
insert into public.pagos_estiba (semana, cuadrilla_id, total_bs, detalle, pagada_por, numero, fecha_pago, medio)
values (date '2026-11-30', :'cua', 3480, '{}'::jsonb, :'ger', 'EST-484-0001', date '2026-12-07', 'efectivo') returning id as pest \gset
select set_config('tesoreria.cuenta_pago', '', false);
select (pg_temp.hecho('estiba', 'pago:' || :'pest')).id as op_est \gset
select pg_temp.verificar((select o.estado = 'por_revisar' and k.clave_sistema = 'estiba' and c.codigo = 'LOG-001' and m.cuenta_id = :'caja'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id
                            join public.conceptos_financieros k on k.id = m.concepto_id left join public.centros_costo c on c.id = m.centro_id
                           where o.id = :'op_est'), 'pago de estiba: por revisar, concepto estiba, LOG-001, desde la caja');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_operacion_tesoreria(%L)', :'op_est')) like '%quedaría en negativo%',
                         'la caja no alcanza: no se confirma');
select pg_temp.verificar((pg_temp.hecho('estiba', 'pago:' || :'pest')).estado = 'por_revisar', 'sigue por revisar');
-- Al revisar, Tesorería corrige concepto y centro (egreso con egreso).
select id as c_rep from public.conceptos_financieros where nombre = 'Repuestos y mantenimiento' \gset
select id as c_otros from public.conceptos_financieros where nombre = 'Otros ingresos' \gset
select id as cc_man from public.centros_costo where codigo = 'MAN-001' \gset
select movimiento_id as mov_est from public.tesoreria_origenes(array[:'op_est'::uuid]) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.reclasificar_movimiento_tesoreria(%L, %L, null)', :'mov_est', :'c_otros'))
                         like '%egreso%', 'una salida no lleva concepto de ingreso');
select public.reclasificar_movimiento_tesoreria(:'mov_est', :'c_rep', :'cc_man');
select pg_temp.verificar((select concepto_id = :'c_rep' and centro_id = :'cc_man' from public.tesoreria_movimientos where id = :'mov_est'),
                         'Tesorería corrige concepto y centro al revisar');
select pg_temp.verificar((select ruta like '/almacen/estiba/cuadrilla/%' from public.tesoreria_origenes(array[:'op_est'::uuid])),
                         'enlace al módulo de origen');
reset role;

-- 9. Estiba: un anticipo «por aprobar» llega al libro solo al aprobarse.
select pg_temp.como(:'ger');
select set_config('tesoreria.cuenta_pago', :'bob', false);
insert into public.anticipos_estiba (numero, semana, cuadrilla_id, fecha, monto_bs, medio, recibio, recibio_ci, creado_por, por_aprobar)
values ('ANT-484-0001', date '2026-12-07', :'cua', date '2026-12-08', 1500, 'transferencia', 'Pedro Flores', '123', :'ger', true)
returning id as ant_es \gset
select set_config('tesoreria.cuenta_pago', '', false);
select pg_temp.verificar((pg_temp.hecho('estiba', 'anticipo:' || :'ant_es')).id is null, 'anticipo por aprobar: todavía no está en el libro');
update public.anticipos_estiba set aprobado_en = now(), aprobado_por = :'ger' where id = :'ant_es';
select pg_temp.verificar((pg_temp.hecho('estiba', 'anticipo:' || :'ant_es')).estado = 'por_revisar', 'aprobado en Estiba: llega por revisar');

-- 10. Cobranzas: entra confirmado al confirmarse en el banco, por lo que llegó; rechazo posterior = reversa.
select pg_temp.como(:'tes');
insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, registrado_por)
values (:'cli_pe', :'usd', date '2026-12-05', 'USD', 72500, 12.05, 'transferencia', 'declarado', :'com') returning id as abo \gset
select pg_temp.verificar((pg_temp.hecho('cobranzas', 'abono:' || :'abo')).id is null, 'declarado: no entra al libro');
update public.cxc_abonos set estado = 'confirmado', monto = 72465, monto_declarado = 72500, confirmado_por = :'tes', confirmado_en = now()
 where id = :'abo';
select (pg_temp.hecho('cobranzas', 'abono:' || :'abo')).id as op_abo \gset
select pg_temp.verificar((select o.estado = 'confirmado' and o.revisado_por = :'tes' and m.monto = 72465 and m.direccion = 'entra'
                                 and k.clave_sistema = 'cobro_exportacion'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id
                            join public.conceptos_financieros k on k.id = m.concepto_id where o.id = :'op_abo'),
                         'confirmado en el banco: entra confirmado por USD 72.465 como cobro de exportación');
set role authenticated;
select pg_temp.verificar(pg_temp.saldo(:'usd') = 61200 + 72465, 'suma al saldo en dólares');
reset role;
update public.cxc_abonos set estado = 'rechazado', rechazado_motivo = 'No estaba en el extracto', rechazado_por = :'tes', rechazado_en = now()
 where id = :'abo';
select pg_temp.verificar((select estado = 'anulado' from public.tesoreria_operaciones where id = :'op_abo')
                     and exists (select 1 from public.tesoreria_operaciones where reversa_de = :'op_abo'), 'rechazado después: reversa');
set role authenticated;
select pg_temp.verificar(pg_temp.saldo(:'usd') = 61200, 'el saldo en dólares vuelve');
reset role;
-- Cliente de Bolivia = venta nacional; saldo inicial de Cobranzas y fechas hasta el corte no entran.
insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, registrado_por, confirmado_por, confirmado_en)
values (:'cli_bo', :'bob', date '2026-12-08', 'BOB', 5000, 12.05, 'transferencia', 'confirmado', :'com', :'tes', now()) returning id as abo_bo \gset
insert into public.cxc_abonos (cliente_id, cuenta_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, registrado_por)
values (:'cli_bo', :'bob', date '2026-11-20', 'BOB', 700, 12.05, 'transferencia', 'confirmado', :'com') returning id as abo_viejo \gset
insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, origen, registrado_por)
values (:'cli_bo', date '2026-12-08', 'BOB', 900, 12.05, 'otro', 'confirmado', 'saldo_inicial', :'tes') returning id as abo_ini \gset
select pg_temp.verificar((select k.clave_sistema = 'cobro_nacional' from public.tesoreria_movimientos m
                            join public.conceptos_financieros k on k.id = m.concepto_id
                           where m.operacion_id = (pg_temp.hecho('cobranzas', 'abono:' || :'abo_bo')).id), 'cliente de Bolivia: venta nacional');
select pg_temp.verificar((pg_temp.hecho('cobranzas', 'abono:' || :'abo_viejo')).id is null
                     and (pg_temp.hecho('cobranzas', 'abono:' || :'abo_ini')).id is null, 'hasta el corte y saldo inicial: no entran');

-- 11. Pagos sin cuenta: se ven en Tesorería y entran al libro al asignar la cuenta.
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, registrado_por)
values (98413, 'pago', :'prov', date '2026-12-09', 'BOB', 120000, 'transferencia', '88234', :'tes') returning id as sin \gset
select pg_temp.verificar((pg_temp.hecho('acopio', 'pago:' || :'sin')).id is null, 'sin cuenta: no entra al libro');
select pg_temp.como(:'tes2');
set role authenticated;
select pg_temp.verificar(exists (select 1 from public.tesoreria_pagos_sin_cuenta() where id = :'sin' and monto = 1200),
                         'aparece en «Pagos sin cuenta»');
select public.asignar_cuenta_pago_tesoreria('acopio', :'sin', :'bob');
select pg_temp.verificar((pg_temp.hecho('acopio', 'pago:' || :'sin')).estado = 'por_revisar'
                     and not exists (select 1 from public.tesoreria_pagos_sin_cuenta() where id = :'sin'),
                         'con la cuenta asignada entra al libro por revisar');
select pg_temp.verificar(pg_temp.error_de(format('select public.asignar_cuenta_pago_tesoreria(%L, %L, %L)', 'acopio', :'sin', :'bob'))
                         like '%ya no espera cuenta%', 'no se asigna dos veces');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.pagos_acopio set cuenta_id = %L where id = %L', :'caja', :'sin'))
                         like '%ya tiene cuenta%', 'la cuenta de un pago no se cambia');

-- 12. El comercial no ve los pagos sin cuenta.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.tesoreria_pagos_sin_cuenta()') is not null, 'el comercial no ve pagos sin cuenta');
reset role;

rollback;
