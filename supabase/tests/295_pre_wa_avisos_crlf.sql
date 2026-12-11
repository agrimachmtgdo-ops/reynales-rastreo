-- Deja wa_avisos_estado() como está en producción: sin control de personal y con saltos de línea \r\n.
do $$
declare
  d text := pg_get_functiondef('public.wa_avisos_estado()'::regprocedure);
begin
  d := regexp_replace(d, E'\n[ \t]*select public\\.exigir_permiso\\([^\n]*\n', E'\n');
  d := replace(d, E'\n', E'\r\n');
  execute d;
  if position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) > 0
     or position(E'\r' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) = 0 then
    raise exception 'preparación: wa_avisos_estado no quedó como en producción';
  end if;
end $$;
