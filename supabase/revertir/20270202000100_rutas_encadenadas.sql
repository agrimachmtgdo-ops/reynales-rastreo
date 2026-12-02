-- Reversión de la Fase 0 (0.1–0.3) de la versión 2.0: vuelven las definiciones anteriores
-- (ruta exacta por origen y destino) y se borra ruta_del_camion(). No toca datos.
set search_path = public, extensions;
create or replace function public.ruta_mision(p_mision uuid, p_tolerancia_m numeric default 60)
returns jsonb
language plpgsql stable security definer
set search_path = public, extensions as $$
declare
  v_origen uuid;
  v_destino uuid;
  v_ultimo smallint;
  v_resultado jsonb;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select origen_id, destino_id into v_origen, v_destino from public.misiones where id = p_mision;
  if not found then
    return null;
  end if;
  v_ultimo := public.ultimo_tramo(p_mision);

  with camiones as (
    select a.id, coalesce(a.tramo, 1)::smallint as tramo, a.etapa,
           case when a.ultima_lat is not null and a.ultima_lon is not null
                then st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography end as pos,
           (select t.punto_inicio from public.tramos t
             where t.mision_id = p_mision and t.numero = coalesce(a.tramo, 1)) as inicio_tramo,
           (select t.punto_inicio from public.tramos t
             where t.mision_id = p_mision and t.numero = coalesce(a.tramo, 1) + 1) as fin_tramo
      from public.asignaciones a
     where a.mision_id = p_mision and a.etapa <> 'cancelado'
  ),
  eleccion as (
    select c.*, r.id as ruta_id, r.trazado, r.distancia_km
      from camiones c
      left join lateral (
        select r.id, r.trazado, r.distancia_km
          from public.rutas r
         where r.estado = 'aprobada' and r.activo
           and (c.tramo = 1 or c.tramo = v_ultimo)
           and (c.tramo > 1 or r.origen_id = v_origen)
           and (c.tramo < v_ultimo or r.destino_id = v_destino)
           and (
             v_ultimo = 1
             or (c.fin_tramo is not null
                 and st_dwithin(st_endpoint(r.trazado::geometry)::geography, c.fin_tramo, 30000))
             or (c.inicio_tramo is not null
                 and st_dwithin(st_startpoint(r.trazado::geometry)::geography, c.inicio_tramo, 30000))
             or (c.pos is not null and st_dwithin(r.trazado, c.pos, 20000))
           )
         order by (c.pos is null), st_distance(r.trazado, c.pos), r.distancia_km
         limit 1
      ) r on true
  ),
  avance as (
    select e.id, e.ruta_id, e.etapa, e.distancia_km,
           case when e.ruta_id is not null and e.pos is not null
                then st_linelocatepoint(e.trazado::geometry, e.pos::geometry) end as fraccion,
           case when e.ruta_id is not null and e.pos is not null
                then st_distance(e.trazado, e.pos) / 1000.0 end as fuera_km
      from eleccion e
  )
  select jsonb_build_object(
    'rutas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id, 'nombre', r.nombre, 'perfil', r.perfil,
               'trazado_vencido', r.trazado_vencido,
               'distancia_km', r.distancia_km, 'duracion_min', r.duracion_min,
               'coordenadas', st_asgeojson(
                  st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
                  5)::jsonb -> 'coordinates')
             order by r.nombre)
        from public.rutas r
       where r.id in (select ruta_id from eleccion where ruta_id is not null)), '[]'::jsonb),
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

create or replace function public.activar_ruta(p_id uuid, p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare r public.rutas;
begin
  if not public.puede_editar() then
    raise exception 'Solo administración y logística pueden cambiar rutas.' using errcode = '42501';
  end if;
  select * into r from public.rutas where id = p_id for update;
  if r.id is null then raise exception 'La ruta no existe.' using errcode = 'P0002'; end if;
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
-- Borrar una ruta: solo borradores (las aprobadas o reemplazadas se desactivan).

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
    select st_simplifypreservetopology(t.trazado::geometry, 0.0001) into v_linea from public.rutas t where t.id = v_ruta;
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

drop function if exists public.ruta_del_camion(uuid, boolean, extensions.geography);
