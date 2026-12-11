-- Cobranzas R2: pedidos y cuotas siempre unidos.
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

insert into auth.users (email) values ('tes293@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('com293@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Moli 293', 'PE', :'com') returning id as cli \gset
select id as dst from public.ubicaciones limit 1 \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco 293', 'USD', '1293') returning id as cta \gset

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_cuadrar_pedido(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_cancelar_cuotas_pedido(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_valor_pedido(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.generar_cuotas_pedido(uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.pedidos_sin_cuotas()', 'execute'), 'permisos de R2');

-- 1 · Pedido confirmado sin precio: aparece en el aviso y no se generan cuotas.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Sin precio 293', :'dst', 'FCA', 'confirmado', 150, current_date + 30, :'com', now()) returning id as p_sin \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select precio_t is null and saldo_id is null from public.pedidos_sin_cuotas() where pedido_id = :'p_sin'), 'aviso: pedido confirmado sin precio');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_cuotas_pedido(%L)', :'p_sin')) like 'El pedido no tiene precio%', 'sin precio no se generan cuotas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.pedidos_sin_cuotas()) = 0, 'el comercial no ve el aviso de Tesorería');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_cuotas_pedido(%L)', :'p_sin')) like 'Las cuotas del pedido las generan%', 'el comercial no genera cuotas');
reset role;

-- 5 · El precio cargado después de confirmar genera las cuotas.
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'p_sin', 537, 'USD', 'credito', 15, 'transferencia');
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'p_sin' and not anulada), 'precio cargado después: cuota de 80.550 generada');

-- 3 · Cambio de toneladas: un ajuste automático propuesto (no cambia la cuota).
update public.pedidos set toneladas = 160 where id = :'p_sin';
select pg_temp.verificar((select count(*) = 1 and min(j.tipo) = 'debito' and sum(j.monto) = 5370 and bool_and(j.motivo like 'Automático:%')
                            from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id where q.pedido_id = :'p_sin' and j.estado = 'propuesto'),
                         '150 → 160 t: nota de débito propuesta por 10 t × 537 = 5.370');
select pg_temp.verificar((select sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'p_sin' and not anulada), 'la cuota no cambia sola de monto');
update public.pedidos set toneladas = 150 where id = :'p_sin';
select pg_temp.verificar((select count(*) = 0 from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id where q.pedido_id = :'p_sin' and j.estado = 'propuesto'),
                         'vuelve a 150 t: el ajuste pendiente se retira, no se acumula');
update public.condiciones_pedido set precio_t = 540 where pedido_id = :'p_sin';
select pg_temp.verificar((select sum(j.monto) = 450 from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id where q.pedido_id = :'p_sin' and j.estado = 'propuesto'),
                         'precio 537 → 540: ajuste propuesto de 150 × 3 = 450');

-- Editor: las cuotas + el ajuste pendiente deben cuadrar con el valor del pedido.
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_cuotas_pedido(:'p_sin', jsonb_build_array(
  jsonb_build_object('numero', 1, 'toneladas', 90, 'monto', 48330, 'termino', 'contra_entrega', 'vence_regla', 'fecha', 'vence_el', current_date + 5),
  jsonb_build_object('numero', 2, 'toneladas', 60, 'monto', 32220, 'termino', 'credito', 'vence_regla', 'hecho', 'vence_hecho', 'antes de la nacionalización')));
reset role;
select pg_temp.verificar((select count(*) = 2 from public.cxc_cuotas where pedido_id = :'p_sin' and not anulada), 'dividida en 2 cuotas (con el ajuste pendiente de la cuota 1 se cuadra)');

-- 2 · Saldo inicial igual a un pedido ya confirmado (caso Molicentro): se une sin cobrar dos veces.
alter table public.condiciones_pedido disable trigger cxc_condiciones_cambio;
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Anticipado 293', :'dst', 'CPT', 'confirmado', 145, current_date + 30, :'com', now() - interval '3 days') returning id as p_ant \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, medio_pago)
values (:'p_ant', 500, 'USD', 'anticipado', 100, 'transferencia');
alter table public.condiciones_pedido enable trigger cxc_condiciones_cambio;
set role authenticated;
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 72500, 'moneda', 'USD', 'factura_numero', '136/26',
       'factura_fecha', current_date - 9, 'vence_el', current_date + 4)) as si \gset
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date, 'moneda', 'USD',
       'monto', 10000, 'numero_operacion', 'A-293', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'si', 'monto', 10000)))) as ab \gset
select pg_temp.verificar((select saldo_coincide and saldo_id = :'si' from public.pedidos_sin_cuotas() where pedido_id = :'p_ant'), 'aviso: el saldo inicial 136/26 coincide con el pedido');
select public.unir_saldo_inicial(:'si', :'p_ant') as cu \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_saldo_inicial(%L, %L)', :'si', :'p_ant')) like 'Ese saldo inicial no existe o ya fue unido%', 'no se une dos veces');
select pg_temp.verificar(not exists (select 1 from public.pedidos_sin_cuotas() where pedido_id = :'p_ant'), 'el pedido sale del aviso');
reset role;
select pg_temp.verificar((select factura_numero = '136/26' and vence_regla = 'fecha' and vence_el = current_date + 4 and monto = 72500 from public.cxc_cuotas where id = :'cu'),
                         'la cuota toma la factura y el vencimiento del saldo inicial (14-dic en el caso real)');
select pg_temp.verificar((select anulada and anulada_motivo like 'Unido a la cuota 1%' from public.cxc_cuotas where id = :'si'), 'el saldo inicial queda anulado, no borrado');
select pg_temp.verificar((select count(*) = 1 from public.cxc_aplicaciones where cuota_id = :'cu' and monto = 10000), 'el abono aplicado pasa a la cuota del pedido');
select pg_temp.verificar((select sum(monto) = 72500 from public.cxc_cuotas where cliente_id = :'cli' and not anulada and (pedido_id = :'p_ant' or origen = 'saldo_inicial')),
                         'no se cobra dos veces: una sola deuda de 72.500');

-- 4 · Pedido cancelado: cuotas anuladas, lo aplicado vuelve a cuenta del cliente.
update public.pedidos set estado = 'cancelado' where id = :'p_ant';
select pg_temp.verificar((select bool_and(anulada) and min(anulada_motivo) = 'Pedido cancelado' from public.cxc_cuotas where pedido_id = :'p_ant'), 'cuotas del pedido cancelado anuladas');
select pg_temp.verificar((select public.cxc_disponible_abono(:'ab')) = 10000, 'el abono vuelve a quedar a cuenta del cliente');
select pg_temp.verificar(exists (select 1 from public.cxc_bitacora where entidad_id = :'ab' and accion = 'desaplicar_por_cancelacion'), 'la bitácora registra lo desaplicado');

-- Confirmar un pedido sin condiciones no falla.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Borrador 293', :'dst', 'FCA', 'borrador', 10, current_date + 30, :'com') returning id as p_b \gset
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'p_b';
select pg_temp.verificar((select estado = 'confirmado' from public.pedidos where id = :'p_b'), 'confirmar sin precio sigue funcionando');
