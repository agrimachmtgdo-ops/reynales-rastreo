-- ERP · Fase 2 · Ventas y cobros (20280304000100). Ventas de exportación (las aprueba el Gerente General) y nacionales,
-- facturas por camión o por pedido (sacos × peso), anticipos proporcionales, cobros con comisión y diferencia de cambio,
-- notas de crédito, cheques en cartera, límite de crédito y control antes de despachar (interruptor y báscula ±100 kg).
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
insert into auth.users (email) values ('ger517@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef517@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('aux517@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('com517@reynales.test') returning id as com \gset
insert into auth.users (email) values ('plt517@reynales.test') returning id as plt \gset
insert into auth.users (email) values ('log517@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'aux', :'log');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'plt';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'aux', 'auxiliar_adm');
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 20, 6.96), (current_date, 6.97);
update public.configuracion set valor = to_jsonb((current_date - 30)::text) where clave = 'erp_ventas_desde';

insert into public.clientes (razon_social, pais, nit_ruc) values ('Importadora 517', 'PE', '20517000001') returning id as cx, tercero_id as tx \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Distribuidora 517', 'BO', '5170002') returning id as cn, tercero_id as tn \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 517', 'USD', '5170', 'cobros') returning id as cta_usd \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 517', 'BOB', '5171', 'cobros') returning id as cta_bob \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.transportistas (razon_social) values ('Trans 517') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 517') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '5171AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '5172AAA') returning id as v2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cx', :'fab', :'dst', :'har') returning id as mx \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cn', :'fab', :'dst', :'har') returning id as mn \gset
-- Cuatro camiones de 600 sacos de 50 kg: esperado 30.000 + 600 × 0,1 = 30.060 kg. El último pesa 240 kg de más.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, fin_carga)
  values (:'mx', :'tr', :'ch', :'v1', 45060, 15000, now() - interval '3 hours') returning id as ax1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, fin_carga)
  values (:'mx', :'tr', :'ch', :'v2', 45000, 15000, now() - interval '2 hours') returning id as ax2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, fin_carga)
  values (:'mn', :'tr', :'ch', :'v1', 45060, 15000, now() - interval '1 hours') returning id as an1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, fin_carga)
  values (:'mn', :'tr', :'ch', :'v2', 45300, 15000, now()) returning id as an2 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
select x, :'har', 'L517A', 'saco_50', 600, 30000 from unnest(array[:'ax1', :'ax2', :'an1', :'an2']::uuid[]) x;
update public.asignaciones set etapa = 'en_ruta' where id in (:'ax1', :'ax2', :'an1');

-- 1. Estructura, permisos e interruptor apagado.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where relnamespace = 'public'::regnamespace and relname like 'erp\_%' and relkind = 'r'),
                         'RLS en todas las tablas erp_ (fase 1 y 2)');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.erp_facturas', 'insert')
                     and not has_table_privilege('authenticated', 'public.erp_cobros', 'update')
                     and not has_function_privilege('anon', 'public.erp_cobro_registrar(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.erp__aplicar(uuid,uuid,numeric)', 'execute')
                     and has_function_privilege('authenticated', 'public.erp_cartera()', 'execute'),
                         'solo se escribe por las funciones; las internas no se llaman desde fuera');
select pg_temp.verificar(not public.erp_control_despacho_activo(), 'el control de despacho se instala apagado (solo alerta)');

-- 2. Ventas: Comercial registra; la exportación la aprueba el Gerente General; la nacional nace aprobada.
select pg_temp.como(:'com');
set role authenticated;
select public.erp_venta_registrar(jsonb_build_object('tipo', 'exportacion', 'documento', 'contrato', 'referencia', 'CT-517',
  'tercero_id', :'tx', 'producto_id', :'har', 'toneladas', 300, 'moneda', 'USD', 'precio_t', 500, 'incoterm', 'CPT Puno',
  'forma_pago', 'anticipo_y_saldo', 'anticipo_aplicacion', 'proporcional', 'anticipo_pct', 30, 'plazo_dias', 30)) as vx \gset
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'referencia', 'WhatsApp 15-dic',
  'tercero_id', :'tn', 'producto_id', :'har', 'moneda', 'BOB', 'precio_t', 3000, 'forma_pago', 'credito', 'plazo_dias', 15,
  'facturacion', 'pedido', 'flete', 'aparte')) as vn \gset
select pg_temp.verificar((select estado from public.erp_ventas where id = :'vx') = 'registrada'
                     and (select estado from public.erp_ventas where id = :'vn') = 'aprobada',
                         'exportación espera aprobación; nacional queda aprobada');
select pg_temp.verificar(pg_temp.falla($$select public.erp_venta_registrar('{"tipo":"exportacion","documento":"pedido"}')$$) is not null,
                         'una exportación sin proforma o contrato no se registra');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vx')) like '%Gerente General%',
                         'Comercial no aprueba su venta');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vx')) like '%Gerente General%',
                         'el Jefe adm. financiero tampoco aprueba exportaciones');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_pendientes_ventas() where clase = 'venta' and puedo_aprobar) = 1,
                         'la exportación aparece en la bandeja del Gerente General');
select public.erp_venta_decidir(:'vx', true, null);
reset role;

-- 3. Anticipo como saldo a favor: lo registra Comercial, lo confirma el Gerente General (no el Jefe).
select pg_temp.como(:'com');
set role authenticated;
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'anticipo', 'venta_id', :'vx', 'fecha', current_date - 10, 'moneda', 'USD',
  'recibido', 10000, 'medio', 'transferencia', 'cuenta_id', :'cta_usd', 'referencia', 'SWIFT 517')) as ant \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cobro_confirmar(%L)', :'ant')) like '%Gerente General%',
                         'el Jefe adm. financiero no confirma un cobro que registró otro');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cobro_confirmar(:'ant');
select pg_temp.verificar((select a_favor = 10000 and pendiente = 0 from public.erp_cartera() where tercero_id = :'tx' and moneda = 'USD'),
                         'anticipo confirmado: USD 10.000 a favor del cliente');
reset role;

-- 4. Factura por camión: sacos × peso, anticipo proporcional del 30 %.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_camiones_por_facturar() where asignacion_id in (:'ax1', :'ax2', :'an1')) = 3
                     and (select sacos = 600 and peso_saco = 50 and neto_kg = 30060 from public.erp_camiones_por_facturar() where asignacion_id = :'ax1'),
                         'los camiones despachados sin factura aparecen con sus sacos y su peso');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vx', 'numero', 'E-1',
                           'camiones', jsonb_build_array(:'ax1', :'ax2')))) like '%por camión%',
                         'venta por camión: una factura por camión');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vx', 'numero', 'E-1',
                           'camiones', jsonb_build_array(:'an1')))) like '%otro cliente%',
                         'no se factura un camión de otro cliente');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vx', 'numero', 'E-0001', 'fecha', current_date - 5,
  'camiones', jsonb_build_array(:'ax1'), 'dex', 'DEX 517-1', 'certificados', 'Fitosanitario 517')) as fx1 \gset
select pg_temp.verificar((select kg = 30000 and total = 15000 and tc = 6.96 and cobrado = 4500 and saldo = 10500 and vence = current_date + 25
                            and dex = 'DEX 517-1' from public.erp_facturas_lista() where id = :'fx1'),
                         'factura 600 × 50 kg × USD 500/t = 15.000; anticipo 30 % aplicado; vence a 30 días de la factura');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vx', 'numero', 'E-0009',
                           'camiones', jsonb_build_array(:'ax1')))) like '%ya tiene factura%',
                         'un camión no se factura dos veces');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vx', 'numero', 'E-0002', 'fecha', current_date - 4,
  'camiones', jsonb_build_array(:'ax2'))) as fx2 \gset
select pg_temp.verificar((select saldo from public.erp_facturas_lista() where id = :'fx2') = 10500
                     and (select anticipo_saldo from public.erp_ventas_lista() where id = :'vx') = 1000,
                         'segunda factura: otro 30 % del anticipo; quedan USD 1.000 de anticipo');

-- 5. Cobro con comisión bancaria y diferencia de cambio.
select public.erp_cobro_registrar(jsonb_build_object('tercero_id', :'tx', 'fecha', current_date, 'moneda', 'USD', 'recibido', 10450,
  'comision', 50, 'medio', 'transferencia', 'cuenta_id', :'cta_usd')) as cob1 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cobro_confirmar(:'cob1');
select pg_temp.verificar((select saldo from public.erp_facturas_lista() where id = :'fx1') = 0,
                         'recibido 10.450 + comisión 50 cancelan la factura completa');
select pg_temp.verificar((select sum(dif_bs) from public.erp_dif_cambio(current_date - 30, current_date)) = 105,
                         'diferencia de cambio: 10.500 × (6,97 − 6,96) = Bs 105 de ganancia');

-- 6. Notas de crédito: solo el Gerente General; sobre una factura ya pagada, el exceso pasa a la siguiente.
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.erp_nc_registrar(:'fx2', 'diferencia_destino', 300, 'Merma en destino 517', null) as nc1 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_nc_decidir(%L, true, null)', :'nc1')) like '%solo el Gerente General%',
                         'el Jefe adm. financiero no aprueba notas de crédito');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_nc_decidir(:'nc1', true, null);
select pg_temp.verificar((select saldo from public.erp_facturas_lista() where id = :'fx2') = 10200, 'nota de crédito aprobada baja el saldo');
select public.erp_nc_registrar(:'fx1', 'diferencia_destino', 200, 'Diferencia de calidad 517', null) as nc2 \gset
select pg_temp.verificar((select estado from public.erp_notas_credito where id = :'nc2') = 'aprobada'
                     and (select saldo from public.erp_facturas_lista() where id = :'fx1') = 0
                     and (select saldo from public.erp_facturas_lista() where id = :'fx2') = 10000,
                         'la del Gerente General nace aprobada; el exceso sobre una factura pagada se aplica a la siguiente');
select pg_temp.verificar((select pendiente = 10000 and a_favor = 1000 from public.erp_cartera() where tercero_id = :'tx' and moneda = 'USD'),
                         'cartera: USD 10.000 pendientes y USD 1.000 de anticipo por aplicar');
select pg_temp.verificar((select sum(cargo - abono) = 9000 and count(*) = 6 from public.erp_estado_cuenta(:'tx')),
                         'estado de cuenta: facturas − notas de crédito − cobros = 9.000');

-- 7. Venta nacional: límite de crédito, factura por pedido con flete aparte, control antes de despachar.
select public.erp_credito_fijar(:'tn', 'BOB', 50000, 15);
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_credito_fijar(%L, %L, 1, 0)', :'tn', 'BOB')) like '%Gerente General%',
                         'solo el Gerente General fija límites de crédito');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vn', 'numero', 'N-0001', 'camiones', jsonb_build_array(:'an1'),
  'flete', 500)) as fn1 \gset
select pg_temp.verificar((select total = 90500 and flete = 500 from public.erp_facturas_lista() where id = :'fn1'),
                         'factura nacional: 30.000 kg × Bs 3.000/t + flete aparte Bs 500');
select pg_temp.verificar((select (control->>'credito_requiere')::boolean and (control->>'peso_requiere')::boolean
                                 and (control->>'diferencia_kg')::numeric = 240
                            from public.erp_despachos_control() where asignacion_id = :'an2'),
                         'el siguiente camión: sobre el límite (Bs 90.500 > 50.000) y 240 kg fuera del margen de 100');
select pg_temp.verificar(pg_temp.falla('select public.erp_control_despacho_fijar(true)') like '%Gerente General%',
                         'solo el Gerente General enciende el control');
reset role;
-- Con el interruptor apagado el camión sale igual (solo alerta).
savepoint apagado;
update public.asignaciones set etapa = 'en_ruta' where id = :'an2';
select pg_temp.verificar((select etapa from public.asignaciones where id = :'an2') = 'en_ruta', 'interruptor apagado: el camión sale');
rollback to savepoint apagado;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_control_despacho_fijar(true);
reset role;
select pg_temp.verificar(pg_temp.falla(format('update public.asignaciones set etapa = %L where id = %L', 'en_ruta', :'an2')) like '%límite de crédito%',
                         'encendido: no sale sin la autorización del Gerente General por crédito');
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_despacho_autorizar(%L, %L, null, %L)', :'an2', 'credito', 'Paga el viernes')) like '%Gerente General%',
                         'el crédito no lo autoriza el Jefe adm. financiero');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_despacho_autorizar(:'an2', 'credito', null, 'Cliente paga el viernes');
reset role;
select pg_temp.verificar(pg_temp.falla(format('update public.asignaciones set etapa = %L where id = %L', 'en_ruta', :'an2')) like '%báscula difiere 240%',
                         'con crédito autorizado, la báscula fuera de margen todavía frena la salida');
select pg_temp.como(:'plt');
set role authenticated;
select public.erp_despacho_autorizar(:'an2', 'peso', 'recontado', 'Se recontaron 600 sacos; humedad del producto');
reset role;
update public.asignaciones set etapa = 'en_ruta' where id = :'an2';
select pg_temp.verificar((select etapa from public.asignaciones where id = :'an2') = 'en_ruta', 'con las dos autorizaciones el camión sale');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select diferencia_kg = 240 and fuera_margen and autorizacion like 'recontado:%'
                            from public.erp_bascula_mensual(current_date) where asignacion_id = :'an2'),
                         'reporte mensual de báscula: +240 kg con su autorización');
select public.erp_control_despacho_fijar(false);
reset role;

-- 8. Cheque: en cartera no descarga; acreditado descarga; rechazado después, la deuda vuelve.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_cobro_registrar(jsonb_build_object('tercero_id', :'tn', 'moneda', 'BOB', 'recibido', 40000, 'medio', 'cheque',
  'cuenta_id', :'cta_bob', 'cheque_numero', '000517', 'cheque_banco', 'Banco Cliente', 'cheque_fecha', current_date + 10)) as chq \gset
select pg_temp.verificar((select estado from public.erp_cobros where id = :'chq') = 'en_cartera'
                     and (select pendiente = 90500 and cheques_cartera = 40000 from public.erp_cartera() where tercero_id = :'tn' and moneda = 'BOB')
                     and (select count(*) from public.erp_cheques_cartera() where id = :'chq') = 1,
                         'cheque recibido: en cartera, la deuda sigue igual');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cobro_confirmar(:'chq');
select pg_temp.verificar((select pendiente from public.erp_cartera() where tercero_id = :'tn' and moneda = 'BOB') = 50500, 'cheque acreditado: baja la deuda');
select public.erp_cobro_rechazar(:'chq', 'Cheque devuelto sin fondos');
select pg_temp.verificar((select pendiente from public.erp_cartera() where tercero_id = :'tn' and moneda = 'BOB') = 90500, 'cheque rechazado: la deuda vuelve');

-- 9. Cobro que registra el Gerente General: lo confirma el Jefe adm. financiero. Pago QR en efectivo sin cuenta: no.
select public.erp_cobro_registrar(jsonb_build_object('tercero_id', :'tn', 'moneda', 'BOB', 'recibido', 500, 'medio', 'qr', 'cuenta_id', :'cta_bob')) as qr \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cobro_confirmar(%L)', :'qr')) like '%Jefe administrativo%',
                         'el Gerente General no confirma su propio cobro');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cobro_registrar(%L)', jsonb_build_object('tercero_id', :'tn', 'recibido', 1, 'medio', 'qr'))) like '%cuenta donde entró%',
                         'un cobro por QR o banco exige la cuenta de destino');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cobro_confirmar(:'qr');
select pg_temp.verificar((select saldo from public.erp_facturas_lista() where id = :'fn1') = 90000, 'el Jefe adm. financiero confirma el cobro del Gerente General');

-- 10. Anular factura: el camión vuelve a la lista por facturar y el cobro queda a favor.
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_anular(%L, %L)', :'vn', 'x')) like '%tiene facturas%',
                         'una venta con facturas no se anula');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_factura_anular(:'fn1', 'Número equivocado');
select pg_temp.verificar((select count(*) from public.erp_camiones_por_facturar() where asignacion_id = :'an1') = 1
                     and (select pendiente = 0 and a_favor = 500 from public.erp_cartera() where tercero_id = :'tn' and moneda = 'BOB'),
                         'factura anulada: el camión vuelve a por facturar y el cobro queda a favor');
reset role;

-- 11. Sin cargo ERP ni Comercial no se ve nada.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_ventas_lista()) = 0 and (select count(*) from public.erp_cartera()) = 0
                     and (select count(*) from public.erp_ventas) = 0,
                         'logística sin cargo ERP no ve ventas ni cartera');
reset role;

rollback;
