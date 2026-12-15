-- Enlace de instalación de la app de choferes para iPhone (instalación directa, «ad hoc»).
--
-- Igual que el enlace de la APK (20270117000100): el administrador lo guarda en Usuarios → App de
-- choferes y la página pública /instalar lo muestra cuando el chofer la abre desde un iPhone.
-- Solo se agrega una clave nueva en configuracion y dos funciones; nada de lo existente cambia.

insert into public.configuracion (clave, valor) values ('enlace_app_chofer_ios', '""')
on conflict (clave) do nothing;

-- Lectura pública (anon): devuelve solo el enlace de iPhone y la fecha en que se cambió.
create or replace function public.enlace_app_chofer_ios()
returns table (enlace text, actualizado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select nullif(valor #>> '{}', ''), actualizado_en
  from public.configuracion where clave = 'enlace_app_chofer_ios'
$$;
revoke all on function public.enlace_app_chofer_ios() from public;
grant execute on function public.enlace_app_chofer_ios() to anon, authenticated;

-- Escritura: solo el administrador y solo enlaces https (vacío = quitar el enlace).
create or replace function public.fijar_enlace_app_chofer_ios(p_enlace text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v text := btrim(coalesce(p_enlace, ''));
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el enlace de la app.' using errcode = '42501';
  end if;
  if v <> '' and (v !~ '^https://[^\s<>"'']+$' or length(v) > 500) then
    raise exception 'El enlace debe empezar con https:// y no tener espacios.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('enlace_app_chofer_ios', to_jsonb(v), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;
revoke all on function public.fijar_enlace_app_chofer_ios(text) from public, anon;
grant execute on function public.fijar_enlace_app_chofer_ios(text) to authenticated;
