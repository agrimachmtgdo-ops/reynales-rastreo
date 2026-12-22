-- Revierte 20280501000100_f3_ciclo_comercial. Se detiene si ya hay vínculos anotados: primero hay que copiarlos.
do $$
begin
  if exists (select 1 from public.erp_vinculos) or exists (select 1 from public.vl_notas where factura_fecha is not null) then
    raise exception 'F3 ya tiene vínculos de ventas o facturas de notas: cópielos antes de revertir.';
  end if;
end $$;
drop function public.erp_facturacion(date, date), public.erp_pedidos_sin_venta(uuid), public.erp_ciclo_pedido(uuid), public.erp_ciclo_lista(), public.erp__ciclo(uuid),
  public.erp__ciclo_facturas(uuid), public.erp__ciclo_envios(uuid), public.erp__ve_ciclo(uuid), public.vl_factura_vincular(uuid, text, date, text), public.vl__numero_factura(text),
  public.erp_venta_vincular(uuid, uuid, text);
drop trigger erp_factura_camiones_pedido on public.erp_factura_camiones;
drop trigger erp_ventas_pedido on public.erp_ventas;
drop function public.erp__factura_camion_pedido(), public.erp__venta_pedido();
drop index public.erp_ventas_un_pedido;
alter table public.vl_notas drop column factura_fecha;
drop table public.erp_vinculos;
