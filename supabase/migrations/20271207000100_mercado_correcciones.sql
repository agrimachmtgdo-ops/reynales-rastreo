-- =============================================================================
-- Etapa 1 · correcciones del panel Mercado (encargo de Ronald, revisión del 13-dic-2026).
--   1. Compradores: la columna de marcas (y la parte propia) usa el peso neto de cada serie de la declaración,
--      no la cantidad del ítem (PURATOS PERU: 0,9 t, no 850). Ítem y declaración se unen por aduana, año,
--      número y serie = ítem, igual que en la participación. La suma de las marcas = toneladas del importador.
--   2. Panel de WhatsApp, «Este comprador»: toneladas, última compra y exportadores en TODAS las aduanas; el FOB
--      solo de las series comparables con frontera (misma regla del asterisco). El bloque del mercado sigue en
--      frontera y además informa las toneladas que entraron por otras aduanas.
--   3. FOB atípico: una serie comparable cuyo FOB por tonelada se aleja más de 30 % de la mediana de las series
--      comparables del mismo producto y ventana no entra en promedio, mínimo ni máximo; sus toneladas sí cuentan.
--      Criterio aprobado por Ronald el 13-dic. No cambia ni borra datos.
-- No edita las migraciones 20271012000100 ni 20271013000100: redefine sus funciones. Solo lectura, sin costos.
-- No toca la atención por WhatsApp del piloto (solicitudes, turnos, avisos, análisis de la IA).
-- Reversión: supabase/revertir/20271207000100_mercado_correcciones.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Series de la SUNAT con su exportador, en frontera o en todas las aduanas, con el FOB atípico marcado.
-- ---------------------------------------------------------------------------
-- fob_valido: comparable con frontera (Desaguadero, no entregada lejos, precio válido) y no atípica.
-- fob_atipico: comparable pero a más de 30 % de la mediana de las comparables de la ventana.
create or replace function public.mercado_series_aduanas(p_subpartida text, p_desde date, p_hasta date, p_todas_aduanas boolean)
returns table (
  aduana text, anio text, numero text, serie integer, fecha date, ruc text, importador text, pais_origen text,
  marca text, exportador text, propia boolean, toneladas numeric, fob_usd numeric, fob_valido boolean, fob_atipico boolean
) language sql stable security definer
set search_path = public as $$
  with
  s as (
    select s.aduana, s.anio, s.numero, s.serie, s.fecha_numeracion, public.mercado_ruc(s.importador_ruc) as ruc,
           s.importador, s.pais_origen, s.fob_usd, coalesce(s.peso_neto_kg, 0) / 1000.0 as t
      from public.mercado_importaciones s
     where s.subpartida = p_subpartida and (p_todas_aduanas or s.aduana = '262')
       and s.fecha_numeracion between p_desde and p_hasta
  ),
  i as (
    select i.aduana, i.anio, i.numero, i.item, i.marca,
           upper(btrim(coalesce(i.incoterm, ''))) as inc,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar,
           i.sec_proveedor, i.sec_factura
      from public.mercado_items i
     where i.subpartida = p_subpartida and (p_todas_aduanas or i.aduana = '262')
       and i.fecha_numeracion between p_desde - 7 and p_hasta + 7
  ),
  -- Un ítem por serie (hoy la unión es 1:1; si llegara a haber dos, se toma el primero y la serie no se duplica).
  it as (
    select distinct on (i.aduana, i.anio, i.numero, i.item) i.aduana, i.anio, i.numero, i.item, i.marca
      from i order by i.aduana, i.anio, i.numero, i.item, i.sec_proveedor, i.sec_factura
  ),
  -- Regla del asterisco: una declaración entregada lejos de la frontera (CPT/CIP/DAP… a Lima, Arequipa…) no es comparable.
  d as (
    select i.aduana, i.anio, i.numero,
           bool_or(i.inc in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') and i.lugar not like '%DESAGUADERO%') as fuera
      from i group by i.aduana, i.anio, i.numero
  ),
  b as (
    select s.*, it.marca,
           (s.aduana = '262' and not coalesce(d.fuera, false) and s.t > 0 and coalesce(s.fob_usd, 0) > 0
            and public.mercado_precio_valido(p_subpartida, s.fob_usd / nullif(s.t, 0))) as comparable
      from s
      left join it on it.aduana = s.aduana and it.anio = s.anio and it.numero = s.numero and it.item = s.serie::text
      left join d on d.aduana = s.aduana and d.anio = s.anio and d.numero = s.numero
  ),
  -- Mediana del FOB por tonelada de las series comparables del producto en la ventana (frontera).
  med as (
    select percentile_cont(0.5) within group (order by b.fob_usd / b.t) as m from b where b.comparable
  ),
  x as (
    select b.*, (b.comparable and med.m > 0 and abs(b.fob_usd / b.t / med.m - 1) > 0.30) as atipico
      from b cross join med
  )
  select x.aduana, x.anio, x.numero, x.serie, x.fecha_numeracion, x.ruc, x.importador, x.pais_origen,
         x.marca, public.mercado_exportador(x.marca), public.mercado_marca_propia(x.marca), x.t, x.fob_usd,
         x.comparable and not x.atipico, x.atipico
    from x
$$;
comment on function public.mercado_series_aduanas(text, date, date, boolean) is
  'Series de la SUNAT (peso neto por serie) con exportador; fob_valido = comparable con frontera y a no más de 30 % de la mediana de la ventana.';
revoke all on function public.mercado_series_aduanas(text, date, date, boolean) from public, anon, authenticated;
grant execute on function public.mercado_series_aduanas(text, date, date, boolean) to service_role;

-- La de frontera (participación y bloque del mercado) queda igual por fuera; ahora deja fuera el FOB atípico.
create or replace function public.mercado_series_exportador(p_subpartida text, p_desde date, p_hasta date)
returns table (
  aduana text, anio text, numero text, serie integer, fecha date, ruc text, importador text, pais_origen text,
  marca text, exportador text, propia boolean, toneladas numeric, fob_usd numeric, fob_valido boolean
) language sql stable security definer
set search_path = public as $$
  select x.aduana, x.anio, x.numero, x.serie, x.fecha, x.ruc, x.importador, x.pais_origen,
         x.marca, x.exportador, x.propia, x.toneladas, x.fob_usd, x.fob_valido
    from public.mercado_series_aduanas(p_subpartida, p_desde, p_hasta, false) x
$$;
revoke all on function public.mercado_series_exportador(text, date, date) from public, anon, authenticated;
grant execute on function public.mercado_series_exportador(text, date, date) to service_role;

comment on function public.mercado_participacion(text, date, date, text) is
  'Toneladas (peso neto por serie), participación y FOB por tonelada (series comparables con frontera, sin las atípicas a más de 30 % de la mediana) de cada exportador en Desaguadero, por mes o por comprador.';

-- ---------------------------------------------------------------------------
-- 2. Compradores: marcas y parte propia con el peso neto de la serie.
--    Igual a 20271012000100 salvo: «i» trae el ítem; «ip» une un ítem por serie; «v» toma la marca de su serie;
--    «m0» suma el peso de las series (no la cantidad del ítem).
-- ---------------------------------------------------------------------------
create or replace function public.mercado_compradores_filas(p_subpartida text, p_aduanas text, p_desde date, p_hasta date)
returns table (
  ruc text, importador text, toneladas numeric, declaraciones bigint, t_30 numeric, t_30_previos numeric,
  fob_t numeric, cif_t numeric, comparable boolean, primera date, ultima date, propia_t numeric,
  marcas jsonb, aduanas jsonb, cliente_id uuid, prospecto_id uuid
) language sql stable security definer
set search_path = public as $$
  with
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
    select i.aduana, i.anio, i.numero, i.item, i.sec_proveedor, i.sec_factura,
           coalesce(public.mercado_exportador(i.marca), 'SIN MARCA') as marca,
           public.mercado_marca_propia(i.marca) as es_propia,
           upper(btrim(coalesce(i.incoterm, ''))) as inc,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar
      from public.mercado_items i
     where i.subpartida = p_subpartida
       and i.fecha_numeracion between least(p_desde, p_hasta - 59) - 7 and p_hasta + 7
  ),
  ip as (
    select distinct on (i.aduana, i.anio, i.numero, i.item) i.aduana, i.anio, i.numero, i.item, i.marca, i.es_propia
      from i order by i.aduana, i.anio, i.numero, i.item, i.sec_proveedor, i.sec_factura
  ),
  d as (
    select i.aduana, i.anio, i.numero,
           bool_or(i.inc in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') and i.lugar not like '%DESAGUADERO%') as fuera
      from i group by i.aduana, i.anio, i.numero
  ),
  v as (
    select s.*, coalesce(d.fuera, false) as fuera, coalesce(ip.es_propia, false) as propia,
           coalesce(ip.marca, 'SIN MARCA') as marca,
           (s.t > 0 and s.fob_usd > 0 and public.mercado_precio_valido(p_subpartida, s.fob_usd / s.t)) as valido,
           s.fecha >= p_desde as en_ventana
      from s
      left join ip on ip.aduana = s.aduana and ip.anio = s.anio and ip.numero = s.numero and ip.item = s.serie::text
      left join d on d.aduana = s.aduana and d.anio = s.anio and d.numero = s.numero
  ),
  agg as (
    select v.ruc,
           (array_agg(v.importador order by v.fecha desc))[1] as importador,
           round(coalesce(sum(v.t) filter (where v.en_ventana), 0), 1) as toneladas,
           count(distinct (v.aduana, v.anio, v.numero)) filter (where v.en_ventana) as declaraciones,
           round(coalesce(sum(v.t) filter (where v.fecha > p_hasta - 30), 0), 1) as t_30,
           round(coalesce(sum(v.t) filter (where v.fecha between greatest(p_desde, p_hasta - 59) and p_hasta - 30), 0), 1) as t_30_previos,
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
    select v.ruc, v.marca, bool_or(v.propia) as propia, sum(v.t) as t
      from v
     where v.en_ventana and v.t > 0
     group by v.ruc, v.marca
  ),
  m as (
    select m0.ruc, jsonb_agg(jsonb_build_object('marca', m0.marca, 'toneladas', round(m0.t, 1), 'propia', m0.propia)
                             order by m0.t desc) as marcas
      from m0 group by m0.ruc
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

-- ---------------------------------------------------------------------------
-- 3. Panel «Mercado» de la conversación: comprador en todas las aduanas, otras aduanas y FOB atípico.
--    Igual a 20271013000100 salvo los bloques A (atipicas, otras_aduanas_t, otras_aduanas_pct) y B (todas las aduanas).
-- ---------------------------------------------------------------------------
create or replace function public.mercado_contexto_conversacion(p_conversacion uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_conv     public.wa_conversaciones;
  v_inc      text;
  v_analizado timestamptz;
  v_producto text;
  v_pais     text;
  v_sub      text;
  v_sub_nom  text;
  v_prod     uuid;
  v_hasta    date;
  v_desde    date;
  v_desde9   date;
  v_ruc      text;
  v_origen_ruc text;
  v_pros     public.prospectos;
  v_mercado  jsonb;
  v_precios  jsonb;
  v_comprador jsonb;
  v_sugeridos jsonb;
begin
  if not public.puede_ver_mercado() then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  perform public.wa_exigir(p_conversacion);
  select * into v_conv from public.wa_conversaciones where id = p_conversacion;
  if not found then raise exception 'Conversación no encontrada.'; end if;

  -- Producto y país del último análisis de la IA que los trae.
  select a.datos ->> 'producto', a.pais, a.datos ->> 'incoterm', a.analizado_en
    into v_producto, v_pais, v_inc, v_analizado
    from public.wa_analisis a
   where a.conversacion_id = p_conversacion and a.estado = 'hecho' and nullif(btrim(a.datos ->> 'producto'), '') is not null
   order by a.hasta_momento desc limit 1;
  v_pais := coalesce(v_pais, (select a.pais from public.wa_analisis a where a.conversacion_id = p_conversacion and a.pais is not null
                                  order by a.hasta_momento desc limit 1));
  if v_producto is null then
    return jsonb_build_object('disponible', false, 'motivo', 'La IA todavía no detectó el producto de esta conversación.');
  end if;
  if public.mercado_norm(coalesce(v_pais, '')) not in ('PERU', 'PE') then
    return jsonb_build_object('disponible', false, 'producto', v_producto, 'pais', v_pais,
                              'motivo', 'El mercado de la SUNAT es del Perú: esta consulta es de ' || coalesce(v_pais, 'un país sin detectar') || '.');
  end if;
  v_sub := public.mercado_subpartida_de_texto(v_producto);
  if v_sub is null then
    return jsonb_build_object('disponible', false, 'producto', v_producto, 'pais', v_pais,
                              'motivo', 'El producto «' || v_producto || '» no tiene una subpartida vigilada en la SUNAT.');
  end if;
  select nombre, producto_id into v_sub_nom, v_prod from public.mercado_subpartidas where subpartida = v_sub;
  v_hasta := public.mercado_compradores_hasta(v_sub, 'todas');
  if v_hasta is null then
    return jsonb_build_object('disponible', false, 'producto', v_producto, 'pais', v_pais, 'subpartida', v_sub,
                              'motivo', 'Todavía no hay datos de la SUNAT.');
  end if;
  v_desde := v_hasta - 29;                                  -- 30 días
  v_desde9 := date_trunc('week', v_hasta)::date - 56;       -- 9 semanas completas

  -- Bloque A: mercado del producto en frontera (Desaguadero), últimos 30 días; FOB sin las series atípicas.
  with s as (select * from public.mercado_series_aduanas(v_sub, v_desde, v_hasta, false)),
  ex as (
    select coalesce(s.exportador, 'Sin marca') as exportador, bool_or(s.propia) as propia, sum(s.toneladas) as t,
           sum(s.fob_usd) filter (where s.fob_valido) / nullif(sum(s.toneladas) filter (where s.fob_valido), 0) as fob_t
      from s group by 1
  ),
  rk as (select ex.*, row_number() over (order by ex.t desc, ex.exportador) as puesto,
                ex.t / nullif(sum(ex.t) over (), 0) * 100 as pct from ex),
  dec as (
    select sum(s.fob_usd) / nullif(sum(s.toneladas), 0) as fob_t
      from s where s.fob_valido group by s.aduana, s.anio, s.numero
  ),
  otras as (
    select coalesce(sum(o.peso_neto_kg), 0) / 1000.0 as t
      from public.mercado_importaciones o
     where o.subpartida = v_sub and o.aduana <> '262' and o.fecha_numeracion between v_desde and v_hasta
  )
  select jsonb_build_object(
    'desde', v_desde, 'hasta', v_hasta, 'semana_leida', date_trunc('week', v_hasta)::date,
    'toneladas', round(coalesce((select sum(toneladas) from s), 0), 1),
    'importadores', (select count(distinct ruc) from s where ruc is not null),
    'toneladas_comparables', round(coalesce((select sum(toneladas) from s where fob_valido), 0), 1),
    'fob_promedio', round((select sum(fob_usd) / nullif(sum(toneladas), 0) from s where fob_valido), 2),
    'fob_minimo', round((select min(fob_t) from dec)),
    'fob_maximo', round((select max(fob_t) from dec)),
    'atipicas', (select count(distinct (aduana, anio, numero)) from s where fob_atipico),
    'otras_aduanas_t', round((select t from otras), 1),
    'otras_aduanas_pct', round((select t from otras) / nullif((select t from otras) + coalesce((select sum(toneladas) from s), 0), 0) * 100, 1),
    'exportadores', coalesce((select jsonb_agg(jsonb_build_object('puesto', puesto, 'exportador', exportador, 'toneladas', round(t, 1),
                                'participacion', round(pct, 1), 'fob_t', round(fob_t, 2), 'propia', propia) order by puesto)
                                from rk where puesto <= 5), '[]'::jsonb),
    'propia', (select jsonb_build_object('puesto', puesto, 'exportador', exportador, 'toneladas', round(t, 1),
                                           'participacion', round(pct, 1), 'fob_t', round(fob_t, 2))
                   from rk where propia order by puesto limit 1)
  ) into v_mercado;

  -- Nuestra lista vigente y el mínimo autorizado del producto (nunca costos).
  select coalesce(jsonb_agg(jsonb_build_object('incoterm', r.incoterm, 'lugar', u.nombre, 'pais_lugar', u.pais,
                                              'lista', r.precio_lista, 'minimo', r.precio_piso,
                                              'principal', false)
                            order by (upper(r.incoterm) = upper(coalesce(v_inc, ''))) desc,
                                     (r.incoterm = 'CPT') desc, (u.pais = 'PE') desc, r.incoterm, u.nombre), '[]'::jsonb)
    into v_precios
    from public.precios_referencia r
    left join public.ubicaciones u on u.id = r.lugar_id
   where v_prod is not null and r.producto_id = v_prod
     and r.vigente_desde <= current_date and (r.vigente_hasta is null or r.vigente_hasta >= current_date);
  if jsonb_array_length(v_precios) > 0 then
    v_precios := jsonb_set(v_precios, '{0,principal}', 'true'::jsonb);
  end if;

  -- RUC: primero el del cliente de la conversación; si no, el del prospecto.
  if v_conv.cliente_id is not null then
    select public.mercado_ruc(c.nit_ruc) into v_ruc from public.clientes c where c.id = v_conv.cliente_id;
    if v_ruc is not null and length(v_ruc) >= 8 then v_origen_ruc := 'cliente'; else v_ruc := null; end if;
  end if;
  select * into v_pros from public.prospectos where conversacion_id = p_conversacion;
  if v_ruc is null and v_pros.id is not null and length(public.mercado_ruc(v_pros.nit)) >= 8 then
    v_ruc := public.mercado_ruc(v_pros.nit);
    v_origen_ruc := 'prospecto';
  end if;

  if v_ruc is not null then
    -- Bloque B: este comprador, 9 semanas, todas las aduanas. FOB solo de las series comparables con frontera y no
    -- atípicas (la mediana es la del producto en la ventana, no solo la de este comprador).
    with s as (select * from public.mercado_series_aduanas(v_sub, v_desde9, v_hasta, true) x where x.ruc = v_ruc),
    ex as (
      select coalesce(s.exportador, 'Sin marca') as exportador, bool_or(s.propia) as propia, sum(s.toneladas) as t,
             sum(s.fob_usd) filter (where s.fob_valido) / nullif(sum(s.toneladas) filter (where s.fob_valido), 0) as fob_t,
             max(s.fecha) as ultima
        from s group by 1
    )
    select jsonb_build_object(
      'ruc', v_ruc, 'origen', v_origen_ruc, 'desde', v_desde9, 'hasta', v_hasta,
      'importador', coalesce((select (array_agg(importador order by fecha desc))[1] from s),
                             (select (array_agg(importador order by fecha_numeracion desc))[1] from public.mercado_importaciones
                               where public.mercado_ruc(importador_ruc) = v_ruc)),
      'toneladas', round(coalesce((select sum(toneladas) from s), 0), 1),
      'ultima_compra', (select max(fecha) from s),
      'aduanas', coalesce((select jsonb_agg(distinct aduana) from s), '[]'::jsonb),
      'atipicas', (select count(distinct (aduana, anio, numero)) from s where fob_atipico),
      'exportadores', coalesce((select jsonb_agg(jsonb_build_object('exportador', exportador, 'toneladas', round(t, 1), 'fob_t', round(fob_t, 2),
                                  'ultima', ultima, 'propia', propia) order by t desc) from ex), '[]'::jsonb),
      'propia_t', round(coalesce((select sum(t) from ex where propia), 0), 1),
      'propia_pct', round((select sum(t) filter (where propia) / nullif(sum(t), 0) * 100 from ex), 1)
    ) into v_comprador;
  else
    -- Sin RUC: hasta 3 importadores de la subpartida con nombre parecido al del perfil o al de la empresa del prospecto.
    with buscado as (
      select public.mercado_nombre_palabras(concat_ws(' ', v_conv.nombre_perfil, v_pros.empresa)) as w,
             array_remove(array[public.mercado_norm(v_conv.nombre_perfil), public.mercado_norm(v_pros.empresa)], '') as n
    ),
    imp as (
      select public.mercado_ruc(s.importador_ruc) as ruc, (array_agg(s.importador order by s.fecha_numeracion desc))[1] as importador,
             sum(s.peso_neto_kg) / 1000.0 as t, max(s.fecha_numeracion) as ultima
        from public.mercado_importaciones s
       where s.subpartida = v_sub and s.fecha_numeracion between v_desde9 and v_hasta
         and public.mercado_ruc(s.importador_ruc) is not null
       group by 1
    ),
    puntaje as (
      select imp.*, cardinality(array(select unnest(public.mercado_nombre_palabras(imp.importador)) intersect select unnest(b.w))) as comunes,
             exists (select 1 from unnest(b.n) x
                      where length(x) >= 5 and (position(x in public.mercado_norm(imp.importador)) > 0
                                                or position(public.mercado_norm(imp.importador) in x) > 0)) as contiene
        from imp cross join buscado b
    )
    select coalesce(jsonb_agg(jsonb_build_object('ruc', ruc, 'importador', importador, 'toneladas', round(t, 1), 'ultima', ultima)
                              order by contiene desc, comunes desc, t desc), '[]'::jsonb)
      into v_sugeridos
      from (select * from puntaje where comunes > 0 or contiene order by contiene desc, comunes desc, t desc limit 3) x;
  end if;

  return jsonb_build_object(
    'disponible', true,
    'producto', v_producto, 'pais', v_pais, 'subpartida', v_sub, 'subpartida_nombre', v_sub_nom,
    'analizado_en', v_analizado,
    'mercado', v_mercado,
    'precios', v_precios,
    'ruc', v_ruc,
    'comprador', v_comprador,
    'sugeridos', coalesce(v_sugeridos, '[]'::jsonb),
    'prospecto_id', v_pros.id,
    'es_cliente', v_conv.cliente_id is not null
  );
end $$;
comment on function public.mercado_contexto_conversacion(uuid) is
  'Panel «Mercado» de una conversación de WhatsApp (Etapa 1): mercado en frontera 30 días (sin FOB atípico, con otras aduanas), lista y mínimo, comprador 9 semanas en todas las aduanas o sugeridos. Solo lectura, sin costos.';
revoke all on function public.mercado_contexto_conversacion(uuid) from public, anon;
grant execute on function public.mercado_contexto_conversacion(uuid) to authenticated, service_role;
