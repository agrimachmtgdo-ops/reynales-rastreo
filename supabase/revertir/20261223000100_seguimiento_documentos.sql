-- Revierte 20261223000100_seguimiento_documentos.sql.
-- Se pierden los PIN generados y los pases (temporales); no se tocan documentos ni pruebas de entrega.
drop policy if exists documentos_archivo_cliente on storage.objects;
drop function if exists public.pase_documento_vigente(text);
drop function if exists public.seguimiento_documentos_publico(text, text);
drop function if exists public.seguimiento_documentos_resumen(text);
drop function if exists public.enlace_cliente_valido(text);
drop function if exists public.generar_pin_enlace(uuid);
drop function if exists public.documento_visible_cliente(public.tipo_documento, text);
drop table if exists public.pases_documento;
update public.enlaces_seguimiento set pin_hash = null where pin_creado_en is not null;
alter table public.enlaces_seguimiento
  drop column if exists pin_bloqueado_hasta,
  drop column if exists pin_intentos,
  drop column if exists pin_creado_en;
