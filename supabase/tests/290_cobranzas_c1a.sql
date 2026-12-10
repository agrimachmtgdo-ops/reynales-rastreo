-- Cobranzas C1a: perfil tesorería, cuentas bancarias, cuotas del pedido, abonos, ajustes y permisos.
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

insert into auth.users (email) values ('adm290@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tes290@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('com290@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otr290@reynales.test') returning id as otr \gset
insert into auth.users (email) values ('ger290@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('log290@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otr';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- 1 · Perfil tesorería (lo asigna el administrador).
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_personal(:'tes', 'Tesorería 290', array['tesoreria'], true);
reset role;
select pg_temp.verificar((select perfiles = '{tesoreria}' and rol = 'gerencia' from public.usuarios where id = :'tes'), 'perfil tesorería guardado (rol de lectura)');
select pg_temp.verificar(public.normalizar_perfiles(array['tesoreria', 'comercial']) = '{comercial,tesoreria}', 'tesorería va al final del orden de perfiles');

-- 2 · Cuentas bancarias.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.guardar_cuenta_bancaria(null, '{"banco":"Banco 290","moneda":"USD","ultimos4":"1234"}')$q$) like 'Solo el administrador%', 'el comercial no crea cuentas bancarias');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_cuenta_bancaria(null, '{"banco":"Banco 290","moneda":"USD","ultimos4":"30-1006-8132","titular":"Empresa 290"}') as cta \gset
select public.guardar_cuenta_bancaria(null, '{"banco":"Banco Bs 290","moneda":"BOB","ultimos4":"9999"}') as cta_bs \gset
select pg_temp.verificar(pg_temp.error_de($q$select public.guardar_cuenta_bancaria(null, '{"banco":"Banco 290","moneda":"USD","ultimos4":"8132"}')$q$) like 'Esa cuenta ya está registrada%', 'no se repite la misma cuenta');
reset role;
select pg_temp.verificar((select ultimos4 = '8132' from public.cuentas_bancarias where id = :'cta'), 'del número completo se guardan solo los 4 últimos dígitos');
select pg_temp.verificar(not exists (select 1 from public.cxc_bitacora where detalle::text like '%30-1006%'), 'la bitácora no guarda el número completo');
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.cuentas_bancarias') is not null, 'anon no lee cuentas bancarias');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.cuentas_bancarias) = 0, 'logística no ve las cuentas bancarias');
reset role;

-- 3 · El pedido confirmado crea sus cuotas (no la balanza).
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 290', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Otro 290', 'PE', :'otr') returning id as cli2 \gset
select id as dst from public.ubicaciones limit 1 \gset
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 30, 12.00);
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Soya 290', :'dst', 'FCA', 'borrador', 150, current_date + 30, :'com') returning id as ped \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'ped', 537, 'USD', 'credito', 15, 'transferencia');
select pg_temp.verificar(not exists (select 1 from public.cxc_cuotas where pedido_id = :'ped'), 'un borrador no genera cuotas');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'ped';
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 80550 and min(vence_regla) = 'dias_factura' and min(vence_dias) = 15
                            and bool_and(vence_el is null) from public.cxc_cuotas where pedido_id = :'ped'),
                         'crédito: una cuota de 150 t × 537 = 80.550, sin vencer hasta tener factura');

insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Harina 290', :'dst', 'CPT', 'confirmado', 100, current_date + 30, :'com', now()) returning id as ped2 \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
values (:'ped2', 500, 'USD', 'anticipo_y_saldo', 30, 10, 'transferencia');
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 50000
                                 and sum(monto) filter (where termino = 'anticipo' and vence_el = current_date) = 15000
                                 and sum(monto) filter (where termino = 'saldo' and vence_el is null) = 35000
                            from public.cxc_cuotas where pedido_id = :'ped2'),
                         'anticipo 30 %: 15.000 vence al confirmar y 35.000 a 10 días de la factura (condiciones cargadas ya confirmado)');

-- 4 · Dividir en dos cuotas con términos distintos (90 t contra entrega + 60 t a crédito «antes de la nacionalización»).
select set_config('request.jwt.claims', json_build_object('sub', :'otr', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":1,"monto":1,"termino":"otro","vence_regla":"fecha","vence_el":"2030-01-01"}]')$q$, :'ped')) like 'No tiene permiso%', 'el comercial de otro cliente no cambia las cuotas');
select pg_temp.verificar((select count(*) from public.cuotas_cxc(:'cli')) = 0, 'el comercial de otro cliente no ve las cuotas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_cuotas_pedido(:'ped', jsonb_build_array(
  jsonb_build_object('numero', 1, 'toneladas', 90, 'monto', 48330, 'termino', 'contra_entrega', 'vence_regla', 'fecha', 'vence_el', current_date - 5,
                     'factura_numero', '68', 'factura_fecha', current_date - 14),
  jsonb_build_object('numero', 2, 'toneladas', 60, 'monto', 32220, 'termino', 'credito', 'vence_regla', 'hecho', 'vence_hecho', 'antes de la nacionalización')));
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":1,"monto":100,"termino":"credito","vence_regla":"hecho"}]')$q$, :'ped')) like 'Indique el hecho%', 'un vencimiento por hecho necesita el hecho');
reset role;
select id as c1 from public.cxc_cuotas where pedido_id = :'ped' and numero = 1 and not anulada \gset
select id as c2 from public.cxc_cuotas where pedido_id = :'ped' and numero = 2 and not anulada \gset
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'ped' and not anulada), 'el pedido queda en 2 cuotas: 48.330 + 32.220');
select pg_temp.verificar((select vence_el is null and vence_hecho = 'antes de la nacionalización' from public.cxc_cuotas where id = :'c2'), 'la cuota por hecho no vence hasta anotar la fecha');
set role authenticated;
select public.registrar_factura_cuota(:'c2', '70', current_date - 10, current_date + 4);
reset role;
select pg_temp.verificar((select factura_numero = '70' and vence_el = current_date + 4 from public.cxc_cuotas where id = :'c2'), 'factura 70 anotada con su fecha de vencimiento');
select id as s1 from public.cxc_cuotas where pedido_id = :'ped2' and termino = 'saldo' \gset
set role authenticated;
select public.registrar_factura_cuota(:'s1', 'F-290', current_date - 2);
reset role;
select pg_temp.verificar((select vence_el = current_date + 8 from public.cxc_cuotas where id = :'s1'), 'saldo a 10 días: vence 10 días después de la fecha de la factura');

-- 5 · Abonos: el comercial declara, no confirma; duplicados y sobrepagos se rechazan.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 100, 'confirmar', true))$q$, :'cli', :'cta')) like 'Confirmar en banco%', 'el comercial no confirma en banco');
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date - 1, 'moneda', 'USD',
       'monto', 48330, 'numero_operacion', '9204800', 'comprobante_ruta', :'cli' || '/a1.pdf', 'comprobante_sha256', repeat('a', 64),
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'c1', 'monto', 48330)))) as ab1 \gset
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 5, 'numero_operacion', ' 9204800 '))$q$, :'cli', :'cta')) like 'Ese n.º de operación ya está registrado%', 'no se repite el n.º de operación en la misma cuenta');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 5, 'comprobante_sha256', repeat('a', 64)))$q$, :'cli', :'cta')) like 'Ese comprobante ya se registró%', 'no se repite el mismo archivo');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 40000, 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 40000))))$q$, :'cli', :'cta', :'c1')) like 'Se aplica%', 'no se aplica más de lo que debe la cuota');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 10))$q$, :'cli')) like 'Elija la cuenta%', 'una transferencia necesita la cuenta que recibió');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', current_date + 5, 'moneda', 'USD', 'monto', 10))$q$, :'cli', :'cta')) like 'La fecha del depósito no puede ser futura%', 'fecha futura rechazada');
select pg_temp.verificar((select count(*) = 1 from public.abonos_parecidos(:'cli', 48330, current_date)), 'aviso de abono parecido (mismo monto, ±3 días)');
-- Abono en Bs aplicado a la cuota 2 (USD) con el tipo de cambio del día (12,00): 120.000 Bs = 10.000 USD.
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta_bs', 'fecha_valor', current_date, 'moneda', 'BOB',
       'monto', 120000, 'numero_operacion', 'BS-1', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'c2', 'monto', 10000)))) as ab2 \gset
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aplicar_abono(%L, jsonb_build_array(jsonb_build_object('cuota_id', %L, 'monto', 1))) $q$, :'ab2', :'c2')) like 'Lo aplicado supera%', 'no se aplica más que el abono');
reset role;
select pg_temp.verificar((select estado = 'declarado' and tipo_cambio = 12 from public.cxc_abonos where id = :'ab2'), 'abono en Bs declarado con T/C 12');
select pg_temp.verificar((select public.cxc_disponible_abono(:'ab2')) = 0, 'el abono en Bs queda aplicado entero');
select pg_temp.verificar((select saldo = 0 and estado = 'pagada' and pagado_confirmado = 0 from public.cuotas_cxc(:'cli') where id = :'c1'), 'cuota 1 pagada (declarado, aún sin confirmar en banco)');
select pg_temp.verificar((select saldo = 22220 and estado = 'por_vencer' from public.cuotas_cxc(:'cli') where id = :'c2'), 'cuota 2: saldo 22.220 por vencer');

-- 6 · Confirmar (tesorería) y anular (solo gerencia o administrador).
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.confirmar_abono(:'ab1');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_abono(%L, %L)', :'ab2', 'Prueba 290')) like 'Anular un abono%', 'tesorería no anula abonos');
reset role;
select pg_temp.verificar((select estado = 'confirmado' and confirmado_por = :'tes' from public.cxc_abonos where id = :'ab1'), 'tesorería confirma en banco');
select pg_temp.verificar((select pagado_confirmado = 48330 from public.cuotas_cxc(:'cli') where id = :'c1'), 'lo confirmado se ve aparte');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_abono(%L, %L)', :'ab2', 'x')) like 'Escriba el motivo%', 'anular pide motivo');
select public.anular_abono(:'ab2', 'Depósito rechazado por el banco 290');
reset role;
select pg_temp.verificar((select saldo = 32220 from public.cuotas_cxc(:'cli') where id = :'c2'), 'al anular el abono la cuota vuelve a deber 32.220');
select pg_temp.verificar(exists (select 1 from public.cxc_abonos where id = :'ab2' and estado = 'anulado'), 'el abono anulado no se borra');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":2,"monto":32220,"termino":"credito","vence_regla":"hecho","vence_hecho":"x nacionalización"}]')$q$, :'ped')) is not null, 'sin sesión no se cambian cuotas');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cuotas_pedido(%L, '[{"numero":2,"monto":32220,"termino":"credito","vence_regla":"hecho","vence_hecho":"antes de la nacionalización"}]')$q$, :'ped')) like 'Una cuota con pagos aplicados no se puede quitar%', 'no se quita una cuota con pagos');
reset role;

-- 7 · Ajustes: el comercial propone, gerencia aprueba.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.proponer_ajuste_cxc(:'c2', 'credito', 2220, 'Cierre con 4,1 t menos (tolerancia)') as aj \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_ajuste_cxc(%L, true)', :'aj')) like 'Los ajustes los aprueba%', 'el comercial no aprueba su ajuste');
reset role;
select pg_temp.verificar((select saldo = 32220 from public.cuotas_cxc(:'cli') where id = :'c2'), 'un ajuste propuesto no cambia el saldo');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.resolver_ajuste_cxc(:'aj', true, 'Visto');
reset role;
select pg_temp.verificar((select saldo = 30000 and ajustes = -2220 from public.cuotas_cxc(:'cli') where id = :'c2'), 'nota de crédito aprobada: saldo 30.000');

-- 8 · Semáforo para logística, sin montos; anon nada.
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.cxc_cuotas) = 0 and (select count(*) from public.cxc_abonos) = 0, 'logística no ve cuotas ni abonos');
select pg_temp.verificar(public.semaforo_pago_pedido(:'ped') = 'pendiente', 'logística ve el semáforo: pendiente');
select pg_temp.verificar(public.semaforo_pago_pedido(:'ped2') = 'vencido' or public.semaforo_pago_pedido(:'ped2') = 'pendiente', 'semáforo del segundo pedido');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.semaforo_pago_pedido(%L)', :'ped')) is not null, 'anon no llama al semáforo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_abono(%L)', '{}')) is not null, 'anon no registra abonos');
reset role;
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_crear_cuotas_pedido(uuid)', 'execute'), 'crear cuotas solo por el disparador');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.cxc_abonos', 'insert') and not has_table_privilege('authenticated', 'public.cxc_cuotas', 'update'), 'no se escribe directo en las tablas');
select pg_temp.verificar((select count(*) >= 8 from public.cxc_bitacora where cliente_id = :'cli'), 'la bitácora registra cuotas, abonos y ajustes');

-- 9 · Saldo inicial (factura de antes del sistema).
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli2', 'monto', 72500, 'moneda', 'USD', 'factura_numero', '136/26',
       'factura_fecha', current_date - 9, 'vence_el', current_date + 1)) as si \gset
reset role;
select pg_temp.verificar((select origen = 'saldo_inicial' and pedido_id is null and vence_el = current_date + 1 from public.cxc_cuotas where id = :'si'), 'saldo inicial sin pedido cargado');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.cuotas_cxc(:'cli2')) = 0, 'el comercial no ve el saldo de un cliente ajeno');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', %L, 'monto', 1, 'factura_numero', 'x', 'factura_fecha', current_date))$q$, :'cli')) like 'Solo el administrador%', 'el comercial no carga saldos iniciales');
reset role;
