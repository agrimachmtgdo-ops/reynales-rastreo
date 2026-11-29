-- =============================================================================
-- Ola 2 · Entrega 6: llegada estimada y OTIF por hora (decisiones 8 y 9 del plan).
--
--   * Llegada estimada con la velocidad real de los viajes anteriores al mismo destino
--     y la espera habitual en frontera de los viajes al mismo país (últimos 180 días,
--     al menos 3 viajes; si no, velocidades fijas como hasta ahora). El cliente la ve
--     como un rango en su enlace, sin el tiempo de frontera por separado.
--   * Ventana de recepción por cliente (hora desde / hasta, hora local del destino).
--     Para esos clientes el «A tiempo» del OTIF se mide por hora: la llegada al destino
--     del último camión debe ser antes del cierre de la ventana del día comprometido,
--     más la tolerancia de puntualidad. Los demás clientes se siguen midiendo por día.
-- No agrega valores a enums ni cambia datos existentes.
-- Reversión: supabase/revertir/20270101000300_eta_ventana.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.clientes
  add column ventana_desde time,
  add column ventana_hasta time,
  add constraint clientes_ventana_valida check (
    (ventana_desde is null and ventana_hasta is null)
    or (ventana_desde is not null and ventana_hasta is not null and ventana_desde < ventana_hasta));
comment on column public.clientes.ventana_desde is 'Inicio de la ventana de recepción (hora local del destino). Null: sin ventana, OTIF por día.';
comment on column public.clientes.ventana_hasta is 'Cierre de la ventana de recepción (hora local del destino).';

insert into public.configuracion (clave, valor) values
  ('eta_viajes_minimos', '3'::jsonb),
  ('eta_dias_historia', '180'::jsonb)
on conflict (clave) do nothing;

-- Zona horaria del destino (la misma que ve el cliente en su enlace).
create or replace function public.zona_de_pais(p_pais text)
returns text language sql immutable
set search_path = public as $$
  select case p_pais when 'PE' then 'America/Lima' when 'CL' then 'America/Santiago' else 'America/La_Paz' end
$$;

-- ---------------------------------------------------------------------------
-- Velocidad real y espera en frontera para estimar la llegada a un destino.
-- ---------------------------------------------------------------------------
create or replace function public.parametros_eta(p_destino uuid)
returns jsonb language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_pais text;
  v_min int := public.config_entero('eta_viajes_minimos', 3);
  v_desde timestamptz := now() - make_interval(days => public.config_entero('eta_dias_historia', 180));
  v jsonb;
begin
  select pais into v_pais from public.ubicaciones where id = p_destino;
  if v_pais is null then return null; end if;

  with base as (
    select a.id, m.destino_id, d.punto as destino_punto,
      (select min(e.ocurrido_en) from public.eventos e
        where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'en_ruta') as salida,
      coalesce(a.llegada_destino, (select min(e.ocurrido_en) from public.eventos e
        where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'entregado')) as llegada,
      coalesce((select min(pf.llegada_en) from public.pasos_frontera pf where pf.asignacion_id = a.id),
               (select min(e.ocurrido_en) from public.eventos e
                 where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'en_frontera')) as fr_llegada,
      coalesce((select max(pf.salida_en) from public.pasos_frontera pf where pf.asignacion_id = a.id),
               (select min(e.ocurrido_en) from public.eventos e
                 where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'cruzo_frontera')) as fr_salida
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      join public.ubicaciones d on d.id = m.destino_id
     where a.etapa = 'entregado' and d.pais = v_pais
       and coalesce(a.tramo, 1) = public.ultimo_tramo(a.mision_id)
  ),
  viajes as (
    select b.*,
      case when b.fr_salida > b.fr_llegada and b.fr_salida - b.fr_llegada < interval '7 days'
           then extract(epoch from b.fr_salida - b.fr_llegada) / 60 end as fr_min
      from base b
     where b.salida >= v_desde and b.llegada > b.salida
  ),
  velocidades as (
    select (st_distance(p0.punto, v.destino_punto) / 1000.0) * 1.25
           / (extract(epoch from v.llegada - v.salida - make_interval(mins => coalesce(v.fr_min, 0)::int)) / 3600.0) as kmh,
           st_distance(p0.punto, v.destino_punto) / 1000.0 * 1.25 as km,
           extract(epoch from v.llegada - v.salida - make_interval(mins => coalesce(v.fr_min, 0)::int)) / 3600.0 as horas
      from viajes v
      cross join lateral (
        select p.punto from public.posiciones p
         where p.asignacion_id = v.id and not p.simulada and p.capturado_en >= v.salida - interval '15 minutes'
         order by p.capturado_en limit 1) p0
     where v.destino_id = p_destino
  ),
  validas as (
    select kmh from velocidades where km >= 20 and horas >= 0.5 and kmh between 10 and 90
  ),
  vel as (
    select count(*) as n,
           percentile_cont(0.25) within group (order by kmh) as p25,
           percentile_cont(0.5) within group (order by kmh) as p50,
           percentile_cont(0.75) within group (order by kmh) as p75
      from validas
  ),
  fr as (
    select count(*) as n,
           percentile_cont(0.5) within group (order by fr_min) as p50,
           percentile_cont(0.8) within group (order by fr_min) as p80
      from viajes where fr_min is not null
  )
  select jsonb_build_object(
      'base', case when vel.n >= v_min then 'viajes' else 'fijo' end,
      'viajes', vel.n,
      'vel_rapida', case when vel.n >= v_min then round(greatest(vel.p75, vel.p50 * 1.1)::numeric, 1) else 55 end,
      'vel_lenta', case when vel.n >= v_min then round(least(vel.p25, vel.p50 * 0.9)::numeric, 1) else 35 end,
      'frontera_viajes', fr.n,
      'frontera_p50_min', case when fr.n >= v_min then round(fr.p50::numeric) end,
      'frontera_p80_min', case when fr.n >= v_min then round(fr.p80::numeric) end)
    into v
    from vel, fr;
  return v;
end $$;

-- Lo mismo para el enlace del cliente (solo con un enlace vigente y la carga en camino).
create or replace function public.seguimiento_eta_publico(p_token text)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  enl public.enlaces_seguimiento;
  m public.misiones;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{32}$' then
    return null;
  end if;
  select * into enl from public.enlaces_seguimiento where token = p_token;
  if enl.id is null or enl.estado <> 'activo' or enl.vence_en < now() then
    return null;
  end if;
  select * into m from public.misiones where id = enl.mision_id;
  if m.id is null or m.etapa in ('cancelado', 'entregado') then
    return null;
  end if;
  return public.parametros_eta(m.destino_id);
end $$;

-- ---------------------------------------------------------------------------
-- OTIF: «A tiempo» por hora para los clientes con ventana de recepción.
-- (Misma función que antes; cambia solo lo marcado con «OTIF por hora».)
-- ---------------------------------------------------------------------------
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
           p.codigo as pedido_codigo, p.cliente_id, c.razon_social as cliente, p.incoterm, p.hito,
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
      -- OTIF por hora: llegada al destino del último camión del último tramo (o su entrega).
      case when mi.etapa = 'entregado'
           then max(coalesce(ca.llegada_destino, ca.entrega)) filter (where ca.tramo = mi.ultimo_tramo) end as llegada_hora,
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
        when me.fecha_real is not null then 'medido'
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
          then abs(cl.toneladas_real - cl.toneladas_comp) <= cl.toneladas_comp * v_tol_pct / 100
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

-- Permisos
revoke execute on function public.parametros_eta(uuid) from public, anon;
grant execute on function public.parametros_eta(uuid) to authenticated;
revoke all on function public.seguimiento_eta_publico(text) from public;
grant execute on function public.seguimiento_eta_publico(text) to anon, authenticated;
