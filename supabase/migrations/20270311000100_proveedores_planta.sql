-- =============================================================================
-- Control de producción · Proveedores unificados (diseño aprobado por Ronald el 2026-12-04)
--
--  * «productores» pasa a llamarse «proveedores»: un solo catálogo para quien
--    entrega en planta (productores de soya, proveedores de aditivos y otros).
--    Se agrega el correo.
--  * tipos_proveedor: tipos que define el usuario. Cada tipo dice qué recepción
--    usa: soya (soya en grano), aditivo u otro (sin recepción todavía).
--    Valores iniciales: «Productor de soya» (soya) y «Aditivos» (aditivo).
--  * proveedores_tipos: cada proveedor tiene uno o más tipos.
--  * recepciones_planta: productor_id → proveedor_id, obligatorio para soya y
--    aditivo; se quita el proveedor escrito a mano.
--  * registrar_recepcion exige un proveedor activo con un tipo de esa recepción.
--  * guardar_proveedor(p_id, p_datos, p_tipos) guarda el proveedor con sus tipos;
--    los tipos se guardan con guardar_catalogo_planta('tipos_proveedor', …).
--
-- Al 2026-12-04 hay 0 productores y 0 recepciones: no se migran datos. Si hubiera
-- recepciones de aditivo con proveedor escrito, se crean como proveedores.
-- Reversión: supabase/revertir/20270311000100_proveedores_planta.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Proveedores (antes productores)
-- ---------------------------------------------------------------------------
alter table public.productores rename to proveedores;
alter policy productores_leer on public.proveedores rename to proveedores_leer;
alter table public.proveedores rename constraint productores_pkey to proveedores_pkey;
alter table public.proveedores rename constraint productores_codigo_key to proveedores_codigo_key;
alter table public.proveedores
  add column correo text check (correo is null or correo ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$');
comment on table public.proveedores is
  'Quién entrega en planta: productores de soya, proveedores de aditivos y otros. Sus tipos en proveedores_tipos.';

create table public.tipos_proveedor (
  id        uuid primary key default gen_random_uuid(),
  nombre    text not null unique check (length(btrim(nombre)) between 2 and 40),
  recepcion text not null default 'otro' check (recepcion in ('soya', 'aditivo', 'otro')),
  orden     integer not null default 0,
  activo    boolean not null default true,
  creado_en timestamptz not null default now()
);
comment on table public.tipos_proveedor is
  'Tipos de proveedor que define el usuario. recepcion: qué recepción de planta ofrece a estos proveedores.';

create table public.proveedores_tipos (
  proveedor_id uuid not null references public.proveedores (id) on delete cascade,
  tipo_id      uuid not null references public.tipos_proveedor (id) on delete restrict,
  primary key (proveedor_id, tipo_id)
);
create index proveedores_tipos_tipo_idx on public.proveedores_tipos (tipo_id);

insert into public.tipos_proveedor (nombre, recepcion, orden) values
  ('Productor de soya', 'soya', 1),
  ('Aditivos', 'aditivo', 2);

-- Los que ya existían eran productores de soya.
insert into public.proveedores_tipos (proveedor_id, tipo_id)
select p.id, t.id from public.proveedores p, public.tipos_proveedor t where t.recepcion = 'soya';

alter table public.tipos_proveedor   enable row level security;
alter table public.proveedores_tipos enable row level security;
create policy tipos_proveedor_leer   on public.tipos_proveedor   for select to authenticated using (public.es_personal());
create policy proveedores_tipos_leer on public.proveedores_tipos for select to authenticated using (public.es_personal());
revoke all on public.tipos_proveedor, public.proveedores_tipos from anon;
revoke insert, update, delete on public.tipos_proveedor, public.proveedores_tipos from authenticated;

-- ---------------------------------------------------------------------------
-- Recepciones: un proveedor del catálogo para soya y aditivo
-- ---------------------------------------------------------------------------
alter table public.recepciones_planta drop constraint recepciones_planta_origen;
alter table public.recepciones_planta drop constraint recepciones_planta_proveedor;
alter table public.recepciones_planta rename column productor_id to proveedor_id;
alter index public.recepciones_planta_productor_idx rename to recepciones_planta_proveedor_idx;
alter table public.recepciones_planta rename constraint recepciones_planta_productor_id_fkey to recepciones_planta_proveedor_id_fkey;

-- Proveedores escritos a mano (si los hubiera) pasan al catálogo con el tipo «Aditivos».
do $$
declare
  r record;
  n integer := 0;
  v_id uuid;
begin
  for r in select distinct btrim(proveedor) as nombre from public.recepciones_planta
            where proveedor_id is null and proveedor is not null order by 1 loop
    select id into v_id from public.proveedores where lower(nombre) = lower(r.nombre);
    if v_id is null then
      loop
        n := n + 1;
        exit when not exists (select 1 from public.proveedores where codigo = 'PV-' || lpad(n::text, 3, '0'));
      end loop;
      insert into public.proveedores (codigo, nombre) values ('PV-' || lpad(n::text, 3, '0'), left(r.nombre, 120))
      returning id into v_id;
    end if;
    insert into public.proveedores_tipos (proveedor_id, tipo_id)
    select v_id, id from public.tipos_proveedor where recepcion = 'aditivo' on conflict do nothing;
    update public.recepciones_planta set proveedor_id = v_id
     where proveedor_id is null and btrim(proveedor) = r.nombre;
  end loop;
end $$;

alter table public.recepciones_planta drop column proveedor;
alter table public.recepciones_planta alter column proveedor_id set not null;

-- ---------------------------------------------------------------------------
-- Catálogos de planta: «proveedores» se guarda con sus tipos; se agregan los tipos
-- ---------------------------------------------------------------------------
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
  if p_tabla not in ('lineas_planta', 'etapas_planta', 'equipos_planta', 'silos', 'motivos_planta', 'turnos_plantilla', 'tipos_proveedor') then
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

-- p_datos: {codigo, nombre, documento?, zona?, telefono?, correo?, activo?}; p_tipos: uno o más tipos activos.
create or replace function public.guardar_proveedor(p_id uuid, p_datos jsonb, p_tipos uuid[])
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_tipos uuid[] := array(select distinct t from unnest(coalesce(p_tipos, '{}')) t where t is not null);
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los catálogos de planta.' using errcode = '42501';
  end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
    raise exception 'Faltan los datos.';
  end if;
  if cardinality(v_tipos) = 0 then
    raise exception 'Marque al menos un tipo: qué entrega el proveedor.';
  end if;
  if exists (select 1 from unnest(v_tipos) t
              where not exists (select 1 from public.tipos_proveedor tp where tp.id = t and tp.activo)) then
    raise exception 'Elija tipos de proveedor activos.';
  end if;

  if p_id is null then
    insert into public.proveedores (codigo, nombre, documento, zona, telefono, correo, activo)
    values (upper(btrim(p_datos ->> 'codigo')), btrim(p_datos ->> 'nombre'),
            nullif(btrim(p_datos ->> 'documento'), ''), nullif(btrim(p_datos ->> 'zona'), ''),
            nullif(btrim(p_datos ->> 'telefono'), ''), nullif(lower(btrim(p_datos ->> 'correo')), ''),
            coalesce((p_datos ->> 'activo')::boolean, true))
    returning id into v_id;
  else
    update public.proveedores
       set codigo = upper(btrim(p_datos ->> 'codigo')), nombre = btrim(p_datos ->> 'nombre'),
           documento = nullif(btrim(p_datos ->> 'documento'), ''), zona = nullif(btrim(p_datos ->> 'zona'), ''),
           telefono = nullif(btrim(p_datos ->> 'telefono'), ''), correo = nullif(lower(btrim(p_datos ->> 'correo')), ''),
           activo = coalesce((p_datos ->> 'activo')::boolean, activo)
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'El proveedor ya no existe.'; end if;
  end if;

  delete from public.proveedores_tipos where proveedor_id = v_id and tipo_id <> all (v_tipos);
  insert into public.proveedores_tipos (proveedor_id, tipo_id)
  select v_id, t from unnest(v_tipos) t on conflict do nothing;
  return v_id;
end $$;

revoke execute on function public.guardar_proveedor(uuid, jsonb, uuid[]) from public, anon;
grant execute on function public.guardar_proveedor(uuid, jsonb, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- Registrar recepción: proveedor del catálogo con un tipo de esa recepción.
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

  insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer,
         bruto_kg, tara_kg, humedad_pct, impurezas_pct, danado_pct, humedad_base, impurezas_base,
         descuento_kg, silo_id, lote_id, observaciones)
  values (v_tipo, v_fecha, v_proveedor, v_producto,
          nullif(btrim(p_datos ->> 'guia'), ''), upper(btrim(p_datos ->> 'placa')), nullif(btrim(p_datos ->> 'chofer'), ''),
          v_bruto, v_tara, v_humedad, v_impurezas, nullif(p_datos ->> 'danado_pct', '')::numeric, v_hb, v_ib,
          case v_tipo when 'soya' then public.descuento_recepcion(v_bruto - v_tara, v_humedad, v_impurezas, v_hb, v_ib) else 0 end,
          v_silo, v_lote, nullif(btrim(p_datos ->> 'observaciones'), ''))
  returning id into v_id;
  return v_id;
end $$;
