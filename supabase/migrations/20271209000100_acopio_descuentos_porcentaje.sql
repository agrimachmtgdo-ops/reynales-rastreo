-- =============================================================================
-- Fase 1 · Parte C (cambio) · Acopio de maní: descuentos por calidad como PORCENTAJE DE LOS KILOS por cada punto sobre
-- el umbral, y descuentos pactados con cada productor (decisión del dueño, 13-dic-2026).
-- Se apoya en 20271203000100_acopio_precios_liquidacion.sql y, como ella, va detrás del módulo «acopio».
--
--  1 · Forma de cada descuento por calidad (acopio_descuentos.forma):
--      · «pct_kg_por_punto» (la que se usa ahora): por cada punto que el análisis SUPERA el umbral se descuenta
--        pct_por_punto % de los kg del microlote. Ejemplos: daño mayor «1 % desde 1 %» con 4 % → (4 − 1) × 1 = 3 %;
--        daño menor «0,5 % desde 5 %» con 7 % → (7 − 5) × 0,5 = 1 %.
--      · «monto_kg» (la de antes, por omisión: las filas que ya están no cambian): monto por kg en USD o BOB.
--      Los porcentajes de todos los descuentos que aplican se suman y se topan en 100 %. La línea queda:
--        importe = importe antes de descuentos × (1 − % descontado / 100) − kg × Σ montos por kg (convertidos con el tipo
--        de cambio como siempre), redondeado UNA vez a 2 decimales (desde ,005 hacia arriba) y nunca menos de 0.
--      Se cuenta en enteros, sin redondeos intermedios (acopio_redondeo_linea_pct); el panel hace la misma cuenta.
--      Cada descuento de la línea guarda forma, pct_por_punto, pct_aplicado, kg_descontados (kg × pct_aplicado / 100,
--      a 0,01 kg) y origen (general | pactado); la línea guarda pct_descontado, kg_descontados (kg × % descontado / 100,
--      a 0,01 kg) y kg_pagados (kg − kg_descontados). Los kg son informativos: el importe sale del porcentaje.
--  2 · Descuentos pactados con un productor (acopio_descuentos_pactados): para un productor y una de las tres reglas,
--      con vigencia desde / hasta (sin solape para el mismo productor y regla), sus propios valores (forma, umbral,
--      porcentaje por punto o monto por kg y moneda) o EXENTO (activo = false: a ese productor no se le aplica la regla).
--      Un microlote usa el pactado vigente en la FECHA DE SU BOLETA para esa regla; si no hay, la regla general (el
--      rubro del análisis es siempre el de la regla general). Un pactado vale aunque la regla general esté apagada.
--      Gerencia o el administrador, con motivo; cada alta y cierre queda en acopio_liquidacion_cambios
--      (tipo «descuento_pactado»). Como los precios: uno nuevo cierra el abierto anterior (el día antes) y no se cierra
--      antes de la última boleta de una liquidación aprobada que lo usó.
--  3 · Liquidaciones: el pactado usado queda en cada línea (pactado_id y sus valores), así que una liquidación aprobada
--      queda congelada y un cambio entre calcular y enviar o aprobar lo detecta acopio_liquidacion_cambio (compara las
--      líneas guardadas con el cálculo de ahora; no cambia). acopio_bloquear_para_calcular bloquea también los pactados.
--      Una liquidación en borrador o en revisión calculada antes de esta migración pide recalcular (sus líneas no
--      tienen los campos nuevos).
-- Reversión: supabase/revertir/20271209000100_acopio_descuentos_porcentaje.sql (se detiene si hay descuentos pactados,
-- historia de pactados o un descuento prendido como porcentaje).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Forma de los descuentos generales
-- ---------------------------------------------------------------------------
alter table public.acopio_descuentos
  add column forma text not null default 'monto_kg' check (forma in ('monto_kg', 'pct_kg_por_punto')),
  add column pct_por_punto numeric(6, 3) check (pct_por_punto is null or (pct_por_punto > 0 and pct_por_punto <= 100));
alter table public.acopio_descuentos drop constraint acopio_descuentos_completo;
alter table public.acopio_descuentos add constraint acopio_descuentos_completo
  check (not activo or (rubro is not null and umbral is not null
                        and case forma when 'monto_kg' then monto_kg is not null else pct_por_punto is not null end));
comment on table public.acopio_descuentos is
  'Descuentos por calidad de la liquidación: cuando el valor del rubro en el análisis vigente SUPERA el umbral, se descuenta según forma: pct_kg_por_punto = pct_por_punto % de los kg del microlote por cada punto sobre el umbral (los % se suman, tope 100 %); monto_kg = monto_kg (en su moneda) por cada kg. Un productor puede tener su descuento pactado (acopio_descuentos_pactados).';
comment on column public.acopio_descuentos.forma is
  'pct_kg_por_punto: porcentaje de los kg por cada punto sobre el umbral; monto_kg: monto fijo por kg en su moneda.';
comment on column public.acopio_descuentos.pct_por_punto is '% de los kg del microlote que se descuenta por cada punto sobre el umbral (forma pct_kg_por_punto).';

alter table public.acopio_liquidacion_cambios drop constraint acopio_liquidacion_cambios_tipo_check;
alter table public.acopio_liquidacion_cambios add constraint acopio_liquidacion_cambios_tipo_check
  check (tipo in ('reglas', 'descuento', 'calibre', 'precio', 'precio_pactado', 'descuento_pactado'));

-- ---------------------------------------------------------------------------
-- 2 · Descuentos pactados con un productor
-- ---------------------------------------------------------------------------
create table public.acopio_descuentos_pactados (
  id            uuid primary key default gen_random_uuid(),
  proveedor_id  uuid not null references public.proveedores (id) on delete restrict,
  regla         text not null references public.acopio_descuentos (regla) on delete restrict,
  -- false = el productor está exento de la regla (sin valores).
  activo        boolean not null,
  forma         text check (forma is null or forma in ('monto_kg', 'pct_kg_por_punto')),
  umbral        numeric(10, 3) check (umbral is null or umbral between 0 and 10000),
  monto_kg      numeric(10, 4) check (monto_kg is null or (monto_kg > 0 and monto_kg <= 100)),
  moneda        text check (moneda is null or moneda in ('USD', 'BOB')),
  pct_por_punto numeric(6, 3) check (pct_por_punto is null or (pct_por_punto > 0 and pct_por_punto <= 100)),
  vigente_desde date not null,
  vigente_hasta date,
  motivo        text not null check (length(motivo) between 5 and 300),
  creado_por    uuid references public.usuarios (id) on delete set null,
  creado_en     timestamptz not null default now(),
  cerrado_por   uuid references public.usuarios (id) on delete set null,
  cerrado_en    timestamptz,
  constraint acopio_descuentos_pactados_vigencia check (vigente_hasta is null or vigente_hasta >= vigente_desde),
  constraint acopio_descuentos_pactados_completo check (
    (not activo and forma is null and umbral is null and monto_kg is null and moneda is null and pct_por_punto is null)
    or (activo and umbral is not null
        and ((forma = 'monto_kg' and monto_kg is not null and moneda is not null and pct_por_punto is null)
             or (forma = 'pct_kg_por_punto' and pct_por_punto is not null and monto_kg is null and moneda is null))))
);
comment on table public.acopio_descuentos_pactados is
  'Descuento por calidad negociado con un productor para una regla (daño mayor, daño menor o impurezas críticas), vigente desde / hasta (hasta vacío = sigue vigente; sin solape para el mismo productor y regla). activo false = el productor está exento de esa regla. Un microlote usa el vigente en la fecha de su boleta; si no hay, la regla general. Se carga con guardar_descuento_pactado_acopio() y se cierra con cerrar_descuento_pactado_acopio().';
create index acopio_descuentos_pactados_busqueda_idx on public.acopio_descuentos_pactados (proveedor_id, regla, vigente_desde desc);

-- Dos pactados del mismo productor y regla no se superponen (también si alguien escribe directo en la tabla).
create or replace function public.acopio_descuentos_pactados_sin_solape()
returns trigger language plpgsql
set search_path = public as $$
declare
  p public.acopio_descuentos_pactados;
begin
  select * into p from public.acopio_descuentos_pactados x
   where x.id <> new.id and x.proveedor_id = new.proveedor_id and x.regla = new.regla
     and daterange(x.vigente_desde, x.vigente_hasta, '[]') && daterange(new.vigente_desde, new.vigente_hasta, '[]')
   limit 1;
  if p.id is not null then
    raise exception 'El productor ya tiene un descuento pactado de esa regla vigente del % al %: elija otras fechas o cierre ese pactado.',
      to_char(p.vigente_desde, 'DD/MM/YYYY'), coalesce(to_char(p.vigente_hasta, 'DD/MM/YYYY'), 'hoy (sin fecha de cierre)')
      using errcode = '23P01';
  end if;
  return new;
end $$;
revoke all on function public.acopio_descuentos_pactados_sin_solape() from public, anon, authenticated;
create trigger acopio_descuentos_pactados_sin_solape before insert or update on public.acopio_descuentos_pactados
  for each row execute function public.acopio_descuentos_pactados_sin_solape();

alter table public.acopio_descuentos_pactados enable row level security;
create policy acopio_descuentos_pactados_leer on public.acopio_descuentos_pactados for select to authenticated using (public.acopio_ve_liquidacion());
revoke all on public.acopio_descuentos_pactados from anon, authenticated;
grant select on public.acopio_descuentos_pactados to authenticated;

-- Pactado vigente de un productor y una regla en una fecha (ninguno: fila vacía).
create or replace function public.acopio_descuento_pactado_vigente(p_proveedor uuid, p_regla text, p_fecha date)
returns public.acopio_descuentos_pactados language sql stable
set search_path = public as $$
  select p.* from public.acopio_descuentos_pactados p
   where p.proveedor_id = p_proveedor and p.regla = p_regla
     and p.vigente_desde <= p_fecha and (p.vigente_hasta is null or p.vigente_hasta >= p_fecha)
   order by p.vigente_desde desc
   limit 1
$$;
revoke all on function public.acopio_descuento_pactado_vigente(uuid, text, date) from public, anon, authenticated;

-- Última fecha de boleta de una liquidación aprobada que usó un pactado (null si ninguna).
create or replace function public.acopio_descuento_pactado_usado_hasta(p_id uuid)
returns date language sql stable
set search_path = public as $$
  select max(b.fecha) from public.lineas_liquidacion_acopio li
    join public.liquidaciones_acopio l on l.id = li.liquidacion_id and l.estado = 'aprobada'
    join public.boletas_acopio b on b.id = li.boleta_id
   where li.activa and li.calculo -> 'descuentos' @> jsonb_build_array(jsonb_build_object('pactado_id', p_id))
$$;
revoke all on function public.acopio_descuento_pactado_usado_hasta(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Cálculo
-- ---------------------------------------------------------------------------
-- Redondeo de una línea con descuentos por porcentaje (como acopio_redondeo_linea, ver 20271203000100):
--   importe = (p_propia × f − p_dpropia) + (p_otra × f − p_dotra) convertido con p_tc, con f = 1 − p_pct / 100.
-- p_pct (0 a 100) tiene hasta 6 decimales: P = p_pct·10⁶ es entero y F = 10⁸ − P (f = F / 10⁸). Con a, b, da, db en
-- millonésimas (lo propio, lo otro y sus descuentos por kg), A = a·F − da·10⁸ y B = b·F − db·10⁸:
--   centavos = (A·T·10⁴ + [moneda BOB: B·T² | moneda USD: B·10⁸]) / (T·10¹⁶), T = tc·10⁴; división entera, desde ,5 hacia
-- arriba. Negativo → 0. Con p_pct = 0 da lo mismo que acopio_redondeo_linea. El panel hace la misma cuenta.
create or replace function public.acopio_redondeo_linea_pct(p_propia numeric, p_otra numeric, p_dpropia numeric, p_dotra numeric,
                                                            p_pct numeric, p_moneda text, p_tc numeric)
returns numeric language plpgsql immutable
set search_path = public as $$
declare
  f numeric := 100000000 - round(least(greatest(coalesce(p_pct, 0), 0), 100) * 1000000);
  a numeric := round(p_propia * 1000000) * f - round(p_dpropia * 1000000) * 100000000;
  d numeric := round(p_otra * 1000000) * f - round(p_dotra * 1000000) * 100000000;
  t numeric := round(p_tc * 10000);
  den numeric := t * 10000000000000000;
  num numeric;
begin
  num := a * t * 10000 + case when p_moneda = 'BOB' then d * t * t else d * 100000000 end;
  if num <= 0 then return 0; end if;
  return round(div(2 * num + den, 2 * den) / 100.0, 2);
end $$;
revoke all on function public.acopio_redondeo_linea_pct(numeric, numeric, numeric, numeric, numeric, text, numeric) from public, anon, authenticated;

-- Las reglas de la liquidación como están ahora (se guardan con cada liquidación): ahora con la forma de cada descuento.
create or replace function public.acopio_reglas_actuales()
returns jsonb language sql stable
set search_path = public as $$
  select jsonb_build_object(
           'reclasificacion_metodo', c.reclasificacion_metodo, 'reclasificacion_tolerancia_pct', c.reclasificacion_tolerancia_pct,
           'conteo_rubro', c.conteo_rubro, 'pendiente_bloquea', c.pendiente_bloquea,
           'descuentos', (select coalesce(jsonb_agg(jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral,
                                   'forma', d.forma, 'pct_por_punto', d.pct_por_punto, 'monto_kg', d.monto_kg, 'moneda', d.moneda,
                                   'activo', d.activo) order by d.orden), '[]')
                            from public.acopio_descuentos d),
           'calibres', (select coalesce(jsonb_agg(jsonb_build_object('clase_id', l.clase_id, 'codigo', k.codigo, 'limite_conteo', l.limite_conteo,
                                 'exento', l.exento) order by l.limite_conteo nulls last, k.codigo), '[]')
                          from public.acopio_calibres_liquidacion l join public.clases_producto k on k.id = l.clase_id))
    from public.acopio_configuracion c where c.id
$$;
revoke all on function public.acopio_reglas_actuales() from public, anon, authenticated;

-- Una línea de liquidación (un microlote), sin guardar nada (copia de 20271203000100 con los descuentos por porcentaje
-- y los pactados: ver el encabezado). Devuelve el cálculo completo o {bloqueo: motivo} si el microlote no se puede liquidar.
create or replace function public.acopio_linea_liquidacion(p_microlote uuid, p_moneda text, p_tc numeric)
returns jsonb language plpgsql stable
set search_path = public as $$
declare
  m public.microlotes_acopio;
  b public.boletas_acopio;
  c public.acopio_configuracion;
  pr public.acopio_precios;
  pp public.acopio_precios_pactados;
  q jsonb;
  v_base jsonb;
  v_dec text;
  v_lim_d numeric;
  v_exento_d boolean := false;
  v_reclas text;
  v_regla jsonb;
  v_conteo numeric;
  v_reparto jsonb;
  v_partes jsonb := '[]';
  v_tramos jsonb := '[]';
  v_desc jsonb := '[]';
  v_ids uuid[] := '{}';
  v_notas text[] := '{}';
  v_propia numeric := 0;
  v_otra numeric := 0;
  v_dpropia numeric := 0;
  v_dotra numeric := 0;
  v_monto numeric;
  v_val numeric;
  v_aplica boolean;
  v_suma numeric;
  v_pct_d numeric;
  v_kgc numeric;
  v_sc numeric;
  v_dest uuid;
  v_dest_cod text;
  v_bruto numeric;
  v_importe numeric;
  r record;
  x jsonb;
  d public.acopio_descuentos;
  dp public.acopio_descuentos_pactados;
  v_forma text;
  v_umbral numeric;
  v_monto_kg numeric;
  v_dmoneda text;
  v_pct numeric;
  v_pct_ap numeric;
  v_pct_suma numeric := 0;
  v_pct_total numeric;
  v_kg_d numeric;
  v_kg_desc numeric;
begin
  select * into m from public.microlotes_acopio where id = p_microlote;
  select * into b from public.boletas_acopio where id = m.boleta_id;
  select * into c from public.acopio_configuracion where id;
  select * into pp from public.acopio_precios_pactados where boleta_id = b.id;
  select k.codigo into v_dec from public.clases_producto k where k.id = m.clase_id;
  v_base := jsonb_build_object('microlote_id', m.id, 'codigo', m.codigo, 'boleta_id', b.id, 'boleta_numero', b.numero, 'fecha', b.fecha,
    'kg', m.kg, 'estado', m.estado, 'clase_declarada_id', m.clase_id, 'clase_declarada', v_dec, 'moneda', p_moneda, 'tipo_cambio', p_tc);

  -- Estado del microlote.
  if m.estado = 'rechazado' then
    return v_base || jsonb_build_object('reclasificacion', 'rechazado', 'clase_liquidada_id', null, 'clase_liquidada', null,
      'calidad', null, 'regla_calibre', null, 'tramos', '[]'::jsonb, 'descuentos', '[]'::jsonb, 'precio_ids', '[]'::jsonb,
      'importe_bruto', 0, 'importe', 0, 'pct_descontado', 0, 'kg_descontados', 0, 'kg_pagados', 0,
      'notas', jsonb_build_array('Rechazado por gerencia: no se paga.'));
  elsif m.estado = 'retenido' then
    return v_base || jsonb_build_object('bloqueo', format('%s está retenido por aflatoxina: espera la decisión de gerencia.', m.codigo));
  elsif m.estado = 'anulado' then
    return v_base || jsonb_build_object('bloqueo', format('%s está anulado.', m.codigo));
  elsif m.estado = 'pendiente_laboratorio' then
    if c.pendiente_bloquea then
      return v_base || jsonb_build_object('bloqueo', format('%s espera su resultado de laboratorio.', m.codigo));
    end if;
    v_notas := v_notas || 'Pendiente de laboratorio: se liquida porque la configuración lo permite.'::text;
  end if;

  q := public.acopio_calidad_de_microlote(m.id);
  -- El límite del calibre declarado se lee aunque el calibre esté inactivo (la escalera hacia abajo usa solo activos).
  select l.limite_conteo, l.exento into v_lim_d, v_exento_d from public.acopio_calibres_liquidacion l where l.clase_id = m.clase_id;
  v_exento_d := coalesce(v_exento_d, false);
  v_dest := m.clase_id;
  v_dest_cod := v_dec;

  -- Regla 1 · reclasificación de calibre.
  if m.clase_id is null or c.reclasificacion_metodo = 'ninguno' then
    v_reclas := 'sin_regla';
  elsif v_exento_d then
    v_reclas := 'exento';
  elsif v_lim_d is null or (c.reclasificacion_metodo = 'conteo' and c.conteo_rubro is null) then
    v_reclas := 'sin_regla';
  elsif c.reclasificacion_metodo = 'conteo' then
    v_conteo := (q -> 'valores' ->> c.conteo_rubro)::numeric;
    if v_conteo is null then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta «%s» (conteo de granos para verificar el calibre) en su análisis de calidad.', m.codigo, c.conteo_rubro));
    end if;
    v_regla := jsonb_build_object('metodo', 'conteo', 'rubro', c.conteo_rubro, 'conteo', v_conteo, 'limite', v_lim_d,
      'tolerancia_pct', c.reclasificacion_tolerancia_pct, 'limite_tolerancia', round(v_lim_d * (100 + c.reclasificacion_tolerancia_pct) / 100, 4));
    if v_conteo * 100 <= v_lim_d * (100 + c.reclasificacion_tolerancia_pct) then
      v_reclas := 'conforme';
    else
      -- Hacia abajo: el primer calibre activo de límite mayor cuyo límite con tolerancia acomoda el conteo.
      select l.clase_id, k.codigo, l.limite_conteo into r
        from public.acopio_calibres_liquidacion l join public.acopio_clases(b.producto_id) k on k.id = l.clase_id
       where not l.exento and l.limite_conteo > v_lim_d and v_conteo * 100 <= l.limite_conteo * (100 + c.reclasificacion_tolerancia_pct)
       order by l.limite_conteo, k.codigo limit 1;
      if r.clase_id is not null then
        v_reclas := 'reclasificado';
      else
        -- Pasa incluso al peor calibre con tolerancia («4*»): se paga el peor calibre activo, sin otro castigo.
        select l.clase_id, k.codigo, l.limite_conteo into r
          from public.acopio_calibres_liquidacion l join public.acopio_clases(b.producto_id) k on k.id = l.clase_id
         where not l.exento and l.limite_conteo >= v_lim_d
         order by l.limite_conteo desc, k.codigo limit 1;
        if r.clase_id is null then
          -- El declarado está inactivo y no queda ningún calibre activo igual o peor con límite: no hay a qué bajarlo.
          return v_base || jsonb_build_object('bloqueo', format('%s: el conteo %s pasa el límite del calibre %s y no hay un calibre activo igual o peor con límite para pagarlo: revise los límites de calibre en Precios y reglas.',
            m.codigo, public.acopio_texto_numero(v_conteo), coalesce(v_dec, '—')));
        end if;
        v_reclas := 'fuera_escala';
      end if;
      v_dest := r.clase_id;
      v_dest_cod := r.codigo;
      v_regla := v_regla || jsonb_build_object('limite_liquidado', r.limite_conteo);
    end if;
  else
    -- Método distribución.
    if q is null or jsonb_array_length(q -> 'calibres') = 0 then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta la distribución por calibre en su análisis de calidad.', m.codigo));
    end if;
    select coalesce(sum((e ->> 'pct')::numeric), 0), coalesce(sum((e ->> 'pct')::numeric) filter (where (e ->> 'clase_id')::uuid = m.clase_id), 0)
      into v_suma, v_pct_d
      from jsonb_array_elements(q -> 'calibres') e;
    if v_suma <= 0 then
      return v_base || jsonb_build_object('bloqueo', format('%s: la distribución por calibre de su análisis suma 0 %%.', m.codigo));
    end if;
    v_regla := jsonb_build_object('metodo', 'distribucion', 'tolerancia_pct', c.reclasificacion_tolerancia_pct, 'pct_declarado', v_pct_d,
      'pct_total', v_suma, 'limite', v_lim_d);
    if v_pct_d * 100 >= (100 - c.reclasificacion_tolerancia_pct) * v_suma then
      v_reclas := 'conforme';
    else
      -- Reparto de los kg (en centésimas) por el mayor resto: cada parte su piso y las centésimas que sobran (siempre
      -- menos que las partes) a las de mayor resto, en el orden de la muestra. Nada queda negativo y suman el microlote.
      v_kgc := round(m.kg * 100);
      v_sc := round(v_suma * 100);
      select coalesce(jsonb_agg(jsonb_build_object('clase_id', a.e ->> 'clase_id', 'codigo', a.e ->> 'codigo', 'pct', (a.e ->> 'pct')::numeric,
                                                   'kg_c', a.piso + case when a.rk <= a.sobra then 1 else 0 end) order by a.n), '[]')
        into v_reparto
        from (select e, n, piso, row_number() over (order by resto desc, n) as rk, v_kgc - sum(piso) over () as sobra
                from (select e, n, div(v_kgc * round((e ->> 'pct')::numeric * 100), v_sc) as piso,
                             mod(v_kgc * round((e ->> 'pct')::numeric * 100), v_sc) as resto
                        from jsonb_array_elements(q -> 'calibres') with ordinality as t(e, n)
                       where (e ->> 'pct')::numeric > 0) p) a;
      for x in select e from jsonb_array_elements(v_reparto) with ordinality as t(e, n) where (e ->> 'kg_c')::numeric > 0 order by n loop
        select l.limite_conteo, coalesce(l.exento, false) as exento into r from public.acopio_calibres_liquidacion l where l.clase_id = (x ->> 'clase_id')::uuid;
        -- Se paga como el declarado (nunca hacia arriba): la parte del propio calibre, la de un calibre mejor (límite
        -- menor) y la de un calibre no exento SIN límite cargado (no se sabe si es mejor o peor). Las de un calibre
        -- peor y las de un calibre exento (Partido) se pagan a su propio precio.
        if (x ->> 'clase_id')::uuid = m.clase_id
           or (not coalesce(r.exento, false) and (r.limite_conteo is null or r.limite_conteo < v_lim_d)) then
          v_partes := v_partes || jsonb_build_object('clase_id', m.clase_id, 'codigo', v_dec, 'kg_c', x -> 'kg_c', 'de', x ->> 'codigo', 'pct', x -> 'pct');
        else
          v_partes := v_partes || jsonb_build_object('clase_id', x ->> 'clase_id', 'codigo', x ->> 'codigo', 'kg_c', x -> 'kg_c', 'de', x ->> 'codigo', 'pct', x -> 'pct');
        end if;
      end loop;
      -- Se juntan las partes del mismo calibre (en el orden en que aparecen).
      select coalesce(jsonb_agg(jsonb_build_object('clase_id', g.clase_id, 'codigo', g.codigo, 'kg', round(g.kg_c / 100.0, 2), 'de', g.de) order by g.primero), '[]')
        into v_partes
        from (select p ->> 'clase_id' as clase_id, p ->> 'codigo' as codigo, sum((p ->> 'kg_c')::numeric) as kg_c, min(n) as primero,
                     jsonb_agg(jsonb_build_object('codigo', p ->> 'de', 'pct', (p -> 'pct')) order by n) as de
                from jsonb_array_elements(v_partes) with ordinality as t(p, n) group by 1, 2) g;
      if jsonb_array_length(v_partes) = 1 and (v_partes -> 0 ->> 'clase_id')::uuid = m.clase_id then
        v_reclas := 'conforme';
        v_partes := '[]';
      else
        v_reclas := 'reparto';
      end if;
    end if;
  end if;
  if jsonb_array_length(v_partes) = 0 then
    v_partes := jsonb_build_array(jsonb_build_object('clase_id', v_dest, 'codigo', v_dest_cod, 'kg', m.kg));
  end if;

  if pp.boleta_id is not null and v_reclas in ('conforme', 'exento', 'sin_regla') then
    -- Precio pactado de la boleta: solo para lo que se paga al calibre declarado.
    v_monto := m.kg * pp.precio_kg;
    if pp.moneda = p_moneda then v_propia := v_monto; else v_otra := v_monto; end if;
    v_tramos := jsonb_build_array(v_partes -> 0 || jsonb_build_object('precio_id', null, 'pactado', true, 'moneda', pp.moneda,
      'precio_kg', pp.precio_kg, 'motivo', pp.motivo));
    v_notas := v_notas || format('Precio pactado de la boleta: %s %s/kg.', public.acopio_texto_numero(pp.precio_kg),
      case pp.moneda when 'BOB' then 'Bs' else 'USD' end);
  else
    if pp.boleta_id is not null then
      v_notas := v_notas || 'La boleta tiene precio pactado, pero este microlote se reclasificó: se paga con la tabla de precios.'::text;
    end if;
    -- Precios vigentes en la fecha de la boleta, en la moneda de la liquidación.
    for x in select e from jsonb_array_elements(v_partes) with ordinality as t(e, n) order by n loop
      pr := public.acopio_precio_vigente(b.producto_id, (x ->> 'clase_id')::uuid, b.fecha);
      if pr.id is null then
        return v_base || jsonb_build_object('bloqueo', format('%s: no hay precio de compra vigente para %s al %s.', m.codigo,
          coalesce('el calibre ' || (x ->> 'codigo'), 'el producto'), to_char(b.fecha, 'DD/MM/YYYY')));
      end if;
      v_monto := (x ->> 'kg')::numeric * pr.precio_kg;
      if pr.moneda = p_moneda then v_propia := v_propia + v_monto; else v_otra := v_otra + v_monto; end if;
      if not pr.id = any (v_ids) then v_ids := v_ids || pr.id; end if;
      v_tramos := v_tramos || (x || jsonb_build_object('precio_id', pr.id, 'moneda', pr.moneda, 'precio_kg', pr.precio_kg,
        'vigente_desde', pr.vigente_desde, 'vigente_hasta', pr.vigente_hasta));
    end loop;
  end if;

  -- Descuentos por calidad (sobre todos los kg del microlote): el pactado del productor vigente en la fecha de la boleta
  -- o, si no hay, la regla general (si está prendida). Un pactado exento no descuenta (ni pide el dato del análisis).
  for d in select * from public.acopio_descuentos order by orden loop
    dp := public.acopio_descuento_pactado_vigente(b.proveedor_id, d.regla, b.fecha);
    if dp.id is null and not d.activo then continue; end if;
    if dp.id is not null and not dp.activo then
      v_desc := v_desc || jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'valor', (q -> 'valores' ->> d.rubro)::numeric,
        'umbral', null, 'forma', null, 'monto_kg', null, 'moneda', null, 'pct_por_punto', null, 'aplica', false, 'exento', true,
        'pct_aplicado', 0, 'kg_descontados', 0, 'origen', 'pactado', 'pactado_id', dp.id);
      v_notas := v_notas || format('Exento del descuento por %s (pactado con el productor).', lower(d.nombre));
      continue;
    end if;
    if dp.id is not null then
      v_forma := dp.forma; v_umbral := dp.umbral; v_monto_kg := dp.monto_kg; v_dmoneda := dp.moneda; v_pct := dp.pct_por_punto;
    elsif d.forma = 'pct_kg_por_punto' then
      v_forma := d.forma; v_umbral := d.umbral; v_monto_kg := null; v_dmoneda := null; v_pct := d.pct_por_punto;
    else
      v_forma := d.forma; v_umbral := d.umbral; v_monto_kg := d.monto_kg; v_dmoneda := d.moneda; v_pct := null;
    end if;
    v_val := (q -> 'valores' ->> d.rubro)::numeric;
    if v_val is null then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta «%s» en su análisis de calidad (descuento por %s).', m.codigo, d.rubro, lower(d.nombre)));
    end if;
    v_aplica := v_val > v_umbral;
    v_pct_ap := 0;
    v_kg_d := 0;
    if v_aplica then
      if v_forma = 'pct_kg_por_punto' then
        -- Por cada punto sobre el umbral, pct_por_punto % de los kg.
        v_pct_ap := (v_val - v_umbral) * v_pct;
        v_pct_suma := v_pct_suma + v_pct_ap;
        v_kg_d := round(m.kg * least(v_pct_ap, 100) / 100, 2);
      else
        v_monto := m.kg * v_monto_kg;
        if v_dmoneda = p_moneda then v_dpropia := v_dpropia + v_monto; else v_dotra := v_dotra + v_monto; end if;
      end if;
    end if;
    v_desc := v_desc || jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'valor', v_val, 'umbral', v_umbral,
      'forma', v_forma, 'monto_kg', v_monto_kg, 'moneda', v_dmoneda, 'pct_por_punto', v_pct, 'aplica', v_aplica, 'exento', false,
      'pct_aplicado', v_pct_ap, 'kg_descontados', v_kg_d, 'origen', case when dp.id is null then 'general' else 'pactado' end, 'pactado_id', dp.id);
  end loop;
  -- Los porcentajes se suman, con tope en 100 %.
  v_pct_total := least(v_pct_suma, 100);
  if v_pct_suma > 100 then
    v_notas := v_notas || format('Los descuentos por porcentaje suman %s %%: se descuenta el 100 %%.', public.acopio_texto_numero(v_pct_suma));
  end if;
  v_kg_desc := round(m.kg * v_pct_total / 100, 2);

  v_bruto := public.acopio_redondeo_linea(v_propia, v_otra, p_moneda, p_tc);
  v_importe := public.acopio_redondeo_linea_pct(v_propia, v_otra, v_dpropia, v_dotra, v_pct_total, p_moneda, p_tc);
  if v_importe = 0 and v_bruto > 0 then v_notas := v_notas || 'Los descuentos superan el precio: la línea queda en 0.'::text; end if;
  return v_base || jsonb_build_object('reclasificacion', v_reclas, 'clase_liquidada_id', v_dest, 'clase_liquidada',
      case when v_reclas = 'reparto' then (select string_agg(e ->> 'codigo', ' + ' order by n) from jsonb_array_elements(v_tramos) with ordinality as t(e, n)) else v_dest_cod end,
    'calidad', q, 'regla_calibre', v_regla, 'tramos', v_tramos, 'descuentos', v_desc, 'precio_ids', to_jsonb(v_ids),
    'importe_bruto', v_bruto, 'importe', v_importe, 'pct_descontado', v_pct_total, 'kg_descontados', v_kg_desc,
    'kg_pagados', m.kg - v_kg_desc, 'notas', to_jsonb(v_notas));
end $$;
revoke all on function public.acopio_linea_liquidacion(uuid, text, numeric) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Bloqueos al enviar o aprobar: también los descuentos pactados (guardar_descuento_pactado_acopio y
-- cerrar_descuento_pactado_acopio toman SHARE ROW EXCLUSIVE, que choca con SHARE). Mismo orden que en 20271203000100.
-- ---------------------------------------------------------------------------
create or replace function public.acopio_bloquear_para_calcular(p_id uuid)
returns void language plpgsql
set search_path = public as $$
begin
  lock table public.acopio_precios in share mode;
  lock table public.acopio_precios_pactados in share mode;
  lock table public.acopio_descuentos_pactados in share mode;
  lock table public.acopio_calibres_liquidacion in share mode;
  perform 1 from public.acopio_configuracion where id for share;
  perform 1 from public.acopio_descuentos order by regla for share;
  perform 1 from public.boletas_acopio
   where id in (select li.boleta_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
  perform 1 from public.microlotes_acopio
   where id in (select li.microlote_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
end $$;
revoke all on function public.acopio_bloquear_para_calcular(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Descuentos generales y pactados (gerencia o el administrador, con motivo)
-- ---------------------------------------------------------------------------
-- Un descuento por calidad. p_datos: {rubro?, umbral?, forma? (pct_kg_por_punto | monto_kg), pct_por_punto?, monto_kg?,
-- moneda?, activo?, motivo}. Solo cambia lo que llega; el valor de la otra forma se conserva. Devuelve true si cambió.
create or replace function public.guardar_descuento_acopio(p_regla text, p_datos jsonb)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  d public.acopio_descuentos;
  antes public.acopio_descuentos;
  v numeric;
  v_rubro text;
  v_bool boolean;
  v_motivo text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los descuentos los cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into d from public.acopio_descuentos where regla = p_regla for update;
  if d.regla is null then raise exception 'El descuento no existe.'; end if;
  antes := d;
  if p_datos ? 'rubro' then
    v_rubro := nullif(lower(btrim(coalesce(p_datos ->> 'rubro', ''))), '');
    if v_rubro is not null and v_rubro !~ '^[a-z][a-z0-9_]{1,29}$' then
      raise exception 'El rubro es el código del rubro en el catálogo (letras minúsculas, números y _).';
    end if;
    d.rubro := v_rubro;
  end if;
  if p_datos ? 'umbral' then
    v := public.acopio_numero(p_datos ->> 'umbral', 'El umbral debe ser un número.');
    if v is not null and (v < 0 or v > 10000) then raise exception 'El umbral va de 0 a 10.000.'; end if;
    d.umbral := round(v, 3);
  end if;
  if p_datos ? 'forma' then
    if p_datos ->> 'forma' is null or p_datos ->> 'forma' not in ('monto_kg', 'pct_kg_por_punto') then
      raise exception 'Elija la forma del descuento: porcentaje de kilos por cada punto o monto fijo por kg.';
    end if;
    d.forma := p_datos ->> 'forma';
  end if;
  if p_datos ? 'pct_por_punto' then
    v := public.acopio_numero(p_datos ->> 'pct_por_punto', 'El porcentaje por punto debe ser un número.');
    if v is not null then
      v := round(v, 3);
      if v <= 0 or v > 100 then raise exception 'El porcentaje por punto va de más de 0 a 100 %%.'; end if;
    end if;
    d.pct_por_punto := v;
  end if;
  if p_datos ? 'monto_kg' then
    v := public.acopio_numero(p_datos ->> 'monto_kg', 'El descuento por kg debe ser un número.');
    if v is not null then
      v := round(v, 4);
      if v <= 0 or v > 100 then raise exception 'El descuento va de más de 0 a 100 por kg.'; end if;
    end if;
    d.monto_kg := v;
  end if;
  if p_datos ? 'moneda' then
    if p_datos ->> 'moneda' not in ('USD', 'BOB') then raise exception 'Elija la moneda del descuento (USD o BOB).'; end if;
    d.moneda := p_datos ->> 'moneda';
  end if;
  if p_datos ? 'activo' then
    v_bool := case when jsonb_typeof(p_datos -> 'activo') = 'boolean' then (p_datos ->> 'activo')::boolean
                   when p_datos ->> 'activo' in ('true', 'false') then (p_datos ->> 'activo')::boolean end;
    if v_bool is null then raise exception 'Indique si el descuento se aplica (sí o no).'; end if;
    d.activo := v_bool;
  end if;
  if d.activo and d.forma = 'pct_kg_por_punto' and (d.rubro is null or d.umbral is null or d.pct_por_punto is null) then
    raise exception 'Para aplicar el descuento por % escriba el rubro, el umbral y el porcentaje de kilos por cada punto.', lower(d.nombre);
  end if;
  if d.activo and d.forma = 'monto_kg' and (d.rubro is null or d.umbral is null or d.monto_kg is null) then
    raise exception 'Para aplicar el descuento por % escriba el rubro, el umbral y el monto por kg.', lower(d.nombre);
  end if;
  if (d.rubro, d.umbral, d.forma, d.pct_por_punto, d.monto_kg, d.moneda, d.activo)
     is not distinct from (antes.rubro, antes.umbral, antes.forma, antes.pct_por_punto, antes.monto_kg, antes.moneda, antes.activo) then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (queda en la historia).'; end if;
  update public.acopio_descuentos
     set rubro = d.rubro, umbral = d.umbral, forma = d.forma, pct_por_punto = d.pct_por_punto, monto_kg = d.monto_kg, moneda = d.moneda,
         activo = d.activo, actualizado_en = now(), actualizado_por = auth.uid()
   where regla = d.regla;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('descuento', d.regla,
          jsonb_build_object('nombre', antes.nombre, 'rubro', antes.rubro, 'umbral', antes.umbral, 'forma', antes.forma, 'pct_por_punto', antes.pct_por_punto,
                             'monto_kg', antes.monto_kg, 'moneda', antes.moneda, 'activo', antes.activo),
          jsonb_build_object('nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral, 'forma', d.forma, 'pct_por_punto', d.pct_por_punto,
                             'monto_kg', d.monto_kg, 'moneda', d.moneda, 'activo', d.activo),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_descuento_acopio(text, jsonb) from public, anon;
grant execute on function public.guardar_descuento_acopio(text, jsonb) to authenticated;

-- Descuento pactado con un productor. p_datos: {proveedor_id, regla, activo (false = exento), forma?, umbral?,
-- pct_por_punto?, monto_kg?, moneda?, vigente_desde, vigente_hasta?, motivo}. Si el productor tiene un pactado abierto
-- (sin hasta) de esa regla que empezó antes, se cierra el día anterior (no antes de la última boleta de una liquidación
-- aprobada que lo usó). Ningún otro solape. Devuelve el id.
create or replace function public.guardar_descuento_pactado_acopio(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_prov uuid;
  v_prov_nombre text;
  v_activo boolean;
  v_forma text;
  v_umbral numeric;
  v_pct numeric;
  v_monto numeric;
  v_moneda text;
  v_desde date;
  v_hasta date;
  v_motivo text;
  v_usado date;
  d public.acopio_descuentos;
  abierto public.acopio_descuentos_pactados;
  nuevo public.acopio_descuentos_pactados;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los descuentos pactados con un productor los ponen gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del descuento pactado.'; end if;
  v_prov := public.acopio_uuid(p_datos ->> 'proveedor_id', 'El productor no es válido.');
  if v_prov is null then raise exception 'Elija el productor.'; end if;
  select nombre into v_prov_nombre from public.proveedores where id = v_prov;
  if v_prov_nombre is null then raise exception 'El productor no existe.'; end if;
  select * into d from public.acopio_descuentos where regla = p_datos ->> 'regla';
  if d.regla is null then raise exception 'Elija el descuento (daño mayor, daño menor o impurezas críticas).'; end if;
  v_activo := case when p_datos -> 'activo' is null then true
                   when jsonb_typeof(p_datos -> 'activo') = 'boolean' then (p_datos ->> 'activo')::boolean
                   when p_datos ->> 'activo' in ('true', 'false') then (p_datos ->> 'activo')::boolean end;
  if v_activo is null then raise exception 'Indique si el descuento se aplica al productor o si está exento.'; end if;
  if v_activo then
    if d.rubro is null then
      raise exception 'El descuento por % no tiene rubro del análisis: cárguelo en el descuento general antes de pactarlo.', lower(d.nombre);
    end if;
    v_forma := nullif(btrim(p_datos ->> 'forma'), '');
    if v_forma is null or v_forma not in ('monto_kg', 'pct_kg_por_punto') then
      raise exception 'Elija la forma del descuento: porcentaje de kilos por cada punto o monto fijo por kg.';
    end if;
    v_umbral := public.acopio_numero(p_datos ->> 'umbral', 'El umbral debe ser un número.');
    if v_umbral is null then raise exception 'Escriba el umbral del descuento pactado.'; end if;
    v_umbral := round(v_umbral, 3);
    if v_umbral < 0 or v_umbral > 10000 then raise exception 'El umbral va de 0 a 10.000.'; end if;
    if v_forma = 'pct_kg_por_punto' then
      v_pct := public.acopio_numero(p_datos ->> 'pct_por_punto', 'El porcentaje por punto debe ser un número.');
      if v_pct is null then raise exception 'Escriba el porcentaje de kilos que se descuenta por cada punto.'; end if;
      v_pct := round(v_pct, 3);
      if v_pct <= 0 or v_pct > 100 then raise exception 'El porcentaje por punto va de más de 0 a 100 %%.'; end if;
    else
      v_monto := public.acopio_numero(p_datos ->> 'monto_kg', 'El descuento por kg debe ser un número.');
      if v_monto is null then raise exception 'Escriba el monto que se descuenta por kg.'; end if;
      v_monto := round(v_monto, 4);
      if v_monto <= 0 or v_monto > 100 then raise exception 'El descuento va de más de 0 a 100 por kg.'; end if;
      v_moneda := nullif(btrim(p_datos ->> 'moneda'), '');
      if v_moneda is null or v_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda del descuento (USD o BOB).'; end if;
    end if;
  end if;
  begin
    v_desde := nullif(btrim(p_datos ->> 'vigente_desde'), '')::date;
    v_hasta := nullif(btrim(p_datos ->> 'vigente_hasta'), '')::date;
  exception when others then
    raise exception 'Las fechas de vigencia no son válidas.';
  end;
  if v_desde is null then raise exception 'Escriba desde qué fecha vale el descuento pactado.'; end if;
  if v_hasta is not null and v_hasta < v_desde then raise exception 'La vigencia termina antes de empezar.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del descuento pactado (al menos 5 letras).');
  if v_motivo is null then
    raise exception 'Escriba el motivo del descuento pactado (al menos 5 letras), por ejemplo «Acordado con el productor para la campaña 2027».';
  end if;

  lock table public.acopio_descuentos_pactados in share row exclusive mode;
  select * into abierto from public.acopio_descuentos_pactados p
   where p.proveedor_id = v_prov and p.regla = d.regla and p.vigente_hasta is null and p.vigente_desde < v_desde;
  if abierto.id is not null then
    v_usado := public.acopio_descuento_pactado_usado_hasta(abierto.id);
    if v_usado is not null and v_usado >= v_desde then
      raise exception 'El descuento pactado anterior ya se usó en liquidaciones aprobadas hasta el %: el nuevo vale desde el %.',
        to_char(v_usado, 'DD/MM/YYYY'), to_char(v_usado + 1, 'DD/MM/YYYY');
    end if;
    update public.acopio_descuentos_pactados set vigente_hasta = v_desde - 1, cerrado_por = auth.uid(), cerrado_en = now() where id = abierto.id;
  end if;
  insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, forma, umbral, monto_kg, moneda, pct_por_punto, vigente_desde,
                                                 vigente_hasta, motivo, creado_por)
  values (v_prov, d.regla, v_activo, v_forma, v_umbral, v_monto, v_moneda, v_pct, v_desde, v_hasta, v_motivo, auth.uid())
  returning * into nuevo;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('descuento_pactado', nuevo.id::text,
          case when abierto.id is null then null else jsonb_build_object('id', abierto.id, 'productor', v_prov_nombre, 'regla', d.regla,
            'activo', abierto.activo, 'forma', abierto.forma, 'umbral', abierto.umbral, 'pct_por_punto', abierto.pct_por_punto,
            'monto_kg', abierto.monto_kg, 'moneda', abierto.moneda, 'vigente_desde', abierto.vigente_desde, 'vigente_hasta', null) end,
          jsonb_build_object('productor', v_prov_nombre, 'regla', d.regla, 'activo', v_activo, 'forma', v_forma, 'umbral', v_umbral,
            'pct_por_punto', v_pct, 'monto_kg', v_monto, 'moneda', v_moneda, 'vigente_desde', v_desde, 'vigente_hasta', v_hasta,
            'cierra', case when abierto.id is null then null else jsonb_build_object('id', abierto.id, 'vigente_hasta', v_desde - 1) end),
          v_motivo, auth.uid());
  return nuevo.id;
end $$;
revoke all on function public.guardar_descuento_pactado_acopio(jsonb) from public, anon;
grant execute on function public.guardar_descuento_pactado_acopio(jsonb) to authenticated;

-- Cerrar (o mover) el fin de la vigencia de un descuento pactado, con motivo. No antes de la última boleta de una
-- liquidación aprobada que lo usó. p_hasta vacío = vuelve a quedar abierto (si no se superpone con otro).
create or replace function public.cerrar_descuento_pactado_acopio(p_id uuid, p_hasta date, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_usado date;
  v_prov_nombre text;
  p public.acopio_descuentos_pactados;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los descuentos pactados con un productor los ponen gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo (al menos 5 letras).'; end if;
  lock table public.acopio_descuentos_pactados in share row exclusive mode;
  select * into p from public.acopio_descuentos_pactados where id = p_id for update;
  if p.id is null then raise exception 'El descuento pactado no existe.'; end if;
  if p_hasta is not null and p_hasta < p.vigente_desde then
    raise exception 'El descuento pactado empieza el %: no se cierra antes.', to_char(p.vigente_desde, 'DD/MM/YYYY');
  end if;
  v_usado := public.acopio_descuento_pactado_usado_hasta(p.id);
  if v_usado is not null and p_hasta is not null and p_hasta < v_usado then
    raise exception 'El descuento pactado ya se usó en liquidaciones aprobadas hasta el %: no se cierra antes.', to_char(v_usado, 'DD/MM/YYYY');
  end if;
  if p.vigente_hasta is not distinct from p_hasta then return; end if;
  update public.acopio_descuentos_pactados set vigente_hasta = p_hasta, cerrado_por = auth.uid(), cerrado_en = now() where id = p.id;
  select nombre into v_prov_nombre from public.proveedores where id = p.proveedor_id;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('descuento_pactado', p.id::text,
          jsonb_build_object('productor', v_prov_nombre, 'regla', p.regla, 'vigente_desde', p.vigente_desde, 'vigente_hasta', p.vigente_hasta),
          jsonb_build_object('productor', v_prov_nombre, 'regla', p.regla, 'vigente_desde', p.vigente_desde, 'vigente_hasta', p_hasta),
          v_motivo, auth.uid());
end $$;
revoke all on function public.cerrar_descuento_pactado_acopio(uuid, date, text) from public, anon;
grant execute on function public.cerrar_descuento_pactado_acopio(uuid, date, text) to authenticated;
