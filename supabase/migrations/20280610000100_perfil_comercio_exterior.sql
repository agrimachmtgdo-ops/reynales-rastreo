-- Usuarios · Perfil «Comercio Exterior». Va en un PR aparte porque toca el módulo Usuarios. Se apoya en GD-01 y GD-02.
--
--   1. Perfil «comercio_exterior»: va solo, igual que «Portería», y no es «personal»: no lee pedidos, precios, clientes, misiones, Finanzas,
--      inventario ni usuarios. La regla de que va solo también está en la tabla, no solo en la función.
--   2. Gestión documental lo reconoce por su perfil. Se retira la lista aparte (configuracion 'gd_comercio_exterior'): hay una sola forma
--      de darlo, en Usuarios, y la da el administrador. Ve solo las exportaciones que abrió o que se le asignaron, como ya hacía GD-01.
--   3. No crea, activa ni cambia ninguna cuenta: nadie tiene este perfil hasta que un administrador lo asigne.
--
-- Reversible: revertir/20280610000100_perfil_comercio_exterior.sql (se detiene si alguien ya tiene el perfil).

do $$ begin
  if exists (select 1 from public.configuracion where clave = 'gd_comercio_exterior' and valor <> '[]'::jsonb) then
    raise exception 'Hay personas en la lista de Comercio Exterior: páselas al perfil desde Usuarios antes de retirarla.';
  end if;
end $$;

-- 1 · Usuarios ---------------------------------------------------------------------------------------------------------
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria', 'comercio_exterior']::text[]
  and (not 'comercio_exterior' = any (perfiles) or cardinality(perfiles) = 1));

CREATE OR REPLACE FUNCTION public.normalizar_perfiles(p_perfiles text[])
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria', 'comercio_exterior']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$function$;

CREATE OR REPLACE FUNCTION public.es_personal()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (select 1 from public.usuarios
                  where id = auth.uid() and activo
                    and perfiles is distinct from array['planta']::text[]
                    and perfiles is distinct from array['porteria']::text[]
                    and perfiles is distinct from array['comercio_exterior']::text[])
$function$;

CREATE OR REPLACE FUNCTION public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria', 'comercio_exterior']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if 'planta' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Tableta de planta» va solo: es la cuenta de la tableta de una línea.';
  end if;
  if 'porteria' = any(v_perfiles) and cardinality(v_perfiles) > 1 then
    raise exception 'El perfil «Portería» va solo: es la cuenta del guardia de la puerta.';
  end if;
  if 'comercio_exterior' = any(v_perfiles) then
    if cardinality(v_perfiles) > 1 then
      raise exception 'El perfil «Comercio Exterior» va solo: ve únicamente sus exportaciones, y otro perfil le abriría el resto.';
    end if;
    if exists (select 1 from public.erp_cargos where usuario_id = p_usuario) then
      raise exception 'Esa persona tiene un cargo del ERP, que abre otros módulos: quítelo antes de darle Comercio Exterior.';
    end if;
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
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $function$;

-- 2 · Gestión documental: lo reconoce por el perfil --------------------------------------------------------------------
create or replace function public.gd__es_comex() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.usuarios where id = auth.uid() and activo and 'comercio_exterior' = any (perfiles))
$$;
CREATE OR REPLACE FUNCTION public.gd__ve_usuario(p_usuario uuid, p_expediente uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select exists (
    select 1 from public.gd_expedientes e join public.usuarios u on u.id = p_usuario and u.activo
      left join public.erp_cargos c on c.usuario_id = u.id
     where e.id = p_expediente
       and (not exists (select 1 from public.fin_usuario_unidades x where x.usuario_id = u.id) or exists (select 1 from public.fin_usuario_unidades x where x.usuario_id = u.id and x.unidad_id = e.unidad_id))
       and ('administrador' = any (u.perfiles) or c.cargo in ('gerente_general', 'jefe_adm_financiero', 'contadora')
            or ('comercial' = any (u.perfiles) and (e.creado_por = u.id or e.responsable_id = u.id or exists (select 1 from public.clientes k where k.id = e.cliente_id and k.comercial_id = u.id)))
            or ('comercio_exterior' = any (u.perfiles) and e.mercado = 'exportacion' and (e.creado_por = u.id or e.responsable_id = u.id))))
$function$;

CREATE OR REPLACE FUNCTION public.gd_personas(p_expediente uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, nombre text, area text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.gd_participa() or (p_expediente is not null and not public.gd_ve_expediente(p_expediente)) then raise exception 'El expediente no existe o no le corresponde.' using errcode = '42501'; end if;
  return query
  select u.id, u.nombre, case when c.cargo = 'gerente_general' then 'gerencia' when c.cargo in ('contadora', 'jefe_adm_financiero') then 'contabilidad'
                              when 'comercio_exterior' = any (u.perfiles) then 'comercio_exterior'
                              when 'comercial' = any (u.perfiles) then 'comercial' else 'administracion' end
    from public.usuarios u left join public.erp_cargos c on c.usuario_id = u.id
   where u.activo and case when p_expediente is not null then public.gd__ve_usuario(u.id, p_expediente)
                           else c.cargo in ('gerente_general', 'jefe_adm_financiero', 'contadora') or 'comercial' = any (u.perfiles) or 'comercio_exterior' = any (u.perfiles) end
   order by 3, 2;
end $function$;

-- Quiénes lo llevan: lo ve la Gerencia en el panel de control. Se asigna en Usuarios.
drop function public.gd_comercio_exterior_asignar(uuid, boolean);
drop function public.gd_comercio_exterior();
create function public.gd_comercio_exterior() returns table (id uuid, nombre text)
language plpgsql stable security definer set search_path = public as $$
begin
  if not (public.gd_activo() and (public.gd__aprueba() or public.es_administrador())) then raise exception 'Quién lleva Comercio Exterior lo ve la Gerencia.' using errcode = '42501'; end if;
  return query select u.id, u.nombre from public.usuarios u where u.activo and 'comercio_exterior' = any (u.perfiles) order by u.nombre;
end $$;
revoke all on function public.gd_comercio_exterior() from public, anon, authenticated;
grant execute on function public.gd_comercio_exterior() to authenticated;
delete from public.configuracion where clave = 'gd_comercio_exterior';
