-- =============================================================================
-- Comercial → Compradores: periodo que cuadra (pedido de Ronald 2026-12-10, caso Nutrisumaq).
--   * El periodo son semanas completas de la SUNAT (lunes a domingo), 9 por omisión = todo lo leído.
--   * La fecha final es la última leída de la SUNAT (no la última compra del producto).
--   * La tendencia (30 días frente a los 30 anteriores) solo usa compras dentro del periodo,
--     así el total nunca es menor que lo que suma la tendencia.
-- Reversión: supabase/revertir/20270714000100_compradores_periodo.sql
-- =============================================================================
set search_path = public, extensions;

create or replace function public.mercado_compradores_hasta(p_subpartida text, p_aduanas text)
returns date language sql stable security definer
set search_path = public as $$
  -- Última fecha leída de la SUNAT en esas aduanas (todos los productos): un producto sin compras
  -- recientes no acorta el periodo.
  select max(fecha_numeracion) from public.mercado_importaciones
   where (p_aduanas = 'todas' or (p_aduanas = 'desaguadero') = (aduana = '262'))
$$;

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

create or replace function public.mercado_compradores(p_subpartida text default '1208100000', p_aduanas text default 'desaguadero',
                                                      p_semanas integer default 9)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_hasta date;
  v_desde date;
  v_desde_datos date;
  v_meses numeric;
  v_res jsonb;
begin
  if not public.puede_ver_mercado() then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  if p_aduanas not in ('desaguadero', 'otras', 'todas') then raise exception 'Aduanas no válidas.'; end if;
  if not exists (select 1 from public.mercado_subpartidas where subpartida = p_subpartida) then
    raise exception 'Subpartida no vigilada.';
  end if;
  p_semanas := greatest(2, least(coalesce(p_semanas, 9), 26));
  v_hasta := public.mercado_compradores_hasta(p_subpartida, p_aduanas);
  if v_hasta is null or not exists (select 1 from public.mercado_importaciones
       where subpartida = p_subpartida and (p_aduanas = 'todas' or (p_aduanas = 'desaguadero') = (aduana = '262'))) then
    return jsonb_build_object('hay_datos', false, 'subpartida', p_subpartida, 'aduanas', p_aduanas);
  end if;
  v_desde := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);  -- semanas completas de la SUNAT (lunes)
  select greatest(min(fecha_numeracion), v_desde) into v_desde_datos from public.mercado_importaciones
   where subpartida = p_subpartida and (p_aduanas = 'todas' or (p_aduanas = 'desaguadero') = (aduana = '262'));
  v_meses := greatest((v_hasta - v_desde_datos + 1) / 30.44, 0.25);

  with f as (
    select f.*, row_number() over (order by f.toneladas desc, f.ruc) as n
      from public.mercado_compradores_filas(p_subpartida, p_aduanas, v_desde, v_hasta) f
     where f.toneladas > 0
  ),
  op as (
    select distinct on (o.ruc) o.ruc, o.id, o.tipo, o.detalle, o.semana
      from public.mercado_oportunidades o
     where o.estado = 'abierta' and o.subpartida = p_subpartida
     order by o.ruc, o.detectada_en desc
  ),
  tot as (select sum(toneladas) as t, count(*) as n, sum(propia_t) as propia_t,
                 count(*) filter (where propia_t > 0) as con_propia from f),
  filas as (
    select f.*, op.id as oportunidad_id, op.tipo as oportunidad_tipo, op.detalle as oportunidad_detalle,
           c.razon_social as cliente,
           (f.cliente_id is not null) as es_cliente_registrado,
           case when f.cliente_id is not null or f.propia_t > 0 then 'cliente'
                when f.prospecto_id is not null then 'prospecto'
                else 'sin_contacto' end as relacion,
           case when f.cliente_id is not null and public.puede_ver_precio(f.cliente_id) then f.cliente_id end as cliente_visible,
           case when f.prospecto_id is not null
                 and exists (select 1 from public.prospectos p where p.id = f.prospecto_id and public.prospecto_puede_ver(p.comercial_id))
                then f.prospecto_id end as prospecto_visible
      from f
      left join op on op.ruc = f.ruc
      left join public.clientes c on c.id = f.cliente_id and public.puede_ver_precio(c.id)
  )
  select jsonb_build_object(
    'hay_datos', true,
    'subpartida', p_subpartida,
    'aduanas', p_aduanas,
    'desde', v_desde_datos,
    'hasta', v_hasta,
    'meses', round(v_meses, 2),
    'ultima_lectura', (select max(leido_en) from public.mercado_lecturas where ok),
    'resumen', jsonb_build_object(
       'compradores', (select n from tot),
       'toneladas', round((select t from tot), 1),
       'top10_pct', round((select sum(toneladas) from f where n <= 10) / nullif((select t from tot), 0) * 100, 1),
       'camiones_mes', round((select t from tot) / v_meses / 29),
       'propia_t', round((select propia_t from tot), 1),
       'propia_pct', round((select propia_t from tot) / nullif((select t from tot), 0) * 100, 1),
       'compradores_propia', (select con_propia from tot),
       'oportunidades', (select count(*) from filas where oportunidad_id is not null),
       'oportunidades_por_tipo', coalesce((select jsonb_object_agg(tipo, n) from (
            select oportunidad_tipo as tipo, count(*) as n from filas where oportunidad_id is not null group by 1) x), '{}'::jsonb)),
    'compradores', coalesce((select jsonb_agg(jsonb_build_object(
       'ruc', ruc, 'importador', importador, 'toneladas', toneladas, 'declaraciones', declaraciones,
       'compra_mes', round(toneladas / v_meses, 1),
       't_30', t_30, 't_30_previos', t_30_previos,
       'tendencia_pct', case when t_30_previos > 0 then round((t_30 - t_30_previos) / t_30_previos * 100) end,
       'fob_t', fob_t, 'cif_t', cif_t, 'comparable', comparable,
       'primera', primera, 'ultima', ultima, 'propia_t', propia_t, 'marcas', marcas,
       'aduanas', (select jsonb_agg(jsonb_build_object('codigo', a, 'nombre', public.mercado_aduana_nombre(a)) order by a)
                     from jsonb_array_elements_text(aduanas) a),
       'relacion', relacion, 'es_cliente_registrado', es_cliente_registrado,
       'cliente_id', cliente_visible, 'cliente', cliente, 'prospecto_id', prospecto_visible,
       'oportunidad', case when oportunidad_id is not null then jsonb_build_object(
                         'id', oportunidad_id, 'tipo', oportunidad_tipo, 'detalle', oportunidad_detalle) end)
       order by n) from filas), '[]'::jsonb),
    'oportunidades', coalesce((select jsonb_agg(jsonb_build_object(
       'id', o.id, 'tipo', o.tipo, 'ruc', o.ruc, 'importador', o.importador, 'semana', o.semana, 'detalle', o.detalle,
       'datos', o.datos, 'detectada_en', o.detectada_en) order by
         case o.tipo when 'cliente_bajo' then 1 when 'crece' then 2 else 3 end, o.detectada_en desc)
       from public.mercado_oportunidades o
      where o.estado = 'abierta' and o.subpartida = p_subpartida
        and (p_aduanas = 'todas' or exists (select 1 from filas fl where fl.ruc = o.ruc))), '[]'::jsonb)
  ) into v_res;
  return v_res;
end $$;

create or replace function public.mercado_comprador(p_ruc text, p_subpartida text default '1208100000', p_semanas integer default 9)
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
  p_semanas := greatest(2, least(coalesce(p_semanas, 9), 26));
  v_hasta := public.mercado_compradores_hasta(p_subpartida, 'todas');
  if v_hasta is null then return jsonb_build_object('hay_datos', false); end if;
  v_desde := date_trunc('week', v_hasta)::date - 7 * (p_semanas - 1);  -- semanas completas de la SUNAT (lunes)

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
