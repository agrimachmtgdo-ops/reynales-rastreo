-- =============================================================================
-- Finanzas · F3: ventas en el libro único (replanteo aprobado por Ronald el 2026-12-14: «la deuda nace con la factura»).
--
--  * Una cuota de venta SIN factura ya no es deuda del cliente: queda en el libro como «venta por facturar»
--    (clase venta_por_facturar) y no suma en «nos deben» ni en la antigüedad. Al anotarle la factura (Cobranzas ›
--    Facturas) pasa a «factura_venta» con la fecha de la factura, sola, por el disparador que ya existe.
--  * Lo que el cliente pagó antes de la factura es un anticipo de cliente (le debemos la mercadería o la factura):
--    se muestra como «les debemos», sin vencimiento. Al facturar se descuenta solo de la factura.
--  * Un cobro confirmado que no se aplicó a ninguna cuota (saldo a favor del cliente) también es anticipo de cliente:
--    una partida por pagar «anticipo_cliente» por lo que queda sin aplicar.
--  * Consultas: fin_partidas_abiertas() (lo que de verdad está abierto, con los anticipos de clientes),
--    fin_ventas_por_facturar() (por pedido: por facturar, despachado sin facturar y cobrado por adelantado) y
--    fin_anticipos() (anticipos entregados y recibidos, desde el libro; reemplaza a anticipos_unificados en la pantalla).
--    fin_terceros_saldos, fin_antiguedad y fin_estado_cuenta pasan a leer lo abierto con esta regla.
--  * No se toca Cobranzas ni se borra nada: solo cambia cómo el libro clasifica lo que ya existe.
--
-- Prueba:    supabase/tests/506_fin_f3_ventas.sql
-- Reversión: supabase/revertir/20280223000100_fin_f3_ventas.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Nueva clase de partida
-- ---------------------------------------------------------------------------
alter table public.partidas drop constraint partidas_clase_check,
  add constraint partidas_clase_check check (clase in ('factura_venta', 'nota_credito_venta', 'anticipo_cliente', 'factura_proveedor',
    'liquidacion_acopio', 'semana_estiba', 'flete', 'anticipo_proveedor', 'retencion', 'saldo_inicial', 'otro', 'venta_por_facturar'));

-- ---------------------------------------------------------------------------
-- 2 · Sincronización de Cobranzas con la regla nueva
-- ---------------------------------------------------------------------------
-- Cuota de venta: con factura es deuda (fecha de la factura); sin factura, venta por facturar (fecha de la cuota).
create or replace function public.fin_sinc_cxc_cuota(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  q public.cxc_cuotas;
  v_ter uuid;
  v_clase text;
begin
  select * into q from public.cxc_cuotas where id = p_id;
  if q.id is null then
    return public.fin_partida_guardar('cxc_cuotas', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null,
                                      null, null, null, true);
  end if;
  select tercero_id into v_ter from public.clientes where id = q.cliente_id;
  v_clase := case when q.origen = 'saldo_inicial' then 'saldo_inicial'
                  when q.factura_numero is not null then 'factura_venta'
                  else 'venta_por_facturar' end;
  return public.fin_partida_guardar('cxc_cuotas', q.id, v_ter, 'cobrar', v_clase,
           case when v_clase = 'venta_por_facturar' then q.creado_en::date else coalesce(q.factura_fecha, q.creado_en::date) end,
           q.vence_el, q.moneda, q.monto,
           coalesce(q.factura_numero, (select codigo from public.pedidos where id = q.pedido_id) || ' · cuota ' || q.numero),
           case when v_clase = 'venta_por_facturar' then 'Venta por facturar' else 'Venta' end
             || coalesce(' ' || (select producto from public.pedidos where id = q.pedido_id), ''),
           null, null, null, coalesce(q.anulada, false), q.creado_por);
end $$;

-- Cobro confirmado: lo aplicado cancela cuotas (como en F1); lo que queda sin aplicar es un anticipo del cliente.
create or replace function public.fin_sinc_cxc_abono(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
  v_lineas jsonb;
  v_ter uuid;
  v_libre numeric;
begin
  select * into b from public.cxc_abonos where id = p_id;
  if b.id is null then
    perform public.fin_compensacion_guardar('cxc_abonos', p_id, 'cobro', current_date, 'BOB', null, null, '[]', true);
    perform public.fin_partida_guardar('cxc_abonos', p_id, null, 'pagar', 'anticipo_cliente', current_date, null, 'BOB', 0,
                                       null, null, null, null, null, true);
    return;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('partida_id', public.fin_sinc_cxc_cuota(x.cuota_id), 'monto', x.monto)), '[]')
    into v_lineas
    from (select cuota_id, sum(monto) as monto from public.cxc_aplicaciones where abono_id = b.id group by cuota_id) x;
  perform public.fin_compensacion_guardar('cxc_abonos', b.id, 'cobro', b.fecha_valor, b.moneda, b.tipo_cambio,
            coalesce(b.numero_operacion, 'Cobro'), v_lineas, b.estado <> 'confirmado');
  select tercero_id into v_ter from public.clientes where id = b.cliente_id;
  v_libre := round(coalesce(public.cxc_disponible_abono(b.id), 0), 2);
  perform public.fin_partida_guardar('cxc_abonos', b.id, v_ter, 'pagar', 'anticipo_cliente', b.fecha_valor, null, b.moneda,
            v_libre, coalesce(b.numero_operacion, 'Cobro'), 'Saldo a favor del cliente (cobro sin aplicar)', null, null, null,
            b.estado <> 'confirmado' or v_libre < 0.01, b.registrado_por);
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Lo abierto de verdad
-- ---------------------------------------------------------------------------
-- Partidas abiertas sin las ventas por facturar, más lo cobrado de ventas por facturar como anticipo de cliente.
create or replace function public.fin_partidas_abiertas()
returns table (partida_id uuid, tercero_id uuid, lado text, clase text, moneda text, saldo numeric, vence_el date, fecha date,
               documento text, origen_tabla text, origen_id uuid)
language sql stable security invoker
set search_path = public as $$
  select p.id, p.tercero_id, p.lado, p.clase, p.moneda, p.saldo, p.vence_el, p.fecha, p.documento, p.origen_tabla, p.origen_id
    from public.partidas p
   where p.estado in ('abierta', 'parcial') and p.saldo > 0 and p.clase <> 'venta_por_facturar'
  union all
  select p.id, p.tercero_id, 'pagar', 'anticipo_cliente', p.moneda, round(p.monto - p.saldo, 2), null::date, p.fecha,
         p.documento, p.origen_tabla, p.origen_id
    from public.partidas p
   where p.clase = 'venta_por_facturar' and p.estado <> 'anulada' and p.monto - p.saldo >= 0.01
$$;

create or replace function public.fin_terceros_saldos(p_rol text default null, p_moneda text default null)
returns table (tercero_id uuid, nombre text, documento text, roles text[], moneda text, nos_deben numeric, les_debemos numeric,
               neto numeric, vencido_cobrar numeric, vencido_pagar numeric, partidas integer, proximo_vence date)
language sql stable security invoker
set search_path = public as $$
  with p as (
    select * from public.fin_partidas_abiertas() a where p_moneda is null or a.moneda = p_moneda
  ), g as (
    select p.tercero_id, p.moneda,
           sum(p.saldo) filter (where p.lado = 'cobrar') as cobrar,
           sum(p.saldo) filter (where p.lado = 'pagar') as pagar,
           sum(p.saldo) filter (where p.lado = 'cobrar' and p.vence_el < (now() at time zone 'America/La_Paz')::date) as v_cobrar,
           sum(p.saldo) filter (where p.lado = 'pagar' and p.vence_el < (now() at time zone 'America/La_Paz')::date) as v_pagar,
           count(*)::integer as n,
           min(p.vence_el) filter (where p.vence_el >= (now() at time zone 'America/La_Paz')::date) as prox
      from p group by p.tercero_id, p.moneda
  )
  select t.id, t.nombre, t.documento, public.fin_tercero_roles(t.id), g.moneda,
         coalesce(g.cobrar, 0), coalesce(g.pagar, 0), coalesce(g.cobrar, 0) - coalesce(g.pagar, 0),
         coalesce(g.v_cobrar, 0), coalesce(g.v_pagar, 0), g.n, g.prox
    from g join public.terceros t on t.id = g.tercero_id
   where p_rol is null or p_rol = any (public.fin_tercero_roles(t.id))
   order by greatest(coalesce(g.cobrar, 0), coalesce(g.pagar, 0)) desc, t.nombre
$$;

-- Estado de cuenta: una venta por facturar no es cargo; lo cobrado antes de facturar figura como «Cobro anticipado».
create or replace function public.fin_estado_cuenta(p_tercero uuid, p_desde date, p_hasta date)
returns table (moneda text, fecha date, tipo text, documento text, detalle text, debe numeric, haber numeric, saldo numeric,
               partida_id uuid, vence_el date)
language sql stable security invoker
set search_path = public as $$
  with mov as (
    select p.moneda, p.fecha, 1 as orden, p.creado_en as en,
           case p.lado when 'cobrar' then 'Por cobrar' else 'Por pagar' end as tipo,
           p.documento, coalesce(p.descripcion, p.clase) as detalle,
           case when p.lado = 'cobrar' then p.monto else 0 end as debe,
           case when p.lado = 'pagar' then p.monto else 0 end as haber,
           p.id as partida_id, p.vence_el
      from public.partidas p
     where p.tercero_id = p_tercero and p.estado <> 'anulada' and p.clase <> 'venta_por_facturar'
    union all
    select p.moneda, c.fecha, 2, c.creado_en,
           case when p.clase = 'venta_por_facturar' and c.tipo = 'cobro' then 'Cobro anticipado'
                else case c.tipo when 'cobro' then 'Cobro' when 'pago' then 'Pago' when 'cruce' then 'Cruce'
                                 when 'ajuste' then 'Ajuste' else 'Devolución' end end,
           coalesce(c.documento, p.documento), 'Sobre ' || coalesce(p.documento, p.clase),
           case when p.lado = 'pagar' then l.monto else 0 end,
           case when p.lado = 'cobrar' then l.monto else 0 end,
           p.id, null::date
      from public.compensacion_lineas l
      join public.compensaciones c on c.id = l.compensacion_id and c.estado = 'vigente'
      join public.partidas p on p.id = l.partida_id and p.estado <> 'anulada'
     where p.tercero_id = p_tercero and l.tipo = 'aplicacion'
  ), anterior as (
    select m.moneda, sum(m.debe - m.haber) as s from mov m where m.fecha < p_desde group by m.moneda
  ), filas as (
    select a.moneda, p_desde as fecha, 0 as orden, null::timestamptz as en, 'Saldo anterior' as tipo, null::text as documento,
           null::text as detalle, 0::numeric as debe, 0::numeric as haber, a.s as base, null::uuid as partida_id, null::date as vence_el
      from anterior a
    union all
    select m.moneda, m.fecha, m.orden, m.en, m.tipo, m.documento, m.detalle, m.debe, m.haber, 0, m.partida_id, m.vence_el
      from mov m where m.fecha between p_desde and p_hasta
  )
  select f.moneda, f.fecha, f.tipo, f.documento, f.detalle, f.debe, f.haber,
         sum(f.base + f.debe - f.haber) over (partition by f.moneda order by f.fecha, f.orden, f.en, f.documento
                                              rows between unbounded preceding and current row),
         f.partida_id, f.vence_el
    from filas f
   order by f.moneda, f.fecha, f.orden, f.en, f.documento
$$;

create or replace function public.fin_antiguedad(p_lado text)
returns table (moneda text, tramo text, orden integer, saldo numeric, saldo_bs numeric, partidas integer)
language sql stable security invoker
set search_path = public as $$
  with hoy as (select (now() at time zone 'America/La_Paz')::date as d),
  p as (
    select p.moneda, p.saldo,
           case when p.vence_el is null or p.vence_el >= hoy.d then 'por_vencer'
                when hoy.d - p.vence_el <= 30 then '1_30'
                when hoy.d - p.vence_el <= 60 then '31_60'
                when hoy.d - p.vence_el <= 90 then '61_90'
                else 'mas_90' end as tramo
      from public.fin_partidas_abiertas() p, hoy
     where p.lado = p_lado
  )
  select p.moneda, p.tramo,
         case p.tramo when 'por_vencer' then 1 when '1_30' then 2 when '31_60' then 3 when '61_90' then 4 else 5 end,
         sum(p.saldo),
         round(sum(p.saldo) * case when p.moneda = 'USD' then coalesce(public.tipo_cambio_del_dia(null), 6.96) else 1 end, 2),
         count(*)::integer
    from p group by p.moneda, p.tramo
   order by p.moneda, 3
$$;

-- ---------------------------------------------------------------------------
-- 4 · Ventas por facturar y anticipos
-- ---------------------------------------------------------------------------
-- Por pedido con cuotas sin factura: lo que falta facturar, lo despachado que aún no se facturó (a precio medio del
-- pedido) y lo que el cliente ya pagó por adelantado.
create or replace function public.fin_ventas_por_facturar()
returns table (pedido_id uuid, codigo text, tercero_id uuid, cliente text, moneda text, valor_pedido numeric, facturado numeric,
               por_facturar numeric, toneladas numeric, despachado_t numeric, despachado_sin_facturar numeric, cobrado_adelantado numeric,
               estado text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Las ventas por facturar las ven administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with q as (
    select x.pedido_id, x.moneda,
           sum(p.monto) as valor,
           sum(p.monto) filter (where p.clase = 'factura_venta') as fact,
           sum(p.monto) filter (where p.clase = 'venta_por_facturar') as porf,
           sum(p.monto - p.saldo) filter (where p.clase = 'venta_por_facturar') as cob
      from public.partidas p join public.cxc_cuotas x on x.id = p.origen_id
     where p.origen_tabla = 'cxc_cuotas' and p.estado <> 'anulada' and x.pedido_id is not null
     group by x.pedido_id, x.moneda
  ), d as (
    select q.*, pe.codigo, pe.estado, cl.tercero_id, cl.razon_social, pe.toneladas,
           coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                      where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) as desp
      from q join public.pedidos pe on pe.id = q.pedido_id join public.clientes cl on cl.id = pe.cliente_id
     where coalesce(q.porf, 0) > 0 and pe.estado <> 'cancelado'
  )
  select d.pedido_id, d.codigo, d.tercero_id, d.razon_social, d.moneda, d.valor, coalesce(d.fact, 0), d.porf, d.toneladas, d.desp,
         greatest(0, least(d.porf, round(case when coalesce(d.toneladas, 0) > 0 then d.desp / d.toneladas * d.valor else 0 end
                                         - coalesce(d.fact, 0), 2))),
         round(coalesce(d.cob, 0), 2), d.estado
    from d
   order by 11 desc, d.codigo;
end $$;

-- Anticipos entregados (a proveedores, productores, cuadrillas) y recibidos (de clientes), desde el libro.
-- Mismas columnas que anticipos_unificados (E6a) para que la pantalla de anticipos cambie de fuente sin más.
create or replace function public.fin_anticipos()
returns table (origen text, sentido text, tercero text, moneda text, saldo numeric, detalle text, ruta text)
language sql stable security invoker
set search_path = public as $$
  with a as (
    select x.*, case x.origen_tabla when 'cxp_anticipos' then 'cxp' when 'pagos_acopio' then 'acopio'
                                    when 'anticipos_estiba' then 'estiba' else 'cobranzas' end as org
      from public.fin_partidas_abiertas() x
     where x.clase in ('anticipo_proveedor', 'anticipo_cliente')
       and (x.origen_tabla <> 'pagos_acopio' or public.acopio_ve_pagos())
  )
  select 'cxp'::text, 'entregado'::text, t.nombre, a.moneda, a.saldo, coalesce(c.numero || ' · ' || c.finalidad, a.documento),
         '/tesoreria/anticipos#' || coalesce(c.numero, '')
    from a join public.terceros t on t.id = a.tercero_id left join public.cxp_anticipos c on c.id = a.origen_id
   where a.org = 'cxp'
  union all
  select a.org, case when a.clase = 'anticipo_cliente' then 'recibido' else 'entregado' end, t.nombre, a.moneda, sum(a.saldo),
         case when a.clase = 'anticipo_cliente' then 'Cobrado antes de facturar o sin aplicar'
              when a.org = 'acopio' then 'Anticipos al productor sin aplicar a una liquidación'
              else 'Anticipos de semanas sin pagar' end,
         '/finanzas/terceros/' || a.tercero_id
    from a join public.terceros t on t.id = a.tercero_id
   where a.org <> 'cxp'
   group by a.org, a.clase, a.tercero_id, t.nombre, a.moneda
$$;

-- ---------------------------------------------------------------------------
-- 5 · Rearmar el libro con la regla nueva y permisos
-- ---------------------------------------------------------------------------
select public.fin_resincronizar();

revoke all on function public.fin_sinc_cxc_cuota(uuid), public.fin_sinc_cxc_abono(uuid) from public, anon, authenticated;
revoke execute on function public.fin_partidas_abiertas(), public.fin_ventas_por_facturar(), public.fin_anticipos(),
  public.fin_terceros_saldos(text, text), public.fin_estado_cuenta(uuid, date, date), public.fin_antiguedad(text) from public, anon;
grant execute on function public.fin_partidas_abiertas(), public.fin_ventas_por_facturar(), public.fin_anticipos(),
  public.fin_terceros_saldos(text, text), public.fin_estado_cuenta(uuid, date, date), public.fin_antiguedad(text) to authenticated;
