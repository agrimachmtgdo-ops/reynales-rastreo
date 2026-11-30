-- =============================================================================
-- Reportes R7a: costo de cada viaje (aprobado por Ronald el 2026-11-29, plan R7 versión 2).
--
--   * Costo directo por camión (tabla costos_viaje): lo anota logística en la misión, por viaje
--     o por tonelada, en BOB o USD. Es la vía normal para el transbordo y para los camiones sin
--     solicitud. Si existe, manda sobre la tarifa de la solicitud. El ajuste se suma igual que antes.
--   * Todas las cifras de costo en bolivianos y en dólares (tipo de cambio del administrador).
--   * viajes_costos: los viajes que salieron en un período (fecha de carga: salida de fábrica o
--     del transbordo, hora de Bolivia), entregados o en camino, con su costo.
--   * Solo leen costos administración, logística y gerencia (puede_ver_costos).
-- Tabla nueva; no agrega valores a enums ni cambia datos existentes.
-- Reversión: supabase/revertir/20270103000100_costo_viaje.sql
-- =============================================================================
set search_path = public, extensions;

create table public.costos_viaje (
  asignacion_id   uuid primary key references public.asignaciones(id) on delete cascade,
  tarifa          numeric(12, 2) not null check (tarifa > 0 and tarifa <= 1000000),
  tarifa_tipo     text not null default 'viaje' check (tarifa_tipo in ('viaje', 'tonelada')),
  moneda          text not null default 'BOB' check (moneda in ('BOB', 'USD')),
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid default auth.uid()
);
comment on table public.costos_viaje is
  'Costo pactado de un camión sin solicitud (o que la reemplaza). Se escribe solo con fijar_costo_viaje.';
alter table public.costos_viaje enable row level security;
create policy costos_viaje_leer on public.costos_viaje for select to authenticated using (public.puede_ver_costos());
revoke all on public.costos_viaje from anon;
revoke insert, update, delete on public.costos_viaje from authenticated;

-- ---------------------------------------------------------------------------
-- Logística anota o borra el costo directo de un camión (tarifa vacía = quitarlo).
-- ---------------------------------------------------------------------------
create or replace function public.fijar_costo_viaje(
  p_asignacion uuid, p_tarifa numeric, p_tipo text default 'viaje', p_moneda text default 'BOB'
) returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_habia boolean;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística anotan el costo del flete.' using errcode = '42501';
  end if;
  select id into v_id from public.asignaciones where id = p_asignacion;
  if v_id is null then raise exception 'No existe ese camión.' using errcode = 'P0002'; end if;
  if p_tarifa is not null and (p_tarifa <= 0 or p_tarifa > 1000000) then
    raise exception 'La tarifa debe ser mayor que cero.' using errcode = '23514';
  end if;
  if coalesce(p_tipo, 'viaje') not in ('viaje', 'tonelada') then
    raise exception 'La tarifa es por viaje o por tonelada.' using errcode = '23514';
  end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then
    raise exception 'La moneda debe ser BOB o USD.' using errcode = '23514';
  end if;
  v_habia := exists (select 1 from public.costos_viaje where asignacion_id = v_id);
  if p_tarifa is null then
    delete from public.costos_viaje where asignacion_id = v_id;
  else
    insert into public.costos_viaje (asignacion_id, tarifa, tarifa_tipo, moneda, actualizado_en, actualizado_por)
    values (v_id, p_tarifa, coalesce(p_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), now(), auth.uid())
    on conflict (asignacion_id) do update
      set tarifa = excluded.tarifa, tarifa_tipo = excluded.tarifa_tipo, moneda = excluded.moneda,
          actualizado_en = now(), actualizado_por = auth.uid();
  end if;
  -- El historial lo ve todo el personal: registra el cambio, no el monto.
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (v_id, 'nota', 'despacho', now(),
          jsonb_build_object('motivo', 'costo_viaje',
                             'nota', case when p_tarifa is null then 'Se quitó el costo del viaje.'
                                          when v_habia then 'Se cambió el costo del viaje.'
                                          else 'Se anotó el costo del viaje.' end));
end $$;

-- ---------------------------------------------------------------------------
-- Costo de cada camión no cancelado, en BOB y USD (interna: la usan los reportes).
-- Prioridad: costo directo > tarifa de la solicitud confirmada; más el ajuste.
-- Toneladas: balanza; en el 2.º tramo, si no hay, las declaradas en el transbordo.
-- ---------------------------------------------------------------------------
create or replace function public.costos_camiones(p_tc numeric)
returns table (
  asignacion_id uuid, mision_id uuid, tramo int, transportista_id uuid, etapa text, toneladas numeric,
  tarifa numeric, tarifa_tipo text, moneda text, origen_tarifa text,
  costo_tarifa_bs numeric, costo_tarifa_usd numeric,
  ajuste numeric, ajuste_moneda text, ajuste_motivo text, ajuste_bs numeric, ajuste_usd numeric,
  costo_bs numeric, costo_usd numeric
) language sql stable security definer
set search_path = public as $$
  with base as (
    select a.id, a.mision_id, coalesce(a.tramo, 1) as tramo, a.transportista_id, a.etapa::text as etapa,
           coalesce(a.toneladas_cargadas, a.toneladas_declaradas) as tn,
           case when d.asignacion_id is not null then d.tarifa
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa end as tarifa,
           case when d.asignacion_id is not null then d.tarifa_tipo
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa_tipo::text end as tarifa_tipo,
           case when d.asignacion_id is not null then d.moneda
                when s.estado = 'confirmado' and s.tarifa is not null then s.moneda::text end as moneda,
           case when d.asignacion_id is not null then 'directo'
                when s.estado = 'confirmado' and s.tarifa is not null then 'solicitud' end as origen,
           j.monto, j.moneda as j_moneda, j.motivo
      from public.asignaciones a
      left join public.costos_viaje d on d.asignacion_id = a.id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.costos_ajuste j on j.asignacion_id = a.id
     where a.etapa <> 'cancelado'
  ),
  monto as (
    select b.*,
           case when b.tarifa is null then null
                when b.tarifa_tipo = 'tonelada' then b.tarifa * b.tn
                else b.tarifa end as base_moneda
      from base b
  ),
  conv as (
    select m.*,
           m.base_moneda * case when m.moneda = 'USD' then p_tc else 1 end as t_bs,
           m.base_moneda / case when m.moneda = 'USD' then 1 else p_tc end as t_usd,
           m.monto * case when m.j_moneda = 'USD' then p_tc else 1 end as j_bs,
           m.monto / case when m.j_moneda = 'USD' then 1 else p_tc end as j_usd
      from monto m
  )
  select c.id, c.mision_id, c.tramo, c.transportista_id, c.etapa, c.tn,
         c.tarifa, c.tarifa_tipo, c.moneda, c.origen,
         round(c.t_bs, 2), round(c.t_usd, 2),
         c.monto, coalesce(c.j_moneda, 'BOB'), c.motivo, round(c.j_bs, 2), round(c.j_usd, 2),
         case when c.t_bs is null and c.j_bs is null then null else round(coalesce(c.t_bs, 0) + coalesce(c.j_bs, 0), 2) end,
         case when c.t_usd is null and c.j_usd is null then null else round(coalesce(c.t_usd, 0) + coalesce(c.j_usd, 0), 2) end
    from conv c
$$;

-- ---------------------------------------------------------------------------
-- reporte_costos (R6) con el costo directo y los dólares. Mismas columnas que antes, más
-- origen_tarifa, costo_tarifa_usd, ajuste_usd y costo_usd.
-- ---------------------------------------------------------------------------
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

-- ---------------------------------------------------------------------------
-- Viajes que salieron en el período (fecha de carga, hora de Bolivia), con su costo.
-- Salida: tramo 1 = primer avance fuera de «programado»; tramo 2 o más = primera vez en ruta.
-- p_estado: 'todos' | 'entregados' | 'en_camino'.
-- ---------------------------------------------------------------------------
create or replace function public.viajes_costos(p_desde date, p_hasta date, p_transportista uuid default null, p_estado text default 'todos')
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
  if coalesce(p_estado, 'todos') not in ('todos', 'entregados', 'en_camino') then
    raise exception 'Estado no válido.';
  end if;

  with hitos as (
    select a.id,
           min(e.ocurrido_en) filter (where (coalesce(a.tramo, 1) = 1 and e.etapa_nueva <> 'programado')
                                         or (coalesce(a.tramo, 1) > 1 and e.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'))) as salida,
           min(e.ocurrido_en) filter (where e.etapa_nueva = 'entregado') as entrega
      from public.asignaciones a
      join public.eventos e on e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva is not null
     where a.etapa <> 'cancelado' and (p_transportista is null or a.transportista_id = p_transportista)
     group by a.id
  ),
  sel as (
    select h.* from hitos h
     where h.salida is not null and (h.salida at time zone 'America/La_Paz')::date between p_desde and p_hasta
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'asignacion_id', k.asignacion_id, 'mision_id', m.id, 'mision_codigo', m.codigo, 'cliente', c.razon_social,
      'origen', o.nombre, 'destino', d.nombre, 'tramo', k.tramo, 'ultimo_tramo', public.ultimo_tramo(m.id),
      'transportista_id', k.transportista_id, 'transportista', t.razon_social, 'placa', v.placa, 'chofer', co.nombre,
      'etapa', k.etapa, 'salida', s.salida, 'entrega', s.entrega, 'toneladas', k.toneladas,
      'tarifa', k.tarifa, 'tarifa_tipo', k.tarifa_tipo, 'moneda', k.moneda, 'origen_tarifa', k.origen_tarifa,
      'costo_tarifa_bs', k.costo_tarifa_bs, 'costo_tarifa_usd', k.costo_tarifa_usd,
      'ajuste', k.ajuste, 'ajuste_moneda', k.ajuste_moneda, 'ajuste_motivo', k.ajuste_motivo,
      'ajuste_bs', k.ajuste_bs, 'ajuste_usd', k.ajuste_usd,
      'costo_bs', k.costo_bs, 'costo_usd', k.costo_usd
    ) order by s.salida, m.codigo, k.tramo, v.placa), '[]'::jsonb)
    into resultado
    from sel s
    join public.costos_camiones(v_tc) k on k.asignacion_id = s.id
    join public.asignaciones a on a.id = s.id
    join public.misiones m on m.id = a.mision_id
    join public.clientes c on c.id = m.cliente_id
    join public.ubicaciones o on o.id = m.origen_id
    join public.ubicaciones d on d.id = m.destino_id
    join public.transportistas t on t.id = k.transportista_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores co on co.id = a.conductor_id
   where coalesce(p_estado, 'todos') = 'todos'
      or (p_estado = 'entregados' and k.etapa = 'entregado')
      or (p_estado = 'en_camino' and k.etapa <> 'entregado');

  return jsonb_build_object('tipo_cambio', v_tc, 'viajes', resultado);
end $$;

-- Permisos
revoke execute on function public.costos_camiones(numeric) from public, anon, authenticated;
revoke execute on function public.fijar_costo_viaje(uuid, numeric, text, text), public.viajes_costos(date, date, uuid, text) from public, anon;
grant execute on function public.fijar_costo_viaje(uuid, numeric, text, text), public.viajes_costos(date, date, uuid, text) to authenticated;
