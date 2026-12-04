-- Reversión de 20270312000100_turnos_planta.sql (turno por línea, jefes de turno, perfil «planta»).
-- Se detiene si ya hay turnos o cuentas de tableta, para no perder datos reales.
set search_path = public, extensions;
do $$ begin
  if exists (select 1 from public.turnos_planta) then
    raise exception 'Hay turnos registrados: respáldelos antes de revertir.';
  end if;
  if exists (select 1 from public.usuarios where 'planta' = any(perfiles)) then
    raise exception 'Hay cuentas con el perfil «planta»: cámbieles el perfil antes de revertir.';
  end if;
end $$;

drop function if exists public.reabrir_turno(uuid, text);
drop function if exists public.aprobar_turno(uuid);
drop function if exists public.cerrar_turno(uuid, uuid, text, text, jsonb);
drop function if exists public.abrir_turno(uuid, uuid, date, uuid, text, jsonb);
drop function if exists public.guardar_lecturas_turno(uuid, uuid, text, jsonb);
drop function if exists public.verificar_pin_jefe(uuid, text);
drop function if exists public.guardar_jefe_turno(uuid, text, text, boolean);
drop table if exists public.lecturas_energia_turno;
drop table if exists public.turnos_planta;
drop table if exists public.jefes_turno;

drop policy lineas_planta_leer on public.lineas_planta;
drop policy equipos_planta_leer on public.equipos_planta;
drop policy turnos_plantilla_leer on public.turnos_plantilla;
create policy lineas_planta_leer    on public.lineas_planta    for select to authenticated using (public.es_personal());
create policy equipos_planta_leer   on public.equipos_planta   for select to authenticated using (public.es_personal());
create policy turnos_plantilla_leer on public.turnos_plantilla for select to authenticated using (public.es_personal());
drop function if exists public.lee_planta();
drop function if exists public.opera_planta();

create or replace function public.es_personal()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.rol_actual() is not null
$$;

alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[]);

-- normalizar_perfiles y guardar_personal vuelven a la versión de 20270121000100.
create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[], p)), '{}')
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
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[] then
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
