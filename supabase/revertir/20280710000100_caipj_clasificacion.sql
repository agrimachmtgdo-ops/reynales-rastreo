-- Deshace CAIPJ-02. No hay datos que perder: solo eran consultas.
begin;
drop function public.caipj_clasificacion(integer, integer, integer, uuid);
drop function public.caipj__ventas(date, date, uuid);
commit;
