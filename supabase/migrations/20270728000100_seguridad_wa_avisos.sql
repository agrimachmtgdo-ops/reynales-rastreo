-- Corrección de 20270727000100_seguridad_funciones: en producción la función wa_avisos_estado() quedó SIN el
-- control de personal. Su cuerpo fue guardado con saltos de línea de Windows (\r\n) y el reemplazo buscaba solo
-- «\n», así que no hizo nada y tampoco avisó. Aquí se antepone el control aceptando ambos saltos de línea y,
-- si no se puede, la migración se detiene con un error (en vez de pasar en silencio).
-- Reversión: supabase/revertir/20270728000100_seguridad_wa_avisos.sql
do $$
declare
  v_def   text := pg_get_functiondef('public.wa_avisos_estado()'::regprocedure);
  v_nuevo text;
begin
  if position('exigir_permiso' in v_def) > 0 then
    return; -- ya tiene el control (por ejemplo, en una base con saltos «\n»)
  end if;
  v_nuevo := regexp_replace(
    v_def,
    E'AS \\$function\\$(\r?\n)',
    E'AS $function$\\1  select public.exigir_permiso(public.es_personal(), ''Solo el personal ve los avisos de WhatsApp.'');\\1'
  );
  if v_nuevo = v_def then
    raise exception 'No se pudo agregar el control de personal a wa_avisos_estado()';
  end if;
  execute v_nuevo;
end $$;
revoke all on function public.wa_avisos_estado() from public, anon;
grant execute on function public.wa_avisos_estado() to authenticated;

-- Comprobación final: si el control no quedó, se cancela todo.
do $$
begin
  if position('exigir_permiso' in pg_get_functiondef('public.wa_avisos_estado()'::regprocedure)) = 0 then
    raise exception 'wa_avisos_estado() sigue sin control de personal';
  end if;
end $$;
