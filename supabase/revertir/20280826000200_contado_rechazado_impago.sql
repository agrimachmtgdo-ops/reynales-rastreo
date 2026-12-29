-- Reversión de 20280826000200_contado_rechazado_impago.sql. Copia a «respaldos» las autorizaciones, sus usos y desde cuándo regía.
-- Las cargas y salidas hechas quedan como están; vuelve a cargarse una venta al contado aunque su cobro se haya rechazado.
begin;
create schema if not exists respaldos;
do $$
declare s text := '_4b_' || to_char(clock_timestamp(), 'YYYYMMDD_HH24MISS_US'); r record;
begin
  for r in select * from (values ('contado_autorizaciones', 'select * from public.contado_autorizaciones'), ('contado_autorizacion_usos', 'select * from public.contado_autorizacion_usos'),
                                 ('contado_rechazo_desde', 'select * from public.configuracion where clave = ''contado_rechazo_desde''')) x (t, q) loop
    execute format('create table respaldos.%I as select x.*, now() as respaldado_en from (%s) x', r.t || s, r.q);
    execute format('alter table respaldos.%I enable row level security', r.t || s);
    execute format('revoke all on respaldos.%I from public, anon, authenticated', r.t || s);
  end loop;
end $$;
drop trigger vl_notas_contado_impago on public.vl_notas;
drop trigger cargas_lote_contado_impago on public.cargas_lote;
drop trigger asignaciones_contado_impago on public.asignaciones;
drop function public.contado_rechazados(), public.contado_autorizar(text, uuid, text, text), public.contado__trg_nota(), public.contado__trg_camion(),
  public.contado__exigir(uuid, uuid, text, uuid), public.contado__impago(uuid, uuid), public.contado__repuesto(uuid), public.contado__venta(uuid), public.contado__autoriza();
drop table public.contado_autorizacion_usos, public.contado_autorizaciones;
delete from public.configuracion where clave = 'contado_rechazo_desde';
notify pgrst, 'reload schema';
commit;
