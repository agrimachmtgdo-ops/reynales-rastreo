-- =============================================================================
-- Reportes R3a: evaluación de transportistas v2 (plan R3 aprobado por Ronald el 2026-12-09;
-- diseño Subframe aprobado el 2026-12-09).
--
--  * responsables_novedad: quién responde por cada novedad de entrega (prueba de entrega) o de
--    recepción en el transbordo: transportista, fábrica, cliente o «por determinar». El sistema
--    sugiere y logística, gerencia o el administrador confirman; cambiar la sugerencia pide motivo.
--    Mientras nadie confirma, cuenta la sugerencia (como «sin causa» cuenta como propia en R2b).
--  * novedades_entrega(): lista de novedades del período con su sugerencia y su responsable.
--  * eta_al_salir: también el camión del tramo 1 que va al transbordo recibe su llegada
--    estimada al punto de transbordo (para «tránsito a tiempo» del tramo 1).
--  * viajes_costos: devuelve el origen y el destino del TRAMO y su distancia (LOG-R7: el costo
--    se compara con la ruta del tramo, no con la de la misión) y Bs por t-km.
--
-- No cambia datos existentes: 2 tablas nuevas, 4 funciones nuevas y 3 funciones reemplazadas.
-- Reversión: supabase/revertir/20270712000100_reportes_r3a.sql.
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Responsable sugerido de una novedad
--    precinto roto o que no coincide, daño, o faltante sobre la tolerancia → transportista;
--    humedad → fábrica; «otra» → por determinar; sin novedad y sin faltante → null (no hay novedad).
-- ---------------------------------------------------------------------------
create or replace function public.responsable_sugerido_novedad(
  p_novedad text, p_esperado numeric, p_recibido numeric, p_precinto text)
returns text language sql stable security definer
set search_path = public as $$
  select case
    when p_precinto in ('roto', 'no_coincide') then 'transportista'
    when p_novedad = 'dano' then 'transportista'
    when p_novedad = 'humedad' then 'fabrica'
    when coalesce(p_esperado, 0) > 0 and p_recibido is not null
         and (p_esperado - p_recibido) / p_esperado * 100 > public.tolerancia_entrega_pct() then 'transportista'
    when p_novedad = 'faltante' then 'por_determinar'
    when p_novedad = 'otra' then 'por_determinar'
  end
$$;
comment on function public.responsable_sugerido_novedad(text, numeric, numeric, text) is
  'R3a: responsable sugerido de una novedad (transportista, fabrica, por_determinar) o null si no hay novedad.';

-- ---------------------------------------------------------------------------
-- 2. Responsable confirmado e historial
-- ---------------------------------------------------------------------------
create table public.responsables_novedad (
  origen         text not null check (origen in ('entrega', 'transbordo')),
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  responsable    text not null check (responsable in ('transportista', 'fabrica', 'cliente', 'por_determinar')),
  sugerido       text,
  motivo         text check (motivo is null or length(motivo) <= 500),
  confirmado_por uuid references public.usuarios (id) on delete set null,
  confirmado_en  timestamptz not null default now(),
  primary key (origen, asignacion_id)
);
comment on table public.responsables_novedad is
  'R3a: quién responde por la novedad de la prueba de entrega (origen entrega) o de la recepción en el transbordo (origen transbordo) de cada camión.';

create table public.cambios_responsable_novedad (
  id             bigint generated always as identity primary key,
  origen         text not null,
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  anterior       text,
  nuevo          text not null,
  motivo         text,
  por            uuid references public.usuarios (id) on delete set null,
  en             timestamptz not null default now()
);
create index cambios_responsable_novedad_asig_idx on public.cambios_responsable_novedad (asignacion_id, en);
comment on table public.cambios_responsable_novedad is 'R3a: historial de quién fijó o cambió el responsable de una novedad.';

alter table public.responsables_novedad enable row level security;
alter table public.cambios_responsable_novedad enable row level security;
create policy responsables_novedad_leer on public.responsables_novedad for select to authenticated using (public.es_personal());
create policy cambios_responsable_novedad_leer on public.cambios_responsable_novedad for select to authenticated using (public.es_personal());
revoke all on public.responsables_novedad, public.cambios_responsable_novedad from anon;
revoke insert, update, delete on public.responsables_novedad, public.cambios_responsable_novedad from authenticated;

-- ---------------------------------------------------------------------------
-- 3. Fijar el responsable (logística, gerencia o administrador)
-- ---------------------------------------------------------------------------
create or replace function public.fijar_responsable_novedad(
  p_origen text, p_asignacion uuid, p_responsable text, p_motivo text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_sugerido text;
  v_anterior text;
begin
  if not (public.es_administrador() or public.tiene_perfil('logistica') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo logística, gerencia o el administrador fijan quién responde por una novedad.' using errcode = '42501';
  end if;
  if p_origen not in ('entrega', 'transbordo') then
    raise exception 'Origen no válido.';
  end if;
  if p_responsable not in ('transportista', 'fabrica', 'cliente', 'por_determinar') then
    raise exception 'Elija quién responde: transportista, fábrica, cliente o por determinar.';
  end if;

  if p_origen = 'entrega' then
    select public.responsable_sugerido_novedad(pe.novedad, pe.kg_despachados, pe.kg_recibidos, pe.precinto_estado)
      into v_sugerido from public.pruebas_entrega pe where pe.asignacion_id = p_asignacion;
    if not found then raise exception 'Ese camión no tiene prueba de entrega.'; end if;
  else
    select public.responsable_sugerido_novedad(r.novedad, r.kg_esperados, r.kg_recibidos, r.precinto_estado)
      into v_sugerido from public.recepciones_transbordo r where r.asignacion_id = p_asignacion;
    if not found then raise exception 'Ese camión no tiene recepción en el transbordo.'; end if;
  end if;

  if p_responsable is distinct from coalesce(v_sugerido, 'por_determinar') and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Escriba el motivo (al menos 5 letras): eligió un responsable distinto del sugerido.';
  end if;

  select responsable into v_anterior from public.responsables_novedad
   where origen = p_origen and asignacion_id = p_asignacion;

  insert into public.responsables_novedad (origen, asignacion_id, responsable, sugerido, motivo, confirmado_por, confirmado_en)
  values (p_origen, p_asignacion, p_responsable, v_sugerido, v_motivo, auth.uid(), now())
  on conflict (origen, asignacion_id) do update
     set responsable = excluded.responsable, sugerido = excluded.sugerido, motivo = excluded.motivo,
         confirmado_por = excluded.confirmado_por, confirmado_en = excluded.confirmado_en;

  insert into public.cambios_responsable_novedad (origen, asignacion_id, anterior, nuevo, motivo, por)
  values (p_origen, p_asignacion, v_anterior, p_responsable, v_motivo, auth.uid());
end $$;
comment on function public.fijar_responsable_novedad(text, uuid, text, text) is
  'R3a: confirma o cambia quién responde por una novedad de entrega o de transbordo (motivo obligatorio si difiere de la sugerencia).';

-- ---------------------------------------------------------------------------
-- 4. Novedades del período (por fecha de registro, hora de La Paz)
-- ---------------------------------------------------------------------------
create or replace function public.novedades_entrega(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  resultado jsonb;
begin
  if not (public.es_administrador() or public.tiene_perfil('logistica') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo logística, gerencia o el administrador ven las novedades de entrega.' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 400 then
    raise exception 'Elija un período válido (hasta 13 meses).';
  end if;

  with nov as (
    select 'entrega'::text as origen, pe.asignacion_id, pe.novedad, pe.nota, pe.kg_despachados as kg_esperados,
           pe.kg_recibidos, pe.precinto_estado, pe.registrada_en,
           public.responsable_sugerido_novedad(pe.novedad, pe.kg_despachados, pe.kg_recibidos, pe.precinto_estado) as sugerido
      from public.pruebas_entrega pe
     where (pe.registrada_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
    union all
    select 'transbordo', r.asignacion_id, r.novedad, r.nota, r.kg_esperados, r.kg_recibidos, r.precinto_estado, r.registrada_en,
           public.responsable_sugerido_novedad(r.novedad, r.kg_esperados, r.kg_recibidos, r.precinto_estado)
      from public.recepciones_transbordo r
     where (r.registrada_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'origen', n.origen, 'asignacion_id', n.asignacion_id, 'mision_id', m.id, 'mision_codigo', m.codigo,
      'cliente', c.razon_social, 'tramo', coalesce(a.tramo, 1), 'placa', v.placa,
      'transportista_id', a.transportista_id, 'transportista', t.razon_social,
      'novedad', n.novedad, 'nota', n.nota, 'kg_esperados', n.kg_esperados, 'kg_recibidos', n.kg_recibidos,
      'faltante_pct', case when coalesce(n.kg_esperados, 0) > 0 and n.kg_recibidos is not null
                           then round((n.kg_esperados - n.kg_recibidos) / n.kg_esperados * 100, 2) end,
      'precinto_estado', n.precinto_estado, 'registrada_en', n.registrada_en,
      'sugerido', n.sugerido, 'responsable', rn.responsable, 'motivo', rn.motivo,
      'confirmado_por', u.nombre, 'confirmado_en', rn.confirmado_en,
      -- Lo que cuenta: el confirmado; si nadie confirmó, el sugerido.
      'cuenta', coalesce(rn.responsable, n.sugerido)
    ) order by n.registrada_en desc), '[]'::jsonb)
    into resultado
    from nov n
    join public.asignaciones a on a.id = n.asignacion_id
    join public.misiones m on m.id = a.mision_id
    join public.clientes c on c.id = m.cliente_id
    join public.transportistas t on t.id = a.transportista_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.responsables_novedad rn on rn.origen = n.origen and rn.asignacion_id = n.asignacion_id
    left join public.usuarios u on u.id = rn.confirmado_por
   where n.sugerido is not null or rn.responsable is not null;

  return resultado;
end $$;
comment on function public.novedades_entrega(date, date) is
  'R3a: novedades de entrega y de transbordo del período con responsable sugerido, confirmado y el que cuenta.';

-- ---------------------------------------------------------------------------
-- 5. Llegada estimada al salir: también al punto de transbordo (tramo que no es el último)
-- ---------------------------------------------------------------------------
create or replace function public.eta_al_salir(p_asignacion uuid, p_desde timestamptz)
returns table (eta_desde timestamptz, eta_hasta timestamptz)
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  a public.asignaciones;
  m public.misiones;
  v_origen uuid;
  v_destino uuid;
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

  -- R3a: destino del tramo = lugar del tramo siguiente (transbordo); en el último tramo, el destino de la misión.
  if coalesce(a.tramo, 1) < public.ultimo_tramo(a.mision_id) then
    select t.ubicacion_id into v_destino from public.tramos t
     where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1) + 1;
  else
    v_destino := m.destino_id;
  end if;
  select * into d from public.ubicaciones where id = v_destino;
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
  -- R3a: todos los tramos (el tramo que no es el último estima su llegada al transbordo).
  if new.etapa in ('en_ruta', 'en_frontera', 'cruzo_frontera')
     and old.etapa in ('programado', 'cargado')
     and new.eta_hasta is null then
    begin
      select * into r from public.eta_al_salir(new.id, now());
      if r.eta_hasta is not null then
        new.eta_desde := r.eta_desde;
        new.eta_hasta := r.eta_hasta;
      end if;
    exception when others then
      null;
    end;
  end if;
  return new;
end $$;

comment on column public.asignaciones.eta_desde is 'R3a: llegada estimada al final del tramo (destino o transbordo), extremo temprano, calculada una vez al salir.';
comment on column public.asignaciones.eta_hasta is 'R3a: llegada estimada al final del tramo (destino o transbordo), extremo tardío, calculada una vez al salir.';

-- ---------------------------------------------------------------------------
-- 6. Costos por viaje con la ruta del tramo (LOG-R7)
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
  ),
  -- R3a (LOG-R7): origen y destino del tramo del camión y la distancia de su ruta aprobada.
  tr as (
    select s.id,
           case when coalesce(a.tramo, 1) = 1 then m.origen_id
                else (select t.ubicacion_id from public.tramos t where t.mision_id = a.mision_id and t.numero = a.tramo) end as o_id,
           case when coalesce(a.tramo, 1) < public.ultimo_tramo(a.mision_id)
                then (select t.ubicacion_id from public.tramos t where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1) + 1)
                else m.destino_id end as d_id
      from sel s
      join public.asignaciones a on a.id = s.id
      join public.misiones m on m.id = a.mision_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'asignacion_id', k.asignacion_id, 'mision_id', m.id, 'mision_codigo', m.codigo, 'cliente', c.razon_social,
      'origen', o.nombre, 'destino', d.nombre, 'tramo', k.tramo, 'ultimo_tramo', public.ultimo_tramo(m.id),
      'tramo_origen_id', tr.o_id, 'tramo_origen', tou.nombre, 'tramo_destino_id', tr.d_id, 'tramo_destino', tdu.nombre,
      'distancia_km', (select r.distancia_km from public.rutas r
                        where r.origen_id = tr.o_id and r.destino_id = tr.d_id and r.activo and r.estado = 'aprobada' and r.distancia_km > 0
                        order by r.aprobada_en desc nulls last limit 1),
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
    join tr on tr.id = s.id
    left join public.ubicaciones tou on tou.id = tr.o_id
    left join public.ubicaciones tdu on tdu.id = tr.d_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores co on co.id = a.conductor_id
   where coalesce(p_estado, 'todos') = 'todos'
      or (p_estado = 'entregados' and k.etapa = 'entregado')
      or (p_estado = 'en_camino' and k.etapa <> 'entregado');

  return jsonb_build_object('tipo_cambio', v_tc, 'viajes', resultado);
end $$;

-- ---------------------------------------------------------------------------
-- 7. Permisos: las funciones nuevas solo con sesión del panel
-- ---------------------------------------------------------------------------
revoke all on function public.responsable_sugerido_novedad(text, numeric, numeric, text),
  public.fijar_responsable_novedad(text, uuid, text, text),
  public.novedades_entrega(date, date) from public, anon;
grant execute on function public.responsable_sugerido_novedad(text, numeric, numeric, text),
  public.fijar_responsable_novedad(text, uuid, text, text),
  public.novedades_entrega(date, date) to authenticated;
revoke all on function public.eta_al_salir(uuid, timestamptz), public.trg_eta_al_salir() from public, anon, authenticated;
