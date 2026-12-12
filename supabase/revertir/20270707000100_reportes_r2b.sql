-- Reversión de 20270707000100_reportes_r2b (Reportes R2b).
-- Vuelve reporte_cumplimiento a la versión de R2a y quita tablas, columnas y funciones nuevas.
-- Ojo: se pierden las causas confirmadas, las validaciones de gerencia y los puntos de medición
-- fijados desde R2b (el hito carga/entrega del pedido queda como lo dejó el último cambio).

drop function if exists public.confirmar_causa_falla(uuid, text, uuid, text, text);
drop function if exists public.validar_exclusion(uuid, boolean, text);
drop function if exists public.reabrir_exclusion(uuid, text);
drop function if exists public.fijar_punto_medicion(uuid, text, text);
drop function if exists public.historial_causa_falla(uuid);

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
  -- R2a (QA-R3, decisión 4): toneladas comprometidas = las vigentes del envío. Si se redujeron por una
  -- causa propia (no la pidió el cliente) después del último cambio del cliente, esa reducción sigue
  -- comprometida, salvo la parte que absorbieron otros envíos del mismo pedido con la misma fecha
  -- comprometida o una anterior (envíos cuyo peso subió por un cambio registrado). Pasar toneladas a un
  -- envío con fecha posterior por una causa propia es falla del envío de origen.
  base as (
    select e.id, e.pedido_id, e.entrega_comprometida, e.estado, e.toneladas as vigente,
      coalesce(
        (select cc.toneladas_nueva from public.cambios_compromiso cc
          where cc.envio_id = e.id and cc.tipo = 'reprogramado' and cc.mueve_compromiso and cc.toneladas_nueva is not null
          order by cc.creado_en desc limit 1),
        (select cc.toneladas_anterior from public.cambios_compromiso cc
          where cc.envio_id = e.id and cc.tipo in ('reprogramado', 'cancelado') and cc.toneladas_anterior is not null
          order by cc.creado_en limit 1),
        e.toneladas) as base
      from public.programa_envios e
     where e.pedido_id in (select pedido_id from env)
  ),
  comp as (
    select en.id,
      b.vigente + greatest(0, b.base - b.vigente - coalesce((
        select sum(greatest(0, o.vigente - o.base)) from base o
         where o.pedido_id = b.pedido_id and o.id <> b.id and o.estado <> 'cancelado'
           and o.entrega_comprometida <= b.entrega_comprometida), 0)) as toneladas_comp,
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and cc.tipo = 'cancelado' order by cc.creado_en desc limit 1) as causa_cancelacion,
      -- Causa propia más reciente (la que explica una falla).
      (select cc.causa from public.cambios_compromiso cc
        where cc.envio_id = en.id and not cc.mueve_compromiso order by cc.creado_en desc limit 1) as causa_propia
      from env en join base b on b.id = en.id
  ),
  -- Camiones vivos de la misión, con su salida de fábrica (R2a, QA-R12: public.salida_camion) y su primera entrega.
  cam as (
    select a.mision_id, a.id, a.tramo, a.toneladas_cargadas, (select pe.kg_recibidos from public.pruebas_entrega pe where pe.asignacion_id = a.id) as kg_recibidos,
      public.salida_camion(a.id) as salida,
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


drop table if exists public.causas_falla_historial;
drop table if exists public.causas_falla;
drop table if exists public.cambios_punto_medicion;
alter table public.pedidos
  drop column if exists punto_medicion,
  drop column if exists punto_medicion_motivo,
  drop column if exists punto_medicion_por,
  drop column if exists punto_medicion_en;
drop function if exists public.punto_sugerido(text, text);
drop function if exists public.causa_ajena(text);
drop function if exists public.responsable_causa(text);
