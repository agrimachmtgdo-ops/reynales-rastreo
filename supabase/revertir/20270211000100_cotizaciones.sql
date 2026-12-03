-- Reversión de 20270211000100_cotizaciones.sql (flujo comercial V1a: cotizaciones).
-- Se detiene si ya hay cotizaciones, fichas técnicas o pedidos generados desde una cotización (para no perder datos sin aviso).
-- Deja las políticas del almacenamiento «comercial» como las dejó V0 (solo pedidos/<pedido>/).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.cotizaciones) or exists (select 1 from public.fichas_tecnicas)
     or exists (select 1 from public.pedidos where origen = 'cotizacion' or cotizacion_id is not null)
     or exists (select 1 from public.documentos_comerciales where cotizacion_id is not null or pedido_id is null) then
    raise exception 'Hay cotizaciones, fichas técnicas o pedidos generados desde cotizaciones: respáldelos y bórrelos a propósito antes de revertir.';
  end if;
end $$;

drop function if exists public.generar_pedido_cotizacion(uuid);
drop function if exists public.perder_cotizacion(uuid, text, text);
drop function if exists public.aprobar_cotizacion(uuid, text, text);
drop function if exists public.nueva_version_cotizacion(uuid);
drop function if exists public.autorizar_cotizacion(uuid, boolean, text);
drop function if exists public.emitir_cotizacion(uuid);
drop function if exists public.fijar_emision_cotizacion(uuid);
drop function if exists public.guardar_cotizacion(uuid, jsonb, jsonb);
drop function if exists public.siguiente_numero_proforma();
drop function if exists public.codigo_cotizacion(integer, integer);
drop function if exists public.precio_neto_cotizacion(uuid);
drop function if exists public.registrar_documento_cotizacion(uuid, text, text, text, text, integer, text);

-- Almacenamiento y documentos: vuelven a ser solo del pedido.
drop policy if exists comercial_archivo_leer on storage.objects;
drop policy if exists comercial_archivo_subir on storage.objects;
create policy comercial_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'comercial' and split_part(name, '/', 1) = 'pedidos'
         and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_ver_precio(p.cliente_id)));
create policy comercial_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'comercial' and split_part(name, '/', 1) = 'pedidos'
              and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_editar_pedidos(p.cliente_id)));
drop policy if exists documentos_comerciales_leer on public.documentos_comerciales;
create policy documentos_comerciales_leer on public.documentos_comerciales for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id and public.puede_ver_precio(p.cliente_id)));
alter table public.documentos_comerciales drop constraint if exists documentos_comerciales_duenio;
drop index if exists public.documentos_comerciales_cotizacion;
alter table public.documentos_comerciales drop column if exists cotizacion_id;
alter table public.documentos_comerciales alter column pedido_id set not null;

alter table public.pedidos drop constraint if exists pedidos_origen_check;
alter table public.pedidos add constraint pedidos_origen_check check (origen in ('manual', 'excel'));
alter table public.pedidos drop column if exists cotizacion_id;

drop table if exists public.cotizacion_descuentos;
drop table if exists public.cotizaciones;
drop table if exists public.proforma_numeros;

drop function if exists public.guardar_plantilla_contrato(jsonb, text, boolean);
drop table if exists public.plantillas_contrato;
drop function if exists public.registrar_ficha_tecnica(uuid, text, text, text, integer);
drop table if exists public.fichas_tecnicas;
drop function if exists public.fijar_precio_referencia(uuid, numeric, numeric, text, text);
drop table if exists public.precios_referencia;
drop function if exists public.sumar_dias_habiles(date, integer);
drop function if exists public.fijar_feriado(date, text, boolean);
drop table if exists public.feriados;
drop function if exists public.fijar_config_comercial(jsonb);
drop function if exists public.config_comercial(text);
delete from public.configuracion where clave in ('exportador', 'cotizacion_validez_dias_habiles', 'recargo_recojo', 'proforma_numero_inicial');
