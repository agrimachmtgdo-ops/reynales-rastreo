-- Peso real, inventario, facturación, estibaje y comprobante de cada venta según su unidad, y el ajuste explícito cuando se facturó otro peso. Datos inventados; se deshace al final.
\ir apoyo/682_contado.sql
create function pg_temp.f(p uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.conciliacion_ventas(public.erp__hoy() - 5, public.erp__hoy())) x where p::text in (x ->> 'id', x ->> 'factura_id') $$;
create function pg_temp.n(p uuid, k text) returns numeric language sql as $$ select (pg_temp.f(p) ->> k)::numeric $$;
create function pg_temp.d(p_kg text) returns jsonb language sql as $$ select jsonb_build_object('kg_ultimo', p_kg, 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 684') $$;
select pg_temp.verificar(has_function_privilege('authenticated', 'public.conciliacion_ventas(date,date)', 'execute') and not has_function_privilege('anon', 'public.conciliacion_ventas(date,date)', 'execute')
  and not has_function_privilege('authenticated', 'public.conciliacion__complementaria(uuid)', 'execute') and not has_table_privilege('authenticated', 'public.ventas_ajustes_peso', 'select'), 'permisos: solo por sus funciones');
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla 684', 'Jefe inventado', :'terb') returning id as cua \gset
select public.fijar_tarifa_estiba('saco_50', 0.5);

-- ═════ Venta local por saco: el peso no cambia el importe ═════
select pg_temp.lote('HU-684-1', :'hi', 10) as l1 \gset
select pg_temp.nota(:'ter', :'yac', :'hi', 684001, 10, 'credito') as n1 \gset
select id as fn1 from public.erp_facturas where nota_venta_id = :'n1' \gset
select pg_temp.como(:'alm'); select pg_temp.vl_carga(:'n1', :'l1', pg_temp.d('46'));
select pg_temp.como(:'gg');
select pg_temp.verificar((select f ->> 'unidad' = 'saco' and (f ->> 'sacos')::int = 10 and (f ->> 'kg_nominal')::numeric = 500 and (f ->> 'kg_real')::numeric = 496 and (f ->> 'kg_inventario')::numeric = 496 and (f ->> 'saco_dif_kg')::numeric = -4 and (f ->> 'facturado')::numeric = 500
    and (f ->> 'comprobante_sacos')::int = 10 and (f ->> 'comprobante_kg')::numeric = 496 and (f ->> 'ajuste_pendiente')::numeric = 0 and f ->> 'kg_facturado' is null and f ->> 'diferencias' like '%último saco está por conciliar%' from pg_temp.f(:'n1') f), 'por saco: 10 sacos, 500 kg nominales, 496 reales, importe de siempre y sin ajuste de factura');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, -4, null, ''Pesó menos'')', :'fn1')) like '%no tiene una diferencia de peso%', 'por saco no hay ajuste que proponer');
select pg_temp.verificar((select (d -> 'cargas' -> 0 ->> 'kg')::numeric = 496 from public.vl_nota_detalle(:'n1') d), 'el comprobante recibe el peso real de lo cargado');

-- ═════ Venta local a granel: por kilo ═════
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos) values (:'hi', 'HU-684-G', public.erp__hoy(), public.erp__hoy() + 90, 'granel', 'liberado', 'inventario_inicial', 3000) returning id as lg \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lg', 'inventario_inicial', 3000);
select pg_temp.nota(:'terb', :'yac', :'hi', 684002, 10) as n2 \gset
update public.vl_lineas set presentacion = 'granel', kg_unidad = 1, sacos = 1000, precio = 2, precio_lista = 2, importe = 2000 where nota_id = :'n2';
update public.vl_notas set forma_pago = 'credito', plazo_dias = 30, estado = 'lista', total = 2000, total_lista = 2000 where id = :'n2'; select public.vl__facturar(:'n2') as fn2 \gset
select pg_temp.como(:'alm'); select pg_temp.vl_carga(:'n2', :'lg');
select pg_temp.como(:'gg');
select pg_temp.verificar((select f ->> 'unidad' = 'kg' and (f ->> 'kg_facturado')::numeric = 1000 and (f ->> 'kg_real')::numeric = 1000 and (f ->> 'ajuste_pendiente')::numeric = 0 and f -> 'diferencias' = '[]' and f ->> 'sacos' is null from pg_temp.f(:'n2') f), 'a granel: 1.000 kg facturados, cargados y descontados; todo cuadra');

-- ═════ Venta con camión: por tonelada ═════
select tercero_id as tc from public.clientes where id = :'cli' \gset
select pg_temp.pedido(:'cli', :'hi', :'dst', 400, 10) as pe \gset
insert into public.erp_ventas (tipo, documento, tercero_id, pedido_id, producto_id, toneladas, moneda, precio_t, forma_pago, plazo_dias, estado) values ('nacional', 'pedido', :'tc', :'pe', :'hi', 20, 'BOB', 1000, 'credito', 30, 'aprobada') returning id as ve \gset
select pg_temp.lote('HU-684-' || n, :'hi', 20) from generate_series(3, 6) n \g /dev/null
create function pg_temp.camion_cargado(n int, p_kg text, p_ped uuid, p_cli uuid, p_org uuid, p_dst uuid, p_tr uuid, p_ch uuid, p_cua uuid) returns uuid language plpgsql as $$
declare a uuid := pg_temp.camion(p_ped, p_cli, p_org, p_dst, p_tr, p_ch, '684AA' || n);
begin
  perform public.cargar_lotes_camion(a, jsonb_build_array(jsonb_build_object('lote_id', (select id from public.lotes_producidos where codigo = 'HU-684-' || n), 'cantidad', 20) || pg_temp.d(p_kg)), gen_random_uuid()::text);
  update public.asignaciones set cuadrilla_id = p_cua where id = a;
  return a;
end $$;
select pg_temp.como(:'alm');
select pg_temp.camion_cargado(3, '30', :'pe', :'cli', :'org', :'dst', :'tr', :'ch', :'cua') as c3 \gset
select pg_temp.como(:'gg');
select pg_temp.verificar((select f ->> 'aviso' = 'Todavía sin factura.' and f ->> 'factura_id' is null and (f ->> 'kg_real')::numeric = 980 from pg_temp.f(:'c3') f), 'el viaje sin factura ya aparece');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '6843', 'camiones', jsonb_build_array(:'c3'))) as f3 \gset
select pg_temp.verificar((select f ->> 'aviso' like '%no está cerrada%' and (f ->> 'ajuste_pendiente')::numeric = 0 from pg_temp.f(:'f3') f), 'con la carga abierta avisa y no propone nada');
update public.asignaciones set fin_carga = now() where id = :'c3';
select pg_temp.verificar((select f ->> 'unidad' = 't' and (f ->> 'kg_facturado')::numeric = 980 and (f ->> 'facturado')::numeric = 980 and (f ->> 'kg_real')::numeric = 980 and (f ->> 'kg_inventario')::numeric = 980 and (f ->> 'ajuste_pendiente')::numeric = 0
    and (f ->> 'estiba_sacos')::int = 20 and (f ->> 'estiba_importe')::numeric = 10 and (f ->> 'comprobante_sacos')::int = 20 from pg_temp.f(:'f3') f), 'pedido con camión: ya se facturaba el peso real (980 kg) y el estibaje va por sus 20 sacos');

-- Se facturó el nominal y salieron 20 kg menos: a favor del cliente.
select pg_temp.como(:'alm'); select pg_temp.camion_cargado(4, '30', :'pe', :'cli', :'org', :'dst', :'tr', :'ch', :'cua') as c4 \gset
update public.asignaciones set fin_carga = now() where id = :'c4';
select pg_temp.como(:'con');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '6844', 'camiones', jsonb_build_array(:'c4'), 'kg', 1000, 'sacos', 20)) as f4 \gset
select pg_temp.verificar(pg_temp.n(:'f4', 'ajuste_pendiente') = -20 and pg_temp.f(:'f4') ->> 'diferencias' like '%se facturaron 1.000 kg y se entregaron 980 kg%', 'facturado de más: 20 Bs a favor del cliente, a la vista');
-- La paga entera antes del ajuste.
select pg_temp.cobro_nuevo(:'tc', :'bs', 1980, :'con', :'gg') as k4 \gset
create temp table orig as select to_jsonb(x) as f, (select jsonb_agg(to_jsonb(k) order by k.id) from public.erp_cobros k) as k, (select jsonb_agg(to_jsonb(m) order by m.id) from public.movimientos_lote m) as m from public.erp_facturas x where x.id = :'f4';
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, -20, null, ''Pesó menos'')', :'f4')) like '42501%' and pg_temp.error_de('select public.conciliacion_ventas(current_date, current_date)') like '42501%', 'Almacén no ve importes ni propone');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, -15, null, ''Pesó menos'')', :'f4')) like '%cambió mientras%' and pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, -20, null, '''')', :'f4')) like '%motivo%', 'solo por la diferencia que calcula el sistema y con motivo');
select public.conciliacion_ajuste_proponer(:'f4', -20, null, 'Último saco incompleto') as j4 \gset
select pg_temp.verificar(public.conciliacion_ajuste_proponer(:'f4', -20, null, 'Último saco incompleto') = :'j4' and (select count(*) = 1 from public.erp_notas_credito where factura_id = :'f4') and pg_temp.n(:'f4', 'ajuste_pendiente') = -20, 'repetir el envío no duplica; propuesto, sigue pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_decidir(%L, true, null)', :'j4')) like '42501%', 'quien propone no confirma');
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_decidir(%L, false, '''')', :'j4')) like '%motivo del rechazo%', 'rechazar pide motivo');
select public.conciliacion_ajuste_decidir(:'j4', true, null);
select pg_temp.verificar(pg_temp.n(:'f4', 'ajuste_pendiente') = 0 and pg_temp.n(:'f4', 'ajustado') = -20 and public.erp__saldo_factura(:'f4') = 0 and public.erp__disponible(:'k4') = 20 and (select f ->> 'estado' = 'confirmado' and f ->> 'via' = 'nota_credito' from jsonb_array_elements(pg_temp.f(:'f4') -> 'ajustes') f), 'confirmado: nota de crédito y 20 Bs vuelven a favor del cliente');
select pg_temp.verificar((select f = (select to_jsonb(x) from public.erp_facturas x where x.id = :'f4') and k = (select jsonb_agg(to_jsonb(c9) order by c9.id) from public.erp_cobros c9) and m = (select jsonb_agg(to_jsonb(m9) order by m9.id) from public.movimientos_lote m9) from orig), 'la factura emitida, el cobro y el inventario no cambiaron');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_decidir(%L, true, null)', :'j4')) like '%no está esperando%' and pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, -20, null, ''Otra vez'')', :'f4')) like '%no tiene una diferencia%', 'no se confirma ni se propone dos veces');

-- Se facturó el nominal y salieron 5 kg más: falta cobrar.
select pg_temp.como(:'adm'); insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) select id, 'ajuste', 'conteo', 5, 'Conteo con acta 684' from public.lotes_producidos where codigo = 'HU-684-5';
select pg_temp.como(:'alm'); select pg_temp.camion_cargado(5, '55', :'pe', :'cli', :'org', :'dst', :'tr', :'ch', :'cua') as c5 \gset
update public.asignaciones set fin_carga = now() where id = :'c5';
select pg_temp.como(:'con');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ve', 'numero', '6845', 'camiones', jsonb_build_array(:'c5'), 'kg', 1000, 'sacos', 20)) as f5 \gset
select pg_temp.verificar(pg_temp.n(:'f5', 'ajuste_pendiente') = 5 and pg_temp.error_de(format('select public.conciliacion_ajuste_proponer(%L, 5, null, ''Pesó de más'')', :'f5')) like '%número de la factura complementaria%', 'facturado de menos: 5 Bs por cobrar, con documento');
select public.conciliacion_ajuste_proponer(:'f5', 5, '6845-C', 'Último saco más pesado') as j5 \gset
select pg_temp.verificar((select count(*) = 1 from public.erp_facturas where venta_id = :'ve' and numero like '6845%'), 'propuesta, todavía no hay otra factura');
select pg_temp.como(:'gg');
select public.conciliacion_ajuste_decidir(:'j5', false, 'Falta el ticket');
select pg_temp.verificar(pg_temp.n(:'f5', 'ajuste_pendiente') = 5 and (select x ->> 'estado' = 'rechazado' and x ->> 'motivo_decision' = 'Falta el ticket' from jsonb_array_elements(pg_temp.f(:'f5') -> 'ajustes') x), 'rechazado, queda escrito y la diferencia sigue pendiente');
select pg_temp.como(:'con'); select public.conciliacion_ajuste_proponer(:'f5', 5, '6844', 'Con ticket 684') as j5 \gset
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_decidir(%L, true, null)', :'j5')) like '%Ya hay una factura vigente%', 'no repite un número vigente');
select public.conciliacion_ajuste_decidir(:'j5', false, 'Número repetido');
select pg_temp.como(:'con'); select public.conciliacion_ajuste_proponer(:'f5', 5, '6845-C', 'Con ticket 684') as j5 \gset
select pg_temp.como(:'gg'); select public.conciliacion_ajuste_decidir(:'j5', true, null);
select complementaria_id as fc from public.ventas_ajustes_peso where id = :'j5' \gset
select pg_temp.verificar((select importe = 5 and kg = 5 and precio_t = 1000 and tercero_id = :'tc' and fecha = public.erp__hoy() and estado = 'emitida' from public.erp_facturas where id = :'fc') and (select importe = 1000 and estado = 'emitida' from public.erp_facturas where id = :'f5') and pg_temp.n(:'f5', 'ajuste_pendiente') = 0, 'confirmado: factura complementaria de 5 Bs; la original no cambia');
select pg_temp.verificar(public.erp__saldo_factura(:'fc') = 5 and public.erp__disponible(:'k4') = 0 and public.erp__saldo_factura(:'f5') = 980, 'los 20 Bs a favor ya pagaron parte de la factura siguiente; los 5 nuevos quedan por cobrar');
-- Si se anula la complementaria, la diferencia vuelve a estar pendiente.
select public.erp_factura_anular(:'fc', 'Emitida por error');
select pg_temp.verificar(pg_temp.n(:'f5', 'ajuste_pendiente') = 5 and (select bool_or(x ->> 'estado' = 'anulado') from jsonb_array_elements(pg_temp.f(:'f5') -> 'ajustes') x), 'anulada la complementaria, vuelve a quedar pendiente');

-- Si el peso cambia entre proponer y confirmar, no se confirma una cifra vieja.
select pg_temp.como(:'con'); select public.conciliacion_ajuste_proponer(:'f5', 5, '6845-D', 'Con ticket 684') as j6 \gset
savepoint peso; set local session_replication_role = replica; update public.cargas_lote set kg = kg - 2 where asignacion_id = :'c5'; set local session_replication_role = origin; select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_ajuste_decidir(%L, true, null)', :'j6')) like '%cambiaron desde que se propuso%' and pg_temp.f(:'f5') ->> 'diferencias' like '%Inventario: salieron 1.005 kg y se cargaron 1.003 kg%', 'una cifra vieja no se confirma y la vista marca que el inventario no cuadra');
rollback to peso;

-- ═════ Lo que no se compara ═════
savepoint destino; update public.pedidos set punto_medicion = 'bodega' where id = :'pe'; select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.n(:'f5', 'ajuste_pendiente') = 0 and pg_temp.f(:'f5') ->> 'aviso' like '%medido en destino%', 'si se acordó el peso en destino, avisa y no propone ajuste');
rollback to destino;
savepoint balanza; update public.asignaciones set tara_kg = 10000, peso_bruto_kg = 11000 where id = :'c5'; select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.n(:'f5', 'ajuste_pendiente') = 0 and pg_temp.f(:'f5') ->> 'aviso' like '%neto de la balanza%', 'si se facturó el neto de la balanza, tampoco');
rollback to balanza;
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de('select public.conciliacion_ventas(current_date, current_date - 1)') like '%desde y hasta%' and pg_temp.error_de('select public.conciliacion_ventas(current_date - 200, current_date)') like '%tres meses%', 'el período es de hasta tres meses');
select pg_temp.verificar(public.conciliacion_yo() = '{"ve": true, "propone": true, "confirma": true}', 'la pantalla sabe qué puede hacer cada uno');
rollback;
