-- Revierte 20270320000100_cotizacion_lineas. Se niega si alguna cotización tiene más de un producto.
do $$
begin
  if exists (select 1 from public.cotizacion_lineas group by cotizacion_id having count(*) > 1) then
    raise exception 'Hay cotizaciones con varios productos: no se puede revertir sin perder datos.';
  end if;
end $$;
drop function public.guardar_cotizacion(uuid, jsonb, jsonb, jsonb);
drop function public.total_cotizacion(uuid);
drop function public.espejar_lineas_cotizacion(uuid);


create or replace function public.precio_neto_cotizacion(p_id uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(c.precio_base
               - coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'monto_t'), 0)
               - c.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'pct'), 0) / 100, 2)
    from public.cotizaciones c where c.id = p_id and public.puede_ver_precio(c.cliente_id)
$$;

drop function public.precio_neto_linea(uuid);

create function public.guardar_cotizacion(p_id uuid, p_datos jsonb, p_descuentos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_actual public.cotizaciones;
  v_cliente uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_terminos text := nullif(p_datos ->> 'terminos_pago', '');
  v_anticipo numeric := nullif(p_datos ->> 'anticipo_pct', '')::numeric;
  v_saldo integer := nullif(p_datos ->> 'saldo_dias', '')::integer;
  v_recargo jsonb := public.config_comercial('recargo_recojo');
  d jsonb;
  n integer := 0;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then raise exception 'Elija el cliente.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente cotizan a este cliente.';
  end if;
  if not exists (select 1 from public.productos where id = nullif(p_datos ->> 'producto_id', '')::uuid) then raise exception 'Elija el producto.'; end if;
  if coalesce(nullif(p_datos ->> 'toneladas', '')::numeric, 0) <= 0 then raise exception 'Anote las toneladas.'; end if;
  if not exists (select 1 from public.ubicaciones where id = nullif(p_datos ->> 'lugar_id', '')::uuid) then raise exception 'Elija el lugar de entrega.'; end if;
  if nullif(p_datos ->> 'despacho_hasta', '') is null then raise exception 'Anote hasta qué fecha se despacha.'; end if;
  if coalesce(nullif(p_datos ->> 'precio_base', '')::numeric, 0) <= 0 then raise exception 'Anote el precio base por tonelada.'; end if;
  if v_terminos is null then raise exception 'Elija los términos de pago.'; end if;
  if nullif(p_datos ->> 'medio_pago', '') is null then raise exception 'Elija el medio de pago.'; end if;
  if v_terminos = 'anticipado' then v_anticipo := 100; v_saldo := null;
  elsif v_terminos = 'anticipo_y_saldo' then
    if v_anticipo is null or v_anticipo <= 0 or v_anticipo >= 100 then raise exception 'Con anticipo y saldo, el anticipo va entre 1 %% y 99 %%.'; end if;
    if v_saldo is null then raise exception 'Anote en cuántos días se paga el saldo (0 = antes de cada embarque).'; end if;
  elsif v_terminos = 'credito' then
    v_anticipo := null;
    if v_saldo is null or v_saldo <= 0 then raise exception 'Con crédito, anote el plazo en días.'; end if;
  else v_anticipo := null; v_saldo := null;
  end if;
  if jsonb_typeof(coalesce(p_descuentos, '[]'::jsonb)) <> 'array' then raise exception 'Los descuentos no son válidos.'; end if;

  if v_id is not null then
    select * into v_actual from public.cotizaciones where id = v_id for update;
    if v_actual.id is null then raise exception 'La cotización no existe.'; end if;
    if v_actual.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
    if v_actual.numero is not null and v_actual.cliente_id <> v_cliente then
      raise exception 'Una nueva versión mantiene el cliente de la cotización original.';
    end if;
  end if;

  if v_id is null then
    insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago,
                                     comercial_id)
    values (v_cliente, (p_datos ->> 'producto_id')::uuid, (p_datos ->> 'toneladas')::numeric, upper(p_datos ->> 'incoterm'),
            (p_datos ->> 'lugar_id')::uuid, (p_datos ->> 'despacho_hasta')::date, (p_datos ->> 'precio_base')::numeric, v_terminos,
            p_datos ->> 'medio_pago',
            coalesce((select comercial_id from public.clientes where id = v_cliente), case when public.es_comercial() then auth.uid() end))
    returning id into v_id;
  end if;

  update public.cotizaciones set
    cliente_id = v_cliente,
    contacto = nullif(btrim(coalesce(p_datos ->> 'contacto', '')), ''),
    producto_id = (p_datos ->> 'producto_id')::uuid,
    presentacion = coalesce(nullif(btrim(coalesce(p_datos ->> 'presentacion', '')), ''), (select presentacion from public.productos where id = (p_datos ->> 'producto_id')::uuid)),
    toneladas = (p_datos ->> 'toneladas')::numeric,
    tolerancia_pct = nullif(p_datos ->> 'tolerancia_pct', '')::numeric,
    incoterm = upper(p_datos ->> 'incoterm'),
    lugar_id = (p_datos ->> 'lugar_id')::uuid,
    despacho_desde = nullif(p_datos ->> 'despacho_desde', '')::date,
    despacho_hasta = (p_datos ->> 'despacho_hasta')::date,
    precio_base = (p_datos ->> 'precio_base')::numeric,
    moneda = coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'),
    terminos_pago = v_terminos,
    anticipo_pct = v_anticipo,
    saldo_dias = v_saldo,
    medio_pago = p_datos ->> 'medio_pago',
    seguro = coalesce(nullif(p_datos ->> 'seguro', ''), 'comprador'),
    recargo_pct_semana = coalesce(nullif(p_datos ->> 'recargo_pct_semana', '')::numeric, (v_recargo ->> 'pct_semana')::numeric),
    recargo_tope_pct = coalesce(nullif(p_datos ->> 'recargo_tope_pct', '')::numeric, (v_recargo ->> 'tope_pct')::numeric),
    validez_dias = coalesce(nullif(p_datos ->> 'validez_dias', '')::integer, (public.config_comercial('cotizacion_validez_dias_habiles') #>> '{}')::integer, 2),
    proximo_seguimiento = nullif(p_datos ->> 'proximo_seguimiento', '')::timestamptz,
    nota_interna = nullif(btrim(coalesce(p_datos ->> 'nota_interna', '')), '')
  where id = v_id;

  delete from public.cotizacion_descuentos where cotizacion_id = v_id;
  for d in select * from jsonb_array_elements(coalesce(p_descuentos, '[]'::jsonb)) loop
    n := n + 1;
    if length(btrim(coalesce(d ->> 'concepto', ''))) < 2 then raise exception 'Descuento %: escriba el concepto.', n; end if;
    if coalesce(nullif(d ->> 'valor', '')::numeric, 0) <= 0 then raise exception 'Descuento %: anote el valor.', n; end if;
    insert into public.cotizacion_descuentos (cotizacion_id, orden, concepto, tipo, valor)
    values (v_id, n, btrim(d ->> 'concepto'), coalesce(nullif(d ->> 'tipo', ''), 'monto_t'), (d ->> 'valor')::numeric);
  end loop;
  if public.precio_neto_cotizacion(v_id) <= 0 then raise exception 'Los descuentos dejan el precio en cero o menos.'; end if;
  return v_id;
end $$;

create or replace function public.nueva_version_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_id uuid;
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.numero is null or c.estado not in ('enviada', 'perdida') then
    raise exception 'Solo una cotización emitida (enviada, vencida o perdida) tiene nueva versión.';
  end if;
  if exists (select 1 from public.cotizaciones where anterior_id = p_id) then raise exception 'Esta versión ya tiene una versión siguiente.'; end if;
  insert into public.cotizaciones (anio, numero, version, anterior_id, cliente_id, contacto, comercial_id, producto_id, presentacion, toneladas,
                                   tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base, moneda, terminos_pago,
                                   anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
                                   proximo_seguimiento, nota_interna)
  select anio, numero, (select max(version) + 1 from public.cotizaciones where anio = c.anio and numero = c.numero), id, cliente_id, contacto,
         comercial_id, producto_id, presentacion, toneladas, tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base,
         moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
         proximo_seguimiento, nota_interna
    from public.cotizaciones where id = p_id
  returning id into v_id;
  insert into public.cotizacion_descuentos (cotizacion_id, orden, concepto, tipo, valor)
  select v_id, orden, concepto, tipo, valor from public.cotizacion_descuentos where cotizacion_id = p_id;
  return v_id;
end $$;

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
  if c.despacho_desde is not null and c.despacho_desde < v_hoy then
    raise exception 'El despacho empieza el %, antes de la emisión (%). Cambie «Despacho desde» al % o después.',
      to_char(c.despacho_desde, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
  if c.despacho_hasta < v_hoy then
    raise exception 'El despacho termina el %, antes de la emisión (%). Corrija las fechas de despacho.',
      to_char(c.despacho_hasta, 'DD/MM/YYYY'), to_char(v_hoy, 'DD/MM/YYYY');
  end if;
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
    -- La oferta no vale más allá del último día de despacho.
    vence_el = least(public.sumar_dias_habiles(v_hoy, c.validez_dias), c.despacho_hasta),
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

create or replace function public.emitir_cotizacion(p_id uuid, p_motivo text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_piso numeric;
  v_neto numeric;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  select precio_piso into v_piso from public.precio_vigente(c.producto_id, c.incoterm, (now() at time zone 'America/La_Paz')::date);
  v_neto := public.precio_neto_cotizacion(p_id);
  update public.cotizaciones set precio_piso = v_piso where id = p_id;
  if c.moneda = 'USD' and v_piso is not null and v_neto < v_piso then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
      return 'pendiente_aprobacion';
    end if;
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: el precio neto (USD %) queda USD % bajo el piso (USD %). Anote el motivo para emitir bajo el piso.',
        to_char(v_neto, 'FM999G990D00'), to_char(v_piso - v_neto, 'FM999G990D00'), to_char(v_piso, 'FM999G990D00');
    end if;
    if length(v_motivo) > 300 then raise exception 'El motivo admite hasta 300 caracteres.'; end if;
    perform public.fijar_emision_cotizacion(p_id);
    update public.cotizaciones set autorizada_en = now(), autorizada_por = auth.uid(), autorizacion_origen = 'emision',
           nota_autorizacion = v_motivo
     where id = p_id;
    return 'enviada';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

create or replace function public.generar_pedido_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_producto text;
  v_req jsonb;
  v_pend jsonb;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  if c.pedido_id is not null then raise exception 'Esta cotización ya generó su pedido.'; end if;
  v_req := public.cotizacion_requisitos_pedido(p_id);
  v_pend := coalesce(v_req -> 'pendientes', '[]'::jsonb);
  if v_req ->> 'modo' = 'bloqueo' and jsonb_array_length(v_pend) > 0 then
    raise exception 'Falta %: suba % en Documentos antes de generar el pedido.',
      case when v_pend ? 'contrato' and v_pend ? 'anticipo' then 'el contrato firmado y el comprobante del anticipo'
           when v_pend ? 'contrato' then 'el contrato firmado' else 'el comprobante del anticipo' end,
      case when jsonb_array_length(v_pend) > 1 then 'ambos' else 'el documento' end;
  end if;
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
  insert into public.cotizacion_eventos (cotizacion_id, pedido_id, tipo, con_pendientes, detalle)
  values (p_id, v_pedido, 'pedido_generado', jsonb_array_length(v_pend) > 0,
          jsonb_build_object('pendientes', v_pend, 'modo', v_req ->> 'modo'));
  return v_pedido;
end $$;

drop index if exists public.cotizacion_descuentos_linea;
alter table public.cotizacion_descuentos drop column linea_id;
drop table public.cotizacion_lineas;
revoke execute on function public.guardar_cotizacion(uuid, jsonb, jsonb) from public, anon;
grant execute on function public.guardar_cotizacion(uuid, jsonb, jsonb) to authenticated;
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;
