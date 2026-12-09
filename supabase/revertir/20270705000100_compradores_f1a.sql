-- Reversión de 20270705000100_compradores_f1a.sql
-- Vuelve a leer solo la aduana de Desaguadero (262) y borra lo guardado de otras aduanas, las oportunidades
-- y los borradores de la IA. No toca prospectos ni tareas ya creados desde Compradores.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
end
$cron$;

drop function if exists public.mercado_oportunidad_descartar(uuid);
drop function if exists public.mercado_oportunidad_tarea(uuid, timestamptz, uuid);
drop function if exists public.mercado_crear_prospecto(text, text, uuid);
drop function if exists public.mercado_comprador(text, text, integer);
drop function if exists public.mercado_compradores(text, text, integer);

create or replace function public.mercado_terminar_carga_inicial()
returns void language plpgsql security definer
set search_path = public as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
end $$;

drop function if exists public.mercado_detectar_oportunidades();
drop function if exists public.mercado_compradores_hasta(text, text);
drop function if exists public.mercado_compradores_filas(text, text, date, date);
drop table if exists public.mercado_comprador_borradores;
drop table if exists public.mercado_oportunidades;
delete from public.configuracion where clave = 'compradores_reglas';
drop index if exists public.mercado_importaciones_ruc;

delete from public.mercado_items where aduana <> '262';
delete from public.mercado_importaciones where aduana <> '262';
-- Solo cambia el valor: los archivos ya leídos no se vuelven a leer.
update public.configuracion set valor = '["262"]'::jsonb where clave = 'mercado_aduanas';

create or replace function public.mercado_parametros()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'subpartidas', coalesce((select jsonb_agg(subpartida order by orden) from public.mercado_subpartidas where activa), '[]'::jsonb),
    'aduanas', coalesce((select valor from public.configuracion where clave = 'mercado_aduanas'), '["262"]'::jsonb),
    'leidos', coalesce((select jsonb_agg(distinct archivo) from public.mercado_lecturas where ok and archivo is not null), '[]'::jsonb)
  )
$$;

drop function if exists public.mercado_aduana_nombre(text);
drop function if exists public.mercado_ruc(text);

-- mercado_resumen como en 20270416000100_mercado_lugar.sql.
create or replace function public.mercado_resumen(p_semanas integer default 8)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_propias  text[];
  v_umbral   numeric;
  v_ventana  integer;
  v_atipico  numeric;
  v_hasta    date;
  v_desde_v  date;
  v_desde    date;
  v_hoy      date := (now() at time zone 'America/La_Paz')::date;
  v_frontera uuid := public.lugar_precio_habitual('FOB');
  v_res      jsonb;
begin
  if not (public.puede_ver_mercado() or coalesce(auth.role(), '') = 'service_role') then
    return null;
  end if;

  select coalesce(array_agg(upper(btrim(x))), '{}') into v_propias
    from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x;
  v_umbral  := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'mercado_umbral_aviso'), 5);
  v_ventana := coalesce((select (valor #>> '{}')::integer from public.configuracion where clave = 'mercado_ventana_semanas'), 4);
  v_atipico := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'mercado_atipico_pct'), 20);
  p_semanas := greatest(1, least(coalesce(p_semanas, 8), 26));

  select max(fecha_numeracion) into v_hasta from public.mercado_importaciones;
  if v_hasta is null then
    return jsonb_build_object('hay_datos', false);
  end if;
  v_desde   := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);
  v_desde_v := date_trunc('week', v_hasta)::date - 7 * (v_ventana - 1);

  with
  items as (
    select i.*, date_trunc('week', i.fecha_numeracion)::date as semana,
           public.mercado_toneladas(i.cantidad, i.unidad) as t,
           upper(btrim(coalesce(i.marca, 'SIN MARCA'))) as marca_n,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar_n,
           upper(btrim(coalesce(i.incoterm, ''))) as inc,
           upper(btrim(coalesce(i.marca, ''))) = any (v_propias) as propia
      from public.mercado_items i
     where i.fecha_numeracion between v_desde and v_hasta
  ),
  -- Por declaración: marca propia, entrega en otra ciudad del Perú (Incoterm de destino fuera de Desaguadero).
  decl as (
    select aduana, anio, numero, subpartida,
           bool_or(propia) as propia,
           bool_or(inc in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') and lugar_n not like '%DESAGUADERO%') as fuera
      from items
     group by aduana, anio, numero, subpartida
  ),
  series as (
    select s.*, date_trunc('week', s.fecha_numeracion)::date as semana,
           s.peso_neto_kg / 1000.0 as t,
           coalesce(d.propia, false) as propia,
           coalesce(d.fuera, false) as fuera,
           exists (select 1 from items i
                    where i.aduana = s.aduana and i.anio = s.anio and i.numero = s.numero and i.subpartida = s.subpartida
                      and length(public.mercado_norm(i.marca)) >= 4 and public.mercado_norm(i.marca) <> 'SINMARCA'
                      and position(public.mercado_norm(i.marca) in public.mercado_norm(s.importador)) > 0) as marca_importador
      from public.mercado_importaciones s
      left join decl d on d.aduana = s.aduana and d.anio = s.anio and d.numero = s.numero and d.subpartida = s.subpartida
     where s.fecha_numeracion between v_desde and v_hasta
  ),
  clasif0 as (
    select s.*,
           case when s.t > 0 and s.fob_usd > 0 and s.fob_usd / s.t between 150 and 1500 then s.fob_usd / s.t end as fob_t1,
           case when s.t > 0 and s.cif_usd > 0 then s.cif_usd / s.t end as cif_t1,
           case
             when not (s.t > 0 and s.fob_usd > 0 and s.fob_usd / s.t between 150 and 1500) then 'dudoso'
             when s.propia then 'reynales'
             when s.fuera then 'otro_destino'
             when s.marca_importador then 'marca_importador'
             else 'competencia' end as grupo0
      from series s
  ),
  medianas as (
    select subpartida, percentile_cont(0.5) within group (order by fob_t1) as med
      from clasif0 where grupo0 = 'competencia' group by subpartida
  ),
  clasif as (
    select c.*,
           case when c.grupo0 = 'competencia' and m.med > 0 and abs(c.fob_t1 / m.med - 1) * 100 > v_atipico then 'atipico'
                else c.grupo0 end as grupo
      from clasif0 c left join medianas m using (subpartida)
  ),
  en_ventana as (select * from clasif where fecha_numeracion >= v_desde_v),
  est as (
    select subpartida, grupo,
           count(*) as series,
           count(distinct (aduana, anio, numero)) as declaraciones,
           count(distinct importador_ruc) as importadores,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / nullif(sum(t), 0), 2) as fob_prom,
           round(sum(cif_usd) / nullif(sum(t), 0), 2) as cif_prom,
           round((percentile_cont(0.5) within group (order by fob_t1))::numeric, 2) as fob_mediana,
           round((percentile_cont(0.5) within group (order by cif_t1))::numeric, 2) as cif_mediana,
           round(min(fob_t1), 2) as fob_min, round(max(fob_t1), 2) as fob_max,
           round(min(cif_t1), 2) as cif_min, round(max(cif_t1), 2) as cif_max,
           round((percentile_cont(0.10) within group (order by fob_t1))::numeric, 2) as fob_p10,
           round((percentile_cont(0.25) within group (order by fob_t1))::numeric, 2) as fob_p25,
           round((percentile_cont(0.75) within group (order by fob_t1))::numeric, 2) as fob_p75,
           round((percentile_cont(0.90) within group (order by fob_t1))::numeric, 2) as fob_p90,
           round((percentile_cont(0.10) within group (order by cif_t1))::numeric, 2) as cif_p10,
           round((percentile_cont(0.25) within group (order by cif_t1))::numeric, 2) as cif_p25,
           round((percentile_cont(0.75) within group (order by cif_t1))::numeric, 2) as cif_p75,
           round((percentile_cont(0.90) within group (order by cif_t1))::numeric, 2) as cif_p90,
           round((sum(cif_usd) - sum(fob_usd)) / nullif(sum(t), 0), 2) as cif_menos_fob
      from en_ventana
     where grupo in ('competencia', 'reynales')
     group by subpartida, grupo
  ),
  exclusiones as (
    select subpartida, grupo as motivo,
           count(*) as series, count(distinct (aduana, anio, numero)) as declaraciones, round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / nullif(sum(t), 0), 2) as fob_prom,
           (select string_agg(x, ', ') from (select distinct e2.importador as x from en_ventana e2
              where e2.subpartida = e.subpartida and e2.grupo = e.grupo order by 1 limit 5) z) as importadores
      from en_ventana e
     where grupo not in ('competencia', 'reynales')
     group by subpartida, grupo
  ),
  por_semana as (
    select subpartida, semana,
           count(*) filter (where grupo <> 'dudoso') as series,
           count(distinct importador_ruc) filter (where grupo <> 'dudoso') as importadores,
           round(sum(t) filter (where grupo <> 'dudoso'), 1) as toneladas,
           round(sum(fob_usd) filter (where grupo <> 'dudoso') / nullif(sum(t) filter (where grupo <> 'dudoso'), 0), 2) as fob_t,
           round(sum(cif_usd) filter (where grupo <> 'dudoso') / nullif(sum(t) filter (where grupo <> 'dudoso'), 0), 2) as cif_t,
           round(sum(fob_usd) filter (where grupo = 'competencia') / nullif(sum(t) filter (where grupo = 'competencia'), 0), 2) as fob_t_mercado,
           round(sum(cif_usd) filter (where grupo = 'competencia') / nullif(sum(t) filter (where grupo = 'competencia'), 0), 2) as cif_t_mercado,
           round(sum(t) filter (where grupo = 'competencia'), 1) as toneladas_mercado,
           round(sum(t) filter (where grupo = 'reynales'), 1) as toneladas_propias,
           round(sum(fob_usd) filter (where grupo = 'reynales') / nullif(sum(t) filter (where grupo = 'reynales'), 0), 2) as fob_t_propia
      from clasif
     group by subpartida, semana
  ),
  -- Tendencia: FOB de la competencia de la última semana con datos frente al promedio de las anteriores de la ventana.
  tend as (
    select ps.subpartida,
           (array_agg(ps.semana order by ps.semana desc))[1] as ultima_semana,
           (array_agg(ps.fob_t_mercado order by ps.semana desc))[1] as fob_ultima,
           round(avg(ps.fob_t_mercado) filter (where ps.semana < (select max(p2.semana) from por_semana p2
                   where p2.subpartida = ps.subpartida and p2.fob_t_mercado is not null)), 2) as fob_anteriores
      from por_semana ps
     where ps.semana >= v_desde_v and ps.fob_t_mercado is not null
     group by ps.subpartida
  ),
  -- Marcas: la marca identifica al exportador. El precio es el FOB de la SUNAT (puesto en frontera);
  -- el Incoterm y el lugar son los de la factura.
  items_clasif as (
    select i.*,
           case
             when not (i.t > 0 and i.fob_item_usd > 0 and i.fob_item_usd / i.t between 150 and 1500) then 'dudoso'
             when i.propia then 'reynales'
             when coalesce(d.fuera, false) then 'otro_destino'
             when exists (select 1 from series s where s.aduana = i.aduana and s.anio = i.anio and s.numero = i.numero
                            and s.subpartida = i.subpartida and s.marca_importador) then 'marca_importador'
             when m.med > 0 and abs((i.fob_item_usd / i.t) / m.med - 1) * 100 > v_atipico then 'atipico'
             else 'competencia' end as grupo
      from items i
      left join decl d on d.aduana = i.aduana and d.anio = i.anio and d.numero = i.numero and d.subpartida = i.subpartida
      left join medianas m on m.subpartida = i.subpartida
     where i.fecha_numeracion >= v_desde_v
  ),
  marcas as (
    select subpartida, marca_n as marca, inc as incoterm, lugar_n as lugar, grupo,
           grupo = 'reynales' as propia,
           count(*) as items,
           round(sum(t), 1) as toneladas,
           round(sum(fob_item_usd) / sum(t), 2) as precio_t,
           max(fecha_numeracion) as ultima_fecha
      from items_clasif
     where grupo <> 'dudoso'
     group by subpartida, marca_n, inc, lugar_n, grupo
  ),
  importadores as (
    select subpartida, importador, importador_ruc,
           round(sum(t), 1) as toneladas,
           round(sum(fob_usd) / sum(t), 2) as fob_t,
           row_number() over (partition by subpartida order by sum(t) desc) as n
      from en_ventana
     where grupo <> 'dudoso'
     group by subpartida, importador, importador_ruc
  ),
  nuestros as (
    select distinct on (ms.subpartida, pr.incoterm, pr.lugar_id)
           ms.subpartida, p.nombre as producto, pr.incoterm, pr.lugar_id, u.nombre as lugar, u.pais, u.tipo,
           pr.precio_lista, pr.precio_piso
      from public.mercado_subpartidas ms
      join public.productos p on p.id = ms.producto_id
      join public.precios_referencia pr on pr.producto_id = ms.producto_id
           and pr.vigente_desde <= v_hoy and (pr.vigente_hasta is null or pr.vigente_hasta >= v_hoy)
      join public.ubicaciones u on u.id = pr.lugar_id
     order by ms.subpartida, pr.incoterm, pr.lugar_id, pr.vigente_desde desc
  ),
  comp0 as (
    select n.*,
           coalesce(n.precio_lista, n.precio_piso) as lista,
           case
             when n.incoterm in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') then
               case when n.pais = 'PE' and n.lugar ilike '%desaguadero%' then 'CIF' end
             when n.incoterm in ('FOB', 'FAS') then case when n.lugar_id = v_frontera then 'FOB' end
             when n.incoterm in ('FCA', 'EXW') then 'FOB_FLETE'
           end as punto,
           case when n.incoterm in ('FCA', 'EXW') then public.mercado_flete_t(n.lugar_id, v_frontera, v_hoy) end as flete
      from nuestros n
  ),
  comp1 as (
    select c.*,
           case c.punto when 'CIF' then c.lista when 'FOB' then c.lista
                        when 'FOB_FLETE' then c.lista + (c.flete ->> 'usd_t')::numeric end as comparable,
           case c.punto when 'CIF' then e.cif_prom else e.fob_prom end as mercado,
           case c.punto when 'CIF' then e.cif_mediana else e.fob_mediana end as mercado_mediana,
           case c.punto when 'CIF' then e.cif_p25 else e.fob_p25 end as p25,
           case c.punto when 'CIF' then e.cif_p75 else e.fob_p75 end as p75,
           coalesce((c.flete ->> 'usd_t')::numeric, 0) as flete_t
      from comp0 c
      left join est e on e.subpartida = c.subpartida and e.grupo = 'competencia'
  ),
  comp as (
    select c.*,
           case when c.punto is null then 'no_comparable'
                when c.punto = 'FOB_FLETE' and c.flete is null then 'falta_tarifa'
                when c.mercado is null then 'sin_mercado'
                else 'ok' end as estado,
           case when c.comparable is not null and c.mercado > 0 then round((c.comparable - c.mercado) / c.mercado * 100, 1) end as diferencia_pct,
           -- Rango base en términos de la lista (mismo Incoterm y lugar): P25–P75 del mercado menos el flete, nunca bajo el piso.
           case when c.p25 is not null and (c.punto <> 'FOB_FLETE' or c.flete is not null)
                then greatest(round(c.p25 - c.flete_t), coalesce(c.precio_piso, 0)) end as rango_min,
           case when c.p75 is not null and (c.punto <> 'FOB_FLETE' or c.flete is not null)
                then greatest(round(c.p75 - c.flete_t), coalesce(c.precio_piso, 0)) end as rango_max
      from comp1 c
  )
  select jsonb_build_object(
    'hay_datos', true,
    'version', 2,
    'desde', v_desde,
    'hasta', v_hasta,
    'ventana_desde', v_desde_v,
    'parametros', jsonb_build_object('semanas', p_semanas, 'ventana_semanas', v_ventana, 'umbral_aviso', v_umbral,
                                     'atipico_pct', v_atipico, 'marcas_propias', to_jsonb(v_propias), 'umbral_tendencia_pct', 2,
                                     'desfase', 'Las declaraciones de la SUNAT reflejan precios pactados 2 a 6 semanas antes.',
                                     'definiciones', jsonb_build_object(
                                       'fob', 'FOB SUNAT: valor puesto en la frontera de Desaguadero, lado boliviano, con el flete desde el origen incluido.',
                                       'cif', 'CIF SUNAT: FOB más el tramo hasta la aduana peruana y el seguro.',
                                       'incoterm_factura', 'El Incoterm y el lugar de la factura son solo el término comercial; no cambian el valor FOB declarado.')),
    'subpartidas', coalesce((select jsonb_agg(jsonb_build_object('subpartida', subpartida, 'nombre', nombre,
                              'producto_id', producto_id) order by orden)
                               from public.mercado_subpartidas where activa), '[]'::jsonb),
    'semanas', coalesce((select jsonb_agg(to_jsonb(ps) order by ps.subpartida, ps.semana) from por_semana ps), '[]'::jsonb),
    'estadisticas', coalesce((select jsonb_agg(to_jsonb(e) order by e.subpartida, e.grupo) from est e), '[]'::jsonb),
    'ventana', coalesce((select jsonb_agg(jsonb_build_object('subpartida', c.subpartida, 'toneladas', c.toneladas,
                           'fob_t', c.fob_prom, 'cif_t', c.cif_prom, 'fob_mediana', c.fob_mediana, 'cif_mediana', c.cif_mediana,
                           'declaraciones', c.declaraciones,
                           'propia_toneladas', r.toneladas, 'propia_fob_t', r.fob_prom, 'propia_cif_t', r.cif_prom,
                           'propia_declaraciones', r.declaraciones))
                          from est c left join est r on r.subpartida = c.subpartida and r.grupo = 'reynales'
                         where c.grupo = 'competencia'), '[]'::jsonb),
    'exclusiones', coalesce((select jsonb_agg(to_jsonb(x) order by x.subpartida, x.toneladas desc) from exclusiones x), '[]'::jsonb),
    'tendencia', coalesce((select jsonb_agg(jsonb_build_object(
                    'subpartida', subpartida, 'ultima_semana', ultima_semana, 'fob_ultima', fob_ultima, 'fob_anteriores', fob_anteriores,
                    'cambio_usd', round(fob_ultima - fob_anteriores, 2),
                    'cambio_pct', case when fob_anteriores > 0 then round((fob_ultima - fob_anteriores) / fob_anteriores * 100, 1) end,
                    'sugerida', case when fob_anteriores is null then 'sin_datos'
                                     when (fob_ultima - fob_anteriores) / fob_anteriores * 100 > 2 then 'sube'
                                     when (fob_ultima - fob_anteriores) / fob_anteriores * 100 < -2 then 'baja'
                                     else 'estable' end))
                    from tend), '[]'::jsonb),
    'marcas', coalesce((select jsonb_agg(to_jsonb(m) || jsonb_build_object('tipo_valor', 'FOB SUNAT (puesto en frontera)')
                          order by m.subpartida, m.toneladas desc) from marcas m), '[]'::jsonb),
    'importadores', coalesce((select jsonb_agg(jsonb_build_object('subpartida', subpartida, 'importador', importador,
                                'ruc', importador_ruc, 'toneladas', toneladas, 'fob_t', fob_t) order by subpartida, n)
                               from importadores where n <= 10), '[]'::jsonb),
    'comparacion', coalesce((select jsonb_agg(jsonb_build_object(
                               'subpartida', c.subpartida, 'producto', c.producto, 'incoterm', c.incoterm,
                               'lugar_id', c.lugar_id, 'lugar', c.lugar, 'pais', c.pais,
                               'precio_lista', c.precio_lista, 'precio_piso', c.precio_piso, 'nuestro_precio', c.lista,
                               'punto_comparacion', c.punto,
                               'frente_a', case c.punto
                                  when 'CIF' then 'CIF SUNAT de la competencia (aduana de Desaguadero, Perú)'
                                  when 'FOB' then 'FOB SUNAT de la competencia (frontera, lado boliviano)'
                                  when 'FOB_FLETE' then 'FOB SUNAT de la competencia, sumando a nuestro FCA el flete hasta la frontera'
                                  else 'Sin punto de comparación con la SUNAT' end,
                               'flete', c.flete, 'comparable', round(c.comparable, 2),
                               'mercado', c.mercado, 'mercado_mediana', c.mercado_mediana, 'mercado_p25', c.p25, 'mercado_p75', c.p75,
                               'diferencia_pct', c.diferencia_pct,
                               'rango_base_min', c.rango_min, 'rango_base_max', c.rango_max,
                               'estado', c.estado,
                               'aviso', c.estado = 'ok' and abs(coalesce(c.diferencia_pct, 0)) > v_umbral)
                               order by c.subpartida, case c.incoterm when 'CPT' then 1 when 'FOB' then 2 when 'FCA' then 3 else 4 end, c.lugar)
                              from comp c), '[]'::jsonb),
    'lecturas', coalesce((select jsonb_agg(jsonb_build_object(
                   'subpartida', e.subpartida,
                   'a', (select jsonb_agg(jsonb_build_object('incoterm', c.incoterm, 'lugar', c.lugar, 'lista', c.lista,
                                 'cif_competencia', c.mercado, 'diferencia_pct', c.diferencia_pct))
                           from comp c where c.subpartida = e.subpartida and c.punto = 'CIF'),
                   'b', case when r.subpartida is not null then jsonb_build_object(
                          'declaraciones_reynales', r.declaraciones, 'toneladas_reynales', r.toneladas,
                          'fob_reynales', r.fob_prom, 'fob_competencia', e.fob_prom,
                          'fob_diferencia_pct', case when e.fob_prom > 0 then round((r.fob_prom - e.fob_prom) / e.fob_prom * 100, 1) end,
                          'cif_reynales', r.cif_prom, 'cif_competencia', e.cif_prom,
                          'cif_diferencia_pct', case when e.cif_prom > 0 then round((r.cif_prom - e.cif_prom) / e.cif_prom * 100, 1) end) end))
                   from est e left join est r on r.subpartida = e.subpartida and r.grupo = 'reynales'
                  where e.grupo = 'competencia'), '[]'::jsonb),
    'confianza_sugerida', coalesce((select jsonb_agg(jsonb_build_object('subpartida', e.subpartida,
                   'nivel', case when e.declaraciones >= 20 and coalesce(r.declaraciones, 0) >= 3
                                      and e.fob_mediana > 0 and (e.fob_p75 - e.fob_p25) / e.fob_mediana <= 0.06 then 'alta'
                                 when e.declaraciones >= 8 then 'media' else 'baja' end,
                   'motivo', format('%s declaraciones de la competencia y %s de Reynales en la ventana; dispersión P25–P75 de %s USD/t.',
                                    e.declaraciones, coalesce(r.declaraciones, 0), round(e.fob_p75 - e.fob_p25))))
                   from est e left join est r on r.subpartida = e.subpartida and r.grupo = 'reynales'
                  where e.grupo = 'competencia'), '[]'::jsonb),
    'dudosos', jsonb_build_object(
      'series', (select count(*) from clasif where grupo = 'dudoso'),
      'items', (select count(*) from items where not (t > 0 and fob_item_usd > 0 and fob_item_usd / t between 150 and 1500)))
  ) into v_res;
  return v_res;
end
$$;
comment on function public.mercado_resumen(integer) is
  'Indicadores de mercado (SUNAT, solo entregas en Desaguadero) y comparación por lugar con nuestra lista. Versión 2 (M4b).';
revoke all on function public.mercado_resumen(integer) from public, anon;
grant execute on function public.mercado_resumen(integer) to authenticated, service_role;
