-- Enlace de descarga de la app de choferes (Fase 0: «la app debe ser fácil de instalar»).
--
-- El administrador guarda en el panel (Usuarios → App de choferes) el enlace de la última APK.
-- La página pública /instalar lo lee sin sesión para que el chofer descargue la app con un toque.
-- Solo se expone este valor: el resto de configuracion sigue siendo privado.

insert into public.configuracion (clave, valor) values ('enlace_app_chofer', '""')
on conflict (clave) do nothing;

-- Lectura pública (anon): devuelve solo el enlace y la fecha en que se cambió.
create or replace function public.enlace_app_chofer()
returns table (enlace text, actualizado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select nullif(valor #>> '{}', ''), actualizado_en
  from public.configuracion where clave = 'enlace_app_chofer'
$$;
revoke all on function public.enlace_app_chofer() from public;
grant execute on function public.enlace_app_chofer() to anon, authenticated;

-- Escritura: solo el administrador y solo enlaces https (vacío = quitar el enlace).
create or replace function public.fijar_enlace_app_chofer(p_enlace text)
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
  values ('enlace_app_chofer', to_jsonb(v), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;
revoke all on function public.fijar_enlace_app_chofer(text) from public, anon;
grant execute on function public.fijar_enlace_app_chofer(text) to authenticated;
