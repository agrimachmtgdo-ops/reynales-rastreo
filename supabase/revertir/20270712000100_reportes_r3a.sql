-- Reversión de 20270712000100_reportes_r3a (Reportes R3a).
-- Vuelve eta_al_salir y su disparador a la versión de R2a (solo el último tramo) y viajes_costos
-- a la versión del tipo de cambio diario; quita las tablas y funciones nuevas.
-- Ojo: se pierden los responsables de novedad confirmados desde R3a. Las llegadas estimadas ya
-- guardadas en camiones del tramo 1 quedan (no se usan fuera de la evaluación de transportistas).
set search_path = public, extensions;

drop function if exists public.fijar_responsable_novedad(text, uuid, text, text);
drop function if exists public.novedades_entrega(date, date);
drop table if exists public.cambios_responsable_novedad;
drop table if exists public.responsables_novedad;
drop function if exists public.responsable_sugerido_novedad(text, numeric, numeric, text);

create or replace function public.eta_al_salir(p_asignacion uuid, p_desde timestamptz)
returns table (eta_desde timestamptz, eta_hasta timestamptz)
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  a public.asignaciones;
  m public.misiones;
  v_origen uuid;
  v_punto geography;
  v_pais_origen text;
  d public.ubicaciones;
  v_km numeric;
  p jsonb;
  v_fr_desde numeric := 0;
  v_fr_hasta numeric := 0;
begin
  select * into a from public.asignaciones where id = p_asignacion;
  if a.id is null then return; end if;
  select * into m from public.misiones where id = a.mision_id;
  select * into d from public.ubicaciones where id = m.destino_id;
  if d.id is null or d.punto is null then return; end if;

  if coalesce(a.tramo, 1) = 1 then
    v_origen := m.origen_id;
  else
    select t.ubicacion_id, t.punto_inicio into v_origen, v_punto
      from public.tramos t where t.mision_id = a.mision_id and t.numero = a.tramo;
  end if;
  if v_origen is not null then
    select u.punto, u.pais into v_punto, v_pais_origen from public.ubicaciones u where u.id = v_origen;
    select r.distancia_km into v_km from public.rutas r
     where r.origen_id = v_origen and r.destino_id = d.id and r.activo and r.estado = 'aprobada' and r.distancia_km > 0
     order by r.aprobada_en desc nulls last limit 1;
  end if;
  if v_km is null and v_punto is not null then
    v_km := st_distance(v_punto, d.punto) / 1000.0 * 1.25;
  end if;
  if v_km is null then return; end if;

  p := public.parametros_eta(d.id);
  if p is null then return; end if;
  -- Espera en frontera solo si el viaje cambia de país (sin historia suficiente, no se suma).
  if v_pais_origen is null or v_pais_origen <> d.pais then
    v_fr_desde := coalesce((p ->> 'frontera_p50_min')::numeric, 0);
    v_fr_hasta := coalesce((p ->> 'frontera_p80_min')::numeric, 0);
  end if;

  eta_desde := p_desde + make_interval(secs => (v_km / (p ->> 'vel_rapida')::numeric * 3600 + v_fr_desde * 60)::double precision);
  eta_hasta := p_desde + make_interval(secs => (v_km / (p ->> 'vel_lenta')::numeric * 3600 + v_fr_hasta * 60)::double precision);
  return next;
end $$;

create or replace function public.trg_eta_al_salir()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  r record;
begin
  if new.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera')
     and old.etapa in ('programado', 'cargado')
     and new.eta_hasta is null
     and coalesce(new.tramo, 1) = public.ultimo_tramo(new.mision_id) then
    begin
      select * into r from public.eta_al_salir(new.id, now());
      if r.eta_hasta is not null then
        new.eta_desde := r.eta_desde;
        new.eta_hasta := r.eta_hasta;
      end if;
    exception when others then
      -- La estimación nunca impide que el camión cambie de etapa.
      null;
    end;
  end if;
  return new;
end $$;

comment on column public.asignaciones.eta_desde is 'R2a: llegada estimada al destino, extremo temprano, calculada una vez al salir (último tramo).';
comment on column public.asignaciones.eta_hasta is 'R2a: llegada estimada al destino, extremo tardío, calculada una vez al salir. La puntualidad compara la llegada real con esta hora.';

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

revoke all on function public.eta_al_salir(uuid, timestamptz), public.trg_eta_al_salir() from public, anon, authenticated;
