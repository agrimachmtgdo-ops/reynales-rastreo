-- =============================================================================
-- Ola 2 · Entrega 4: alerta de desvío (decisión 6 del plan, aprobado el 2026-11-28).
--
--   * Corredor de 10 km a cada lado de la ruta (configurable). La referencia es:
--       1) la ruta APROBADA, activa y vigente de la tabla «rutas» que le toca al camión
--          (no se usan borradores, reemplazadas ni rutas con el trazado vencido). Solo se
--          lee la tabla: no depende del servicio que calculó la ruta;
--       2) si no hay ruta aprobada, el corredor aprendido de los viajes anteriores del
--          mismo trayecto (misiones sin transbordo, al menos 3 viajes entregados). Los
--          primeros viajes de una ruta nueva no alertan.
--   * Hacen falta 2 ubicaciones seguidas fuera del corredor (un punto impreciso no alerta).
--     Una sola alerta por salida; al volver al corredor queda una nota en el historial.
--   * Detención larga: el camión en ruta pasa más de 3 horas (configurable) en el mismo
--     lugar (300 m) fuera de una ubicación del catálogo. No aplica en frontera.
--   * Dentro de una ubicación del catálogo (fábrica, transbordo, frontera, cliente…)
--     nunca hay alerta.
--   * No se avisa por ubicaciones que llegan tarde (sin señal): se evalúa solo la
--     ubicación más reciente del camión.
-- No agrega valores a enums ni cambia datos existentes.
-- Reversión: supabase/revertir/20270101000100_alerta_desvio.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.asignaciones add column desvio_desde timestamptz;
comment on column public.asignaciones.desvio_desde is
  'Desde cuándo el camión está fuera del corredor de su ruta (null: dentro o sin referencia).';

insert into public.configuracion (clave, valor) values
  ('desvio_corredor_m', '10000'::jsonb),
  ('desvio_viajes_minimos', '3'::jsonb),
  ('detencion_larga_min', '180'::jsonb)
on conflict (clave) do nothing;

create or replace function public.config_entero(p_clave text, p_defecto integer)
returns integer language sql stable security definer
set search_path = public as $$
  select coalesce((select (valor #>> '{}')::integer from public.configuracion where clave = p_clave), p_defecto)
$$;

-- ---------------------------------------------------------------------------
-- Ruta aprobada que le toca al camión (misma regla que el mapa de la misión, sin usar
-- la posición del camión: así un camión desviado no «elige» otra ruta).
-- ---------------------------------------------------------------------------
create or replace function public.ruta_referencia_camion(p_asignacion uuid)
returns uuid language sql stable security definer
set search_path = public, extensions as $$
  with c as (
    select a.id, coalesce(a.tramo, 1) as tramo, m.origen_id, m.destino_id,
           public.ultimo_tramo(a.mision_id) as ultimo,
           (select t.punto_inicio from public.tramos t where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1)) as inicio_tramo,
           (select t.punto_inicio from public.tramos t where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1) + 1) as fin_tramo
      from public.asignaciones a join public.misiones m on m.id = a.mision_id
     where a.id = p_asignacion
  )
  select r.id
    from c join public.rutas r on r.estado = 'aprobada' and r.activo and not r.trazado_vencido
   where (c.tramo = 1 or c.tramo = c.ultimo)
     and (c.tramo > 1 or r.origen_id = c.origen_id)
     and (c.tramo < c.ultimo or r.destino_id = c.destino_id)
     and (
       c.ultimo = 1
       or (c.tramo = 1 and c.fin_tramo is not null
           and st_dwithin(st_endpoint(r.trazado::geometry)::geography, c.fin_tramo, 30000))
       or (c.tramo > 1 and c.inicio_tramo is not null
           and st_dwithin(st_startpoint(r.trazado::geometry)::geography, c.inicio_tramo, 30000))
     )
   order by r.distancia_km
   limit 1
$$;

-- ---------------------------------------------------------------------------
-- ¿El punto está fuera del corredor del camión?
-- Devuelve null si no hay con qué comparar (sin ruta y con pocos viajes, tramo
-- intermedio o dentro de una ubicación del catálogo).
-- ---------------------------------------------------------------------------
create or replace function public.fuera_de_corredor(p_asignacion uuid, p_punto extensions.geography)
returns jsonb language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_corredor integer := public.config_entero('desvio_corredor_m', 10000);
  v_ruta uuid;
  v_nombre text;
  v_dist double precision;
  v_viajes uuid[];
  a record;
begin
  if exists (select 1 from public.ubicaciones u where u.activo and st_dwithin(u.punto, p_punto, u.radio_m)) then
    return null;
  end if;

  v_ruta := public.ruta_referencia_camion(p_asignacion);
  if v_ruta is not null then
    select r.nombre, st_distance(r.trazado, p_punto) into v_nombre, v_dist from public.rutas r where r.id = v_ruta;
    return jsonb_build_object('fuera', v_dist > v_corredor, 'km', round((v_dist / 1000)::numeric, 1),
                              'base', 'ruta', 'ruta_id', v_ruta, 'ruta', v_nombre);
  end if;

  -- Corredor aprendido: solo misiones sin transbordo, mismo origen y destino.
  select x.id, x.mision_id, m.origen_id, m.destino_id into a
    from public.asignaciones x join public.misiones m on m.id = x.mision_id where x.id = p_asignacion;
  if a.id is null or public.ultimo_tramo(a.mision_id) <> 1 then return null; end if;
  select array_agg(x.id) into v_viajes
    from public.asignaciones x join public.misiones m on m.id = x.mision_id
   where x.etapa = 'entregado' and x.id <> a.id and x.mision_id <> a.mision_id
     and m.origen_id = a.origen_id and m.destino_id = a.destino_id
     and public.ultimo_tramo(x.mision_id) = 1
     and exists (select 1 from public.posiciones p where p.asignacion_id = x.id and not p.simulada);
  if coalesce(cardinality(v_viajes), 0) < public.config_entero('desvio_viajes_minimos', 3) then
    return null;
  end if;
  if exists (select 1 from public.posiciones p
              where p.asignacion_id = any (v_viajes) and not p.simulada and st_dwithin(p.punto, p_punto, v_corredor)) then
    return jsonb_build_object('fuera', false, 'base', 'viajes', 'viajes', cardinality(v_viajes));
  end if;
  select min(st_distance(p.punto, p_punto)) into v_dist
    from public.posiciones p
   where p.asignacion_id = any (v_viajes) and not p.simulada and st_dwithin(p.punto, p_punto, 200000);
  return jsonb_build_object('fuera', true, 'km', case when v_dist is not null then round((v_dist / 1000)::numeric, 1) end,
                            'base', 'viajes', 'viajes', cardinality(v_viajes));
end $$;

-- ---------------------------------------------------------------------------
-- Al guardar una ubicación: desvío del corredor y detención larga.
-- ---------------------------------------------------------------------------
create or replace function public.trg_alerta_desvio()
returns trigger language plpgsql security definer
set search_path = public, extensions as $$
declare
  a record;
  v_inicio timestamptz;
  v_res jsonb;
  v_prev record;
  v_res_prev jsonb;
  v_lejos timestamptz;
  v_parado timestamptz;
begin
  if new.simulada or coalesce(new.precision_m, 0) > 2000 then return null; end if;
  select x.id, x.etapa, x.desvio_desde into a from public.asignaciones x where x.id = new.asignacion_id;
  if a.id is null or a.etapa not in ('en_ruta', 'en_frontera', 'cruzo_frontera') then return null; end if;
  -- Solo la ubicación más reciente (las que llegan tarde por falta de señal no avisan).
  if exists (select 1 from public.posiciones p
              where p.asignacion_id = new.asignacion_id and not p.simulada and p.capturado_en > new.capturado_en) then
    return null;
  end if;
  v_inicio := coalesce(public.inicio_viaje(a.id), '-infinity');
  if new.capturado_en < v_inicio then return null; end if;

  -- Desvío del corredor.
  v_res := public.fuera_de_corredor(a.id, new.punto);
  if v_res is not null and not (v_res ->> 'fuera')::boolean and a.desvio_desde is not null then
    update public.asignaciones set desvio_desde = null where id = a.id;
    insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
    values (a.id, 'nota', 'sistema', least(new.capturado_en, now()),
            jsonb_build_object('motivo', 'volvio_a_ruta', 'desde', a.desvio_desde));
  elsif v_res is not null and (v_res ->> 'fuera')::boolean and a.desvio_desde is null then
    select p.capturado_en, p.punto into v_prev
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and coalesce(p.precision_m, 0) <= 2000
       and p.capturado_en < new.capturado_en and p.capturado_en >= v_inicio
     order by p.capturado_en desc limit 1;
    if v_prev.capturado_en is not null then
      v_res_prev := public.fuera_de_corredor(a.id, v_prev.punto);
      if v_res_prev is not null and (v_res_prev ->> 'fuera')::boolean then
        update public.asignaciones set desvio_desde = v_prev.capturado_en where id = a.id;
        insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
        values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
                jsonb_build_object('motivo', 'desvio_ruta', 'km', v_res -> 'km', 'base', v_res ->> 'base',
                                   'ruta', v_res ->> 'ruta', 'corredor_km', public.config_entero('desvio_corredor_m', 10000) / 1000.0));
      end if;
    end if;
  end if;

  -- Detención larga fuera de un lugar conocido (no en frontera).
  if a.etapa <> 'en_frontera'
     and not exists (select 1 from public.ubicaciones u where u.activo and st_dwithin(u.punto, new.punto, u.radio_m + 500)) then
    select max(p.capturado_en) into v_lejos
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada and p.capturado_en < new.capturado_en
       and not st_dwithin(p.punto, new.punto, 300);
    select min(p.capturado_en) into v_parado
      from public.posiciones p
     where p.asignacion_id = a.id and not p.simulada
       and p.capturado_en > coalesce(v_lejos, '-infinity') and p.capturado_en >= v_inicio and p.capturado_en <= new.capturado_en;
    if v_parado is not null
       and new.capturado_en - v_parado >= make_interval(mins => public.config_entero('detencion_larga_min', 180))
       and not exists (select 1 from public.eventos e
                        where e.asignacion_id = a.id and e.tipo = 'incidencia'
                          and e.detalle ->> 'motivo' = 'detencion_larga' and e.ocurrido_en >= v_parado) then
      insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
      values (a.id, 'incidencia', 'sistema', least(new.capturado_en, now()),
              jsonb_build_object('motivo', 'detencion_larga', 'desde', v_parado,
                                 'minutos', round(extract(epoch from new.capturado_en - v_parado) / 60)));
    end if;
  end if;
  return null;
end $$;

create trigger posiciones_alerta_desvio after insert on public.posiciones
  for each row execute function public.trg_alerta_desvio();

-- Al terminar o anular el viaje se cierra el desvío abierto.
create or replace function public.trg_cerrar_desvio()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.desvio_desde is not null and new.etapa in ('entregado', 'cancelado') then
    new.desvio_desde := null;
  end if;
  return new;
end $$;
create trigger asignaciones_cerrar_desvio before update of etapa on public.asignaciones
  for each row execute function public.trg_cerrar_desvio();

-- Permisos
revoke execute on function public.trg_alerta_desvio(), public.trg_cerrar_desvio(), public.config_entero(text, integer),
  public.ruta_referencia_camion(uuid), public.fuera_de_corredor(uuid, extensions.geography)
  from public, anon, authenticated;
