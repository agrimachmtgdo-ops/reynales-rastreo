-- F6 · Cuotas de cobro según las condiciones: un caso por cada forma de vencer, y sin datos nuevos sale como antes.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;
insert into auth.users (email) values ('com325@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 325', 'PE', :'com') returning id as cli \gset
select id as dst from public.ubicaciones limit 1 \gset

-- Un pedido confirmado de 100 t a 500 (USD 50.000) con las condiciones que se pasen; devuelve el pedido.
create temp table cliente325 as select :'cli'::uuid as id, :'dst'::uuid as dst;
create function pg_temp.pedido(cond jsonb, cot uuid default null) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, cotizacion_id)
  values ((select id from cliente325), 'Harina 325', (select dst from cliente325),
          'CPT', 'confirmado', 100, current_date + 30, now(), cot) returning id into v;
  insert into public.condiciones_pedido select * from jsonb_populate_record(null::public.condiciones_pedido,
    jsonb_build_object('pedido_id', v, 'precio_t', 500, 'moneda', 'USD', 'medio_pago', 'transferencia', 'seguro', 'comprador', 'actualizado_en', now()) || cond);
  return v;
end $$;
create function pg_temp.cuota(ped uuid, ter text) returns public.cxc_cuotas language sql as $$
  select * from public.cxc_cuotas where pedido_id = ped and termino = ter and not anulada order by numero limit 1
$$;

-- 0 · Sin los datos nuevos: igual que hoy.
select pg_temp.pedido('{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "saldo_dias": 10}') as p0 \gset
select pg_temp.verificar((select vence_regla = 'al_confirmar' and vence_el = (now() at time zone 'America/La_Paz')::date and monto = 15000 from pg_temp.cuota(:'p0', 'anticipo'))
  and (select vence_regla = 'dias_factura' and vence_dias = 10 and monto = 35000 from pg_temp.cuota(:'p0', 'saldo')),
  'sin datos nuevos: anticipo al confirmar y saldo a 10 días de la factura, como hoy');

-- 1 · Anticipo con fecha fija y saldo contra copias electrónicas (144/26).
select pg_temp.pedido(jsonb_build_object('terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 40, 'anticipo_vence', 'fecha', 'anticipo_fecha', current_date + 5,
  'saldo_vence', 'contra_documentos', 'documentos_modo', 'copias_electronicas')) as p1 \gset
select pg_temp.verificar((select vence_regla = 'fecha' and vence_el = current_date + 5 and monto = 20000 from pg_temp.cuota(:'p1', 'anticipo')),
  'anticipo con fecha fija: vence ese día');
select pg_temp.verificar((select vence_regla = 'hecho' and vence_hecho = 'entrega de documentos al cliente (copias electrónicas)' and vence_el is null and monto = 30000
                            from pg_temp.cuota(:'p1', 'saldo')),
  'saldo contra documentos: vence al entregar las copias electrónicas');

-- 2 · Anticipo a 5 días hábiles desde la emisión de la proforma.
insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago, emitida_en)
select :'cli', (select id from public.productos limit 1), 100, 'CPT', :'dst', current_date + 30, 500, 'anticipo_y_saldo', 'transferencia',
       timestamptz '2026-12-11 12:00-04' returning id as cot \gset
select pg_temp.pedido('{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "anticipo_vence": "dias_desde", "anticipo_plazo_dias": 5, "anticipo_desde": "emision_proforma", "saldo_vence": "antes_embarque", "saldo_dias": 0}', :'cot') as p2 \gset
select pg_temp.verificar((select vence_regla = 'fecha' and vence_el = public.sumar_dias_habiles(date '2026-12-11', 5) from pg_temp.cuota(:'p2', 'anticipo')),
  'anticipo a 5 días hábiles de la proforma: emisión + 5 días hábiles');
select pg_temp.verificar((select vence_regla = 'dias_factura' and vence_dias = 0 from pg_temp.cuota(:'p2', 'saldo')),
  'saldo antes de cargar: como hoy (con la factura)');

-- 3 · Anticipo a 3 días hábiles desde la firma (contrato aún sin firmar) y saldo a 30 días del B/L.
select pg_temp.pedido('{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "anticipo_vence": "dias_desde", "anticipo_plazo_dias": 3, "anticipo_desde": "firma_contrato", "saldo_vence": "dias_desde", "saldo_dias": 30, "saldo_desde": "documento_transporte"}') as p3 \gset
select pg_temp.verificar((select vence_regla = 'hecho' and vence_hecho = '3 días hábiles desde la firma del contrato' and vence_el is null from pg_temp.cuota(:'p3', 'anticipo')),
  'anticipo desde la firma, sin contrato firmado: vence al ocurrir el hecho');
select pg_temp.verificar((select vence_regla = 'hecho' and vence_dias = 30 and vence_hecho = '30 días desde la fecha del documento de transporte (B/L)' from pg_temp.cuota(:'p3', 'saldo')),
  'saldo a 30 días del B/L: vence al ocurrir el hecho, con los 30 días anotados');

-- 4 · Saldo a 15 días de la factura: como hoy.
select pg_temp.pedido('{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "anticipo_vence": "antes_despacho", "saldo_vence": "dias_desde", "saldo_dias": 15, "saldo_desde": "factura"}') as p4 \gset
select pg_temp.verificar((select vence_regla = 'al_confirmar' from pg_temp.cuota(:'p4', 'anticipo')) and (select vence_regla = 'dias_factura' and vence_dias = 15 from pg_temp.cuota(:'p4', 'saldo')),
  'anticipo antes del despacho y saldo a 15 días de la factura: como hoy');

-- 5 · Crédito con fecha fija y crédito a días de la llegada.
select pg_temp.pedido(jsonb_build_object('terminos_pago', 'credito', 'saldo_vence', 'fecha', 'saldo_fecha', current_date + 60)) as p5 \gset
select pg_temp.verificar((select vence_regla = 'fecha' and vence_el = current_date + 60 and monto = 50000 from pg_temp.cuota(:'p5', 'credito')), 'crédito con fecha fija');
select pg_temp.pedido('{"terminos_pago": "credito", "saldo_vence": "dias_desde", "saldo_dias": 45, "saldo_desde": "llegada_destino"}') as p6 \gset
select pg_temp.verificar((select vence_regla = 'hecho' and vence_dias = 45 and vence_hecho = '45 días desde la llegada a destino' from pg_temp.cuota(:'p6', 'credito')), 'crédito a 45 días de la llegada');

-- 6 · Contra documentos con originales por banco.
select pg_temp.pedido('{"terminos_pago": "contra_documentos", "documentos_modo": "originales_banco"}') as p7 \gset
select pg_temp.verificar((select vence_regla = 'hecho' and vence_hecho = 'entrega de documentos al cliente (originales por banco)' from pg_temp.cuota(:'p7', 'contra_documentos')),
  'contra documentos: dice cómo llegan los documentos');

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_cuotas_segun_condiciones(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.cxc_cuotas_segun_condiciones(uuid)', 'execute'), 'función interna sin acceso para anon ni authenticated');

-- Limpieza.
delete from public.cxc_bitacora where cliente_id = :'cli';
delete from public.cxc_cuotas where cliente_id = :'cli';
delete from public.condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.historial_condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.cotizaciones where cliente_id = :'cli';
