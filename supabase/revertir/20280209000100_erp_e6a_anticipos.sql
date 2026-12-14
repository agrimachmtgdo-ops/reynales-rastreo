-- Reversión de 20280209000100_erp_e6a_anticipos.sql (ERP · E6a: anticipos a proveedores y saldo unificado).
-- Se detiene si ya hay anticipos de Por pagar o su bitácora.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cxp_anticipos)
     or exists (select 1 from public.tesoreria_bitacora where entidad = 'cxp_anticipo')
     or exists (select 1 from public.tesoreria_movimientos m join public.conceptos_financieros k on k.id = m.concepto_id
                 where k.clave_sistema in ('anticipo_proveedor', 'devolucion_anticipo')) then
    raise exception 'Ya hay anticipos a proveedores registrados: no se revierte E6a automáticamente.';
  end if;
end $$;

drop function if exists public.anticipos_unificados();
drop function if exists public.cxp_anticipo_movimientos(uuid);
drop function if exists public.cxp_anticipos_lista();
drop function if exists public.anular_devolucion_anticipo_cxp(uuid, text);
drop function if exists public.devolver_anticipo_cxp(jsonb);
drop function if exists public.quitar_aplicacion_anticipo_cxp(uuid, text);
drop function if exists public.aplicar_anticipo_cxp(uuid, uuid, numeric);
drop function if exists public.anular_anticipo_cxp(uuid, text);
drop function if exists public.rechazar_anticipo_cxp(uuid, text);
drop function if exists public.aprobar_anticipo_cxp(uuid);
drop function if exists public.registrar_anticipo_cxp(jsonb);
drop function if exists public.cxp_anticipo_entregar(uuid);

-- Lo pagado: solo pagos (E5b).
create or replace function public.cxp_pagado_cuota(p_cuota uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(a.monto), 0)::numeric
    from public.cxp_aplicaciones a join public.cxp_pagos p on p.id = a.pago_id
   where a.cuota_id = p_cuota and p.estado = 'vigente'
$$;
revoke all on function public.cxp_pagado_cuota(uuid) from public, anon, authenticated;
drop function if exists public.cxp_anticipo_saldo(uuid);

drop table if exists public.cxp_anticipo_devoluciones;
drop table if exists public.cxp_anticipo_aplicaciones;
drop table if exists public.cxp_anticipo_aprobaciones;
drop table if exists public.cxp_anticipos;
drop sequence if exists public.cxp_anticipos_numero_seq;

-- Orígenes como en E5b.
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
           when e.origen = 'cxp' then (select '/tesoreria/pagar/pagos#' || p.numero from public.cxp_pagos p where p.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;
revoke execute on function public.tesoreria_origenes(uuid[]) from public, anon;
grant execute on function public.tesoreria_origenes(uuid[]) to authenticated;

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion', 'cxp_pago'));

delete from public.conceptos_financieros f
 where f.clave_sistema in ('anticipo_proveedor', 'devolucion_anticipo')
   and not exists (select 1 from public.tesoreria_movimientos m where m.concepto_id = f.id);
