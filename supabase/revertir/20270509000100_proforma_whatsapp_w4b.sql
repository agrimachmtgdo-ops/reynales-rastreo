-- Reversión de 20270509000100_proforma_whatsapp_w4b.sql.
-- Se detiene si ya hay proformas enviadas por WhatsApp, aprobaciones por WhatsApp o tareas creadas por las
-- respuestas del cliente: son constancias comerciales y no se borran.
set search_path = public, extensions;

do $$
begin
  if exists (select 1 from public.cotizacion_envios_wa)
     or exists (select 1 from public.cotizaciones where aprobacion_tipo = 'whatsapp')
     or exists (select 1 from public.tareas_comerciales where origen = 'whatsapp') then
    raise exception 'Hay envíos, aprobaciones o tareas de WhatsApp registrados; la reversión se detiene para no perderlos.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-proforma-1-min';
  end if;
end
$cron$;

drop trigger if exists wa_proforma_respuesta on public.wa_mensajes;
drop function if exists public.wa_proforma_respuesta();
drop function if exists public.cotizacion_envios_whatsapp(uuid);
drop function if exists public.wa_proforma_respuesta_resultado(uuid, text, text);
drop function if exists public.wa_proforma_respuestas_pendientes();
drop function if exists public.wa_proforma_tarea(public.cotizacion_envios_wa, public.cotizaciones, text, text);
drop function if exists public.wa_proforma_registrar(uuid, uuid, uuid, uuid, text, text, uuid);
drop function if exists public.wa_proforma_preparar(uuid, uuid);
drop function if exists public.cotizacion_contactos_whatsapp(uuid);
drop function if exists public.codigo_cotizacion(public.cotizaciones);
drop function if exists public.cifra_bo(numeric);
drop table if exists public.cotizacion_envios_wa;
delete from public.configuracion where clave = 'whatsapp_plantilla_proforma';

alter table public.tareas_comerciales drop constraint tareas_comerciales_origen_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_origen_check check (origen in ('manual', 'cotizacion'));
alter table public.cotizaciones drop constraint cotizaciones_aprobacion_tipo_check;
alter table public.cotizaciones add constraint cotizaciones_aprobacion_tipo_check check (aprobacion_tipo in ('documento', 'telefono'));

-- Vuelve el cuerpo de W4a.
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
