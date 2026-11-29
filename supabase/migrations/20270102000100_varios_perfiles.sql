-- =============================================================================
-- Varios perfiles por usuario (plan aprobado por Ronald el 2026-11-29)
--
--  * usuarios.perfiles (text[]): uno o más de administrador, logistica, comercial,
--    almacen, gerencia. Es la fuente de verdad del perfil de cada persona.
--  * usuarios.rol y usuarios.area se siguen llenando solos (trigger), para que las
--    políticas existentes que usan puede_editar() y es_administrador() no cambien:
--      rol  = administrador si lo tiene; si no, despacho si tiene logística; si no, gerencia.
--      area = comercial o almacén (solo informativo; los permisos miran perfiles).
--    Si alguien cambia rol/area directamente (SQL antiguo), perfiles se recalcula.
--  * Permisos combinados = suma de permisos de cada perfil.
--  * El comercial ve solo sus clientes en los reportes, salvo que además tenga un
--    perfil que ve todo (administrador, logística o gerencia). Decisión de Ronald.
--  * guardar_personal y registrar_personal aceptan una lista de perfiles. Las
--    versiones con un solo perfil siguen disponibles (el panel anterior sigue
--    funcionando entre la migración y la publicación).
--
-- Usuarios actuales: cada uno queda con su perfil de hoy como único perfil.
-- No borra datos. Reversión: supabase/revertir/20270102000100_varios_perfiles.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Columna y sincronización con rol/area
-- ---------------------------------------------------------------------------
alter table public.usuarios add column perfiles text[];
update public.usuarios set perfiles = array[public.perfil_de(rol, area)];
alter table public.usuarios
  alter column perfiles set not null,
  add constraint usuarios_perfiles_validos check (
    cardinality(perfiles) > 0
    and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'gerencia']::text[]);
comment on column public.usuarios.perfiles is
  'Perfiles de la persona (uno o más). Los permisos se suman. rol y area se calculan a partir de aquí.';

-- Con varios perfiles, un comercial o almacén puede tener rol despacho o administrador.
alter table public.usuarios drop constraint usuarios_comercial_solo_lectura;

-- Orden fijo y sin repetidos.
create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'gerencia']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.trg_usuarios_perfiles()
returns trigger language plpgsql
set search_path = public as $$
begin
  if tg_op = 'UPDATE' and new.perfiles is not distinct from old.perfiles
     and (new.rol is distinct from old.rol or new.area is distinct from old.area) then
    -- Cambio antiguo por rol/area: perfiles sigue a rol/area.
    new.perfiles := array[public.perfil_de(new.rol, new.area)];
  elsif new.perfiles is null then
    new.perfiles := array[public.perfil_de(new.rol, new.area)];
  end if;
  new.perfiles := public.normalizar_perfiles(new.perfiles);
  new.rol := case when 'administrador' = any(new.perfiles) then 'administrador'
                  when 'logistica' = any(new.perfiles) then 'despacho'
                  else 'gerencia' end::public.rol_personal;
  new.area := case when 'comercial' = any(new.perfiles) then 'comercial'
                   when 'almacen' = any(new.perfiles) then 'almacen' end;
  return new;
end $$;
create trigger usuarios_perfiles
  before insert or update on public.usuarios
  for each row execute function public.trg_usuarios_perfiles();

-- ---------------------------------------------------------------------------
-- Funciones de permiso
-- ---------------------------------------------------------------------------
create or replace function public.perfiles_actuales()
returns text[] language sql stable security definer
set search_path = public as $$
  select perfiles from public.usuarios where id = auth.uid() and activo
$$;

create or replace function public.tiene_perfil(p_perfil text)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios where id = auth.uid() and activo and p_perfil = any(perfiles))
$$;

create or replace function public.es_comercial()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.tiene_perfil('comercial')
$$;

create or replace function public.es_almacen()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.tiene_perfil('almacen')
$$;

-- Perfil principal (compatibilidad): el primero de la lista.
create or replace function public.perfil_actual()
returns text language sql stable security definer
set search_path = public as $$
  select perfiles[1] from public.usuarios where id = auth.uid() and activo
$$;

-- Comercial «solo»: sin un perfil que ya vea todo.
create or replace function public.solo_clientes_propios()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios where id = auth.uid() and activo
                    and 'comercial' = any(perfiles)
                    and not perfiles && array['administrador', 'logistica', 'gerencia']::text[])
$$;

create or replace function public.comerciales()
returns table (id uuid, nombre text) language sql stable security definer
set search_path = public as $$
  select u.id, u.nombre from public.usuarios u
   where u.activo and 'comercial' = any(u.perfiles) and public.es_personal()
   order by u.nombre
$$;

create or replace function public.trg_clientes_comercial()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  cambio boolean := case when tg_op = 'INSERT' then new.comercial_id is not null
                         else new.comercial_id is distinct from old.comercial_id end;
begin
  if cambio then
    if not public.es_administrador() and auth.uid() is not null then
      raise exception 'Solo un administrador asigna el comercial de un cliente.' using errcode = '42501';
    end if;
    if new.comercial_id is not null
       and not exists (select 1 from public.usuarios where id = new.comercial_id and activo and 'comercial' = any(perfiles)) then
      raise exception 'Elija un usuario activo del área comercial.';
    end if;
  end if;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Pantalla de usuarios
-- ---------------------------------------------------------------------------
drop function public.listar_personal();
create function public.listar_personal()
returns table (id uuid, nombre text, correo text, perfil text, perfiles text[], activo boolean, creado_en timestamptz,
               ultimo_ingreso timestamptz, clientes_asignados bigint)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador ve la lista de usuarios.' using errcode = '42501';
  end if;
  return query
    select u.id, u.nombre, a.email::text, u.perfiles[1], u.perfiles, u.activo, u.creado_en, a.last_sign_in_at,
           (select count(*) from public.clientes c where c.comercial_id = u.id)
      from public.usuarios u join auth.users a on a.id = u.id
     order by u.activo desc, u.nombre;
end $$;

-- Cambia perfiles, nombre y estado de una ficha de personal.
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

-- Versión con un solo perfil (compatibilidad).
create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfil text, p_activo boolean)
returns void language sql security definer
set search_path = public as $$
  select public.guardar_personal(p_usuario, p_nombre, array[p_perfil], p_activo)
$$;

create or replace function public.registrar_personal(p_correo text, p_nombre text, p_perfiles text[])
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  usuario uuid;
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador registra usuarios.' using errcode = '42501';
  end if;
  select id into usuario from auth.users
   where lower(email) = lower(trim(p_correo)) and not coalesce(is_anonymous, false);
  if usuario is null then
    raise exception 'No existe una cuenta con el correo %. Créela primero en Supabase (Authentication → Add user, con «Auto Confirm User»).', trim(p_correo);
  end if;
  if exists (select 1 from public.operadores_transbordo where user_id = usuario) then
    raise exception 'Ese correo es de un operador de transbordo. Use otro correo para el personal.';
  end if;
  insert into public.usuarios (id, nombre, rol, activo)
  values (usuario, trim(p_nombre), 'gerencia', false)
  on conflict (id) do nothing;
  perform public.guardar_personal(usuario, p_nombre, p_perfiles, true);
  return usuario;
end $$;

create or replace function public.registrar_personal(p_correo text, p_nombre text, p_perfil text)
returns uuid language sql security definer
set search_path = public as $$
  select public.registrar_personal(p_correo, p_nombre, array[p_perfil])
$$;

revoke execute on function public.normalizar_perfiles(text[]), public.trg_usuarios_perfiles(),
  public.perfiles_actuales(), public.tiene_perfil(text), public.listar_personal(),
  public.guardar_personal(uuid, text, text[], boolean), public.registrar_personal(text, text, text[])
  from public, anon;
grant execute on function public.perfiles_actuales(), public.tiene_perfil(text), public.listar_personal(),
  public.guardar_personal(uuid, text, text[], boolean), public.registrar_personal(text, text, text[])
  to authenticated;
