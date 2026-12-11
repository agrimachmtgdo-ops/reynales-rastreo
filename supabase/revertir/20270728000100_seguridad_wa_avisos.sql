-- Revierte 20270728000100_seguridad_wa_avisos: quita de wa_avisos_estado() la línea de control de personal
-- (vuelve a como quedó tras 20270727000100 en producción). Los permisos no cambian.
do $$
declare
  v_def   text := pg_get_functiondef('public.wa_avisos_estado()'::regprocedure);
  v_nuevo text;
begin
  v_nuevo := regexp_replace(
    v_def,
    E'  select public\\.exigir_permiso\\(public\\.es_personal\\(\\), ''Solo el personal ve los avisos de WhatsApp\\.''\\);\r?\n',
    ''
  );
  if v_nuevo <> v_def then
    execute v_nuevo;
  end if;
end $$;
