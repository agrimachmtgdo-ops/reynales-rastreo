-- Reversión de 20270827000300_mercado_analisis_productos.sql (C0 parte B).
-- Deja el análisis como en M4b: solo harina y grano de soya, sin secciones por producto ni costo.
-- Los análisis ya guardados se conservan; se pierden solo sus columnas nuevas (productos, costo, grupo de prueba).
set search_path = public, extensions;

create or replace function public.mercado_guardar_analisis(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_semana date := (p ->> 'semana_hasta')::date;
  v_version smallint := coalesce((p ->> 'version')::smallint, 1);
  v_estado text := case when nullif(p ->> 'error', '') is not null then 'error' else 'borrador' end;
  v_actual public.mercado_analisis;
begin
  if v_semana is null then raise exception 'Falta semana_hasta.'; end if;
  if coalesce((p ->> 'prueba')::boolean, false) then
    insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
      sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida)
    values (v_semana, 'prueba', v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
      coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
      coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
      (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer)
    returning id into v_id;
    return v_id;
  end if;

  select * into v_actual from public.mercado_analisis
   where semana_hasta = v_semana and estado in ('borrador', 'revisado', 'error') for update;
  if v_actual.id is not null and v_actual.version < v_version then
    -- Una versión nueva no se guarda con error encima de un análisis útil.
    if v_estado = 'error' and v_actual.estado <> 'error' then return v_actual.id; end if;
    update public.mercado_analisis set estado = 'reemplazado', actualizado_en = now() where id = v_actual.id;
    v_actual := null;
  end if;
  if v_actual.id is not null and v_actual.estado = 'revisado' then
    return v_actual.id;
  end if;
  if v_actual.id is not null then
    update public.mercado_analisis set
      estado = v_estado, version = v_version, modelo = p ->> 'modelo', resumen = p ->> 'resumen', tendencia = p ->> 'tendencia',
      tendencia_detalle = p ->> 'tendencia_detalle', competidores = coalesce(p -> 'competidores', '[]'::jsonb),
      sugerencias = coalesce(p -> 'sugerencias', '[]'::jsonb), riesgos = coalesce(p -> 'riesgos', '[]'::jsonb),
      lecturas = coalesce(p -> 'lecturas', '{}'::jsonb), confianza = p ->> 'confianza', datos = p -> 'datos',
      error = nullif(p ->> 'error', ''), tokens_entrada = (p ->> 'tokens_entrada')::integer,
      tokens_salida = (p ->> 'tokens_salida')::integer, actualizado_en = now()
    where id = v_actual.id
    returning id into v_id;
    return v_id;
  end if;
  insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
    sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida)
  values (v_semana, v_estado, v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
    coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
    coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
    (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer)
  returning id into v_id;
  return v_id;
end
$$;
revoke all on function public.mercado_guardar_analisis(jsonb) from public, anon, authenticated;
grant execute on function public.mercado_guardar_analisis(jsonb) to service_role;

alter table public.mercado_analisis
  drop column if exists productos,
  drop column if exists costo_usd,
  drop column if exists costo_detalle,
  drop column if exists prueba_grupo;
comment on column public.mercado_analisis.version is '1 = análisis M2 (promedio con Lima y Arequipa); 2 = M4b (solo Desaguadero, comparación por lugar).';

drop function if exists public.mercado_resumen_productos(integer);

update public.mercado_subpartidas set en_analisis = false
 where subpartida in ('1202420000', '1207409000', '0713319000', '0713339100', '0713339900');
