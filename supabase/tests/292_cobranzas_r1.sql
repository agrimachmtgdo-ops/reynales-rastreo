-- Cobranzas R1: seguridad y cifras.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('tes292@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('com292@reynales.test') returning id as com \gset
insert into auth.users (email) values ('log292@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- 1 · Permisos retirados.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_crear_cuotas_pedido(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_pagado_cuota(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_ajuste_cuota(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_disponible_abono(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_convertir(numeric, text, text, numeric)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_consumo(numeric, text, text, numeric)', 'execute')
                     and not has_function_privilege('authenticated', 'public.trg_cxc_pedido_confirmado()', 'execute'),
                         'las funciones internas no se llaman desde el panel');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.cuotas_cxc(uuid, uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.cuotas_cxc(uuid, uuid)', 'execute'), 'cuotas_cxc sigue para el personal, no para anon');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.cxc_bitacora', 'truncate')
                     and not has_table_privilege('authenticated', 'public.cxc_abonos', 'truncate')
                     and not has_table_privilege('authenticated', 'public.cuentas_bancarias', 'truncate'), 'nadie del panel vacía las tablas');
select pg_temp.verificar(position('for update' in pg_get_functiondef('public.aplicar_abono(uuid, jsonb)'::regprocedure)) > 0
                     and position('for update' in pg_get_functiondef('public.confirmar_abono(uuid)'::regprocedure)) > 0
                     and position('for update' in pg_get_functiondef('public.anular_abono(uuid, text)'::regprocedure)) > 0,
                         'aplicar, confirmar y anular bloquean el abono');

-- Datos.
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 292', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais) values ('Sin comercial 292', 'PE') returning id as sin \gset
select id as dst from public.ubicaciones limit 1 \gset
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 30, 6.96);
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco USD 292', 'USD', '1292') returning id as cta \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco Bs 292', 'BOB', '2292') returning id as cta_bs \gset

-- 8 · Cliente sin comercial: solo quien lleva las cuentas.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(not public.ve_cobranzas(:'sin') and public.ve_cobranzas(:'cli'), 'el comercial no ve un cliente sin comercial; sí el suyo');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.ve_cobranzas(:'sin'), 'tesorería ve el cliente sin comercial');
reset role;

-- 6 · Confirmar nunca falla por las cuotas (anticipo vacío, 0 % o 100 %).
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'A 292', :'dst', 'FCA', 'borrador', 100, current_date + 30, :'com') returning id as p_null \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
values (:'p_null', 500, 'USD', 'anticipo_y_saldo', null, 20, 'transferencia');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'p_null';
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 50000 and min(termino) = 'saldo' and min(vence_dias) = 20 from public.cxc_cuotas where pedido_id = :'p_null'),
                         'anticipo sin porcentaje: una sola cuota de saldo por el total');
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'B 292', :'dst', 'FCA', 'borrador', 10, current_date + 30, :'com') returning id as p_cien \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
values (:'p_cien', 100, 'USD', 'anticipo_y_saldo', 100, 0, 'transferencia');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'p_cien';
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 1000 and min(termino) = 'anticipado' from public.cxc_cuotas where pedido_id = :'p_cien'),
                         'anticipo 100 %: una cuota anticipada, sin cuota en cero');
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'C 292', :'dst', 'FCA', 'borrador', 10, current_date + 30, :'com') returning id as p_cero \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
values (:'p_cero', 100, 'USD', 'anticipo_y_saldo', 0, 5, 'transferencia');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'p_cero';
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 1000 from public.cxc_cuotas where pedido_id = :'p_cero')
                     and (select estado = 'confirmado' from public.pedidos where id = :'p_cero'), 'anticipo 0 %: el pedido se confirma con una cuota');

-- 4 · Cuotas del pedido: solo tesorería/gerencia/admin, y deben sumar el total.
select id as q1 from public.cxc_cuotas where pedido_id = :'p_null' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_factura_cuota(:'q1', 'F-292', current_date - 5);
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":1,"monto":50000,"termino":"saldo","vence_regla":"dias_factura","vence_dias":20}]')$q$, :'p_null')) like 'Las cuotas del pedido las cambian%', 'el comercial ya no cambia las cuotas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":1,"monto":30000,"termino":"saldo","vence_regla":"dias_factura","vence_dias":20}]')$q$, :'p_null')) like 'Las cuotas suman 30000%', 'las cuotas deben sumar el total del pedido');
select public.guardar_cuotas_pedido(:'p_null', jsonb_build_array(
  jsonb_build_object('numero', 1, 'toneladas', 60, 'monto', 30000, 'termino', 'saldo', 'vence_regla', 'dias_factura', 'vence_dias', 20),
  jsonb_build_object('numero', 2, 'toneladas', 40, 'monto', 20000, 'termino', 'credito', 'vence_regla', 'hecho', 'vence_hecho', 'antes de la nacionalización')));
reset role;
select pg_temp.verificar((select factura_numero = 'F-292' and vence_el = current_date + 15 from public.cxc_cuotas where id = :'q1'),
                         'al cambiar las cuotas se conserva la factura anotada');

-- 3 · Lo declarado no cuenta como pagado.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date, 'moneda', 'USD',
       'monto', 1000, 'numero_operacion', 'D-292', 'ordenante', 'Juan Pérez CI 1234567',
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', (select id from public.cxc_cuotas where pedido_id = :'p_cien'), 'monto', 1000)))) as ab_dec \gset
select pg_temp.verificar((select estado = 'por_confirmar' and saldo = 0 and saldo_confirmado = 1000 from public.cuotas_cxc(:'cli', :'p_cien')),
                         'cuota cubierta solo con un declarado: «por confirmar», no «pagada»');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.semaforo_pago_pedido(:'p_cien') = 'por_confirmar', 'logística ve «Pago por confirmar»');
reset role;
select pg_temp.verificar(not exists (select 1 from public.cxc_bitacora where entidad_id = :'ab_dec' and detalle::text like '%Pérez%'),
                         'la bitácora no guarda el nombre ni CI del ordenante');
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.confirmar_abono(:'ab_dec');
select pg_temp.verificar((select estado = 'pagada' from public.cuotas_cxc(:'cli', :'p_cien')), 'confirmado en banco: «pagada»');
select pg_temp.verificar(public.semaforo_pago_pedido(:'p_cien') = 'al_dia', 'semáforo al día tras confirmar');

-- 2 · Abono parcial en Bs a cuota en USD (antes se rechazaba por redondeo) y sin fugas de centavos.
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta_bs', 'fecha_valor', current_date, 'moneda', 'BOB',
       'monto', 100000, 'numero_operacion', 'BS-292',
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'q1', 'monto', 14367.82)))) as ab_bs \gset
select pg_temp.verificar((select pagado = 14367.82 from public.cuotas_cxc(:'cli') where id = :'q1'), 'Bs 100.000 a 6,96 = USD 14.367,82 aplicados');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aplicar_abono(%L, jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 0.01)))$q$, :'ab_bs', :'q1')) like 'Lo aplicado supera%', 'ya no se aplica ni un centavo más');
reset role;
-- Abono en USD aplicado en centavos de Bs: cada centavo descuenta del abono.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'D 292', :'dst', 'FCA', 'borrador', 1, current_date + 30, :'com') returning id as p_bs \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'p_bs', 1000, 'BOB', 'credito', 5, 'transferencia');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'p_bs';
select id as qbs from public.cxc_cuotas where pedido_id = :'p_bs' \gset
set role authenticated;
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date, 'moneda', 'USD',
       'monto', 10, 'numero_operacion', 'USD-292',
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'qbs', 'monto', 69.60)))) as ab_usd \gset
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aplicar_abono(%L, jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 0.01)))$q$, :'ab_usd', :'qbs')) like 'Lo aplicado supera%', 'USD 10 = Bs 69,60: un centavo más de Bs se rechaza');

-- 7 · Validaciones de registrar_abono.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 5))$q$, :'cli', :'cta_bs')) like 'La cuenta elegida es en Bs%', 'la cuenta debe ser de la moneda del abono');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 5, 'comprobante_ruta', %L))$q$, :'cli', :'cta', :'sin' || '/x.pdf')) like 'El comprobante no corresponde%', 'el comprobante debe estar en la carpeta del cliente');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 5, 'origen', 'saldo_inicial'))$q$, :'cli', :'cta')) like 'Los saldos iniciales los cargan%', 'el comercial no registra abonos de saldo inicial');
reset role;

-- 5 · Saldo inicial sin duplicar.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'E 292', :'dst', 'FCA', 'cancelado', 5, current_date + 30, :'com') returning id as p_canc \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', %L, 'pedido_id', %L, 'monto', 10, 'factura_numero', 'S1', 'factura_fecha', current_date))$q$, :'cli', :'p_null')) like 'Ese pedido ya tiene sus cuotas%', 'no se carga saldo inicial a un pedido con cuotas');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', %L, 'pedido_id', %L, 'monto', 10, 'factura_numero', 'S1', 'factura_fecha', current_date))$q$, :'cli', :'p_canc')) like 'El pedido está cancelado%', 'no se carga saldo inicial a un pedido cancelado');
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'sin', 'monto', 500, 'factura_numero', '77/26', 'factura_fecha', current_date - 3));
select pg_temp.verificar(pg_temp.error_de(format($q$select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', %L, 'monto', 500, 'factura_numero', ' 77/26 ', 'factura_fecha', current_date))$q$, :'sin')) like 'La factura 77/26 de este cliente ya está cargada%', 'la misma factura no se carga dos veces');
reset role;
