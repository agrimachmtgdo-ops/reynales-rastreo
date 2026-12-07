-- Reversión de 20270327000100_parte_diario.sql
-- Se detiene si hay partes aprobados: guardan la copia de las cifras del día.
do $$
begin
  if exists (select 1 from public.partes_diarios) then
    raise exception 'Hay partes diarios guardados: no se revierte para no perder sus copias.';
  end if;
end $$;
drop function if exists public.reabrir_parte_diario(date, text);
drop function if exists public.aprobar_parte_diario(date, text[], jsonb);
drop table if exists public.partes_diarios;
