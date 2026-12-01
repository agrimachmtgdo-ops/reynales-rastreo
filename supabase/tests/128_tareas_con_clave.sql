-- Tareas programadas con clave: la comprobación existe, rechaza todo sin Vault y no la llama el navegador.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;

select pg_temp.verificar(public.clave_tarea_valida(null) is false, 'sin clave no pasa');
select pg_temp.verificar(public.clave_tarea_valida('corta') is false, 'una clave corta no pasa');
select pg_temp.verificar(public.clave_tarea_valida(repeat('a', 64)) is false, 'una clave cualquiera no pasa');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.clave_tarea_valida(text)', 'execute'),
  'el panel no puede probar claves');
select pg_temp.verificar(not has_function_privilege('anon', 'public.clave_tarea_valida(text)', 'execute'),
  'un visitante no puede probar claves');
select pg_temp.verificar(has_function_privilege('service_role', 'public.clave_tarea_valida(text)', 'execute'),
  'la función de Supabase sí puede');
