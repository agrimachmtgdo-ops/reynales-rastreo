-- Finanzas · F3 (20280227000100): la deuda del cliente nace con la factura.
-- Cuota sin factura = venta por facturar (no suma en «nos deben»); lo cobrado antes de facturar y lo cobrado sin aplicar son
-- anticipos del cliente («les debemos»); al facturar, la cuota pasa a deuda con la fecha de la factura y descuenta lo cobrado.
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
create function pg_temp.partida(p_tabla text, p_id uuid) returns public.partidas language sql as $$
  select * from public.partidas where origen_tabla = p_tabla and origen_id = p_id
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.partida(text, uuid) to authenticated, anon;

begin;
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 30, 6.96);
insert into auth.users (email) values ('tes506@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('log506@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais) values ('Granja 506', 'BO') returning id as cli, tercero_id as tcli \gset
select id as dst from public.ubicaciones limit 1 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 506', :'dst', 'CPT', 'en_ejecucion', 100, current_date + 30, now()) returning id as ped \gset

-- 1. Estructura y permisos.
select pg_temp.verificar(has_function_privilege('authenticated', 'public.fin_ventas_por_facturar()', 'execute')
                     and has_function_privilege('authenticated', 'public.fin_anticipos()', 'execute')
                     and not has_function_privilege('anon', 'public.fin_partidas_abiertas()', 'execute')
                     and not has_function_privilege('authenticated', 'public.fin_sinc_cxc_abono(uuid)', 'execute'), 'permisos de F3');

-- 2. Cuotas del pedido sin factura: venta por facturar, no deuda.
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el)
values (:'cli', :'ped', 1, 'pedido', 'BOB', 30000, 'anticipo', 'fecha', current_date - 5) returning id as q1 \gset
insert into public.cxc_cuotas (cliente_id, pedido_id, numero, origen, moneda, monto, termino, vence_regla, vence_el)
values (:'cli', :'ped', 2, 'pedido', 'BOB', 70000, 'credito', 'fecha', current_date + 30) returning id as q2 \gset
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).clase = 'venta_por_facturar'
                     and (pg_temp.partida('cxc_cuotas', :'q2')).clase = 'venta_por_facturar', 'cuota sin factura = venta por facturar');

select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.fin_terceros_saldos(null, null) where tercero_id = :'tcli'),
                         'sin factura el cliente no nos debe nada');
select pg_temp.verificar((select por_facturar = 100000 and cobrado_adelantado = 0 and facturado = 0
                            from public.fin_ventas_por_facturar() where pedido_id = :'ped'), 'el pedido figura por facturar');
reset role;

-- 3. Cobro antes de facturar: 20.000 aplicados a la cuota 1 y 5.000 sin aplicar → anticipos del cliente.
insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, medio, estado, origen)
values (:'cli', current_date - 2, 'BOB', 25000, 6.96, 'efectivo', 'confirmado', 'manual') returning id as ab \gset
insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (:'ab', :'q1', 20000);
select pg_temp.verificar((pg_temp.partida('cxc_abonos', :'ab')).clase = 'anticipo_cliente'
                     and (pg_temp.partida('cxc_abonos', :'ab')).lado = 'pagar'
                     and (pg_temp.partida('cxc_abonos', :'ab')).saldo = 5000, 'lo cobrado sin aplicar es anticipo del cliente (5.000)');

select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select nos_deben = 0 and les_debemos = 25000 and neto = -25000
                            from public.fin_terceros_saldos(null, null) where tercero_id = :'tcli' and moneda = 'BOB'),
                         'antes de facturar: les debemos 25.000 (anticipos), no nos deben nada');
select pg_temp.verificar((select cobrado_adelantado = 20000 from public.fin_ventas_por_facturar() where pedido_id = :'ped'),
                         'cobrado por adelantado: 20.000');
select pg_temp.verificar((select count(*) = 1 and sum(saldo) = 25000 from public.fin_anticipos()
                           where sentido = 'recibido' and tercero = 'Granja 506'), 'la pantalla de anticipos ve 25.000 recibidos del cliente, en una fila');
select pg_temp.verificar((select saldo from public.fin_estado_cuenta(:'tcli', current_date - 60, current_date) order by fecha desc, saldo limit 1) = -25000
                     and exists (select 1 from public.fin_estado_cuenta(:'tcli', current_date - 60, current_date) where tipo = 'Cobro anticipado'),
                         'estado de cuenta: cobro anticipado y saldo a favor del cliente');
select pg_temp.verificar(not exists (select 1 from public.fin_partidas_abiertas() a where a.origen_id = :'q1'::uuid and a.lado = 'cobrar'),
                         'la cuota por facturar vencida no entra a lo abierto ni a la antigüedad');
reset role;

-- 4. Se emite la factura de la cuota 1: pasa a deuda con la fecha de la factura y ya descuenta lo cobrado.
update public.cxc_cuotas set factura_numero = 'F-506', factura_fecha = current_date - 1 where id = :'q1';
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).clase = 'factura_venta'
                     and (pg_temp.partida('cxc_cuotas', :'q1')).fecha = current_date - 1
                     and (pg_temp.partida('cxc_cuotas', :'q1')).saldo = 10000, 'al facturar: deuda de 10.000 con la fecha de la factura');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select nos_deben = 10000 and les_debemos = 5000 and vencido_cobrar = 10000
                            from public.fin_terceros_saldos(null, null) where tercero_id = :'tcli' and moneda = 'BOB'),
                         'después de facturar: nos deben 10.000 (vencido) y les debemos 5.000 sin aplicar');
select pg_temp.verificar((select facturado = 30000 and por_facturar = 70000 and cobrado_adelantado = 0
                            from public.fin_ventas_por_facturar() where pedido_id = :'ped'), 'por facturar: queda la cuota 2');
reset role;

-- 5. Aplicar el saldo a favor a la cuota facturada lo consume; anular el cobro lo devuelve todo.
insert into public.cxc_aplicaciones (abono_id, cuota_id, monto) values (:'ab', :'q1', 5000);
select pg_temp.verificar((pg_temp.partida('cxc_abonos', :'ab')).estado = 'anulada'
                     and (pg_temp.partida('cxc_cuotas', :'q1')).saldo = 5000, 'aplicado todo: ya no hay anticipo y la factura baja a 5.000');
update public.cxc_abonos set estado = 'anulado', anulado_motivo = 'prueba 506' where id = :'ab';
select pg_temp.verificar((pg_temp.partida('cxc_cuotas', :'q1')).saldo = 30000, 'cobro anulado: la factura vuelve a 30.000');

-- 6. Logística no ve montos; la sincronización no dejó errores.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.fin_partidas_abiertas()), 'logística no ve el libro');
select pg_temp.verificar((select count(*) = 0 from public.fin_anticipos()), 'logística no ve anticipos');
reset role;
select pg_temp.verificar((select count(*) = 0 from public.fin_sinc_errores), 'sin errores de sincronización');

rollback;
\echo '✔ 506 Finanzas F3: ventas en el libro'
