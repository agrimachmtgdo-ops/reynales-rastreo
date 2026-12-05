-- Reversión de 20270210000100_comercial_pedido.sql (flujo comercial V0).
-- Se detiene si ya hay condiciones o documentos comerciales cargados (para no perder datos sin aviso).
-- Ojo: el almacenamiento «comercial» queda si tiene archivos (bórrelos a mano desde Storage si hace falta).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.condiciones_pedido) or exists (select 1 from public.documentos_comerciales) then
    raise exception 'Hay condiciones o documentos comerciales cargados: respáldelos y bórrelos a propósito antes de revertir.';
  end if;
end $$;

drop policy if exists comercial_archivo_leer on storage.objects;
drop policy if exists comercial_archivo_subir on storage.objects;
delete from storage.buckets b where b.id = 'comercial' and not exists (select 1 from storage.objects o where o.bucket_id = 'comercial');

drop function if exists public.anular_documento_comercial(uuid, text);
drop function if exists public.registrar_documento_comercial(uuid, text, text, text, text, integer, text);
drop function if exists public.guardar_condiciones_pedido(uuid, jsonb);
drop table if exists public.documentos_comerciales;
drop table if exists public.historial_condiciones_pedido;
drop table if exists public.condiciones_pedido;
drop function if exists public.puede_ver_precio(uuid);
