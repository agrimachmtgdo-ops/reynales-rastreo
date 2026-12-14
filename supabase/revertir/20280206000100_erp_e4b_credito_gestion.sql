-- Reversión de 20280206000100_erp_e4b_credito_gestion.sql (ERP · E4b · gestión de cobranza, antigüedad y límite de crédito).
-- Se detiene si ya hay límites, aprobaciones de crédito o gestiones cargadas: borrarlas perdería datos.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cxc_limites_credito) or exists (select 1 from public.cxc_credito_aprobaciones)
     or exists (select 1 from public.cxc_gestiones) then
    raise exception 'Hay límites de crédito, aprobaciones o gestiones de cobranza cargadas: no se revierte E4b.';
  end if;
  if exists (select 1 from public.cxc_bitacora where entidad in ('limite', 'credito', 'gestion')) then
    raise exception 'La bitácora de Cobranzas tiene movimientos de crédito o gestiones: no se revierte E4b.';
  end if;
end $$;

drop trigger if exists cxc_credito_al_confirmar on public.pedidos;
drop function if exists public.cxc_credito_al_confirmar();
drop function if exists public.cxc_antiguedad(date, uuid);
drop function if exists public.cerrar_gestion_cobranza(uuid, text, text);
drop function if exists public.registrar_gestion_cobranza(jsonb);
drop function if exists public.creditos_por_aprobar();
drop function if exists public.resolver_credito_pedido(uuid, boolean, text);
drop function if exists public.solicitar_credito_pedido(uuid, text);
drop function if exists public.guardar_limite_credito(uuid, text, numeric, text);
drop function if exists public.control_credito_pedido(uuid);
drop function if exists public.credito_cliente(uuid);
drop function if exists public.cxc_control_pedido(uuid);
drop function if exists public.cxc_credito(uuid, text, uuid);
drop function if exists public.cxc_exposicion_pedido(uuid);
drop function if exists public.cxc_pagado_confirmado(uuid, date);

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste', 'mes', 'documento'));

drop table if exists public.cxc_gestiones;
drop table if exists public.cxc_credito_aprobaciones;
drop table if exists public.cxc_limites_credito;
