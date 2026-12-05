-- Reversión de 20270518000100_contrato_w5b. Se detiene si algún cliente ya firmó por este medio (no se pierden firmas).
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.contrato_firmas_cliente) then
    raise exception 'Hay contratos firmados por el cliente (W5b): no se revierte para no perder las firmas.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-contrato-copia-1-min';
  end if;
end
$cron$;

drop function if exists public.contrato_copia_resultado(uuid, text, text);
drop function if exists public.contrato_copias_pendientes();
drop function if exists public.confirmar_foto_contrato(uuid, uuid, boolean);
drop function if exists public.contrato_fotos_recibidas(uuid);
drop function if exists public.contrato_enlaces_ficha(uuid);
drop function if exists public.imagen_firma_cliente(uuid);
drop function if exists public.contrato_pdf_por_enlace(text);
drop function if exists public.firmar_contrato_cliente(text, text, text, text);
drop function if exists public.contrato_por_enlace(text, text);
drop function if exists public.contrato_enlace_descartar(uuid);
drop function if exists public.contrato_enlace_registrar(uuid, text, text, uuid);
drop function if exists public.contrato_enlace_preparar(uuid, uuid);
drop function if exists public.contrato_enlace_de(text);
drop function if exists public.contrato_config_texto(text, text);
-- Verificación pública como en W5a (antes de quitar las columnas que usa).
create or replace function public.verificar_contrato(p_codigo text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
           'numero', k.numero, 'generado_en', k.generado_en, 'huella', k.huella, 'estado', k.estado,
           'vendedor', coalesce(k.contenido #>> '{partes,vendedor}', 'Industrias Reynales'),
           'comprador', coalesce(k.contenido #>> '{partes,comprador}', cl.razon_social),
           'firma_reynales', case when k.firma_reynales_en is null then null
                                  else jsonb_build_object('nombre', k.firma_reynales_nombre, 'cargo', k.firma_reynales_cargo, 'en', k.firma_reynales_en) end,
           'anulado_en', k.anulado_en)
    from public.contratos k
    join public.cotizaciones c on c.id = k.cotizacion_id
    left join public.clientes cl on cl.id = c.cliente_id
   where k.codigo = upper(btrim(coalesce(p_codigo, '')))
$$;

drop table if exists public.contrato_firmas_cliente;
drop table if exists public.contrato_enlaces;
alter table public.contratos drop constraint if exists contratos_firma_cliente;
update public.contratos set estado = 'firmado_reynales' where estado = 'firmado';
alter table public.contratos
  drop column if exists firma_cliente_en, drop column if exists firma_cliente_nombre,
  drop column if exists firma_cliente_cargo, drop column if exists firma_cliente_modo;
delete from public.configuracion where clave in ('panel_url', 'whatsapp_plantilla_contrato', 'whatsapp_plantilla_contrato_copia');

-- Requisitos del pedido como antes (solo el documento «contrato» subido).
create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_anticipo boolean;
  v_exige_anticipo boolean;
  v_bloquea boolean := coalesce((public.config_comercial('exigir_contrato_anticipo') #>> '{}')::boolean, false);
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then return null; end if;
  v_contrato := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'contrato');
  v_anticipo := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'anticipo');
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object(
    'hay_contrato', v_contrato,
    'anticipo_exigido', v_exige_anticipo,
    'anticipo_pct', c.anticipo_pct,
    'hay_anticipo', v_anticipo,
    'modo', case when v_bloquea then 'bloqueo' else 'aviso' end,
    'pendientes', to_jsonb(v_pendientes));
end $$;
