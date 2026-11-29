-- G1: rutas calculadas con Google Routes — renovación y límite de 30 días.
--
-- Las condiciones de Google Maps Platform (Routes API, secc. 19.3) permiten guardar
-- las coordenadas de una ruta como máximo 30 días seguidos. Por eso:
--  * cada ruta guarda cuándo se obtuvo su trazado (trazado_en);
--  * la función «calcular-ruta» en modo «renovar» vuelve a pedir a Google las rutas
--    APROBADAS con más de 25 días, con los mismos puntos (renovar_trazado_ruta);
--  * limpiar_rutas_google() borra los borradores y rutas reemplazadas de Google con
--    más de 30 días y, si una aprobada no se pudo renovar a tiempo, cambia su trazado
--    por una línea recta entre sus puntos del catálogo (trazado_vencido = true), hasta
--    que logística la recalcule;
--  * un trabajo diario de pg_cron (03:00 La Paz) ejecuta ambas cosas.
--
-- Las rutas de OpenRouteService (perfil «driving-*») no tienen ese límite y no cambian.
-- Reversión: supabase/revertir/20261230000100_rutas_renovacion.sql

alter table public.rutas
  add column if not exists trazado_en timestamptz not null default now(),
  add column if not exists trazado_vencido boolean not null default false;

comment on column public.rutas.trazado_en is 'Cuándo se obtuvo el trazado (para el límite de 30 días de Google).';
comment on column public.rutas.trazado_vencido is 'El trazado de Google venció sin renovarse: se muestra una línea recta entre los puntos.';

update public.rutas set trazado_en = creado_en where trazado_en > creado_en;

/** ¿La ruta viene de Google (y por tanto tiene límite de 30 días)? */
create or replace function public.ruta_es_google(p_perfil text)
returns boolean language sql immutable as $$ select coalesce(p_perfil, '') like 'google%' $$;

-- ---------------------------------------------------------------------------
-- Rutas aprobadas de Google que toca renovar, con sus coordenadas en orden
-- origen → pasos → destino. Solo la usa la función «calcular-ruta» (service_role).
-- ---------------------------------------------------------------------------
create or replace function public.rutas_por_renovar(p_dias integer default 25, p_limite integer default 20)
returns table (id uuid, coordenadas json)
language sql stable security definer
set search_path = public as $$
  select r.id,
         (select json_agg(json_build_array(u.lon, u.lat) order by p.n)
            from unnest(array[r.origen_id] || r.puntos_paso || array[r.destino_id]) with ordinality as p(uid, n)
            join public.ubicaciones u on u.id = p.uid)
    from public.rutas r
   where public.ruta_es_google(r.perfil)
     and r.estado = 'aprobada'
     and r.trazado_en < now() - make_interval(days => greatest(coalesce(p_dias, 25), 1))
   order by r.trazado_en
   limit greatest(coalesce(p_limite, 20), 1)
$$;

-- ---------------------------------------------------------------------------
-- Reemplaza el trazado de una ruta por uno recién calculado (mismos puntos).
-- ---------------------------------------------------------------------------
create or replace function public.renovar_trazado_ruta(
  p_id uuid,
  p_coordenadas jsonb,
  p_distancia_m numeric,
  p_duracion_s numeric
) returns void language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_linea extensions.geometry;
begin
  if jsonb_typeof(p_coordenadas) <> 'array' or jsonb_array_length(p_coordenadas) < 2
     or jsonb_array_length(p_coordenadas) > 50000 then
    raise exception 'La ruta no tiene un número válido de puntos.' using errcode = '23514';
  end if;
  begin
    select st_setsrid(st_makeline(array_agg(st_makepoint((c ->> 0)::float8, (c ->> 1)::float8) order by n)), 4326)
      into v_linea
      from jsonb_array_elements(p_coordenadas) with ordinality as t(c, n);
  exception when others then
    raise exception 'Las coordenadas de la ruta no tienen el formato esperado.' using errcode = '23514';
  end;
  if v_linea is null or not st_within(v_linea, st_makeenvelope(-82, -56, -34, 13, 4326)) then
    raise exception 'Las coordenadas de la ruta están fuera de la región esperada.' using errcode = '23514';
  end if;
  if p_distancia_m is null or p_distancia_m <= 0 or p_duracion_s is null or p_duracion_s <= 0 then
    raise exception 'La ruta no trae distancia o duración.' using errcode = '23514';
  end if;

  update public.rutas
     set trazado = v_linea::extensions.geography,
         distancia_km = greatest(round(p_distancia_m / 1000.0, 1), 0.1),
         duracion_min = greatest(round(p_duracion_s / 60.0)::integer, 1),
         trazado_en = now(),
         trazado_vencido = false,
         actualizado_en = now()
   where id = p_id;
  if not found then
    raise exception 'La ruta no existe.' using errcode = '23503';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Límite de 30 días para lo que vino de Google.
-- ---------------------------------------------------------------------------
create or replace function public.limpiar_rutas_google(p_dias integer default 30)
returns table (borradas integer, vencidas integer)
language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_limite timestamptz := now() - make_interval(days => greatest(coalesce(p_dias, 30), 1));
  v_borradas integer;
  v_vencidas integer;
begin
  delete from public.rutas
   where public.ruta_es_google(perfil)
     and estado in ('borrador', 'reemplazada')
     and trazado_en < v_limite;
  get diagnostics v_borradas = row_count;

  -- Aprobadas sin renovar: línea recta entre sus puntos del catálogo (ya no es contenido de Google).
  update public.rutas r
     set trazado = (
           select st_setsrid(st_makeline(array_agg(st_makepoint(u.lon, u.lat) order by p.n)), 4326)::extensions.geography
             from unnest(array[r.origen_id] || r.puntos_paso || array[r.destino_id]) with ordinality as p(uid, n)
             join public.ubicaciones u on u.id = p.uid),
         trazado_vencido = true,
         trazado_en = now(),
         actualizado_en = now()
   where public.ruta_es_google(r.perfil)
     and r.estado = 'aprobada'
     and not r.trazado_vencido
     and r.trazado_en < v_limite;
  get diagnostics v_vencidas = row_count;

  return query select v_borradas, v_vencidas;
end $$;

-- ---------------------------------------------------------------------------
-- rutas_para_mapa: agrega perfil y trazado_vencido (cambia el tipo devuelto).
-- ---------------------------------------------------------------------------
drop function if exists public.rutas_para_mapa(numeric);
create function public.rutas_para_mapa(p_tolerancia_m numeric default 60)
returns table (
  id uuid, nombre text, origen_id uuid, origen text, destino_id uuid, destino text,
  puntos_paso uuid[], distancia_km numeric, duracion_min integer, estado text, activo boolean,
  notas text, creado_en timestamptz, aprobada_en timestamptz, aprobada_por text, coordenadas json,
  perfil text, trazado_vencido boolean
) language sql stable security definer
set search_path = public, extensions as $$
  select r.id, r.nombre, r.origen_id, o.nombre, r.destino_id, d.nombre,
         r.puntos_paso, r.distancia_km, r.duracion_min, r.estado, r.activo,
         r.notas, r.creado_en, r.aprobada_en, u.nombre,
         (st_asgeojson(
            st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
            5)::json -> 'coordinates'),
         r.perfil, r.trazado_vencido
    from public.rutas r
    join public.ubicaciones o on o.id = r.origen_id
    join public.ubicaciones d on d.id = r.destino_id
    left join public.usuarios u on u.id = r.aprobada_por
   where public.es_personal()
   order by o.nombre, d.nombre, (r.estado = 'aprobada') desc, r.activo desc, r.creado_en desc
$$;

revoke execute on function
  public.rutas_por_renovar(integer, integer),
  public.renovar_trazado_ruta(uuid, jsonb, numeric, numeric),
  public.limpiar_rutas_google(integer),
  public.rutas_para_mapa(numeric)
  from public, anon, authenticated;
grant execute on function
  public.rutas_por_renovar(integer, integer),
  public.renovar_trazado_ruta(uuid, jsonb, numeric, numeric),
  public.limpiar_rutas_google(integer)
  to service_role;
grant execute on function public.rutas_para_mapa(numeric) to authenticated;

-- ---------------------------------------------------------------------------
-- Trabajo diario (solo donde existen pg_cron y pg_net, es decir, en Supabase).
-- 07:00 UTC = 03:00 en La Paz. Primero limpia; luego pide la renovación a la
-- función (que solo renueva lo que tiene más de 25 días: no hace nada si no toca).
-- ---------------------------------------------------------------------------
do $cron$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron')
     and exists (select 1 from pg_available_extensions where name = 'pg_net') then
    create extension if not exists pg_cron;
    create extension if not exists pg_net;
    perform cron.unschedule(jobid) from cron.job where jobname = 'rutas-google-30-dias';
    perform cron.schedule(
      'rutas-google-30-dias',
      '0 7 * * *',
      $job$
        select public.limpiar_rutas_google();
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/calcular-ruta',
          headers := '{"Content-Type": "application/json"}'::jsonb,
          body := '{"modo": "renovar"}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$
    );
  end if;
end
$cron$;
