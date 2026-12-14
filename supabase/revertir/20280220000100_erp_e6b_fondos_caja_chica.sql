-- Reversión de 20280220000100_erp_e6b_fondos_caja_chica.sql (ERP · E6b: fondos por rendir y caja chica de fondo fijo).
-- Se detiene si ya hay fondos, gastos de caja chica, rendiciones, su bitácora u hechos del libro con origen 'fondos'.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.fondos_rendir)
     or exists (select 1 from public.caja_chica_gastos)
     or exists (select 1 from public.caja_chica_rendiciones)
     or exists (select 1 from public.tesoreria_bitacora where entidad in ('fondo', 'caja_chica'))
     or exists (select 1 from public.tesoreria_operaciones where origen = 'fondos')
     or exists (select 1 from public.tesoreria_movimientos m join public.conceptos_financieros k on k.id = m.concepto_id
                 where k.clave_sistema in ('fondo_por_rendir', 'devolucion_fondo')) then
    raise exception 'Ya hay fondos por rendir o gastos de caja chica registrados: no se revierte E6b automáticamente.';
  end if;
end $$;

drop function if exists public.guardar_caja_chica_config(numeric, integer);
drop function if exists public.caja_chica_rendiciones_lista(uuid);
drop function if exists public.caja_chica_gastos_lista(uuid);
drop function if exists public.cajas_chicas_resumen();
drop function if exists public.fondo_gastos(uuid);
drop function if exists public.fondos_rendir_lista();
drop function if exists public.aprobar_rendicion_caja(uuid);
drop function if exists public.devolver_rendicion_caja(uuid, text);
drop function if exists public.enviar_rendicion_caja(jsonb);
drop function if exists public.anular_gasto_caja(uuid, text);
drop function if exists public.observar_gasto_caja(uuid, text);
drop function if exists public.corregir_gasto_caja(jsonb);
drop function if exists public.registrar_gasto_caja(jsonb);
drop function if exists public.pagar_reintegro_fondo(jsonb);
drop function if exists public.aprobar_rendicion_fondo(uuid);
drop function if exists public.observar_rendicion_fondo(uuid, text);
drop function if exists public.enviar_rendicion_fondo(jsonb);
drop function if exists public.quitar_gasto_fondo(uuid);
drop function if exists public.guardar_gasto_fondo(jsonb);
drop function if exists public.anular_fondo_rendir(uuid, text);
drop function if exists public.rechazar_fondo_rendir(uuid, text);
drop function if exists public.aprobar_fondo_rendir(uuid);
drop function if exists public.registrar_fondo_rendir(jsonb);
drop function if exists public.fondo_entregar(uuid);
drop function if exists public.fondo_atrasado_de(uuid);
drop function if exists public.tesoreria_transferencia_modulo(text, text, uuid, uuid, date, numeric, text, text, uuid);
drop function if exists public.caja_efectivo_previsto(uuid);
drop function if exists public.caja_chica_valida(uuid);
drop function if exists public.fondos_centro(uuid, boolean);
drop function if exists public.fondos_concepto_gasto(uuid);
drop function if exists public.tesoreria_caja_chica_config();

drop table if exists public.caja_chica_gastos;
drop table if exists public.caja_chica_rendiciones;
drop table if exists public.fondos_rendir_gastos;
drop table if exists public.fondos_rendir_aprobaciones;
drop table if exists public.fondos_rendir;
drop sequence if exists public.caja_chica_rendiciones_numero_seq;
drop sequence if exists public.fondos_rendir_numero_seq;

delete from public.configuracion where clave = 'tesoreria_caja_chica';
delete from public.conceptos_financieros where clave_sistema in ('fondo_por_rendir', 'devolucion_fondo');

alter table public.tesoreria_bitacora drop constraint tesoreria_bitacora_entidad_check;
alter table public.tesoreria_bitacora add constraint tesoreria_bitacora_entidad_check
  check (entidad in ('corte', 'unidad', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo', 'operacion', 'limites',
                     'pago_modulo', 'arqueo', 'conciliacion', 'partida', 'control', 'cxp', 'cxp_retencion', 'cxp_pago',
                     'cxp_anticipo'));

alter table public.tesoreria_operaciones drop constraint tesoreria_operaciones_origen_check;
alter table public.tesoreria_operaciones add constraint tesoreria_operaciones_origen_check
  check (origen in ('manual', 'cobranzas', 'acopio', 'estiba', 'fletes', 'cxp'));

drop policy if exists tesoreria_archivo_subir on storage.objects;
create policy tesoreria_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'tesoreria' and split_part(name, '/', 1) in ('mov', 'arq', 'conc', 'cxp') and public.gestiona_tesoreria());

-- Mensaje del libro como en E5b.
create or replace function public.trg_tesoreria_origen_modulo()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if old.origen <> 'manual' and old.tipo <> 'reversa' and new.estado in ('rechazado', 'anulado')
     and new.estado is distinct from old.estado
     and coalesce(current_setting('tesoreria.desde_modulo', true), '') <> '1' then
    raise exception 'Este movimiento viene de %: si está mal, anúlelo allí y el libro se corrige solo.',
      case old.origen when 'cobranzas' then 'Cobranzas' when 'acopio' then 'Acopio' when 'estiba' then 'Estiba'
                      when 'cxp' then 'Tesorería → Por pagar' else old.origen end;
  end if;
  return new;
end $$;
revoke all on function public.trg_tesoreria_origen_modulo() from public, anon, authenticated;

-- Orígenes como en E6a.
-- Ruta para abrir en Tesorería un hecho que vino de Por pagar (pagos, anticipos y devoluciones).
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
           when e.origen = 'cxp' and e.clase = 'pago' then (select '/tesoreria/pagar/pagos#' || p.numero from public.cxp_pagos p where p.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'anticipo' then (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipos a where a.id = e.ref_id)
           when e.origen = 'cxp' and e.clase = 'devolucion' then
             (select '/tesoreria/anticipos#' || a.numero from public.cxp_anticipo_devoluciones d join public.cxp_anticipos a on a.id = d.anticipo_id where d.id = e.ref_id)
         end,
         (select m.id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.concepto_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1),
         (select m.centro_id from public.tesoreria_movimientos m where m.operacion_id = e.id order by m.linea limit 1)
    from e;
end $$;
revoke execute on function public.tesoreria_origenes(uuid[]) from public, anon;
grant execute on function public.tesoreria_origenes(uuid[]) to authenticated;
