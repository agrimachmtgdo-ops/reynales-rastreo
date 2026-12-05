-- =============================================================================
-- Control de producción · Castigos de recepción con la tabla local de Santa Cruz
-- Diseño Subframe aprobado por Ronald el 2026-12-05 («Castigos - v4 tabla local
-- Santa Cruz», «Recepción - v6 entrada con 8 rubros», «Recepción - v6 salida con
-- grado»). Decisión de Ronald: SOLO la tabla local (Norma XVII fuera).
--
--  * Cada materia prima tiene su tabla de castigos por rubro (castigos_recepcion):
--    humedad, impurezas, dañado, inmaduro, partido, dañado por calor, otros
--    colores y enfermedades. Cada rubro: tolerancia, relación por punto (uno o
--    más tramos), máximo y si es obligatorio en la entrada.
--  * castigo = (valor − tolerancia) × relación. Con varios tramos se suma cada
--    tramo (inmaduro 3–5 a 0,5:1 y desde 5 a 1:1 → 6 % = 1,0 + 1,0 = 2,0).
--  * grado = 100 − suma de castigos; peso líquido = neto × grado / 100 (a kg
--    entero, como las boletas). descuento_kg = neto − peso líquido.
--    Cuadra al kilo con las boletas 1001553, 1000978 y 1001014.
--  * Un rubro sobre su máximo, insectos vivos u olor anormal: la salida solo
--    permite «Aceptar con condición» (quién autoriza + motivo) o «Rechazar».
--    Rechazar no crea lote ni inventario.
--  * Sin tabla de castigos se usa la tabla de rangos o la fórmula de siempre.
--  * La migración carga la tabla de Santa Cruz en las materias primas activas
--    (Soya en grano hilum blanco e industria), como versión nueva.
--
-- Al 2026-12-05 hay 0 recepciones: no se migran datos.
-- Reversión: supabase/revertir/20270515000100_castigos_santa_cruz.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Tabla de castigos por producto y rubro
-- ---------------------------------------------------------------------------
create table public.castigos_recepcion (
  producto_id uuid not null references public.productos (id) on delete cascade,
  rubro       text not null check (rubro in ('humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades')),
  tramos      jsonb not null check (jsonb_typeof(tramos) = 'array' and jsonb_array_length(tramos) between 1 and 5),
  maximo      numeric(4, 1) check (maximo is null or maximo between 0 and 100),
  obligatorio boolean not null default false,
  primary key (producto_id, rubro)
);
comment on table public.castigos_recepcion is
  'Castigos de recepción por rubro (tabla local de Santa Cruz): tramos [{desde, relacion}] — el primer «desde» es la tolerancia —, máximo (sobre él: aceptar con condición o rechazar) y obligatorio.';
alter table public.castigos_recepcion enable row level security;
create policy castigos_recepcion_leer on public.castigos_recepcion for select to authenticated using (public.es_personal());
revoke all on public.castigos_recepcion from anon;
revoke insert, update, delete on public.castigos_recepcion from authenticated;

-- ---------------------------------------------------------------------------
-- Recepción: 8 rubros, olor, insectos, grado y decisión
-- ---------------------------------------------------------------------------
alter table public.recepciones_planta
  add column inmaduro_pct numeric(4, 1) check (inmaduro_pct is null or inmaduro_pct between 0 and 100),
  add column partido_pct numeric(4, 1) check (partido_pct is null or partido_pct between 0 and 100),
  add column calor_pct numeric(4, 1) check (calor_pct is null or calor_pct between 0 and 100),
  add column otros_colores_pct numeric(4, 1) check (otros_colores_pct is null or otros_colores_pct between 0 and 100),
  add column enfermedades_pct numeric(4, 1) check (enfermedades_pct is null or enfermedades_pct between 0 and 100),
  add column olor text check (olor is null or olor in ('normal', 'moho', 'otro')),
  add column insectos_vivos boolean,
  add column grado numeric(5, 2) check (grado is null or grado between 0 and 100),
  add column castigos jsonb,
  add column problemas jsonb not null default '[]',
  add column decision text check (decision is null or decision in ('aceptada', 'condicion', 'rechazada')),
  add column decision_autoriza uuid references public.usuarios (id) on delete set null,
  add column decision_motivo text check (decision_motivo is null or length(btrim(decision_motivo)) between 5 and 500);
comment on column public.recepciones_planta.grado is 'Grado = 100 − suma de castigos (tabla de castigos del producto). Null = sin tabla de castigos.';
comment on column public.recepciones_planta.castigos is 'Castigo por rubro aplicado al cerrar: {"humedad": 2.2, ...}.';
comment on column public.recepciones_planta.problemas is 'Lo que impidió «Aceptar» sin condición: rubros sobre su máximo, insectos vivos, olor.';
comment on column public.recepciones_planta.decision is 'aceptada, condicion (aceptada con condición: autoriza + motivo) o rechazada (sin lote).';

alter table public.recepciones_planta drop constraint if exists recepciones_planta_estado_check;
alter table public.recepciones_planta add constraint recepciones_planta_estado_check
  check (estado in ('en_planta', 'cerrada', 'rechazada'));
alter table public.recepciones_planta add constraint recepciones_planta_decision_datos
  check (decision is null or decision = 'aceptada' or (decision_autoriza is not null and decision_motivo is not null));
alter table public.recepciones_planta add constraint recepciones_planta_rechazada_datos
  check ((estado = 'rechazada') = (decision is not distinct from 'rechazada'));

-- ---------------------------------------------------------------------------
-- Castigo de un rubro: suma de cada tramo sobre su «desde», hasta el siguiente.
-- ---------------------------------------------------------------------------
create or replace function public.castigo_rubro(p_tramos jsonb, p_valor numeric)
returns numeric language sql immutable
set search_path = public as $$
  select round(coalesce(sum(greatest(least(coalesce(p_valor, 0), coalesce(t.hasta, coalesce(p_valor, 0))) - t.desde, 0) * t.relacion), 0), 2)
    from (select (e ->> 'desde')::numeric as desde, (e ->> 'relacion')::numeric as relacion,
                 lead((e ->> 'desde')::numeric) over (order by (e ->> 'desde')::numeric) as hasta
            from jsonb_array_elements(coalesce(p_tramos, '[]')) e) t
$$;
revoke execute on function public.castigo_rubro(jsonb, numeric) from public, anon;
grant execute on function public.castigo_rubro(jsonb, numeric) to authenticated;

-- Valores medidos de una recepción como jsonb {rubro: valor}.
create or replace function public.valores_recepcion(r public.recepciones_planta)
returns jsonb language sql immutable
set search_path = public as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'humedad', r.humedad_pct, 'impurezas', r.impurezas_pct, 'danado', r.danado_pct, 'inmaduro', r.inmaduro_pct,
    'partido', r.partido_pct, 'calor', r.calor_pct, 'otros_colores', r.otros_colores_pct, 'enfermedades', r.enfermedades_pct))
$$;
revoke execute on function public.valores_recepcion(public.recepciones_planta) from public, anon, authenticated;

-- Grado de una muestra según la tabla de castigos del producto.
-- Devuelve {grado, castigos: {rubro: castigo}, sobre_maximo: [rubro]} o null si el producto no tiene tabla.
create or replace function public.grado_recepcion(p_producto uuid, p_valores jsonb)
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when count(*) = 0 then null else jsonb_build_object(
    'grado', 100 - sum(public.castigo_rubro(c.tramos, (p_valores ->> c.rubro)::numeric)),
    'castigos', jsonb_object_agg(c.rubro, public.castigo_rubro(c.tramos, (p_valores ->> c.rubro)::numeric)),
    'sobre_maximo', coalesce(jsonb_agg(c.rubro order by c.rubro) filter (where c.maximo is not null and (p_valores ->> c.rubro)::numeric > c.maximo), '[]'))
  end
    from public.castigos_recepcion c where c.producto_id = p_producto
$$;
revoke execute on function public.grado_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.grado_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Foto de la tabla (versiones): ahora incluye los castigos.
-- ---------------------------------------------------------------------------
create or replace function public.foto_descuentos(p_producto uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'humedad_tope', p.recepcion_humedad_tope,
    'impurezas_tope', p.recepcion_impurezas_tope,
    'humedad', coalesce((select jsonb_agg(jsonb_build_object('desde', d.desde, 'pct', d.descuento_pct) order by d.desde)
                           from public.descuentos_recepcion d where d.producto_id = p.id and d.factor = 'humedad'), '[]'),
    'impurezas', coalesce((select jsonb_agg(jsonb_build_object('desde', d.desde, 'pct', d.descuento_pct) order by d.desde)
                             from public.descuentos_recepcion d where d.producto_id = p.id and d.factor = 'impurezas'), '[]'),
    'castigos', coalesce((select jsonb_agg(jsonb_build_object('rubro', c.rubro, 'tramos', c.tramos, 'maximo', c.maximo, 'obligatorio', c.obligatorio)
                                           order by array_position(array['humedad', 'impurezas', 'danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'], c.rubro))
                            from public.castigos_recepcion c where c.producto_id = p.id), '[]'),
    'lineas', coalesce((select jsonb_agg(l.linea_id order by l.linea_id) from public.lineas_materia_prima l where l.producto_id = p.id), '[]'))
  from public.productos p where p.id = p_producto
$$;
revoke execute on function public.foto_descuentos(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Guardar tabla: rangos (aditivos) o castigos por rubro (materia prima).
-- p_datos: {humedad_tope?, impurezas_tope?, humedad: [{desde, pct}], impurezas: [{desde, pct}],
--           castigos?: [{rubro, tramos: [{desde, relacion}], maximo?, obligatorio?}], lineas: [uuid]}
-- Con castigos, los rangos y topes del producto se vacían (un solo método).
-- ---------------------------------------------------------------------------
create or replace function public.guardar_descuentos_recepcion(p_producto uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p record;
  f text;
  r jsonb;
  t jsonb;
  v_desde numeric;
  v_pct numeric;
  v_rel numeric;
  v_ant numeric;
  v_max numeric;
  v_rubro text;
  v_rubros text[] := '{}';
  v_nombre text;
  v_castigos jsonb := coalesce(p_datos -> 'castigos', '[]');
  v_ht numeric := nullif(p_datos ->> 'humedad_tope', '')::numeric;
  v_it numeric := nullif(p_datos ->> 'impurezas_tope', '')::numeric;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto for update;
  if not found or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Ese producto no es materia prima ni aditivo.';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  if jsonb_typeof(v_castigos) <> 'array' then
    raise exception 'Castigos no válidos.';
  end if;
  if jsonb_array_length(v_castigos) > 0 and p.tipo_material <> 'materia_prima' then
    raise exception 'La tabla de castigos por rubro es para la soya (materia prima).';
  end if;

  delete from public.descuentos_recepcion where producto_id = p_producto;
  delete from public.castigos_recepcion where producto_id = p_producto;

  if jsonb_array_length(v_castigos) > 0 then
    -- Castigos por rubro (tabla local de Santa Cruz).
    for r in select value from jsonb_array_elements(v_castigos) loop
      v_rubro := r ->> 'rubro';
      v_nombre := case v_rubro when 'humedad' then 'humedad' when 'impurezas' then 'impurezas' when 'danado' then 'dañado'
                    when 'inmaduro' then 'inmaduro' when 'partido' then 'partido' when 'calor' then 'dañado por calor'
                    when 'otros_colores' then 'otros colores' when 'enfermedades' then 'enfermedades' end;
      if v_nombre is null then raise exception 'Rubro no válido: %.', coalesce(v_rubro, '—'); end if;
      if v_rubro = any (v_rubros) then raise exception 'El rubro % está repetido.', v_nombre; end if;
      v_rubros := v_rubros || v_rubro;
      if jsonb_typeof(r -> 'tramos') is distinct from 'array' or jsonb_array_length(r -> 'tramos') not between 1 and 5 then
        raise exception 'El rubro % necesita de 1 a 5 tramos.', v_nombre;
      end if;
      v_ant := null;
      for t in select value from jsonb_array_elements(r -> 'tramos') loop
        v_desde := nullif(t ->> 'desde', '')::numeric;
        v_rel := nullif(t ->> 'relacion', '')::numeric;
        if v_desde is null or v_rel is null then
          raise exception 'Cada tramo de % necesita «desde» y «relación».', v_nombre;
        end if;
        if v_desde < 0 or v_desde > 100 then raise exception 'La tolerancia o tramo de % va de 0 a 100 %%.', v_nombre; end if;
        if v_rel < 0 or v_rel > 10 then raise exception 'La relación de % va de 0 a 10 por punto.', v_nombre; end if;
        if v_ant is not null and v_desde <= v_ant then
          raise exception 'Los tramos de % deben ir de menor a mayor.', v_nombre;
        end if;
        v_ant := v_desde;
      end loop;
      v_max := nullif(r ->> 'maximo', '')::numeric;
      if v_max is not null and (v_max > 100 or v_max <= ((r -> 'tramos' -> 0) ->> 'desde')::numeric) then
        raise exception 'El máximo de % debe ser mayor que su tolerancia y hasta 100 %%.', v_nombre;
      end if;
      insert into public.castigos_recepcion (producto_id, rubro, tramos, maximo, obligatorio)
      values (p_producto, v_rubro,
              (select jsonb_agg(jsonb_build_object('desde', round((x ->> 'desde')::numeric, 1), 'relacion', round((x ->> 'relacion')::numeric, 3))
                                order by (x ->> 'desde')::numeric)
                 from jsonb_array_elements(r -> 'tramos') x),
              round(v_max, 1), coalesce((r ->> 'obligatorio')::boolean, false));
    end loop;
    if not (array['humedad', 'impurezas'] <@ v_rubros) then
      raise exception 'La tabla de castigos debe tener humedad e impurezas.';
    end if;
    v_ht := null;
    v_it := null;
  else
    -- Rangos «desde → %» por humedad e impurezas (como antes).
    if v_ht is not null and (v_ht < 5 or v_ht > 30) then
      raise exception 'El tope de humedad debe estar entre 5 y 30 %%.';
    end if;
    if v_it is not null and (v_it < 0 or v_it > 20) then
      raise exception 'El tope de impurezas debe estar entre 0 y 20 %%.';
    end if;
    foreach f in array array['humedad', 'impurezas'] loop
      if jsonb_typeof(coalesce(p_datos -> f, '[]')) <> 'array' then
        raise exception 'Rangos de % no válidos.', f;
      end if;
      if jsonb_array_length(coalesce(p_datos -> f, '[]')) > 20 then
        raise exception 'Máximo 20 rangos de %.', f;
      end if;
      v_ant := null;
      for r in select value from jsonb_array_elements(coalesce(p_datos -> f, '[]')) loop
        v_desde := nullif(r ->> 'desde', '')::numeric;
        v_pct := nullif(r ->> 'pct', '')::numeric;
        if v_desde is null or v_pct is null then
          raise exception 'Cada rango de % necesita «desde» y «descuento».', f;
        end if;
        if v_desde < 0 or v_desde > (case f when 'humedad' then 30 else 20 end) then
          raise exception 'El «desde» de % debe estar entre 0 y % %%.', f, case f when 'humedad' then 30 else 20 end;
        end if;
        if v_pct < 0 or v_pct > 100 then
          raise exception 'El descuento debe estar entre 0 y 100 %%.';
        end if;
        if v_ant is not null and v_desde <= v_ant then
          raise exception 'Los rangos de % deben ir de menor a mayor y sin repetirse.', f;
        end if;
        v_ant := v_desde;
        insert into public.descuentos_recepcion (producto_id, factor, desde, descuento_pct)
        values (p_producto, f, round(v_desde, 1), round(v_pct, 2));
      end loop;
    end loop;
  end if;

  update public.productos set recepcion_humedad_tope = v_ht, recepcion_impurezas_tope = v_it where id = p_producto;

  delete from public.lineas_materia_prima where producto_id = p_producto;
  insert into public.lineas_materia_prima (linea_id, producto_id)
  select distinct l.id, p_producto
    from jsonb_array_elements_text(coalesce(p_datos -> 'lineas', '[]')) x
    join public.lineas_planta l on l.id = x::uuid;

  -- Nueva versión (el producto está bloqueado: no hay dos con el mismo número).
  insert into public.descuentos_recepcion_versiones (producto_id, version, datos)
  values (p_producto,
          coalesce((select max(version) from public.descuentos_recepcion_versiones where producto_id = p_producto), 0) + 1,
          public.foto_descuentos(p_producto));
end $$;
revoke execute on function public.guardar_descuentos_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.guardar_descuentos_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 1ª pesada: entrada del camión con los 8 rubros, olor e insectos vivos.
-- p_datos: {uid?, tipo, proveedor_id, producto_id, guia, placa, chofer?, ticket, bruto_kg,
--           humedad_pct, impurezas_pct (soya), danado_pct?, inmaduro_pct?, partido_pct?, calor_pct?,
--           otros_colores_pct?, enfermedades_pct?, olor?, insectos_vivos?, silo_id, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_entrada_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_uid uuid := nullif(p_datos ->> 'uid', '')::uuid;
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_proveedor uuid := nullif(p_datos ->> 'proveedor_id', '')::uuid;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_silo uuid := nullif(p_datos ->> 'silo_id', '')::uuid;
  v_placa text := upper(btrim(coalesce(p_datos ->> 'placa', '')));
  v_guia text := nullif(btrim(p_datos ->> 'guia'), '');
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_bruto numeric := round((p_datos ->> 'bruto_kg')::numeric, 1);
  v_humedad numeric := round((p_datos ->> 'humedad_pct')::numeric, 1);
  v_impurezas numeric := round(nullif(p_datos ->> 'impurezas_pct', '')::numeric, 1);
  v_olor text := coalesce(nullif(p_datos ->> 'olor', ''), case when coalesce(nullif(p_datos ->> 'tipo', ''), 'soya') = 'soya' then 'normal' end);
  v_insectos boolean := coalesce(nullif(p_datos ->> 'insectos_vivos', '')::boolean,
                                 case when coalesce(nullif(p_datos ->> 'tipo', ''), 'soya') = 'soya' then false end);
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_bruto_min numeric := case v_tipo when 'soya' then 1000 else 100 end;
  v_hum_min numeric := case v_tipo when 'soya' then 5 else 2 end;
  v_extra text;
  v_valor numeric;
  v_motivo text;
  v_previa uuid;
  c record;
  p public.productos;
  s public.silos;
  v_id uuid;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if v_uid is not null then
    perform pg_advisory_xact_lock(hashtext('recepcion:' || v_uid::text));
    select id into v_previa from public.recepciones_planta where uid = v_uid;
    if v_previa is not null then return v_previa; end if;
  end if;
  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if p.id is null or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija el tipo de soya.' else 'Elija el tipo de aditivo.' end;
  end if;
  if length(v_placa) < 3 or length(v_placa) > 15 then
    raise exception 'Escriba la placa del camión.';
  end if;
  if v_guia is null or length(v_guia) > 30 then
    raise exception 'Escriba el número de guía (hasta 30 caracteres).';
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  perform pg_advisory_xact_lock(hashtext('placa_en_planta:' || v_placa));
  if exists (select 1 from public.recepciones_planta where placa = v_placa and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El camión % ya está en planta esperando la tara. Registre su salida antes de otra entrada.', v_placa;
  end if;
  select * into s from public.silos where id = v_silo for update;
  if s.id is null or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, v_tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;
  if v_tipo = 'aditivo' and s.tipo <> 'almacen'
     and exists (select 1 from public.recepciones_planta where silo_id = s.id and estado = 'en_planta' and anulada_en is null) then
    raise exception 'El silo % ya espera la descarga de otro camión: un aditivo en cuarentena va a un silo vacío o a un almacén de sacos.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < v_bruto_min or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre % y 60.000 kg.', case v_tipo when 'soya' then '1.000' else '100' end;
  end if;
  if v_humedad is null or v_humedad < v_hum_min or v_humedad > 30 then
    raise exception 'La humedad debe estar entre % y 30 %%.', v_hum_min;
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;
  foreach v_extra in array array['danado', 'inmaduro', 'partido', 'calor', 'otros_colores', 'enfermedades'] loop
    v_valor := nullif(p_datos ->> (v_extra || '_pct'), '')::numeric;
    if v_valor is not null and (v_valor < 0 or v_valor > 100) then
      raise exception 'El % va de 0 a 100 %%.', replace(replace(v_extra, '_', ' '), 'danado', 'grano dañado');
    end if;
  end loop;
  -- Rubros obligatorios de la tabla de castigos del producto.
  for c in select rubro from public.castigos_recepcion where producto_id = v_producto and obligatorio
                                                          and rubro not in ('humedad', 'impurezas') loop
    if nullif(p_datos ->> (c.rubro || '_pct'), '') is null then
      raise exception 'Escriba el % de la muestra: es obligatorio para este tipo de soya.',
        case c.rubro when 'danado' then 'grano dañado' when 'calor' then 'dañado por calor' else replace(c.rubro, '_', ' ') end;
    end if;
  end loop;
  if v_olor is not null and v_olor not in ('normal', 'moho', 'otro') then
    raise exception 'Olor no válido.';
  end if;

  insert into public.recepciones_planta (uid, tipo, estado, fecha, entrada_en, proveedor_id, producto_id, guia, placa, chofer,
         ticket_entrada, bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, inmaduro_pct, partido_pct, calor_pct,
         otros_colores_pct, enfermedades_pct, olor, insectos_vivos, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_uid, v_tipo, 'en_planta', now(), now(), v_proveedor, v_producto, v_guia, v_placa, nullif(btrim(p_datos ->> 'chofer'), ''),
          v_ticket, v_bruto, null, v_humedad, v_impurezas,
          round(nullif(p_datos ->> 'danado_pct', '')::numeric, 1), round(nullif(p_datos ->> 'inmaduro_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'partido_pct', '')::numeric, 1), round(nullif(p_datos ->> 'calor_pct', '')::numeric, 1),
          round(nullif(p_datos ->> 'otros_colores_pct', '')::numeric, 1), round(nullif(p_datos ->> 'enfermedades_pct', '')::numeric, 1),
          v_olor, v_insectos, v_hb, v_ib,
          0, v_silo, null, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;
revoke execute on function public.registrar_entrada_recepcion(jsonb) from public, anon;
grant execute on function public.registrar_entrada_recepcion(jsonb) to authenticated;

-- Lo que impide «Aceptar» sin condición: rubros sobre su máximo, insectos vivos, olor anormal.
create or replace function public.problemas_recepcion(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  g jsonb;
  v_out jsonb := '[]';
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id;
  if r.id is null or r.tipo <> 'soya' then return v_out; end if;
  g := public.grado_recepcion(r.producto_id, public.valores_recepcion(r));
  if g is not null then
    v_out := v_out || (select coalesce(jsonb_agg(jsonb_build_object('tipo', 'maximo', 'rubro', x)), '[]')
                         from jsonb_array_elements_text(g -> 'sobre_maximo') x);
  end if;
  if r.insectos_vivos then v_out := v_out || jsonb_build_object('tipo', 'insectos'); end if;
  if coalesce(r.olor, 'normal') <> 'normal' then v_out := v_out || jsonb_build_object('tipo', 'olor', 'olor', r.olor); end if;
  return v_out;
end $$;
revoke execute on function public.problemas_recepcion(uuid) from public, anon;
grant execute on function public.problemas_recepcion(uuid) to authenticated;

-- Quién puede autorizar «Aceptar con condición» o «Rechazar».
create or replace function public.autoriza_recepcion(p_usuario uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.usuarios u where u.id = p_usuario and u.activo
                    and u.perfiles && array['administrador', 'gerencia', 'produccion'])
$$;
revoke execute on function public.autoriza_recepcion(uuid) from public, anon, authenticated;

-- Lista para la pantalla de salida (quien registra recepciones no lee la tabla de usuarios).
create or replace function public.autorizan_recepcion()
returns table (id uuid, nombre text, perfil text) language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
    select u.id, u.nombre::text,
           case when 'produccion' = any (u.perfiles) then 'Producción' when 'gerencia' = any (u.perfiles) then 'Gerencia' else 'Administración' end
      from public.usuarios u
     where u.activo and u.perfiles && array['administrador', 'gerencia', 'produccion']
     order by u.nombre;
end $$;
revoke execute on function public.autorizan_recepcion() from public, anon;
grant execute on function public.autorizan_recepcion() to authenticated;

-- ---------------------------------------------------------------------------
-- 2ª pesada: salida y decisión. Con tabla de castigos: grado y peso líquido.
-- p_datos: {tara_kg, ticket, confirmar_alertas?, decision? (aceptar | condicion | rechazar),
--           autoriza?, motivo?}
-- Rechazar: la tara y el ticket son opcionales; no crea lote ni inventario.
-- ---------------------------------------------------------------------------
create or replace function public.registrar_salida_recepcion(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  r public.recepciones_planta;
  p public.productos;
  s public.silos;
  v_tara numeric := round(nullif(p_datos ->> 'tara_kg', '')::numeric, 1);
  v_ticket text := nullif(btrim(p_datos ->> 'ticket'), '');
  v_confirmar boolean := coalesce((p_datos ->> 'confirmar_alertas')::boolean, false);
  v_decision text := coalesce(nullif(p_datos ->> 'decision', ''), 'aceptar');
  v_autoriza uuid := nullif(p_datos ->> 'autoriza', '')::uuid;
  v_motivo_dec text := nullif(btrim(p_datos ->> 'motivo'), '');
  v_dia date := (now() at time zone 'America/La_Paz')::date;
  v_problemas jsonb;
  v_grado jsonb;
  v_alertas jsonb;
  v_motivo text;
  v_codigo text;
  v_version uuid;
  v_lote uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
  v_desc numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if r.id is null then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción está anulada.'; end if;
  -- Envío repetido: ya está cerrada o rechazada, se devuelve tal cual.
  if r.estado in ('cerrada', 'rechazada') then return r.id; end if;
  if v_decision not in ('aceptar', 'condicion', 'rechazar') then
    raise exception 'Decisión no válida.';
  end if;
  if r.tipo = 'aditivo' and v_decision <> 'aceptar' then
    raise exception 'Un aditivo se rechaza desde su lote en cuarentena, después de analizarlo.';
  end if;
  v_problemas := public.problemas_recepcion(r.id);
  if v_decision = 'aceptar' and jsonb_array_length(v_problemas) > 0 then
    raise exception 'No se puede aceptar sin condición: %. Elija «Aceptar con condición» o «Rechazar».',
      (select string_agg(case x ->> 'tipo'
                           when 'maximo' then (case x ->> 'rubro' when 'danado' then 'dañado' when 'calor' then 'dañado por calor'
                                                 else replace(x ->> 'rubro', '_', ' ') end) || ' sobre su máximo'
                           when 'insectos' then 'insectos vivos'
                           else 'olor ' || (x ->> 'olor') end, ', ')
         from jsonb_array_elements(v_problemas) x);
  end if;
  if v_decision <> 'aceptar' then
    if v_autoriza is null or not public.autoriza_recepcion(v_autoriza) then
      raise exception 'Elija quién autoriza (administrador, gerencia o producción).';
    end if;
    if v_motivo_dec is null or length(v_motivo_dec) < 5 or length(v_motivo_dec) > 500 then
      raise exception 'Escriba el motivo o el acuerdo con el proveedor (5 a 500 caracteres).';
    end if;
  end if;

  if v_decision = 'rechazar' then
    if v_tara is not null and (v_tara <= 0 or v_tara > r.bruto_kg) then
      raise exception 'La tara debe ser mayor que cero y no pasar el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
    end if;
    if v_ticket is not null and length(v_ticket) > 30 then
      raise exception 'El ticket va hasta 30 caracteres.';
    end if;
    update public.recepciones_planta
       set estado = 'rechazada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
           decision = 'rechazada', decision_autoriza = v_autoriza, decision_motivo = v_motivo_dec, problemas = v_problemas,
           descuento_kg = 0
     where id = r.id;
    return r.id;
  end if;

  if v_tara is null or v_tara <= 0 or v_tara >= r.bruto_kg then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto (% kg).', replace(to_char(r.bruto_kg, 'FM999G999G990'), ',', '.');
  end if;
  if v_ticket is null or length(v_ticket) > 30 then
    raise exception 'Escriba el número de ticket de la balanza (hasta 30 caracteres).';
  end if;
  select * into p from public.productos where id = r.producto_id;
  select * into s from public.silos where id = r.silo_id for update;
  if s.id is null or not s.activo then
    raise exception 'El silo de la entrada ya no está activo. Anule la entrada y regístrela con otro silo.';
  end if;
  v_motivo := public.silo_rechaza_producto(s, p, r.tipo = 'aditivo');
  if v_motivo is not null then raise exception '%', v_motivo; end if;

  v_alertas := public.alertas_salida_recepcion(r.id, v_tara);
  if jsonb_array_length(v_alertas) > 0 and not v_confirmar then
    raise exception 'Revise y confirme las alertas antes de cerrar: %',
      (select string_agg(a ->> 'texto', ' ') from jsonb_array_elements(v_alertas) a);
  end if;

  v_neto := r.bruto_kg - v_tara;
  v_grado := case when r.tipo = 'soya' then public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) end;
  if v_grado is not null then
    -- Tabla local: peso líquido = neto × grado / 100 a kg entero; el castigo es la diferencia.
    v_dh := (v_grado -> 'castigos' ->> 'humedad')::numeric;
    v_di := (v_grado -> 'castigos' ->> 'impurezas')::numeric;
    v_desc := v_neto - round(v_neto * greatest((v_grado ->> 'grado')::numeric, 0) / 100);
  else
    v_dh := public.descuento_tabla(r.producto_id, 'humedad', r.humedad_pct);
    v_di := public.descuento_tabla(r.producto_id, 'impurezas', r.impurezas_pct);
    v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                   when r.tipo = 'soya' and r.humedad_pct > r.humedad_base then v_neto * (r.humedad_pct - r.humedad_base) / (100 - r.humedad_base)
                   else 0 end;
    v_kg_i := case when v_di is not null then v_neto * v_di / 100
                   when r.tipo = 'soya' and r.impurezas_pct > r.impurezas_base then v_neto * (r.impurezas_pct - r.impurezas_base) / 100
                   else 0 end;
    v_desc := round(v_kg_h + v_kg_i, 1);
  end if;
  select id into v_version from public.descuentos_recepcion_versiones
   where producto_id = r.producto_id order by version desc limit 1;

  perform pg_advisory_xact_lock(hashtext('lote_recepcion:' || v_dia::text));
  v_codigo := public.sugerir_codigo_recepcion(r.producto_id, v_dia);
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (r.producto_id, v_codigo, v_dia, 'granel', case r.tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case r.tipo when 'soya' then 'materia_prima' else 'aditivo' end, r.silo_id, r.observaciones)
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  update public.recepciones_planta
     set estado = 'cerrada', tara_kg = v_tara, ticket_salida = v_ticket, salida_en = now(), salida_por = auth.uid(),
         alertas_salida = v_alertas, lote_id = v_lote,
         descuento_kg = least(greatest(v_desc, 0), v_neto), descuento_humedad_pct = v_dh, descuento_impurezas_pct = v_di,
         descuentos_version_id = v_version,
         grado = case when v_grado is not null then greatest((v_grado ->> 'grado')::numeric, 0) end,
         castigos = v_grado -> 'castigos', problemas = v_problemas,
         decision = case when r.tipo = 'soya' then case v_decision when 'condicion' then 'condicion' else 'aceptada' end end,
         decision_autoriza = case when v_decision = 'condicion' then v_autoriza end,
         decision_motivo = case when v_decision = 'condicion' then v_motivo_dec end
   where id = r.id;
  return r.id;
end $$;
revoke execute on function public.registrar_salida_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.registrar_salida_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Anular: un camión rechazado no tiene lote y no se anula.
-- ---------------------------------------------------------------------------
create or replace function public.anular_recepcion(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  r record;
  l record;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia anulan recepciones.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba el motivo de la anulación.';
  end if;
  select * into r from public.recepciones_planta where id = p_id for update;
  if not found then raise exception 'La recepción ya no existe.'; end if;
  if r.anulada_en is not null then raise exception 'La recepción ya está anulada.'; end if;
  if r.estado = 'rechazada' then
    raise exception 'El camión fue rechazado: no tiene lote ni inventario y no hace falta anular.';
  end if;
  if r.estado = 'en_planta' then
    update public.recepciones_planta
       set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
     where id = p_id;
    return;
  end if;
  select * into l from public.lotes_producidos where id = r.lote_id for update;
  if l.estado = 'rechazado' then
    raise exception 'El aditivo % ya está rechazado: su saldo quedó en 0 y no hace falta anular.', l.codigo;
  end if;
  if l.saldo_kg <> r.neto_kg
     or exists (select 1 from public.movimientos_lote where lote_id = r.lote_id and tipo <> 'recepcion') then
    raise exception 'El lote % ya tuvo movimientos (consumo o ajuste): corríjalo con un ajuste en lugar de anular.', l.codigo;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
  values (r.lote_id, 'anulacion', -r.neto_kg, 'Recepción anulada: ' || btrim(p_motivo));
  update public.recepciones_planta
     set anulada_en = now(), anulada_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- Carga inicial: tabla local de Santa Cruz en las materias primas activas.
-- ---------------------------------------------------------------------------
insert into public.castigos_recepcion (producto_id, rubro, tramos, maximo, obligatorio)
select p.id, t.rubro, t.tramos, t.maximo, t.obligatorio
  from public.productos p
 cross join (values
   ('humedad',       '[{"desde": 13, "relacion": 1}]'::jsonb,                            25.0, true),
   ('impurezas',     '[{"desde": 1, "relacion": 1}]'::jsonb,                             15.0, true),
   ('danado',        '[{"desde": 8, "relacion": 0.5}]'::jsonb,                           25.0, false),
   ('inmaduro',      '[{"desde": 3, "relacion": 0.5}, {"desde": 5, "relacion": 1}]'::jsonb, 10.0, false),
   ('partido',       '[{"desde": 15, "relacion": 0.25}]'::jsonb,                         30.0, false),
   ('calor',         '[{"desde": 0.5, "relacion": 1}]'::jsonb,                            5.0, false),
   ('otros_colores', '[{"desde": 2, "relacion": 0.125}]'::jsonb,                         10.0, false),
   ('enfermedades',  '[{"desde": 2, "relacion": 0.125}]'::jsonb,                         10.0, false)
 ) as t (rubro, tramos, maximo, obligatorio)
 where p.tipo_material = 'materia_prima' and p.activo
   and not exists (select 1 from public.castigos_recepcion c where c.producto_id = p.id);

delete from public.descuentos_recepcion d
 where exists (select 1 from public.castigos_recepcion c where c.producto_id = d.producto_id);
update public.productos p set recepcion_humedad_tope = null, recepcion_impurezas_tope = null
 where exists (select 1 from public.castigos_recepcion c where c.producto_id = p.id);

insert into public.descuentos_recepcion_versiones (producto_id, version, datos, guardado_por)
select p.id, coalesce((select max(version) from public.descuentos_recepcion_versiones v where v.producto_id = p.id), 0) + 1,
       public.foto_descuentos(p.id), null
  from public.productos p
 where exists (select 1 from public.castigos_recepcion c where c.producto_id = p.id);
