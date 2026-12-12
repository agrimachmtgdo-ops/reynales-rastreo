-- Prueba de 20270728000100: wa_avisos_estado() con saltos \r\n recibe el control de personal.
do $$
begin
  if position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) = 0 then
    raise exception 'FALLÓ: wa_avisos_estado() sin control de personal';
  end if;
  if has_function_privilege('anon', 'public.wa_avisos_estado()', 'execute') then
    raise exception 'FALLÓ: anon puede ejecutar wa_avisos_estado()';
  end if;
  raise notice 'ok - wa_avisos_estado() con control de personal (saltos \r\n)';
end $$;
