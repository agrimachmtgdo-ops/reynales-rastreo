-- =============================================================================
-- App de choferes · Entrega A3: «Cómo llegar» y aviso de llegada a 2 km
-- (plan «Mejoras de la app de choferes» v2, aprobado por Ronald el 2026-11-29)
--
--  * resumen_viaje devuelve «llegar» (latitud, longitud y nombre del punto) y «llegada_m»
--    (2000 m). La app abre Google Maps en ese punto con «Cómo llegar al destino» o «Cómo
--    llegar al transbordo», y avisa «Está llegando…» al estar a 2 km.
--  * Transbordo: despacho puede elegir el punto del catálogo de Ubicaciones en el tramo
--    (tramos.ubicacion_id, opcional). Si solo hay texto, «Cómo llegar» busca ese texto en
--    Google Maps y no hay aviso a 2 km.
--
-- No borra ni cambia datos existentes. Reversión: supabase/revertir/20270109000100_como_llegar.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.tramos
  add column ubicacion_id uuid references public.ubicaciones (id) on delete set null;
comment on column public.tramos.ubicacion_id is 'Punto del transbordo en el catálogo de Ubicaciones (opcional): da «Cómo llegar» y el aviso de llegada a la app del chofer del tramo anterior.';

create or replace function public.resumen_viaje(p_asignacion uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'asignacion_id', a.id,
    'mision_codigo', m.codigo,
    'etapa', a.etapa,
    'tramo', a.tramo,
    'transbordo', sig.id is not null,
    'origen', case when a.tramo > 1 then coalesce(ti.lugar_inicio, 'Punto de transbordo') else o.nombre end,
    'destino', case when sig.id is not null
                    then 'Transbordo: ' || coalesce(sig.lugar_inicio, 'lugar indicado por despacho')
                    else d.nombre || coalesce(' (' || d.ciudad || ')', '') end,
    'destino_pais', case when sig.id is not null then 'BO' else d.pais end,
    'placa', v.placa,
    'conductor', c.nombre,
    'telefono_coordinador', m.telefono_coordinador,
    'requiere_consentimiento', not public.tiene_consentimiento(a.conductor_id),
    'politica', (select jsonb_build_object('version', p.version, 'texto', p.texto, 'resumen', to_jsonb(p.resumen))
                   from public.politica_vigente() p),
    -- A3: a dónde lleva «Cómo llegar» y dónde avisa «Está llegando» (2 km).
    'llegar', case
      when sig.id is null then jsonb_build_object(
        'lat', extensions.st_y(d.punto::extensions.geometry), 'lon', extensions.st_x(d.punto::extensions.geometry),
        'texto', d.nombre || coalesce(', ' || d.ciudad, ''))
      when ut.id is not null then jsonb_build_object(
        'lat', extensions.st_y(ut.punto::extensions.geometry), 'lon', extensions.st_x(ut.punto::extensions.geometry),
        'texto', ut.nombre || coalesce(', ' || ut.ciudad, ''))
      when sig.lugar_inicio is not null then jsonb_build_object('lat', null, 'lon', null, 'texto', sig.lugar_inicio || ', Bolivia')
    end,
    'llegada_m', 2000
  )
  from public.asignaciones a
  join public.misiones m on m.id = a.mision_id
  join public.ubicaciones o on o.id = m.origen_id
  join public.ubicaciones d on d.id = m.destino_id
  join public.vehiculos v on v.id = a.vehiculo_id
  join public.conductores c on c.id = a.conductor_id
  left join public.tramos ti on ti.mision_id = m.id and ti.numero = a.tramo
  left join public.tramos sig on sig.mision_id = m.id and sig.numero = a.tramo + 1
  left join public.ubicaciones ut on ut.id = sig.ubicacion_id and ut.punto is not null
  where a.id = p_asignacion
$$;
