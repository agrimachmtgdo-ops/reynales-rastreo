-- F05. Complementa el tablero de Atención. Cohorte por apertura, resultado al consultar.
-- Sin importes ni contactos. El equipo completo sólo para Gerencia y Administración.
create function public.wa_conversion_atencion(p_desde date, p_hasta date)
returns table (
  equipo boolean, responsable_id uuid, responsable text, consultas bigint,
  abiertas bigint, vencidas bigint, sin_respuesta bigint, utiles bigint,
  mediana_util double precision, en_negociacion bigint, convertidas bigint, conversion numeric
)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.wa_puede_configurar() is not true then
    raise exception 'Solo Gerencia y Administración.' using errcode='42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta<p_desde then
    raise exception 'Revise el período.';
  end if;
  return query
  with casos as (
    select s.responsable_id as resp, s.estado,
      s.estado in ('abierta','esperando_dato') as abierta,
      coalesce(s.vence_precio,s.vence_respuesta)<=now() as plazo_vencido,
      s.primera_respuesta_en is null as sin_responder,
      case when s.atencion_util_en is not null then
        public.minutos_laborales(s.abierta_en,s.atencion_util_en) end as minutos,
      exists (
        select 1 from public.erp_ventas v
        join public.pedidos d on d.id=v.pedido_id and d.cotizacion_id=v.cotizacion_id
        join public.cotizaciones q on q.id=d.cotizacion_id and q.cliente_id=d.cliente_id
        where v.cotizacion_id=s.cotizacion_id and v.estado in ('aprobada','cerrada')
      ) as convertida
    from public.wa_solicitudes s
    where s.abierta_en>=p_desde::timestamp at time zone 'America/La_Paz'
      and s.abierta_en<(p_hasta+1)::timestamp at time zone 'America/La_Paz'
      and s.estado<>'descartada'
  )
  select grouping(c.resp)=1, c.resp,
    case when grouping(c.resp)=1 then 'Equipo' else coalesce(max(u.nombre),'Sin responsable') end::text,
    count(*),count(*) filter(where c.abierta),
    count(*) filter(where c.abierta and c.plazo_vencido),
    count(*) filter(where c.abierta and c.sin_responder), count(c.minutos),
    percentile_cont(0.5) within group(order by c.minutos),
    count(*) filter(where c.estado in ('precio_enviado','pedido') and not c.convertida),
    count(*) filter(where c.convertida),
    round(100.0*count(*) filter(where c.convertida)/nullif(count(*),0),1)
  from casos c left join public.usuarios u on u.id=c.resp
  group by grouping sets ((),(c.resp))
  order by 1 desc,6 desc,4 desc,3,2;
end $$;
revoke all on function public.wa_conversion_atencion(date,date) from public,anon;
grant execute on function public.wa_conversion_atencion(date,date) to authenticated;
