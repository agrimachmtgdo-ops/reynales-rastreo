-- Revierte GD-03. Se detiene si hay detalle o lecturas guardadas.
begin;
do $$ begin
  if exists (select 1 from public.gd_factura_lineas) or exists (select 1 from public.gd_eventos where tipo = 'extraccion') then raise exception 'Hay facturas leídas o con detalle: la reversión los perdería.'; end if;
end $$;
drop trigger gd_facturas_revisar on public.gd_facturas;
drop trigger gd_expedientes_mercado on public.gd_expedientes;
drop trigger gd_facturas_contrastar on public.gd_facturas;
drop index public.gd_eventos_archivo;
drop function public.gd__factura_revisar(), public.gd__mercado_revisar();
drop function public.gd_sin_comparar(text, date, date, jsonb), public.gd__sin_cifra(text), public.gd__sin_fecha(text), public.gd__quincena(date), public.gd__estado_fiscal(text), public.gd_estados_fiscales(), public.gd_ventas_confirmadas(date, date, uuid), public.gd_ventas_facturadas(date, date, uuid), public.gd__ventas_sumas(date, date, uuid), public.gd__ventas_juicio(date, date, uuid), public.gd__cuf_contrastar(), public.gd__factura_del_cuf(text[]), public.gd_factura_registrar_leida(jsonb, jsonb, jsonb), public.gd_factura_comprobar(uuid, jsonb), public.gd__lecturas_comparar(jsonb), public.gd__cuf_integro(text), public.gd_factura_sugerir(jsonb), public.gd_factura_detalle(uuid, integer, jsonb, text), public.gd__detalle_observar(uuid), public.gd__detalle_faltas(uuid), public.gd__juzgar_diferencia(text, numeric, numeric, numeric[], numeric), public.gd__redondeos(uuid), public.gd__cifra(numeric);
drop table public.gd_factura_lineas;
drop function public.gd__linea_fija(), public.gd__kg_unidad(text), public.gd__factura_mercado(integer, text);
drop trigger gd_facturas_clase on public.gd_facturas;
drop function public.gd__factura_clase(), public.gd__cuf_clase(text);
alter table public.gd_facturas drop column sector, drop column tipo_factura, drop column total_bob, drop column incoterm;
commit;
