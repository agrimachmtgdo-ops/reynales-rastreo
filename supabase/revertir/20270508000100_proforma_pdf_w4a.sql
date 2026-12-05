-- Reversión de 20270508000100_proforma_pdf_w4a.sql.
-- Se detiene si ya hay PDF de proformas emitidas registrados (vigentes o anulados): son la constancia de lo que
-- se envió al cliente y no se borran. Las funciones vuelven a su cuerpo anterior.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.documentos_comerciales where tipo = 'proforma_emitida') then
    raise exception 'Hay PDF de proformas emitidas registrados; la reversión se detiene para no perderlos.';
  end if;
end $$;

drop function if exists public.registrar_proforma_emitida(uuid, text, text, integer);
drop index if exists public.documentos_comerciales_una_proforma_emitida;
alter table public.documentos_comerciales drop constraint if exists documentos_comerciales_proforma_emitida;
alter table public.documentos_comerciales drop constraint documentos_comerciales_tipo_check;
alter table public.documentos_comerciales add constraint documentos_comerciales_tipo_check
  check (tipo in ('proforma', 'contrato', 'orden_compra', 'aceptacion', 'anticipo', 'otro'));
comment on column public.documentos_comerciales.tipo is null;

create or replace function public.registrar_documento_cotizacion(
  p_cotizacion uuid, p_tipo text, p_descripcion text, p_ruta text, p_sha256 text, p_bytes integer, p_mime text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_id uuid;
begin
  select cliente_id into v_cliente from public.cotizaciones where id = p_cotizacion;
  if v_cliente is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente suben documentos comerciales.';
  end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'cotizaciones' or split_part(p_ruta, '/', 2) <> p_cotizacion::text then
    raise exception 'La ruta del archivo no corresponde a esta cotización.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el archivo subido. Vuelva a intentarlo.';
  end if;
  insert into public.documentos_comerciales (cotizacion_id, pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
  values (p_cotizacion, (select pedido_id from public.cotizaciones where id = p_cotizacion), p_tipo,
          nullif(btrim(coalesce(p_descripcion, '')), ''), p_ruta, lower(p_sha256), p_bytes, p_mime)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.registrar_documento_comercial(
  p_pedido uuid, p_tipo text, p_descripcion text, p_ruta text, p_sha256 text, p_bytes integer, p_mime text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_id uuid;
begin
  select cliente_id into v_cliente from public.pedidos where id = p_pedido;
  if v_cliente is null then raise exception 'El pedido no existe.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente suben documentos comerciales.';
  end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'pedidos' or split_part(p_ruta, '/', 2) <> p_pedido::text then
    raise exception 'La ruta del archivo no corresponde a este pedido.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el archivo subido. Vuelva a intentarlo.';
  end if;
  insert into public.documentos_comerciales (pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
  values (p_pedido, p_tipo, nullif(btrim(coalesce(p_descripcion, '')), ''), p_ruta, lower(p_sha256), p_bytes, p_mime)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.anular_documento_comercial(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.documentos_comerciales;
begin
  select * into d from public.documentos_comerciales where id = p_id;
  if d.id is null then raise exception 'El documento no existe.'; end if;
  if d.anulado_en is not null then raise exception 'El documento ya estaba anulado.'; end if;
  if not (public.es_administrador() or public.tiene_perfil('administrador')
          or (d.subido_por = auth.uid() and public.puede_editar_pedidos((select cliente_id from public.pedidos where id = d.pedido_id)))) then
    raise exception 'Solo el administrador o quien subió el documento lo anula.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Anote el motivo de la anulación.'; end if;
  update public.documentos_comerciales
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;
