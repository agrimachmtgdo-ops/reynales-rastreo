-- Revierte la fase 2 del ERP (ventas y cobros). Borra solo lo que agregó la fase 2: sus tablas (con lo registrado en ellas),
-- sus funciones, el disparador de control de despacho y sus parámetros. No toca la fase 1 ni las tablas existentes.
drop trigger if exists asignaciones_erp_control_despacho on public.asignaciones;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname in (
              'erp__hoy', 'erp__param', 'erp_control_despacho_activo', 'erp_vende', 'erp_ve_ventas',
              'erp_es_gg', 'erp_confirma_cobro', 'erp_autoriza_peso', 'erp__peso_presentacion',
              'erp__cliente_camion', 'erp__carga_camion', 'erp__saldo_factura', 'erp__vence',
              'erp__disponible', 'erp__aplicar', 'erp__aplicar_anticipos', 'erp__aplicar_cobros',
              'erp__liberar_exceso', 'erp__reaplicar', 'erp__control', 'erp_venta_registrar',
              'erp_venta_decidir', 'erp_venta_cerrar', 'erp_venta_anular', 'erp_credito_fijar',
              'erp_factura_emitir', 'erp_factura_documentos', 'erp_factura_anular', 'erp_cobro_registrar',
              'erp_cobro_confirmar', 'erp_cobro_rechazar', 'erp_cobro_anular', 'erp_nc_registrar',
              'erp_nc_decidir', 'erp_despacho_autorizar', 'erp_control_camion', 'erp_control_despacho_fijar',
              'erp__trg_control_despacho', 'erp_cuentas_cobro', 'erp_ventas_lista',
              'erp_camiones_por_facturar', 'erp_facturas_lista', 'erp_cobros_lista', 'erp_cartera',
              'erp_estado_cuenta', 'erp_cheques_cartera', 'erp_dif_cambio', 'erp_despachos_control',
              'erp_bascula_mensual', 'erp_pendientes_ventas', 'erp_yo_ventas'
            ) loop
    execute format('drop function %s cascade', r.f);
  end loop;
end $$;

drop table if exists public.erp_despacho_autorizaciones, public.erp_notas_credito, public.erp_cobro_aplicaciones, public.erp_cobros,
                     public.erp_factura_camiones, public.erp_facturas, public.erp_credito, public.erp_ventas;

delete from public.configuracion
 where clave in ('erp_control_despacho', 'erp_margen_bascula_kg', 'erp_peso_saco_vacio_kg', 'erp_ventas_desde');
