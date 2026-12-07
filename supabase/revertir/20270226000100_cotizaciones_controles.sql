-- Reversión de 20270226000100_cotizaciones_controles.sql (controles de la cotización A–C).
-- Se detiene si ya hay comprobantes de anticipo o eventos de pedido generado (se perderían).
do $$ begin
  if exists (select 1 from public.documentos_comerciales where tipo = 'anticipo') then
    raise exception 'Hay comprobantes de anticipo subidos: la reversión no puede quitar ese tipo de documento.';
  end if;
  if exists (select 1 from public.cotizacion_eventos) then
    raise exception 'Hay eventos de pedidos generados: la reversión los borraría.';
  end if;
end $$;

-- Quita la anotación posterior (138/26) y deja la fecha de aprobación como estaba.
update public.cotizaciones set autorizada_en = null, autorizada_por = null, nota_autorizacion = null
 where autorizacion_origen = 'registro_posterior';

drop function public.cotizacion_requisitos_pedido(uuid);
drop function public.fijar_exigir_contrato_anticipo(boolean);
drop table public.cotizacion_eventos;
delete from public.configuracion where clave = 'exigir_contrato_anticipo';
alter table public.documentos_comerciales drop constraint documentos_comerciales_tipo_check;
alter table public.documentos_comerciales add constraint documentos_comerciales_tipo_check
  check (tipo in ('proforma', 'contrato', 'orden_compra', 'aceptacion', 'otro'));

drop function public.emitir_cotizacion(uuid, text);
drop function public.aprobar_cotizacion(uuid, text, text, timestamptz);

create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    vence_el = public.sumar_dias_habiles(v_hoy, c.validez_dias),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador'),
    ficha_id = (select id from public.fichas_especificacion where producto_id = c.producto_id and vigente)
  where id = p_id;
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;

create or replace function public.emitir_cotizacion(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_piso numeric;
  v_neto numeric;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  select precio_piso into v_piso from public.precio_vigente(c.producto_id, c.incoterm, (now() at time zone 'America/La_Paz')::date);
  v_neto := public.precio_neto_cotizacion(p_id);
  update public.cotizaciones set precio_piso = v_piso where id = p_id;
  if c.moneda = 'USD' and v_piso is not null and v_neto < v_piso
     and not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
    return 'pendiente_aprobacion';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

create or replace function public.aprobar_cotizacion(p_id uuid, p_tipo text, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'enviada' then raise exception 'Solo se aprueba una cotización enviada al cliente.'; end if;
  if c.vence_el < (now() at time zone 'America/La_Paz')::date then
    raise exception 'La cotización venció el %. Cree una nueva versión con la fecha y el tipo de cambio de hoy.', to_char(c.vence_el, 'DD/MM/YYYY');
  end if;
  if p_tipo = 'documento' then
    if not exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null
                     and tipo in ('aceptacion', 'proforma', 'contrato')) then
      raise exception 'Suba primero la constancia del cliente: proforma firmada, correo o captura de WhatsApp.';
    end if;
  elsif p_tipo = 'telefono' then
    if length(btrim(coalesce(p_nota, ''))) < 15 then
      raise exception 'Anote quién aprobó, cuándo y por qué medio (por ejemplo: «Juana Quispe por teléfono el 05/12 a las 10:30»).';
    end if;
  else
    raise exception 'Indique la constancia de la aprobación.';
  end if;
  update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), aprobada_registro = auth.uid(),
         aprobacion_tipo = p_tipo, aprobacion_nota = nullif(btrim(coalesce(p_nota, '')), '')
   where id = p_id;
end $$;

create or replace function public.generar_pedido_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_producto text;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  if c.pedido_id is not null then raise exception 'Esta cotización ya generó su pedido.'; end if;
  select nombre into v_producto from public.productos where id = c.producto_id;
  v_pedido := public.guardar_pedido(null, jsonb_build_object(
    'cliente_id', c.cliente_id, 'orden_compra', 'Prof. ' || public.codigo_cotizacion(c.anio, c.numero),
    'producto', v_producto || coalesce(' · ' || c.presentacion, ''), 'toneladas', c.toneladas,
    'entrega_desde', c.despacho_desde, 'entrega_hasta', c.despacho_hasta, 'destino_id', c.lugar_id, 'incoterm', c.incoterm,
    'origen', 'cotizacion',
    'notas', 'Generado desde la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || case when c.version > 1 then ' v' || c.version else '' end || '.'));
  update public.pedidos set cotizacion_id = p_id where id = v_pedido;
  insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                         tolerancia_pct, nota, actualizado_por)
  values (v_pedido, public.precio_neto_cotizacion(p_id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
          c.seguro, c.tolerancia_pct, 'Precio neto de la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || '.', auth.uid());
  update public.documentos_comerciales set pedido_id = v_pedido where cotizacion_id = p_id;
  update public.cotizaciones set pedido_id = v_pedido where id = p_id;
  return v_pedido;
end $$;

revoke execute on function public.emitir_cotizacion(uuid), public.aprobar_cotizacion(uuid, text, text) from public, anon;
grant execute on function public.emitir_cotizacion(uuid), public.aprobar_cotizacion(uuid, text, text) to authenticated;
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;

alter table public.cotizaciones drop column autorizacion_origen, drop column aprobada_registrada_en;
