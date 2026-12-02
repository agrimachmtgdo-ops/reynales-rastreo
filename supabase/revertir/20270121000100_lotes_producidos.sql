-- Reversión de 20270121000100_lotes_producidos.sql (Almacén · Fase B1).
-- ATENCIÓN: borra los lotes producidos y sus movimientos. Quien tenga el perfil
-- «produccion» lo pierde; si era su único perfil, queda como «gerencia» (solo lectura).
set search_path = public, extensions;

drop function if exists public.ajustar_lote(uuid, numeric, text, text);
drop function if exists public.corregir_lote_producido(uuid, jsonb);
drop function if exists public.registrar_lote_producido(jsonb);
drop function if exists public.sugerir_codigo_lote(uuid, date);
drop table if exists public.movimientos_lote;
drop table if exists public.lotes_producidos;
drop function if exists public.trg_saldo_lote();
drop function if exists public.puede_registrar_lotes();
delete from public.configuracion where clave = 'lotes_aviso_vencimiento_dias';
alter table public.productos drop column if exists vida_util_dias, drop column if exists prefijo_lote;

update public.usuarios
   set perfiles = case when perfiles = array['produccion'] then array['gerencia'] else array_remove(perfiles, 'produccion') end
 where 'produccion' = any(perfiles);
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'gerencia']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'gerencia']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;
create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'gerencia']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  -- Un cliente no queda asignado a alguien que ya no es comercial activo.
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;
