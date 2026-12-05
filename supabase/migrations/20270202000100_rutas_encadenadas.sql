-- =============================================================================
-- Versión 2.0 · Fase 0 (plan aprobado por Ronald el 2026-12-02), entregas 0.1 a 0.3:
-- ruta de cada camión sin «apagones».
--
--   0.1 Rutas encadenadas. Si no hay una ruta aprobada con el mismo origen y destino,
--       la misión toma:
--         a) una ruta aprobada que empieza y termina a menos de 30 km de sus puntos
--            («aproximada»), o
--         b) dos rutas aprobadas que se unen en una ubicación del catálogo
--            («encadenada»), por ejemplo Yacuiba → El Alto + El Alto → Desaguadero.
--       Antes, MSN-ZGCRCVFC (Yacuiba → Desaguadero) quedó sin ruta aunque las dos
--       mitades estaban aprobadas.
--   0.2 Una ruta aprobada que usan camiones en viaje no se puede desactivar: hay que
--       aprobar primero la nueva (la anterior pasa a «reemplazada» y el mapa no se corta).
--   0.3 El tramo intermedio (misiones con 3 tramos) también recibe ruta y avance.
--
-- Una sola regla para todos: ruta_del_camion() la usan el mapa de la misión, el tablero
-- en vivo, la alerta de desvío y el recorrido dibujado sobre la ruta.
-- La ruta encadenada no se guarda: se arma al leer (id estable = md5 de las dos rutas).
-- No cambia tablas ni datos. Reversión: supabase/revertir/20270202000100_rutas_encadenadas.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Ruta que le toca a un camión (asignación).
--   p_con_vencidas: incluir rutas con el trazado vencido (el mapa sí, la alerta no).
--   p_pos: posición del camión; solo se usa cuando un extremo del tramo aún no se
--          conoce (lugar de transbordo sin registrar) y para elegir la más cercana.
-- ---------------------------------------------------------------------------
create or replace function public.ruta_del_camion(
  p_asignacion uuid,
  p_con_vencidas boolean default true,
  p_pos extensions.geography default null
)
returns table (
  id uuid, nombre text, perfil text, trazado extensions.geography,
  distancia_km numeric, duracion_min integer, trazado_vencido boolean,
  tipo text, partes uuid[]
)
language plpgsql stable security definer
set search_path = public, extensions as $$
#variable_conflict use_column
declare
  e record;
  c_cerca constant double precision := 30000;   -- extremo de la ruta a menos de 30 km
  c_pos constant double precision := 20000;     -- camión a menos de 20 km de la ruta
begin
  select a.id, coalesce(a.tramo, 1)::smallint as tramo, m.origen_id, m.destino_id,
         public.ultimo_tramo(a.mision_id) as ultimo,
         (select t.punto_inicio from public.tramos t
           where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1)) as inicio_tramo,
         (select t.punto_inicio from public.tramos t
           where t.mision_id = a.mision_id and t.numero = coalesce(a.tramo, 1) + 1) as fin_tramo
    into e
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
   where a.id = p_asignacion;
  if e.id is null then
    return;
  end if;

  return query
  with x as (
    select case when e.tramo = 1 then e.origen_id end as ini_id,
           case when e.tramo = 1 then (select u.punto from public.ubicaciones u where u.id = e.origen_id)
                else e.inicio_tramo end as ini_pt,
           case when e.tramo >= e.ultimo then e.destino_id end as fin_id,
           case when e.tramo >= e.ultimo then (select u.punto from public.ubicaciones u where u.id = e.destino_id)
                else e.fin_tramo end as fin_pt
  ),
  r as (
    select * from public.rutas q
     where q.estado = 'aprobada' and q.activo and (p_con_vencidas or not q.trazado_vencido)
  ),
  -- Una sola ruta: mismo origen/destino, o extremos a menos de 30 km.
  directas as (
    select r.id, r.nombre, r.perfil, r.trazado, r.distancia_km, r.duracion_min, r.trazado_vencido,
           case when (x.ini_id is null or r.origen_id = x.ini_id) and (x.fin_id is null or r.destino_id = x.fin_id)
                then 'directa' else 'aproximada' end as tipo,
           array[r.id] as partes
      from x, r
     where (r.origen_id = x.ini_id
            or (x.ini_pt is not null and st_dwithin(st_startpoint(r.trazado::geometry)::geography, x.ini_pt, c_cerca))
            or (x.ini_id is null and x.ini_pt is null and p_pos is not null and st_dwithin(r.trazado, p_pos, c_pos)))
       and (r.destino_id = x.fin_id
            or (x.fin_pt is not null and st_dwithin(st_endpoint(r.trazado::geometry)::geography, x.fin_pt, c_cerca))
            or (x.fin_id is null and x.fin_pt is null and p_pos is not null and st_dwithin(r.trazado, p_pos, c_pos)))
  ),
  -- Dos rutas que se unen en una ubicación del catálogo (solo con ambos extremos conocidos).
  encadenadas as (
    select md5(r1.id::text || r2.id::text)::uuid as id,
           format('%s → %s → %s', uo.nombre, uv.nombre, ud.nombre) as nombre,
           r1.perfil,
           st_makeline(r1.trazado::geometry, r2.trazado::geometry)::geography as trazado,
           r1.distancia_km + r2.distancia_km as distancia_km,
           r1.duracion_min + r2.duracion_min as duracion_min,
           r1.trazado_vencido or r2.trazado_vencido as trazado_vencido,
           'encadenada'::text as tipo,
           array[r1.id, r2.id] as partes
      from x
      join r r1 on (r1.origen_id = x.ini_id
                    or (x.ini_pt is not null and st_dwithin(st_startpoint(r1.trazado::geometry)::geography, x.ini_pt, c_cerca)))
      join r r2 on r2.origen_id = r1.destino_id and r2.id <> r1.id and r2.destino_id <> r1.origen_id
                   and (r2.destino_id = x.fin_id
                        or (x.fin_pt is not null and st_dwithin(st_endpoint(r2.trazado::geometry)::geography, x.fin_pt, c_cerca)))
      join public.ubicaciones uo on uo.id = r1.origen_id
      join public.ubicaciones uv on uv.id = r1.destino_id
      join public.ubicaciones ud on ud.id = r2.destino_id
     where (x.ini_id is not null or x.ini_pt is not null)
       and (x.fin_id is not null or x.fin_pt is not null)
  ),
  todas as (
    select d.*, 0 as prioridad from directas d where d.tipo = 'directa'
    union all
    select d.*, 1 from directas d where d.tipo = 'aproximada'
    union all
    select k.*, 2 from encadenadas k
  )
  select t.id, t.nombre, t.perfil, t.trazado, t.distancia_km, t.duracion_min, t.trazado_vencido, t.tipo, t.partes
    from todas t
   order by t.prioridad,
            case when p_pos is not null then st_distance(t.trazado, p_pos) end nulls last,
            t.distancia_km
   limit 1;
end $$;

comment on function public.ruta_del_camion(uuid, boolean, extensions.geography) is
  'Ruta del camión: aprobada directa, aproximada (extremos a 30 km) o encadenada (dos rutas unidas). Uso interno.';
revoke execute on function public.ruta_del_camion(uuid, boolean, extensions.geography) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Mapa de la misión: ruta y avance de cada camión (misma salida que antes + tipo y partes).
-- ---------------------------------------------------------------------------
create or replace function public.ruta_mision(p_mision uuid, p_tolerancia_m numeric default 60)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_resultado jsonb;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.misiones where id = p_mision) then
    return null;
  end if;

  with camiones as (
    select a.id, a.etapa,
           case when a.ultima_lat is not null and a.ultima_lon is not null
                then st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography end as pos
      from public.asignaciones a
     where a.mision_id = p_mision and a.etapa <> 'cancelado'
  ),
  eleccion as (
    select c.id, c.etapa, c.pos, r.id as ruta_id, r.nombre, r.perfil, r.trazado, r.distancia_km,
           r.duracion_min, r.trazado_vencido, r.tipo, r.partes
      from camiones c
      left join lateral public.ruta_del_camion(c.id, true, c.pos) r on true
  ),
  avance as (
    select e.id, e.ruta_id, e.etapa, e.distancia_km,
           case when e.ruta_id is not null and e.pos is not null
                then st_linelocatepoint(e.trazado::geometry, e.pos::geometry) end as fraccion,
           case when e.ruta_id is not null and e.pos is not null
                then st_distance(e.trazado, e.pos) / 1000.0 end as fuera_km
      from eleccion e
  ),
  rutas_unicas as (
    select distinct on (e.ruta_id) e.*
      from eleccion e where e.ruta_id is not null
     order by e.ruta_id
  )
  select jsonb_build_object(
    'rutas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.ruta_id, 'nombre', r.nombre, 'perfil', r.perfil,
               'trazado_vencido', r.trazado_vencido,
               'distancia_km', r.distancia_km, 'duracion_min', r.duracion_min,
               'tipo', r.tipo, 'partes', to_jsonb(r.partes),
               'coordenadas', st_asgeojson(
                  st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
                  5)::jsonb -> 'coordinates')
             order by r.nombre)
        from rutas_unicas r), '[]'::jsonb),
    'avance', coalesce((
      select jsonb_agg(jsonb_build_object(
               'asignacion_id', a.id,
               'ruta_id', a.ruta_id,
               'recorrido_km', case when a.etapa = 'entregado' and a.ruta_id is not null then a.distancia_km
                                    when a.fraccion is not null then round(a.distancia_km * a.fraccion::numeric, 1) end,
               'restante_km', case when a.etapa = 'entregado' and a.ruta_id is not null then 0
                                   when a.fraccion is not null then round(a.distancia_km * (1 - a.fraccion::numeric), 1) end,
               'avance_pct', case when a.etapa = 'entregado' and a.ruta_id is not null then 100
                                  when a.fraccion is not null then round(100 * a.fraccion::numeric)::integer end,
               'fuera_ruta_km', case when a.fuera_km is not null then round(a.fuera_km::numeric, 1) end))
        from avance a), '[]'::jsonb)
  ) into v_resultado;
  return v_resultado;
end $$;

-- ---------------------------------------------------------------------------
-- Ruta de referencia para la alerta de desvío (sin rutas vencidas ni posición:
-- un camión desviado no «elige» otra ruta). Puede ser el id de una encadenada.
-- ---------------------------------------------------------------------------
create or replace function public.ruta_referencia_camion(p_asignacion uuid)
returns uuid language sql stable security definer
set search_path = public, extensions as $$
  select r.id from public.ruta_del_camion(p_asignacion, false, null) r
$$;

create or replace function public.fuera_de_corredor(p_asignacion uuid, p_punto extensions.geography)
returns jsonb language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_corredor integer := public.config_entero('desvio_corredor_m', 10000);
  v_ruta record;
  v_dist double precision;
  v_viajes uuid[];
  a record;
begin
  if exists (select 1 from public.ubicaciones u where u.activo and st_dwithin(u.punto, p_punto, u.radio_m)) then
    return null;
  end if;

  select r.id, r.nombre, st_distance(r.trazado, p_punto) as dist into v_ruta
    from public.ruta_del_camion(p_asignacion, false, null) r;
  if v_ruta.id is not null then
    return jsonb_build_object('fuera', v_ruta.dist > v_corredor, 'km', round((v_ruta.dist / 1000)::numeric, 1),
                              'base', 'ruta', 'ruta_id', v_ruta.id, 'ruta', v_ruta.nombre);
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
-- 0.2: no desactivar una ruta aprobada que usan camiones en viaje.
-- ---------------------------------------------------------------------------
create or replace function public.activar_ruta(p_id uuid, p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r public.rutas;
  v_en_uso integer;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden cambiar rutas.' using errcode = '42501';
  end if;
  select * into r from public.rutas where id = p_id for update;
  if r.id is null then raise exception 'La ruta no existe.' using errcode = 'P0002'; end if;
  if not p_activo and r.activo and r.estado = 'aprobada' then
    select count(*) into v_en_uso
      from public.asignaciones a
      cross join lateral public.ruta_del_camion(a.id, true, null) x
     where a.etapa not in ('entregado', 'cancelado') and r.id = any (x.partes);
    if v_en_uso > 0 then
      raise exception 'La usan % camión(es) en viaje. Calcule y apruebe la nueva ruta del trayecto: la anterior queda reemplazada sin cortar el mapa.', v_en_uso
        using errcode = '23514';
    end if;
  end if;
  if p_activo and not r.activo and r.estado = 'aprobada' and exists (
       select 1 from public.rutas o
        where o.origen_id = r.origen_id and o.destino_id = r.destino_id
          and o.estado = 'aprobada' and o.activo and o.id <> r.id) then
    update public.rutas set activo = true, estado = 'reemplazada' where id = r.id;
  else
    update public.rutas set activo = p_activo where id = r.id;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Recorrido dibujado sobre la ruta: misma función, la ruta sale de ruta_del_camion()
-- (antes buscaba el id en la tabla y no encontraba las encadenadas).
-- ---------------------------------------------------------------------------
create or replace function public.recorrido_por_tramos(p_asignacion uuid, p_desde timestamptz default null, p_tolerancia_m numeric default 25)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  c_corredor constant double precision := 300;   -- m: más cerca que esto, va por la ruta
  c_hueco constant interval := interval '10 minutes';
  c_salto constant double precision := 3000;     -- m entre dos puntos: siempre es hueco
  c_quieto constant double precision := 500;     -- m: menos que esto, una pausa larga no es hueco (estacionado)
  c_retroceso constant double precision := 500;  -- m hacia atrás por la ruta que se toleran (ruido del GPS)
  c_vel_max constant double precision := 150;    -- km/h
  v_tol double precision := greatest(coalesce(p_tolerancia_m, 25), 1) / 111320.0;
  v_ruta uuid;
  v_linea geometry;
  v_geog geography;
  v_largo double precision;
  r record;
  v_prev geometry;
  v_prev_t timestamptz;
  v_prev_f double precision;
  v_f double precision;
  v_punto geometry;
  v_d double precision;
  v_dt double precision;
  v_rechazos integer := 0;
  v_hueco boolean;
  v_tipo text;
  v_pieza geometry;
  v_tipo_actual text;
  v_piezas geometry[] := '{}';
  v_salida jsonb := '[]'::jsonb;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;

  v_ruta := public.ruta_referencia_camion(p_asignacion);
  if v_ruta is not null then
    -- Trazado algo simplificado (≈ 10 m): mismo dibujo, menos vértices para ubicar cada punto.
    select st_simplifypreservetopology(t.trazado::geometry, 0.0001) into v_linea from public.ruta_del_camion(p_asignacion, false, null) t;
    v_geog := v_linea::geography;
    v_largo := st_length(v_geog);
    if coalesce(v_largo, 0) <= 0 then
      v_linea := null;
    end if;
  end if;

  for r in
    select p.punto::geometry as g, p.capturado_en as t
      from public.posiciones p
     where p.asignacion_id = p_asignacion and not p.simulada
       and (p_desde is null or p.capturado_en >= p_desde)
     order by p.capturado_en
  loop
    v_f := case when v_linea is not null and st_dwithin(v_geog, r.g::geography, c_corredor)
                then st_linelocatepoint(v_linea, r.g) end;

    if v_prev is null then
      v_prev := case when v_f is not null then st_lineinterpolatepoint(v_linea, v_f) else r.g end;
      v_prev_t := r.t;
      v_prev_f := v_f;
      continue;
    end if;

    v_d := st_distance(v_prev::geography, r.g::geography);
    v_dt := greatest(extract(epoch from r.t - v_prev_t), 1);
    -- Punto imposible (salto a más de 150 km/h): se descarta, salvo que se repita.
    if v_d > 1000 and v_d / v_dt * 3.6 > c_vel_max and v_rechazos < 3 then
      v_rechazos := v_rechazos + 1;
      continue;
    end if;
    v_rechazos := 0;

    v_hueco := v_d > c_salto or (r.t - v_prev_t > c_hueco and v_d > c_quieto);
    if v_prev_f is not null and v_f is not null and (v_f - v_prev_f) * v_largo > -c_retroceso then
      -- Sobre la ruta: se avanza por el trazado (sin retroceder por el ruido del GPS).
      v_f := greatest(v_f, v_prev_f);
      v_tipo := case when v_hueco then 'hueco' else 'ruta' end;
      v_pieza := case when v_f > v_prev_f then st_linesubstring(v_linea, v_prev_f, v_f) end;
      v_punto := st_lineinterpolatepoint(v_linea, v_f);
    else
      v_punto := case when v_f is not null then st_lineinterpolatepoint(v_linea, v_f) else r.g end;
      v_tipo := case when v_hueco then 'hueco' else 'gps' end;
      v_pieza := case when not st_equals(v_prev, v_punto) then st_makeline(v_prev, v_punto) end;
    end if;

    if v_pieza is not null and st_npoints(v_pieza) >= 2 then
      if v_tipo_actual is distinct from v_tipo and cardinality(v_piezas) > 0 then
        v_salida := v_salida || jsonb_build_array(public.tramo_recorrido_json(v_tipo_actual, v_piezas, v_tol));
        v_piezas := '{}';
      end if;
      v_tipo_actual := v_tipo;
      v_piezas := v_piezas || v_pieza;
    end if;

    v_prev := v_punto;
    v_prev_t := r.t;
    v_prev_f := v_f;
  end loop;

  if cardinality(v_piezas) > 0 then
    v_salida := v_salida || jsonb_build_array(public.tramo_recorrido_json(v_tipo_actual, v_piezas, v_tol));
  end if;
  return v_salida;
end $$;
