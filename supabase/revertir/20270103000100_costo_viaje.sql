-- Reversión de 20270103000100_costo_viaje.sql (Reportes R7a: costo de cada viaje).
-- Quita el costo directo por camión (se pierden los montos anotados), la consulta de viajes por
-- fecha y devuelve reporte_costos a su versión de R6. Las tarifas y ajustes no se tocan.
set search_path = public, extensions;

drop function if exists public.viajes_costos(date, date, uuid, text);
drop function if exists public.fijar_costo_viaje(uuid, numeric, text, text);

-- reporte_costos tal como quedó en 20270102000200_costo_flete.sql.
create or replace function public.reporte_costos(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_tc numeric := public.tipo_cambio_usd();
  resultado jsonb;
begin
  if not public.puede_ver_costos() then
    raise exception 'Solo administración, logística y gerencia ven los costos del flete.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with mis as (
    select m.id, m.codigo, m.cliente_id, c.razon_social as cliente, o.nombre as origen, d.nombre as destino, d.pais,
           public.ultimo_tramo(m.id) as ultimo,
           (select max(e.ocurrido_en) from public.eventos e join public.asignaciones x on x.id = e.asignacion_id
             where x.mision_id = m.id and x.etapa <> 'cancelado' and coalesce(x.tramo, 1) = public.ultimo_tramo(m.id)
               and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'entregado') as entrega
      from public.misiones m
      join public.clientes c on c.id = m.cliente_id
      join public.ubicaciones o on o.id = m.origen_id
      join public.ubicaciones d on d.id = m.destino_id
     where m.etapa = 'entregado'
  ),
  enrango as (
    select * from mis where entrega is not null and (entrega at time zone 'America/La_Paz')::date between p_desde and p_hasta
  ),
  cam as (
    select a.id, a.mision_id, coalesce(a.tramo, 1) as tramo, a.transportista_id, t.razon_social as transportista, v.placa,
           -- Peso de balanza; en el 2.º tramo, si no hay, las toneladas declaradas en el transbordo.
           coalesce(a.toneladas_cargadas, a.toneladas_declaradas) as toneladas_cargadas, s.id as solicitud_id, s.tarifa, s.tarifa_tipo, s.moneda,
           j.monto as costo_ajuste, j.moneda as costo_ajuste_moneda, j.motivo as costo_ajuste_motivo,
           case when s.tarifa is null or s.estado <> 'confirmado' then null
                when s.tarifa_tipo = 'viaje' then s.tarifa
                when coalesce(a.toneladas_cargadas, a.toneladas_declaradas) is null then null
                else s.tarifa * coalesce(a.toneladas_cargadas, a.toneladas_declaradas) end
             * case when s.moneda = 'USD' then v_tc else 1 end as costo_tarifa_bs,
           j.monto * case when j.moneda = 'USD' then v_tc else 1 end as ajuste_bs
      from public.asignaciones a
      join enrango m on m.id = a.mision_id
      join public.transportistas t on t.id = a.transportista_id
      left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.costos_ajuste j on j.asignacion_id = a.id
     where a.etapa <> 'cancelado'
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'asignacion_id', ca.id, 'mision_id', m.id, 'mision_codigo', m.codigo, 'tramo', ca.tramo, 'ultimo_tramo', m.ultimo,
      'cliente_id', m.cliente_id, 'cliente', m.cliente, 'origen', m.origen, 'destino', m.destino, 'pais', m.pais,
      'entrega', m.entrega, 'transportista_id', ca.transportista_id, 'transportista', ca.transportista, 'placa', ca.placa,
      'toneladas', ca.toneladas_cargadas,
      'tarifa', ca.tarifa, 'tarifa_tipo', ca.tarifa_tipo, 'moneda', ca.moneda,
      'costo_tarifa_bs', round(ca.costo_tarifa_bs, 2),
      'ajuste', ca.costo_ajuste, 'ajuste_moneda', ca.costo_ajuste_moneda, 'ajuste_motivo', ca.costo_ajuste_motivo,
      'ajuste_bs', round(ca.ajuste_bs, 2),
      'costo_bs', case when ca.costo_tarifa_bs is null and ca.ajuste_bs is null then null
                       else round(coalesce(ca.costo_tarifa_bs, 0) + coalesce(ca.ajuste_bs, 0), 2) end,
      'sin_tarifa', ca.costo_tarifa_bs is null
    ) order by m.entrega, m.codigo, ca.tramo, ca.placa), '[]'::jsonb)
    into resultado
    from cam ca join enrango m on m.id = ca.mision_id;

  return jsonb_build_object('tipo_cambio', v_tc, 'camiones', resultado);
end $$;

drop function if exists public.costos_camiones(numeric);
drop table if exists public.costos_viaje;
