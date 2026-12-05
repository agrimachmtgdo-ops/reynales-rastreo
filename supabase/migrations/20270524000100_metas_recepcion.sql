-- =============================================================================
-- RR1 · Metas de los reportes de recepciones de planta (soya y aditivos).
--
--  * configuracion: cuatro claves nuevas con los valores aprobados por Ronald (2026-12-05):
--      meta_recepcion_grado        97   (grado promedio ponderado por neto, mínimo)
--      meta_recepcion_rechazos_pct  2   (% de camiones rechazados, máximo)
--      meta_recepcion_condicion_pct 5   (% de camiones aceptados con condición, máximo)
--      meta_recepcion_planta_min   45   (mediana de minutos en planta, entrada → salida, máximo)
--  * metas_recepcion(): las cuatro metas, para el personal.
--  * fijar_metas_recepcion(...): solo el administrador.
--
-- No borra ni modifica datos existentes. No agrega tablas ni columnas.
-- Reversión: supabase/revertir/20270524000100_metas_recepcion.sql
-- =============================================================================
set search_path = public, extensions;

insert into public.configuracion (clave, valor) values
  ('meta_recepcion_grado', '97'),
  ('meta_recepcion_rechazos_pct', '2'),
  ('meta_recepcion_condicion_pct', '5'),
  ('meta_recepcion_planta_min', '45')
on conflict (clave) do nothing;

create or replace function public.metas_recepcion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  function_result jsonb;
begin
  if not public.es_personal() then
    raise exception 'Solo el personal ve las metas.' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'grado', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_recepcion_grado'), 97),
    'rechazos_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_recepcion_rechazos_pct'), 2),
    'condicion_pct', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_recepcion_condicion_pct'), 5),
    'planta_min', coalesce(max((valor #>> '{}')::numeric) filter (where clave = 'meta_recepcion_planta_min'), 45))
    into function_result
    from public.configuracion
   where clave like 'meta_recepcion_%';
  return function_result;
end $$;

create or replace function public.fijar_metas_recepcion(
  p_grado numeric, p_rechazos numeric, p_condicion numeric, p_planta_min numeric
) returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador cambia las metas de recepción.' using errcode = '42501';
  end if;
  if p_grado is null or p_rechazos is null or p_condicion is null or p_planta_min is null then
    raise exception 'Complete las cuatro metas de recepción.';
  end if;
  if p_grado < 50 or p_grado > 100 then
    raise exception 'La meta de grado promedio debe estar entre 50 y 100.';
  end if;
  if p_rechazos < 0 or p_rechazos > 100 or p_condicion < 0 or p_condicion > 100 then
    raise exception 'Las metas de rechazos y de aceptados con condición deben estar entre 0 y 100 %%.';
  end if;
  if p_planta_min < 5 or p_planta_min > 1440 then
    raise exception 'La meta de tiempo en planta debe estar entre 5 y 1.440 minutos.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values
    ('meta_recepcion_grado', to_jsonb(p_grado), now()),
    ('meta_recepcion_rechazos_pct', to_jsonb(p_rechazos), now()),
    ('meta_recepcion_condicion_pct', to_jsonb(p_condicion), now()),
    ('meta_recepcion_planta_min', to_jsonb(p_planta_min), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

revoke execute on function public.metas_recepcion(),
  public.fijar_metas_recepcion(numeric, numeric, numeric, numeric) from public, anon;
grant execute on function public.metas_recepcion(),
  public.fijar_metas_recepcion(numeric, numeric, numeric, numeric) to authenticated;
