-- =============================================================================
-- Precisión del recorrido en el mapa (opción 2, elegida por Ronald el 2026-12-01).
--
-- recorrido_por_tramos(asignación, desde, tolerancia) devuelve el recorrido GPS
-- del camión partido en tramos, listos para dibujar:
--   [{ "tipo": "ruta" | "gps" | "hueco", "puntos": [[lat, lon], ...] }, ...]
--
--  * "ruta":  el camión iba por su ruta aprobada (a menos de 300 m). Se dibuja
--             sobre el trazado de la ruta, así la línea sigue la carretera aunque
--             haya pocos puntos o el GPS se mueva unos metros.
--  * "gps":   fuera de la ruta (o sin ruta aprobada): se dibuja con los puntos GPS.
--  * "hueco": tramo sin datos (más de 10 min sin puntos y más de 500 m, o un
--             salto de más de 3 km). El panel lo dibuja punteado; si los dos
--             extremos están sobre la ruta, va por la ruta.
--  * Se descartan los puntos imposibles (más de 150 km/h respecto del anterior y
--    más de 1 km de salto), salvo que se repitan tres veces seguidas.
--
-- estelas_en_vivo() agrega "tramos" (lo mismo, de las últimas horas) a cada
-- estela; "puntos" sigue igual para el mapa sin Google.
--
-- Solo lectura: no crea tablas ni cambia datos. Solo personal (igual que leer posiciones).
-- Reversión: supabase/revertir/20270119000100_recorrido_por_tramos.sql
-- =============================================================================

-- Une las piezas de un tramo en una línea simplificada y la devuelve en JSON.
create or replace function public.tramo_recorrido_json(p_tipo text, p_piezas extensions.geometry[], p_tol double precision)
returns jsonb
language sql immutable
set search_path = public, extensions as $$
  select jsonb_build_object('tipo', p_tipo, 'puntos', (
           select jsonb_agg(jsonb_build_array(round(st_y(d.geom)::numeric, 5), round(st_x(d.geom)::numeric, 5)) order by d.path)
             from st_dumppoints(st_simplifypreservetopology(st_makeline(p_piezas), p_tol)) d))
$$;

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

comment on function public.recorrido_por_tramos(uuid, timestamptz, numeric) is
  'Recorrido GPS de un camión en tramos para el mapa: sobre la ruta aprobada, con puntos GPS, o hueco sin datos (punteado). Solo personal.';

-- Estela del tablero: agrega los tramos (mismas horas) sin quitar los puntos de antes.
create or replace function public.estelas_en_vivo(p_horas numeric default 2, p_tolerancia_m numeric default 40)
returns jsonb
language plpgsql stable security invoker
set search_path = public, extensions as $$
declare
  v_desde timestamptz := now() - make_interval(secs => (least(greatest(coalesce(p_horas, 2), 0.25), 12) * 3600)::double precision);
  v_tol double precision := greatest(coalesce(p_tolerancia_m, 40), 1) / 111320.0;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso';
  end if;
  return coalesce((
    with lineas as (
      select p.asignacion_id, st_makeline(p.punto::geometry order by p.capturado_en) as g, count(*) as n
        from public.posiciones p
        join public.asignaciones a on a.id = p.asignacion_id
       where p.capturado_en >= v_desde
         and not p.simulada
         and a.etapa not in ('entregado', 'cancelado')
       group by p.asignacion_id
      having count(*) >= 2
    )
    select jsonb_agg(jsonb_build_object('asignacion_id', l.asignacion_id, 'puntos', (
             select jsonb_agg(jsonb_build_array(round(st_y(d.geom)::numeric, 5), round(st_x(d.geom)::numeric, 5)) order by d.path)
               from st_dumppoints(case when l.n > 2 then st_simplifypreservetopology(l.g, v_tol) else l.g end) d),
             'tramos', public.recorrido_por_tramos(l.asignacion_id, v_desde, p_tolerancia_m)))
      from lineas l
  ), '[]'::jsonb);
end $$;

revoke execute on function public.tramo_recorrido_json(text, extensions.geometry[], double precision) from public, anon;
grant execute on function public.tramo_recorrido_json(text, extensions.geometry[], double precision) to authenticated;
revoke execute on function public.recorrido_por_tramos(uuid, timestamptz, numeric) from public, anon;
grant execute on function public.recorrido_por_tramos(uuid, timestamptz, numeric) to authenticated;
