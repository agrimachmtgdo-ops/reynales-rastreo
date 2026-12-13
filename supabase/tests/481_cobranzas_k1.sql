-- Cobranzas K1: sin doble cobro con saldos iniciales parciales y pedidos sin cuotas completos.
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

insert into auth.users (email) values ('tes481@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('com481@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro481@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otro';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cari 481', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Sin saldo 481', 'PE', :'com') returning id as cli2 \gset
select id as dst from public.ubicaciones limit 1 \gset

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_saldo_inicial_suelto(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.armar_cuotas_con_saldo(uuid,uuid,jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.armar_cuotas_con_saldo(uuid,uuid,jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.pedidos_sin_cuotas()', 'execute'), 'permisos de K1');

-- Factura 70 de antes del sistema (60 t a crédito) y el pedido de 150 t aún sin precio, ya despachando.
insert into public.cxc_cuotas (cliente_id, numero, origen, moneda, monto, termino, vence_regla, vence_el, factura_numero, factura_fecha)
values (:'cli', 1, 'saldo_inicial', 'USD', 32220, 'credito', 'fecha', current_date + 1, '70', current_date - 10) returning id as saldo \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Harina 481', :'dst', 'CPT', 'en_ejecucion', 150, current_date + 30, :'com', now() - interval '12 days') returning id as ped \gset

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select motivo = 'sin_precio' and not gestiona from public.pedidos_sin_cuotas() where pedido_id = :'ped'),
                         'el comercial del cliente ve su pedido sin precio');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'otro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.pedidos_sin_cuotas() where pedido_id = :'ped'), 'otro comercial no lo ve');
reset role;

-- El comercial carga el precio: NO se crean cuotas solas (la factura 70 se contaría dos veces).
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'ped', 537, 'USD', 'credito', 15, 'transferencia');
select pg_temp.verificar((select count(*) = 0 from public.cxc_cuotas where pedido_id = :'ped' and not anulada), 'con saldo inicial suelto no se crean cuotas solas');
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select motivo = 'saldo_inicial' and saldo_id = :'saldo' and not saldo_coincide and gestiona and total = 80550
                            from public.pedidos_sin_cuotas() where pedido_id = :'ped'), 'Tesorería ve el pedido con la factura 70 por unir');
reset role;

-- Controles de armar_cuotas_con_saldo.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.armar_cuotas_con_saldo(%L, %L)', :'ped', :'saldo')) like 'Unir saldos iniciales lo hacen%',
                         'el comercial no arma cuotas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.armar_cuotas_con_saldo(%L, %L, %L)', :'ped', :'saldo',
                           '{"termino":"contra_entrega","pagado_antes":true,"factura_numero":"68","factura_fecha":"' || (current_date - 3) || '"}'))
                         like 'Escriba de dónde sale%', 'pago anterior sin referencia: error');
select pg_temp.verificar(pg_temp.error_de(format('select public.armar_cuotas_con_saldo(%L, %L, %L)', :'ped', :'saldo', '{"factura_numero":"68"}'))
                         like 'Anote número y fecha%', 'factura sin fecha: error');

-- Caso Cari: 90 t contra entrega (factura 68, ya pagada antes del sistema) + 60 t a crédito (factura 70).
select pg_temp.verificar(public.armar_cuotas_con_saldo(:'ped', :'saldo', jsonb_build_object(
  'termino', 'contra_entrega', 'factura_numero', '68', 'factura_fecha', current_date - 3, 'pagado_antes', true,
  'fecha_pago', current_date - 3, 'referencia', 'factura 68, extracto Towerbank')) = 2, 'cuotas armadas');
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'ped' and not anulada), 'el pedido vale 80.550 en 2 cuotas');
select pg_temp.verificar((select toneladas = 90 and monto = 48330 and estado = 'pagada' and factura_numero = '68'
                            from public.cuotas_cxc(null, :'ped') where numero = 1), 'cuota 1: 90 t, 48.330, pagada antes del sistema');
select pg_temp.verificar((select toneladas = 60 and monto = 32220 and saldo = 32220 and factura_numero = '70' and vence_el = current_date + 1
                            from public.cuotas_cxc(null, :'ped') where numero = 2), 'cuota 2: 60 t, factura 70 con su vencimiento');
select pg_temp.verificar((select sum(saldo) = 32220 from public.cuotas_cxc(:'cli', null)), 'el cliente debe solo 32.220 (sin doble cobro)');
select pg_temp.verificar((select count(*) = 0 from public.pedidos_sin_cuotas() where pedido_id = :'ped'), 'el pedido sale del aviso');
select pg_temp.verificar(pg_temp.error_de(format('select public.armar_cuotas_con_saldo(%L, %L)', :'ped', :'saldo')) is not null, 'no se arma dos veces');
reset role;
select pg_temp.verificar((select anulada from public.cxc_cuotas where id = :'saldo'), 'el saldo inicial quedó unido (anulado)');
select pg_temp.verificar((select count(*) = 1 from public.cxc_abonos where cliente_id = :'cli' and origen = 'saldo_inicial' and estado = 'confirmado' and monto = 48330),
                         'abono «pagado antes del sistema» confirmado');
-- Un cambio posterior de toneladas sigue proponiendo el ajuste automático.
update public.pedidos set toneladas = 151 where id = :'ped';
select pg_temp.verificar((select sum(j.monto) = 537 from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id
                           where q.pedido_id = :'ped' and j.estado = 'propuesto'), 'cambio de toneladas: ajuste automático de 537');
update public.pedidos set toneladas = 150 where id = :'ped';

-- Cliente sin saldo inicial: el precio genera las cuotas como antes.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli2', 'Harina 481b', :'dst', 'CPT', 'confirmado', 100, current_date + 30, :'com', now()) returning id as ped2 \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'ped2', 500, 'USD', 'credito', 30, 'transferencia');
select pg_temp.verificar((select count(*) >= 1 and sum(monto) = 50000 from public.cxc_cuotas where pedido_id = :'ped2' and not anulada), 'sin saldo inicial: cuotas automáticas');

-- Pedido cumplido sin precio: sigue en el aviso.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli2', 'Harina 481c', :'dst', 'CPT', 'cumplido', 29, current_date + 30, :'com', now()) returning id as ped3 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select motivo = 'sin_precio' and estado = 'cumplido' and despachado = 0 from public.pedidos_sin_cuotas() where pedido_id = :'ped3'),
                         'pedido cumplido sin precio sigue en el aviso');
reset role;
