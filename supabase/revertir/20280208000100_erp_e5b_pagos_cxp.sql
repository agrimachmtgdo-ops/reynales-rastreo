-- Reversión de 20280208000100_erp_e5b_pagos_cxp.sql (ERP · E5b: propuesta de pagos y pago agrupado).
-- Se detiene si ya hay pagos de Por pagar o hechos del libro de origen cxp.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cxp_pagos)
     or exists (select 1 from public.tesoreria_operaciones where origen = 'cxp')
     or exists (select 1 from public.tesoreria_bitacora where entidad = 'cxp_pago') then
    raise exception 'Ya hay pagos de Por pagar registrados: no se revierte E5b automáticamente.';
  end if;
end $$;

drop function if exists public.cxp_pagos_lista(date);
drop function if exists public.anular_pago_cxp(uuid, text);
drop function if exists public.pagar_cuotas_cxp(jsonb);

-- Lo pagado vuelve a ser 0 (E5a).
create or replace function public.cxp_pagado_cuota(p_cuota uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select 0::numeric
$$;
revoke all on function public.cxp_pagado_cuota(uuid) from public, anon, authenticated;

drop table if exists public.cxp_aplicaciones;
drop table if exists public.cxp_pagos;
drop sequence if exists public.cxp_pagos_numero_seq;

-- Guardia y orígenes como en E2b.
create or replace function public.trg_tesoreria_origen_modulo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.origen <> 'manual' and old.tipo <> 'reversa' and new.estado in ('rechazado', 'anulado')
     and new.estado is distinct from old.estado
     and coalesce(current_setting('tesoreria.desde_modulo', true), '') <> '1' then
    raise exception 'Este movimiento viene de %: si está mal, anúlelo allí y el libro se corrige solo.',
      case old.origen when 'cobranzas' then 'Cobranzas' when 'acopio' then 'Acopio' when 'estiba' then 'Estiba' else old.origen end;
  end if;
  return new;
end $$;
revoke all on function public.trg_tesoreria_origen_modulo() from public, anon, authenticated;

create or replace function public.tesoreria_origenes(p_operaciones uuid[])
returns table (operacion_id uuid, origen text, ruta text, movimiento_id uuid, concepto_id uuid, centro_id uuid)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with o as (
    select x.id, x.origen, coalesce(x.origen_ref, r.origen_ref) as ref
      from public.tesoreria_operaciones x
      left join public.tesoreria_operaciones r on r.id = x.reversa_de
     where x.id = any (p_operaciones)
  ), e as (
    select o.id, o.origen, split_part(o.ref, ':', 1) as clase,
           case when split_part(o.ref, ':', 2) ~ '^[0-9a-f-]{36}$' then split_part(o.ref, ':', 2)::uuid end as ref_id
      from o
  )
  select e.id, e.origen,
         case
           when e.origen = 'acopio' then (select '/acopio/cuentas/' || p.proveedor_id || '?pago=' || p.id from public.pagos_acopio p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'pago' then (select '/almacen/estiba/cuadrilla/' || p.cuadrilla_id from public.pagos_estiba p where p.id = e.ref_id)
           when e.origen = 'estiba' and e.clase = 'anticipo' then (select '/almacen/estiba/cuadrilla/' || a.cuadrilla_id from public.anticipos_estiba a where a.id = e.ref_id)
           when e.origen = 'cobranzas' then (select '/cobranzas?ver=abonos&cliente=' || b.cliente_id from public.cxc_abonos b where b.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;
revoke execute on function public.tesoreria_origenes(uuid[]) from public, anon;
grant execute on function public.tesoreria_origenes(uuid[]) to authenticated;

update public.conceptos_financieros set clave_sistema = null where clave_sistema = 'retenciones_sin';

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion'));
