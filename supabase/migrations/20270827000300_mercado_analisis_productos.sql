-- =============================================================================
-- Precios → Mercado (C0 parte B): el análisis semanal de la IA cubre todos los productos de las dos plantas
-- (encargo C0 aprobado por Ronald el 2026-12-11).
--
--   * Maní, ajonjolí, poroto mungo, poroto negro y otros porotos entran al análisis (en_analisis = true),
--     además de harina y grano de soya.
--   * mercado_resumen_productos(p_semanas): por cada producto del análisis y en TODAS las aduanas del Perú,
--     las toneladas importadas, el precio implícito (USD/t FOB y CIF), los principales importadores, los
--     países de origen, si Bolivia aparece como origen y la aduana que sirve de punto de comparación
--     (sale de los datos de cada producto, no está fija). La IA solo lo interpreta.
--   * mercado_analisis guarda las secciones por producto, el costo estimado en USD de la consulta y, en las
--     pruebas de comparación de modelos, un identificador común para los dos resultados.
--   * Las subpartidas nuevas del encargo (torta de maní, maní preparado, maní con cáscara, aceite de sésamo,
--     galletas de maní) NO se agregan: no se pudieron confirmar en los archivos de la SUNAT (ver el PR).
--
-- Reversión: supabase/revertir/20270827000300_mercado_analisis_productos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Productos de Monteagudo en el análisis de la IA.
-- ---------------------------------------------------------------------------
update public.mercado_subpartidas set en_analisis = true
 where subpartida in ('1202420000', '1207409000', '0713319000', '0713339100', '0713339900');

-- ---------------------------------------------------------------------------
-- 2. Resumen por producto (todas las aduanas).
-- ---------------------------------------------------------------------------
create or replace function public.mercado_resumen_productos(p_semanas integer default 4)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_hasta     date;
  v_desde     date;
  v_desde_ant date;
  v_res       jsonb;
begin
  if not (public.puede_ver_mercado() or coalesce(auth.role(), '') = 'service_role') then
    return null;
  end if;
  p_semanas := greatest(1, least(coalesce(p_semanas, 4), 26));

  select max(i.fecha_numeracion) into v_hasta
    from public.mercado_importaciones i
    join public.mercado_subpartidas s on s.subpartida = i.subpartida and s.activa and s.en_analisis;
  if v_hasta is null then
    return jsonb_build_object('hay_datos', false, 'productos', '[]'::jsonb);
  end if;
  v_desde     := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);
  v_desde_ant := v_desde - 7 * p_semanas;

  with
  f as (
    select i.subpartida, i.aduana, i.anio, i.numero,
           i.fecha_numeracion >= v_desde as actual,
           coalesce(public.mercado_ruc(i.importador_ruc), upper(btrim(coalesce(i.importador, '')))) as imp_clave,
           coalesce(nullif(btrim(i.importador), ''), 'Sin nombre') as importador,
           upper(coalesce(nullif(btrim(i.pais_origen), ''), '??')) as pais,
           i.peso_neto_kg / 1000.0 as t, i.fob_usd, i.cif_usd,
           coalesce(i.fob_usd > 0 and public.mercado_precio_valido(i.subpartida, i.fob_usd / (i.peso_neto_kg / 1000.0)), false) as valido
      from public.mercado_importaciones i
      join public.mercado_subpartidas s on s.subpartida = i.subpartida and s.activa and s.en_analisis
     where i.fecha_numeracion between v_desde_ant and v_hasta
       and i.peso_neto_kg > 0
  ),
  a as (select * from f where actual),
  tot as (select subpartida, sum(t) as t from a group by subpartida),
  tot_bo as (select subpartida, sum(t) as t from a where pais = 'BO' group by subpartida),
  -- Aduana de comparación: por donde entra la mayor parte de lo boliviano; si Bolivia no aparece, la de más toneladas.
  punto as (
    select distinct on (subpartida) subpartida, aduana, con_bolivia
      from (select subpartida, aduana, true as con_bolivia, sum(t) as t from a where pais = 'BO' group by subpartida, aduana
            union all
            select subpartida, aduana, false, sum(t) from a group by subpartida, aduana) x
     order by subpartida, con_bolivia desc, t desc, aduana
  ),
  prod as (
    select s.subpartida, s.nombre, s.orden,
      jsonb_build_object(
        'subpartida', s.subpartida,
        'producto', s.nombre,
        'planta', case when s.subpartida in ('1208100000', '1201900000', '2304000000', '1507100000', '1507909000')
                       then 'Yacuiba' else 'Monteagudo' end,
        'actual', (select jsonb_build_object(
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'series_dudosas', count(*) filter (where not x.valido))
                     from a x where x.subpartida = s.subpartida),
        'anterior', (select jsonb_build_object(
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)))
                     from f x where x.subpartida = s.subpartida and not x.actual),
        'importadores', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('nombre', max(x.importador), 'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                              'origenes', jsonb_agg(distinct x.pais)) as j, sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.imp_clave order by sum(x.t) desc limit 5) q),
        'paises_origen', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('pais', x.pais, 'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                              'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))) as j,
                            sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.pais order by sum(x.t) desc limit 5) q),
        'bolivia', (select jsonb_build_object(
                     'aparece', count(*) > 0,
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'participacion_pct', round(100 * coalesce(sum(x.t), 0) / nullif(max(tt.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'importadores', count(distinct x.imp_clave))
                     from a x left join tot tt on tt.subpartida = x.subpartida
                    where x.subpartida = s.subpartida and x.pais = 'BO'),
        'aduanas', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('codigo', x.aduana, 'nombre', public.mercado_aduana_nombre(x.aduana),
                              'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'toneladas_bolivia', round(coalesce(sum(x.t) filter (where x.pais = 'BO'), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                              'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))) as j,
                            sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.aduana order by sum(x.t) desc limit 4) q),
        'punto_comparacion', (select jsonb_build_object(
                     'aduana', p.aduana, 'nombre', public.mercado_aduana_nombre(p.aduana),
                     'motivo', case when p.con_bolivia
                                    then 'Aduana por donde entra la mayor parte de lo que llega de Bolivia.'
                                    else 'Bolivia no aparece como origen: es la aduana con más toneladas.' end,
                     'fob_t', (select round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from a x where x.subpartida = s.subpartida and x.aduana = p.aduana),
                     'cif_t', (select round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from a x where x.subpartida = s.subpartida and x.aduana = p.aduana),
                     'fob_t_bolivia', (select round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from a x where x.subpartida = s.subpartida and x.aduana = p.aduana and x.pais = 'BO'))
                     from punto p where p.subpartida = s.subpartida)
      ) as j
      from public.mercado_subpartidas s
     where s.activa and s.en_analisis
  )
  select jsonb_build_object(
    'hay_datos', true,
    'semanas', p_semanas,
    'desde', v_desde,
    'hasta', v_hasta,
    'desde_anterior', v_desde_ant,
    'nota', 'Todas las aduanas del Perú. Toneladas por peso neto; precio implícito = suma del valor / toneladas, '
            'sin las series con precio fuera del rango creíble del producto (series_dudosas). '
            '"anterior" son las mismas semanas inmediatamente antes. Códigos de país ISO (BO = Bolivia).',
    'productos', coalesce((select jsonb_agg(j order by orden, subpartida) from prod), '[]'::jsonb)
  ) into v_res;
  return v_res;
end
$$;
comment on function public.mercado_resumen_productos(integer) is
  'C0: por producto del análisis de la IA y en todas las aduanas del Perú: toneladas, USD/t FOB y CIF, importadores, países de origen, presencia de Bolivia y aduana de comparación (sale de los datos).';
revoke all on function public.mercado_resumen_productos(integer) from public, anon;
grant execute on function public.mercado_resumen_productos(integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Análisis: secciones por producto, costo estimado y grupo de prueba.
-- ---------------------------------------------------------------------------
alter table public.mercado_analisis
  add column productos     jsonb not null default '[]'::jsonb,
  add column costo_usd     numeric(12, 4) check (costo_usd is null or costo_usd >= 0),
  add column costo_detalle jsonb,
  add column prueba_grupo  uuid;
comment on column public.mercado_analisis.productos is 'C0: una sección por producto (volumen, precio implícito, importadores, orígenes, Bolivia).';
comment on column public.mercado_analisis.costo_usd is 'C0: costo estimado de la consulta a la IA en USD (tokens × precio publicado del modelo).';
comment on column public.mercado_analisis.costo_detalle is 'C0: tokens por intento (incluye caché y respaldo automático) y precios usados para el costo.';
comment on column public.mercado_analisis.prueba_grupo is 'C0: une los resultados de una misma prueba de comparación de modelos.';
comment on column public.mercado_analisis.version is
  '1 = M2; 2 = M4b (solo Desaguadero, comparación por lugar); 3 = C0 (todos los productos, secciones por producto).';

create or replace function public.mercado_guardar_analisis(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_semana date := (p ->> 'semana_hasta')::date;
  v_version smallint := coalesce((p ->> 'version')::smallint, 1);
  v_estado text := case when nullif(p ->> 'error', '') is not null then 'error' else 'borrador' end;
  v_actual public.mercado_analisis;
  v_costo numeric := (p ->> 'costo_usd')::numeric;
begin
  if v_semana is null then raise exception 'Falta semana_hasta.'; end if;
  if coalesce((p ->> 'prueba')::boolean, false) then
    insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
      sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida, productos, costo_usd, costo_detalle,
      prueba_grupo)
    values (v_semana, 'prueba', v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
      coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
      coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
      (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer, coalesce(p -> 'productos', '[]'::jsonb), v_costo,
      p -> 'costo_detalle', (p ->> 'prueba_grupo')::uuid)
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
      tokens_salida = (p ->> 'tokens_salida')::integer, productos = coalesce(p -> 'productos', '[]'::jsonb),
      costo_usd = v_costo, costo_detalle = p -> 'costo_detalle', actualizado_en = now()
    where id = v_actual.id
    returning id into v_id;
    return v_id;
  end if;
  insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
    sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida, productos, costo_usd, costo_detalle)
  values (v_semana, v_estado, v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
    coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
    coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
    (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer, coalesce(p -> 'productos', '[]'::jsonb), v_costo,
    p -> 'costo_detalle')
  returning id into v_id;
  return v_id;
end
$$;
revoke all on function public.mercado_guardar_analisis(jsonb) from public, anon, authenticated;
grant execute on function public.mercado_guardar_analisis(jsonb) to service_role;
