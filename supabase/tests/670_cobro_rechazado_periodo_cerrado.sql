-- Decisión 7 · Un cobro rechazado de un período cerrado se revierte en el período vigente: el cierre queda idéntico, la deuda vuelve por
-- el monto exacto, el dinero sale de la cuenta en la fecha efectiva y no hay reversiones dobles.
-- Todo dentro de una transacción que se deshace. Datos inventados.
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
select public.erp__hoy() as hoy, date_trunc('month', public.erp__hoy())::date as mes, date_trunc('month', public.erp__hoy() - interval '1 month')::date as mp \gset
select :'mes'::date - 1 as fin, greatest(:'mes'::date, :'hoy'::date - 1) as ayer \gset
insert into auth.users (email) values ('gg670@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('jaf670@prueba.test') returning id as jaf \gset
insert into auth.users (email) values ('con670@prueba.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{gerencia}', nombre = 'Gerente de prueba 670' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'jaf', :'con');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 670', 'BOB', 'corriente', 'banco', '0670') returning id as bs \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 670', 'USD', 'corriente', 'banco', '6700') returning id as us \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'bs', :'mp', 5000, 'aprobado'), (:'us', :'mp', 0, 'aprobado');
create function pg_temp.cliente(n int) returns uuid language sql as $$ insert into public.terceros (nombre, documento) values ('Cliente ' || n || ' 670', '670000' || n) returning id $$;
select pg_temp.cliente(1) as c1, pg_temp.cliente(2) as c2, pg_temp.cliente(3) as c3, pg_temp.cliente(4) as c4, pg_temp.cliente(5) as c5, pg_temp.cliente(6) as c6, pg_temp.cliente(7) as c7 \gset
create function pg_temp.factura(p_numero text, p_tercero uuid, p_fecha date, p_total numeric, p_moneda text default 'BOB', p_tc numeric default 1, p_venta uuid default null) returns uuid language sql as $$
  insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo, venta_id, kg, precio_t) values (p_numero, p_tercero, p_fecha, p_moneda, p_tc, p_total, p_venta is null, p_fecha + 10, p_venta, case when p_venta is not null then 4000 end, case when p_venta is not null then 100 end) returning id
$$;
-- Un cobro confirmado el mismo día del ingreso.
create function pg_temp.cobro(p_tercero uuid, p_cuenta uuid, p_fecha date, p_recibido numeric, p_por uuid, p_medio text default 'transferencia', p_moneda text default 'BOB', p_tc numeric default 1, p_comision numeric default 0, p_venta uuid default null) returns uuid language sql as $$
  insert into public.erp_cobros (tipo, venta_id, tercero_id, fecha, moneda, tc, recibido, comision, medio, cuenta_id, cheque_numero, cheque_fecha, estado, registrado_por, confirmado_en)
  values (case when p_venta is null then 'cobro' else 'anticipo' end, p_venta, p_tercero, p_fecha, p_moneda, p_tc, p_recibido, p_comision, p_medio, p_cuenta, case p_medio when 'cheque' then '670' end, case p_medio when 'cheque' then p_fecha end,
          'confirmado', p_por, p_fecha + interval '12 hours') returning id
$$;
create function pg_temp.v(p_rubro text, p_titular uuid, p_corte date) returns numeric language sql as $$
  select coalesce(sum(saldo), 0) from public.fin__partidas(p_corte) where rubro = p_rubro and titular_id = p_titular
$$;
-- Todo lo que se puede consultar del mes cerrado y del anterior: paquete, informes al corte, cuentas, conciliación, estados de cuenta y caja del día.
create function pg_temp.foto(p_mes date) returns text language sql as $$
  with f as (select (p_mes + interval '1 month - 1 day')::date fin)
  select jsonb_build_object(
    'paquete', public.erp__cierre_paquete(p_mes) - 'generado_en', 'previo', public.erp__cierre_paquete((p_mes - interval '1 month')::date) - 'generado_en',
    'partidas', (select jsonb_agg(to_jsonb(x) order by x::text) from f, public.fin__partidas(f.fin) x),
    'mitad', (select jsonb_agg(to_jsonb(x) order by x::text) from public.fin__partidas(p_mes + 14) x),
    'dif', (select jsonb_agg(to_jsonb(x) order by x::text) from f, public.erp_dif_cambio(p_mes, f.fin) x),
    'cuentas', (select jsonb_agg(to_jsonb(x) order by c.id, x.fecha, x.origen_id) from f, public.cuentas_bancarias c, public.erp_movimientos_cuenta(c.id, null, f.fin) x),
    'cuadre', (select jsonb_agg(to_jsonb(x) order by x.cuenta_id) from f, public.tes_cuadre(p_mes, f.fin) x),
    'conciliaciones', (select jsonb_agg(to_jsonb(x) order by k.id) from public.erp_conciliaciones k, public.erp_conciliacion_ver(k.id) x where k.mes <= p_mes),
    'estados', (select jsonb_agg(to_jsonb(x) order by t.id, m, x.n) from f, public.terceros t, unnest(array['BOB', 'USD']) m, public.fin_tercero_estado(t.id, 'cobrar', m, null, f.fin) x where t.documento like '670000%'),
    'cajas', (select jsonb_agg(public.vl_caja_dia(n.unidad_id, d::date) order by n.unidad_id, d) from f, (select distinct unidad_id from public.vl_notas) n, generate_series(p_mes, f.fin, interval '1 day') d)
  )::text
$$;
-- Todo cobro rechazado de más de una manera se delataría aquí: una entrada y una salida por cobro revertido, y ninguna aplicación vigente.
create function pg_temp.limpio() returns boolean language sql as $$
  select not exists (select 1 from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id where a.activa and k.estado <> 'confirmado')
     and not exists (select 1 from public.erp__movimientos() where origen_tipo in ('cobro', 'cobro_revertido') group by origen_id, origen_tipo having count(*) > 1)
     and not exists (select 1 from public.erp_facturas f where f.estado = 'emitida' and public.erp__saldo_factura(f.id) < 0)
$$;

-- ===== El mes pasado =====
-- 1: un cobro repartido en dos facturas. 2: dólares, parcial y con comisión. 3: anticipo de una venta. 4: 30 a favor y otro cobro libre. 5: cheque acreditado. 6: venta local.
select pg_temp.factura('670-1A', :'c1', :'mp', 100) as f1a, pg_temp.factura('670-1B', :'c1', :'mp'::date + 1, 200) as f1b, pg_temp.factura('670-2', :'c2', :'mp'::date + 1, 1000, 'USD', 6.96) as f2, pg_temp.factura('670-4', :'c4', :'mp', 100) as f4, pg_temp.factura('670-5', :'c5', :'mp', 300) as f5 \gset
insert into public.erp_ventas (tercero_id, tipo, documento, moneda, precio_t, toneladas, forma_pago, anticipo_aplicacion, estado) values (:'c3', 'nacional', 'pedido', 'BOB', 100, 10, 'anticipado', 'primeros', 'aprobada') returning id as v3 \gset
select pg_temp.factura('670-3', :'c3', :'mp'::date + 3, 400, 'BOB', 1, :'v3') as f3 \gset
select pg_temp.cobro(:'c1', :'bs', :'mp'::date + 4, 250, :'jaf') as k1, pg_temp.cobro(:'c2', :'us', :'mp'::date + 5, 600, :'jaf', 'transferencia', 'USD', 7, 10) as k2, pg_temp.cobro(:'c3', :'bs', :'mp'::date + 2, 500, :'jaf', 'transferencia', 'BOB', 1, 0, :'v3') as k3,
       pg_temp.cobro(:'c4', :'bs', :'mp'::date + 6, 130, :'jaf') as k4, pg_temp.cobro(:'c4', :'bs', :'mp'::date + 7, 70, :'jaf') as k4b, pg_temp.cobro(:'c5', :'bs', :'mp'::date + 8, 300, :'jaf', 'cheque') as k5 \gset
select public.erp__reaplicar(t, m) from unnest(array[:'c1', :'c2', :'c3', :'c4', :'c5']::uuid[]) t, unnest(array['BOB', 'USD']) m;
-- Un cheque recibido el mes pasado que recién se acredita este mes.
select pg_temp.factura('670-7', :'c7', :'mp', 80) as f7 \gset
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, cheque_numero, cheque_fecha, estado, registrado_por) values ('cobro', :'c7', :'mp'::date + 9, 'BOB', 1, 80, 'cheque', :'bs', '671', :'mes', 'en_cartera', :'jaf') returning id as k7 \gset
-- Una nota local de contado cobrada en efectivo, con la caja de ese día cerrada.
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase) values ('Caja 670', 'BOB', 'efectivo', 'caja') returning id as caja \gset
select pg_temp.factura('670-6', :'c6', :'mp'::date + 3, 60) as f6 \gset
select pg_temp.cobro(:'c6', :'caja', :'mp'::date + 3, 60, :'con', 'efectivo') as k6 \gset
select public.erp__aplicar(:'k6', :'f6', 60);
insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado, factura_id, cobro_id) values (:'yac', 670670, 'NV-670', :'mp'::date + 3, :'c6', 'retiro', 'contado', 60, 60, 'lista', :'f6', :'k6');
insert into public.erp_arqueos (caja_id, fecha, contado, saldo_sistema, estado) values (:'caja', :'fin', 60, 60, 'cuadra');
-- Se concilió el banco en dólares y el de bolivianos, y se cerró el mes con su paquete.
insert into public.erp_conciliaciones (cuenta_id, mes, estado, saldo_extracto, diferencia) values (:'us', :'mp', 'cerrada', 600, 0), (:'bs', :'mp', 'cerrada', 6250, 0);
insert into public.erp_conciliacion_marcas (conciliacion_id, cuenta_id, origen_tipo, origen_id) select c.id, c.cuenta_id, m.origen_tipo, m.origen_id from public.erp_conciliaciones c join public.erp__movimientos() m on m.cuenta_id = c.cuenta_id where c.cuenta_id in (:'us', :'bs') and m.origen_tipo = 'cobro';
insert into public.erp_meses (mes, estado) select g::date, 'cerrado' from generate_series(public.erp__primer_mes(), :'mp'::date - interval '1 month', interval '1 month') g on conflict (mes) do nothing;
insert into public.erp_meses (mes, estado, resumen) values (:'mp', 'cerrado', public.erp__cierre_paquete(:'mp'));
select pg_temp.como(:'con');
create temp table antes as select pg_temp.foto(:'mp') foto, (select resumen::text from public.erp_meses where mes = :'mp') resumen, (select dif_cambio from (select (public.erp__cierre_paquete(:'mes') ->> 'dif_cambio_bs')::numeric dif_cambio) x);
create temp table marcas as select * from public.erp_conciliacion_marcas;
create function pg_temp.igual() returns boolean language sql as $$ select pg_temp.foto(date_trunc('month', public.erp__hoy() - interval '1 month')::date) = foto from antes $$;
select pg_temp.verificar(foto like '%Cliente 1 670%' and foto like '%24.40%' and pg_temp.igual(), 'el retrato del mes cerrado incluye clientes, diferencia de cambio (24,40) y se repite igual') from antes;
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c1', :'fin') = 50 and pg_temp.v('por_cobrar', :'c2', :'fin') = 390 and pg_temp.v('por_cobrar', :'c3', :'fin') = 0 and pg_temp.v('anticipos_clientes', :'c3', :'fin') = 100
  and pg_temp.v('por_cobrar', :'c4', :'fin') = 0 and pg_temp.v('anticipos_clientes', :'c4', :'fin') = 100 and pg_temp.v('por_cobrar', :'c5', :'fin') = 0, 'punto de partida: los saldos del mes cerrado');

-- ===== Quién y con qué fecha =====
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', null, null)', :'k1')) like '%Solo quien confirma cobros%' and (public.erp_cobro_rechazo_ver(:'k1') ->> 'puede') = 'false', 'la contadora no rechaza: los permisos no cambian');
select pg_temp.como(:'jaf');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', null, null)', :'k1')) like '%Solo quien confirma cobros%', 'el jefe administrativo tampoco rechaza el cobro que él registró');
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, '' '', null, null)', :'k1')) like '%Indique el motivo%', 'sin motivo no se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', %L, null)', :'k1', :'hoy'::date + 1)) like '%no puede ser futura%', 'fecha futura: no');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', %L, null)', :'k1', :'mp'::date + 3)) like '%anterior al ingreso%', 'fecha anterior al cobro: no');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', %L, null)', :'k1', :'fin')) like '%ya está cerrado%', 'fecha de un mes cerrado: no');
select pg_temp.verificar((select r ->> 'puede' = 'true' and r ->> 'cerrado' = 'true' and r ->> 'conciliado' = 'true' and r ->> 'desde' = :'mes' and jsonb_array_length(r -> 'facturas') = 2 from public.erp_cobro_rechazo_ver(:'k1') r), 'la ficha sabe que el mes está cerrado, desde qué fecha se puede y qué facturas vuelven');
reset role;
savepoint cerrado_hoy;
insert into public.erp_meses (mes, estado) values (:'mes', 'cerrado');
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_rechazar(%L, ''Devuelto'')', :'k1')) like '%' || to_char(:'hoy'::date, 'MM/YYYY') || ' ya está cerrado%', 'si el mes de hoy también está cerrado, se dice y no se rechaza');
reset role; rollback to cerrado_hoy;
select pg_temp.verificar(pg_temp.error_de(format('update public.erp_cobros set estado = ''rechazado'', rechazado_en = now(), rechazo_fecha = %L where id = %L', :'fin', :'k1')) like '%lleva fecha de un mes abierto%', 'tampoco por debajo: la base no admite una reversión en un mes cerrado');
savepoint conciliada;
insert into public.erp_conciliaciones (cuenta_id, mes, estado) values (:'bs', :'mes', 'cerrada');
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(:'ayer'::date = :'hoy'::date or pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Devuelto'', %L, null)', :'k1', :'ayer')) like '%use la fecha de hoy%', 'una fecha pasada que ya entró en una conciliación o un arqueo: no');
reset role; rollback to conciliada;
savepoint ajustado;
select numero as n1 from public.erp_cobros where id = :'k1' \gset
insert into public.erp_ajustes_cierre (fecha, mes_original, documento, clase, cuenta_id, moneda, monto, motivo, estado) values (:'hoy', :'mp', 'Cobro ' || :'n1', 'cuenta', :'bs', 'BOB', -250, 'Lo devolvió el banco', 'aprobado');
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_rechazar(%L, ''Devuelto'')', :'k1')) like '%ajuste de cierre por el mismo monto%', 'si la salida ya se anotó con un ajuste de cierre, no se cuenta dos veces');
reset role; rollback to ajustado;

-- ===== Se rechazan todos =====
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(public.erp_cobro_revertir(:'k1', ' El banco lo devolvió ', :'ayer', ' DEV-01 ') = :'ayer', 'el cobro repartido se rechaza con la fecha del banco');
select public.erp_cobro_rechazar(:'k2', 'Transferencia rechazada');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_cobro_revertir(%L, ''Otra vez'', null, null)', :'k1')) like '%ya está rechazado%' and pg_temp.error_de(format('select public.erp_cobro_rechazar(%L, ''Otra vez'')', :'k2')) like '%ya está rechazado%', 'repetir el rechazo avisa y no hace nada');
reset role;
select pg_temp.verificar((select motivo = 'El banco lo devolvió' and rechazo_referencia = 'DEV-01' and rechazo_fecha = :'ayer' and rechazado_por = :'gg' and rechazado_en is not null and fecha = :'mp'::date + 4 and confirmado_en is not null from public.erp_cobros where id = :'k1'), 'queda quién, cuándo, por qué, la referencia, la fecha original y la efectiva');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.igual(), 'dos rechazos después, el mes cerrado sigue idéntico');
select pg_temp.verificar(public.erp__saldo_factura(:'f1a') = 100 and public.erp__saldo_factura(:'f1b') = 200 and pg_temp.v('por_cobrar', :'c1', :'hoy') = 300 and pg_temp.v('por_cobrar', :'c1', :'ayer') = 300 and pg_temp.v('por_cobrar', :'c1', :'mes'::date - 1) = 50, 'repartido: vuelven 100 y 150 en su factura, desde la fecha efectiva');
select pg_temp.verificar((select bool_and(p.vence = f.vence_fijo) from public.fin__partidas(:'hoy', :'c1') p join public.erp_facturas f on f.id = p.origen_id where p.rubro = 'por_cobrar') and (select vencido = 300 and pendiente = 300 from public.erp_cartera() where tercero_id = :'c1'), 'la antigüedad es la de la factura original, no la del rechazo');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c2', :'hoy') = 1000 and (select moneda = 'USD' from public.fin__partidas(:'hoy', :'c2') where rubro = 'por_cobrar'), 'dólares: vuelven los 610 (600 y 10 de comisión) y se deben USD 1.000');
select pg_temp.verificar((select array_agg(monto || ' ' || fecha order by monto desc) from public.erp__movimientos() where origen_id = :'k2') = array['600.00 ' || (:'mp'::date + 5), '-600.00 ' || :'hoy'], 'del banco en dólares salen los 600 que habían entrado, hoy');
select pg_temp.verificar((select (public.erp__cierre_paquete(:'mes') ->> 'dif_cambio_bs')::numeric - dif_cambio = -24.40 from antes) and (select sum(dif_bs) = -24.40 from public.erp_dif_cambio(:'mes', :'hoy') where cliente = 'Cliente 2 670')
  and (select sum(dif_bs) from public.erp_dif_cambio(:'mp', :'hoy') where cliente = 'Cliente 2 670') is null, 'la diferencia de cambio de 24,40 se resta este mes, no en el cerrado');
select pg_temp.verificar(not exists (select 1 from marcas except select 1 from public.erp_conciliacion_marcas) and (select count(*) from marcas) = (select count(*) from public.erp_conciliacion_marcas)
  and (select public.erp__conciliado_hasta(id) = 600 from public.erp_conciliaciones where cuenta_id = :'us' and mes = :'mp'), 'la conciliación del mes cerrado conserva sus marcas y su saldo');
-- La salida se concilia en el mes vigente.
insert into public.erp_conciliaciones (cuenta_id, mes, estado) values (:'us', :'mes', 'abierta') returning id as kn \gset
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_conciliacion_guardar(:'kn', 0, array['cobro_revertido|' || :'k2']);
reset role;
select pg_temp.verificar(public.erp__conciliado_hasta(:'kn') = 0 and pg_temp.igual(), 'la salida se marca en la conciliación de este mes y el banco cuadra en cero');

-- Anticipo de una venta, saldo a favor, cheque y venta local.
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_rechazar(:'k3', 'Devuelto'); select public.erp_cobro_rechazar(:'k4', 'Devuelto'); select public.erp_cobro_rechazar(:'k5', 'Cheque sin fondos'); select public.erp_cobro_rechazar(:'k6', 'Billetes observados');
reset role;
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.igual(), 'anticipo, saldo a favor, cheque y venta local: el mes cerrado sigue idéntico');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c3', :'hoy') = 400 and pg_temp.v('anticipos_clientes', :'c3', :'hoy') = 0, 'anticipo: vuelve la deuda de 400 y desaparecen los 100 a favor');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c4', :'hoy') = 30 and pg_temp.v('anticipos_clientes', :'c4', :'hoy') = 0 and (select fecha = :'hoy' from public.erp_cobro_aplicaciones where cobro_id = :'k4b' and activa), 'el otro cobro libre cubre 70 con fecha de hoy y faltan 30');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c5', :'hoy') = 300 and pg_temp.v('cheques', :'c5', :'hoy') = 0, 'el cheque acreditado que rebota devuelve los 300');
select pg_temp.verificar(pg_temp.v('por_cobrar', :'c6', :'hoy') = 60 and public.erp__saldo_cuenta(:'caja', null) = 0 and public.vl__efectivo_dia(:'yac', :'mp'::date + 3) >= 60, 'venta local: misma regla; la caja de aquel día conserva su efectivo y la deuda vuelve');
select pg_temp.verificar(public.erp__saldo_cuenta(:'bs', :'hoy') = 5000 + 70, 'en bolivianos quedan el saldo inicial y el único cobro bueno');

-- El cheque del mes pasado acreditado hoy: la acreditación no toca el cierre, y rechazarlo el mismo día tampoco.
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_cobro_confirmar(:'k7');
reset role; select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.igual() and pg_temp.v('por_cobrar', :'c7', :'hoy') = 0, 'acreditar hoy un cheque del mes pasado paga la factura hoy, no en el cierre');
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(public.erp_cobro_revertir(:'k7', 'Error de registro', null, null) is null, 'acreditado y rechazado el mismo día en un mes abierto: no deja movimiento');
reset role; select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.igual() and pg_temp.v('por_cobrar', :'c7', :'hoy') = 80 and not exists (select 1 from public.erp__movimientos() where origen_id = :'k7'), 'y el mes cerrado sigue idéntico');

-- Un anticipo libre del mes cerrado que se aplica después no entra en el cierre: la aplicación lleva la fecha de hoy.
select pg_temp.verificar(not exists (select 1 from public.erp_cobro_aplicaciones where fecha <= :'fin' and creado_en > (select max(creado_en) from public.erp_cobro_aplicaciones where cobro_id = :'k6')), 'ninguna aplicación nueva quedó con fecha de un mes cerrado');

-- Confirmado hoy un ingreso de un mes que se cerró hoy mismo: el ingreso queda en su mes y sale hoy.
select pg_temp.factura('670-8', :'c7', :'mes', 25) as f8 \gset
savepoint mismo_dia;
alter table public.erp_cobros disable trigger erp_mes_cobros;
select pg_temp.cobro(:'c7', :'bs', :'mp'::date + 10, 25, :'jaf') as k8 \gset
alter table public.erp_cobros enable trigger erp_mes_cobros;
update public.erp_cobros set confirmado_en = now() where id = :'k8';
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(public.erp_cobro_revertir(:'k8', 'Devuelto', null, null) = :'hoy', 'confirmado hoy pero de un mes ya cerrado: la reversión sí deja movimiento');
reset role;
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 0 from public.erp__movimientos() where origen_id = :'k8'), 'entra en su mes y sale hoy');
rollback to mismo_dia;

-- ===== Se ve en la cuenta del cliente, en el banco y en el recorrido =====
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select array_agg(tipo || ' ' || cargo || ' ' || abono || ' ' || fecha order by fecha, abono desc) from public.erp_estado_cuenta(:'c1') where tipo like 'cobro%') = array['cobro 0 250.00 ' || (:'mp'::date + 4), 'cobro_revertido 250.00 0 ' || :'ayer']
  and (select sum(cargo - abono) = 300 from public.erp_estado_cuenta(:'c1')), 'el estado de cuenta muestra el cobro en su fecha y el rechazo en la efectiva');
select pg_temp.verificar((select count(*) = 1 and bool_and(salida = 250 and fecha = :'ayer' and concepto like '%El banco lo devolvió · DEV-01') from public.erp_movimientos_cuenta(:'bs', :'mes', :'hoy') where origen_tipo = 'cobro_revertido' and origen_id = :'k1'), 'la cuenta bancaria muestra la salida con motivo y referencia');
select pg_temp.verificar((select p ->> 'quien' = 'Gerente de prueba 670' and p ->> 'nota' like 'El banco lo devolvió · Ref. DEV-01 · Fecha efectiva ' || to_char(:'ayer'::date, 'DD/MM/YYYY') from jsonb_array_elements(public.fin_rastro('cobro', :'k1') -> 'pasos') p where p ->> 'que' = 'Rechazado'), 'el recorrido del cobro dice quién lo rechazó, por qué y con qué fecha');
select pg_temp.verificar((select r ->> 'puede' = 'false' and r ->> 'fecha_efectiva' = :'ayer' and r ->> 'rechazado_por' = 'Gerente de prueba 670' and (select sum((x ->> 'monto')::numeric) from jsonb_array_elements(r -> 'facturas') x) = 250 from public.erp_cobro_rechazo_ver(:'k1') r), 'la ficha explica la reversión y las facturas que volvieron');
reset role;
select pg_temp.verificar(pg_temp.limpio(), 'una sola entrada y una sola salida por cobro; ninguna aplicación vigente de un cobro rechazado');
select pg_temp.verificar((select e.resumen::text = a.resumen from public.erp_meses e, antes a where e.mes = :'mp'), 'el paquete firmado no cambió');
rollback;
