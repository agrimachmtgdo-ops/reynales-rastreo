-- Revierte 20270729000100_piso_bolivianos: vuelven las definiciones anteriores de emitir_cotizacion
-- (piso solo en USD) y fijar_emision_cotizacion (tipo de cambio solo en USD). No borra ni cambia datos:
-- las cotizaciones en Bs ya emitidas conservan el tipo de cambio que quedó congelado.

CREATE OR REPLACE FUNCTION public.emitir_cotizacion(p_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cotizaciones;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_bajo text := '';
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  update public.cotizacion_lineas l
     set precio_piso = (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id, v_hoy))
   where l.cotizacion_id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  if c.moneda = 'USD' then
    for r in select p.nombre, public.precio_neto_linea(l.id) as neto, l.precio_piso as piso
               from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id
              where l.cotizacion_id = p_id and l.precio_piso is not null and public.precio_neto_linea(l.id) < l.precio_piso
              order by l.orden loop
      v_bajo := v_bajo || case when v_bajo = '' then '' else '; ' end
                || r.nombre || ' USD ' || to_char(r.neto, 'FM999G990D00') || ' (piso USD ' || to_char(r.piso, 'FM999G990D00') || ')';
    end loop;
  end if;
  if v_bajo <> '' then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
      return 'pendiente_aprobacion';
    end if;
    if v_motivo is null or length(v_motivo) < 5 then
      raise exception 'BAJO_PISO: bajo el piso: %. Anote el motivo para emitir bajo el piso.', v_bajo;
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
end $function$
;

CREATE OR REPLACE FUNCTION public.fijar_emision_cotizacion(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  update public.cotizacion_lineas l
     set ficha_id = (select id from public.fichas_especificacion f where f.producto_id = l.producto_id and f.vigente)
   where l.cotizacion_id = p_id;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    -- La oferta no vale más allá del último día de despacho.
    vence_el = least(public.sumar_dias_habiles(v_hoy, c.validez_dias), c.despacho_hasta),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador')
  where id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $function$
;

