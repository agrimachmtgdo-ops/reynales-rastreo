-- =============================================================================
-- M2: ruta aprobada y avance de cada camión en el mapa de la misión
-- (propuesta «mejor ruta y camiones en vivo», aprobada el 2026-11-28).
--
--  * ruta_mision(p_mision) devuelve, para cada camión de la misión, la ruta
--    aprobada que le corresponde y su avance sobre ella (km recorridos, km que
--    faltan, % y a cuántos km está de la ruta), más el trazado de esas rutas.
--  * Qué ruta le toca a cada camión:
--      - Misión sin transbordo: la ruta aprobada origen → destino de la misión.
--      - Con transbordo, tramo 1: una ruta aprobada que sale del origen de la
--        misión y termina cerca (30 km) del lugar de transbordo registrado, o
--        pasa cerca (20 km) del camión; ante varias, la más cercana al camión y
--        luego la más corta.
--      - Con transbordo, último tramo: una ruta aprobada que llega al destino de
--        la misión y empieza cerca del lugar de transbordo o pasa cerca del camión.
--      - Tramo intermedio (de 3): sin ruta.
--  * Solo lectura: no crea tablas ni cambia datos. No crea alertas de desvío
--    (eso es la entrega 4 de la Ola 2).
--
-- Reversión: supabase/revertir/20261231000100_avance_ruta.sql
-- =============================================================================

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

comment on function public.ruta_mision(uuid, numeric) is
  'M2: ruta aprobada de cada camión de la misión y su avance (km recorridos, km restantes, %, distancia a la ruta).';

revoke execute on function public.ruta_mision(uuid, numeric) from public, anon;
grant execute on function public.ruta_mision(uuid, numeric) to authenticated;
