-- Revierte CAIPJ-01. Se detiene si hay precios, o correspondencias que no sean las que trae la migración.
begin;
do $$ begin
  if exists (select 1 from public.caipj_precios) or exists (select 1 from public.caipj_correspondencias where propuesto_por is not null or estado <> 'aprobado') then raise exception 'Hay precios de referencia o correspondencias cargadas: la reversión las perdería.'; end if;
end $$;
drop function public.caipj__precio(text, date, text), public.caipj__identificar(text, uuid, text), public.caipj_decidir(text, uuid, text, text, date), public.caipj_precio_proponer(jsonb), public.caipj_correspondencia_proponer(jsonb);
drop table public.caipj_precios, public.caipj_correspondencias, public.caipj_productos;
drop function public.caipj__fijo();
commit;
