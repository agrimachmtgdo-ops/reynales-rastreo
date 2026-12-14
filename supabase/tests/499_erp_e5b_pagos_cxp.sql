-- ERP · E5b (20280208000100): propuesta de pagos y pago agrupado de cuentas por pagar (un pago y un hecho del libro
-- por tercero, pago parcial, disputa, moneda, bancarización, retención al SIN, anulación con reversa).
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
insert into auth.users (email) values ('tes499@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes2499@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('adm499@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger499@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
delete from public.tipos_cambio where fecha >= current_date - 90;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 90, 6.96);
update public.configuracion set valor = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb where clave = 'tesoreria_limites';
update public.configuracion set valor = '[]'::jsonb where clave = 'tesoreria_propietarios';
insert into public.terceros (nombre, documento) values ('Repuestos 499', '4990001') returning id as pa \gset
insert into public.terceros (nombre, documento) values ('Fletes 499', '4990002') returning id as pb \gset
insert into public.terceros (nombre) values ('Campesino 499') returning id as pc \gset
select id as egr from public.conceptos_financieros where nombre = 'Repuestos y mantenimiento' \gset
select id as ofi from public.conceptos_financieros where nombre = 'Gastos de oficina y varios' \gset
select id as cen from public.centros_costo where codigo = 'MAN-001' \gset
select id as cen2 from public.centros_costo where codigo = 'ADM-001' \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.cxp_pagos'::regclass, 'public.cxp_aplicaciones'::regclass)),
                         'RLS en las tablas nuevas');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.pagar_cuotas_cxp(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.pagar_cuotas_cxp(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxp_pagado_cuota(uuid)', 'execute')
                     and not has_table_privilege('authenticated', 'public.cxp_pagos', 'insert')
                     and exists (select 1 from public.conceptos_financieros where clave_sistema = 'retenciones_sin'), 'permisos de E5b');

-- 2. Corte de prueba hace 30 días; cuentas.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(current_date - 30);
select public.guardar_retencion_cxp('{"tipo": "bienes", "validada": true, "iue": 5, "it": 3, "nota": "Validada por el contador (prueba 499)"}');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco 499","moneda":"BOB","ultimos4":"4990","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco USD 499","moneda":"USD","ultimos4":"4991","uso":"cobros_pagos"}') as usd \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja 499","moneda":"BOB","fondo_fijo":3000}') as caja \gset

-- 3. Deudas: A dos documentos (800 y 600, conceptos distintos), B uno de 900 en disputa luego, C con retención, A de 60.000 (banco).
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pa', 'tipo', 'factura', 'numero_proveedor', 'A1', 'fecha', current_date - 10,
  'moneda', 'BOB', 'monto', 800, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 800, 'vence', current_date)))) as da1 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pa', 'tipo', 'factura', 'numero_proveedor', 'A2', 'fecha', current_date - 5,
  'moneda', 'BOB', 'monto', 600, 'concepto_id', :'ofi', 'centro_id', :'cen2', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 600, 'vence', current_date + 5)))) as da2 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pb', 'tipo', 'recibo', 'numero_proveedor', 'B1', 'fecha', current_date - 5,
  'moneda', 'BOB', 'monto', 900, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 900, 'vence', current_date + 5)))) as db1 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pc', 'tipo', 'otro', 'fecha', current_date - 5,
  'moneda', 'BOB', 'monto', 500, 'concepto_id', :'egr', 'centro_id', :'cen', 'retencion_tipo', 'bienes',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 460, 'vence', current_date)))) as dc1 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pa', 'tipo', 'factura', 'numero_proveedor', 'A3', 'fecha', current_date - 5,
  'moneda', 'BOB', 'monto', 60000, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 60000, 'vence', current_date + 20)))) as da3 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pb', 'tipo', 'factura', 'numero_proveedor', 'B2', 'fecha', current_date - 5,
  'moneda', 'USD', 'monto', 100, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 100, 'vence', current_date + 20)))) as db2 \gset
select id as qa1 from public.cxp_cuotas where documento_id = :'da1' \gset
select id as qa2 from public.cxp_cuotas where documento_id = :'da2' \gset
select id as qb1 from public.cxp_cuotas where documento_id = :'db1' \gset
select id as qc1 from public.cxp_cuotas where documento_id = :'dc1' and destino = 'proveedor' \gset
select id as qcr from public.cxp_cuotas where documento_id = :'dc1' and destino = 'retencion' \gset
select id as qa3 from public.cxp_cuotas where documento_id = :'da3' \gset
select id as qb2 from public.cxp_cuotas where documento_id = :'db2' \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_documento_cxp(:'da3');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.aprobar_documento_cxp(:'da3');
reset role;

-- 4. Validaciones.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-usd', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 800))))$q$, :'usd', :'qa1')) like '%pague con una cuenta de la misma moneda%',
                         'moneda distinta: no');
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-mas', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 801))))$q$, :'bob', :'qa1')) like '%no se paga más que eso%',
                         'no se paga más que el saldo');
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-caja', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 800))))$q$, :'caja', :'qa1')) like '%pasa por un banco%',
                         'transferencia no sale de una caja');
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-banc', 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 1000))))$q$, :'caja', :'qa3')) like '%se paga por banco (bancarización)%',
                         'bancarizado no en efectivo');
select public.disputa_documento_cxp(:'db1', true, 'El recibo no coincide con lo entregado');
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-disp', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 900))))$q$, :'bob', :'qb1')) like '%está en disputa%',
                         'en disputa no se paga');
select pg_temp.verificar(pg_temp.error_de(format($q$select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-fut', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date + 1, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 800))))$q$, :'bob', :'qa1')) like '%no puede ser futura%',
                         'fecha futura no');

-- 5. Pago agrupado: A (cuota 800 completa + 300 de la de 600), C (460 al proveedor) y la retención de C (40 al SIN).
create temp table pagos499 as
select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-lote1', 'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date,
  'referencia', 'TRX 499', 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', :'qa1', 'monto', 800), jsonb_build_object('cuota_id', :'qa2', 'monto', 300),
                                                         jsonb_build_object('cuota_id', :'qc1', 'monto', 460), jsonb_build_object('cuota_id', :'qcr', 'monto', 40))));
select pg_temp.verificar((select count(*) = 3 from pagos499), 'tres pagos: A, C y la retención de C');
select pg_temp.verificar((select monto = 1100 from public.cxp_pagos where lote = 'k499-lote1' and tercero_id = :'pa'), 'A recibe 1.100 en un solo pago');
select pg_temp.verificar((select count(*) = 3 and bool_and(estado = 'por_revisar' and origen = 'cxp') from public.tesoreria_operaciones o
                           where o.id in (select operacion_id from pagos499)), 'tres hechos en el libro, por revisar');
select pg_temp.verificar((select count(*) = 2 and sum(m.monto) = 1100 from public.tesoreria_movimientos m
                           join public.cxp_pagos p on p.operacion_id = m.operacion_id where p.lote = 'k499-lote1' and p.tercero_id = :'pa'),
                         'el hecho de A tiene 2 líneas (un concepto cada una) que suman 1.100');
select pg_temp.verificar((select k.clave_sistema = 'retenciones_sin' from public.tesoreria_movimientos m
                           join public.cxp_pagos p on p.operacion_id = m.operacion_id
                           join public.conceptos_financieros k on k.id = m.concepto_id where p.lote = 'k499-lote1' and p.destino = 'retencion'),
                         'la retención sale con el concepto «Retenciones pagadas al SIN»');
select pg_temp.verificar(not exists (select 1 from public.cxp_cuotas_saldo(current_date, :'pa') where cuota_id = :'qa1')
                     and (select saldo = 300 from public.cxp_cuotas_saldo(current_date, :'pa') where cuota_id = :'qa2'),
                         'cuota pagada sale de la deuda; la parcial queda con 300');
select pg_temp.verificar((select count(*) = 3 from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-lote1', 'cuenta_id', :'bob', 'medio', 'transferencia',
                            'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', :'qa1', 'monto', 800)))))
                     and (select count(*) = 3 from public.cxp_pagos where lote = 'k499-lote1'), 'el mismo envío dos veces no paga dos veces');

-- 6. Desde Tesorería no se devuelve; la revisión la hace otra persona y confirma.
select operacion_id as opa from public.cxp_pagos where lote = 'k499-lote1' and tercero_id = :'pa' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_operacion_tesoreria(%L)', :'opa')) like 'Lo revisa otra persona%', 'quien pagó no revisa');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.rechazar_operacion_tesoreria(%L, %L)', :'opa', 'No está en el extracto del banco')) like '%Tesorería → Por pagar%',
                         'desde el libro no se devuelve: se anula en Por pagar');
select public.revisar_operacion_tesoreria(:'opa');
select pg_temp.verificar((select estado = 'confirmado' from public.tesoreria_operaciones where id = :'opa'), 'otra persona confirma');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_pago_cxp(id, %L) from public.cxp_pagos where lote = %L and tercero_id = %L', 'Se pagó a la cuenta equivocada', 'k499-lote1', :'pa')) like 'Anulan administración o gerencia%',
                         'tesorería no anula un pago ya confirmado');
reset role;

-- 7. Anular: confirmado → reversa; pendiente → sin efecto. La deuda vuelve.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_documento_cxp(%L, %L)', :'da1', 'No corresponde este documento')) like '%ya tiene pagos%',
                         'un documento con pagos no se anula');
select public.anular_pago_cxp(id, 'Se pagó a la cuenta equivocada') from public.cxp_pagos where lote = 'k499-lote1' and tercero_id = :'pa';
select pg_temp.verificar((select estado = 'anulado' from public.tesoreria_operaciones where id = :'opa')
                     and exists (select 1 from public.tesoreria_operaciones where reversa_de = :'opa' and estado = 'confirmado'), 'confirmado: queda una reversa');
select pg_temp.verificar((select saldo = 800 from public.cxp_cuotas_saldo(current_date, :'pa') where cuota_id = :'qa1')
                     and (select saldo = 600 from public.cxp_cuotas_saldo(current_date, :'pa') where cuota_id = :'qa2'), 'la deuda de A vuelve entera');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select operacion_id as opc from public.cxp_pagos where lote = 'k499-lote1' and tercero_id = :'pc' and destino = 'proveedor' \gset
select public.anular_pago_cxp(id, 'El campesino pidió cobrar en efectivo') from public.cxp_pagos where lote = 'k499-lote1' and tercero_id = :'pc' and destino = 'proveedor';
select pg_temp.verificar((select estado = 'rechazado' from public.tesoreria_operaciones where id = :'opc'), 'pendiente: queda sin efecto');
select pg_temp.verificar((select count(*) = 1 from public.cxp_pagos_lista(current_date - 1) where estado = 'vigente' and destino = 'retencion'), 'lista de pagos: la retención sigue vigente');

-- 8. Efectivo desde caja (sin bancarizar) y USD desde la cuenta en dólares.
select public.cargar_saldo_apertura(:'caja', 2000, 'Arqueo al corte (prueba 499)') \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.revisar_saldo_apertura(id) from public.saldos_apertura where cuenta_id = :'caja' and vigente;
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-lote2', 'cuenta_id', :'caja', 'medio', 'efectivo',
                            'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', :'qc1', 'monto', 460))))), 'efectivo desde la caja');
select pg_temp.verificar((select count(*) = 1 from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-lote3', 'cuenta_id', :'usd', 'medio', 'transferencia',
                            'fecha', current_date, 'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', :'qb2', 'monto', 100))))), 'USD desde la cuenta en dólares');

-- 9. Antes del corte (hace 31 días): rebaja la deuda, no entra al libro.
create temp table pagos499b as
select * from public.pagar_cuotas_cxp(jsonb_build_object('clave', 'k499-lote4', 'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date - 31,
  'cuotas', jsonb_build_array(jsonb_build_object('cuota_id', :'qa1', 'monto', 800))));
select pg_temp.verificar((select operacion_id is null from pagos499b)
                     and not exists (select 1 from public.cxp_cuotas_saldo(current_date, :'pa') where cuota_id = :'qa1'), 'hasta el corte: paga la deuda sin tocar el libro');
reset role;

-- 10. Bitácora.
select pg_temp.verificar((select count(*) >= 6 from public.tesoreria_bitacora where entidad = 'cxp_pago'), 'bitácora de pagos');

rollback;
