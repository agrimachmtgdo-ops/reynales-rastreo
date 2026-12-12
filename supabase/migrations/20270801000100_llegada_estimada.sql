-- =============================================================================
-- C6 · Hora estimada de llegada donde se decide (una consulta por pantalla)
-- =============================================================================
-- La ficha de la misión calcula la llegada estimada con la posición, la ruta aprobada
-- (km que faltan), el destino y las velocidades del destino (parametros_eta). Para
-- mostrarla también en el tablero en vivo, la lista de misiones, la pantalla de
-- transbordo y la app del chofer sin una consulta por camión, esta función devuelve
-- en UNA sola llamada los datos de todos los camiones que la persona puede ver:
--
--   llegada_estimada_datos(p_misiones uuid[] default null, p_con_ruta boolean default true)
--   → { "camiones": [ { asignacion_id, mision_id, etapa, tramo, intermedio, lat, lon,
--                        ultima_senal, bloqueado, restante_km, linea_km, destino_id, destino_lat,
--                        destino_lon, destino_pais } ],
--       "eta": { "<destino_id>": parametros_eta(destino) } }
--
-- Quién ve qué (lo mismo que ya ve en su pantalla):
--  * personal: los camiones en curso (el comercial, solo los de sus clientes);
--  * operador de transbordo: los camiones de su tramo y los que le llegan (tramo anterior);
--  * chofer: solo su propio viaje (invitación activa).
-- La posición exacta (lat/lon) solo la recibe el personal y el chofer de ese camión. El operador
-- de transbordo recibe lat/lon en null (los camiones que le llegan son de otra transportista; en
-- su pantalla solo ve la hora de la última señal); para que igual tenga estimación, la base calcula
-- linea_km = distancia en línea recta al destino final × 1,25 (lo mismo que hace el panel sin ruta).
-- restante_km se mide igual que ruta_mision (ruta del camión y punto más cercano del
-- trazado). Con p_con_ruta = false no se mide (el tablero ya la tiene de rutas_en_curso).
--
-- Solo lectura. No modifica datos.
-- Reversión: supabase/revertir/20270801000100_llegada_estimada.sql
-- =============================================================================

create or replace function public.llegada_estimada_datos(p_misiones uuid[] default null, p_con_ruta boolean default true)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public', 'extensions'
as $function$
declare
  v_uid uuid := auth.uid();
  v_personal boolean;
  v_propios boolean;
  v_camiones jsonb;
  v_eta jsonb;
begin
  if v_uid is null then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  v_personal := public.es_personal();
  v_propios := v_personal and public.solo_clientes_propios();

  with visibles as (
    select a.id, a.mision_id, a.etapa, coalesce(a.tramo, 1)::smallint as tramo, a.ultima_lat, a.ultima_lon, a.ultima_senal,
           a.bloqueo_id, m.destino_id,
           (v_personal or exists (
              select 1 from public.invitaciones_chofer i
               where i.asignacion_id = a.id and i.usado_por = v_uid and not i.revocada)) as ve_posicion,
           case when a.ultima_lat is not null and a.ultima_lon is not null and d.lat is not null and d.lon is not null
                then round((st_distance(st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography,
                                        st_setsrid(st_makepoint(d.lon, d.lat), 4326)::geography) / 1000 * 1.25)::numeric, 1) end as linea_km, d.lat as destino_lat, d.lon as destino_lon, d.pais as destino_pais,
           public.ultimo_tramo(a.mision_id) as ultimo,
           case when a.ultima_lat is not null and a.ultima_lon is not null
                then st_setsrid(st_makepoint(a.ultima_lon, a.ultima_lat), 4326)::geography end as pos
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.ubicaciones d on d.id = m.destino_id
     where a.etapa not in ('entregado', 'cancelado')
       and (p_misiones is null or a.mision_id = any (p_misiones))
       and (
         (v_personal and (not v_propios or public.mision_propia(a.mision_id)))
         or (not v_personal and exists (
               select 1 from public.tramos t
                 join public.operadores_transbordo o on o.transportista_id = t.transportista_id
                where t.mision_id = a.mision_id and o.user_id = v_uid and o.activo
                  and coalesce(a.tramo, 1) in (t.numero, t.numero - 1)))
         or exists (
               select 1 from public.invitaciones_chofer i
                where i.asignacion_id = a.id and i.usado_por = v_uid and not i.revocada)
       )
  ),
  medidos as (
    select v.*,
           case when p_con_ruta and v.pos is not null and r.id is not null
                then round(r.distancia_km * (1 - st_linelocatepoint(r.trazado::geometry, v.pos::geometry)::numeric), 1) end as restante_km
      from visibles v
      left join lateral (
        select x.id, x.trazado, x.distancia_km
          from public.ruta_del_camion(v.id, true, v.pos) x
         where p_con_ruta and v.pos is not null
         limit 1) r on true
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'asignacion_id', x.id, 'mision_id', x.mision_id, 'etapa', x.etapa, 'tramo', x.tramo,
           'intermedio', x.tramo < x.ultimo,
           'lat', case when x.ve_posicion then x.ultima_lat end, 'lon', case when x.ve_posicion then x.ultima_lon end,
           'ultima_senal', x.ultima_senal,
           'bloqueado', x.bloqueo_id is not null, 'restante_km', x.restante_km,
           'linea_km', case when x.tramo < x.ultimo then null else x.linea_km end,
           'destino_id', x.destino_id, 'destino_lat', x.destino_lat, 'destino_lon', x.destino_lon, 'destino_pais', x.destino_pais)
           order by x.mision_id, x.tramo, x.id), '[]'::jsonb),
         coalesce((select jsonb_object_agg(z.destino_id, public.parametros_eta(z.destino_id))
                     from (select distinct y.destino_id from medidos y where y.destino_id is not null and y.tramo >= y.ultimo) z), '{}'::jsonb)
    into v_camiones, v_eta
    from medidos x;

  return jsonb_build_object('camiones', v_camiones, 'eta', v_eta);
end $function$;

comment on function public.llegada_estimada_datos(uuid[], boolean) is
  'C6: datos para la llegada estimada de varios camiones en una sola consulta (tablero, lista de misiones, transbordo y app del chofer).';

revoke execute on function public.llegada_estimada_datos(uuid[], boolean) from public, anon;
grant execute on function public.llegada_estimada_datos(uuid[], boolean) to authenticated;
