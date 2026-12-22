-- Revierte 20280501000100_f3_ciclo_comercial. Se detiene si ya hay vínculos anotados: primero hay que copiarlos.
do $$
begin
  if exists (select 1 from public.erp_vinculos) or exists (select 1 from public.erp_reportes_facturacion) or exists (select 1 from public.vl_notas where factura_fecha is not null)
     or exists (select 1 from public.erp_facturas where coalesce(sucursal::text, punto_venta::text, autorizacion) is not null) then
    raise exception 'F3 ya tiene vínculos de ventas, facturas de notas o períodos reportados: cópielos antes de revertir.';
  end if;
end $$;
do $$
declare d text := pg_get_functiondef('public.erp_factura_emitir(jsonb)'::regprocedure);
begin
  d := replace(d, ' and not public.erp__otra_serie(sucursal, punto_venta, autorizacion, p)', '');
  execute replace(d, ' perform public.erp__factura_identidad(v_id, p);', '');
end $$;
drop function public.erp_facturacion_periodos(), public.erp_facturacion_versiones(date, date), public.erp_facturacion_reportar(date, date, text), public.erp__reporte_datos(jsonb);
drop table public.erp_reportes_facturacion;
drop function public.erp_facturacion(date, date), public.erp_pedidos_sin_venta(uuid), public.erp_ciclo_pedido(uuid), public.erp_ciclo_lista(), public.erp__ciclo(uuid), public.erp__porcion(numeric, numeric, numeric),
  public.erp__ciclo_facturas(uuid), public.erp__ciclo_envios(uuid), public.erp__ve_ciclo(uuid), public.vl_factura_vincular(uuid, text, date, text, jsonb), public.vl_factura_historial(uuid),
  public.erp_factura_identificar(uuid, jsonb, text), public.erp__factura_identidad(uuid, jsonb), public.erp__otra_serie(smallint, smallint, text, jsonb), public.vl__numero_factura(text),
  public.erp_venta_vincular(uuid, uuid, text);
drop trigger erp_factura_camiones_pedido on public.erp_factura_camiones;
drop trigger erp_ventas_pedido on public.erp_ventas;
drop function public.erp__factura_camion_pedido(), public.erp__venta_pedido();
drop index public.erp_ventas_un_pedido;
alter table public.vl_notas drop column factura_fecha;
alter table public.erp_facturas drop column sucursal, drop column punto_venta, drop column autorizacion;
drop table public.erp_vinculos;
