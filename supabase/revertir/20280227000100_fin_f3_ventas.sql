-- Reversión de Finanzas F3 (20280227000100_fin_f3_ventas.sql): vuelve a la clasificación de F1 (toda cuota es deuda).
-- No toca Cobranzas. Quita las partidas de saldo a favor de clientes (se arman de nuevo solas si se vuelve a aplicar F3).
set search_path = public, extensions;

drop function if exists public.fin_anticipos();
drop function if exists public.fin_ventas_por_facturar();

create or replace function public.fin_sinc_cxc_cuota(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  q public.cxc_cuotas;
  v_ter uuid;
begin
  select * into q from public.cxc_cuotas where id = p_id;
  if q.id is null then
    return public.fin_partida_guardar('cxc_cuotas', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null,
                                      null, null, null, true);
  end if;
  select tercero_id into v_ter from public.clientes where id = q.cliente_id;
  return public.fin_partida_guardar('cxc_cuotas', q.id, v_ter, 'cobrar',
           case when q.origen = 'saldo_inicial' then 'saldo_inicial' else 'factura_venta' end,
           coalesce(q.factura_fecha, q.creado_en::date), q.vence_el, q.moneda, q.monto,
           coalesce(q.factura_numero, (select codigo from public.pedidos where id = q.pedido_id) || ' · cuota ' || q.numero),
           'Venta' || coalesce(' ' || (select producto from public.pedidos where id = q.pedido_id), ''),
           null, null, null, coalesce(q.anulada, false), q.creado_por);
end $$;

create or replace function public.fin_sinc_cxc_abono(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
  v_lineas jsonb;
begin
  select * into b from public.cxc_abonos where id = p_id;
  if b.id is null then
    perform public.fin_compensacion_guardar('cxc_abonos', p_id, 'cobro', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('partida_id', public.fin_sinc_cxc_cuota(x.cuota_id), 'monto', x.monto)), '[]')
    into v_lineas
    from (select cuota_id, sum(monto) as monto from public.cxc_aplicaciones where abono_id = b.id group by cuota_id) x;
  perform public.fin_compensacion_guardar('cxc_abonos', b.id, 'cobro', b.fecha_valor, b.moneda, b.tipo_cambio,
            coalesce(b.numero_operacion, 'Cobro'), v_lineas, b.estado <> 'confirmado');
end $$;

create or replace function public.fin_terceros_saldos(p_rol text default null, p_moneda text default null)
returns table (tercero_id uuid, nombre text, documento text, roles text[], moneda text, nos_deben numeric, les_debemos numeric,
               neto numeric, vencido_cobrar numeric, vencido_pagar numeric, partidas integer, proximo_vence date)
language sql stable security invoker
set search_path = public as $$
  with p as (
    select * from public.partidas
     where estado in ('abierta', 'parcial') and saldo > 0 and (p_moneda is null or moneda = p_moneda)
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
     where p.tercero_id = p_tercero and p.estado <> 'anulada'
    union all
    select p.moneda, c.fecha, 2, c.creado_en,
           case c.tipo when 'cobro' then 'Cobro' when 'pago' then 'Pago' when 'cruce' then 'Cruce'
                       when 'ajuste' then 'Ajuste' else 'Devolución' end,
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
      from public.partidas p, hoy
     where p.lado = p_lado and p.estado in ('abierta', 'parcial') and p.saldo > 0
  )
  select p.moneda, p.tramo,
         case p.tramo when 'por_vencer' then 1 when '1_30' then 2 when '31_60' then 3 when '61_90' then 4 else 5 end,
         sum(p.saldo),
         round(sum(p.saldo) * case when p.moneda = 'USD' then coalesce(public.tipo_cambio_del_dia(null), 6.96) else 1 end, 2),
         count(*)::integer
    from p group by p.moneda, p.tramo
   order by p.moneda, 3
$$;

drop function if exists public.fin_partidas_abiertas();

-- Partidas que solo existen con F3: saldo a favor de clientes (sin líneas de compensación).
delete from public.partidas p
 where p.origen_tabla = 'cxc_abonos' and p.clase = 'anticipo_cliente'
   and not exists (select 1 from public.compensacion_lineas l where l.partida_id = p.id);
update public.partidas set clase = 'factura_venta' where clase = 'venta_por_facturar';
alter table public.partidas drop constraint partidas_clase_check,
  add constraint partidas_clase_check check (clase in ('factura_venta', 'nota_credito_venta', 'anticipo_cliente', 'factura_proveedor',
    'liquidacion_acopio', 'semana_estiba', 'flete', 'anticipo_proveedor', 'retencion', 'saldo_inicial', 'otro'));

select public.fin_resincronizar();

revoke all on function public.fin_sinc_cxc_cuota(uuid), public.fin_sinc_cxc_abono(uuid) from public, anon, authenticated;
revoke execute on function public.fin_terceros_saldos(text, text), public.fin_estado_cuenta(uuid, date, date), public.fin_antiguedad(text)
  from public, anon;
grant execute on function public.fin_terceros_saldos(text, text), public.fin_estado_cuenta(uuid, date, date), public.fin_antiguedad(text)
  to authenticated;
