-- =============================================================================
-- Fletes solo en bolivianos y tipo de cambio diario (aprobado por Ronald el 2026-12-02).
--
--   * Todos los fletes se acuerdan y se pagan en bolivianos: tarifas de solicitudes, costos
--     directos, ajustes y tarifario solo aceptan BOB desde ahora.
--   * El viaje de Jordy Garzón acordado en US$ 110/t (solicitud 83c3e907) pasa a Bs 1.298/t
--     (tipo de cambio 11,8 indicado por Ronald). moneda_pedida conserva el US$ original.
--   * El dólar queda solo como referencia: tabla tipos_cambio con un valor por día que carga
--     el administrador. Cada camión muestra su $us con el tipo de cambio del día de su viaje
--     (primer cambio de etapa; si no tiene, el día en que se asignó), no con una cifra única.
--   * fijar_tipo_cambio_usd(valor) sigue existiendo: ahora anota el valor de HOY.
-- Reversión: supabase/revertir/20270207000100_tipo_cambio_diario.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Tipo de cambio por día (referencial).
-- ---------------------------------------------------------------------------
create table public.tipos_cambio (
  fecha           date primary key,
  bs_por_usd      numeric(8, 4) not null check (bs_por_usd between 1 and 50),
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid default auth.uid()
);
comment on table public.tipos_cambio is
  'Bolivianos por dólar de cada día (solo referencia: los fletes se pagan en Bs). Lo carga el administrador.';
alter table public.tipos_cambio enable row level security;
create policy tipos_cambio_leer on public.tipos_cambio for select to authenticated using (public.puede_ver_costos());
revoke all on public.tipos_cambio from anon;
revoke insert, update, delete on public.tipos_cambio from authenticated;

-- El valor vigente hasta hoy pasa a ser el del día de hoy (hora de La Paz).
insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en)
select (now() at time zone 'America/La_Paz')::date, round(public.tipo_cambio_usd(), 4), now()
on conflict (fecha) do nothing;

/** Tipo de cambio de un día: el de esa fecha o el último anterior; si no hay, el primero cargado. */
create or replace function public.tipo_cambio_del_dia(p_fecha date default null)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(
    (select t.bs_por_usd from public.tipos_cambio t
      where t.fecha <= coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date)
      order by t.fecha desc limit 1),
    (select t.bs_por_usd from public.tipos_cambio t order by t.fecha limit 1),
    (select (valor #>> '{}')::numeric from public.configuracion where clave = 'tipo_cambio_usd'),
    6.96)
$$;

-- El tipo de cambio «actual» es el de hoy.
create or replace function public.tipo_cambio_usd()
returns numeric language sql stable security definer
set search_path = public as $$
  select public.tipo_cambio_del_dia(null)
$$;

/** El administrador anota (o corrige) el tipo de cambio de un día. */
create or replace function public.fijar_tipo_cambio_dia(p_fecha date, p_valor numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el tipo de cambio.' using errcode = '42501';
  end if;
  if p_fecha is null or p_fecha > (now() at time zone 'America/La_Paz')::date + 1 or p_fecha < date '2020-01-01' then
    raise exception 'Elija una fecha válida (hasta mañana).' using errcode = '23514';
  end if;
  if p_valor is null or p_valor < 1 or p_valor > 50 then
    raise exception 'El tipo de cambio debe estar entre 1 y 50 bolivianos por dólar.' using errcode = '23514';
  end if;
  insert into public.tipos_cambio (fecha, bs_por_usd, actualizado_en, actualizado_por)
  values (p_fecha, round(p_valor, 4), now(), auth.uid())
  on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd, actualizado_en = now(), actualizado_por = auth.uid();
  -- La clave antigua queda con el último valor, por compatibilidad.
  insert into public.configuracion (clave, valor, actualizado_en)
  values ('tipo_cambio_usd', to_jsonb(public.tipo_cambio_del_dia(null)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

create or replace function public.fijar_tipo_cambio_usd(p_valor numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.fijar_tipo_cambio_dia((now() at time zone 'America/La_Paz')::date, p_valor);
end $$;

revoke execute on function public.tipo_cambio_del_dia(date), public.fijar_tipo_cambio_dia(date, numeric) from public, anon;
grant execute on function public.tipo_cambio_del_dia(date), public.fijar_tipo_cambio_dia(date, numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. Fletes solo en bolivianos.
-- ---------------------------------------------------------------------------
-- El único flete acordado en dólares: US$ 110/t a 11,8 = Bs 1.298/t (decisión de Ronald).
update public.solicitudes_camiones
   set tarifa = round(tarifa * 11.8, 2), moneda = 'BOB'
 where id = '83c3e907-91a5-452e-9a47-a0f77171d735' and moneda = 'USD';

-- Si quedara cualquier otro registro en dólares, la migración se detiene (no se convierte a ciegas).
do $$
begin
  if exists (select 1 from public.solicitudes_camiones where moneda = 'USD')
     or exists (select 1 from public.costos_viaje where moneda = 'USD')
     or exists (select 1 from public.costos_ajuste where moneda = 'USD')
     or exists (select 1 from public.tarifas_ruta where moneda = 'USD') then
    raise exception 'Hay fletes en dólares sin convertir: revíselos antes de aplicar esta migración.';
  end if;
end $$;

alter table public.solicitudes_camiones add constraint solicitudes_camiones_solo_bs check (moneda = 'BOB') not valid;
alter table public.solicitudes_camiones validate constraint solicitudes_camiones_solo_bs;
alter table public.costos_viaje   add constraint costos_viaje_solo_bs   check (moneda = 'BOB');
alter table public.costos_ajuste  add constraint costos_ajuste_solo_bs  check (moneda = 'BOB');
alter table public.tarifas_ruta   add constraint tarifas_ruta_solo_bs   check (moneda = 'BOB');

-- ---------------------------------------------------------------------------
-- 3. Costo por camión: Bs tal cual; $us con el tipo de cambio del día del viaje.
--    p_tc queda solo como respaldo (si no hubiera ningún tipo de cambio cargado).
-- ---------------------------------------------------------------------------
drop function public.costos_camiones(numeric);
create function public.costos_camiones(p_tc numeric)
returns table (
  asignacion_id uuid, mision_id uuid, tramo integer, transportista_id uuid, etapa text, toneladas numeric,
  tarifa numeric, tarifa_tipo text, moneda text, origen_tarifa text,
  costo_tarifa_bs numeric, costo_tarifa_usd numeric,
  ajuste numeric, ajuste_moneda text, ajuste_motivo text, ajuste_bs numeric, ajuste_usd numeric,
  costo_bs numeric, costo_usd numeric, tipo_cambio numeric, fecha_cambio date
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
           j.monto, j.moneda as j_moneda, j.motivo,
           coalesce(
             (select min(e.ocurrido_en) from public.eventos e
               where e.asignacion_id = a.id and e.tipo = 'cambio_etapa' and e.etapa_nueva is not null),
             a.creado_en) as momento
      from public.asignaciones a
      left join public.costos_viaje d on d.asignacion_id = a.id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.costos_ajuste j on j.asignacion_id = a.id
     where a.etapa <> 'cancelado'
  ),
  monto as (
    select b.*,
           (b.momento at time zone 'America/La_Paz')::date as dia,
           case when b.tarifa is null then null
                when public.unidades_por_tonelada(b.tarifa_tipo) is not null
                  then b.tarifa * b.tn * public.unidades_por_tonelada(b.tarifa_tipo)
                else b.tarifa end as base_moneda
      from base b
  ),
  tc as (
    select m.*, case when exists (select 1 from public.tipos_cambio) then public.tipo_cambio_del_dia(m.dia) else coalesce(p_tc, public.tipo_cambio_del_dia(m.dia)) end as tc
      from monto m
  ),
  conv as (
    select t.*,
           t.base_moneda * case when t.moneda = 'USD' then t.tc else 1 end as t_bs,
           t.base_moneda / case when t.moneda = 'USD' then 1 else t.tc end as t_usd,
           t.monto * case when t.j_moneda = 'USD' then t.tc else 1 end as j_bs,
           t.monto / case when t.j_moneda = 'USD' then 1 else t.tc end as j_usd
      from tc t
  )
  select c.id, c.mision_id, c.tramo, c.transportista_id, c.etapa, c.tn,
         c.tarifa, c.tarifa_tipo, c.moneda, c.origen,
         round(c.t_bs, 2), round(c.t_usd, 2),
         c.monto, coalesce(c.j_moneda, 'BOB'), c.motivo, round(c.j_bs, 2), round(c.j_usd, 2),
         case when c.t_bs is null and c.j_bs is null then null else round(coalesce(c.t_bs, 0) + coalesce(c.j_bs, 0), 2) end,
         case when c.t_usd is null and c.j_usd is null then null else round(coalesce(c.t_usd, 0) + coalesce(c.j_usd, 0), 2) end,
         c.tc, c.dia
    from conv c
$$;
revoke execute on function public.costos_camiones(numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. Reportes: cada camión informa su tipo de cambio y el día que se usó.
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
      'costo_bs', k.costo_bs, 'costo_usd', k.costo_usd,
      'tipo_cambio', k.tipo_cambio, 'fecha_cambio', k.fecha_cambio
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
