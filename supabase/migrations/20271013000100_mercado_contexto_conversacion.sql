-- =============================================================================
-- Etapa 1 · PR 2: panel «Mercado» en la conversación de WhatsApp (encargo de Ronald, 12-dic-2026).
--   * mercado_contexto_conversacion(conversación): de solo lectura. Con el producto y el país del último análisis
--     de la IA arma el mercado del producto en frontera (30 días), nuestra lista y el mínimo autorizado (nunca
--     costos), y el bloque del comprador (9 semanas) si la conversación tiene RUC; si no, hasta 3 importadores
--     sugeridos por nombre.
--   * mercado_unir_importador(conversación, RUC): guarda el RUC en el prospecto de la conversación (lo crea si no
--     existe, con la razón social de la SUNAT). No toca wa_conversaciones ni las solicitudes de atención.
-- Requiere 20271012000100_mercado_exportadores.sql (mercado_series_exportador).
-- Reversión: supabase/revertir/20271013000100_mercado_contexto_conversacion.sql
-- =============================================================================
set search_path = public, extensions;

-- Palabras de un nombre de empresa para compararlo con otro (sin siglas ni palabras de relleno).
create or replace function public.mercado_nombre_palabras(p text)
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(distinct w), '{}')
    from unnest(regexp_split_to_array(upper(translate(coalesce(p, ''), 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN')), '[^A-Z0-9]+')) w
   where length(w) >= 3
     and w not in ('SAC', 'SRL', 'EIRL', 'SAA', 'LTDA', 'CIA', 'DEL', 'LOS', 'LAS', 'PARA', 'POR', 'CON', 'SOCIEDAD', 'ANONIMA',
                   'CERRADA', 'EMPRESA', 'INDIVIDUAL', 'RESPONSABILIDAD', 'LIMITADA', 'COMERCIAL', 'PERU', 'PERUANA', 'GRUPO')
$$;

-- Subpartida vigilada que corresponde al producto que detectó la IA: por el producto unido (producto_id),
-- por las palabras de la subpartida o, si no, porque el texto trae todas las palabras de su nombre.
create or replace function public.mercado_subpartida_de_texto(p_texto text)
returns text language sql stable security definer
set search_path = public as $$
  with t as (select public.mercado_norm(p_texto) as n, public.mercado_nombre_palabras(p_texto) as w)
  select s.subpartida
    from public.mercado_subpartidas s
    cross join t
    left join public.productos p on p.id = s.producto_id
   where s.activa and length(t.n) > 0
     and (
       (p.id is not null and (position(public.mercado_norm(p.nombre) in t.n) > 0
                              or public.mercado_nombre_palabras(p.nombre) <@ t.w))
       or (cardinality(s.palabras) > 0 and exists (select 1 from unnest(s.palabras) x where position(public.mercado_norm(x) in t.n) > 0))
       or (cardinality(public.mercado_nombre_palabras(s.nombre)) > 0 and public.mercado_nombre_palabras(s.nombre) <@ t.w)
     )
   -- El producto unido primero; entre nombres, el más específico («Aceite refinado de maní» antes que «Maní»).
   order by (p.id is not null and (position(public.mercado_norm(p.nombre) in t.n) > 0
                                   or public.mercado_nombre_palabras(p.nombre) <@ t.w)) desc,
            (public.mercado_nombre_palabras(s.nombre) <@ t.w) desc,
            cardinality(public.mercado_nombre_palabras(s.nombre)) desc, s.orden
   limit 1
$$;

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

  -- Bloque A: mercado del producto en frontera (Desaguadero), últimos 30 días.
  with s as (select * from public.mercado_series_exportador(v_sub, v_desde, v_hasta)),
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
  )
  select jsonb_build_object(
    'desde', v_desde, 'hasta', v_hasta, 'semana_leida', date_trunc('week', v_hasta)::date,
    'toneladas', round(coalesce((select sum(toneladas) from s), 0), 1),
    'importadores', (select count(distinct ruc) from s where ruc is not null),
    'toneladas_comparables', round(coalesce((select sum(toneladas) from s where fob_valido), 0), 1),
    'fob_promedio', round((select sum(fob_usd) / nullif(sum(toneladas), 0) from s where fob_valido), 2),
    'fob_minimo', round((select min(fob_t) from dec)),
    'fob_maximo', round((select max(fob_t) from dec)),
    'exportadores', coalesce((select jsonb_agg(jsonb_build_object('puesto', puesto, 'exportador', exportador, 'toneladas', round(t, 1),
                                'participacion', round(pct, 1), 'fob_t', round(fob_t, 2), 'propia', propia) order by puesto)
                                from rk where puesto <= 5), '[]'::jsonb),
    'reynales', (select jsonb_build_object('puesto', puesto, 'exportador', exportador, 'toneladas', round(t, 1),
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
    -- Bloque B: este comprador, 9 semanas.
    with s as (select * from public.mercado_series_exportador(v_sub, v_desde9, v_hasta) x where x.ruc = v_ruc),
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
  'Panel «Mercado» de una conversación de WhatsApp (Etapa 1): mercado en frontera 30 días, lista y mínimo, comprador 9 semanas o sugeridos. Solo lectura, sin costos.';

-- Unir la conversación con un importador de la SUNAT: el RUC queda en el prospecto de la conversación.
create or replace function public.mercado_unir_importador(p_conversacion uuid, p_ruc text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_ruc  text := public.mercado_ruc(p_ruc);
  v_conv public.wa_conversaciones;
  v_id   uuid;
  v_nom  text;
  v_cli  text;
begin
  if not (public.puede_ver_mercado() and public.wa_puede_atender()) then
    raise exception 'Solo administración, gerencia y comercial.' using errcode = '42501';
  end if;
  perform public.wa_exigir(p_conversacion);
  select * into v_conv from public.wa_conversaciones where id = p_conversacion;
  if not found then raise exception 'Conversación no encontrada.'; end if;
  if v_conv.cliente_id is not null then
    raise exception 'La conversación ya es de un cliente: anote el RUC en su ficha de cliente.';
  end if;
  if v_ruc is null or length(v_ruc) < 8 then raise exception 'Indique el RUC.'; end if;
  select (array_agg(importador order by fecha_numeracion desc))[1] into v_nom
    from public.mercado_importaciones where public.mercado_ruc(importador_ruc) = v_ruc;
  if v_nom is null then raise exception 'Este RUC no aparece en los datos de la SUNAT.'; end if;
  select razon_social into v_cli from public.clientes where public.mercado_ruc(nit_ruc) = v_ruc limit 1;
  if v_cli is not null then raise exception 'Este RUC ya es del cliente %.', v_cli; end if;

  select id into v_id from public.prospectos where conversacion_id = p_conversacion;
  if v_id is null then
    -- Igual que prospecto_guardar, pero sin tocar wa_conversaciones (lo pide el encargo: no cambia la atención).
    insert into public.prospectos (empresa, nit, pais, origen, comercial_id, conversacion_id, creado_por)
    values (left(initcap(lower(btrim(v_nom))), 120), v_ruc, 'Perú', 'whatsapp',
            case when public.es_comercial() then auth.uid() else v_conv.asignado_a end, p_conversacion, auth.uid())
    returning id into v_id;
    if v_conv.nombre_perfil is not null or v_conv.telefono is not null then
      insert into public.prospectos_contactos (prospecto_id, nombre, telefono, principal)
      values (v_id, left(coalesce(nullif(btrim(v_conv.nombre_perfil), ''), 'Contacto de WhatsApp'), 80), v_conv.telefono, true);
    end if;
    perform public.prospecto_anotar(v_id, 'Nuevo desde WhatsApp, unido al importador ' || v_nom || ' (RUC ' || v_ruc || ')');
  else
    perform public.prospecto_exigir(v_id);
    update public.prospectos set nit = v_ruc, empresa = coalesce(empresa, left(initcap(lower(btrim(v_nom))), 120)) where id = v_id;
    perform public.prospecto_anotar(v_id, 'Unido al importador ' || v_nom || ' (RUC ' || v_ruc || ')');
  end if;
  return v_id;
end $$;

revoke all on function public.mercado_nombre_palabras(text), public.mercado_subpartida_de_texto(text),
  public.mercado_contexto_conversacion(uuid), public.mercado_unir_importador(uuid, text) from public, anon;
grant execute on function public.mercado_nombre_palabras(text), public.mercado_subpartida_de_texto(text),
  public.mercado_contexto_conversacion(uuid), public.mercado_unir_importador(uuid, text) to authenticated, service_role;
