-- =============================================================================
-- Etapa 1 · PR 1: equivalencias de marcas y participación por exportador (encargo de Ronald, 12-dic-2026).
--   * mercado_marcas: une las formas de escribir una marca de la SUNAT («CAINSA SRL», «CAINSA  SRL», «CAINSA»)
--     y dice a qué exportador boliviano pertenece y de qué tipo es. La mantiene Ronald (gerencia); escriben
--     administración y gerencia, leen quienes ven el mercado.
--   * mercado_exportador(marca): exportador de la tabla; si la marca no está, la marca limpia; sin marca = null.
--   * mercado_participacion(subpartida, desde, hasta, 'mes' | 'comprador'): toneladas, participación y FOB por
--     tonelada de cada exportador en la aduana de Desaguadero (frontera). Las toneladas salen del peso neto de
--     cada serie de la declaración (ítem = serie), así una declaración de dos series no se cuenta dos veces.
--     El FOB sale solo de las series comparables con frontera (misma regla del asterisco que Compradores).
--   * mercado_marcas_por_clasificar(): marcas de origen Bolivia en la ventana que no están en la tabla.
--   * mercado_clasificar_marca(): alta o cambio de una fila de la tabla (administración y gerencia).
--   * mercado_compradores_filas: la columna de marcas une variantes con mercado_exportador (cambio mínimo
--     sobre 20270714000100_compradores_periodo.sql).
-- Todo es de solo lectura salvo la tabla de equivalencias. No toca la atención por WhatsApp del piloto.
-- Reversión: supabase/revertir/20271012000100_mercado_exportadores.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Tabla de equivalencias.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_marca_norm(p text)
returns text language sql immutable
set search_path = public as $$
  -- «CAINSA  SRL» y «CAINSA SRL» → «CAINSASRL»; «S/M» y parecidas → null (sin marca).
  select nullif(upper(regexp_replace(public.mercado_marca_limpia(p), '[^A-Za-z0-9]', '', 'g')), '')
$$;
comment on function public.mercado_marca_norm(text) is 'Clave de una marca de la SUNAT: solo letras y números en mayúsculas; null si no hay marca.';

create table public.mercado_marcas (
  marca_norm      text primary key check (marca_norm ~ '^[A-Z0-9]+$'),
  marca           text not null check (length(btrim(marca)) between 1 and 80),
  exportador      text not null check (length(btrim(exportador)) between 1 and 80),
  tipo            text not null default 'por_confirmar'
                  check (tipo in ('exportador', 'propia', 'marca_producto', 'por_confirmar')),
  confirmada      boolean not null default false,
  nota            text check (nota is null or length(nota) <= 300),
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.mercado_marcas is
  'Equivalencias de marcas de la SUNAT: a qué exportador boliviano pertenece cada forma de escribir una marca. La mantiene gerencia.';

alter table public.mercado_marcas enable row level security;
create policy mercado_marcas_leer on public.mercado_marcas for select to authenticated using (public.puede_ver_mercado());
create policy mercado_marcas_escribir on public.mercado_marcas for insert to authenticated with check (public.puede_fijar_precios());
create policy mercado_marcas_cambiar on public.mercado_marcas for update to authenticated
  using (public.puede_fijar_precios()) with check (public.puede_fijar_precios());
create policy mercado_marcas_borrar on public.mercado_marcas for delete to authenticated using (public.puede_fijar_precios());
revoke all on public.mercado_marcas from anon;
grant select, insert, update, delete on public.mercado_marcas to authenticated;
grant select, insert, update, delete on public.mercado_marcas to service_role;

-- Carga inicial (sección 5 de la especificación, aprobada el 12-dic): confirmadas las filas con exportador definido;
-- las demás quedan «por confirmar» y las clasifica Ronald.
insert into public.mercado_marcas (marca_norm, marca, exportador, tipo, confirmada, nota) values
  ('GRANALIMENTO',           'GRAN ALIMENTO',             'Gran Alimento',         'exportador', true,  null),
  ('CAICO',                  'CAICO',                     'Caico',                 'exportador', true,  null),
  ('AGROTRAM',               'AGROTRAM',                  'Agrotram',              'exportador', true,  null),
  ('RTRADING',               'R TRADING',                 'R Trading',             'exportador', true,
     'Exportador que importa en el Perú con su propia empresa (R. Trading S.A.). Incluye R TRADING, R.TRADING y RTRADING.'),
  ('INCERSRL',               'INCER SRL',                 'Incer',                 'exportador', true,  null),
  ('AGROINDUSTRIASVARGASGG', 'AGROINDUSTRIAS VARGAS G.G', 'Agroindustrias Vargas', 'exportador', true,  null),
  ('CAINSASRL',              'CAINSA SRL',                'Cainsa',                'exportador', true,  'Incluye CAINSA SRL y «CAINSA  SRL».'),
  ('CAINSA',                 'CAINSA',                    'Cainsa',                'exportador', true,  null),
  ('DONCLAUDIO',             'DON CLAUDIO',               'Don Claudio',           'por_confirmar', false, null),
  ('GRANOS',                 'GRANOS',                    'Granos',                'por_confirmar', false, 'Por confirmar si es el mismo exportador que GRANOSOL.'),
  ('GRANOSOL',               'GRANOSOL',                  'Granosol',              'por_confirmar', false, 'Por confirmar si es el mismo exportador que GRANOS.'),
  ('RICO',                   'RICO',                      'Rico',                  'por_confirmar', false, null),
  ('INOLSA',                 'INOLSA',                    'Inolsa',                'por_confirmar', false, null),
  ('SANTACRUZ',              'SANTA CRUZ',                'Santa Cruz',            'por_confirmar', false, null),
  ('CARGILL',                'CARGILL',                   'Cargill',               'por_confirmar', false, null),
  ('PROLEGA',                'PROLEGA',                   'Prolega',               'por_confirmar', false, null),
  ('AGROPARTNERS',           'AGROPARTNERS',              'Agropartners',          'por_confirmar', false, null),
  ('INDAPO',                 'INDAPO',                    'Indapo',                'por_confirmar', false, null),
  ('CRISOL',                 'CRISOL',                    'Crisol',                'por_confirmar', false, null),
  ('GRANELLO',               'GRANELLO',                  'Granello',              'por_confirmar', false, null),
  ('MIRASOL',                'MIRASOL',                   'Mirasol',               'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('PRIMOR',                 'PRIMOR',                    'Primor',                'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('CIL',                    'CIL',                       'Cil',                   'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('CAPRI',                  'CAPRI',                     'Capri',                 'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('KAYLUA',                 'KAYLUA',                    'Kaylua',                'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('FRIOL',                  'FRIOL',                     'Friol',                 'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('COCINERO',               'COCINERO',                  'Cocinero',              'por_confirmar', false, 'Probable marca de producto (aceite refinado), no exportador.'),
  ('GOAGRO',                 'GO AGRO',                   'Go Agro',               'por_confirmar', false, null)
on conflict (marca_norm) do nothing;
-- Nuestra marca sale de la configuración (mercado_marcas_propias), sin escribir el nombre de la empresa aquí.
insert into public.mercado_marcas (marca_norm, marca, exportador, tipo, confirmada)
select public.mercado_marca_norm(x), btrim(x), initcap(lower(btrim(x))), 'propia', true
  from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x
 where public.mercado_marca_norm(x) is not null
on conflict (marca_norm) do update set tipo = 'propia', confirmada = true;

-- ---------------------------------------------------------------------------
-- 2. Exportador de una marca.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_exportador(p_marca text)
returns text language sql stable security definer
set search_path = public as $$
  -- Lo que dice la tabla; si la marca no está, la marca limpia; sin marca = null («Sin marca»).
  select case when public.mercado_marca_norm(p_marca) is null then null
              else coalesce((select m.exportador from public.mercado_marcas m where m.marca_norm = public.mercado_marca_norm(p_marca)),
                            public.mercado_marca_limpia(p_marca)) end
$$;
comment on function public.mercado_exportador(text) is 'Exportador boliviano de una marca de la SUNAT según mercado_marcas; si no está, la marca limpia; null = sin marca.';

-- ¿La marca es nuestra? (tabla con tipo «propia» o la lista de configuración mercado_marcas_propias).
create or replace function public.mercado_marca_propia(p_marca text)
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce(
    exists (select 1 from public.mercado_marcas m where m.marca_norm = public.mercado_marca_norm(p_marca) and m.tipo = 'propia')
    or exists (select 1 from jsonb_array_elements_text(coalesce((select valor from public.configuracion where clave = 'mercado_marcas_propias'), '[]'::jsonb)) x
                where public.mercado_marca_norm(x) = public.mercado_marca_norm(p_marca)),
    false)
$$;

revoke all on function public.mercado_marca_norm(text), public.mercado_exportador(text), public.mercado_marca_propia(text) from public, anon;
grant execute on function public.mercado_marca_norm(text), public.mercado_exportador(text), public.mercado_marca_propia(text)
  to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3. Series de la frontera con su exportador (base de la participación).
-- ---------------------------------------------------------------------------
-- Una fila por serie de declaración en Desaguadero (262). Ítem y declaración se unen por aduana, año, número y
-- serie = ítem: nunca solo por subpartida (eso duplica las declaraciones de dos series).
create or replace function public.mercado_series_exportador(p_subpartida text, p_desde date, p_hasta date)
returns table (
  aduana text, anio text, numero text, serie integer, fecha date, ruc text, importador text, pais_origen text,
  marca text, exportador text, propia boolean, toneladas numeric, fob_usd numeric, fob_valido boolean
) language sql stable security definer
set search_path = public as $$
  with
  s as (
    select s.aduana, s.anio, s.numero, s.serie, s.fecha_numeracion, public.mercado_ruc(s.importador_ruc) as ruc,
           s.importador, s.pais_origen, s.fob_usd, coalesce(s.peso_neto_kg, 0) / 1000.0 as t
      from public.mercado_importaciones s
     where s.subpartida = p_subpartida and s.aduana = '262'
       and s.fecha_numeracion between p_desde and p_hasta
  ),
  i as (
    select i.aduana, i.anio, i.numero, i.item, i.marca,
           upper(btrim(coalesce(i.incoterm, ''))) as inc,
           upper(btrim(regexp_replace(coalesce(i.lugar_entrega, ''), '-[0-9]+$', ''))) as lugar
      from public.mercado_items i
     where i.subpartida = p_subpartida and i.aduana = '262'
       and i.fecha_numeracion between p_desde - 7 and p_hasta + 7
  ),
  -- Regla del asterisco (igual que mercado_compradores_filas): una declaración entregada lejos de la frontera
  -- (CPT/CIP/DAP… a Lima, Arequipa…) no es comparable.
  d as (
    select i.aduana, i.anio, i.numero,
           bool_or(i.inc in ('CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'CFR', 'CIF') and i.lugar not like '%DESAGUADERO%') as fuera
      from i group by i.aduana, i.anio, i.numero
  )
  select s.aduana, s.anio, s.numero, s.serie, s.fecha_numeracion, s.ruc, s.importador, s.pais_origen,
         it.marca, public.mercado_exportador(it.marca), public.mercado_marca_propia(it.marca), s.t, s.fob_usd,
         (not coalesce(d.fuera, false) and s.t > 0 and coalesce(s.fob_usd, 0) > 0
          and public.mercado_precio_valido(p_subpartida, s.fob_usd / s.t))
    from s
    left join i it on it.aduana = s.aduana and it.anio = s.anio and it.numero = s.numero and it.item = s.serie::text
    left join d on d.aduana = s.aduana and d.anio = s.anio and d.numero = s.numero
$$;
revoke all on function public.mercado_series_exportador(text, date, date) from public, anon, authenticated;
grant execute on function public.mercado_series_exportador(text, date, date) to service_role;

-- ---------------------------------------------------------------------------
-- 4. Participación por exportador, por mes o por comprador.
-- ---------------------------------------------------------------------------
create or replace function public.mercado_participacion(p_subpartida text, p_desde date, p_hasta date, p_agrupar text default 'mes')
returns table (
  grupo text, grupo_nombre text, exportador text, tipo text, propia boolean,
  toneladas numeric, participacion numeric, fob_t numeric, toneladas_fob numeric,
  total_grupo numeric, fob_grupo numeric, puesto integer
) language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.puede_ver_mercado() then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  if p_agrupar not in ('mes', 'comprador') then raise exception 'Agrupar por «mes» o «comprador».'; end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Periodo no válido.'; end if;
  if p_hasta - p_desde > 400 then raise exception 'El periodo admite hasta 400 días.'; end if;

  return query
  with
  s as (
    select case when p_agrupar = 'mes' then to_char(x.fecha, 'YYYY-MM') else coalesce(x.ruc, '?') end as g,
           x.importador, x.fecha, coalesce(x.exportador, 'Sin marca') as ex, x.marca, x.propia,
           x.toneladas as t, x.fob_usd, x.fob_valido
      from public.mercado_series_exportador(p_subpartida, p_desde, p_hasta) x
  ),
  nombres as (
    select s.g, (array_agg(s.importador order by s.fecha desc))[1] as nombre from s group by s.g
  ),
  agg as (
    select s.g, s.ex, bool_or(s.propia) as propia,
           sum(s.t) as t,
           sum(s.t) filter (where s.fob_valido) as t_fob,
           sum(s.fob_usd) filter (where s.fob_valido) as fob
      from s group by s.g, s.ex
  ),
  tot as (
    select a.g, sum(a.t) as t, sum(a.fob) / nullif(sum(a.t_fob), 0) as fob from agg a group by a.g
  ),
  tipos as (
    -- Tipo del exportador: el de cualquiera de sus marcas en la tabla (la propia manda).
    select m.exportador, (array_agg(m.tipo order by (m.tipo = 'propia') desc, m.confirmada desc))[1] as tipo
      from public.mercado_marcas m group by m.exportador
  )
  select a.g,
         case when p_agrupar = 'mes' then a.g else n.nombre end,
         a.ex,
         case when a.ex = 'Sin marca' then 'sin_marca' else coalesce(tp.tipo, 'sin_clasificar') end,
         a.propia,
         round(a.t, 1),
         round(a.t / nullif(tt.t, 0) * 100, 1),
         round(a.fob / nullif(a.t_fob, 0), 2),
         round(coalesce(a.t_fob, 0), 1),
         round(tt.t, 1),
         round(tt.fob, 2),
         (row_number() over (partition by a.g order by a.t desc, a.ex))::integer
    from agg a
    join tot tt on tt.g = a.g
    left join nombres n on n.g = a.g
    left join tipos tp on tp.exportador = a.ex
   order by a.g, a.t desc, a.ex;
end $$;
comment on function public.mercado_participacion(text, date, date, text) is
  'Toneladas (peso neto por serie), participación y FOB por tonelada (solo series comparables con frontera) de cada exportador en Desaguadero, por mes o por comprador.';

-- ---------------------------------------------------------------------------
-- 5. Marcas por clasificar (origen Bolivia, no están en la tabla).
-- ---------------------------------------------------------------------------
create or replace function public.mercado_marcas_por_clasificar(p_desde date default null, p_hasta date default null)
returns table (marca text, marca_norm text, subpartidas jsonb, toneladas numeric, declaraciones bigint, ultima date)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hasta date := coalesce(p_hasta, (select max(fecha_numeracion) from public.mercado_importaciones));
  v_desde date := coalesce(p_desde, date_trunc('week', v_hasta)::date - 56);  -- 9 semanas completas
begin
  if not public.puede_ver_mercado() then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  if v_hasta is null then return; end if;
  return query
  select (array_agg(i.marca order by i.fecha_numeracion desc))[1],
         public.mercado_marca_norm(i.marca),
         jsonb_agg(distinct i.subpartida),
         round(sum(coalesce(s.peso_neto_kg, 0)) / 1000.0, 1),
         count(distinct (i.aduana, i.anio, i.numero)),
         max(i.fecha_numeracion)
    from public.mercado_items i
    join public.mercado_importaciones s
      on s.aduana = i.aduana and s.anio = i.anio and s.numero = i.numero and s.serie::text = i.item
   where i.fecha_numeracion between v_desde and v_hasta
     and coalesce(s.pais_origen, i.pais_origen) = 'BO'
     and public.mercado_marca_norm(i.marca) is not null
     and not exists (select 1 from public.mercado_marcas m where m.marca_norm = public.mercado_marca_norm(i.marca))
   group by public.mercado_marca_norm(i.marca)
   order by 4 desc;
end $$;
comment on function public.mercado_marcas_por_clasificar(date, date) is 'Marcas de origen Bolivia de la ventana (9 semanas por omisión) que no están en mercado_marcas.';

-- ---------------------------------------------------------------------------
-- 6. Clasificar una marca (administración y gerencia).
-- ---------------------------------------------------------------------------
create or replace function public.mercado_clasificar_marca(p_marca text, p_exportador text, p_tipo text, p_confirmada boolean default true,
                                                          p_nota text default null)
returns text language plpgsql security definer
set search_path = public as $$
declare
  v_norm text := public.mercado_marca_norm(p_marca);
begin
  if not public.puede_fijar_precios() then
    raise exception 'Solo administración y gerencia clasifican marcas.' using errcode = '42501';
  end if;
  if v_norm is null then raise exception 'Indique la marca.'; end if;
  if length(btrim(coalesce(p_exportador, ''))) = 0 then raise exception 'Indique el exportador.'; end if;
  if p_tipo not in ('exportador', 'propia', 'marca_producto', 'por_confirmar') then raise exception 'Tipo no válido.'; end if;
  insert into public.mercado_marcas (marca_norm, marca, exportador, tipo, confirmada, nota, actualizado_en, actualizado_por)
  values (v_norm, btrim(p_marca), btrim(p_exportador), p_tipo, coalesce(p_confirmada, false) and p_tipo <> 'por_confirmar',
          nullif(btrim(coalesce(p_nota, '')), ''), now(), auth.uid())
  on conflict (marca_norm) do update set
    exportador = excluded.exportador, tipo = excluded.tipo, confirmada = excluded.confirmada,
    nota = coalesce(excluded.nota, public.mercado_marcas.nota), actualizado_en = now(), actualizado_por = auth.uid();
  return v_norm;
end $$;

revoke all on function public.mercado_participacion(text, date, date, text), public.mercado_marcas_por_clasificar(date, date),
  public.mercado_clasificar_marca(text, text, text, boolean, text) from public, anon;
grant execute on function public.mercado_participacion(text, date, date, text), public.mercado_marcas_por_clasificar(date, date),
  public.mercado_clasificar_marca(text, text, text, boolean, text) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 7. Compradores: la columna de marcas une variantes con mercado_exportador.
--    Igual a 20270714000100_compradores_periodo.sql salvo el CTE «i» (marca = exportador) y «m» (propia).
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
    select i.aduana, i.anio, i.numero,
           coalesce(public.mercado_exportador(i.marca), 'SIN MARCA') as marca,
           public.mercado_marca_propia(i.marca) as es_propia,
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
           bool_or(i.es_propia) as propia
      from i group by i.aduana, i.anio, i.numero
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
    select k.ruc, i.marca, bool_or(i.es_propia) as propia, sum(i.t) as t
      from i
      join (select distinct v.ruc, v.aduana, v.anio, v.numero from v where v.en_ventana) k
        on k.aduana = i.aduana and k.anio = i.anio and k.numero = i.numero
     where i.t > 0
     group by k.ruc, i.marca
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
