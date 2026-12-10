-- =============================================================================
-- Comercial → Compradores y Precios → Mercado: más productos vigilados en la SUNAT
-- (pedido de Ronald el 2026-12-09 22:25 La Paz; separar mungo pelado y rojo dark «después», tarjeta 22:31).
--
--   * 9 subpartidas nuevas (confirmadas leyendo los archivos ma de la SUNAT del 23-nov al 6-dic):
--     torta de soya 2304.00.00.00, aceite crudo de soya 1507.10.00.00, aceite refinado de soya 1507.90.90.00,
--     maní 1202.42.00.00, ajonjolí 1207.40.90.00, chía 1207.99.99.00 (la partida trae otras semillas: solo se
--     guarda lo que dice «CHIA»), poroto mungo 0713.31.90.00 (entero y pelado juntos), poroto negro
--     0713.33.91.00 y otros porotos 0713.33.99.00 (incluye rojo dark).
--   * Rango de precio válido por producto (antes fijo 150–1.500 USD/t, que dejaba fuera chía, ajonjolí y aceites).
--   * El análisis semanal de la IA sigue solo con harina y grano (en_analisis): mercado_resumen(p_semanas, p_todas);
--     las pantallas piden p_todas = true. La función mercado-analisis no cambia.
--   * «S/M», «S/MARCA» y parecidos se guardan como sin marca.
--   * Vuelve a leer las semanas publicadas (tarea mercado-sunat-inicial, se borra sola).
--
-- Reversión: supabase/revertir/20270711000100_mercado_productos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Productos vigilados: rango de precio, palabras obligatorias y si entran al análisis de la IA.
-- ---------------------------------------------------------------------------
alter table public.mercado_subpartidas
  add column precio_min_t numeric not null default 150,
  add column precio_max_t numeric not null default 1500,
  add column palabras text[],
  add column en_analisis boolean not null default false;
comment on column public.mercado_subpartidas.precio_min_t is 'FOB USD/t mínimo creíble; por debajo la línea se marca dudosa.';
comment on column public.mercado_subpartidas.precio_max_t is 'FOB USD/t máximo creíble; por encima la línea se marca dudosa.';
comment on column public.mercado_subpartidas.palabras is 'Si tiene valor, solo se guardan las líneas cuya descripción contiene alguna de estas palabras.';
comment on column public.mercado_subpartidas.en_analisis is 'Entra al análisis semanal de la IA (Precios → Mercado).';
update public.mercado_subpartidas set en_analisis = true where subpartida in ('1208100000', '1201900000');

insert into public.mercado_subpartidas (subpartida, nombre, orden, precio_min_t, precio_max_t, palabras) values
  ('2304000000', 'Torta de soya',            3, 200, 900,  null),
  ('1507100000', 'Aceite crudo de soya',     4, 500, 2000, null),
  ('1507909000', 'Aceite refinado de soya',  5, 600, 3000, null),
  ('1202420000', 'Maní',                     6, 400, 3000, null),
  ('1207409000', 'Ajonjolí',                 7, 500, 4000, null),
  ('1207999900', 'Chía',                     8, 600, 5000, array['CHIA']),
  ('0713319000', 'Poroto mungo',             9, 300, 3000, null),
  ('0713339100', 'Poroto negro',            10, 300, 3000, null),
  ('0713339900', 'Otros porotos (incluye rojo dark)', 11, 300, 3000, null)
on conflict (subpartida) do nothing;

create or replace function public.mercado_precio_valido(p_subpartida text, p_usd_t numeric)
returns boolean language sql stable
set search_path = public as $$
  select p_usd_t between coalesce(s.precio_min_t, 150) and coalesce(s.precio_max_t, 1500)
    from (select 1) x left join public.mercado_subpartidas s on s.subpartida = p_subpartida
$$;

create or replace function public.mercado_pasa_filtro(p_subpartida text, p_texto text)
returns boolean language sql stable
set search_path = public as $$
  select coalesce((select s.palabras is null or cardinality(s.palabras) = 0
                       or exists (select 1 from unnest(s.palabras) w where upper(coalesce(p_texto, '')) like '%' || upper(w) || '%')
                     from public.mercado_subpartidas s where s.subpartida = p_subpartida), true)
$$;

create or replace function public.mercado_marca_limpia(p text)
returns text language sql immutable
set search_path = public as $$
  select case when p is null or upper(regexp_replace(btrim(p), '[^A-Za-z]', '', 'g'))
                    in ('', 'SM', 'SMARCA', 'SINMARCA', 'NOTIENE', 'NA', 'SN', 'NINGUNA', 'SINMARCACOMERCIAL', 'NOINDICA')
              then null else btrim(p) end
$$;
revoke all on function public.mercado_precio_valido(text, numeric), public.mercado_pasa_filtro(text, text),
  public.mercado_marca_limpia(text) from public, anon;
grant execute on function public.mercado_precio_valido(text, numeric), public.mercado_pasa_filtro(text, text),
  public.mercado_marca_limpia(text) to authenticated, service_role;

-- Marcas ya guardadas como «S/M» y parecidas pasan a sin marca (no se revierte: es solo limpieza).
update public.mercado_items set marca = null where marca is not null and public.mercado_marca_limpia(marca) is null;
update public.mercado_oportunidades set detalle = replace(detalle, 'Compra a S/M.', 'Compra sin marca.') where detalle like '%Compra a S/M.%';

-- ---------------------------------------------------------------------------
-- 2. Guardado: filtro por palabras (chía) y marca limpia.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_guardar_importaciones(p_archivo text, p_filas jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare v integer;
begin
  if jsonb_typeof(p_filas) is distinct from 'array' then raise exception 'p_filas debe ser una lista.'; end if;
  insert into public.mercado_importaciones (
    aduana, anio, numero, serie, fecha_numeracion, fecha_llegada, fecha_embarque, importador_ruc, importador,
    pais_origen, pais_adquisicion, puerto_embarque, via_transporte, subpartida, desc_comercial, desc_material,
    desc_uso, desc_forma, desc_otros, fob_usd, flete_usd, seguro_usd, peso_neto_kg, peso_bruto_kg, cantidad,
    unidad, bultos, archivo)
  select f.aduana, f.anio, f.numero, f.serie, f.fecha_numeracion, f.fecha_llegada, f.fecha_embarque, f.importador_ruc,
         f.importador, f.pais_origen, f.pais_adquisicion, f.puerto_embarque, f.via_transporte, f.subpartida,
         f.desc_comercial, f.desc_material, f.desc_uso, f.desc_forma, f.desc_otros, f.fob_usd, f.flete_usd,
         f.seguro_usd, f.peso_neto_kg, f.peso_bruto_kg, f.cantidad, f.unidad, f.bultos, p_archivo
    from jsonb_to_recordset(p_filas) as f(
      aduana text, anio text, numero text, serie integer, fecha_numeracion date, fecha_llegada date, fecha_embarque date,
      importador_ruc text, importador text, pais_origen text, pais_adquisicion text, puerto_embarque text,
      via_transporte text, subpartida text, desc_comercial text, desc_material text, desc_uso text, desc_forma text,
      desc_otros text, fob_usd numeric, flete_usd numeric, seguro_usd numeric, peso_neto_kg numeric,
      peso_bruto_kg numeric, cantidad numeric, unidad text, bultos numeric)
   where public.mercado_pasa_filtro(f.subpartida, concat_ws(' ', f.desc_comercial, f.desc_material, f.desc_otros))
  on conflict (aduana, anio, numero, serie) do update set
    fecha_numeracion = excluded.fecha_numeracion, fecha_llegada = excluded.fecha_llegada,
    fecha_embarque = excluded.fecha_embarque, importador_ruc = excluded.importador_ruc, importador = excluded.importador,
    pais_origen = excluded.pais_origen, pais_adquisicion = excluded.pais_adquisicion,
    puerto_embarque = excluded.puerto_embarque, via_transporte = excluded.via_transporte,
    subpartida = excluded.subpartida, desc_comercial = excluded.desc_comercial, desc_material = excluded.desc_material,
    desc_uso = excluded.desc_uso, desc_forma = excluded.desc_forma, desc_otros = excluded.desc_otros,
    fob_usd = excluded.fob_usd, flete_usd = excluded.flete_usd, seguro_usd = excluded.seguro_usd,
    peso_neto_kg = excluded.peso_neto_kg, peso_bruto_kg = excluded.peso_bruto_kg, cantidad = excluded.cantidad,
    unidad = excluded.unidad, bultos = excluded.bultos, archivo = excluded.archivo, cargado_en = now();
  get diagnostics v = row_count;
  return v;
end $$;

create or replace function public.mercado_guardar_items(p_archivo text, p_filas jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare v integer;
begin
  if jsonb_typeof(p_filas) is distinct from 'array' then raise exception 'p_filas debe ser una lista.'; end if;
  insert into public.mercado_items (
    aduana, anio, numero, sec_proveedor, sec_factura, item, fecha_numeracion, proveedor_codigo, proveedor, subpartida,
    fob_item_usd, nombre_comercial, marca, modelo, cantidad, unidad, caracteristicas, pais_origen, estado,
    fob_unitario_usd, incoterm, lugar_entrega, archivo)
  select f.aduana, f.anio, f.numero, f.sec_proveedor, f.sec_factura, f.item, f.fecha_numeracion, f.proveedor_codigo,
         f.proveedor, f.subpartida, f.fob_item_usd, f.nombre_comercial, public.mercado_marca_limpia(f.marca), f.modelo, f.cantidad, f.unidad,
         f.caracteristicas, f.pais_origen, f.estado, f.fob_unitario_usd, f.incoterm, f.lugar_entrega, p_archivo
    from jsonb_to_recordset(p_filas) as f(
      aduana text, anio text, numero text, sec_proveedor integer, sec_factura integer, item text, fecha_numeracion date,
      proveedor_codigo text, proveedor text, subpartida text, fob_item_usd numeric, nombre_comercial text, marca text,
      modelo text, cantidad numeric, unidad text, caracteristicas text, pais_origen text, estado text,
      fob_unitario_usd numeric, incoterm text, lugar_entrega text)
   where public.mercado_pasa_filtro(f.subpartida, concat_ws(' ', f.nombre_comercial, f.caracteristicas, f.marca, f.modelo))
      or exists (select 1 from public.mercado_importaciones m
                  where m.aduana = f.aduana and m.anio = f.anio and m.numero = f.numero and m.subpartida = f.subpartida)
  on conflict (aduana, anio, numero, sec_proveedor, sec_factura, item) do update set
    fecha_numeracion = excluded.fecha_numeracion, proveedor_codigo = excluded.proveedor_codigo,
    proveedor = excluded.proveedor, subpartida = excluded.subpartida, fob_item_usd = excluded.fob_item_usd,
    nombre_comercial = excluded.nombre_comercial, marca = excluded.marca, modelo = excluded.modelo,
    cantidad = excluded.cantidad, unidad = excluded.unidad, caracteristicas = excluded.caracteristicas,
    pais_origen = excluded.pais_origen, estado = excluded.estado, fob_unitario_usd = excluded.fob_unitario_usd,
    incoterm = excluded.incoterm, lugar_entrega = excluded.lugar_entrega, archivo = excluded.archivo, cargado_en = now();
  get diagnostics v = row_count;
  return v;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Mercado: rango de precio por producto; la IA (p_todas = false) solo ve harina y grano.
-- ---------------------------------------------------------------------------
drop function public.mercado_resumen(integer);
create or replace function public.mercado_resumen(p_semanas integer default 8, p_todas boolean default false)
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

  select max(fecha_numeracion) into v_hasta from public.mercado_importaciones where aduana = '262';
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
    'parametros', jsonb_build_object('semanas', p_semanas, 'ventana_semanas', v_ventana, 'umbral_aviso', v_umbral,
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
comment on function public.mercado_resumen(integer, boolean) is
  'Indicadores de mercado (SUNAT, solo aduana de Desaguadero 262 y entregas en Desaguadero) y comparación por lugar con nuestra lista. Versión 2 (M4b + F1a + productos). p_todas = false (lo que usa la IA): solo subpartidas con en_analisis.';
revoke all on function public.mercado_resumen(integer, boolean) from public, anon;
grant execute on function public.mercado_resumen(integer, boolean) to authenticated, service_role;


-- ---------------------------------------------------------------------------
-- 4. Compradores: rango de precio por producto.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_compradores_filas(p_subpartida text, p_aduanas text, p_desde date, p_hasta date)
returns table (
  ruc text, importador text, toneladas numeric, declaraciones bigint, t_30 numeric, t_30_previos numeric,
  fob_t numeric, cif_t numeric, comparable boolean, primera date, ultima date, propia_t numeric,
  marcas jsonb, aduanas jsonb, cliente_id uuid, prospecto_id uuid
) language sql stable security definer
set search_path = public as $$
  with
  propias as (
    select coalesce(array_agg(upper(btrim(x))), '{}') as a
      from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x
  ),
  s as (
    select s.aduana, s.anio, s.numero, s.serie, s.fecha_numeracion as fecha, s.importador, s.fob_usd, s.cif_usd,
           s.peso_neto_kg / 1000.0 as t, public.mercado_ruc(s.importador_ruc) as ruc
      from public.mercado_importaciones s
     where s.subpartida = p_subpartida
       and s.fecha_numeracion between least(p_desde, p_hasta - 59) and p_hasta
       and public.mercado_ruc(s.importador_ruc) is not null
       and (p_aduanas = 'todas' or (p_aduanas = 'desaguadero') = (s.aduana = '262'))
  ),
  i as (
    select i.aduana, i.anio, i.numero, upper(btrim(coalesce(i.marca, 'SIN MARCA'))) as marca,
           public.mercado_toneladas(i.cantidad, i.unidad) as t,
           upper(btrim(coalesce(i.incoterm, ''))) as inc,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar
      from public.mercado_items i
     where i.subpartida = p_subpartida
       and i.fecha_numeracion between least(p_desde, p_hasta - 59) and p_hasta
  ),
  d as (
    select i.aduana, i.anio, i.numero,
           bool_or(i.inc in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') and i.lugar not like '%DESAGUADERO%') as fuera,
           bool_or(i.marca = any (pp.a)) as propia
      from i cross join propias pp group by i.aduana, i.anio, i.numero
  ),
  v as (
    select s.*, coalesce(d.fuera, false) as fuera, coalesce(d.propia, false) as propia,
           (s.t > 0 and s.fob_usd > 0 and public.mercado_precio_valido(p_subpartida, s.fob_usd / s.t)) as valido,
           s.fecha >= p_desde as en_ventana
      from s left join d on d.aduana = s.aduana and d.anio = s.anio and d.numero = s.numero
  ),
  agg as (
    select v.ruc,
           (array_agg(v.importador order by v.fecha desc))[1] as importador,
           round(coalesce(sum(v.t) filter (where v.en_ventana), 0), 1) as toneladas,
           count(distinct (v.aduana, v.anio, v.numero)) filter (where v.en_ventana) as declaraciones,
           round(coalesce(sum(v.t) filter (where v.fecha > p_hasta - 30), 0), 1) as t_30,
           round(coalesce(sum(v.t) filter (where v.fecha between p_hasta - 59 and p_hasta - 30), 0), 1) as t_30_previos,
           round(sum(v.fob_usd) filter (where v.valido and v.en_ventana)
                 / nullif(sum(v.t) filter (where v.valido and v.en_ventana), 0), 2) as fob_t,
           round(sum(v.cif_usd) filter (where v.valido and v.en_ventana)
                 / nullif(sum(v.t) filter (where v.valido and v.en_ventana), 0), 2) as cif_t,
           coalesce(bool_and(v.aduana = '262' and not v.fuera) filter (where v.en_ventana), false) as comparable,
           max(v.fecha) filter (where v.en_ventana) as ultima,
           round(coalesce(sum(v.t) filter (where v.propia and v.en_ventana), 0), 1) as propia_t,
           coalesce(jsonb_agg(distinct v.aduana) filter (where v.en_ventana), '[]'::jsonb) as aduanas
      from v group by v.ruc
  ),
  m0 as (
    select k.ruc, i.marca, sum(i.t) as t
      from i
      join (select distinct v.ruc, v.aduana, v.anio, v.numero from v where v.en_ventana) k
        on k.aduana = i.aduana and k.anio = i.anio and k.numero = i.numero
     where i.t > 0
     group by k.ruc, i.marca
  ),
  m as (
    select m0.ruc, jsonb_agg(jsonb_build_object('marca', m0.marca, 'toneladas', round(m0.t, 1),
                                                'propia', m0.marca = any (pp.a))
                             order by m0.t desc) as marcas
      from m0 cross join propias pp group by m0.ruc
  ),
  cl as (
    select distinct on (public.mercado_ruc(c.nit_ruc)) public.mercado_ruc(c.nit_ruc) as ruc, c.id
      from public.clientes c
     where length(public.mercado_ruc(c.nit_ruc)) >= 8
     order by public.mercado_ruc(c.nit_ruc), c.creado_en
  ),
  pri as (
    select public.mercado_ruc(x.importador_ruc) as ruc, min(x.fecha_numeracion) as primera
      from public.mercado_importaciones x
     where x.subpartida = p_subpartida
       and (p_aduanas = 'todas' or (p_aduanas = 'desaguadero') = (x.aduana = '262'))
     group by 1
  ),
  pr as (
    select distinct on (public.mercado_ruc(p.nit)) public.mercado_ruc(p.nit) as ruc, p.id
      from public.prospectos p
     where length(public.mercado_ruc(p.nit)) >= 8 and p.estado <> 'perdido'
     order by public.mercado_ruc(p.nit), p.movimiento_en desc
  )
  select a.ruc, a.importador, a.toneladas, a.declaraciones, a.t_30, a.t_30_previos, a.fob_t, a.cif_t, a.comparable,
         pri.primera, a.ultima, a.propia_t, coalesce(m.marcas, '[]'::jsonb), a.aduanas, cl.id, pr.id
    from agg a
    left join m on m.ruc = a.ruc
    left join cl on cl.ruc = a.ruc
    left join pr on pr.ruc = a.ruc
    left join pri on pri.ruc = a.ruc
$$;

create or replace function public.mercado_comprador(p_ruc text, p_subpartida text default '1208100000', p_semanas integer default 8)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_ruc   text := public.mercado_ruc(p_ruc);
  v_hasta date;
  v_desde date;
  f       record;
  v_cli   uuid;
  v_pros  uuid;
  v_conv  uuid;
  v_lista jsonb;
  v_res   jsonb;
begin
  if not (public.puede_ver_mercado() or coalesce(auth.role(), '') = 'service_role') then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  if v_ruc is null then raise exception 'Indique el RUC.'; end if;
  if not exists (select 1 from public.mercado_subpartidas where subpartida = p_subpartida) then
    raise exception 'Subpartida no vigilada.';
  end if;
  p_semanas := greatest(2, least(coalesce(p_semanas, 8), 26));
  v_hasta := public.mercado_compradores_hasta(p_subpartida, 'todas');
  if v_hasta is null then return jsonb_build_object('hay_datos', false); end if;
  v_desde := v_hasta - (7 * p_semanas - 1);

  select * into f from public.mercado_compradores_filas(p_subpartida, 'todas', v_desde, v_hasta) x where x.ruc = v_ruc;
  if not found then
    return jsonb_build_object('hay_datos', false, 'ruc', v_ruc, 'subpartida', p_subpartida,
      'otras_subpartidas', coalesce((select jsonb_agg(distinct s.subpartida) from public.mercado_importaciones s
                                      where public.mercado_ruc(s.importador_ruc) = v_ruc), '[]'::jsonb));
  end if;
  v_cli := case when f.cliente_id is not null and public.puede_ver_precio(f.cliente_id) then f.cliente_id end;
  select p.id, p.conversacion_id into v_pros, v_conv from public.prospectos p
   where p.id = f.prospecto_id and public.prospecto_puede_ver(p.comercial_id);

  -- Nuestra lista vigente en los puntos comparables con la SUNAT (Precios → Mercado).
  select coalesce(jsonb_agg(jsonb_build_object('punto', c ->> 'punto_comparacion', 'incoterm', c ->> 'incoterm',
                                               'lugar', c ->> 'lugar', 'nuestro_precio', (c ->> 'nuestro_precio')::numeric)), '[]'::jsonb)
    into v_lista
    from jsonb_array_elements(coalesce(public.mercado_resumen(p_semanas) -> 'comparacion', '[]'::jsonb)) c
   where c ->> 'subpartida' = p_subpartida and c ->> 'punto_comparacion' in ('FOB', 'CIF');

  with s as (
    select s.*, s.peso_neto_kg / 1000.0 as t,
           (s.peso_neto_kg > 0 and s.fob_usd > 0 and public.mercado_precio_valido(s.subpartida, s.fob_usd / (s.peso_neto_kg / 1000.0))) as valido,
           date_trunc('week', s.fecha_numeracion)::date as semana
      from public.mercado_importaciones s
     where s.subpartida = p_subpartida and public.mercado_ruc(s.importador_ruc) = v_ruc
       and s.fecha_numeracion between v_desde and v_hasta
  ),
  semanas as (
    select g::date as semana from generate_series(date_trunc('week', v_desde), date_trunc('week', v_hasta), interval '7 days') g
  ),
  it as (
    select i.*, public.mercado_toneladas(i.cantidad, i.unidad) as t
      from public.mercado_items i
      join (select distinct aduana, anio, numero from s) k on k.aduana = i.aduana and k.anio = i.anio and k.numero = i.numero
     where i.subpartida = p_subpartida
  ),
  ultimas3 as (select * from s where s.fecha_numeracion > v_hasta - 21 and s.valido)
  select jsonb_build_object(
    'hay_datos', true,
    'ruc', v_ruc,
    'subpartida', p_subpartida,
    'subpartida_nombre', (select nombre from public.mercado_subpartidas where subpartida = p_subpartida),
    'desde', greatest(v_desde, (select min(fecha_numeracion) from public.mercado_importaciones where subpartida = p_subpartida)),
    'hasta', v_hasta,
    'importador', f.importador,
    'toneladas', f.toneladas, 'declaraciones', f.declaraciones,
    'camiones', round(f.toneladas / 29),
    't_30', f.t_30, 't_30_previos', f.t_30_previos,
    'tendencia_pct', case when f.t_30_previos > 0 then round((f.t_30 - f.t_30_previos) / f.t_30_previos * 100) end,
    'fob_t', f.fob_t, 'cif_t', f.cif_t, 'comparable', f.comparable,
    'fob_t_3sem', (select round(sum(fob_usd) / nullif(sum(t), 0), 2) from ultimas3),
    'cif_t_3sem', (select round(sum(cif_usd) / nullif(sum(t), 0), 2) from ultimas3),
    'primera', f.primera, 'ultima', f.ultima, 'propia_t', f.propia_t,
    'marcas', (select coalesce(jsonb_agg(m || jsonb_build_object('pct',
                 round((m ->> 'toneladas')::numeric / nullif((select sum((x ->> 'toneladas')::numeric) from jsonb_array_elements(f.marcas) x), 0) * 100))), '[]'::jsonb)
                 from jsonb_array_elements(f.marcas) m),
    'paises_origen', coalesce((select jsonb_agg(jsonb_build_object('pais', pais, 'toneladas', t) order by t desc)
                                 from (select coalesce(pais_origen, '?') as pais, round(sum(t), 1) as t from s group by 1) x), '[]'::jsonb),
    'entregas', coalesce((select jsonb_agg(jsonb_build_object('incoterm', inc, 'lugar', lugar, 'toneladas', t) order by t desc)
                            from (select upper(btrim(coalesce(incoterm, ''))) as inc,
                                         upper(btrim(regexp_replace(coalesce(lugar_entrega, ''), '-[0-9]+$', ''))) as lugar,
                                         round(sum(t), 1) as t
                                    from it group by 1, 2) x), '[]'::jsonb),
    'aduanas', (select jsonb_agg(jsonb_build_object('codigo', a, 'nombre', public.mercado_aduana_nombre(a)) order by a)
                  from jsonb_array_elements_text(f.aduanas) a),
    'semanas', (select jsonb_agg(jsonb_build_object(
                  'semana', w.semana,
                  'toneladas', (select round(sum(t), 1) from s where s.semana = w.semana),
                  'fob_t', (select round(sum(fob_usd) / nullif(sum(t), 0), 2) from s where s.semana = w.semana and s.valido))
                  order by w.semana) from semanas w),
    'otras_subpartidas', coalesce((select jsonb_agg(jsonb_build_object('subpartida', x.subpartida, 'nombre', ms.nombre, 'toneladas', x.t))
                                     from (select subpartida, round(sum(peso_neto_kg) / 1000.0, 1) as t from public.mercado_importaciones
                                            where public.mercado_ruc(importador_ruc) = v_ruc and subpartida <> p_subpartida
                                              and fecha_numeracion between v_desde and v_hasta group by 1) x
                                     join public.mercado_subpartidas ms on ms.subpartida = x.subpartida), '[]'::jsonb),
    'nuestra_lista', v_lista,
    'relacion', case when f.cliente_id is not null or f.propia_t > 0 then 'cliente'
                     when f.prospecto_id is not null then 'prospecto' else 'sin_contacto' end,
    'es_cliente_registrado', f.cliente_id is not null,
    'cliente', case when v_cli is not null then (select jsonb_build_object('id', c.id, 'razon_social', c.razon_social)
                                                   from public.clientes c where c.id = v_cli) end,
    'prospecto', case when v_pros is not null then (select jsonb_build_object('id', p.id, 'empresa', p.empresa, 'estado', p.estado)
                                                      from public.prospectos p where p.id = v_pros) end,
    'conversaciones', (select count(*) from public.wa_conversaciones w
                        where (v_cli is not null and w.cliente_id = v_cli) or (v_conv is not null and w.id = v_conv)),
    'cotizaciones', case when v_cli is not null then (select count(*) from public.cotizaciones c where c.cliente_id = v_cli) else 0 end,
    'oportunidades', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'tipo', o.tipo, 'detalle', o.detalle,
                                 'semana', o.semana, 'estado', o.estado) order by o.detectada_en desc)
                                 from public.mercado_oportunidades o
                                where o.ruc = v_ruc and o.subpartida = p_subpartida and o.estado = 'abierta'), '[]'::jsonb),
    'borrador', (select jsonb_build_object('id', b.id, 'contenido', b.contenido, 'datos_al', b.datos_al, 'modelo', b.modelo,
                                           'costo_usd', b.costo_usd, 'creado_en', b.creado_en)
                   from public.mercado_comprador_borradores b
                  where b.ruc = v_ruc and b.subpartida = p_subpartida order by b.creado_en desc limit 1)
  ) into v_res;
  return v_res;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Volver a leer las semanas publicadas con los productos nuevos (cada 10 minutos hasta terminar).
-- ---------------------------------------------------------------------------
update public.configuracion set actualizado_en = now() where clave = 'mercado_aduanas';
do $cron$
declare
  v_llamada text := $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
    perform cron.schedule('mercado-sunat-inicial', '*/10 * * * *', v_llamada);
  end if;
end
$cron$;

