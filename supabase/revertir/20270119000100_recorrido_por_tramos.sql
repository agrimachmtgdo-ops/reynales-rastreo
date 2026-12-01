-- Reversión del recorrido por tramos: quita las funciones nuevas y deja la estela como antes.
drop function if exists public.recorrido_por_tramos(uuid, timestamptz, numeric);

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
               from st_dumppoints(case when l.n > 2 then st_simplifypreservetopology(l.g, v_tol) else l.g end) d)))
      from lineas l
  ), '[]'::jsonb);
end $$;

drop function if exists public.tramo_recorrido_json(text, extensions.geometry[], double precision);
