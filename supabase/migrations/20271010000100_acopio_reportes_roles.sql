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
--      microlotes y líneas de liquidación; en pagos y saldos no aplica). Cada reporte devuelve su detalle en una sola
--      llamada (un arreglo jsonb, con un tope de 100.000 filas: más filas se niegan con «acote el período»), y
--      resumen_reporte_acopio() calcula en la base las agrupaciones (por día, semana, zona, municipio o productor),
--      promedios ponderados y totales, con las primeras filas del detalle: la pantalla no trae el detalle completo. El
--      panel arma con eso el Excel y el CSV. Con filtro de calibre, el acopio por período suma los kg de los
--      microlotes de ese calibre (no el neto de la boleta, que mezcla calibres).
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
    'corrige_calidad_liberada', a and v_decide,  -- corregir la calidad de un microlote ya liberado (Parte B)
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
-- Cada reporte es una función pública que devuelve UNA fila: un arreglo jsonb con todo el detalle (una sola llamada, sin
-- paginar ni volver a correr la consulta por páginas), con un tope de filas (acopio_max_filas_reporte(), 100.000): si
-- el reporte pasa el tope se niega con 54000 «acote el período o los filtros». El detalle lo arman funciones internas
-- (acopio_filas_*, sin EXECUTE para authenticated) que también usa el resumen de la pantalla (resumen_reporte_acopio):
-- las agrupaciones, promedios y totales se calculan aquí, en la base, y la pantalla solo trae las primeras filas del
-- detalle. El Excel lee el resumen y el arreglo completo, una vez cada uno.

-- Tope de filas del detalle de un reporte (Excel, CSV). Cambiarlo aquí si hace falta.
create or replace function public.acopio_max_filas_reporte()
returns integer language sql immutable
set search_path = public as $$
  select 100000
$$;
revoke all on function public.acopio_max_filas_reporte() from public, anon, authenticated;

-- Tramo de antigüedad (días desde la aprobación) y vencimiento (dias_vencida = hoy − vence_el) de una cuenta.
create or replace function public.acopio_tramo_antiguedad(p_dias integer)
returns text language sql immutable
set search_path = public as $$
  select case when p_dias <= 15 then '0-15' when p_dias <= 30 then '16-30' when p_dias <= 60 then '31-60'
              when p_dias <= 90 then '61-90' else '90+' end
$$;
revoke all on function public.acopio_tramo_antiguedad(integer) from public, anon, authenticated;

create or replace function public.acopio_vencimiento(p_dias_vencida integer)
returns text language sql immutable
set search_path = public as $$
  select case when p_dias_vencida is null then 'sin_plazo' when p_dias_vencida > 0 then 'vencida'
              when p_dias_vencida >= -6 then 'vence_semana' else 'por_vencer' end
$$;
revoke all on function public.acopio_vencimiento(integer) from public, anon, authenticated;

-- Texto de una comunidad, zona o municipio para mostrar (espacios de más fuera); null si está vacío.
create or replace function public.acopio_texto_zona(p text)
returns text language sql immutable
set search_path = public as $$
  select nullif(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')), '')
$$;
revoke all on function public.acopio_texto_zona(text) from public, anon, authenticated;

-- Acopio por período: una fila por boleta (también las anuladas, marcadas: no suman). Con filtro de calibre: solo las
-- boletas con algún microlote sin anular de ese calibre, y kg_microlotes / microlotes / calibres cuentan SOLO los
-- microlotes de ese calibre (el neto de la boleta sigue siendo el de toda la boleta).
create or replace function public.acopio_filas_recepcion(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns table (boleta_id uuid, numero integer, fecha date, proveedor_id uuid, productor text, codigo_productor text, zona text,
               municipio text, sacos integer, bruto_kg numeric, tara_kg numeric, neto_kg numeric, kg_microlotes numeric,
               microlotes integer, calibres text, anulada boolean)
language sql stable
set search_path = public as $$
  select b.id, b.numero, b.fecha, b.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, b.sacos, b.bruto_kg, b.tara_kg, b.neto_kg,
         coalesce(m.kg, 0)::numeric, coalesce(m.n, 0)::int, m.calibres, b.anulada_en is not null
    from public.boletas_acopio b
    join public.proveedores pr on pr.id = b.proveedor_id
    left join lateral (
      select sum(x.kg) as kg, count(*) as n, string_agg(distinct k.codigo, ', ' order by k.codigo) as calibres
        from public.microlotes_acopio x left join public.clases_producto k on k.id = x.clase_id
       where x.boleta_id = b.id and x.estado <> 'anulado' and (p_calibre is null or x.clase_id = p_calibre)) m on true
   where b.fecha between p_desde and p_hasta
     and (p_proveedor is null or b.proveedor_id = p_proveedor)
     and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
     and (p_calibre is null or exists (select 1 from public.microlotes_acopio x
                                        where x.boleta_id = b.id and x.estado <> 'anulado' and x.clase_id = p_calibre))
   order by b.fecha, b.numero
$$;
revoke all on function public.acopio_filas_recepcion(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Microlotes y aflatoxina: una fila por microlote de las boletas del período (también los anulados, con su estado), con
-- el resultado que manda (el peor de la muestra vigente), su límite, el dictamen y el destino.
create or replace function public.acopio_filas_microlotes(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns table (microlote_id uuid, codigo text, boleta_numero integer, fecha date, proveedor_id uuid, productor text,
               codigo_productor text, zona text, municipio text, calibre text, kg numeric, estado text, requiere_laboratorio boolean,
               ubicacion text, destino text, aflatoxina_ppb numeric, aflatoxina_b1_ppb numeric, limite_ppb numeric,
               dictamen text, resultado_fecha date, laboratorio text, certificado text, resultados integer, muestra smallint)
language sql stable
set search_path = public as $$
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
     and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
     and (p_calibre is null or m.clase_id = p_calibre)
   order by b.fecha, b.numero, m.numero
$$;
revoke all on function public.acopio_filas_microlotes(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Calidad: el valor de cada rubro con los kg que representa, para promediar ponderado por kg (por productor o zona).
-- Calidad que vale para cada microlote sin anular = su análisis vigente o, si no tiene, el vigente de su boleta (como la
-- liquidación de la Parte C), con los kg del microlote. Una boleta sin microlotes: el análisis vigente de la boleta con
-- su neto. Boletas anuladas no cuentan. Con filtro de calibre, solo microlotes de ese calibre. analisis_id = el análisis
-- que vale (varios microlotes de una boleta pueden compartir el de la boleta).
create or replace function public.acopio_filas_calidad(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns table (boleta_id uuid, boleta_numero integer, fecha date, microlote_id uuid, microlote text, analisis_id uuid, proveedor_id uuid,
               productor text, codigo_productor text, zona text, municipio text, calibre text, kg numeric, origen text, rubro text,
               nombre text, unidad text, valor numeric, orden integer)
language sql stable
set search_path = public as $$
  with boletas as (
    select b.* from public.boletas_acopio b join public.proveedores pr on pr.id = b.proveedor_id
     where b.anulada_en is null and b.fecha between p_desde and p_hasta
       and (p_proveedor is null or b.proveedor_id = p_proveedor)
       and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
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
  select p.boleta_id, p.numero, p.fecha, p.microlote_id, p.microlote, p.analisis_id, p.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio,
         k.codigo, p.kg, p.origen, v.rubro, v.nombre, v.unidad, v.valor, v.orden
    from partes p
    join public.proveedores pr on pr.id = p.proveedor_id
    join public.valores_calidad_acopio v on v.analisis_id = p.analisis_id
    left join public.clases_producto k on k.id = p.clase_id
   order by p.fecha, p.numero, p.microlote nulls first, v.orden, v.rubro
$$;
revoke all on function public.acopio_filas_calidad(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Liquidaciones del período (por su fecha), en todos sus estados: una fila por línea (microlote) con los datos de la
-- liquidación, la calidad usada, la regla de calibre, el precio por kg (si la línea tiene un solo precio) y los
-- descuentos (cada uno con su moneda). Con filtro de calibre, solo las líneas de microlotes de ese calibre declarado.
create or replace function public.acopio_filas_liquidaciones(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns table (liquidacion_id uuid, numero integer, fecha date, estado text, proveedor_id uuid, productor text, codigo_productor text,
               documento text, zona text, municipio text, moneda text, tipo_cambio numeric, tipo_cambio_fuente text, total numeric,
               aprobado_en timestamptz, anulada_motivo text, avisos integer, orden smallint, microlote text, boleta_numero integer,
               boleta_fecha date, kg numeric, estado_microlote text, clase_declarada text, clase_liquidada text, reclasificacion text,
               conteo numeric, precio_kg numeric, precio_moneda text, pactado boolean, tramos integer, valores jsonb, descuentos jsonb,
               importe_bruto numeric, importe numeric)
language sql stable
set search_path = public as $$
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
     and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
     and (p_calibre is null or m.clase_id = p_calibre)
   order by l.fecha, l.numero, li.orden
$$;
revoke all on function public.acopio_filas_liquidaciones(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Pagos y anticipos del período (por su fecha), también los anulados (marcados): lo aplicado, lo disponible (a favor de
-- la empresa) y a qué liquidaciones se aplicó. El calibre no aplica.
create or replace function public.acopio_filas_pagos(p_desde date, p_hasta date, p_proveedor uuid, p_zona text)
returns table (pago_id uuid, numero integer, tipo text, fecha date, proveedor_id uuid, productor text, codigo_productor text,
               zona text, municipio text, moneda text, monto_cts bigint, medio text, referencia text, tipo_cambio numeric,
               aplicado_cts bigint, disponible_cts bigint, liquidaciones text, anulado boolean, anulado_motivo text, observaciones text)
language sql stable
set search_path = public as $$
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
     and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
   order by p.fecha, p.numero
$$;
revoke all on function public.acopio_filas_pagos(date, date, uuid, text) from public, anon, authenticated;

-- Saldos a pagar a hoy (La Paz): cada cuenta vigente con saldo («cuenta») y cada pago o anticipo con algo sin aplicar
-- («a_favor», a favor de la empresa). dias_antiguedad = días desde la aprobación (o desde la fecha del pago);
-- dias_vencida = días desde el vencimiento (negativo: faltan días; vacío: sin plazo). Sin rango de fechas. El saldo de
-- cada cuenta y lo disponible de cada pago se calculan una sola vez.
create or replace function public.acopio_filas_saldos(p_proveedor uuid, p_zona text)
returns table (tipo text, id uuid, proveedor_id uuid, productor text, codigo_productor text, zona text, municipio text, numero integer,
               fecha date, aprobada date, vence_el date, moneda text, monto_cts bigint, saldo_cts bigint, dias_antiguedad integer,
               dias_vencida integer, avisos text)
language sql stable
set search_path = public as $$
  with hoy as (select (now() at time zone 'America/La_Paz')::date as d)
  select x.* from (
    select 'cuenta'::text as t, c.id as i, c.proveedor_id as prov, pr.nombre as nom, pr.codigo as cod, pr.zona as zon, pr.municipio as mun,
           c.numero as num, c.fecha as fec, (c.aprobada_en at time zone 'America/La_Paz')::date as apr, c.vence_el as ven, c.moneda as mon,
           c.monto_cts as monto, s.saldo,
           (hoy.d - (c.aprobada_en at time zone 'America/La_Paz')::date)::int as antig, (hoy.d - c.vence_el)::int as venc,
           public.acopio_avisos_cuenta(c.liquidacion_id) as avi
      from hoy, public.cuentas_pagar_acopio c join public.proveedores pr on pr.id = c.proveedor_id
      cross join lateral (select public.acopio_saldo_cuenta(c.id) as saldo) s
     where c.estado = 'vigente' and s.saldo > 0
       and (p_proveedor is null or c.proveedor_id = p_proveedor)
       and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
    union all
    select 'a_favor', p.id, p.proveedor_id, pr.nombre, pr.codigo, pr.zona, pr.municipio, p.numero, p.fecha, null::date, null::date, p.moneda,
           p.monto_cts, s.saldo, (hoy.d - p.fecha)::int, null::int, null::text
      from hoy, public.pagos_acopio p join public.proveedores pr on pr.id = p.proveedor_id
      cross join lateral (select public.acopio_disponible_pago(p.id) as saldo) s
     where p.anulado_en is null and s.saldo > 0
       and (p_proveedor is null or p.proveedor_id = p_proveedor)
       and (public.acopio_zona_normal(p_zona) is null or public.acopio_zona_normal(pr.zona) = public.acopio_zona_normal(p_zona))
  ) x
  order by x.nom, x.cod, x.mon, x.fec, x.t, x.num
$$;
revoke all on function public.acopio_filas_saldos(uuid, text) from public, anon, authenticated;

-- Las filas de un reporte como arreglo jsonb, en su orden (p_limite filas como mucho; null = todas).
create or replace function public.acopio_filas_json(p_reporte text, p_desde date, p_hasta date, p_proveedor uuid, p_zona text,
                                                    p_calibre uuid, p_limite integer)
returns jsonb language plpgsql stable
set search_path = public as $$
declare
  v jsonb;
begin
  case p_reporte
    when 'recepcion' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_recepcion(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) with ordinality limit p_limite) f;
    when 'microlotes' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_microlotes(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) with ordinality limit p_limite) f;
    when 'calidad' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_calidad(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) with ordinality limit p_limite) f;
    when 'liquidaciones' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_liquidaciones(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) with ordinality limit p_limite) f;
    when 'pagos' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_pagos(p_desde, p_hasta, p_proveedor, p_zona) with ordinality limit p_limite) f;
    when 'saldos' then
      select jsonb_agg(to_jsonb(f) - 'ordinality' order by f.ordinality) into v
        from (select * from public.acopio_filas_saldos(p_proveedor, p_zona) with ordinality limit p_limite) f;
    else
      raise exception 'Reporte del acopio desconocido: %.', p_reporte;
  end case;
  return coalesce(v, '[]');
end $$;
revoke all on function public.acopio_filas_json(text, date, date, uuid, text, uuid, integer) from public, anon, authenticated;

-- El detalle completo de un reporte, con el tope de filas (más filas: 54000, acote el período o los filtros).
create or replace function public.acopio_reporte_completo(p_reporte text, p_desde date, p_hasta date, p_proveedor uuid, p_zona text,
                                                          p_calibre uuid)
returns jsonb language plpgsql stable
set search_path = public as $$
declare
  v_max integer := public.acopio_max_filas_reporte();
  v jsonb;
begin
  perform public.acopio_exigir_reporte(p_reporte, p_desde, p_hasta);
  v := public.acopio_filas_json(p_reporte, p_desde, p_hasta, p_proveedor, p_zona, p_calibre, v_max + 1);
  if jsonb_array_length(v) > v_max then
    raise exception 'El reporte tiene más de % filas: acote el período o los filtros.', replace(to_char(v_max, 'FM999,999,999'), ',', '.')
      using errcode = '54000';
  end if;
  return v;
end $$;
revoke all on function public.acopio_reporte_completo(text, date, date, uuid, text, uuid) from public, anon, authenticated;

create or replace function public.reporte_acopio_recepcion(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                           p_zona text default null, p_calibre uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('recepcion', p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
$$;
revoke all on function public.reporte_acopio_recepcion(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_recepcion(date, date, uuid, text, uuid) to authenticated;

create or replace function public.reporte_acopio_microlotes(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                            p_zona text default null, p_calibre uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('microlotes', p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
$$;
revoke all on function public.reporte_acopio_microlotes(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_microlotes(date, date, uuid, text, uuid) to authenticated;

create or replace function public.reporte_acopio_calidad(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                         p_zona text default null, p_calibre uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('calidad', p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
$$;
revoke all on function public.reporte_acopio_calidad(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_calidad(date, date, uuid, text, uuid) to authenticated;

create or replace function public.reporte_acopio_liquidaciones(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                               p_zona text default null, p_calibre uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('liquidaciones', p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
$$;
revoke all on function public.reporte_acopio_liquidaciones(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_liquidaciones(date, date, uuid, text, uuid) to authenticated;

create or replace function public.reporte_acopio_pagos(p_desde date, p_hasta date, p_proveedor uuid default null,
                                                       p_zona text default null, p_calibre uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('pagos', p_desde, p_hasta, p_proveedor, p_zona, null)
$$;
revoke all on function public.reporte_acopio_pagos(date, date, uuid, text, uuid) from public, anon;
grant execute on function public.reporte_acopio_pagos(date, date, uuid, text, uuid) to authenticated;

create or replace function public.reporte_acopio_saldos(p_proveedor uuid default null, p_zona text default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  select public.acopio_reporte_completo('saldos', null, null, p_proveedor, p_zona, null)
$$;
revoke all on function public.reporte_acopio_saldos(uuid, text) from public, anon;
grant execute on function public.reporte_acopio_saldos(uuid, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 2b · Resumen de cada reporte (lo que muestra la pantalla y las hojas de resumen del Excel)
-- ---------------------------------------------------------------------------
-- Agrupaciones, promedios ponderados y totales calculados en la base sobre TODAS las filas del reporte (sin tope), más
-- las primeras p_filas del detalle y cuántas son en total. La pantalla trae solo esto; el Excel lo usa para sus hojas de
-- resumen y lee el detalle completo con reporte_acopio_*.

-- Acopio por período. base_kg: «neto» (neto de las boletas) o, con filtro de calibre, «microlotes» (los kg de los
-- microlotes de ese calibre: el neto de una boleta mezcla calibres). grupos: por día, semana (de lunes), zona, municipio
-- o productor, con su etiqueta. por_calibre: kg de los microlotes sin anular.
create or replace function public.acopio_resumen_recepcion(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid,
                                                           p_agrupar text)
returns jsonb language sql stable
set search_path = public as $$
  with b as materialized (
    select * from public.acopio_filas_recepcion(p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
  ), v as (
    select b.*, case when p_calibre is null then b.neto_kg else b.kg_microlotes end as kg_base,
           case p_agrupar
             when 'semana' then (b.fecha - (extract(isodow from b.fecha)::int - 1))::text
             when 'zona' then coalesce(public.acopio_zona_normal(b.zona), '')
             when 'municipio' then coalesce(public.acopio_zona_normal(b.municipio), '')
             when 'productor' then b.proveedor_id::text
             else b.fecha::text end as clave
      from b where not b.anulada
  ), total as (
    select coalesce(sum(kg_base), 0) as kg from v
  ), g as (
    select v.clave, count(*) as boletas, count(distinct v.proveedor_id) as productores, coalesce(sum(v.sacos), 0) as sacos,
           round(coalesce(sum(v.kg_base), 0), 2) as kg,
           case when t.kg > 0 then round(100 * coalesce(sum(v.kg_base), 0) / t.kg, 2) else 0 end as pct,
           case p_agrupar
             when 'semana' then 'Semana del ' || to_char(min(v.fecha) - (extract(isodow from min(v.fecha))::int - 1), 'DD/MM/YYYY')
             when 'zona' then coalesce(min(public.acopio_texto_zona(v.zona)), 'Sin comunidad o zona')
             when 'municipio' then coalesce(min(public.acopio_texto_zona(v.municipio)), 'Sin municipio')
             when 'productor' then min(v.productor) || ' (' || min(v.codigo_productor) || ')'
             else to_char(min(v.fecha), 'DD/MM/YYYY') end as etiqueta
      from v cross join total t
     group by v.clave, t.kg
  ), m as (
    select coalesce(k.calibre, '') as calibre, count(*) as microlotes, sum(k.kg) as kg
      from public.acopio_filas_microlotes(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) k
     where k.estado <> 'anulado'
     group by 1
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from b),
    'base_kg', case when p_calibre is null then 'neto' else 'microlotes' end,
    'totales', (select jsonb_build_object('boletas', count(*), 'anuladas', (select count(*) from b where b.anulada),
                                          'productores', count(distinct proveedor_id), 'sacos', coalesce(sum(sacos), 0),
                                          'bruto_kg', coalesce(sum(bruto_kg), 0), 'tara_kg', coalesce(sum(tara_kg), 0),
                                          'neto_kg', coalesce(sum(neto_kg), 0), 'kg', coalesce(sum(kg_base), 0)) from v),
    'grupos', (select coalesce(jsonb_agg(jsonb_build_object('clave', clave, 'etiqueta', etiqueta, 'boletas', boletas, 'productores', productores,
                                                            'sacos', sacos, 'kg', kg, 'pct', pct)
                                         order by case when p_agrupar in ('dia', 'semana') then clave end,
                                                  case when p_agrupar = 'productor' then -kg end,
                                                  clave = '', etiqueta), '[]') from g),
    'por_calibre', (select coalesce(jsonb_agg(jsonb_build_object('calibre', coalesce(nullif(calibre, ''), 'Sin calibre'), 'microlotes', microlotes,
                                                                 'kg', round(kg, 2),
                                                                 'pct', case when s.t > 0 then round(100 * kg / s.t, 2) else 0 end)
                                              order by calibre = '', calibre), '[]')
                      from m cross join (select coalesce(sum(kg), 0) as t from m) s))
$$;
revoke all on function public.acopio_resumen_recepcion(date, date, uuid, text, uuid, text) from public, anon, authenticated;

-- Calidad promedio: cada rubro ponderado por kg (Σ valor × kg ÷ Σ kg de las partes que tienen el rubro), por productor,
-- por zona y total. «analisis» = análisis distintos que valen (dos microlotes con el análisis de su boleta cuentan uno);
-- «kg» = kg de las partes (microlote o boleta) con análisis, cada parte una vez.
create or replace function public.acopio_resumen_calidad(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns jsonb language sql stable
set search_path = public as $$
  with c as materialized (
    select * from public.acopio_filas_calidad(p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
  ), x as (
    select c.*, k.g, coalesce(c.microlote_id::text, 'b:' || c.boleta_id::text) as parte,
           case k.g when 'productor' then c.proveedor_id::text when 'zona' then coalesce(public.acopio_zona_normal(c.zona), '') else '' end as clave
      from c cross join (values ('productor'), ('zona'), ('total')) k(g)
  ), partes as (
    select g, clave, count(distinct analisis_id) as analisis, sum(kg) as kg
      from (select distinct g, clave, parte, analisis_id, kg from x) p
     group by g, clave
  ), val as (
    select g, clave, jsonb_object_agg(rubro, prom) as valores
      from (select g, clave, rubro, round(sum(valor * kg) / nullif(sum(kg), 0), 2) as prom from x group by g, clave, rubro) r
     group by g, clave
  ), gr as (
    select x.g, x.clave,
           case x.g when 'productor' then min(x.productor) || ' (' || min(x.codigo_productor) || ')'
                    when 'zona' then coalesce(min(public.acopio_texto_zona(x.zona)), 'Sin comunidad o zona') else 'Total' end as etiqueta
      from x group by x.g, x.clave
  ), j as (
    select gr.g, gr.etiqueta, gr.clave = '' as sin_clave,
           jsonb_build_object('clave', gr.clave, 'etiqueta', gr.etiqueta, 'analisis', p.analisis, 'kg', round(p.kg, 2), 'valores', coalesce(val.valores, '{}')) as o
      from gr join partes p using (g, clave) left join val using (g, clave)
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from c),
    'rubros', (select coalesce(jsonb_agg(jsonb_build_object('rubro', rubro, 'nombre', nombre, 'unidad', unidad, 'orden', orden) order by orden, rubro), '[]')
                 from (select rubro, min(nombre) as nombre, min(unidad) as unidad, min(orden) as orden from c group by rubro) r),
    'por_productor', (select coalesce(jsonb_agg(o order by etiqueta), '[]') from j where g = 'productor'),
    'por_zona', (select coalesce(jsonb_agg(o order by sin_clave, etiqueta), '[]') from j where g = 'zona'),
    'total', coalesce((select o from j where g = 'total'), jsonb_build_object('clave', '', 'etiqueta', 'Total', 'analisis', 0, 'kg', 0, 'valores', '{}'::jsonb)))
$$;
revoke all on function public.acopio_resumen_calidad(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Microlotes: por estado (en el orden del trámite) y los retenidos (los primeros p_filas, más cuántos son).
create or replace function public.acopio_resumen_microlotes(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid,
                                                            p_filas integer)
returns jsonb language sql stable
set search_path = public as $$
  with m as materialized (
    select * from public.acopio_filas_microlotes(p_desde, p_hasta, p_proveedor, p_zona, p_calibre) with ordinality
  ), orden(estado, o) as (
    values ('pendiente_laboratorio', 1), ('retenido', 2), ('liberado', 3), ('rechazado', 4), ('anulado', 5)
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from m),
    'por_estado', (select coalesce(jsonb_agg(jsonb_build_object('estado', e.estado, 'microlotes', e.n, 'kg', round(e.kg, 2))
                                             order by coalesce(o.o, 99), e.estado), '[]')
                     from (select estado, count(*) as n, sum(kg) as kg from m group by estado) e left join orden o using (estado)),
    'retenidos', (select coalesce(jsonb_agg(to_jsonb(r) - 'ordinality' order by r.ordinality), '[]')
                    from (select * from m where m.estado = 'retenido' order by m.ordinality limit p_filas) r),
    'total_retenidos', (select count(*) from m where m.estado = 'retenido'))
$$;
revoke all on function public.acopio_resumen_microlotes(date, date, uuid, text, uuid, integer) from public, anon, authenticated;

-- Liquidaciones: por estado y moneda (suma de las líneas): liquidaciones, kg, importe bruto e importe.
create or replace function public.acopio_resumen_liquidaciones(p_desde date, p_hasta date, p_proveedor uuid, p_zona text, p_calibre uuid)
returns jsonb language sql stable
set search_path = public as $$
  with l as materialized (
    select * from public.acopio_filas_liquidaciones(p_desde, p_hasta, p_proveedor, p_zona, p_calibre)
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from l),
    'totales', (select coalesce(jsonb_agg(jsonb_build_object('estado', estado, 'moneda', moneda, 'liquidaciones', n, 'kg', round(kg, 2),
                                                             'bruto', round(bruto, 2), 'importe', round(importe, 2))
                                          order by array_position(array['borrador', 'en_revision', 'aprobada', 'anulada'], estado), moneda), '[]')
                  from (select estado, moneda, count(distinct liquidacion_id) as n, sum(kg) as kg, sum(importe_bruto) as bruto, sum(importe) as importe
                          from l group by estado, moneda) t))
$$;
revoke all on function public.acopio_resumen_liquidaciones(date, date, uuid, text, uuid) from public, anon, authenticated;

-- Saldos a pagar: por moneda (antigüedad por tramo, por pagar, a favor, neto, vencido y lo que vence esta semana) y por
-- productor y moneda.
create or replace function public.acopio_resumen_saldos(p_proveedor uuid, p_zona text)
returns jsonb language sql stable
set search_path = public as $$
  with s as materialized (
    select f.*, public.acopio_tramo_antiguedad(f.dias_antiguedad) as tramo,
           case when f.tipo = 'cuenta' then public.acopio_vencimiento(f.dias_vencida) end as venc
      from public.acopio_filas_saldos(p_proveedor, p_zona) f
  ), tramos(id, o) as (
    values ('0-15', 1), ('16-30', 2), ('31-60', 3), ('61-90', 4), ('90+', 5)
  ), mon as (
    select distinct moneda from s
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from s),
    'por_moneda', (select coalesce(jsonb_agg(jsonb_build_object(
        'moneda', mon.moneda,
        'tramos', (select jsonb_agg(q.j order by q.o)
                     from (select t.o, jsonb_build_object('id', t.id, 'cuentas', count(s.id), 'saldo_cts', coalesce(sum(s.saldo_cts), 0)) as j
                             from tramos t left join s on s.tramo = t.id and s.tipo = 'cuenta' and s.moneda = mon.moneda
                            group by t.id, t.o) q),
        'por_pagar_cts', (select coalesce(sum(saldo_cts), 0) from s where s.moneda = mon.moneda and s.tipo = 'cuenta'),
        'a_favor_cts', (select coalesce(sum(saldo_cts), 0) from s where s.moneda = mon.moneda and s.tipo = 'a_favor'),
        'neto_cts', (select coalesce(sum(case when s.tipo = 'cuenta' then saldo_cts else -saldo_cts end), 0) from s where s.moneda = mon.moneda),
        'vencido_cts', (select coalesce(sum(saldo_cts), 0) from s where s.moneda = mon.moneda and s.venc = 'vencida'),
        'vence_semana_cts', (select coalesce(sum(saldo_cts), 0) from s where s.moneda = mon.moneda and s.venc = 'vence_semana'),
        'vencidas', (select count(*) from s where s.moneda = mon.moneda and s.venc = 'vencida'),
        'vencen_semana', (select count(*) from s where s.moneda = mon.moneda and s.venc = 'vence_semana'))
      order by mon.moneda), '[]') from mon),
    'por_productor', (select coalesce(jsonb_agg(jsonb_build_object(
        'proveedor_id', p.proveedor_id, 'productor', p.productor, 'codigo', p.codigo, 'zona', p.zona, 'moneda', p.moneda, 'cuentas', p.cuentas,
        'por_pagar_cts', p.por_pagar, 'a_favor_cts', p.a_favor, 'neto_cts', p.por_pagar - p.a_favor, 'vencido_cts', p.vencido,
        'vence_semana_cts', p.vence_semana, 'mas_antigua', p.mas_antigua)
      order by p.vencido desc, p.por_pagar desc, p.productor, p.codigo, p.moneda), '[]')
      from (select proveedor_id, min(productor) as productor, min(codigo_productor) as codigo, min(zona) as zona, moneda,
                   count(*) filter (where tipo = 'cuenta') as cuentas,
                   coalesce(sum(saldo_cts) filter (where tipo = 'cuenta'), 0) as por_pagar,
                   coalesce(sum(saldo_cts) filter (where tipo = 'a_favor'), 0) as a_favor,
                   coalesce(sum(saldo_cts) filter (where venc = 'vencida'), 0) as vencido,
                   coalesce(sum(saldo_cts) filter (where venc = 'vence_semana'), 0) as vence_semana,
                   max(dias_antiguedad) filter (where tipo = 'cuenta') as mas_antigua
              from s group by proveedor_id, moneda) p))
$$;
revoke all on function public.acopio_resumen_saldos(uuid, text) from public, anon, authenticated;

-- Pagos: los vigentes por medio y moneda (los anulados no suman).
create or replace function public.acopio_resumen_pagos(p_desde date, p_hasta date, p_proveedor uuid, p_zona text)
returns jsonb language sql stable
set search_path = public as $$
  with p as materialized (
    select * from public.acopio_filas_pagos(p_desde, p_hasta, p_proveedor, p_zona)
  )
  select jsonb_build_object(
    'total_filas', (select count(*) from p),
    'por_medio', (select coalesce(jsonb_agg(jsonb_build_object('medio', medio, 'moneda', moneda, 'pagos', pagos, 'anticipos', anticipos,
                                                               'monto_cts', monto, 'aplicado_cts', aplicado, 'disponible_cts', disponible)
                                            order by coalesce(array_position(array['efectivo', 'transferencia', 'cheque', 'deposito'], medio), 99), medio, moneda), '[]')
                    from (select medio, moneda, count(*) filter (where tipo <> 'anticipo') as pagos, count(*) filter (where tipo = 'anticipo') as anticipos,
                                 sum(monto_cts) as monto, sum(aplicado_cts) as aplicado, sum(disponible_cts) as disponible
                            from p where not anulado group by medio, moneda) m))
$$;
revoke all on function public.acopio_resumen_pagos(date, date, uuid, text) from public, anon, authenticated;

-- El resumen del reporte pedido, con las primeras p_filas del detalle (de 0 a 1.000; por defecto 300). Mismo permiso,
-- módulo y rango de fechas que el reporte. p_agrupar (acopio por período): dia, semana, zona, municipio o productor.
create or replace function public.resumen_reporte_acopio(p_reporte text, p_desde date default null, p_hasta date default null,
                                                         p_proveedor uuid default null, p_zona text default null, p_calibre uuid default null,
                                                         p_agrupar text default 'dia', p_filas integer default 300)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_filas integer := least(greatest(coalesce(p_filas, 300), 0), 1000);
  v_cal uuid := case when p_reporte in ('pagos', 'saldos') then null else p_calibre end;
  v jsonb;
begin
  perform public.acopio_exigir_reporte(p_reporte, p_desde, p_hasta);
  v := case p_reporte
    when 'recepcion' then public.acopio_resumen_recepcion(p_desde, p_hasta, p_proveedor, p_zona, v_cal,
                            case when p_agrupar in ('dia', 'semana', 'zona', 'municipio', 'productor') then p_agrupar else 'dia' end)
    when 'calidad' then public.acopio_resumen_calidad(p_desde, p_hasta, p_proveedor, p_zona, v_cal)
    when 'microlotes' then public.acopio_resumen_microlotes(p_desde, p_hasta, p_proveedor, p_zona, v_cal, v_filas)
    when 'liquidaciones' then public.acopio_resumen_liquidaciones(p_desde, p_hasta, p_proveedor, p_zona, v_cal)
    when 'saldos' then public.acopio_resumen_saldos(p_proveedor, p_zona)
    when 'pagos' then public.acopio_resumen_pagos(p_desde, p_hasta, p_proveedor, p_zona) end;
  return v || jsonb_build_object('reporte', p_reporte,
    'filas', case when v_filas = 0 then '[]'::jsonb
                  else public.acopio_filas_json(p_reporte, p_desde, p_hasta, p_proveedor, p_zona, v_cal, v_filas) end);
end $$;
revoke all on function public.resumen_reporte_acopio(text, date, date, uuid, text, uuid, text, integer) from public, anon;
grant execute on function public.resumen_reporte_acopio(text, date, date, uuid, text, uuid, text, integer) to authenticated;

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
                from (select c.moneda, k.saldo as por_pagar, 0::bigint as a_favor,
                             (k.saldo > 0 and c.vence_el < v_hoy)::int as vencida,
                             (k.saldo > 0 and c.vence_el between v_hoy and v_hoy + 6)::int as vence
                        from public.cuentas_pagar_acopio c
                        cross join lateral (select public.acopio_saldo_cuenta(c.id) as saldo) k  -- una vez por cuenta
                       where c.estado = 'vigente'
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
