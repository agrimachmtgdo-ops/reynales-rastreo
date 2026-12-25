-- Revierte 20280602000100_gd_deposito. Se detiene si ya hay archivos o versiones: primero se copian fuera con su huella.
do $$
begin
  if exists (select 1 from storage.objects where bucket_id = 'gd') or exists (select 1 from public.gd_versiones) then
    raise exception 'El depósito gd ya tiene archivos: cópielos con su manifiesto y retírelos antes de revertir.';
  end if;
end $$;
drop policy gd_archivo_leer on storage.objects;
drop policy gd_archivo_subir on storage.objects;
drop function public.gd_respaldo_listo(), public.gd_respaldo_registrar(date, integer, text, text), public.gd_manifiesto(), public.gd_puede_subir(text), public.gd_puede_leer(text, text),
  public.gd_version_registrar(uuid, text, text, bigint, text, text, text, text), public.gd_version_abrir(uuid), public.gd_archivos_sueltos(), public.gd__documento_de_ruta(text);
delete from public.configuracion where clave = 'gd_respaldo';
-- El depósito «gd» queda creado, vacío y sin políticas (nadie lo lee ni lo escribe): Supabase rechaza el DELETE directo
-- sobre storage.buckets. Para retirarlo del todo se borra desde el panel de Supabase.
