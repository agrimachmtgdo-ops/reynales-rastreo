-- Reversión de 20270706000100_reportes_r2a: vuelve las 3 funciones a su versión anterior (R1 y tipo de cambio
-- diario) y quita las funciones y el disparador nuevos. Las horas estimadas ya guardadas en
-- asignaciones.eta_desde / eta_hasta se conservan (columnas que existían antes).
set search_path = public, extensions;

drop trigger if exists asignaciones_eta_al_salir on public.asignaciones;

CREATE OR REPLACE FUNCTION public.reporte_entregas(p_desde date, p_hasta date, p_cliente uuid DEFAULT NULL::uuid, p_pais text DEFAULT NULL::text, p_transportista uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  resultado jsonb;
  -- Un hueco de más de 15 minutos entre posiciones cuenta como «sin señal».
  v_hueco constant interval := interval '15 minutes';
  -- R1 (QA-R1): el comercial solo ve sus clientes, como en reporte_cumplimiento.
  v_propios boolean := public.solo_clientes_propios();
begin
  if not public.es_personal() then
    raise exception 'Solo el personal de la fábrica ve los reportes.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with
  -- Último tramo de cada misión (1 si no hay transbordo).
  ultimo as (
    select m.id as mision_id, greatest(1, coalesce(max(t.numero), 1)) as tramo
      from public.misiones m left join public.tramos t on t.mision_id = m.id
     where m.etapa = 'entregado'
     group by m.id
  ),
  -- Cambios de etapa de cada camión (primera vez que llegó a cada etapa).
  hitos as (
    select a.mision_id, a.id as asignacion_id, a.tramo, e.etapa_nueva as etapa, min(e.ocurrido_en) as hora
      from public.asignaciones a
      join ultimo u on u.mision_id = a.mision_id
      join public.eventos e on e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva is not null
     where a.etapa <> 'cancelado'
     group by a.mision_id, a.id, a.tramo, e.etapa_nueva
  ),
  por_mision as (
    select u.mision_id, u.tramo as ultimo_tramo,
      -- Salida de fábrica: primer avance del tramo 1.
      min(h.hora) filter (where h.tramo = 1 and h.etapa <> 'programado') as salida,
      -- Llegada al transbordo (R1, QA-R5): la llegada real del último camión del tramo 1
      -- (asignaciones.llegada_transbordo, M3a); si no se registró, su paso a «entregado».
      case when u.tramo > 1 then (
        select max(coalesce(a1.llegada_transbordo,
                            (select min(h1.hora) from hitos h1 where h1.asignacion_id = a1.id and h1.etapa = 'entregado')))
          from public.asignaciones a1
         where a1.mision_id = u.mision_id and a1.tramo = 1 and a1.etapa <> 'cancelado') end as llegada_transbordo,
      -- Salida del transbordo: primer camión del último tramo en ruta.
      min(h.hora) filter (where h.tramo = u.tramo and u.tramo > 1
                            and h.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')) as salida_transbordo,
      -- Entrega: el último camión del último tramo.
      max(h.hora) filter (where h.tramo = u.tramo and h.etapa = 'entregado') as entrega,
      min(h.hora) filter (where h.etapa = 'en_frontera') as llega_frontera,
      min(h.hora) filter (where h.etapa = 'cruzo_frontera') as cruza_frontera
      from ultimo u left join hitos h on h.mision_id = u.mision_id
     group by u.mision_id, u.tramo
  ),
  elegidas as (
    select pm.*, m.codigo, m.cliente_id, c.razon_social as cliente, d.nombre as destino, d.pais,
           m.factura, m.entrega_comprometida
      from por_mision pm
      join public.misiones m on m.id = pm.mision_id
      join public.clientes c on c.id = m.cliente_id
      join public.ubicaciones d on d.id = m.destino_id
     where pm.entrega is not null
       and (pm.entrega at time zone 'America/La_Paz')::date between p_desde and p_hasta
       and (p_cliente is null or m.cliente_id = p_cliente)
       and (not v_propios or c.comercial_id is null or c.comercial_id = auth.uid())
       and (p_pais is null or d.pais = p_pais)
       and (p_transportista is null or exists (
             select 1 from public.asignaciones a where a.mision_id = m.id and a.transportista_id = p_transportista
                and a.etapa <> 'cancelado'))
  ),
  -- Por camión: horario del viaje, señal GPS y quién marcó las etapas.
  camiones as (
    select a.id, a.mision_id, a.tramo, a.transportista_id, t.razon_social as transportista, v.placa, co.nombre as chofer,
           coalesce(a.toneladas_cargadas, a.toneladas_declaradas) as toneladas,
           (select min(h.hora) from hitos h where h.asignacion_id = a.id and h.etapa <> 'programado') as inicio,
           -- Fin del viaje del camión: en un tramo intermedio, su llegada real al transbordo (R1, QA-R5).
           coalesce(a.llegada_transbordo, (select min(h.hora) from hitos h where h.asignacion_id = a.id and h.etapa = 'entregado')) as fin,
           (select count(*) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.origen = 'chofer') as etapas_chofer,
           (select count(*) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.origen in ('geocerca', 'sistema')) as etapas_sistema,
           (select count(*) from public.eventos e where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.origen = 'despacho') as etapas_despacho
      from public.asignaciones a
      join elegidas el on el.mision_id = a.mision_id
      join public.transportistas t on t.id = a.transportista_id
      join public.vehiculos v on v.id = a.vehiculo_id
      join public.conductores co on co.id = a.conductor_id
     where a.etapa <> 'cancelado'
  ),
  senal as (
    select c.id,
      extract(epoch from (c.fin - c.inicio)) / 60 as minutos_viaje,
      coalesce((
        select sum(extract(epoch from g.hueco) / 60)
          from (
            select lead(t) over (order by t) - t as hueco
              from (select c.inicio as t
                    union all
                    select p.capturado_en from public.posiciones p
                     where p.asignacion_id = c.id and not p.simulada and p.capturado_en > c.inicio and p.capturado_en < c.fin
                    union all
                    select c.fin) puntos
          ) g
         where g.hueco > v_hueco
      ), 0) as minutos_sin_senal
      from camiones c
     where c.inicio is not null and c.fin is not null and c.fin > c.inicio
  ),
  incid as (
    select a.mision_id, count(*) as total,
           jsonb_agg(distinct coalesce(e.detalle ->> 'motivo', e.tipo::text)) as motivos
      from public.eventos e join public.asignaciones a on a.id = e.asignacion_id
      join elegidas el on el.mision_id = a.mision_id
     where e.tipo in ('incidencia', 'emergencia')
     group by a.mision_id
  ),
  docs as (
    select d.mision_id, array_agg(distinct d.tipo::text) as tipos
      from public.documentos d join elegidas el on el.mision_id = d.mision_id
     where d.reemplazado_por is null
     group by d.mision_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', el.mision_id, 'codigo', el.codigo, 'cliente_id', el.cliente_id, 'cliente', el.cliente,
      'destino', el.destino, 'pais', el.pais, 'factura', el.factura,
      'salida', el.salida, 'entrega', el.entrega, 'entrega_comprometida', el.entrega_comprometida,
      'transbordo', el.ultimo_tramo > 1,
      'llegada_transbordo', el.llegada_transbordo, 'salida_transbordo', el.salida_transbordo,
      'llega_frontera', el.llega_frontera, 'cruza_frontera', el.cruza_frontera,
      'toneladas', (select sum(c.toneladas) from camiones c where c.mision_id = el.mision_id and c.tramo = 1),
      'docs_completos', coalesce('factura' = any(dc.tipos), false)
                        and (el.pais = 'BO' or coalesce('dex' = any(dc.tipos), false)),
      'incidencias', coalesce(i.total, 0), 'motivos', coalesce(i.motivos, '[]'::jsonb),
      'camiones', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', c.id, 'tramo', c.tramo, 'transportista_id', c.transportista_id, 'transportista', c.transportista,
          'placa', c.placa, 'chofer', c.chofer, 'toneladas', c.toneladas, 'inicio', c.inicio, 'fin', c.fin,
          'minutos_viaje', round(s.minutos_viaje::numeric, 1), 'minutos_sin_senal', round(s.minutos_sin_senal::numeric, 1),
          'etapas_chofer', c.etapas_chofer, 'etapas_sistema', c.etapas_sistema, 'etapas_despacho', c.etapas_despacho
        ) order by c.tramo, c.placa), '[]'::jsonb)
        from camiones c left join senal s on s.id = c.id where c.mision_id = el.mision_id)
    ) order by el.entrega), '[]'::jsonb)
    into resultado
    from elegidas el
    left join incid i on i.mision_id = el.mision_id
    left join docs dc on dc.mision_id = el.mision_id;
  return resultado;
end $function$;


CREATE OR REPLACE FUNCTION public.reporte_cumplimiento(p_desde date, p_hasta date, p_cliente uuid DEFAULT NULL::uuid, p_incoterm text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  aj jsonb := public.ajustes_cumplimiento();
  v_tol_dias int := (aj ->> 'tolerancia_dias')::int;
  v_tol_pct numeric := (aj ->> 'tolerancia_pct')::numeric;
  v_tol_min int := coalesce((aj ->> 'tolerancia_min')::int, 60);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_propios boolean := public.solo_clientes_propios();
  resultado jsonb;
begin
  if not public.es_personal() then
    raise exception 'Solo el personal de la fábrica ve el cumplimiento.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with
  env as (
    select e.id, e.pedido_id, e.numero, e.toneladas, e.entrega_comprometida, e.estado, e.embarque_fecha,
           p.codigo as pedido_codigo, p.tolerancia_pct as tol_pedido, p.cliente_id, c.razon_social as cliente, p.incoterm, p.hito,
           d.nombre as destino, public.mision_de_envio(e.id) as mision_id,
           c.ventana_desde, c.ventana_hasta, public.zona_de_pais(d.pais) as zona
      from public.programa_envios e
      join public.pedidos p on p.id = e.pedido_id
      join public.clientes c on c.id = p.cliente_id
      left join public.ubicaciones d on d.id = p.destino_id
     where e.estado in ('pendiente', 'en_curso', 'cumplido', 'cancelado')
       and e.entrega_comprometida between p_desde and p_hasta
       and (p_cliente is null or p.cliente_id = p_cliente)
       and (p_incoterm is null or p.incoterm = p_incoterm)
       and (not v_propios or c.comercial_id is null or c.comercial_id = auth.uid())
  ),
  -- Toneladas comprometidas: las del último cambio pedido por el cliente; si no hubo,
  -- las que tenía el envío antes del primer cambio; si no hubo cambios, las actuales.
  comp as (
    select en.id,
      coalesce(
        (select cc.toneladas_nueva from public.cambios_compromiso cc
          where cc.envio_id = en.id and cc.tipo = 'reprogramado' and cc.mueve_compromiso and cc.toneladas_nueva is not null
          order by cc.creado_en desc limit 1),
        (select cc.toneladas_anterior from public.cambios_compromiso cc
          where cc.envio_id = en.id and cc.tipo in ('reprogramado', 'cancelado') and cc.toneladas_anterior is not null
          order by cc.creado_en limit 1),
        en.toneladas) as toneladas_comp,
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and cc.tipo = 'cancelado' order by cc.creado_en desc limit 1) as causa_cancelacion,
      -- Causa propia más reciente (la que explica una falla).
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and not cc.mueve_compromiso order by cc.creado_en desc limit 1) as causa_propia
      from env en
  ),
  -- Camiones vivos de la misión, con su salida de fábrica (primera vez en ruta) y su primera entrega.
  cam as (
    select a.mision_id, a.id, a.tramo, a.toneladas_cargadas, (select pe.kg_recibidos from public.pruebas_entrega pe where pe.asignacion_id = a.id) as kg_recibidos,
      (select min(ev.ocurrido_en) from public.eventos ev
        where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa'
          and ev.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')) as salida,
      (select min(ev.ocurrido_en) from public.eventos ev
        where ev.asignacion_id = a.id and ev.tipo = 'cambio_etapa' and ev.etapa_nueva = 'entregado') as entrega,
      a.etapa, a.llegada_destino
      from public.asignaciones a
      join env en on en.mision_id = a.mision_id
     where a.etapa <> 'cancelado'
  ),
  mis as (
    select m.id, m.codigo, m.etapa, m.actualizado_en,
           greatest(1, coalesce((select max(t.numero) from public.tramos t where t.mision_id = m.id), 1)) as ultimo_tramo
      from public.misiones m join env en on en.mision_id = m.id
  ),
  real as (
    select en.id,
      -- Hito «carga»: salida del último camión del primer tramo (cuando ya salieron todos).
      case when count(*) filter (where ca.tramo = 1) > 0
                and count(*) filter (where ca.tramo = 1 and ca.salida is null) = 0
           then (max(ca.salida) filter (where ca.tramo = 1) at time zone 'America/La_Paz')::date end as fecha_carga,
      -- Hito «entrega»: entrega del último camión del último tramo (misión entregada).
      case when mi.etapa = 'entregado'
           then (coalesce(max(ca.entrega) filter (where ca.tramo = mi.ultimo_tramo), mi.actualizado_en)
                 at time zone 'America/La_Paz')::date end as fecha_entrega,
      sum(ca.toneladas_cargadas) filter (where ca.tramo = 1) as toneladas_real, case when count(*) filter (where ca.tramo = mi.ultimo_tramo) > 0 and count(*) filter (where ca.tramo = mi.ultimo_tramo and ca.kg_recibidos is null) = 0 then round(sum(ca.kg_recibidos) filter (where ca.tramo = mi.ultimo_tramo) / 1000.0, 2) end as toneladas_recibidas,
      -- OTIF por hora: llegada al destino del último camión del último tramo, o su entrega si fue
      -- antes (R1, QA-R13: una llegada registrada después de la entrega no cuenta).
      case when mi.etapa = 'entregado'
           then max(least(ca.llegada_destino, ca.entrega)) filter (where ca.tramo = mi.ultimo_tramo) end as llegada_hora,
      count(*) filter (where ca.tramo = 1) as camiones,
      count(*) filter (where ca.tramo = 1 and ca.toneladas_cargadas is null) as sin_peso
      from env en
      join mis mi on mi.id = en.mision_id
      left join cam ca on ca.mision_id = en.mision_id
     group by en.id, mi.etapa, mi.actualizado_en, mi.ultimo_tramo
  ),
  medidos as (
    select en.*, co.toneladas_comp, co.causa_cancelacion, co.causa_propia, mi.codigo as mision_codigo,
           case when en.hito = 'carga' then r.fecha_carga else r.fecha_entrega end as fecha_real,
           case when en.hito = 'entrega' and r.toneladas_recibidas is not null then r.toneladas_recibidas else r.toneladas_real end as toneladas_real, (en.hito = 'entrega' and r.toneladas_recibidas is not null) as recibido_confirmado, coalesce(r.camiones, 0) as camiones, coalesce(r.sin_peso, 0) as sin_peso,
           r.llegada_hora,
           (en.hito = 'entrega' and en.ventana_hasta is not null) as por_hora,
           case when en.hito = 'entrega' and en.ventana_hasta is not null
                then (en.entrega_comprometida + en.ventana_hasta) at time zone en.zona end as limite
      from env en
      join comp co on co.id = en.id
      left join real r on r.id = en.id
      left join mis mi on mi.id = en.mision_id
  ),
  clasificados as (
    select me.*,
      case
        when me.estado = 'cancelado' and me.causa_cancelacion = 'cliente' then null
        when me.estado = 'cancelado' then 'cancelado'
        -- R1 (QA-R4): el envío se mide cuando está cumplido (todos sus camiones), no cuando
        -- se entrega su primera misión; uno en curso pasa a «vencido» si se vence.
        when me.fecha_real is not null and me.estado = 'cumplido' then 'medido'
        when me.entrega_comprometida + v_tol_dias < v_hoy then 'vencido'
        else null
      end as medicion
      from medidos me
  ),
  resultados as (
    select cl.*,
      case cl.medicion
        when 'medido' then
          case when cl.por_hora and cl.llegada_hora is not null
               then cl.llegada_hora <= cl.limite + make_interval(mins => v_tol_min)
               else cl.fecha_real <= cl.entrega_comprometida + v_tol_dias end
        else false end as a_tiempo,
      case
        when cl.medicion = 'cancelado' then false
        when cl.medicion = 'medido' and cl.camiones > 0 and cl.sin_peso = 0 and cl.toneladas_comp > 0
          then abs(cl.toneladas_real - cl.toneladas_comp) <= cl.toneladas_comp * coalesce(cl.tol_pedido, v_tol_pct) / 100
        else null end as completo,
      case when cl.medicion = 'cancelado' then null
           else greatest(0, coalesce(cl.fecha_real, v_hoy) - cl.entrega_comprometida) end as dias_atraso,
      case when cl.medicion = 'medido' and cl.por_hora and cl.llegada_hora is not null
           then greatest(0, ceil(extract(epoch from cl.llegada_hora - cl.limite) / 60))::int end as minutos_atraso
      from clasificados cl
     where cl.medicion is not null
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'envio_id', r.id, 'pedido_id', r.pedido_id, 'pedido_codigo', r.pedido_codigo, 'numero', r.numero,
      'cliente_id', r.cliente_id, 'cliente', r.cliente, 'incoterm', r.incoterm, 'destino', r.destino, 'hito', r.hito,
      'comprometida', r.entrega_comprometida, 'fecha_real', r.fecha_real, 'embarque', r.embarque_fecha,
      'medicion', r.medicion, 'a_tiempo', r.a_tiempo, 'completo', r.completo,
      'otif', case when r.a_tiempo is false or r.completo is false then false
                   when r.a_tiempo and r.completo then true end,
      'dias_atraso', r.dias_atraso,
      'toneladas_comprometidas', r.toneladas_comp, 'toneladas_reales', r.toneladas_real, 'recibido_confirmado', r.recibido_confirmado,
      'causa', case when r.medicion = 'cancelado' then r.causa_cancelacion else r.causa_propia end,
      'mision_id', r.mision_id, 'mision_codigo', r.mision_codigo,
      'por_hora', r.por_hora,
      'ventana', case when r.por_hora then to_char(r.ventana_desde, 'HH24:MI') || '–' || to_char(r.ventana_hasta, 'HH24:MI') end,
      'llegada', case when r.por_hora then r.llegada_hora end,
      'limite', r.limite,
      'minutos_atraso', r.minutos_atraso
    ) order by r.entrega_comprometida, r.pedido_codigo, r.numero), '[]'::jsonb)
    into resultado
    from resultados r;

  return jsonb_build_object('ajustes', aj, 'hoy', v_hoy, 'solo_propios', v_propios, 'envios', resultado);
end $function$;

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
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'asignacion_id', k.asignacion_id, 'mision_id', m.id, 'mision_codigo', m.codigo, 'tramo', k.tramo, 'ultimo_tramo', m.ultimo,
      'cliente_id', m.cliente_id, 'cliente', m.cliente, 'origen', m.origen, 'destino', m.destino, 'pais', m.pais,
      'entrega', m.entrega, 'transportista_id', k.transportista_id, 'transportista', t.razon_social, 'placa', v.placa,
      'toneladas', k.toneladas,
      'tarifa', k.tarifa, 'tarifa_tipo', k.tarifa_tipo, 'moneda', k.moneda, 'origen_tarifa', k.origen_tarifa,
      'costo_tarifa_bs', k.costo_tarifa_bs, 'costo_tarifa_usd', k.costo_tarifa_usd,
      'ajuste', k.ajuste, 'ajuste_moneda', k.ajuste_moneda, 'ajuste_motivo', k.ajuste_motivo,
      'ajuste_bs', k.ajuste_bs, 'ajuste_usd', k.ajuste_usd,
      'costo_bs', k.costo_bs, 'costo_usd', k.costo_usd,
      'tipo_cambio', k.tipo_cambio, 'fecha_cambio', k.fecha_cambio,
      'sin_tarifa', k.costo_tarifa_bs is null
    ) order by m.entrega, m.codigo, k.tramo, v.placa), '[]'::jsonb)
    into resultado
    from public.costos_camiones(v_tc) k
    join enrango m on m.id = k.mision_id
    join public.transportistas t on t.id = k.transportista_id
    left join public.asignaciones a on a.id = k.asignacion_id
    left join public.vehiculos v on v.id = a.vehiculo_id;

  return jsonb_build_object('tipo_cambio', v_tc, 'camiones', resultado);
end $$;

drop function if exists public.trg_eta_al_salir();
drop function if exists public.eta_al_salir(uuid, timestamptz);
drop function if exists public.frontera_camion(uuid);
drop function if exists public.salida_camion(uuid);
comment on column public.asignaciones.eta_desde is null;
comment on column public.asignaciones.eta_hasta is null;
