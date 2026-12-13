-- Reversión de 20271209000100_acopio_descuentos_porcentaje.sql (descuentos por porcentaje de los kilos y descuentos
-- pactados con un productor). Se detiene sin cambiar nada si hay descuentos pactados, historia de pactados o un
-- descuento general prendido como porcentaje (páselo antes a monto fijo por kg o apáguelo): son reglas de dinero con
-- su historia. Las liquidaciones ya calculadas no se tocan (guardan su cálculo); una en borrador o en revisión pide
-- recalcular. acopio_linea_liquidacion, acopio_reglas_actuales, acopio_bloquear_para_calcular y
-- guardar_descuento_acopio vuelven a ser las de 20271203000100.
begin;

lock table public.acopio_descuentos, public.acopio_descuentos_pactados, public.acopio_liquidacion_cambios in access exclusive mode;

do $revertir$
declare
  n integer;
  v_texto text;
begin
  select count(*) into n from public.acopio_descuentos_pactados;
  if n > 0 then
    raise exception 'Hay % descuento(s) pactado(s) con productores: la reversión se detiene para no perderlos.', n;
  end if;
  select count(*) into n from public.acopio_liquidacion_cambios where tipo = 'descuento_pactado';
  if n > 0 then
    raise exception 'Hay % cambio(s) de descuentos pactados en la historia: la reversión se detiene para no perderlos.', n;
  end if;
  select string_agg(nombre, ', ' order by orden) into v_texto from public.acopio_descuentos where activo and forma = 'pct_kg_por_punto';
  if v_texto is not null then
    raise exception 'Se aplican como porcentaje de los kilos: %. Páselos a monto fijo por kg o apáguelos antes de revertir.', v_texto;
  end if;
end
$revertir$;

drop function if exists public.cerrar_descuento_pactado_acopio(uuid, date, text);
drop function if exists public.guardar_descuento_pactado_acopio(jsonb);
drop function if exists public.acopio_descuento_pactado_usado_hasta(uuid);
drop function if exists public.acopio_descuento_pactado_vigente(uuid, text, date);
drop function if exists public.acopio_redondeo_linea_pct(numeric, numeric, numeric, numeric, numeric, text, numeric);

-- Las funciones de 20271203000100 tal como eran (acopio_linea_liquidacion antes de quitar la tabla: la usaba).
-- Las reglas de la liquidación como están ahora (se guardan con cada liquidación).
create or replace function public.acopio_reglas_actuales()
returns jsonb language sql stable
set search_path = public as $$
  select jsonb_build_object(
           'reclasificacion_metodo', c.reclasificacion_metodo, 'reclasificacion_tolerancia_pct', c.reclasificacion_tolerancia_pct,
           'conteo_rubro', c.conteo_rubro, 'pendiente_bloquea', c.pendiente_bloquea,
           'descuentos', (select coalesce(jsonb_agg(jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral,
                                   'monto_kg', d.monto_kg, 'moneda', d.moneda, 'activo', d.activo) order by d.orden), '[]')
                            from public.acopio_descuentos d),
           'calibres', (select coalesce(jsonb_agg(jsonb_build_object('clase_id', l.clase_id, 'codigo', k.codigo, 'limite_conteo', l.limite_conteo,
                                 'exento', l.exento) order by l.limite_conteo nulls last, k.codigo), '[]')
                          from public.acopio_calibres_liquidacion l join public.clases_producto k on k.id = l.clase_id))
    from public.acopio_configuracion c where c.id
$$;
revoke all on function public.acopio_reglas_actuales() from public, anon, authenticated;

-- Una línea de liquidación (un microlote), sin guardar nada. Devuelve el cálculo completo o {bloqueo: motivo} si el
-- microlote no se puede liquidar. Ver el encabezado (puntos 2 y 3) para las reglas.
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
      'importe_bruto', 0, 'importe', 0, 'notas', jsonb_build_array('Rechazado por gerencia: no se paga.'));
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

  -- Descuentos por calidad (sobre todos los kg del microlote).
  for d in select * from public.acopio_descuentos where activo order by orden loop
    v_val := (q -> 'valores' ->> d.rubro)::numeric;
    if v_val is null then
      return v_base || jsonb_build_object('bloqueo', format('%s: falta «%s» en su análisis de calidad (descuento por %s).', m.codigo, d.rubro, lower(d.nombre)));
    end if;
    v_aplica := v_val > d.umbral;
    if v_aplica then
      v_monto := m.kg * d.monto_kg;
      if d.moneda = p_moneda then v_dpropia := v_dpropia + v_monto; else v_dotra := v_dotra + v_monto; end if;
    end if;
    v_desc := v_desc || jsonb_build_object('regla', d.regla, 'nombre', d.nombre, 'rubro', d.rubro, 'valor', v_val, 'umbral', d.umbral,
      'monto_kg', d.monto_kg, 'moneda', d.moneda, 'aplica', v_aplica);
  end loop;

  v_bruto := public.acopio_redondeo_linea(v_propia, v_otra, p_moneda, p_tc);
  v_importe := public.acopio_redondeo_linea(v_propia - v_dpropia, v_otra - v_dotra, p_moneda, p_tc);
  if v_importe = 0 and v_bruto > 0 then v_notas := v_notas || 'Los descuentos superan el precio: la línea queda en 0.'::text; end if;
  return v_base || jsonb_build_object('reclasificacion', v_reclas, 'clase_liquidada_id', v_dest, 'clase_liquidada',
      case when v_reclas = 'reparto' then (select string_agg(e ->> 'codigo', ' + ' order by n) from jsonb_array_elements(v_tramos) with ordinality as t(e, n)) else v_dest_cod end,
    'calidad', q, 'regla_calibre', v_regla, 'tramos', v_tramos, 'descuentos', v_desc, 'precio_ids', to_jsonb(v_ids),
    'importe_bruto', v_bruto, 'importe', v_importe, 'notas', to_jsonb(v_notas));
end $$;
revoke all on function public.acopio_linea_liquidacion(uuid, text, numeric) from public, anon, authenticated;

create or replace function public.acopio_bloquear_para_calcular(p_id uuid)
returns void language plpgsql
set search_path = public as $$
begin
  lock table public.acopio_precios in share mode;
  lock table public.acopio_precios_pactados in share mode;
  lock table public.acopio_calibres_liquidacion in share mode;
  perform 1 from public.acopio_configuracion where id for share;
  perform 1 from public.acopio_descuentos order by regla for share;
  perform 1 from public.boletas_acopio
   where id in (select li.boleta_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
  perform 1 from public.microlotes_acopio
   where id in (select li.microlote_id from public.lineas_liquidacion_acopio li where li.liquidacion_id = p_id) order by id for share;
end $$;
revoke all on function public.acopio_bloquear_para_calcular(uuid) from public, anon, authenticated;

-- Un descuento por calidad. p_datos: {rubro?, umbral?, monto_kg?, moneda?, activo?, motivo}. Devuelve true si cambió.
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
  if d.activo and (d.rubro is null or d.umbral is null or d.monto_kg is null) then
    raise exception 'Para aplicar el descuento por % escriba el rubro, el umbral y el monto por kg.', lower(d.nombre);
  end if;
  if (d.rubro, d.umbral, d.monto_kg, d.moneda, d.activo) is not distinct from (antes.rubro, antes.umbral, antes.monto_kg, antes.moneda, antes.activo) then
    return false;
  end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (queda en la historia).'; end if;
  update public.acopio_descuentos
     set rubro = d.rubro, umbral = d.umbral, monto_kg = d.monto_kg, moneda = d.moneda, activo = d.activo,
         actualizado_en = now(), actualizado_por = auth.uid()
   where regla = d.regla;
  insert into public.acopio_liquidacion_cambios (tipo, referencia, antes, despues, motivo, usuario)
  values ('descuento', d.regla,
          jsonb_build_object('nombre', antes.nombre, 'rubro', antes.rubro, 'umbral', antes.umbral, 'monto_kg', antes.monto_kg, 'moneda', antes.moneda, 'activo', antes.activo),
          jsonb_build_object('nombre', d.nombre, 'rubro', d.rubro, 'umbral', d.umbral, 'monto_kg', d.monto_kg, 'moneda', d.moneda, 'activo', d.activo),
          v_motivo, auth.uid());
  return true;
end $$;
revoke all on function public.guardar_descuento_acopio(text, jsonb) from public, anon;
grant execute on function public.guardar_descuento_acopio(text, jsonb) to authenticated;

drop trigger if exists acopio_descuentos_pactados_sin_solape on public.acopio_descuentos_pactados;
drop table public.acopio_descuentos_pactados;
drop function if exists public.acopio_descuentos_pactados_sin_solape();

alter table public.acopio_liquidacion_cambios drop constraint acopio_liquidacion_cambios_tipo_check;
alter table public.acopio_liquidacion_cambios add constraint acopio_liquidacion_cambios_tipo_check
  check (tipo in ('reglas', 'descuento', 'calibre', 'precio', 'precio_pactado'));
alter table public.acopio_descuentos drop constraint acopio_descuentos_completo;
alter table public.acopio_descuentos drop column forma, drop column pct_por_punto;
alter table public.acopio_descuentos add constraint acopio_descuentos_completo
  check (not activo or (rubro is not null and umbral is not null and monto_kg is not null));
comment on table public.acopio_descuentos is
  'Descuentos por calidad de la liquidación: cuando el valor del rubro en el análisis vigente SUPERA el umbral, se descuenta monto_kg (en su moneda) por cada kg del microlote. Daño mayor viene prendido con 8 % y 0,10 USD/kg (Regla 2 del libro Excel); daño menor e impurezas críticas, apagados hasta que gerencia cargue sus valores.';

commit;
