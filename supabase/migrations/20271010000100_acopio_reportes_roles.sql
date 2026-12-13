-- =============================================================================
-- Fase 1 · Parte E · Acopio de maní en la Planta Monteagudo: reportes, respaldo en Excel y permisos en un solo lugar
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 5).
-- Se apoya en las Partes A a D (20271006000100 … 20271009000100) y, como ellas, va detrás del módulo «acopio»: con el
-- módulo apagado (Yacuiba) todas las funciones nuevas se niegan. SOLO LEE: no crea tablas, no cambia datos ni las
-- funciones de las Partes A a D.
--
--  1 · Permisos del acopio en un solo lugar: acopio_permisos() devuelve, para quien pregunta, qué puede ver y hacer en
--      todo el acopio (Partes A a E), armado con las mismas funciones que usan las tablas y las funciones de cada parte
--      (ve_acopio, puede_registrar_recepcion, acopio_decide, acopio_ve_liquidacion, acopio_ve_pagos…). La tabla de
--      quién ve qué está en docs/ACOPIO.md; el panel la arma igual (permisosAcopio en lib/acopioPermisos.ts) y las
--      pruebas comparan las dos con la misma tabla. No se agrega un perfil nuevo: los roles del acopio se cubren con
--      los perfiles de hoy (recepción = almacén, calidad = almacén o producción, liquidación = producción, aprobación y
--      retenidos = gerencia, pagos = tesorería).
--  2 · Reportes (solo lectura), cada uno con el mismo permiso que sus datos:
--      · Acopio por período (boletas), calidad promedio y microlotes / aflatoxina: administrador, gerencia, almacén y
--        producción (ve_acopio). Sin precios ni montos.
--      · Liquidaciones por período y estado (línea por microlote, con las columnas del libro Excel): administrador,
--        gerencia y producción (acopio_ve_liquidacion).
--      · Saldos a pagar con antigüedad y pagos por período y medio: administrador, gerencia, producción y tesorería
--        (acopio_ve_pagos). Tesorería no ve precios ni líneas de liquidación.
--      Filtros: rango de fechas (obligatorio, hasta 800 días), productor, comunidad o zona y calibre (el calibre filtra
--      microlotes y líneas de liquidación; en pagos y saldos no aplica). Las funciones devuelven filas de detalle; el
--      panel agrupa (por día, semana, zona, municipio o productor), promedia y arma el Excel y el CSV.
--  3 · Tablero de la página del acopio (tablero_acopio()): kg de hoy y de los últimos 7 días, microlotes pendientes de
--      laboratorio y retenidos (ve_acopio), liquidaciones en revisión (acopio_ve_liquidacion) y saldo a pagar por
--      moneda (acopio_ve_pagos). Cada parte sale solo para quien la puede ver.
--  4 · Opciones de los filtros (opciones_reportes_acopio()): productores, zonas y calibres, para quien ve algún reporte.
--
-- Reversión: supabase/revertir/20271010000100_acopio_reportes_roles.sql (solo quita estas funciones: no hay datos).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Permisos del acopio en un solo lugar
-- ---------------------------------------------------------------------------
create or replace function public.acopio_permisos()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  a boolean := public.acopio_activo();
  v_acopio boolean := public.ve_acopio();
  v_liq boolean := public.acopio_ve_liquidacion();
  v_pagos boolean := public.acopio_ve_pagos();
  v_recibe boolean := public.puede_registrar_recepcion();
  v_decide boolean := public.acopio_decide();
  v_admin boolean := public.acopio_es_admin();
begin
  return jsonb_build_object(
    'activo', a,
    -- Parte A · boletas y productores
    've_acopio', v_acopio,
    'registra_boletas', a and v_recibe,
    'anula_boletas', a and v_decide,
    'carga_productores', a and public.puede_editar_planta(),
    'configura', a and v_admin,
    -- Parte B · calidad, microlotes y aflatoxina
    'registra_calidad', a and v_recibe,
    'retiene_microlotes', a and (v_recibe or public.tiene_perfil('gerencia')),
    'decide_microlotes', a and v_decide,
    'libera_fuera_limite', a and v_admin,
    -- Parte C · precios y liquidaciones
    've_liquidaciones', v_liq,
    'prepara_liquidaciones', a and public.acopio_prepara_liquidacion(),
    'aprueba_liquidaciones', a and v_decide,
    'cambia_precios', a and v_decide,
    -- Parte D · cuentas y pagos a productores
    've_pagos', v_pagos,
    'registra_pagos', a and public.acopio_registra_pagos(),
    'anula_pagos', a and v_decide,
    -- Parte E · reportes y tablero
    'reportes', jsonb_build_object('recepcion', v_acopio, 'calidad', v_acopio, 'microlotes', v_acopio,
                                   'liquidaciones', v_liq, 'saldos', v_pagos, 'pagos', v_pagos));
end $$;
comment on function public.acopio_permisos() is
  'Qué ve y qué hace en el acopio quien pregunta (Partes A a E), con las mismas funciones de permiso de cada parte. Todo false con el módulo apagado. Tabla completa en docs/ACOPIO.md.';
revoke all on function public.acopio_permisos() from public, anon;
grant execute on function public.acopio_permisos() to authenticated, service_role;

-- ¿Ve este reporte? recepcion, calidad y microlotes: ve_acopio(); liquidaciones: acopio_ve_liquidacion(); saldos y
-- pagos: acopio_ve_pagos(). Todas exigen el módulo prendido.
create or replace function public.acopio_ve_reporte(p_reporte text)
returns boolean language sql stable security definer
set search_path = public as $$
  select case p_reporte
           when 'recepcion' then public.ve_acopio()
           when 'calidad' then public.ve_acopio()
           when 'microlotes' then public.ve_acopio()
           when 'liquidaciones' then public.acopio_ve_liquidacion()
           when 'saldos' then public.acopio_ve_pagos()
           when 'pagos' then public.acopio_ve_pagos()
           else false end
$$;
revoke all on function public.acopio_ve_reporte(text) from public, anon, authenticated;

-- Módulo prendido, permiso del reporte y rango de fechas válido (desde ≤ hasta, hasta 800 días).
create or replace function public.acopio_exigir_reporte(p_reporte text, p_desde date, p_hasta date)
returns void language plpgsql stable
set search_path = public as $$
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_ve_reporte(p_reporte),
    case p_reporte
      when 'liquidaciones' then 'El reporte de liquidaciones lo ven administrador, gerencia y producción.'
      when 'saldos' then 'Los saldos a pagar a productores los ven administrador, gerencia, producción y tesorería.'
      when 'pagos' then 'Los pagos a productores los ven administrador, gerencia, producción y tesorería.'
      else 'Los reportes de recepción, calidad y microlotes del acopio los ven administrador, gerencia, almacén y producción.' end);
  if p_reporte = 'saldos' then return; end if;
  if p_desde is null or p_hasta is null then raise exception 'Elija el rango de fechas del reporte (desde y hasta).'; end if;
  if p_desde > p_hasta then raise exception 'La fecha «desde» es posterior a «hasta».'; end if;
  if p_hasta - p_desde > 800 then raise exception 'El rango del reporte va hasta 800 días: acórtelo.'; end if;
end $$;
revoke all on function public.acopio_exigir_reporte(text, date, date) from public, anon, authenticated;

-- Comunidad o zona para comparar (sin espacios de más, sin mayúsculas). null o vacío = sin filtro.
create or replace function public.acopio_zona_normal(p text)
returns text language sql immutable
set search_path = public as $$
  select nullif(lower(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g'))), '')
$$;
revoke all on function public.acopio_zona_normal(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Reportes
-- ---------------------------------------------------------------------------
-- Acopio por período: una fila por boleta (también las anuladas, marcadas: el panel no las suma). Con filtro de
-- calibre: solo las boletas con algún microlote sin anular de ese calibre (los kg por calibre salen de los microlotes).
create or replace function public.reporte_acopio_recepcion(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                           p_zona text default null, p_calibre uuid default null)
returns table (boleta_id uuid, numero integer, fecha date, proveedor_id uuid, productor text, codigo_productor text, zona text,
               municipio text, sacos integer, bruto_kg numeric, tara_kg numeric, neto_kg numeric, kg_microlotes numeric,
               microlotes integer, calibres text, anulada boolean)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
begin
  perform public.acopio_exigir_reporte('recepcion', p_desde, p_hasta);
  return query
  select b.id, b.numero, b.fecha, b.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, b.sacos, b.bruto_kg, b.tara_kg, b.neto_kg,
         coalesce(m.kg, 0)::numeric, coalesce(m.n, 0)::int, m.calibres, b.anulada_en is not null
    from public.boletas_acopio b
    join public.proveedores pr on pr.id = b.proveedor_id
    left join lateral (
      select sum(x.kg) as kg, count(*) as n, string_agg(distinct k.codigo, ', ' order by k.codigo) as calibres
        from public.microlotes_acopio x left join public.clases_producto k on k.id = x.clase_id
       where x.boleta_id = b.id and x.estado <> 'anulado') m on true
   where b.fecha between p_desde and p_hasta
     and (p_proveedor is null or b.proveedor_id = p_proveedor)
     and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
     and (p_calibre is null or exists (select 1 from public.microlotes_acopio x
                                        where x.boleta_id = b.id and x.estado <> 'anulado' and x.clase_id = p_calibre))
   order by b.fecha, b.numero;
end $$;
revoke all on function public.reporte_acopio_recepcion(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_recepcion(date, date, uuid, text, uuid) to authenticated;

-- Microlotes y aflatoxina: una fila por microlote de las boletas del período (también los anulados, con su estado), con
-- el resultado que manda (el peor de la muestra vigente), su límite, el dictamen y el destino.
create or replace function public.reporte_acopio_microlotes(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                            p_zona text default null, p_calibre uuid default null)
returns table (microlote_id uuid, codigo text, boleta_numero integer, fecha date, proveedor_id uuid, productor text,
               codigo_productor text, zona text, municipio text, calibre text, kg numeric, estado text, requiere_laboratorio boolean,
               ubicacion text, destino text, aflatoxina_ppb numeric, aflatoxina_b1_ppb numeric, limite_ppb numeric,
               dictamen text, resultado_fecha date, laboratorio text, certificado text, resultados integer, muestra smallint)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
begin
  perform public.acopio_exigir_reporte('microlotes', p_desde, p_hasta);
  return query
  select m.id, m.codigo, b.numero, b.fecha, m.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, k.codigo, m.kg, m.estado,
         m.requiere_laboratorio, m.ubicacion, d.nombre, m.aflatoxina_ppb, m.aflatoxina_b1_ppb, m.aflatoxina_limite_ppb, m.aflatoxina_dictamen,
         r.fecha, r.laboratorio, r.certificado,
         (select count(*)::int from public.resultados_aflatoxina_acopio x where x.microlote_id = m.id), m.muestra
    from public.microlotes_acopio m
    join public.boletas_acopio b on b.id = m.boleta_id
    join public.proveedores pr on pr.id = m.proveedor_id
    left join public.clases_producto k on k.id = m.clase_id
    left join public.acopio_destinos d on d.id = m.destino_id
    left join public.resultados_aflatoxina_acopio r on r.id = m.aflatoxina_resultado_id
   where b.fecha between p_desde and p_hasta
     and (p_proveedor is null or m.proveedor_id = p_proveedor)
     and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
     and (p_calibre is null or m.clase_id = p_calibre)
   order by b.fecha, b.numero, m.numero;
end $$;
revoke all on function public.reporte_acopio_microlotes(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_microlotes(date, date, uuid, text, uuid) to authenticated;

-- Calidad: el valor de cada rubro con los kg que representa, para promediar ponderado por kg (por productor o zona).
-- Calidad que vale para cada microlote sin anular = su análisis vigente o, si no tiene, el vigente de su boleta (como la
-- liquidación de la Parte C), con los kg del microlote. Una boleta sin microlotes: el análisis vigente de la boleta con
-- su neto. Boletas anuladas no cuentan. Con filtro de calibre, solo microlotes de ese calibre.
create or replace function public.reporte_acopio_calidad(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                         p_zona text default null, p_calibre uuid default null)
returns table (boleta_id uuid, boleta_numero integer, fecha date, microlote_id uuid, microlote text, proveedor_id uuid, productor text,
               codigo_productor text, zona text, municipio text, calibre text, kg numeric, origen text, rubro text, nombre text,
               unidad text, valor numeric, orden integer)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
begin
  perform public.acopio_exigir_reporte('calidad', p_desde, p_hasta);
  return query
  with boletas as (
    select b.* from public.boletas_acopio b join public.proveedores pr on pr.id = b.proveedor_id
     where b.anulada_en is null and b.fecha between p_desde and p_hasta
       and (p_proveedor is null or b.proveedor_id = p_proveedor)
       and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
  ), partes as (
    -- Microlotes sin anular: su análisis o el de la boleta.
    select b.id as boleta_id, b.numero, b.fecha, b.proveedor_id, m.id as microlote_id, m.codigo as microlote, m.clase_id, m.kg,
           coalesce(am.id, ab.id) as analisis_id, case when am.id is not null then 'microlote' else 'boleta' end as origen
      from boletas b
      join public.microlotes_acopio m on m.boleta_id = b.id and m.estado <> 'anulado'
      left join public.analisis_calidad_acopio am on am.microlote_id = m.id and am.reemplazado_en is null
      left join public.analisis_calidad_acopio ab on ab.boleta_id = b.id and ab.microlote_id is null and ab.reemplazado_en is null
     where p_calibre is null or m.clase_id = p_calibre
    union all
    -- Boletas sin microlotes: el análisis de la boleta con su neto.
    select b.id, b.numero, b.fecha, b.proveedor_id, null, null, null, b.neto_kg, ab.id, 'boleta'
      from boletas b
      join public.analisis_calidad_acopio ab on ab.boleta_id = b.id and ab.microlote_id is null and ab.reemplazado_en is null
     where p_calibre is null
       and not exists (select 1 from public.microlotes_acopio m where m.boleta_id = b.id and m.estado <> 'anulado')
  )
  select p.boleta_id, p.numero, p.fecha, p.microlote_id, p.microlote, p.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio,
         k.codigo, p.kg, p.origen, v.rubro, v.nombre, v.unidad, v.valor, v.orden
    from partes p
    join public.proveedores pr on pr.id = p.proveedor_id
    join public.valores_calidad_acopio v on v.analisis_id = p.analisis_id
    left join public.clases_producto k on k.id = p.clase_id
   order by p.fecha, p.numero, p.microlote nulls first, v.orden, v.rubro;
end $$;
revoke all on function public.reporte_acopio_calidad(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_calidad(date, date, uuid, text, uuid) to authenticated;

-- Liquidaciones del período (por su fecha), en todos sus estados: una fila por línea (microlote) con los datos de la
-- liquidación, la calidad usada, la regla de calibre, el precio por kg (si la línea tiene un solo precio) y los
-- descuentos. Con filtro de calibre, solo las líneas de microlotes de ese calibre declarado.
create or replace function public.reporte_acopio_liquidaciones(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                               p_zona text default null, p_calibre uuid default null)
returns table (liquidacion_id uuid, numero integer, fecha date, estado text, proveedor_id uuid, productor text, codigo_productor text,
               documento text, zona text, municipio text, moneda text, tipo_cambio numeric, tipo_cambio_fuente text, total numeric,
               aprobado_en timestamptz, anulada_motivo text, avisos integer, orden smallint, microlote text, boleta_numero integer,
               boleta_fecha date, kg numeric, estado_microlote text, clase_declarada text, clase_liquidada text, reclasificacion text,
               conteo numeric, precio_kg numeric, precio_moneda text, pactado boolean, tramos integer, valores jsonb, descuentos jsonb,
               importe_bruto numeric, importe numeric)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
begin
  perform public.acopio_exigir_reporte('liquidaciones', p_desde, p_hasta);
  return query
  select l.id, l.numero, l.fecha, l.estado, l.proveedor_id, pr.nombre, pr.codigo, pr.documento, pr.zona, pr.municipio, l.moneda,
         l.tipo_cambio, l.tipo_cambio_fuente, l.total, l.aprobado_en, l.anulada_motivo,
         (select count(*)::int from public.liquidaciones_acopio_alertas a where a.liquidacion_id = l.id and a.resuelta_en is null),
         li.orden, m.codigo, b.numero, b.fecha, li.kg, li.estado_microlote, li.clase_declarada, li.clase_liquidada, li.reclasificacion,
         nullif(li.calculo -> 'regla_calibre' ->> 'conteo', '')::numeric,
         case when jsonb_array_length(coalesce(li.calculo -> 'tramos', '[]')) = 1 then (li.calculo -> 'tramos' -> 0 ->> 'precio_kg')::numeric end,
         case when jsonb_array_length(coalesce(li.calculo -> 'tramos', '[]')) = 1 then li.calculo -> 'tramos' -> 0 ->> 'moneda' end,
         coalesce((li.calculo -> 'tramos' -> 0 ->> 'pactado')::boolean, false),
         jsonb_array_length(coalesce(li.calculo -> 'tramos', '[]'))::int,
         coalesce(li.calculo -> 'calidad' -> 'valores', '{}'), coalesce(li.calculo -> 'descuentos', '[]'),
         li.importe_bruto, li.importe
    from public.liquidaciones_acopio l
    join public.proveedores pr on pr.id = l.proveedor_id
    join public.lineas_liquidacion_acopio li on li.liquidacion_id = l.id
    join public.microlotes_acopio m on m.id = li.microlote_id
    join public.boletas_acopio b on b.id = li.boleta_id
   where l.fecha between p_desde and p_hasta
     and (p_proveedor is null or l.proveedor_id = p_proveedor)
     and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
     and (p_calibre is null or m.clase_id = p_calibre)
   order by l.fecha, l.numero, li.orden;
end $$;
revoke all on function public.reporte_acopio_liquidaciones(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_liquidaciones(date, date, uuid, text, uuid) to authenticated;

-- Pagos y anticipos del período (por su fecha), también los anulados (marcados): lo aplicado, lo disponible (a favor de
-- la empresa) y a qué liquidaciones se aplicó. El calibre no aplica.
create or replace function public.reporte_acopio_pagos(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                       p_zona text default null, p_calibre uuid default null)
returns table (pago_id uuid, numero integer, tipo text, fecha date, proveedor_id uuid, productor text, codigo_productor text,
               zona text, municipio text, moneda text, monto_cts bigint, medio text, referencia text, tipo_cambio numeric,
               aplicado_cts bigint, disponible_cts bigint, liquidaciones text, anulado boolean, anulado_motivo text, observaciones text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
begin
  perform public.acopio_exigir_reporte('pagos', p_desde, p_hasta);
  return query
  select p.id, p.numero, p.tipo, p.fecha, p.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, p.moneda, p.monto_cts, p.medio,
         p.referencia, p.tipo_cambio,
         case when p.anulado_en is null then coalesce(a.aplicado, 0) else 0 end::bigint,
         public.acopio_disponible_pago(p.id), a.liquidaciones, p.anulado_en is not null, p.anulado_motivo, p.observaciones
    from public.pagos_acopio p
    join public.proveedores pr on pr.id = p.proveedor_id
    left join lateral (
      select sum(x.monto_pago_cts) as aplicado,
             string_agg(distinct 'L-' || lpad(c.numero::text, greatest(5, length(c.numero::text)), '0'), ', ' order by 'L-' || lpad(c.numero::text, greatest(5, length(c.numero::text)), '0')) as liquidaciones
        from public.aplicaciones_pago_acopio x join public.cuentas_pagar_acopio c on c.id = x.cuenta_id
       where x.pago_id = p.id and x.anulada_en is null) a on true
   where p.fecha between p_desde and p_hasta
     and (p_proveedor is null or p.proveedor_id = p_proveedor)
     and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
   order by p.fecha, p.numero;
end $$;
revoke all on function public.reporte_acopio_pagos(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_pagos(date, date, uuid, text, uuid) to authenticated;

-- Saldos a pagar a hoy (La Paz): cada cuenta vigente con saldo («cuenta») y cada pago o anticipo con algo sin aplicar
-- («a_favor», a favor de la empresa). dias_antiguedad = días desde la aprobación (o desde la fecha del pago);
-- dias_vencida = días desde el vencimiento (negativo: faltan días; vacío: sin plazo). Sin rango de fechas.
create or replace function public.reporte_acopio_saldos(p_proveedor uuid default null, p_zona text default null)
returns table (tipo text, id uuid, proveedor_id uuid, productor text, codigo_productor text, zona text, municipio text, numero integer,
               fecha date, aprobada date, vence_el date, moneda text, monto_cts bigint, saldo_cts bigint, dias_antiguedad integer,
               dias_vencida integer, avisos text)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_zona text := public.acopio_zona_normal(p_zona);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  perform public.acopio_exigir_reporte('saldos', null, null);
  return query
  select x.* from (
    select 'cuenta'::text as t, c.id as i, c.proveedor_id as prov, pr.nombre as nom, pr.codigo as cod, pr.zona as zon, pr.municipio as mun,
           c.numero as num, c.fecha as fec, (c.aprobada_en at time zone 'America/La_Paz')::date as apr, c.vence_el as ven, c.moneda as mon,
           c.monto_cts as monto, public.acopio_saldo_cuenta(c.id) as saldo,
           (v_hoy - (c.aprobada_en at time zone 'America/La_Paz')::date)::int as antig, (v_hoy - c.vence_el)::int as venc,
           public.acopio_avisos_cuenta(c.liquidacion_id) as avi
      from public.cuentas_pagar_acopio c join public.proveedores pr on pr.id = c.proveedor_id
     where c.estado = 'vigente'
       and (p_proveedor is null or c.proveedor_id = p_proveedor)
       and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
    union all
    select 'a_favor', p.id, p.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, p.numero, p.fecha, null::date, null::date, p.moneda,
           p.monto_cts, public.acopio_disponible_pago(p.id), (v_hoy - p.fecha)::int, null::int, null::text
      from public.pagos_acopio p join public.proveedores pr on pr.id = p.proveedor_id
     where p.anulado_en is null
       and (p_proveedor is null or p.proveedor_id = p_proveedor)
       and (v_zona is null or public.acopio_zona_normal(pr.zona) = v_zona)
  ) x
  where x.saldo > 0
  order by x.nom, x.cod, x.mon, x.fec, x.t, x.num;
end $$;
revoke all on function public.reporte_acopio_saldos(uuid, text) from public, anon;
grant execute on function public.reporte_acopio_saldos(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Tablero de la página del acopio
-- ---------------------------------------------------------------------------
-- Solo las partes que quien pregunta puede ver: recepcion {kg_hoy, boletas_hoy, kg_semana, boletas_semana,
-- pendientes_laboratorio, kg_pendientes, retenidos, kg_retenidos}; liquidaciones {en_revision, borradores, con_avisos};
-- pagos {saldos: [{moneda, por_pagar_cts, a_favor_cts, vencidas, vencen_semana}]}. «Semana» = los últimos 7 días con hoy.
create or replace function public.tablero_acopio()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v jsonb := '{}';
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.ve_acopio() or public.acopio_ve_pagos(),
    'El tablero del acopio lo ven administrador, gerencia, almacén, producción y tesorería.');
  if public.ve_acopio() then
    v := v || jsonb_build_object('recepcion', (
      select jsonb_build_object(
        'kg_hoy', coalesce(sum(b.neto_kg) filter (where b.fecha = v_hoy), 0),
        'boletas_hoy', count(*) filter (where b.fecha = v_hoy),
        'kg_semana', coalesce(sum(b.neto_kg), 0),
        'boletas_semana', count(*),
        'pendientes_laboratorio', (select count(*) from public.microlotes_acopio where estado = 'pendiente_laboratorio'),
        'kg_pendientes', (select coalesce(sum(kg), 0) from public.microlotes_acopio where estado = 'pendiente_laboratorio'),
        'retenidos', (select count(*) from public.microlotes_acopio where estado = 'retenido'),
        'kg_retenidos', (select coalesce(sum(kg), 0) from public.microlotes_acopio where estado = 'retenido'))
        from public.boletas_acopio b where b.anulada_en is null and b.fecha between v_hoy - 6 and v_hoy));
  end if;
  if public.acopio_ve_liquidacion() then
    v := v || jsonb_build_object('liquidaciones', jsonb_build_object(
      'en_revision', (select count(*) from public.liquidaciones_acopio where estado = 'en_revision'),
      'borradores', (select count(*) from public.liquidaciones_acopio where estado = 'borrador'),
      'con_avisos', (select count(distinct a.liquidacion_id) from public.liquidaciones_acopio_alertas a
                      join public.liquidaciones_acopio l on l.id = a.liquidacion_id
                     where a.resuelta_en is null and l.estado in ('en_revision', 'aprobada'))));
  end if;
  if public.acopio_ve_pagos() then
    v := v || jsonb_build_object('pagos', jsonb_build_object('saldos', (
      select coalesce(jsonb_agg(jsonb_build_object('moneda', s.moneda, 'por_pagar_cts', s.por_pagar, 'a_favor_cts', s.a_favor,
                                                   'vencidas', s.vencidas, 'vencen_semana', s.vencen) order by s.moneda), '[]')
        from (select j.moneda, sum(j.por_pagar)::bigint as por_pagar, sum(j.a_favor)::bigint as a_favor,
                     sum(j.vencida)::int as vencidas, sum(j.vence)::int as vencen
                from (select c.moneda, public.acopio_saldo_cuenta(c.id) as por_pagar, 0::bigint as a_favor,
                             (public.acopio_saldo_cuenta(c.id) > 0 and c.vence_el < v_hoy)::int as vencida,
                             (public.acopio_saldo_cuenta(c.id) > 0 and c.vence_el between v_hoy and v_hoy + 6)::int as vence
                        from public.cuentas_pagar_acopio c where c.estado = 'vigente'
                      union all
                      select p.moneda, 0, public.acopio_disponible_pago(p.id), 0, 0 from public.pagos_acopio p where p.anulado_en is null) j
               group by j.moneda
              having sum(j.por_pagar) > 0 or sum(j.a_favor) > 0) s)));
  end if;
  return v;
end $$;
revoke all on function public.tablero_acopio() from public, anon;
grant execute on function public.tablero_acopio() to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Opciones de los filtros
-- ---------------------------------------------------------------------------
-- productores (los del tipo de la configuración y los que tienen boletas, liquidaciones o pagos), zonas y calibres del
-- producto que se acopia. Para quien ve algún reporte.
create or replace function public.opciones_reportes_acopio()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.ve_acopio() or public.acopio_ve_pagos(),
    'Los reportes del acopio los ven administrador, gerencia, almacén, producción y tesorería.');
  select * into c from public.acopio_configuracion where id;
  return jsonb_build_object(
    'productores', (
      select coalesce(jsonb_agg(jsonb_build_object('id', pr.id, 'nombre', pr.nombre, 'codigo', pr.codigo, 'zona', pr.zona,
                                                   'municipio', pr.municipio) order by pr.nombre, pr.codigo), '[]')
        from public.proveedores pr
       where exists (select 1 from public.proveedores_tipos t where t.proveedor_id = pr.id and t.tipo_id = c.tipo_proveedor_id)
          or exists (select 1 from public.boletas_acopio b where b.proveedor_id = pr.id)
          or exists (select 1 from public.pagos_acopio p where p.proveedor_id = pr.id)),
    'zonas', (
      select coalesce(jsonb_agg(z.zona order by z.zona), '[]')
        from (select distinct on (public.acopio_zona_normal(pr.zona)) btrim(pr.zona) as zona
                from public.proveedores pr
               where public.acopio_zona_normal(pr.zona) is not null
                 and (exists (select 1 from public.proveedores_tipos t where t.proveedor_id = pr.id and t.tipo_id = c.tipo_proveedor_id)
                      or exists (select 1 from public.boletas_acopio b where b.proveedor_id = pr.id))
               order by public.acopio_zona_normal(pr.zona), pr.zona) z),
    'calibres', (
      select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'codigo', k.codigo, 'nombre', k.nombre) order by k.orden, k.codigo), '[]')
        from public.clases_producto k where k.producto_id = c.producto_id));
end $$;
revoke all on function public.opciones_reportes_acopio() from public, anon;
grant execute on function public.opciones_reportes_acopio() to authenticated;
