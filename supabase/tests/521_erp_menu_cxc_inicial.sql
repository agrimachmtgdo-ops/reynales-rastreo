-- ERP · Menú v2 (20280316000100): la contadora registra, y el «saldo inicial por cobrar» (deudas de clientes de antes del
-- ERP) entra como factura sin venta cuando la aprueba el Gerente General (o la Jefa adm. financiera si él la registró).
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
insert into auth.users (email) values ('ger521@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef521@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('con521@reynales.test') returning id as con \gset
insert into auth.users (email) values ('log521@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'ger', :'jef', :'con');
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'con', 'contadora');
delete from public.tipos_cambio where fecha >= current_date - 400;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 300, 6.96), (current_date, 6.96);
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 521', 'USD', '5210', 'cobros') returning id as cta_usd \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Molinos 521', 'BO', '5210001') returning tercero_id as t1 \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Panadería 521', 'BO', '5210002') returning tercero_id as t2 \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select relrowsecurity from pg_class where oid = 'public.erp_cxc_iniciales'::regclass)
                     and not has_table_privilege('authenticated', 'public.erp_cxc_iniciales', 'insert')
                     and not has_function_privilege('anon', 'public.erp_cxc_inicial_registrar(jsonb)', 'execute')
                     and has_function_privilege('authenticated', 'public.erp_cxc_inicial_decidir(uuid,boolean,text)', 'execute'),
                         'saldo inicial: RLS, sin escritura directa y solo por funciones');
select pg_temp.verificar(pg_temp.falla($$insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe)
                                         select 'X-521', id, current_date, 'BOB', 1, 10 from public.terceros limit 1$$) like '%erp_facturas_origen%',
                         'una factura sin venta solo puede ser saldo inicial');

-- 2. La contadora registra; logística sin cargo no.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(not public.erp_registra()
                     and pg_temp.falla(format($$select public.erp_cxc_inicial_registrar(%L)$$,
                           jsonb_build_object('tercero_id', :'t1', 'documento', '70', 'fecha', current_date - 300, 'vence', current_date - 270,
                                              'moneda', 'USD', 'monto', 32220))) like '%lo registra administración%',
                         'logística sin cargo no registra saldos iniciales');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(public.erp_registra(), 'la contadora registra');
select public.erp_cxc_inicial_registrar(jsonb_build_object('tercero_id', :'t1', 'documento', '70', 'fecha', current_date - 300,
  'vence', current_date - 270, 'moneda', 'USD', 'monto', 32220, 'nota', 'Venía de Cobranzas')) as s1 \gset
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_cxc_inicial_registrar(%L)$$,
                           jsonb_build_object('tercero_id', :'t1', 'documento', '70', 'fecha', current_date - 300, 'vence', current_date - 270,
                                              'moneda', 'USD', 'monto', 1))) like '%ya está registrado%',
                         'no se registra dos veces el mismo documento del mismo cliente');
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_cxc_inicial_registrar(%L)$$,
                           jsonb_build_object('tercero_id', :'t2', 'documento', 'P-9', 'fecha', current_date, 'vence', current_date - 1,
                                              'moneda', 'BOB', 'monto', 100))) like '%vencimiento%',
                         'el vencimiento no puede ser anterior a la fecha');
select public.erp_cxc_inicial_registrar(jsonb_build_object('tercero_id', :'t2', 'documento', 'P-9', 'fecha', current_date - 20,
  'vence', current_date + 10, 'moneda', 'BOB', 'monto', 32200)) as s2 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cxc_inicial_decidir(%L, true, null)', :'s1')) like '%Nadie aprueba%',
                         'quien registró no aprueba');
select pg_temp.verificar((select count(*) from public.erp_facturas) = 0, 'registrado no es deuda todavía');
reset role;

-- 3. El Gerente General aprueba: queda como factura inicial, vencida en su fecha fija.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_pendientes_ventas() where clase = 'cxc_inicial' and puedo_aprobar) = 2,
                         'el gerente ve los dos saldos iniciales en Por aprobar');
select public.erp_cxc_inicial_decidir(:'s1', true, null);
select pg_temp.verificar((select tipo = 'saldo_inicial' and venta_numero is null and saldo = 32220 and vence = current_date - 270
                                 and dias_vencida = 270 and tc = 6.96
                            from public.erp_facturas_lista(:'t1', false)),
                         'aprobado: factura «saldo inicial» de USD 32.220, vencida hace 270 días, al TC de su fecha');
select pg_temp.verificar((select pendiente = 32220 and vencido = 32220 from public.erp_cartera() where tercero_id = :'t1' and moneda = 'USD'),
                         'la deuda aparece en la cartera del cliente, como vencida');
select pg_temp.verificar((select detalle = 'Saldo inicial por cobrar' from public.erp_estado_cuenta(:'t1') where tipo = 'factura'),
                         'el estado de cuenta la muestra como saldo inicial');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cxc_inicial_decidir(%L, false, null)', :'s2')) like '%motivo%',
                         'rechazar pide motivo');
select public.erp_cxc_inicial_decidir(:'s2', false, 'Monto por confirmar');
select pg_temp.verificar((select estado = 'rechazado' from public.erp_cxc_iniciales_lista() where id = :'s2')
                     and not exists (select 1 from public.erp_facturas_lista(:'t2', false)),
                         'rechazado: no crea deuda');

-- 4. Un cobro del cliente se aplica al saldo inicial como a cualquier factura.
select public.erp_cobro_registrar(jsonb_build_object('tercero_id', :'t1', 'fecha', current_date, 'moneda', 'USD', 'recibido', 2220,
  'medio', 'transferencia', 'cuenta_id', :'cta_usd')) as cob \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cobro_confirmar(:'cob');
select pg_temp.verificar((select saldo from public.erp_facturas_lista(:'t1', false)) = 30000, 'el cobro de USD 2.220 deja USD 30.000');

-- 5. Si el Gerente General registra, aprueba la Jefa adm. financiera.
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cxc_inicial_registrar(jsonb_build_object('tercero_id', :'t2', 'documento', 'P-10', 'fecha', current_date - 5,
  'vence', current_date + 25, 'moneda', 'BOB', 'monto', 32200)) as s3 \gset
select pg_temp.verificar((select aprueba = 'Jefe adm. financiero' and not puedo_aprobar from public.erp_cxc_iniciales_lista() where id = :'s3'),
                         'lo que registra el gerente lo aprueba el jefe adm. financiero');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cxc_inicial_decidir(:'s3', true, null);
select pg_temp.verificar((select saldo = 32200 and dias_vencida is not distinct from null or dias_vencida <= 0
                            from public.erp_facturas_lista(:'t2', false)),
                         'aprobado por la jefa adm. financiera: deuda en bolivianos, al día');
reset role;

-- 6. Logística sin cargo no ve los saldos iniciales.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_cxc_iniciales_lista()) = 0, 'logística sin cargo no ve los saldos iniciales');
reset role;

rollback;
