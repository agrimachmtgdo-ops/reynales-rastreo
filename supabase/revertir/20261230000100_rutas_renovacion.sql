-- Reversión de 20261230000100_rutas_renovacion.sql
-- Quita el trabajo diario, las funciones de renovación y las columnas nuevas, y deja
-- rutas_para_mapa como en 20261229000100. No borra rutas.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'rutas-google-30-dias';
  end if;
end
$cron$;

drop function if exists public.limpiar_rutas_google(integer);
drop function if exists public.renovar_trazado_ruta(uuid, jsonb, numeric, numeric);
drop function if exists public.rutas_por_renovar(integer, integer);
drop function if exists public.rutas_para_mapa(numeric);
drop function if exists public.ruta_es_google(text);

create function public.rutas_para_mapa(p_tolerancia_m numeric default 60)
returns table (
  id uuid, nombre text, origen_id uuid, origen text, destino_id uuid, destino text,
  puntos_paso uuid[], distancia_km numeric, duracion_min integer, estado text, activo boolean,
  notas text, creado_en timestamptz, aprobada_en timestamptz, aprobada_por text, coordenadas json
) language sql stable security definer
set search_path = public, extensions as $$
  select r.id, r.nombre, r.origen_id, o.nombre, r.destino_id, d.nombre,
         r.puntos_paso, r.distancia_km, r.duracion_min, r.estado, r.activo,
         r.notas, r.creado_en, r.aprobada_en, u.nombre,
         (st_asgeojson(
            st_simplifypreservetopology(r.trazado::geometry, greatest(coalesce(p_tolerancia_m, 60), 1) / 111320.0),
            5)::json -> 'coordinates')
    from public.rutas r
    join public.ubicaciones o on o.id = r.origen_id
    join public.ubicaciones d on d.id = r.destino_id
    left join public.usuarios u on u.id = r.aprobada_por
   where public.es_personal()
   order by o.nombre, d.nombre, (r.estado = 'aprobada') desc, r.activo desc, r.creado_en desc
$$;
revoke execute on function public.rutas_para_mapa(numeric) from public, anon;
grant execute on function public.rutas_para_mapa(numeric) to authenticated;

alter table public.rutas drop column if exists trazado_vencido, drop column if exists trazado_en;
