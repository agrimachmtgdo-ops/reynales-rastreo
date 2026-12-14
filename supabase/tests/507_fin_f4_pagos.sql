-- Finanzas · F4 (20280224000100): propuesta de pagos semanal con firmas.
-- Firma según el total (gerencia desde Bs 20.000, propietario desde Bs 100.000), facturas directas aprobadas por la
-- firma, control de cambio de cuenta bancaria (anula firmas), bancarización, pago por Por pagar y anulación.
-- Todo dentro de una transacción que se deshace.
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
insert into auth.users (email) values ('tes507@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes2507@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger507@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('pro507@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('log507@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'ger', :'pro');
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.tipos_cambio where fecha >= current_date - 90;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 90, 6.96);
update public.configuracion set valor = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb where clave = 'tesoreria_limites';
delete from public.configuracion where clave = 'tesoreria_propietarios';
insert into public.configuracion (clave, valor) values ('tesoreria_propietarios', jsonb_build_array(:'pro'::text));
insert into public.terceros (nombre, documento) values ('Repuestos 507', '5070001') returning id as ta \gset
insert into public.terceros (nombre, documento) values ('Servicio 507', '5070002') returning id as tb \gset
select id as egr from public.conceptos_financieros where nombre = 'Repuestos y mantenimiento' \gset
select id as cen from public.centros_costo where codigo = 'MAN-001' \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.propuestas_pago'::regclass,
                           'public.propuesta_lineas'::regclass, 'public.propuesta_firmas'::regclass, 'public.terceros_cuentas'::regclass)),
                         'RLS en las tablas de F4');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.propuestas_pago', 'insert')
                     and not has_table_privilege('authenticated', 'public.terceros_cuentas', 'update')
                     and not has_function_privilege('anon', 'public.fin_propuesta_crear(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.fin_propuesta_anular_firmas(uuid,text)', 'execute')
                     and has_function_privilege('authenticated', 'public.fin_propuesta_pagar(uuid,jsonb)', 'execute'),
                         'solo se escribe por las funciones');

-- 2. Corte, cuentas propias y deudas.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(current_date - 30);
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco 507","moneda":"BOB","ultimos4":"5070","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja 507","moneda":"BOB","fondo_fijo":3000}') as caja \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'ta', 'tipo', 'factura', 'numero_proveedor', 'A1', 'fecha', current_date - 3,
  'moneda', 'BOB', 'monto', 800, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 800, 'vence', current_date)))) as da1 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'tb', 'tipo', 'factura', 'numero_proveedor', 'B1', 'fecha', current_date - 3,
  'moneda', 'BOB', 'monto', 5000, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 5000, 'vence', current_date + 3)))) as db1 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'ta', 'tipo', 'factura', 'numero_proveedor', 'A2', 'fecha', current_date - 3,
  'moneda', 'BOB', 'monto', 60000, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 60000, 'vence', current_date + 5)))) as da2 \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'ta', 'tipo', 'factura', 'numero_proveedor', 'A3', 'fecha', current_date - 3,
  'moneda', 'BOB', 'monto', 120000, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 120000, 'vence', current_date + 20)))) as da3 \gset
select id as qa1 from public.cxp_cuotas where documento_id = :'da1' \gset
select id as qb1 from public.cxp_cuotas where documento_id = :'db1' \gset
select id as qa2 from public.cxp_cuotas where documento_id = :'da2' \gset
select id as qa3 from public.cxp_cuotas where documento_id = :'da3' \gset
select pg_temp.verificar((select count(*) = 3 and count(*) filter (where estado_documento = 'por_aprobar') = 2 and bool_and(cuenta is null)
                            from public.fin_pagables(current_date + 6) where tercero_id in (:'ta', :'tb')),
                         'pagables de la semana: 3 cuotas (2 facturas directas por aprobar), sin cuentas registradas');

-- 3. Cuenta del proveedor A y propuesta.
select public.fin_tercero_cuenta_guardar(:'ta', '{"banco": "Banco Unión", "numero": "1-000 507 001", "titular": "Repuestos 507 SRL"}') as cta1 \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(vigente) from public.fin_tercero_cuentas(:'ta')), 'cuenta de A registrada');
select public.fin_propuesta_crear(jsonb_build_object('fecha_pago', current_date, 'lineas', jsonb_build_array(
  jsonb_build_object('cuota_id', :'qa1'), jsonb_build_object('cuota_id', :'qb1'), jsonb_build_object('cuota_id', :'qa2')))) as p1 \gset
select pg_temp.verificar((select total_bs = 65800 and firmas_requeridas = 1 and not requiere_propietario and estado = 'por_firmar'
                                 and numero like 'PRP-%' and extract(isodow from semana) = 1 from public.propuestas_pago where id = :'p1'),
                         'propuesta de Bs 65.800: una firma de gerencia');
select pg_temp.verificar((select count(*) filter (where bancarizar) = 2 and count(*) filter (where cuenta like 'Banco Unión ••••7001%') = 2
                            from public.fin_propuesta_lineas(:'p1')), 'A recibe Bs 60.800: va por banco; su cuenta queda en la propuesta');
select pg_temp.verificar(pg_temp.falla(format('select public.fin_propuesta_crear(%L)', jsonb_build_object('lineas',
                           jsonb_build_array(jsonb_build_object('cuota_id', :'qa1')))::text)) like '%ya está en la propuesta%',
                         'una cuota no entra en dos propuestas abiertas');
select pg_temp.verificar(pg_temp.falla(format('select public.fin_propuesta_firmar(%L)', :'p1')) like '%que usted armó%',
                         'quien arma no firma');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.fin_propuesta_firmar(%L)', :'p1')) like '%firma gerencia%',
                         'desde Bs 20.000 tesorería no firma');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.fin_propuesta_firmar(:'p1') = 'firmada', 'gerencia firma: propuesta firmada');
select pg_temp.verificar((select count(*) = 2 from public.cxp_documentos where id in (:'db1', :'da2') and estado = 'aprobado'),
                         'las facturas directas quedan aprobadas por la firma');
reset role;

-- 4. Control de cambio de cuenta bancaria.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(public.fin_tercero_cuenta_guardar(:'ta', '{"banco": "Banco Unión", "numero": "1-000 507 001", "titular": "Repuestos 507"}') = :'cta1',
                         'misma cuenta (solo cambia el titular): no anula firmas');
select pg_temp.verificar((select estado = 'firmada' from public.propuestas_pago where id = :'p1'), 'sigue firmada');
select public.fin_tercero_cuenta_guardar(:'ta', '{"banco": "Banco Mercantil", "numero": "4010 9999 07"}') as cta2 \gset
select pg_temp.verificar((select estado = 'por_firmar' and firmada_en is null from public.propuestas_pago where id = :'p1')
                     and (select count(*) = 1 from public.fin_propuesta_firmas(:'p1') where anulada_en is not null and motivo like '%Repuestos 507%'),
                         'cambiar la cuenta de A anula la firma y la propuesta vuelve a por firmar');
select pg_temp.verificar((select count(*) = 2 from public.propuesta_lineas where propuesta_id = :'p1' and cuenta_destino_id = :'cta2')
                     and (select count(*) = 2 from public.fin_tercero_cuentas(:'ta') where not vigente or id = :'cta2'),
                         'la propuesta toma la cuenta nueva y la anterior queda en el historial');
select pg_temp.verificar(pg_temp.falla(format('select * from public.fin_propuesta_pagar(%L, %L)', :'p1',
                           jsonb_build_object('clave', 'k507-antes', 'cuenta_id', :'bob', 'medio', 'cheque', 'fecha', current_date)::text))
                           like '%todavía no está firmada%', 'sin firma no se paga');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.fin_propuesta_firmar(:'p1') = 'firmada', 'gerencia vuelve a firmar');
reset role;

-- 5. Pago: bancarización, cuenta para transferir, pago por Por pagar.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select * from public.fin_propuesta_pagar(%L, %L)', :'p1',
                           jsonb_build_object('clave', 'k507-efec', 'cuenta_id', :'caja', 'medio', 'efectivo', 'fecha', current_date)::text))
                           like '%Repuestos 507%bancarización%', 'A no se paga en efectivo (bancarización)');
select pg_temp.verificar(pg_temp.falla(format('select * from public.fin_propuesta_pagar(%L, %L)', :'p1',
                           jsonb_build_object('clave', 'k507-trf', 'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date)::text))
                           like '%Falta la cuenta bancaria de Servicio 507%', 'transferir pide la cuenta del proveedor');
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 65800 from public.fin_propuesta_pagar(:'p1',
                            jsonb_build_object('clave', 'k507-pago', 'cuenta_id', :'bob', 'medio', 'cheque', 'fecha', current_date,
                                               'referencia', 'CH-507'))), 'se paga con cheque: un pago por proveedor');
select pg_temp.verificar((select estado = 'pagada' from public.propuestas_pago where id = :'p1')
                     and (select count(*) = 3 from public.propuesta_lineas where propuesta_id = :'p1' and pago_id is not null)
                     and (select count(*) = 0 from public.fin_pagables(current_date + 6) where tercero_id in (:'ta', :'tb')),
                         'propuesta pagada y nada de la semana queda por pagar');
select pg_temp.verificar((select count(*) = 2 from public.fin_propuesta_pagar(:'p1',
                            jsonb_build_object('clave', 'k507-pago', 'cuenta_id', :'bob', 'medio', 'cheque', 'fecha', current_date))),
                         'el mismo envío dos veces devuelve los mismos pagos');
select pg_temp.verificar((select count(*) = 2 from public.cxp_pagos where lote = 'k507-pago' and nota like 'Propuesta PRP-%'),
                         'los pagos quedan en Por pagar con la propuesta en la nota');

-- 6. Propuesta grande: propietario; anular libera las cuotas.
select public.fin_propuesta_crear(jsonb_build_object('fecha_pago', current_date + 2, 'lineas', jsonb_build_array(
  jsonb_build_object('cuota_id', :'qa3')))) as p2 \gset
select pg_temp.verificar((select firmas_requeridas = 2 and requiere_propietario from public.propuestas_pago where id = :'p2'),
                         'propuesta de Bs 120.000: gerencia y propietario');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.fin_propuesta_firmar(:'p2') = 'falta_otra', 'primera firma de gerencia');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(public.fin_propuesta_firmar(:'p2') = 'firmada', 'el propietario firma último');
select pg_temp.verificar((select estado = 'aprobado' from public.cxp_documentos where id = :'da3'), 'la factura grande queda aprobada');
select pg_temp.verificar((select bool_or(via = 'propuesta' and monto = 120000) from public.fin_pagos_semana(current_date + 30)),
                         'posición: lo que vence por la propuesta semanal');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.fin_propuesta_anular(:'p2', 'Se paga la otra semana');
select pg_temp.verificar((select en_propuesta is null from public.fin_pagables(current_date + 30) where cuota_id = :'qa3'),
                         'anular libera la cuota');
reset role;

-- 7. Logística no ve nada.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.fin_propuestas()) and (select count(*) = 0 from public.fin_pagables(null))
                     and (select count(*) = 0 from public.propuestas_pago) and (select count(*) = 0 from public.terceros_cuentas),
                         'logística no ve propuestas ni cuentas');
select pg_temp.verificar(pg_temp.falla(format('select public.fin_tercero_cuenta_guardar(%L, %L)', :'tb', '{"banco":"X","numero":"1234"}'))
                           like '%Registran cuentas%', 'logística no registra cuentas');
reset role;
rollback;
