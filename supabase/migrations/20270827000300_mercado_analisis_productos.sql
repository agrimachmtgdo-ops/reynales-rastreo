-- =============================================================================
-- Precios → Mercado (C0 parte B): el análisis semanal de la IA cubre todos los productos de las dos plantas
-- (encargo C0 aprobado por Ronald el 2026-12-11; corregido tras la revisión de especialistas del PR #360).
--
--   * Marca nueva mercado_subpartidas.en_analisis_productos: los productos que llevan una sección propia en el
--     análisis (harina y grano de soya; maní, ajonjolí, poroto mungo, poroto negro y otros porotos).
--     La marca en_analisis NO cambia: sigue solo con harina y grano de soya, porque alimenta
--     mercado_resumen(p_semanas, p_todas = false), que es la parte de soya de Desaguadero que hoy usa la IA
--     (estadísticas, marcas, competidores, tendencia, confianza). Así la función de la versión 2 que está
--     publicada no recibe productos nuevos entre aplicar esta migración y publicar la función nueva.
--   * mercado_resumen gana p_hasta (fin fijo de la ventana) para correr el análisis sobre semanas repetibles.
--     Sin p_hasta hace exactamente lo mismo que antes.
--   * mercado_resumen_productos(p_semanas, p_hasta): por cada producto con en_analisis_productos y en TODAS las
--     aduanas del Perú, las toneladas importadas, el precio implícito (USD/t FOB y CIF), los principales
--     importadores, los países de origen, si Bolivia aparece como origen y la aduana que sirve de punto de
--     comparación. Nuestras propias ventas (declaraciones con una marca de mercado_marcas_propias, el mismo
--     criterio de mercado_resumen) se separan: «Bolivia sin nuestras ventas», precios de comparación sin ellas
--     y cada importador marcado como cliente (registrado o con compras nuestras) para no presentarlo como
--     comprador de la competencia. La IA solo lo interpreta.
--   * mercado_analisis guarda las secciones por producto, el costo estimado en USD (vacío si una parte de la
--     consulta la respondió un modelo sin precio conocido: costo_completo = false) y, en las pruebas de
--     comparación de modelos, un identificador común para los resultados.
--   * mercado_guardar_analisis: un análisis ya revisado no se reemplaza, tampoco por una versión mayor.
--   * mercado_reservar_comparacion: límite diario de comparaciones de modelos (cada una cuesta dinero).
--   * Las subpartidas nuevas del encargo (torta de maní, maní preparado, maní con cáscara, aceite de sésamo,
--     galletas de maní) NO se agregan: no se pudieron confirmar en los archivos de la SUNAT (ver el PR).
--
-- Reversión: supabase/revertir/20270827000300_mercado_analisis_productos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Productos con sección propia en el análisis (marca aparte de en_analisis).
-- ---------------------------------------------------------------------------
alter table public.mercado_subpartidas
  add column en_analisis_productos boolean not null default false;
comment on column public.mercado_subpartidas.en_analisis_productos is
  'C0: lleva una sección propia (todas las aduanas) en el análisis semanal de la IA. Distinta de en_analisis, que es la parte de soya de Desaguadero.';
update public.mercado_subpartidas set en_analisis_productos = true
 where en_analisis or subpartida in ('1202420000', '1207409000', '0713319000', '0713339100', '0713339900');

-- ---------------------------------------------------------------------------
-- 2. mercado_resumen con fin de ventana opcional (p_hasta). El resto es igual a 20270711000100.
-- ---------------------------------------------------------------------------
drop function public.mercado_resumen(integer, boolean);
create function public.mercado_resumen(p_semanas integer default 8, p_todas boolean default false, p_hasta date default null)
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

  -- C0: con p_hasta, la ventana termina en esa fecha (análisis repetible); sin ella, en el último dato.
  select max(fecha_numeracion) into v_hasta from public.mercado_importaciones
   where aduana = '262' and (p_hasta is null or fecha_numeracion <= p_hasta);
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
     where i.fecha_numeracion between v_desde and v_hasta and i.aduana = '262'
       and (p_todas or i.subpartida in (select subpartida from public.mercado_subpartidas where en_analisis))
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
     where s.fecha_numeracion between v_desde and v_hasta and s.aduana = '262'
       and (p_todas or s.subpartida in (select subpartida from public.mercado_subpartidas where en_analisis))
  ),
  clasif0 as (
    select s.*,
           case when s.t > 0 and s.fob_usd > 0 and public.mercado_precio_valido(s.subpartida, s.fob_usd / s.t) then s.fob_usd / s.t end as fob_t1,
           case when s.t > 0 and s.cif_usd > 0 then s.cif_usd / s.t end as cif_t1,
           case
             when not (s.t > 0 and s.fob_usd > 0 and public.mercado_precio_valido(s.subpartida, s.fob_usd / s.t)) then 'dudoso'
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
             when not (i.t > 0 and i.fob_item_usd > 0 and public.mercado_precio_valido(i.subpartida, i.fob_item_usd / i.t)) then 'dudoso'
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
    'parametros', jsonb_build_object('semanas', p_semanas, 'ventana_semanas', v_ventana, 'hasta_pedido', p_hasta, 'umbral_aviso', v_umbral,
                                     'atipico_pct', v_atipico, 'marcas_propias', to_jsonb(v_propias), 'umbral_tendencia_pct', 2,
                                     'desfase', 'Las declaraciones de la SUNAT reflejan precios pactados 2 a 6 semanas antes.',
                                     'definiciones', jsonb_build_object(
                                       'fob', 'FOB SUNAT: valor puesto en la frontera de Desaguadero, lado boliviano, con el flete desde el origen incluido.',
                                       'cif', 'CIF SUNAT: FOB más el tramo hasta la aduana peruana y el seguro.',
                                       'incoterm_factura', 'El Incoterm y el lugar de la factura son solo el término comercial; no cambian el valor FOB declarado.')),
    'subpartidas', coalesce((select jsonb_agg(jsonb_build_object('subpartida', subpartida, 'nombre', nombre,
                              'producto_id', producto_id) order by orden)
                               from public.mercado_subpartidas where activa and (p_todas or en_analisis)), '[]'::jsonb),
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
      'items', (select count(*) from items where not (t > 0 and fob_item_usd > 0 and public.mercado_precio_valido(subpartida, fob_item_usd / t))))
  ) into v_res;
  return v_res;
end
$$;
comment on function public.mercado_resumen(integer, boolean, date) is
  'Indicadores de mercado (SUNAT, solo aduana de Desaguadero 262 y entregas en Desaguadero) y comparación por lugar con nuestra lista. Versión 2 (M4b + F1a + productos). p_todas = false (lo que usa la IA): solo subpartidas con en_analisis (la soya). p_hasta (C0): fin fijo de la ventana.';
revoke all on function public.mercado_resumen(integer, boolean, date) from public, anon;
grant execute on function public.mercado_resumen(integer, boolean, date) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Resumen por producto (todas las aduanas), con nuestras ventas aparte.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_resumen_productos(p_semanas integer default 4, p_hasta date default null)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_propias   text[];
  v_ultimo    date;
  v_hasta     date;
  v_desde     date;
  v_desde_ant date;
  v_res       jsonb;
begin
  if not (public.puede_ver_mercado() or coalesce(auth.role(), '') = 'service_role') then
    return null;
  end if;
  p_semanas := greatest(1, least(coalesce(p_semanas, 4), 26));

  select coalesce(array_agg(upper(btrim(x))), '{}') into v_propias
    from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x;

  select max(i.fecha_numeracion) into v_ultimo
    from public.mercado_importaciones i
    join public.mercado_subpartidas s on s.subpartida = i.subpartida and s.activa and s.en_analisis_productos
   where p_hasta is null or i.fecha_numeracion <= p_hasta;
  if v_ultimo is null then
    return jsonb_build_object('hay_datos', false, 'productos', '[]'::jsonb);
  end if;
  -- Con p_hasta, la ventana termina en esa fecha (la misma que la parte de soya); sin ella, en el último dato.
  v_hasta     := coalesce(p_hasta, v_ultimo);
  v_desde     := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);
  v_desde_ant := v_desde - 7 * p_semanas;

  with
  -- Nuestras ventas: declaración con al menos un ítem de marca propia (mismo criterio que mercado_resumen).
  decl as (
    select it.aduana, it.anio, it.numero, it.subpartida,
           bool_or(upper(btrim(coalesce(it.marca, ''))) = any (v_propias)) as propia
      from public.mercado_items it
      join public.mercado_subpartidas s on s.subpartida = it.subpartida and s.activa and s.en_analisis_productos
     where it.fecha_numeracion between v_desde_ant and v_hasta
     group by it.aduana, it.anio, it.numero, it.subpartida
  ),
  cl as (
    select distinct public.mercado_ruc(c.nit_ruc) as ruc
      from public.clientes c
     where length(public.mercado_ruc(c.nit_ruc)) >= 8
  ),
  f0 as (
    select i.subpartida, i.aduana, i.anio, i.numero,
           i.fecha_numeracion >= v_desde as actual,
           coalesce(d.propia, false) as propia,
           public.mercado_ruc(i.importador_ruc) as ruc,
           coalesce(public.mercado_ruc(i.importador_ruc), upper(btrim(coalesce(i.importador, '')))) as imp_clave,
           coalesce(nullif(btrim(i.importador), ''), 'Sin nombre') as importador,
           upper(coalesce(nullif(btrim(i.pais_origen), ''), '??')) as pais,
           i.peso_neto_kg / 1000.0 as t, i.fob_usd, i.cif_usd,
           coalesce(i.fob_usd > 0 and public.mercado_precio_valido(i.subpartida, i.fob_usd / (i.peso_neto_kg / 1000.0)), false) as valido
      from public.mercado_importaciones i
      join public.mercado_subpartidas s on s.subpartida = i.subpartida and s.activa and s.en_analisis_productos
      left join decl d on d.aduana = i.aduana and d.anio = i.anio and d.numero = i.numero and d.subpartida = i.subpartida
     where i.fecha_numeracion between v_desde_ant and v_hasta
       and i.peso_neto_kg > 0
  ),
  -- Cliente: RUC registrado en clientes o con alguna compra nuestra en las semanas leídas.
  clientes_imp as (
    select distinct f0.imp_clave from f0 left join cl on cl.ruc = f0.ruc where cl.ruc is not null or f0.propia
  ),
  f as (select f0.*, c.imp_clave is not null as cliente from f0 left join clientes_imp c on c.imp_clave = f0.imp_clave),
  a as (select * from f where actual),
  c as (select * from a where not propia),   -- el mercado sin nuestras ventas
  tot as (select subpartida, sum(t) as t from a group by subpartida),
  tot_c as (select subpartida, sum(t) as t from c group by subpartida),
  -- Aduana de comparación (sin nuestras ventas): por donde entra la mayor parte de lo boliviano; si Bolivia no
  -- aparece, la de más toneladas.
  punto as (
    select distinct on (subpartida) subpartida, aduana, con_bolivia
      from (select subpartida, aduana, true as con_bolivia, sum(t) as t from c where pais = 'BO' group by subpartida, aduana
            union all
            select subpartida, aduana, false, sum(t) from c group by subpartida, aduana) x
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
        'nuestras', (select jsonb_build_object(
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)))
                     from a x where x.subpartida = s.subpartida and x.propia),
        'sin_nuestras', (select jsonb_build_object(
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)))
                     from c x where x.subpartida = s.subpartida),
        'anterior', (select jsonb_build_object(
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'toneladas_nuestras', round(coalesce(sum(x.t) filter (where x.propia), 0), 1),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)))
                     from f x where x.subpartida = s.subpartida and not x.actual),
        'importadores', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('nombre', max(x.importador), 'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'es_cliente', bool_or(x.cliente),
                              'toneladas_nuestras', round(coalesce(sum(x.t) filter (where x.propia), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido and not x.propia)
                                             / nullif(sum(x.t) filter (where x.valido and not x.propia), 0)),
                              'origenes', jsonb_agg(distinct x.pais)) as j, sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.imp_clave order by sum(x.t) desc limit 5) q),
        'paises_origen', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('pais', x.pais, 'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'toneladas_nuestras', round(coalesce(sum(x.t) filter (where x.propia), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido and not x.propia)
                                             / nullif(sum(x.t) filter (where x.valido and not x.propia), 0)),
                              'cif_t', round(sum(x.cif_usd) filter (where x.valido and not x.propia)
                                             / nullif(sum(x.t) filter (where x.valido and not x.propia), 0))) as j,
                            sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.pais order by sum(x.t) desc limit 5) q),
        'bolivia', (select jsonb_build_object(
                     'aparece', count(*) > 0,
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'participacion_pct', round(100 * coalesce(sum(x.t), 0) / nullif(max(tt.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'toneladas_nuestras', round(coalesce(sum(x.t) filter (where x.propia), 0), 1),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'importadores', count(distinct x.imp_clave))
                     from a x left join tot tt on tt.subpartida = x.subpartida
                    where x.subpartida = s.subpartida and x.pais = 'BO'),
        'bolivia_sin_nuestras', (select jsonb_build_object(
                     'aparece', count(*) > 0,
                     'toneladas', round(coalesce(sum(x.t), 0), 1),
                     'participacion_pct', round(100 * coalesce(sum(x.t), 0) / nullif(max(tt.t), 0), 1),
                     'declaraciones', count(distinct (x.aduana, x.anio, x.numero)),
                     'fob_t', round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'cif_t', round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0)),
                     'importadores', count(distinct x.imp_clave))
                     from c x left join tot tt on tt.subpartida = x.subpartida
                    where x.subpartida = s.subpartida and x.pais = 'BO'),
        'aduanas', (select coalesce(jsonb_agg(q.j order by q.t desc), '[]'::jsonb) from (
                     select jsonb_build_object('codigo', x.aduana, 'nombre', public.mercado_aduana_nombre(x.aduana),
                              'toneladas', round(sum(x.t), 1),
                              'participacion_pct', round(100 * sum(x.t) / nullif(max(tt.t), 0), 1),
                              'toneladas_bolivia', round(coalesce(sum(x.t) filter (where x.pais = 'BO'), 0), 1),
                              'toneladas_nuestras', round(coalesce(sum(x.t) filter (where x.propia), 0), 1),
                              'fob_t', round(sum(x.fob_usd) filter (where x.valido and not x.propia)
                                             / nullif(sum(x.t) filter (where x.valido and not x.propia), 0)),
                              'cif_t', round(sum(x.cif_usd) filter (where x.valido and not x.propia)
                                             / nullif(sum(x.t) filter (where x.valido and not x.propia), 0))) as j,
                            sum(x.t) as t
                       from a x join tot tt on tt.subpartida = x.subpartida
                      where x.subpartida = s.subpartida group by x.aduana order by sum(x.t) desc limit 4) q),
        'punto_comparacion', (select jsonb_build_object(
                     'aduana', p.aduana, 'nombre', public.mercado_aduana_nombre(p.aduana),
                     'motivo', case when p.con_bolivia
                                    then 'Aduana por donde entra la mayor parte de lo que llega de Bolivia, sin contar nuestras ventas.'
                                    else 'Bolivia no aparece como origen (sin contar nuestras ventas): es la aduana con más toneladas.' end,
                     'fob_t', (select round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from c x where x.subpartida = s.subpartida and x.aduana = p.aduana),
                     'cif_t', (select round(sum(x.cif_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from c x where x.subpartida = s.subpartida and x.aduana = p.aduana),
                     'fob_t_bolivia', (select round(sum(x.fob_usd) filter (where x.valido) / nullif(sum(x.t) filter (where x.valido), 0))
                                 from c x where x.subpartida = s.subpartida and x.aduana = p.aduana and x.pais = 'BO'))
                     from punto p where p.subpartida = s.subpartida)
      ) as j
      from public.mercado_subpartidas s
     where s.activa and s.en_analisis_productos
  )
  select jsonb_build_object(
    'hay_datos', true,
    'semanas', p_semanas,
    'desde', v_desde,
    'hasta', v_hasta,
    'desde_anterior', v_desde_ant,
    'marcas_propias', to_jsonb(v_propias),
    'nota', 'Todas las aduanas del Perú. Toneladas por peso neto; precio implícito = suma del valor / toneladas, '
            'sin las series con precio fuera del rango creíble del producto (series_dudosas). '
            '"actual" es todo lo importado (con nuestras ventas); "nuestras" son nuestras propias ventas (marca propia); '
            '"sin_nuestras", "bolivia_sin_nuestras", los precios de importadores, países, aduanas y el punto de comparación '
            'no cuentan nuestras ventas. "es_cliente" = importador que ya es cliente nuestro. '
            '"anterior" son las mismas semanas inmediatamente antes. Códigos de país ISO (BO = Bolivia).',
    'productos', coalesce((select jsonb_agg(j order by orden, subpartida) from prod), '[]'::jsonb)
  ) into v_res;
  return v_res;
end
$$;
comment on function public.mercado_resumen_productos(integer, date) is
  'C0: por producto con en_analisis_productos y en todas las aduanas del Perú: toneladas, USD/t FOB y CIF, importadores (marcando clientes), países de origen, Bolivia con y sin nuestras ventas y aduana de comparación (sin nuestras ventas; sale de los datos).';
revoke all on function public.mercado_resumen_productos(integer, date) from public, anon;
grant execute on function public.mercado_resumen_productos(integer, date) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4. Análisis: secciones por producto, costo estimado y grupo de prueba.
-- ---------------------------------------------------------------------------
alter table public.mercado_analisis
  add column productos      jsonb not null default '[]'::jsonb,
  add column costo_usd      numeric(12, 4) check (costo_usd is null or costo_usd >= 0),
  add column costo_completo boolean,
  add column costo_detalle  jsonb,
  add column prueba_grupo   uuid;
comment on column public.mercado_analisis.productos is 'C0: una sección por producto (volumen, precio implícito, importadores, orígenes, Bolivia con y sin nuestras ventas).';
comment on column public.mercado_analisis.costo_usd is 'C0: costo estimado de las consultas a la IA en USD (tokens × precio publicado). Vacío si el costo está incompleto.';
comment on column public.mercado_analisis.costo_completo is 'C0: false si alguna parte la respondió un modelo sin precio conocido (el costo queda vacío y el detalle trae lo parcial).';
comment on column public.mercado_analisis.costo_detalle is 'C0: tokens por consulta e intento (incluye respaldo automático) y precios usados para el costo.';
comment on column public.mercado_analisis.prueba_grupo is 'C0: une los resultados de una misma prueba de comparación de modelos.';
comment on column public.mercado_analisis.version is
  '1 = M2; 2 = M4b (solo Desaguadero, comparación por lugar); 3 = C0 (además, secciones por producto en todas las aduanas).';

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
  v_completo boolean := (p ->> 'costo_completo')::boolean;
begin
  if v_semana is null then raise exception 'Falta semana_hasta.'; end if;
  if coalesce((p ->> 'prueba')::boolean, false) then
    insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
      sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida, productos, costo_usd, costo_completo,
      costo_detalle, prueba_grupo)
    values (v_semana, 'prueba', v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
      coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
      coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
      (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer, coalesce(p -> 'productos', '[]'::jsonb), v_costo,
      v_completo, p -> 'costo_detalle', (p ->> 'prueba_grupo')::uuid)
    returning id into v_id;
    return v_id;
  end if;

  select * into v_actual from public.mercado_analisis
   where semana_hasta = v_semana and estado in ('borrador', 'revisado', 'error') for update;
  -- Un análisis ya revisado por una persona no se pisa, tampoco con una versión mayor.
  if v_actual.id is not null and v_actual.estado = 'revisado' then
    return v_actual.id;
  end if;
  if v_actual.id is not null and v_actual.version < v_version then
    -- Una versión nueva no se guarda con error encima de un análisis útil.
    if v_estado = 'error' and v_actual.estado <> 'error' then return v_actual.id; end if;
    update public.mercado_analisis set estado = 'reemplazado', actualizado_en = now() where id = v_actual.id;
    v_actual := null;
  end if;
  if v_actual.id is not null then
    update public.mercado_analisis set
      estado = v_estado, version = v_version, modelo = p ->> 'modelo', resumen = p ->> 'resumen', tendencia = p ->> 'tendencia',
      tendencia_detalle = p ->> 'tendencia_detalle', competidores = coalesce(p -> 'competidores', '[]'::jsonb),
      sugerencias = coalesce(p -> 'sugerencias', '[]'::jsonb), riesgos = coalesce(p -> 'riesgos', '[]'::jsonb),
      lecturas = coalesce(p -> 'lecturas', '{}'::jsonb), confianza = p ->> 'confianza', datos = p -> 'datos',
      error = nullif(p ->> 'error', ''), tokens_entrada = (p ->> 'tokens_entrada')::integer,
      tokens_salida = (p ->> 'tokens_salida')::integer, productos = coalesce(p -> 'productos', '[]'::jsonb),
      costo_usd = v_costo, costo_completo = v_completo, costo_detalle = p -> 'costo_detalle', actualizado_en = now()
    where id = v_actual.id
    returning id into v_id;
    return v_id;
  end if;
  insert into public.mercado_analisis (semana_hasta, estado, version, modelo, resumen, tendencia, tendencia_detalle, competidores,
    sugerencias, riesgos, lecturas, confianza, datos, error, tokens_entrada, tokens_salida, productos, costo_usd, costo_completo,
    costo_detalle)
  values (v_semana, v_estado, v_version, p ->> 'modelo', p ->> 'resumen', p ->> 'tendencia', p ->> 'tendencia_detalle',
    coalesce(p -> 'competidores', '[]'::jsonb), coalesce(p -> 'sugerencias', '[]'::jsonb), coalesce(p -> 'riesgos', '[]'::jsonb),
    coalesce(p -> 'lecturas', '{}'::jsonb), p ->> 'confianza', p -> 'datos', nullif(p ->> 'error', ''),
    (p ->> 'tokens_entrada')::integer, (p ->> 'tokens_salida')::integer, coalesce(p -> 'productos', '[]'::jsonb), v_costo,
    v_completo, p -> 'costo_detalle')
  returning id into v_id;
  return v_id;
end
$$;
revoke all on function public.mercado_guardar_analisis(jsonb) from public, anon, authenticated;
grant execute on function public.mercado_guardar_analisis(jsonb) to service_role;

-- ---------------------------------------------------------------------------
-- 5. Comparación de modelos: registro y límite diario (cada comparación cuesta dinero).
-- ---------------------------------------------------------------------------
create table public.mercado_comparaciones_modelos (
  id        uuid primary key default gen_random_uuid(),
  modelo    text not null,
  pedido_por text not null,
  creado_en timestamptz not null default now()
);
comment on table public.mercado_comparaciones_modelos is
  'C0: cada comparación de modelos del análisis de mercado (prueba pagada). Sirve para el límite diario; el id es el prueba_grupo.';
alter table public.mercado_comparaciones_modelos enable row level security;
revoke all on public.mercado_comparaciones_modelos from public, anon, authenticated;
grant select, insert on public.mercado_comparaciones_modelos to service_role;

-- Reserva una comparación si no se llegó al límite del día (La Paz). Devuelve el id (prueba_grupo) o null.
create or replace function public.mercado_reservar_comparacion(p_modelo text, p_pedido_por text, p_limite integer)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_hoy timestamptz := date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz';
  v_id uuid;
begin
  if coalesce(p_limite, 0) < 1 then return null; end if;
  perform pg_advisory_xact_lock(hashtext('mercado_reservar_comparacion'));
  if (select count(*) from public.mercado_comparaciones_modelos where creado_en >= v_hoy) >= p_limite then
    return null;
  end if;
  insert into public.mercado_comparaciones_modelos (modelo, pedido_por)
  values (left(coalesce(p_modelo, ''), 64), left(coalesce(p_pedido_por, ''), 20))
  returning id into v_id;
  return v_id;
end
$$;
revoke all on function public.mercado_reservar_comparacion(text, text, integer) from public, anon, authenticated;
grant execute on function public.mercado_reservar_comparacion(text, text, integer) to service_role;
