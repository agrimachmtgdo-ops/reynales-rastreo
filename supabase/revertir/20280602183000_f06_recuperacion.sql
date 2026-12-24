do $f06$
declare
  f regprocedure:='public.alarmas_fuentes(boolean)'::regprocedure;
  parte text:=' union all select rc.* from public.f06__avisos() rc';
begin
  if position(parte in pg_get_functiondef(f))=0 then raise exception 'Revisar alarmas_fuentes antes de revertir'; end if;
  execute replace(pg_get_functiondef(f),parte,'');
end $f06$;
drop function public.f06__avisos();
drop function public.comercial_recuperacion();
drop function public.f06__pendientes();
-- Si ya hubo avisos, preservar su historial y permitir el cierre por el sincronizador.
delete from public.alarma_tipos where tipo='recuperacion_comercial'
 and not exists(select from public.alarmas where tipo='recuperacion_comercial');
update public.alarma_tipos set activa=false where tipo='recuperacion_comercial';
