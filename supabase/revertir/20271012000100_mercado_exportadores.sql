-- =============================================================================
-- Reversión de 20271012000100_mercado_exportadores.sql (Etapa 1 · PR 1).
-- Borra la tabla de equivalencias y las funciones nuevas y deja mercado_compradores_filas como en
-- 20270714000100_compradores_periodo.sql (marcas tal como vienen de la SUNAT).
-- =============================================================================
set search_path = public, extensions;

drop function if exists public.mercado_clasificar_marca(text, text, text, boolean, text);
drop function if exists public.mercado_marcas_por_clasificar(date, date);
drop function if exists public.mercado_participacion(text, date, date, text);
drop function if exists public.mercado_series_exportador(text, date, date);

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

drop function if exists public.mercado_marca_propia(text);
drop function if exists public.mercado_exportador(text);
drop table if exists public.mercado_marcas;
drop function if exists public.mercado_marca_norm(text);
