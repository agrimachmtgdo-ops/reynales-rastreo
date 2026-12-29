-- Reversión de 20280826000300_conciliacion_peso_venta.sql. Copia a «respaldos» los ajustes por peso.
-- Las notas de crédito y las facturas complementarias ya emitidas quedan en Ventas y Cobros: son documentos y no se tocan.
begin;
create schema if not exists respaldos;
do $$
declare t text := 'ventas_ajustes_peso_4b_' || to_char(clock_timestamp(), 'YYYYMMDD_HH24MISS_US');
begin
  execute format('create table respaldos.%I as select x.*, now() as respaldado_en from public.ventas_ajustes_peso x', t);
  execute format('alter table respaldos.%I enable row level security', t);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', t);
end $$;
drop function public.conciliacion_ajuste_decidir(uuid, boolean, text), public.conciliacion_ajuste_proponer(uuid, numeric, text, text), public.conciliacion__complementaria(uuid),
  public.conciliacion_yo(), public.conciliacion__n(numeric), public.conciliacion_ventas(date, date), public.conciliacion__factura(uuid), public.conciliacion__ajuste_estado(public.ventas_ajustes_peso);
drop table public.ventas_ajustes_peso;
notify pgrst, 'reload schema';
commit;
