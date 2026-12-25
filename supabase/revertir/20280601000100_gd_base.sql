-- Revierte 20280601000100_gd_base. Va después de revertir 20280602000100. Se detiene si ya hay expedientes o documentos:
-- primero se apaga el módulo (cambiar_modulo) y se exportan las tablas y los archivos.
do $$
begin
  if exists (select 1 from public.gd_expedientes) or exists (select 1 from public.gd_documentos) then
    raise exception 'Gestión documental ya tiene datos: apague el módulo y expórtelos antes de revertir.';
  end if;
  if to_regprocedure('public.gd_version_abrir(uuid)') is not null then
    raise exception 'Revierta antes 20280602000100_gd_deposito.';
  end if;
end $$;
drop table public.gd_eventos, public.gd_observaciones, public.gd_vinculos, public.gd_facturas, public.gd_versiones, public.gd_documentos, public.gd_expedientes cascade;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'gd\_%' loop
    execute format('drop function if exists %s cascade', f);
  end loop;
end $$;
drop sequence public.gd_expediente_numero;
delete from public.configuracion where clave = 'gd_comercio_exterior';
delete from public.configuracion_modulos where modulo = 'gestion_documental';
