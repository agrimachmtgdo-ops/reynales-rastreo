-- Revierte Finanzas · F2 · Compras. Se detiene si ya hay órdenes de compra: no se pierde nada.
do $$
begin
  if exists (select 1 from public.ordenes_compra) then
    raise exception 'Ya hay órdenes de compra registradas: no se revierte F2 para no perder datos.';
  end if;
end $$;

drop function if exists public.fin_recibido_sin_facturar();
drop function if exists public.fin_ordenes_compra(text);
drop function if exists public.registrar_factura_oc(uuid, jsonb);
drop function if exists public.oc_cotejar(uuid);
drop function if exists public.anular_recepcion_oc(uuid, text);
drop function if exists public.registrar_recepcion_oc(uuid, jsonb);
drop function if exists public.anular_orden_compra(uuid, text);
drop function if exists public.cerrar_orden_compra(uuid);
drop function if exists public.firmar_orden_compra(uuid);
drop function if exists public.registrar_orden_compra(jsonb);
drop function if exists public.oc_linea_facturado(uuid, uuid);
drop function if exists public.oc_linea_recibido(uuid);
drop table if exists public.oc_facturado;
alter table public.cxp_documentos drop column if exists cotejo_detalle, drop column if exists cotejo, drop column if exists orden_id;
drop table if exists public.oc_recepciones;
drop table if exists public.oc_firmas;
drop table if exists public.oc_lineas;
drop table if exists public.ordenes_compra;
drop sequence if exists public.ordenes_compra_numero_seq;
drop function if exists public.fin_tolerancias();
drop function if exists public.fin_firmas();
