-- F3 · Ciclo comercial. Ejemplo del plan: pedido de 100 t, 60 despachadas, 55 aceptadas y 5 en tránsito, con un transbordo.
-- Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select public.erp__hoy() as hoy \gset

insert into auth.users (email) values ('gg569@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con569@reynales.test') returning id as con \gset
insert into auth.users (email) values ('com569@reynales.test') returning id as com \gset
insert into auth.users (email) values ('co2569@reynales.test') returning id as co2 \gset
insert into auth.users (email) values ('log569@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'co2');
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora');

insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 569', 'PE', '5690001') returning id as cli, tercero_id as ter \gset
insert into public.clientes (razon_social, pais, nit_ruc, comercial_id) values ('Otro 569', 'BO', '5690002', :'co2') returning id as cli2, tercero_id as ter2 \gset
select id as dst from public.ubicaciones where tipo <> 'fabrica' limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 569') returning id as t \gset
insert into public.conductores (transportista_id, nombre) values (:'t', 'Chofer 569') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', '5691ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', '5692ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', '5693ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', '5694ABC') returning id as v4 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 569', :'dst', 'CPT', 'en_ejecucion', 100, :'hoy'::date + 30, now()) returning id as ped \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 569', :'dst', 'CPT', 'confirmado', 30, :'hoy'::date + 60, now()) returning id as ped2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli2', 'Harina 569', :'dst', 'CPT', 'confirmado', 30, :'hoy'::date + 60, now()) returning id as ajeno \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
values (:'ped', 1, 30, :'hoy', :'hoy'::date + 5, 'en_curso', 1) returning id as e1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
values (:'ped', 2, 30, :'hoy', :'hoy'::date + 5, 'en_curso', 1) returning id as e2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', (select id from public.ubicaciones where tipo = 'fabrica' limit 1), :'dst', :'e1') returning id as m1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', (select id from public.ubicaciones where tipo = 'fabrica' limit 1), :'dst', :'e2') returning id as m2 \gset
-- El recorrido físico tiene sus propias pruebas: aquí se deja el estado final de cada camión.
set local session_replication_role = replica;
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t', :'ch', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m2', :'t', :'ch', :'v2') returning id as a2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m2', :'t', :'ch', :'v3', 2) returning id as b1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m2', :'t', :'ch', :'v4', 2) returning id as b2 \gset
update public.asignaciones set etapa = 'entregado', toneladas_cargadas = 30, peso_bruto_kg = 45000, tara_kg = 15000, fin_carga = now() where id in (:'a1', :'a2');
update public.asignaciones set etapa = 'entregado', toneladas_declaradas = 25 where id = :'b1';
update public.asignaciones set etapa = 'en_ruta', toneladas_declaradas = 5 where id = :'b2';
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, kg_despachados, origen) values (:'a1', 'Almacén cliente', 30000, 30000, 'logistica'), (:'b1', 'Almacén cliente', 25000, 25000, 'logistica');
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
select x, (select id from public.productos where tipo_material = 'terminado' limit 1), 'L569', 'saco_50', 600, 30000 from unnest(array[:'a1', :'a2']::uuid[]) x;
set local session_replication_role = origin;
create function pg_temp.c(p uuid, k text) returns numeric language sql as $$ select (public.erp_ciclo_pedido(p) ->> k)::numeric $$;

-- 1. Cantidades: el ejemplo del plan.
select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.c(:'ped', 'despachado_kg') = 60000, '60 t despachadas: el transbordo no cuenta dos veces');
select pg_temp.verificar(pg_temp.c(:'ped', 'aceptado_kg') = 55000 and pg_temp.c(:'ped', 'despachado_kg') - pg_temp.c(:'ped', 'entregado_kg') = 5000, '55 t aceptadas y 5 t en tránsito');
select pg_temp.verificar(pg_temp.c(:'ped', 'pedido_kg') - pg_temp.c(:'ped', 'despachado_kg') = 40000 and pg_temp.c(:'ped', 'pedido_kg') - pg_temp.c(:'ped', 'aceptado_kg') = 45000, '40 t por despachar y 45 t por aceptar');
select pg_temp.verificar(public.erp_ciclo_pedido(:'ped') -> 'compromiso' = 'null' and pg_temp.c(:'ped', 'saldo') = 0, 'sin venta registrada no se inventa un importe ni hay deuda');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_ciclo_pedido(%L)', :'ajeno')) like '%no existe%' and not (public.erp_ciclo_lista() @> jsonb_build_array(jsonb_build_object('id', :'ajeno'))), 'Comercial no ve el pedido del cliente de otro comercial');

-- 2. Vínculo venta–pedido.
select pg_temp.verificar(public.erp_pedidos_sin_venta(:'ter') @> jsonb_build_array(jsonb_build_object('id', :'ped')), 'el pedido se ofrece para registrar su venta');
select public.erp_venta_registrar(jsonb_build_object('tipo', 'exportacion', 'documento', 'contrato', 'tercero_id', :'ter', 'toneladas', 100, 'moneda', 'USD', 'precio_t', 500, 'incoterm', 'CPT Lima',
  'forma_pago', 'anticipo_y_saldo', 'anticipo_aplicacion', 'proporcional', 'anticipo_pct', 30, 'plazo_dias', 0, 'facturacion', 'camion')) as venta \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_venta_vincular(%L, %L)', :'venta', :'ajeno')) like '%no existe%', 'no se vincula un pedido ajeno');
select public.erp_venta_vincular(:'venta', :'ped');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_venta_registrar(%L)', jsonb_build_object('tipo', 'nacional', 'tercero_id', :'ter', 'precio_t', 1, 'moneda', 'BOB', 'forma_pago', 'contado', 'pedido_id', :'ped'))) like '%ya tiene su venta%',
  'un pedido tiene una sola venta: el compromiso no se duplica');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_venta_vincular(%L, %L)', :'venta', :'ped2')) like '%motivo%', 'cambiar de pedido exige motivo');
select pg_temp.verificar(not (public.erp_pedidos_sin_venta() @> jsonb_build_array(jsonb_build_object('id', :'ped'))), 'con venta, el pedido ya no se ofrece');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_venta_vincular(%L, %L, %L)', :'venta', :'ajeno', 'Prueba de otro cliente')) like '%otro cliente%', 'la venta y el pedido son del mismo cliente');
select public.erp_venta_decidir(:'venta', true, null);
select pg_temp.verificar(pg_temp.c(:'ped', 'compromiso') = 50000 and pg_temp.c(:'ped', 'facturado') = 0 and pg_temp.c(:'ped', 'saldo') = 0, 'compromiso de USD 50.000 y deuda cero: pedir no es deber');
select pg_temp.verificar(pg_temp.c(:'ped', 'por_facturar_kg') = 60000, '60 t despachadas sin factura');
reset role;

-- 3. Anticipo, factura, cobro parcial y cheque.
insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, uso, clase) values ('Banco 569', 'USD', 'corriente', '5690', 'cobros_pagos', 'banco') returning id as ban \gset
insert into public.erp_cobros (tipo, tercero_id, venta_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('anticipo', :'ter', :'venta', :'hoy'::date - 3, 'USD', 6.96, 15000, 'transferencia', :'ban', 'confirmado', now()) returning id as ant \gset
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.c(:'ped', 'anticipo') = 15000 and pg_temp.c(:'ped', 'saldo') = 0, 'el anticipo queda a favor del cliente, sin factura todavía');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'venta', 'numero', 'E-569-1', 'fecha', :'hoy', 'camiones', jsonb_build_array(:'a1'))) as f1 \gset
select pg_temp.verificar(pg_temp.c(:'ped', 'facturado') = 15000 and pg_temp.c(:'ped', 'cobrado') = 4500 and pg_temp.c(:'ped', 'saldo') = 10500 and pg_temp.c(:'ped', 'anticipo') = 10500,
  'factura de USD 15.000: se aplica el 30 % del anticipo y quedan 10.500 de deuda y 10.500 de anticipo');
select pg_temp.verificar(pg_temp.c(:'ped', 'facturado_kg') = 30000 and pg_temp.c(:'ped', 'por_facturar_kg') = 30000, '30 t facturadas y 30 t por facturar');
select pg_temp.verificar(pg_temp.c(:'ped', 'compromiso') = 50000, 'el compromiso no cambia al facturar: se muestra aparte de la deuda');
reset role;
insert into public.erp_cobros (tipo, tercero_id, venta_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, cheque_numero, cheque_fecha, cheque_banco) values ('cobro', :'ter', :'venta', :'hoy', 'USD', 6.96, 5000, 'cheque', :'ban', 'en_cartera', 'CH-569', :'hoy'::date + 5, 'Banco cliente') returning id as che \gset
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.c(:'ped', 'cheques') = 5000 and pg_temp.c(:'ped', 'saldo') = 10500, 'el cheque en cartera se ve aparte y no baja la deuda');
select public.erp_cobro_confirmar(:'che');
select pg_temp.verificar(pg_temp.c(:'ped', 'cheques') = 0 and pg_temp.c(:'ped', 'saldo') = 5500, 'acreditado, la deuda baja a 5.500');
select public.erp_cobro_rechazar(:'che', 'Cheque devuelto por el banco');
select pg_temp.verificar(pg_temp.c(:'ped', 'saldo') = 10500 and (public.erp_ciclo_pedido(:'ped') -> 'cobros') @> '[{"estado":"rechazado"}]', 'devuelto, la deuda vuelve a 10.500 y el cheque sigue en el historial');

-- 4. Trazabilidad completa y coincidencia con el resto del ERP.
select pg_temp.verificar((select jsonb_array_length(d -> 'envios') = 2 and (d #>> '{envios,0,camiones,0,factura}') = 'E-569-1' and jsonb_array_length(d #> '{envios,1,camiones}') = 3
  and (d #>> '{facturas,0,numero}') = 'E-569-1' and (d #>> '{cobros,0,aplicaciones,0,factura}') = 'E-569-1' from public.erp_ciclo_pedido(:'ped') d), 'del pedido al envío, camión, factura y cobro');
select pg_temp.verificar((select (x ->> 'saldo')::numeric from jsonb_array_elements(public.erp_ciclo_lista()) x where x ->> 'id' = :'ped') = (select sum(saldo) from public.fin_consolidado_detalle('por_cobrar', 'USD') where titular_id = :'ter'),
  'el saldo del pedido es el mismo de la cartera consolidada');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_venta_vincular(%L, %L, %L)', :'venta', :'ped2', 'Cambio después de facturar')) like '%camiones de otro pedido%', 'con camiones facturados, la venta no cambia de pedido');
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'tercero_id', :'ter', 'toneladas', 30, 'moneda', 'USD', 'precio_t', 400, 'forma_pago', 'contado', 'pedido_id', :'ped2')) as venta2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'venta2', 'numero', 'N-569', 'camiones', jsonb_build_array(:'a2')))) like '%es del pedido%', 'un camión no se factura contra la venta de otro pedido');
select public.erp_factura_anular(:'f1', 'Error en el número');
select pg_temp.verificar(pg_temp.c(:'ped', 'facturado') = 0 and pg_temp.c(:'ped', 'por_facturar_kg') = 60000 and pg_temp.c(:'ped', 'anticipo') = 15000, 'anulada la factura, vuelve a estar por facturar y el anticipo queda libre');
reset role;
-- Varios camiones en una factura.
update public.erp_ventas set facturacion = 'pedido' where id = :'venta';
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'venta', 'numero', 'E-569-2', 'fecha', :'hoy', 'camiones', jsonb_build_array(:'a1', :'a2'))) as f2 \gset
select pg_temp.verificar(pg_temp.c(:'ped', 'facturado') = 30000 and pg_temp.c(:'ped', 'facturado_kg') = 60000 and pg_temp.c(:'ped', 'por_facturar_kg') = 0 and (public.erp_ciclo_pedido(:'ped') #>> '{facturas,0,camiones}') = '2', 'una factura por los dos camiones: 60 t una sola vez');
reset role;

-- 5. T17 + A09: nota local de Bs 2.300 cobrada sin factura; la factura llega después.
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, uso) values ('Caja 569', 'BOB', 'efectivo', 'caja', 'cobros') returning id as caja \gset
insert into public.vl_plantas (unidad_id, prefijo, caja_id, activa) values (:'yac', 'YAC', :'caja', true) on conflict (unidad_id) do update set caja_id = excluded.caja_id, activa = true;
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 569', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as pro \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.vl_precio_fijar(:'yac', :'pro', 230, null);
reset role; select pg_temp.como(:'com'); set local role authenticated;
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ter', 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'pro', 'sacos', 10)))) as nota \gset
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ter', 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'pro', 'sacos', 10)))) as nota2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'nota', 'F-1', :'hoy')) like '42501%', 'Comercial no anota la factura');
reset role; select pg_temp.como(:'con'); set local role authenticated;
select public.vl_cobrar(:'nota', '{"medio":"efectivo"}');
select public.vl_cobrar(:'nota2', '{"medio":"efectivo"}');
select jsonb_agg(x) as sinf from jsonb_array_elements(public.erp_facturacion(:'hoy', :'hoy')) x where x ->> 'nota_id' = :'nota' \gset
select pg_temp.verificar((:'sinf'::jsonb #>> '{0,clase}') = 'nota_sin_factura' and (:'sinf'::jsonb #>> '{0,saldo}')::numeric = 0, 'cobrada sin factura: figura como nota sin factura, saldo cero');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'nota', 'S/F', :'hoy')) like '%número de la factura%', '«S/F» no es un número');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'nota', 'F-1', :'hoy'::date + 1)) like '%hasta hoy%', 'la factura no lleva fecha futura');
select public.vl_factura_vincular(:'nota', 'F-1', :'hoy');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'nota2', 'f-1', :'hoy')) like '%ya está en la nota%', 'el mismo número no va en dos notas');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'nota', 'F-2', :'hoy')) like '%motivo%', 'cambiar el número exige motivo');
reset role;
select pg_temp.verificar((select count(*) = 1 and sum(total) = 2300 and bool_and(not inicial) and bool_and(public.erp__saldo_factura(id) = 0) from public.erp_facturas where nota_venta_id = :'nota'),
  'T17: una sola venta de Bs 2.300, saldo cero, y no queda como saldo de apertura');
select pg_temp.verificar((select count(distinct a.cobro_id) = 1 and sum(a.monto) = 2300 from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id where f.nota_venta_id = :'nota' and a.activa), 'T17: un solo cobro');
select pg_temp.verificar((select codigo <> factura_numero and factura_numero = 'F-1' and factura_fecha = :'hoy' from public.vl_notas where id = :'nota') and (select count(*) = 1 from public.erp_vinculos where origen_id = :'nota'), 'T17: la nota y su factura se distinguen y queda quién la anotó');

-- 6. A24: nacional, exportación y notas sin factura, por separado.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select sum((x ->> 'total')::numeric) filter (where x ->> 'clase' = 'exportacion' and x ->> 'estado' = 'emitida') = 30000 and count(*) filter (where x ->> 'clase' = 'exportacion' and x ->> 'estado' = 'anulada') = 1
    and sum((x ->> 'total')::numeric) filter (where x ->> 'clase' = 'nota_con_factura') = 2300 and sum((x ->> 'total')::numeric) filter (where x ->> 'clase' = 'nota_sin_factura') = 2300
  from jsonb_array_elements(public.erp_facturacion(:'hoy', :'hoy')) x where x ->> 'nit' = '5690001'), 'A24: exportación USD 30.000, nota con factura Bs 2.300 y nota sin factura Bs 2.300; la anulada se ve aparte');
reset role;
-- 6 bis. Fecha de emisión: la nota se vendió el 14/12/2026 y su factura se emitió el 17/12/2026; otra pasó de año.
reset role;
insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado)
select :'yac', 569000 + g, 'NV-569-' || g, (array['2026-12-14', '2025-12-30', '2026-12-14', '2026-12-10'])[g]::date, :'ter', 'retiro', 'contado', 100, 100, 'por_cobrar' from generate_series(1, 4) g;
set local session_replication_role = replica;
insert into public.erp_facturas (numero, nota_venta_id, tercero_id, fecha, moneda, tc, sacos, peso_saco_kg, kg, precio_t, importe, flete, vence_fijo)
select n.codigo, n.id, n.tercero_id, n.fecha, 'BOB', 1, 1, 50, 50, 2000, 100, 0, n.fecha from public.vl_notas n where n.codigo like 'NV-569-%';
update public.vl_notas n set estado = 'salio', factura_id = f.id, salida_en = (n.fecha + 1)::timestamptz + interval '12 hours' from public.erp_facturas f where f.nota_venta_id = n.id and n.codigo like 'NV-569-%';
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('cobro', :'ter', '2026-12-15', 'BOB', 1, 100, 'efectivo', :'caja', 'confirmado', now()) returning id as cob \gset
insert into public.erp_cobro_aplicaciones (cobro_id, factura_id, monto, fecha) select :'cob', factura_id, 100, '2026-12-15' from public.vl_notas where codigo = 'NV-569-1';
set local session_replication_role = origin;
select id as n1, factura_id as nf1 from public.vl_notas where codigo = 'NV-569-1' \gset
select id as n2 from public.vl_notas where codigo = 'NV-569-2' \gset
select id as n3, factura_id as nf3 from public.vl_notas where codigo = 'NV-569-3' \gset
select id as n4 from public.vl_notas where codigo = 'NV-569-4' \gset
create function pg_temp.en(d date, h date, doc text) returns jsonb language sql as $$ select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(public.erp_facturacion(d, h)) x where x ->> 'documento' = doc $$;
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(jsonb_array_length(pg_temp.en('2026-12-01', '2026-12-15', 'NV-569-1')) = 1, 'sin factura, la nota del 14/12 figura en la primera quincena como nota sin factura');
select public.vl_factura_vincular(:'n1', 'F-1000', '2026-12-17');
select pg_temp.verificar(jsonb_array_length(pg_temp.en('2026-12-01', '2026-12-15', 'NV-569-1')) = 0 and jsonb_array_length(pg_temp.en('2026-12-16', '2026-12-31', 'NV-569-1')) = 1 and jsonb_array_length(pg_temp.en('2026-12-01', '2026-12-31', 'NV-569-1')) = 1,
  'emitida el 17/12, la factura entra una sola vez y en la segunda quincena');
select pg_temp.verificar((select x ->> 'fecha_venta' = '2026-12-14' and x ->> 'emision' = '2026-12-17' and x ->> 'fecha_despacho' = '2026-12-15' and x ->> 'fecha_cobro' = '2026-12-15' and x ->> 'fecha_vencimiento' is not null
    and (x ->> 'total')::numeric = 100 and (x ->> 'saldo')::numeric = 0 from jsonb_array_elements(pg_temp.en('2026-12-16', '2026-12-31', 'NV-569-1')) x), 'venta, despacho, emisión, vencimiento y cobro quedan por separado');
select public.vl_factura_vincular(:'n2', 'F-2000', '2026-01-05', null, '{"sucursal":"9"}');
select pg_temp.verificar(jsonb_array_length(pg_temp.en('2025-12-01', '2025-12-31', 'NV-569-2')) = 0 and jsonb_array_length(pg_temp.en('2026-01-01', '2026-01-31', 'NV-569-2')) = 1, 'vendida en diciembre y facturada en enero: va al año de la factura');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'n1', 'F-1000', '2026-12-18')) like '%motivo%', 'cambiar la fecha de emisión exige motivo');
select public.vl_factura_vincular(:'n1', 'F-1000', '2026-12-18', 'Fecha mal copiada');
select pg_temp.verificar((select jsonb_array_length(h) = 2 and h #>> '{1,antes}' = 'F-1000 del 17/12/2026' and h #>> '{1,despues}' = 'F-1000 del 18/12/2026' from public.vl_factura_historial(:'n1') h), 'el historial conserva las dos fechas y el motivo');
reset role;
select pg_temp.verificar((select count(*) = 1 and bool_and(fecha = '2026-12-14') and sum(total) = 100 from public.erp_facturas where nota_venta_id = :'n1') and (select count(*) = 1 from public.erp_cobro_aplicaciones where factura_id = :'nf1' and activa),
  'una venta, un cobro y la misma deuda: anotar la factura no mueve la fecha de la cuenta');
update public.vl_notas set factura_numero = 'F-SINFECHA' where id = :'n4';

-- 6 ter. Mismo número en otra sucursal o con otra autorización.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select jsonb_typeof(x -> 'emision') = 'null' and x ->> 'factura' = 'F-SINFECHA' and x ->> 'fecha_venta' = '2026-12-10' from jsonb_array_elements(pg_temp.en('2026-12-01', '2026-12-31', 'NV-569-4')) x), 'con número y sin fecha de emisión queda pendiente de regularización: no se le inventa una fecha');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'n3', 'F-1000', '2026-12-17')) like '%ya está en la nota%', 'el mismo número sin nada que los distinga se rechaza');
select public.erp_factura_identificar(:'nf1', '{"sucursal":"0","punto_venta":"1","autorizacion":"ABC123DEF"}');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L)', :'n3', 'F-1000', '2026-12-17')) like '%ya está en la nota%', 'si a una le falta la sucursal, sigue sin distinguirse');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_factura_vincular(%L, %L, %L, null, %L)', :'n3', 'F-1000', '2026-12-17', '{"sucursal":"2","autorizacion":"abc123def"}')) like '%autorización ya está%', 'la misma autorización no va en dos documentos');
select public.vl_factura_vincular(:'n3', 'F-1000', '2026-12-17', null, '{"sucursal":"2"}');
select pg_temp.verificar((select count(*) = 2 and count(distinct x ->> 'sucursal') = 2 from jsonb_array_elements(public.erp_facturacion('2026-12-16', '2026-12-31')) x where x ->> 'factura' = 'F-1000'), 'el mismo número en dos sucursales: los dos documentos figuran');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_factura_identificar(%L, %L)', :'nf1', '{"sucursal":"3"}')) like '%motivo%', 'cambiar la identificación exige motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_factura_identificar(%L, %L)', :'nf3', '{"sucursal":"dos"}')) like '%son números%', 'la sucursal es un número');
reset role;

-- 6 quáter. Nota de crédito, documento sin camión, reparto exacto y ventas FCA.
select pg_temp.como(:'com'); set local role authenticated;
select public.erp_venta_registrar(jsonb_build_object('tipo', 'exportacion', 'documento', 'contrato', 'tercero_id', :'ter', 'toneladas', 30, 'moneda', 'USD', 'precio_t', 480, 'incoterm', 'FCA Yacuiba', 'forma_pago', 'credito', 'plazo_dias', 30, 'facturacion', 'camion')) as fca \gset
reset role;
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en) values (:'cli', 'Harina 569', :'dst', 'FCA', 'confirmado', 30, :'hoy'::date + 60, now()) returning id as pfca \gset
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_venta_vincular(:'fca', :'pfca'); select public.erp_venta_decidir(:'fca', true, null);
select pg_temp.verificar(pg_temp.c(:'pfca', 'compromiso') = 14400 and pg_temp.c(:'pfca', 'saldo') = 0, 'FCA: compromiso de USD 14.400 y ninguna deuda, igual que CPT');
reset role;
insert into public.erp_facturas (numero, venta_id, tercero_id, fecha, moneda, tc, kg, precio_t, importe, flete) values ('E-569-9', :'fca', :'ter', :'hoy', 'USD', 6.96, 1000, 480, 480, 0) returning id as sincam \gset
insert into public.erp_notas_credito (factura_id, tercero_id, tipo, fecha, moneda, monto, motivo, estado) values (:'sincam', :'ter', 'otro', :'hoy', 'USD', 0.01, 'Ajuste de prueba', 'aprobada');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.c(:'pfca', 'facturado') = 480 and pg_temp.c(:'pfca', 'acreditado') = 0.01 and pg_temp.c(:'pfca', 'saldo') = 479.99, 'una factura sin camión cuenta en el pedido de su venta y la nota de crédito baja un centavo exacto');
reset role;
select pg_temp.verificar((select sum(public.erp__porcion(100.00, i / 3.0, case when i = 2 then 1 else (i + 1) / 3.0 end)) = 100.00 from generate_series(0, 2) i), 'repartir Bs 100,00 en tres partes suma Bs 100,00');

-- 6 quinquies. Períodos reportados: la versión informada no cambia; la corrección lleva motivo, usuario y fecha.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(public.erp_facturacion_reportar('2026-12-01', '2026-12-15') = 1, 'se guarda la primera quincena como se informó');
select pg_temp.verificar(pg_temp.error_de('select public.erp_facturacion_reportar(''2026-12-01'', ''2026-12-15'', ''Sin cambios'')') like '%no cambió%', 'sin cambios no se crea otra versión');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_facturacion_reportar(%L, %L)', :'hoy', :'hoy')) like '%no terminó%', 'un período en curso no se reporta');
select pg_temp.verificar((select not (x ->> 'cambio')::boolean from jsonb_array_elements(public.erp_facturacion_periodos()) x where x ->> 'hasta' = '2026-12-15'), 'recién guardado, coincide con el sistema');
select public.vl_factura_vincular(:'n4', 'F-SINFECHA', '2026-12-11', 'Fecha comprobada en la factura');
select pg_temp.verificar((select (x ->> 'cambio')::boolean from jsonb_array_elements(public.erp_facturacion_periodos()) x where x ->> 'hasta' = '2026-12-15'), 'regularizar una factura del período se permite y lo marca como cambiado');
select pg_temp.verificar(pg_temp.error_de('select public.erp_facturacion_reportar(''2026-12-01'', ''2026-12-15'')') like '%motivo%', 'la versión corregida exige motivo');
select pg_temp.verificar(public.erp_facturacion_reportar('2026-12-01', '2026-12-15', 'Se comprobó la fecha de una factura') = 2, 'la corrección es la versión 2');
select pg_temp.verificar((select jsonb_array_length(v) = 2 and (select jsonb_typeof(x -> 'emision') from jsonb_array_elements(v #> '{0,filas}') x where x ->> 'documento' = 'NV-569-4') = 'null'
    and (select x ->> 'emision' from jsonb_array_elements(v #> '{1,filas}') x where x ->> 'documento' = 'NV-569-4') = '2026-12-11' and v #>> '{1,motivo}' like 'Se comprobó%' and v #> '{1,en}' is not null
  from public.erp_facturacion_versiones('2026-12-01', '2026-12-15') v), 'se conservan lo informado y lo corregido, con motivo, usuario y fecha');
select pg_temp.verificar(pg_temp.error_de('update public.erp_reportes_facturacion set motivo = ''Otro motivo''') like '42501%', 'una versión guardada no se edita');
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.erp_facturacion_reportar(''2026-12-01'', ''2026-12-15'', ''Prueba de permiso'')') like '42501%' and pg_temp.error_de('select public.erp_facturacion_versiones(''2026-12-01'', ''2026-12-15'')') like '42501%'
  and pg_temp.error_de('select public.erp_facturacion_periodos()') like '42501%', 'Comercial no guarda ni ve los períodos reportados');
reset role;

-- 7. Permisos.
select pg_temp.como(:'log'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.erp_ciclo_lista()') like '42501%' and pg_temp.error_de(format('select public.erp_ciclo_pedido(%L)', :'ped')) like '42501%'
  and pg_temp.error_de('select public.erp_facturacion(current_date, current_date)') like '42501%', 'Logística no ve importes');
reset role; select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_factura_identificar(%L, %L)', :'nf1', '{}')) like '42501%', 'Comercial no cambia la identificación de una factura');
select pg_temp.verificar(pg_temp.error_de('select public.erp_facturacion(current_date, current_date)') like '42501%' and pg_temp.error_de('select * from public.erp__ciclo()') like '42501%', 'Comercial no ve el control de facturación ni las funciones internas');
select pg_temp.verificar(pg_temp.error_de('select * from public.erp_vinculos') like '42501%' and pg_temp.error_de('insert into public.erp_vinculos (origen_tipo, origen_id, despues) values (''venta'', gen_random_uuid(), ''x'')') like '42501%', 'la bitácora no se lee ni se escribe directo');
reset role;
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname ~ '^(erp_ciclo|erp__ciclo|erp_facturacion|erp_venta_vincular|vl_factura_vincular|erp_pedidos_sin_venta|erp_factura_identificar|erp__factura_identidad|erp__otra_serie|erp__porcion|vl_factura_historial)' and has_function_privilege('anon', p.oid, 'execute')), 'nada queda abierto sin sesión');
rollback;
