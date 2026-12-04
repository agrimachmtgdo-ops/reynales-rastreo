-- Reversión de 20270416000100_mercado_lugar.sql (M4b).
-- Vuelve al resumen de M2 y al guardado sin versión. Borra los análisis de prueba; si una semana tiene un
-- análisis reemplazado, se recupera ese y se borra el de la versión 2. Los datos de la SUNAT y los precios quedan.
set search_path = public, extensions;

delete from public.mercado_analisis where estado = 'prueba';
delete from public.mercado_analisis a
 where a.estado in ('borrador', 'revisado', 'error')
   and exists (select 1 from public.mercado_analisis r where r.semana_hasta = a.semana_hasta and r.estado = 'reemplazado');
-- Si hay varios reemplazados de una semana, queda el más reciente.
delete from public.mercado_analisis a
 where a.estado = 'reemplazado'
   and exists (select 1 from public.mercado_analisis r where r.semana_hasta = a.semana_hasta and r.estado = 'reemplazado'
                  and (r.actualizado_en, r.id) > (a.actualizado_en, a.id));
update public.mercado_analisis
   set estado = case when revisado_por is not null or revisado_en is not null then 'revisado' else 'borrador' end
 where estado = 'reemplazado';

drop index if exists public.mercado_analisis_semana_vigente;
alter table public.mercado_analisis drop constraint mercado_analisis_estado_check;
alter table public.mercado_analisis add constraint mercado_analisis_estado_check
  check (estado in ('borrador', 'revisado', 'error'));
alter table public.mercado_analisis add constraint mercado_analisis_semana_hasta_key unique (semana_hasta);
alter table public.mercado_analisis drop column if exists version, drop column if exists lecturas;

create or replace function public.mercado_resumen(p_semanas integer default 8)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_propias  text[];
  v_umbral   numeric;
  v_ventana  integer;
  v_hasta    date;
  v_desde_v  date;
  v_desde    date;
  v_res      jsonb;
begin
  if not (public.puede_ver_mercado() or coalesce(auth.role(), '') = 'service_role') then
    return null;
  end if;

  select coalesce(array_agg(upper(btrim(x))), '{}') into v_propias
    from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x;
  v_umbral  := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'mercado_umbral_aviso'), 5);
  v_ventana := coalesce((select (valor #>> '{}')::integer from public.configuracion where clave = 'mercado_ventana_semanas'), 4);
  p_semanas := greatest(1, least(coalesce(p_semanas, 8), 26));

  select max(fecha_numeracion) into v_hasta from public.mercado_importaciones;
  if v_hasta is null then
    return jsonb_build_object('hay_datos', false);
  end if;
  -- Semanas de lunes a domingo; la ventana cuenta la semana del último dato.
  v_desde   := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);
  v_desde_v := date_trunc('week', v_hasta)::date - 7 * (v_ventana - 1);

  with
  series as (
    select s.*, date_trunc('week', s.fecha_numeracion)::date as semana,
           s.peso_neto_kg / 1000.0 as t,
           exists (select 1 from public.mercado_items i
                    where i.aduana = s.aduana and i.anio = s.anio and i.numero = s.numero
                      and upper(btrim(i.marca)) = any (v_propias)) as propia
      from public.mercado_importaciones s
     where s.fecha_numeracion between v_desde and v_hasta
  ),
  series_ok as (
    select * from series
     where t > 0 and fob_usd > 0 and fob_usd / t between 150 and 1500
  ),
  items as (
    select i.*, date_trunc('week', i.fecha_numeracion)::date as semana,
           public.mercado_toneladas(i.cantidad, i.unidad) as t,
           upper(btrim(coalesce(i.marca, 'SIN MARCA'))) as marca_n,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar_n,
           upper(btrim(coalesce(i.marca, ''))) = any (v_propias) as propia
      from public.mercado_items i
     where i.fecha_numeracion between v_desde and v_hasta
  ),
  items_ok as (
    select * from items
     where t > 0 and fob_item_usd > 0 and fob_item_usd / t between 150 and 1500
  ),
  por_semana as (
    select subpartida, semana,
           count(*) as series,
           count(distinct importador_ruc) as importadores,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / sum(t), 2) as fob_t,
           round(sum(cif_usd) / sum(t), 2) as cif_t,
           round(min(fob_usd / t), 2) as fob_t_min,
           round(max(fob_usd / t), 2) as fob_t_max,
           round(sum(t) filter (where propia), 1) as toneladas_propias
      from series_ok
     group by subpartida, semana
  ),
  mercado_semana as (   -- promedio sin la marca propia
    select subpartida, semana,
           round(sum(fob_usd) / nullif(sum(t), 0), 2) as fob_t_mercado,
           round(sum(cif_usd) / nullif(sum(t), 0), 2) as cif_t_mercado
      from series_ok where not propia
     group by subpartida, semana
  ),
  ventana as (
    select subpartida,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / nullif(sum(t), 0), 2) as fob_t,
           round(sum(cif_usd) / nullif(sum(t), 0), 2) as cif_t
      from series_ok
     where not propia and fecha_numeracion >= v_desde_v
     group by subpartida
  ),
  ventana_propia as (
    select subpartida,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / nullif(sum(t), 0), 2) as fob_t
      from series_ok
     where propia and fecha_numeracion >= v_desde_v
     group by subpartida
  ),
  marcas as (
    select subpartida, marca_n as marca, upper(btrim(coalesce(incoterm, ''))) as incoterm, lugar_n as lugar,
           bool_or(propia) as propia,
           count(*) as items,
           round(sum(t), 1) as toneladas,
           round(sum(fob_item_usd) / sum(t), 2) as precio_t,
           max(fecha_numeracion) as ultima_fecha
      from items_ok
     where fecha_numeracion >= v_desde_v
     group by subpartida, marca_n, upper(btrim(coalesce(incoterm, ''))), lugar_n
  ),
  fca_competencia as (
    select subpartida, round(sum(fob_item_usd) / nullif(sum(t), 0), 2) as precio_t, round(sum(t), 1) as toneladas
      from items_ok
     where not propia and upper(btrim(coalesce(incoterm, ''))) = 'FCA' and fecha_numeracion >= v_desde_v
     group by subpartida
  ),
  importadores as (
    select subpartida, importador, importador_ruc,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / sum(t), 2) as fob_t,
           row_number() over (partition by subpartida order by sum(t) desc) as n
      from series_ok
     where fecha_numeracion >= v_desde_v
     group by subpartida, importador, importador_ruc
  ),
  nuestros as (
    select ms.subpartida, p.nombre as producto, r.incoterm, r.precio_lista, r.precio_piso, r.vigente_desde
      from public.mercado_subpartidas ms
      join public.productos p on p.id = ms.producto_id
      join lateral (
        select distinct on (pr.incoterm) pr.*
          from public.precios_referencia pr
         where pr.producto_id = ms.producto_id
           and pr.vigente_desde <= (now() at time zone 'America/La_Paz')::date
           and (pr.vigente_hasta is null or pr.vigente_hasta >= (now() at time zone 'America/La_Paz')::date)
         order by pr.incoterm, pr.vigente_desde desc
      ) r on true
  ),
  comparacion as (
    -- CPT Desaguadero ↔ CIF de mercado; FOB ↔ FOB de mercado; FCA ↔ FCA de la competencia.
    select n.subpartida, n.producto, n.incoterm,
           coalesce(n.precio_lista, n.precio_piso) as nuestro_precio,
           case n.incoterm when 'CPT' then 'CIF de mercado (Desaguadero)'
                           when 'FOB' then 'FOB de mercado'
                           when 'FCA' then 'FCA de la competencia' end as frente_a,
           case n.incoterm when 'CPT' then v.cif_t
                           when 'FOB' then v.fob_t
                           when 'FCA' then f.precio_t end as mercado
      from nuestros n
      left join ventana v on v.subpartida = n.subpartida
      left join fca_competencia f on f.subpartida = n.subpartida
     where n.incoterm in ('CPT', 'FOB', 'FCA')
  )
  select jsonb_build_object(
    'hay_datos', true,
    'desde', v_desde,
    'hasta', v_hasta,
    'ventana_desde', v_desde_v,
    'parametros', jsonb_build_object('semanas', p_semanas, 'ventana_semanas', v_ventana, 'umbral_aviso', v_umbral,
                                     'marcas_propias', to_jsonb(v_propias)),
    'subpartidas', coalesce((select jsonb_agg(jsonb_build_object('subpartida', subpartida, 'nombre', nombre,
                              'producto_id', producto_id) order by orden)
                               from public.mercado_subpartidas where activa), '[]'::jsonb),
    'semanas', coalesce((select jsonb_agg(to_jsonb(ps) || jsonb_build_object(
                           'fob_t_mercado', ms.fob_t_mercado, 'cif_t_mercado', ms.cif_t_mercado)
                           order by ps.subpartida, ps.semana)
                          from por_semana ps
                          left join mercado_semana ms using (subpartida, semana)), '[]'::jsonb),
    'ventana', coalesce((select jsonb_agg(jsonb_build_object('subpartida', v.subpartida, 'toneladas', v.toneladas,
                           'fob_t', v.fob_t, 'cif_t', v.cif_t,
                           'fca_competencia_t', f.precio_t, 'fca_competencia_toneladas', f.toneladas,
                           'propia_toneladas', vp.toneladas, 'propia_fob_t', vp.fob_t))
                          from ventana v
                          left join fca_competencia f using (subpartida)
                          left join ventana_propia vp using (subpartida)), '[]'::jsonb),
    'marcas', coalesce((select jsonb_agg(to_jsonb(m) order by m.subpartida, m.toneladas desc) from marcas m), '[]'::jsonb),
    'importadores', coalesce((select jsonb_agg(jsonb_build_object('subpartida', subpartida, 'importador', importador,
                                'ruc', importador_ruc, 'toneladas', toneladas, 'fob_t', fob_t) order by subpartida, n)
                               from importadores where n <= 10), '[]'::jsonb),
    'comparacion', coalesce((select jsonb_agg(jsonb_build_object(
                               'subpartida', c.subpartida, 'producto', c.producto, 'incoterm', c.incoterm,
                               'nuestro_precio', c.nuestro_precio, 'frente_a', c.frente_a, 'mercado', c.mercado,
                               'diferencia_pct', case when c.mercado > 0
                                 then round((c.nuestro_precio - c.mercado) / c.mercado * 100, 1) end,
                               'aviso', coalesce(abs((c.nuestro_precio - c.mercado) / nullif(c.mercado, 0) * 100) > v_umbral, false))
                               order by c.subpartida, c.incoterm)
                              from comparacion c), '[]'::jsonb),
    'dudosos', jsonb_build_object(
      'series', (select count(*) from series s where not exists (select 1 from series_ok o
                  where o.aduana = s.aduana and o.anio = s.anio and o.numero = s.numero and o.serie = s.serie)),
      'items', (select count(*) from items) - (select count(*) from items_ok))
  ) into v_res;
  return v_res;
end
$$;
comment on function public.mercado_resumen(integer) is
  'Indicadores de mercado (SUNAT) y comparación con nuestros precios vigentes. Administración, gerencia, comercial y la función de análisis.';
revoke all on function public.mercado_resumen(integer) from public, anon;
grant execute on function public.mercado_resumen(integer) to authenticated, service_role;


create or replace function public.mercado_guardar_analisis(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_semana date := (p ->> 'semana_hasta')::date;
begin
  if v_semana is null then raise exception 'Falta semana_hasta.'; end if;
  if exists (select 1 from public.mercado_analisis where semana_hasta = v_semana and estado = 'revisado') then
    return (select id from public.mercado_analisis where semana_hasta = v_semana);
  end if;
  insert into public.mercado_analisis as a (
    semana_hasta, estado, modelo, resumen, tendencia, tendencia_detalle, competidores, sugerencias, riesgos,
    confianza, datos, error, tokens_entrada, tokens_salida)
  values (
    v_semana,
    case when p ? 'error' and nullif(p ->> 'error', '') is not null then 'error' else 'borrador' end,
    p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
    coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb),
    coalesce(p -> 'riesgos', '[]'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
    (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer)
  on conflict (semana_hasta) do update set
    estado = excluded.estado, modelo = excluded.modelo, resumen = excluded.resumen, tendencia = excluded.tendencia,
    tendencia_detalle = excluded.tendencia_detalle, competidores = excluded.competidores,
    sugerencias = excluded.sugerencias, riesgos = excluded.riesgos, confianza = excluded.confianza,
    datos = excluded.datos, error = excluded.error, tokens_entrada = excluded.tokens_entrada,
    tokens_salida = excluded.tokens_salida, actualizado_en = now()
  returning a.id into v_id;
  return v_id;
end
$$;
revoke all on function public.mercado_guardar_analisis(jsonb) from public, anon, authenticated;
grant execute on function public.mercado_guardar_analisis(jsonb) to service_role;

drop function if exists public.mercado_flete_t(uuid, uuid, date);
drop function if exists public.mercado_norm(text);
delete from public.configuracion where clave in ('mercado_atipico_pct', 'mercado_toneladas_camion');
