-- Reversión de 20270311000100_proveedores_planta.sql (proveedores unificados).
-- Vuelve a «productores» y al proveedor de aditivo escrito a mano. Las recepciones
-- de aditivo conservan el nombre del proveedor; los proveedores que solo entregan
-- aditivos u otros quedan en la tabla de productores (no se borran).
set search_path = public, extensions;

alter table public.recepciones_planta add column proveedor text
  check (proveedor is null or length(btrim(proveedor)) between 2 and 120);
update public.recepciones_planta r set proveedor = left(p.nombre, 120)
  from public.proveedores p where p.id = r.proveedor_id and r.tipo = 'aditivo';
alter table public.recepciones_planta alter column proveedor_id drop not null;
update public.recepciones_planta set proveedor_id = null where tipo = 'aditivo';
alter table public.recepciones_planta rename constraint recepciones_planta_proveedor_id_fkey to recepciones_planta_productor_id_fkey;
alter index public.recepciones_planta_proveedor_idx rename to recepciones_planta_productor_idx;
alter table public.recepciones_planta rename column proveedor_id to productor_id;
alter table public.recepciones_planta add constraint recepciones_planta_origen check ((tipo = 'soya') = (productor_id is not null));
alter table public.recepciones_planta add constraint recepciones_planta_proveedor check (tipo = 'soya' or proveedor is not null);

drop function if exists public.guardar_proveedor(uuid, jsonb, uuid[]);
drop table public.proveedores_tipos;
drop table public.tipos_proveedor;
alter table public.proveedores drop column correo;
alter table public.proveedores rename constraint proveedores_codigo_key to productores_codigo_key;
alter table public.proveedores rename constraint proveedores_pkey to productores_pkey;
alter policy proveedores_leer on public.proveedores rename to productores_leer;
alter table public.proveedores rename to productores;
comment on table public.productores is null;

-- guardar_catalogo_planta vuelve a la versión de 20270301000100.
create or replace function public.guardar_catalogo_planta(p_tabla text, p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cols text;
  v_id uuid;
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  if p_tabla not in ('productores', 'lineas_planta', 'etapas_planta', 'equipos_planta', 'silos', 'motivos_planta', 'turnos_plantilla') then
    raise exception 'Catálogo desconocido: %', p_tabla;
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  -- Columnas que llegan y existen en la tabla (nunca id ni fechas de creación).
  select string_agg(quote_ident(c.column_name), ', ' order by c.ordinal_position) into v_cols
    from information_schema.columns c
   where c.table_schema = 'public' and c.table_name = p_tabla
     and c.column_name not in ('id', 'creado_en')
     and p_datos ? c.column_name;
  if v_cols is null then raise exception 'No hay datos para guardar.'; end if;

  if p_id is null then
    execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, $1) returning id',
                   p_tabla, v_cols, v_cols, p_tabla)
      into v_id using p_datos;
  else
    execute format('update public.%I set (%s) = (select %s from jsonb_populate_record(null::public.%I, $1)) where id = $2 returning id',
                   p_tabla, v_cols, v_cols, p_tabla)
      into v_id using p_datos, p_id;
    if v_id is null then raise exception 'El registro ya no existe.'; end if;
  end if;
  return v_id;
end $$;

-- registrar_recepcion vuelve a la versión de 20270303000100 (proveedor escrito a mano).
create or replace function public.registrar_recepcion(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_tipo text := coalesce(nullif(p_datos ->> 'tipo', ''), 'soya');
  v_fecha timestamptz := coalesce((p_datos ->> 'fecha')::timestamptz, now());
  v_dia date := (v_fecha at time zone 'America/La_Paz')::date;
  v_productor uuid := (p_datos ->> 'productor_id')::uuid;
  v_proveedor text := nullif(btrim(p_datos ->> 'proveedor'), '');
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
  if v_tipo = 'soya' then
    if not exists (select 1 from public.productores where id = v_productor and activo) then
      raise exception 'Elija un productor activo.';
    end if;
  else
    v_productor := null;
    if v_proveedor is null or length(v_proveedor) < 2 then
      raise exception 'Escriba el proveedor del aditivo.';
    end if;
  end if;
  select * into p from public.productos where id = v_producto;
  if not found or not p.activo or p.tipo_material <> (case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end) then
    raise exception '%', case v_tipo when 'soya' then 'Elija un producto de materia prima activo.' else 'Elija un aditivo activo.' end;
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

  -- Número: soya con el prefijo del producto (RS-DDMM-NN); aditivos RA-DDMM-NN entre todos los aditivos.
  if v_codigo is null and v_tipo = 'aditivo' then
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
          v_bruto - v_tara, case v_tipo when 'soya' then 'materia_prima' else 'aditivo' end, v_silo,
          nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_lote;
  insert into public.movimientos_lote (lote_id, tipo, kg) values (v_lote, 'recepcion', v_bruto - v_tara);

  insert into public.recepciones_planta (tipo, fecha, productor_id, proveedor, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_productor, case v_tipo when 'aditivo' then v_proveedor end, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          case v_tipo when 'soya' then public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib) else 0 end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;
