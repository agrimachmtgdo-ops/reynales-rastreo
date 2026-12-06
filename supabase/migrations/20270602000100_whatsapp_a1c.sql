-- WhatsApp A1c: el análisis (texto, fotos, PDF y audios) solo lee conversaciones de clientes,
-- prospectos y contactos sin clasificar (así llega un cliente nuevo). Compañeros («interno»),
-- proveedores y «otro» ya no se analizan ni generan gasto. Solo cambia esta función.
create or replace function public.wa_analisis_candidatas()
returns table (conversacion_id uuid, desde_momento timestamptz, hasta_momento timestamptz, hasta_mensaje uuid, mensajes integer)
language sql stable security definer
set search_path = public as $$
  with cfg as (
    select greatest(now() - interval '24 hours',
                    coalesce((public.wa_analisis_config() ->> 'activado_en')::timestamptz - interval '12 hours', now() - interval '24 hours')) as desde
  ),
  conv as (
    select c.id,
           greatest((select c2.desde from cfg c2),
                    coalesce((select max(a.hasta_momento) from public.wa_analisis a
                               where a.conversacion_id = c.id and (a.estado <> 'error' or a.intentos >= 3)), '-infinity')) as analizado
      from public.wa_conversaciones c
     where (c.tipo_contacto is null or c.tipo_contacto in ('cliente', 'prospecto'))
       and c.ultimo_entrante_en > (select desde from cfg)
       and c.ultimo_entrante_en <= now() - interval '20 seconds'
  )
  select v.id, r.desde_momento, r.hasta_momento, r.hasta_mensaje, r.mensajes
    from conv v
    cross join lateral (
      select min(m.momento) as desde_momento, max(m.momento) as hasta_momento, count(*)::int as mensajes,
             (array_agg(m.id order by m.momento desc))[1] as hasta_mensaje,
             count(*) filter (where m.media_estado in ('pendiente', 'descargando')
                                 or (m.media_estado = 'fallido' and m.media_intentos < 5)) as media_pendiente
        from public.wa_mensajes m
       where m.conversacion_id = v.id and m.direccion = 'entrante' and m.borrado_en is null and m.momento > v.analizado
    ) r
   where r.mensajes > 0
     and (r.media_pendiente = 0 or r.hasta_momento < now() - interval '10 minutes')
$$;

revoke all on function public.wa_analisis_candidatas() from public, anon, authenticated;
