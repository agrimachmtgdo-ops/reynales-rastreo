-- Reversión de 20280426000100_integridad_operaciones.sql. No hay datos que conservar: el diagnóstico solo lee.
do $$
declare
  v_def text := pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure);
begin
  execute replace(v_def, ' union all select ig.* from public.integridad_alarmas_fuentes() ig where p_todas', '');
end $$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

delete from public.alarma_eventos e using public.alarmas a where a.id = e.alarma_id and a.tipo = 'integridad';
delete from public.alarmas where tipo = 'integridad';
delete from public.alarma_tipos where tipo = 'integridad';
drop function if exists public.integridad_alarmas_fuentes();
drop function if exists public.integridad_operaciones();
drop function if exists public.integridad_base();
