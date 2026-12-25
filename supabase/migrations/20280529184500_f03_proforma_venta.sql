-- F03. Solo se invoca al crear cada pedido nuevo desde una proforma aprobada.
-- No reasignar ventas históricas, crear facturas, aplicar cobros ni modificar la cartera.
create function public.f03__venta_pedido(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  d public.pedidos;
  c public.cotizaciones;
  k public.condiciones_pedido;
  tercero uuid;
  ref text;
  pendiente text;
  venta uuid;
begin
  select * into strict d from public.pedidos where id=p_id for update;
  select * into strict c from public.cotizaciones where id=d.cotizacion_id and estado='aprobada' and cliente_id=d.cliente_id;
  select * into strict k from public.condiciones_pedido where pedido_id=d.id;
  select tercero_id into tercero from public.clientes where id=d.cliente_id;
  ref := public.codigo_cotizacion(c.anio,c.numero);
  if exists (select 1 from public.erp_ventas where pedido_id=d.id and estado in ('registrada','aprobada','cerrada')) then return; end if;
  begin
    if exists (select 1 from public.erp_ventas v where v.estado in ('registrada','aprobada','cerrada')
        and (v.cotizacion_id=c.id or (v.tercero_id=tercero and lower(trim(v.referencia))=lower(ref)))
        and (v.pedido_id is null or not exists (select 1 from public.cotizacion_lineas l
          where l.cotizacion_id=c.id and l.pedido_id=v.pedido_id))) then
      raise exception 'Existe una venta previa para esta proforma. Revise el vínculo en Ventas antes de registrar otra.';
    end if;
    if k.terminos_pago is null or k.terminos_pago not in ('anticipado','anticipo_y_saldo','credito','contra_documentos')
       or k.saldo_desde='documento_transporte' or k.saldo_vence in ('fecha','antes_embarque')
       or (k.saldo_vence='contra_documentos' and k.terminos_pago<>'contra_documentos')
       or (k.terminos_pago='credito' and k.saldo_dias is null)
       or (k.terminos_pago='anticipo_y_saldo' and coalesce(k.anticipo_pct,0) not between 0.01 and 99.99)
       or (k.terminos_pago='anticipado' and coalesce(k.anticipo_pct,100)<>100) then
      raise exception 'La condición de pago o el vencimiento requiere revisión. Conserve los términos de la proforma.';
    end if;
    if k.precio_t is null or k.precio_t<=0 or k.moneda is null or round(k.precio_t,2)<>k.precio_t then
      raise exception 'Revise el precio neto y la moneda antes de registrar la venta.';
    end if;
    venta := public.erp_venta_registrar(jsonb_build_object(
      'tipo',case when public.cotizacion_es_exportacion(c.id) then 'exportacion' else 'nacional' end,
      'documento','proforma','referencia',ref,'cotizacion_id',c.id,'pedido_id',d.id,
      'tercero_id',tercero,'producto_id',d.producto_id,'toneladas',d.toneladas,
      'moneda',k.moneda,'precio_t',k.precio_t,'incoterm',d.incoterm,'forma_pago',k.terminos_pago,
      'anticipo_pct',case when k.terminos_pago='anticipado' then 100 when k.terminos_pago='anticipo_y_saldo' then k.anticipo_pct end,
      'plazo_dias',coalesce(k.saldo_dias,0),'plazo_desde',case when k.saldo_desde='llegada_destino' then 'entrega' else 'factura' end,
      'flete',case when d.incoterm='EXW' then 'recoge' else 'incluido' end,
      'nota','Generada desde '||ref||' v'||c.version||' · '||d.codigo));
  exception when raise_exception or check_violation or unique_violation or numeric_value_out_of_range then
    pendiente := case when sqlstate='P0001' then sqlerrm else 'Revise las condiciones de la proforma y si ya existe una venta.' end;
  end;
  if pendiente is not null then
    insert into public.tareas_comerciales(titulo,detalle,responsable_id,cliente_id,cotizacion_id,origen,tipo,vence_en,creado_por)
    values ('Revisar venta de '||d.codigo,left(ref||' · '||pendiente,500),coalesce(c.comercial_id,auth.uid()),d.cliente_id,c.id,'sistema','consulta',now(),auth.uid());
  end if;
end $$;
revoke all on function public.f03__venta_pedido(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.generar_pedido_cotizacion(p_id uuid, p_entrega_hasta date DEFAULT NULL::date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_primero uuid;
  v_codigo text;
  v_req jsonb;
  v_pend jsonb;
  v_varias boolean;
  v_pedidos jsonb := '[]'::jsonb;
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  -- La fila de la proforma ya está bloqueada. Un reintento no reabre ventas ni repone líneas canceladas.
  if exists (select 1 from public.cotizacion_pedidos_activos(p_id)) then
    if exists (select 1 from public.cotizacion_lineas l where l.cotizacion_id = p_id)
       and not exists (select 1 from public.cotizacion_lineas l left join public.pedidos d on d.id = l.pedido_id
         where l.cotizacion_id = p_id and (d.id is null or d.estado = 'cancelado'
           or d.cliente_id <> c.cliente_id or d.cotizacion_id is distinct from c.id))
       and exists (select 1 from public.cotizacion_lineas where cotizacion_id=p_id and pedido_id=c.pedido_id)
    then return c.pedido_id; end if;
    raise exception 'La proforma tiene pedidos parciales o cancelados. Revise los vínculos antes de continuar.';
  end if;
  if not exists (select 1 from public.cotizacion_lineas where cotizacion_id=p_id) then
    raise exception 'La proforma no tiene productos.';
  end if;
  v_req := public.cotizacion_requisitos_pedido(p_id);
  v_pend := coalesce(v_req -> 'pendientes', '[]'::jsonb);
  if v_req ->> 'modo' = 'bloqueo' and jsonb_array_length(v_pend) > 0 then
    raise exception 'Falta %: suba % en Documentos antes de generar el pedido.',
      case when v_pend ? 'contrato' and v_pend ? 'anticipo' then 'el contrato firmado y el comprobante del anticipo'
           when v_pend ? 'contrato' then 'el contrato firmado' else 'el comprobante del anticipo' end,
      case when jsonb_array_length(v_pend) > 1 then 'ambos' else 'el documento' end;
  end if;
  if p_entrega_hasta is not null and c.despacho_desde is not null and p_entrega_hasta < c.despacho_desde then
    raise exception 'La fecha límite de entrega (%) no puede ser anterior al inicio del despacho (%).',
      to_char(p_entrega_hasta, 'DD/MM/YYYY'), to_char(c.despacho_desde, 'DD/MM/YYYY');
  end if;
  v_codigo := public.codigo_cotizacion(c.anio, c.numero);
  v_varias := (select count(*) from public.cotizacion_lineas where cotizacion_id = p_id) > 1;
  for r in select l.*, p.nombre from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
            where l.cotizacion_id = p_id order by l.orden loop
    v_pedido := public.guardar_pedido(null, jsonb_build_object(
      'cliente_id', c.cliente_id,
      -- La orden de compra no se repite por cliente: con varios productos lleva el número de línea.
      'orden_compra', null,
      'producto', r.nombre, 'toneladas', r.toneladas,
      'entrega_desde', c.despacho_desde, 'entrega_hasta', coalesce(p_entrega_hasta, c.despacho_hasta), 'destino_id', case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.puerto_embarque_id else c.lugar_id end, 'incoterm', c.incoterm,
      'origen', 'cotizacion',
      'notas', 'Generado desde la proforma ' || v_codigo || case when c.version > 1 then ' v' || c.version else '' end
               || case when v_varias then ', producto ' || r.orden else '' end
               || coalesce(' · ' || r.presentacion, '') || '.'));
    update public.pedidos set cotizacion_id = p_id, producto_id = r.producto_id, presentacion = public.presentacion_codigo(r.presentacion), frontera_salida_id = c.frontera_salida_id, lugar_carga_id = c.lugar_carga_id, lugar_incoterm_id = case when public.es_regla_maritima(c.incoterm) and c.puerto_embarque_id is not null then c.lugar_id end where id = v_pedido;
    insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                           tolerancia_pct, nota, actualizado_por)
    values (v_pedido, public.precio_neto_linea(r.id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
            c.seguro, r.tolerancia_pct, 'Precio neto de la proforma ' || v_codigo || '.', auth.uid());
    update public.cotizacion_lineas set pedido_id = v_pedido where id = r.id;
    perform public.f03__venta_pedido(v_pedido);
    v_pedidos := v_pedidos || to_jsonb(v_pedido);
    if v_primero is null then v_primero := v_pedido; end if;
  end loop;
  -- Los documentos de la cotización quedan con el primer pedido (los demás pedidos los ven por la cotización).
  update public.documentos_comerciales set pedido_id = v_primero where cotizacion_id = p_id;
  update public.cotizaciones set pedido_id = v_primero where id = p_id;
  insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo, con_pendientes, detalle)
  values (p_id, v_primero, 'pedido_generado', jsonb_array_length(v_pend) > 0,
          jsonb_build_object('pendientes', v_pend, 'modo', v_req ->> 'modo', 'pedidos', v_pedidos));
  return v_primero;
end $function$;

CREATE OR REPLACE FUNCTION public.aprobar_cotizacion(p_id uuid, p_tipo text, p_nota text, p_fecha timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cotizaciones;
  -- Sin fecha (pantalla anterior): se toma el momento del registro, como antes.
  v_fecha timestamptz := coalesce(p_fecha, now());
  v_dia date := (coalesce(p_fecha, now()) at time zone 'America/La_Paz')::date;
  v_constancia boolean;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'enviada' then raise exception 'Solo se aprueba una cotización enviada al cliente.'; end if;
  if v_fecha > now() + interval '10 minutes' then raise exception 'La fecha de aprobación no puede ser futura.'; end if;
  if v_dia < (c.emitida_en at time zone 'America/La_Paz')::date then
    raise exception 'La fecha de aprobación (%) es anterior a la emisión (%).',
      to_char(v_dia, 'DD/MM/YYYY'), to_char(c.emitida_en at time zone 'America/La_Paz', 'DD/MM/YYYY');
  end if;
  if v_dia > c.vence_el then
    raise exception 'El cliente aprobó el %, después de la validez (%). Cree una nueva versión con la fecha y el tipo de cambio de hoy.',
      to_char(v_dia, 'DD/MM/YYYY'), to_char(c.vence_el, 'DD/MM/YYYY');
  end if;
  v_constancia := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null
                            and tipo in ('aceptacion', 'proforma', 'contrato'));
  -- E10: con fecha de otro día, la constancia subida es obligatoria.
  if v_dia <> (now() at time zone 'America/La_Paz')::date and not v_constancia then
    raise exception 'La aprobación es del % (otro día): suba primero la constancia del cliente (proforma firmada, correo o captura de WhatsApp) en Documentos.',
      to_char(v_dia, 'DD/MM/YYYY');
  end if;
  if p_tipo = 'documento' then
    if not v_constancia then
      raise exception 'Suba primero la constancia del cliente: proforma firmada, correo o captura de WhatsApp.';
    end if;
  elsif p_tipo = 'telefono' then
    if length(btrim(coalesce(p_nota, ''))) < 5 then
      raise exception 'Anote quién aprobó y por qué medio (por ejemplo: «Juana Quispe por teléfono»).';
    end if;
    -- Fase 1: en exportación, la aprobación telefónica exige la captura del mensaje.
    if public.cotizacion_es_exportacion(p_id) and not v_constancia then
      raise exception 'Es una exportación: suba primero en Documentos la captura del mensaje en que el cliente aprueba.';
    end if;
  else
    raise exception 'Indique la constancia de la aprobación.';
  end if;
  update public.cotizaciones set estado = 'aprobada', aprobada_en = v_fecha, aprobada_registrada_en = now(), aprobada_registro = auth.uid(),
         aprobacion_tipo = p_tipo, aprobacion_nota = nullif(btrim(coalesce(p_nota, '')), '')
   where id = p_id;
  -- El panel también llama al generador tras preparar el contrato. Ese segundo intento es de solo lectura.
  begin
    perform public.generar_pedido_cotizacion(p_id);
  exception when raise_exception then
    -- Conservar la aceptación y la tarea original si hace falta corregir el plazo u otro dato del pedido.
    raise notice 'Pedido pendiente: %', sqlerrm;
  end;
end $function$;
