-- W4a · PDF de la proforma: copia fija que el sistema genera al emitir.
-- El panel arma el PDF (proforma + fichas técnicas) en el servidor, lo sube a «comercial» en cotizaciones/<id>/
-- y lo registra con esta función como documento de tipo «proforma_emitida».
-- • No vale como constancia de aprobación del cliente (esa sigue siendo la proforma firmada, correo o captura).
-- • Una sola copia vigente por cotización; cada versión nueva tiene la suya. Solo el administrador la anula.
-- • Nadie la carga a mano: las funciones de subida rechazan ese tipo.
-- Reversión: supabase/revertir/20270508000100_proforma_pdf_w4a.sql
set search_path = public, extensions;

alter table public.documentos_comerciales drop constraint documentos_comerciales_tipo_check;
alter table public.documentos_comerciales add constraint documentos_comerciales_tipo_check
  check (tipo in ('proforma', 'contrato', 'orden_compra', 'aceptacion', 'anticipo', 'otro', 'proforma_emitida'));
alter table public.documentos_comerciales add constraint documentos_comerciales_proforma_emitida
  check (tipo <> 'proforma_emitida' or (cotizacion_id is not null and mime = 'application/pdf'));

create unique index documentos_comerciales_una_proforma_emitida on public.documentos_comerciales (cotizacion_id)
  where tipo = 'proforma_emitida' and anulado_en is null;

comment on column public.documentos_comerciales.tipo is
  'proforma, contrato, orden_compra, aceptacion, anticipo y otro se suben a mano; proforma_emitida es el PDF fijo que genera el panel al emitir (W4a).';

-- Registrar la copia fija. Devuelve el id; si ya había una vigente, devuelve esa (no duplica).
create or replace function public.registrar_proforma_emitida(p_cotizacion uuid, p_ruta text, p_sha256 text, p_bytes integer)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_id uuid;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente guardan el PDF de la proforma.';
  end if;
  if c.emitida_en is null or c.numero is null or c.estado in ('borrador', 'pendiente_aprobacion') then
    raise exception 'La cotización todavía no se emitió.';
  end if;
  select id into v_id from public.documentos_comerciales
   where cotizacion_id = p_cotizacion and tipo = 'proforma_emitida' and anulado_en is null;
  if v_id is not null then return v_id; end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'cotizaciones' or split_part(p_ruta, '/', 2) <> p_cotizacion::text
     or p_ruta !~* '\.pdf$' then
    raise exception 'La ruta del archivo no corresponde a esta cotización.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el PDF subido. Vuelva a intentarlo.';
  end if;
  begin
    insert into public.documentos_comerciales (cotizacion_id, pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
    values (p_cotizacion, c.pedido_id, 'proforma_emitida',
            'Proforma N.º ' || lpad(c.numero::text, 3, '0') || '/' || lpad((c.anio % 100)::text, 2, '0')
              || case when c.version > 1 then ' v' || c.version else '' end,
            p_ruta, lower(p_sha256), p_bytes, 'application/pdf')
    returning id into v_id;
  exception when unique_violation then
    -- Otra persona la guardó al mismo tiempo: vale la primera.
    select id into v_id from public.documentos_comerciales
     where cotizacion_id = p_cotizacion and tipo = 'proforma_emitida' and anulado_en is null;
  end;
  return v_id;
end $$;

-- Las subidas a mano no aceptan el tipo del sistema (mismo cuerpo que antes, con esa validación).
create or replace function public.registrar_documento_cotizacion(
  p_cotizacion uuid, p_tipo text, p_descripcion text, p_ruta text, p_sha256 text, p_bytes integer, p_mime text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_id uuid;
begin
  if p_tipo = 'proforma_emitida' then raise exception 'La proforma emitida la genera el sistema; suba la firmada como «Proforma».'; end if;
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
  if p_tipo = 'proforma_emitida' then raise exception 'La proforma emitida la genera el sistema; suba la firmada como «Proforma».'; end if;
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

-- Anular: la copia fija solo la anula el administrador (por ejemplo, para volver a generarla); lo demás, igual que antes.
create or replace function public.anular_documento_comercial(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.documentos_comerciales;
begin
  select * into d from public.documentos_comerciales where id = p_id;
  if d.id is null then raise exception 'El documento no existe.'; end if;
  if d.anulado_en is not null then raise exception 'El documento ya estaba anulado.'; end if;
  if d.tipo = 'proforma_emitida' then
    if not (public.es_administrador() or public.tiene_perfil('administrador')) then
      raise exception 'Solo el administrador anula la proforma emitida.';
    end if;
  elsif not (public.es_administrador() or public.tiene_perfil('administrador')
          or (d.subido_por = auth.uid() and public.puede_editar_pedidos((select cliente_id from public.pedidos where id = d.pedido_id)))) then
    raise exception 'Solo el administrador o quien subió el documento lo anula.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Anote el motivo de la anulación.'; end if;
  update public.documentos_comerciales
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

revoke execute on function public.registrar_proforma_emitida(uuid, text, text, integer) from public, anon;
grant execute on function public.registrar_proforma_emitida(uuid, text, text, integer) to authenticated;
