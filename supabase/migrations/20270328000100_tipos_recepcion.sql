-- =============================================================================
-- Control de producción · R1 Tipo de producto en la recepción
-- Diseño aprobado por Ronald el 2026-12-04 (Subframe: «Nueva recepción - v3 tipo
-- de producto» y «Producto - v1 tabla de descuentos»).
--
--  * Cada producto de recepción (materia prima o aditivo) tiene su tabla de
--    descuentos por humedad y por impurezas: rangos «desde X % → descuento Y %».
--    Se aplica el rango con el «desde» más alto que no pase el valor medido; por
--    debajo del primer rango no hay descuento.
--  * Tope de alerta por producto (humedad e impurezas): la pantalla avisa si se
--    pasa; no bloquea.
--  * Líneas que usan cada producto (lineas_materia_prima). Si una línea no marcada
--    consume ese producto, la tableta solo avisa.
--  * registrar_recepcion usa la tabla del producto. Sin tabla: soya con la
--    fórmula de siempre (exceso sobre la base de configuración), aditivo sin
--    descuento. La recepción guarda el % aplicado por humedad e impurezas.
--  * silos_para_consumo devuelve el producto y sus líneas para el aviso.
--
-- Al 2026-12-04 hay 0 recepciones: no se migran datos.
-- Reversión: supabase/revertir/20270328000100_tipos_recepcion.sql
-- =============================================================================

alter table public.productos
  add column recepcion_humedad_tope numeric(4, 1)
    check (recepcion_humedad_tope is null or recepcion_humedad_tope between 5 and 30),
  add column recepcion_impurezas_tope numeric(4, 1)
    check (recepcion_impurezas_tope is null or recepcion_impurezas_tope between 0 and 20);
comment on column public.productos.recepcion_humedad_tope is 'Humedad sobre la que la recepción muestra una alerta (rechazar o negociar). No bloquea.';
comment on column public.productos.recepcion_impurezas_tope is 'Impurezas sobre las que la recepción muestra una alerta (rechazar o negociar). No bloquea.';

create table public.descuentos_recepcion (
  id            uuid primary key default gen_random_uuid(),
  producto_id   uuid not null references public.productos (id) on delete cascade,
  factor        text not null check (factor in ('humedad', 'impurezas')),
  desde         numeric(4, 1) not null check (desde between 0 and 30),
  descuento_pct numeric(5, 2) not null check (descuento_pct between 0 and 100),
  unique (producto_id, factor, desde)
);
comment on table public.descuentos_recepcion is
  'Tabla de descuentos al proveedor por producto: desde este % de humedad o impurezas se descuenta descuento_pct del neto.';

create table public.lineas_materia_prima (
  linea_id    uuid not null references public.lineas_planta (id) on delete cascade,
  producto_id uuid not null references public.productos (id) on delete cascade,
  primary key (linea_id, producto_id)
);
comment on table public.lineas_materia_prima is
  'Líneas que usan cada materia prima o aditivo. Producto sin líneas = lo usa cualquiera. Solo avisa.';

alter table public.descuentos_recepcion enable row level security;
alter table public.lineas_materia_prima enable row level security;
create policy descuentos_recepcion_leer on public.descuentos_recepcion for select to authenticated using (public.es_personal());
create policy lineas_materia_prima_leer on public.lineas_materia_prima for select to authenticated using (public.es_personal());
revoke all on public.descuentos_recepcion, public.lineas_materia_prima from anon;
revoke insert, update, delete on public.descuentos_recepcion, public.lineas_materia_prima from authenticated;

alter table public.recepciones_planta
  add column descuento_humedad_pct numeric(5, 2) check (descuento_humedad_pct is null or descuento_humedad_pct between 0 and 100),
  add column descuento_impurezas_pct numeric(5, 2) check (descuento_impurezas_pct is null or descuento_impurezas_pct between 0 and 100);
comment on column public.recepciones_planta.descuento_humedad_pct is '% aplicado según la tabla del producto (null = fórmula sobre la base).';
comment on column public.recepciones_planta.descuento_impurezas_pct is '% aplicado según la tabla del producto (null = fórmula sobre la base).';

-- % de descuento de la tabla del producto; null si el producto no tiene tabla para ese factor.
create or replace function public.descuento_tabla(p_producto uuid, p_factor text, p_valor numeric)
returns numeric language sql stable security definer
set search_path = public as $$
  select case
    when not exists (select 1 from public.descuentos_recepcion where producto_id = p_producto and factor = p_factor) then null
    else coalesce((select d.descuento_pct from public.descuentos_recepcion d
                    where d.producto_id = p_producto and d.factor = p_factor and d.desde <= coalesce(p_valor, 0)
                    order by d.desde desc limit 1), 0)
  end
$$;
revoke execute on function public.descuento_tabla(uuid, text, numeric) from public, anon;

-- ---------------------------------------------------------------------------
-- Guardar la tabla de descuentos, los topes y las líneas de un producto.
-- p_datos: {humedad_tope?, impurezas_tope?, humedad: [{desde, pct}], impurezas: [{desde, pct}], lineas: [uuid]}
-- ---------------------------------------------------------------------------
create or replace function public.guardar_descuentos_recepcion(p_producto uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p record;
  f text;
  r jsonb;
  v_desde numeric;
  v_pct numeric;
  v_ant numeric;
  v_ht numeric := nullif(p_datos ->> 'humedad_tope', '')::numeric;
  v_it numeric := nullif(p_datos ->> 'impurezas_tope', '')::numeric;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  select * into p from public.productos where id = p_producto;
  if not found or p.tipo_material not in ('materia_prima', 'aditivo') then
    raise exception 'Ese producto no es materia prima ni aditivo.';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  if v_ht is not null and (v_ht < 5 or v_ht > 30) then
    raise exception 'El tope de humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_it is not null and (v_it < 0 or v_it > 20) then
    raise exception 'El tope de impurezas debe estar entre 0 y 20 %%.';
  end if;

  delete from public.descuentos_recepcion where producto_id = p_producto;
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

  update public.productos set recepcion_humedad_tope = v_ht, recepcion_impurezas_tope = v_it where id = p_producto;

  delete from public.lineas_materia_prima where producto_id = p_producto;
  insert into public.lineas_materia_prima (linea_id, producto_id)
  select distinct l.id, p_producto
    from jsonb_array_elements_text(coalesce(p_datos -> 'lineas', '[]')) x
    join public.lineas_planta l on l.id = x::uuid;
end $$;
revoke execute on function public.guardar_descuentos_recepcion(uuid, jsonb) from public, anon;
grant execute on function public.guardar_descuentos_recepcion(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Registrar recepción: descuento según la tabla del producto.
-- p_datos: {tipo, proveedor_id, producto_id, fecha?, guia?, placa, chofer?, bruto_kg, tara_kg,
--           humedad_pct, impurezas_pct (soya), danado_pct?, silo_id, codigo?, observaciones?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_proveedor uuid := coalesce(nullif(p_datos ->> 'proveedor_id', ''), nullif(p_datos ->> 'productor_id', ''))::uuid;
  v_producto uuid := (p_datos ->> 'producto_id')::uuid;
  v_silo uuid := (p_datos ->> 'silo_id')::uuid;
  v_bruto numeric := (p_datos ->> 'bruto_kg')::numeric;
  v_tara numeric := (p_datos ->> 'tara_kg')::numeric;
  v_humedad numeric := (p_datos ->> 'humedad_pct')::numeric;
  v_impurezas numeric := nullif(p_datos ->> 'impurezas_pct', '')::numeric;
  v_hb numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_humedad_base'), 13);
  v_ib numeric := coalesce((select valor::text::numeric from public.configuracion where clave = 'recepcion_impurezas_base'), 1);
  v_codigo text := nullif(upper(btrim(p_datos ->> 'codigo')), '');
  v_base text;
  n integer := 1;
  p record;
  s record;
  v_lote uuid;
  v_id uuid;
  v_neto numeric;
  v_dh numeric;
  v_di numeric;
  v_kg_h numeric;
  v_kg_i numeric;
begin
  if not public.puede_registrar_recepcion() then
    raise exception 'Solo producción, almacén o el administrador registran recepciones.' using errcode = '42501';
  end if;
  if v_tipo not in ('soya', 'aditivo') then
    raise exception 'Tipo de recepción no válido.';
  end if;
  if v_fecha > now() + interval '10 minutes' then
    raise exception 'La fecha de la recepción no puede ser futura.';
  end if;
  if v_fecha < now() - interval '7 days' then
    raise exception 'La recepción no puede ser de hace más de 7 días.';
  end if;
  if not exists (select 1 from public.proveedores pr
                   join public.proveedores_tipos pt on pt.proveedor_id = pr.id
                   join public.tipos_proveedor tp on tp.id = pt.tipo_id
                  where pr.id = v_proveedor and pr.activo and tp.activo and tp.recepcion = v_tipo) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un proveedor activo de soya en grano.'
                                     else 'Elija un proveedor activo de aditivos.' end;
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija el tipo de soya.' else 'Elija el tipo de aditivo.' end;
  end if;
  select * into s from public.silos where id = v_silo;
  if not found or not s.activo then
    raise exception 'Elija un silo activo.';
  end if;
  if s.producto_id is not null and s.producto_id <> v_producto then
    raise exception 'El silo % es para otro producto.', s.codigo;
  end if;
  if p.alergeno <> 'ninguno' and not s.admite_alergeno then
    raise exception 'El silo % no admite productos con alérgeno.', s.codigo;
  end if;
  if v_bruto is null or v_bruto < 1000 or v_bruto > 60000 then
    raise exception 'El peso bruto debe estar entre 1.000 y 60.000 kg.';
  end if;
  if v_tara is null or v_tara <= 0 or v_tara >= v_bruto then
    raise exception 'La tara debe ser mayor que cero y menor que el bruto.';
  end if;
  if v_humedad is null or v_humedad < 5 or v_humedad > 30 then
    raise exception 'La humedad debe estar entre 5 y 30 %%.';
  end if;
  if v_tipo = 'soya' and v_impurezas is null then
    raise exception 'Escriba las impurezas.';
  end if;
  if v_impurezas is not null and (v_impurezas < 0 or v_impurezas > 20) then
    raise exception 'Las impurezas deben estar entre 0 y 20 %%.';
  end if;

  -- Descuento: tabla del producto; sin tabla, la fórmula de siempre (solo soya).
  v_neto := v_bruto - v_tara;
  v_dh := public.descuento_tabla(v_producto, 'humedad', v_humedad);
  v_di := public.descuento_tabla(v_producto, 'impurezas', v_impurezas);
  v_kg_h := case when v_dh is not null then v_neto * v_dh / 100
                 when v_tipo = 'soya' and v_humedad > v_hb then v_neto * (v_humedad - v_hb) / (100 - v_hb)
                 else 0 end;
  v_kg_i := case when v_di is not null then v_neto * v_di / 100
                 when v_tipo = 'soya' and v_impurezas > v_ib then v_neto * (v_impurezas - v_ib) / 100
                 else 0 end;

  -- Número: con el prefijo del producto (XX-DDMM-NN); aditivos sin prefijo propio RA-DDMM-NN.
  if v_codigo is null and v_tipo = 'aditivo' and p.prefijo_lote is null then
    v_base := 'RA-' || to_char(v_dia, 'DDMM') || '-';
    while exists (select 1 from public.lotes_producidos where clase = 'aditivo' and codigo = v_base || lpad(n::text, 2, '0')) loop
      n := n + 1;
    end loop;
    v_codigo := v_base || lpad(n::text, 2, '0');
  end if;
  v_codigo := coalesce(v_codigo, public.sugerir_codigo_lote(v_producto, v_dia));
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote %.', v_codigo using errcode = '23505';
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen,
                                       kg_producidos, clase, silo_id, observaciones)
  values (v_producto, v_codigo, v_dia, 'granel', case v_tipo when 'soya' then 'liberado' else 'en_analisis' end, 'recepcion',
          v_neto, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_neto);

  insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, descuento_humedad_pct, descuento_impurezas_pct, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          round(v_kg_h + v_kg_i, 1), v_dh, v_di,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Silos con sus lotes de planta con saldo, el producto y sus líneas (para el aviso).
-- ---------------------------------------------------------------------------
create or replace function public.silos_para_consumo()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
             'lotes', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', l.id, 'codigo', l.codigo, 'clase', l.clase, 'estado', l.estado, 'saldo_kg', l.saldo_kg,
                         'producto', p.nombre, 'producto_id', p.id, 'proveedor', pr.nombre,
                         'lineas', (select coalesce(jsonb_agg(lm.linea_id), '[]') from public.lineas_materia_prima lm
                                     where lm.producto_id = p.id))
                         order by l.fecha_produccion, l.creado_en, l.codigo), '[]')
                         from public.lotes_producidos l
                         join public.productos p on p.id = l.producto_id
                         left join public.recepciones_planta r on r.lote_id = l.id
                         left join public.proveedores pr on pr.id = r.proveedor_id
                        where l.silo_id = s.id and l.clase in ('materia_prima', 'aditivo', 'subproducto') and l.saldo_kg > 0))
           order by s.codigo)
      from public.silos s where s.activo), '[]');
end $$;
