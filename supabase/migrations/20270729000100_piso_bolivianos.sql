-- C1 · Precio piso también en bolivianos (revisión de pantallas 11-dic-2026, pedido de Ronald).
-- El piso (precios_referencia.precio_piso) se guarda en USD por tonelada. Hasta ahora la emisión solo revisaba
-- el piso si la cotización estaba en USD: una cotización en Bs nunca quedaba «bajo el piso».
-- Ahora:
--  * En Bs, el neto de cada producto se pasa a USD con el tipo de cambio de la cotización (el del día, que se
--    congela al emitir), redondeado a 2 decimales, y se compara con el piso. Bajo el piso sigue el mismo camino
--    que en USD: comercial → «Espera a gerencia»; administrador o gerencia → motivo obligatorio.
--  * Una cotización en Bs sin tipo de cambio cargado no se emite (mensaje claro).
--  * El tipo de cambio se congela al emitir también en Bs (antes quedaba vacío).
--  * El mensaje muestra neto y piso en la moneda de la cotización y entre paréntesis en USD.
-- No cambia datos existentes. Reversión: supabase/revertir/20270729000100_piso_bolivianos.sql

-- 1 · Emitir: piso también en Bs, comparado en USD con el tipo de cambio de la cotización.
create or replace function public.emitir_cotizacion(p_id uuid, p_motivo text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_tc numeric;
  v_bajo text := '';
  r record;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  -- El mismo tipo de cambio que fijar_emision_cotizacion congela en la cotización.
  v_tc := (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1);
  if c.moneda = 'BOB' and (v_tc is null or v_tc <= 0) then
    raise exception 'SIN_TC: La cotización está en bolivianos y no hay tipo de cambio cargado: sin él no se puede comparar con el piso (en USD). Pida al administrador que cargue el tipo de cambio del día en «Tipo de cambio» y vuelva a intentar.';
  end if;
  update public.cotizacion_lineas l
     set precio_piso = (select precio_piso from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id, v_hoy))
   where l.cotizacion_id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  for r in select p.nombre, x.neto, x.piso,
                  case when c.moneda = 'USD' then x.neto else round(x.neto / v_tc, 2) end as neto_usd
             from public.cotizacion_lineas l
             join public.productos p on p.id = l.producto_id
             cross join lateral (select public.precio_neto_linea(l.id) as neto, l.precio_piso as piso) x
            where l.cotizacion_id = p_id and x.piso is not null
              and case when c.moneda = 'USD' then x.neto else round(x.neto / v_tc, 2) end < x.piso
            order by l.orden loop
    v_bajo := v_bajo || case when v_bajo = '' then '' else '; ' end || r.nombre || ' '
              || case when c.moneda = 'USD'
                   then 'USD ' || to_char(r.neto, 'FM999G990D00') || ' (piso USD ' || to_char(r.piso, 'FM999G990D00') || ')'
                   else 'Bs ' || to_char(r.neto, 'FM999G990D00') || ' (USD ' || to_char(r.neto_usd, 'FM999G990D00') || '), piso Bs '
                        || to_char(round(r.piso * v_tc, 2), 'FM999G990D00') || ' (USD ' || to_char(r.piso, 'FM999G990D00') || ')'
                 end;
  end loop;
  if v_bajo <> '' then
    if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
      -- En Bs se guarda ya el tipo de cambio: con él la ficha y la lista muestran el detalle del piso a quien aprueba.
      update public.cotizaciones
         set estado = 'pendiente_aprobacion',
             tipo_cambio = case when c.moneda = 'BOB' then v_tc else tipo_cambio end
       where id = p_id;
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
end $$;

-- 2 · Al emitir se congela el tipo de cambio del día también en Bs.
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
  update public.cotizacion_lineas l
     set ficha_id = (select id from public.fichas_especificacion f where f.producto_id = l.producto_id and f.vigente)
   where l.cotizacion_id = p_id;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    -- La oferta no vale más allá del último día de despacho.
    vence_el = least(public.sumar_dias_habiles(v_hoy, c.validez_dias), c.despacho_hasta),
    -- C1 · El tipo de cambio del día se congela también en Bs (con él se compara contra el piso, que está en USD).
    tipo_cambio = (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1),
    exportador = public.config_comercial('exportador')
  where id = p_id;
  perform public.espejar_lineas_cotizacion(p_id);
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;


-- Permisos: «create or replace» conserva los de antes; se repiten por claridad.
revoke execute on function public.fijar_emision_cotizacion(uuid) from public, anon, authenticated;
revoke execute on function public.emitir_cotizacion(uuid, text) from public, anon;
grant execute on function public.emitir_cotizacion(uuid, text) to authenticated;
