-- =============================================================================
-- Reportes R6: costo del flete (aprobado por Ronald el 2026-11-29).
--
--   * El costo de cada camión sale de la tarifa que logística ya anota en la solicitud de
--     camiones (por viaje o por tonelada, en BOB o USD).
--   * Ajuste opcional por camión (monto, moneda y motivo): estadía pagada, flete extra,
--     viaje sin solicitud o un descuento (monto negativo). Lo anota logística. Va en una tabla
--     propia (costos_ajuste) que solo leen quienes ven costos, igual que las tarifas.
--   * Todo se informa en bolivianos; el USD se convierte con un tipo de cambio que fija
--     el administrador (6,96 al inicio).
--   * Ven los costos: administración, logística y gerencia. Comercial y almacén no.
-- Tabla nueva; no agrega valores a enums ni cambia datos existentes.
-- Reversión: supabase/revertir/20270102000200_costo_flete.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values ('tipo_cambio_usd', '6.96'::jsonb)
on conflict (clave) do nothing;

create or replace function public.puede_ver_costos()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.puede_editar() or public.tiene_perfil('gerencia')
$$;

create or replace function public.tipo_cambio_usd()
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'tipo_cambio_usd'), 6.96)
$$;

-- ---------------------------------------------------------------------------
-- Ajuste por camión (una fila por camión con ajuste). Se escribe solo con fijar_ajuste_costo.
-- ---------------------------------------------------------------------------
create table public.costos_ajuste (
  asignacion_id  uuid primary key references public.asignaciones(id) on delete cascade,
  monto          numeric(12, 2) not null check (monto between -1000000 and 1000000),
  moneda         text not null default 'BOB' check (moneda in ('BOB', 'USD')),
  motivo         text not null check (length(btrim(motivo)) between 1 and 200),
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid default auth.uid()
);
comment on table public.costos_ajuste is
  'Ajuste al costo del flete de un camión (estadía, extra, viaje sin solicitud; negativo = descuento). Lo leen administración, logística y gerencia.';
alter table public.costos_ajuste enable row level security;
create policy costos_ajuste_leer on public.costos_ajuste for select to authenticated using (public.puede_ver_costos());
revoke all on public.costos_ajuste from anon;
revoke insert, update, delete on public.costos_ajuste from authenticated;

create or replace function public.fijar_tipo_cambio_usd(p_valor numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia el tipo de cambio.' using errcode = '42501';
  end if;
  if p_valor is null or p_valor < 1 or p_valor > 50 then
    raise exception 'El tipo de cambio debe estar entre 1 y 50 bolivianos por dólar.' using errcode = '23514';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('tipo_cambio_usd', to_jsonb(round(p_valor, 4)), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ---------------------------------------------------------------------------
-- Logística anota o borra el ajuste de un camión (monto vacío = sin ajuste).
-- ---------------------------------------------------------------------------
create or replace function public.fijar_ajuste_costo(
  p_asignacion uuid, p_monto numeric, p_moneda text default 'BOB', p_motivo text default null
) returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  anterior public.costos_ajuste;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística anotan el costo del flete.' using errcode = '42501';
  end if;
  select id into v_id from public.asignaciones where id = p_asignacion;
  if v_id is null then raise exception 'No existe ese camión.' using errcode = 'P0002'; end if;
  if p_monto is not null and nullif(btrim(p_motivo), '') is null then
    raise exception 'Escriba el motivo del ajuste (por ejemplo, estadía de 1 día).' using errcode = '23514';
  end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then
    raise exception 'La moneda debe ser BOB o USD.' using errcode = '23514';
  end if;
  select * into anterior from public.costos_ajuste where asignacion_id = v_id;
  if p_monto is null then
    delete from public.costos_ajuste where asignacion_id = v_id;
  else
    insert into public.costos_ajuste (asignacion_id, monto, moneda, motivo, actualizado_en, actualizado_por)
    values (v_id, p_monto, coalesce(p_moneda, 'BOB'), btrim(p_motivo), now(), auth.uid())
    on conflict (asignacion_id) do update
      set monto = excluded.monto, moneda = excluded.moneda, motivo = excluded.motivo,
          actualizado_en = now(), actualizado_por = auth.uid();
  end if;
  -- El historial no guarda montos (lo ve todo el personal); solo que hubo un cambio.
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (v_id, 'nota', 'despacho', now(),
          jsonb_build_object('motivo', 'ajuste_costo',
                             'nota', case when p_monto is null then 'Se quitó el ajuste del costo del flete.'
                                          when anterior.asignacion_id is null then 'Se anotó un ajuste al costo del flete: ' || btrim(p_motivo)
                                          else 'Se cambió el ajuste al costo del flete: ' || btrim(p_motivo) end));
end $$;

-- ---------------------------------------------------------------------------
-- Costo de cada camión de las misiones entregadas en el período (fecha de entrega final,
-- hora de Bolivia). Un camión por fila; el panel suma por misión, ruta, transportista y mes.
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

-- Permisos
revoke execute on function public.puede_ver_costos(), public.tipo_cambio_usd(), public.fijar_tipo_cambio_usd(numeric),
  public.fijar_ajuste_costo(uuid, numeric, text, text), public.reporte_costos(date, date) from public, anon;
grant execute on function public.puede_ver_costos(), public.tipo_cambio_usd(), public.fijar_tipo_cambio_usd(numeric),
  public.fijar_ajuste_costo(uuid, numeric, text, text), public.reporte_costos(date, date) to authenticated;
