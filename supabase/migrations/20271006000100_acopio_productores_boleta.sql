-- =============================================================================
-- Fase 1 · Parte A · Acopio de maní en la Planta Monteagudo: productores y boleta de acopio
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 1).
--
-- Todo lo nuevo va detrás del módulo «acopio» de configuracion_modulos (Fase 0 · C):
--  0 · El módulo «acopio» queda APAGADO por omisión. Hasta hoy figuraba prendido, pero no tenía nada. Se apaga solo
--      donde nadie lo cambió a mano (actualizado_por vacío): si un administrador ya lo prendió con cambiar_modulo(),
--      se respeta. En la base de Yacuiba no cambia nada: no hay menú, las tablas no muestran filas y las funciones se
--      niegan. En la Planta Monteagudo se prende con: select public.cambiar_modulo('acopio', true);
--  1 · Productores: siguen siendo proveedores del catálogo (tabla proveedores, con su tipo «Productor de maní» que
--      se crea en Catálogos → Planta → Proveedores). Se agrega el municipio (opcional). CI o NIT = documento;
--      comunidad o zona = zona. guardar_proveedor() guarda el municipio solo si llega (el panel de Yacuiba no lo manda).
--  2 · Configuración del acopio (acopio_configuracion, una fila): tipo de proveedor de los productores, producto
--      que se acopia (por ejemplo «Maní descascarado»), peso de un saco vacío y siguiente número de boleta. Nada viene
--      con valores inventados: se llena en el panel (Acopio → Configuración).
--  3 · Carga inicial de productores desde una planilla (CSV): acopio_revisar_productores() muestra qué pasaría
--      (nuevo, ya registrado por su CI o NIT, repetido en la planilla o con error) y acopio_importar_productores()
--      crea solo los nuevos, con el tipo de productores de la configuración. Si el CI o NIT ya es de un proveedor de
--      otro tipo, solo se le agrega el tipo de los productores. La búsqueda por CI o NIT usa un índice.
--  4 · Boleta de acopio numerada por entrega (boletas_acopio + pesadas_boleta_acopio): productor, fecha, producto,
--      sacos, una o varias pesadas en la báscula de plataforma, peso bruto, tara de sacos (sacos × peso de un saco
--      vacío) y peso neto. registrar_boleta_acopio() la registra (recepción: almacén, producción o administrador) y
--      anular_boleta_acopio() la anula con motivo (gerencia o administrador). El número no se repite ni se reutiliza.
--      El peso de un saco vacío es el de la configuración; solo el administrador o gerencia usan otro en una boleta
--      (queda guardado el de la configuración para mostrar «distinto de la configuración»).
--  5 · Lectura: las tablas del acopio las ven solo administrador, gerencia, almacén y producción (ve_acopio()), y solo
--      con el módulo prendido.
--
-- No toca la recepción de soya ni recepciones_planta. Calidad, microlotes, precios y liquidación llegan en las
-- partes B a E.
-- Reversión: supabase/revertir/20271006000100_acopio_productores_boleta.sql (se detiene si hay boletas o municipios).
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 0 · Módulo «acopio» apagado por omisión
-- ---------------------------------------------------------------------------
update public.configuracion_modulos
   set activo = false, actualizado_en = now()
 where modulo = 'acopio' and actualizado_por is null and activo;

-- ¿Está prendido el acopio en esta base? Sin la fila del módulo, cuenta como apagado (más seguro que modulo_activo,
-- que trata un módulo desconocido como prendido). Lo usan las políticas de lectura y las funciones del acopio.
create or replace function public.acopio_activo()
returns boolean language sql stable security definer
set search_path = public as $$
  select coalesce((select activo from public.configuracion_modulos where modulo = 'acopio'), false)
$$;
comment on function public.acopio_activo() is 'true si el módulo «acopio» está prendido en esta base (configuracion_modulos).';
revoke all on function public.acopio_activo() from public, anon;
grant execute on function public.acopio_activo() to authenticated, service_role;

create or replace function public.exigir_acopio()
returns void language plpgsql stable
set search_path = public as $$
begin
  if not public.acopio_activo() then
    raise exception 'El acopio no está activo en esta base. El administrador lo prende en el SQL Editor con: select public.cambiar_modulo(''acopio'', true);'
      using errcode = '42501';
  end if;
end $$;
revoke all on function public.exigir_acopio() from public, anon, authenticated;

-- Texto → uuid o número, con el mensaje en español en vez del error crudo de Postgres.
create or replace function public.acopio_uuid(p_texto text, p_mensaje text)
returns uuid language plpgsql immutable
set search_path = public as $$
begin
  return nullif(btrim(p_texto), '')::uuid;
exception when invalid_text_representation then
  raise exception '%', p_mensaje;
end $$;
revoke all on function public.acopio_uuid(text, text) from public, anon, authenticated;

create or replace function public.acopio_numero(p_texto text, p_mensaje text)
returns numeric language plpgsql immutable
set search_path = public as $$
declare
  v numeric;
begin
  if nullif(btrim(p_texto), '') is null then return null; end if;
  v := btrim(p_texto)::numeric;
  if v = 'NaN'::numeric or v in ('Infinity'::numeric, '-Infinity'::numeric) then raise exception '%', p_mensaje; end if;
  return v;
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception '%', p_mensaje;
end $$;
revoke all on function public.acopio_numero(text, text) from public, anon, authenticated;

-- CI o NIT para comparar: solo letras y números, en mayúsculas («5.499.272-1A» = «54992721A»).
create or replace function public.documento_normal(p text)
returns text language sql immutable
set search_path = public as $$
  select nullif(upper(regexp_replace(coalesce(p, ''), '[^0-9A-Za-z]', '', 'g')), '')
$$;
revoke all on function public.documento_normal(text) from public, anon;
grant execute on function public.documento_normal(text) to authenticated, service_role;

-- ¿Quién ve el acopio? Administrador, gerencia, almacén o producción, y solo con el módulo prendido (lo usan las
-- políticas de lectura de las tablas del acopio; el panel pide lo mismo para las páginas y el PDF de la boleta).
create or replace function public.ve_acopio()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.acopio_activo()
     and (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
          or public.tiene_perfil('almacen') or public.tiene_perfil('produccion'))
$$;
comment on function public.ve_acopio() is 'true si el usuario ve el acopio: módulo prendido y perfil administrador, gerencia, almacén o producción.';
revoke all on function public.ve_acopio() from public, anon;
grant execute on function public.ve_acopio() to authenticated, service_role;

-- ¿Puede usar en una boleta un peso de saco vacío distinto del de la configuración? Solo administrador o gerencia.
create or replace function public.acopio_cambia_tara()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;
revoke all on function public.acopio_cambia_tara() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Productores: municipio del proveedor
-- ---------------------------------------------------------------------------
alter table public.proveedores
  add column municipio text check (municipio is null or length(btrim(municipio)) between 2 and 80);
comment on column public.proveedores.municipio is 'Municipio del productor (acopio). zona = comunidad o zona; documento = CI o NIT.';
-- Búsqueda de un CI o NIT ya registrado (carga de productores): por el documento normalizado.
create index proveedores_documento_normal_idx on public.proveedores (public.documento_normal(documento));

-- Copia de 20270311000100 con el municipio: se guarda solo si llega (sin la clave, se deja como estaba).
-- p_datos: {codigo, nombre, documento?, zona?, municipio?, telefono?, correo?, activo?}; p_tipos: uno o más tipos activos.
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
    insert into public.proveedores (codigo, nombre, documento, zona, municipio, telefono, correo, activo)
    values (upper(btrim(p_datos ->> 'codigo')), btrim(p_datos ->> 'nombre'),
            nullif(btrim(p_datos ->> 'documento'), ''), nullif(btrim(p_datos ->> 'zona'), ''),
            nullif(btrim(p_datos ->> 'municipio'), ''),
            nullif(btrim(p_datos ->> 'telefono'), ''), nullif(lower(btrim(p_datos ->> 'correo')), ''),
            coalesce((p_datos ->> 'activo')::boolean, true))
    returning id into v_id;
  else
    update public.proveedores
       set codigo = upper(btrim(p_datos ->> 'codigo')), nombre = btrim(p_datos ->> 'nombre'),
           documento = nullif(btrim(p_datos ->> 'documento'), ''), zona = nullif(btrim(p_datos ->> 'zona'), ''),
           municipio = case when p_datos ? 'municipio' then nullif(btrim(p_datos ->> 'municipio'), '') else municipio end,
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
-- 2 · Configuración del acopio (una sola fila, sin valores inventados)
-- ---------------------------------------------------------------------------
create table public.acopio_configuracion (
  id                boolean primary key default true check (id),
  tipo_proveedor_id uuid references public.tipos_proveedor (id) on delete restrict,
  producto_id       uuid references public.productos (id) on delete restrict,
  tara_saco_kg      numeric(6, 3) check (tara_saco_kg is null or tara_saco_kg between 0 and 5),
  siguiente_numero  integer not null default 1 check (siguiente_numero between 1 and 99999999),
  actualizado_en    timestamptz not null default now(),
  actualizado_por   uuid
);
comment on table public.acopio_configuracion is
  'Acopio de esta base (una fila): tipo de proveedor de los productores, producto que se acopia, peso de un saco vacío y siguiente número de boleta. Se cambia con guardar_configuracion_acopio().';
insert into public.acopio_configuracion default values;

alter table public.acopio_configuracion enable row level security;
create policy acopio_configuracion_leer on public.acopio_configuracion
  for select to authenticated using (public.ve_acopio());
revoke all on public.acopio_configuracion from anon;
revoke insert, update, delete, truncate on public.acopio_configuracion from authenticated;

-- p_datos: {tipo_proveedor_id?, producto_id?, tara_saco_kg?, siguiente_numero?} (solo cambia lo que llega).
create or replace function public.guardar_configuracion_acopio(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_tipo uuid;
  v_producto uuid;
  v_tara numeric;
  v_siguiente numeric;
  v_minimo integer;
  c public.acopio_configuracion;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador'),
    'Solo el administrador cambia la configuración del acopio.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos.'; end if;
  select * into c from public.acopio_configuracion where id for update;

  if p_datos ? 'tipo_proveedor_id' then
    v_tipo := public.acopio_uuid(p_datos ->> 'tipo_proveedor_id', 'Elija el tipo de proveedor de los productores.');
    if v_tipo is not null and not exists (select 1 from public.tipos_proveedor where id = v_tipo and activo and recepcion = 'materia_prima') then
      raise exception 'El tipo de proveedor de los productores debe estar activo y recibir materia prima.';
    end if;
    c.tipo_proveedor_id := v_tipo;
  end if;
  if p_datos ? 'producto_id' then
    v_producto := public.acopio_uuid(p_datos ->> 'producto_id', 'Elija el producto que se acopia.');
    if v_producto is not null and not exists (select 1 from public.productos where id = v_producto and activo and tipo_material = 'materia_prima') then
      raise exception 'El producto que se acopia debe ser una materia prima activa (Catálogos → Productos).';
    end if;
    c.producto_id := v_producto;
  end if;
  if p_datos ? 'tara_saco_kg' then
    v_tara := public.acopio_numero(p_datos ->> 'tara_saco_kg', 'El peso de un saco vacío debe ser un número.');
    if v_tara is not null and (v_tara < 0 or v_tara > 5) then
      raise exception 'El peso de un saco vacío va de 0 a 5 kg.';
    end if;
    c.tara_saco_kg := round(v_tara, 3);
  end if;
  if p_datos ? 'siguiente_numero' then
    v_siguiente := public.acopio_numero(p_datos ->> 'siguiente_numero', 'El siguiente número de boleta debe ser un número entero.');
    if v_siguiente is null or v_siguiente <> trunc(v_siguiente) or v_siguiente < 1 or v_siguiente > 99999999 then
      raise exception 'El siguiente número de boleta va de 1 a 99.999.999 (sin decimales).';
    end if;
    v_minimo := coalesce((select max(numero) from public.boletas_acopio), 0) + 1;
    if v_siguiente < v_minimo then
      raise exception 'El siguiente número de boleta no puede ser menor que % (ya hay boletas hasta el %).', v_minimo, v_minimo - 1;
    end if;
    c.siguiente_numero := v_siguiente::integer;
  end if;

  update public.acopio_configuracion
     set tipo_proveedor_id = c.tipo_proveedor_id, producto_id = c.producto_id, tara_saco_kg = c.tara_saco_kg,
         siguiente_numero = c.siguiente_numero, actualizado_en = now(), actualizado_por = auth.uid()
   where id;
end $$;
revoke all on function public.guardar_configuracion_acopio(jsonb) from public, anon;
grant execute on function public.guardar_configuracion_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Carga inicial de productores desde una planilla (CSV)
-- p_filas: [{fila?, codigo?, nombre, documento, zona?, municipio?, telefono?}] (lo arma el panel desde el CSV).
-- Cada fila sale con su estado: nuevo (se crea), existe (su CI o NIT ya está registrado), repetido (su CI o NIT ya
-- está en una fila anterior que es nueva o ya registrada) o error (con el motivo). Una fila con error no cuenta para
-- los repetidos: la siguiente con el mismo CI o NIT, si está bien, se toma. A los nuevos sin código se les da PM-0001…
-- Si el CI o NIT ya es de un proveedor de otro tipo (por ejemplo, de soya), agrega_tipo = true: al confirmar se le
-- agrega el tipo de los productores, sin tocar sus demás datos.
-- ---------------------------------------------------------------------------
create or replace function public.acopio_filas_productores(p_filas jsonb)
returns table (fila integer, codigo text, nombre text, documento text, zona text, municipio text, telefono text,
               estado text, mensaje text, proveedor_id uuid, agrega_tipo boolean)
language plpgsql stable security definer
set search_path = public as $$
#variable_conflict use_variable
declare
  e jsonb;
  k bigint;
  v_doc text;
  v_vistos jsonb := '{}';
  v_codigos jsonb := '{}';
  v_n integer := 0;
  v_cod text;
  v_tipo uuid;
  v_nombre_tipo text;
  p record;
begin
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' then raise exception 'La planilla no tiene filas.'; end if;
  select c.tipo_proveedor_id, tp.nombre into v_tipo, v_nombre_tipo
    from public.acopio_configuracion c left join public.tipos_proveedor tp on tp.id = c.tipo_proveedor_id where c.id;
  if jsonb_array_length(p_filas) = 0 then raise exception 'La planilla no tiene productores.'; end if;
  if jsonb_array_length(p_filas) > 3000 then raise exception 'La planilla tiene más de 3.000 filas: divídala en partes.'; end if;
  -- Códigos escritos en la planilla (para no repetirlos al numerar los nuevos).
  for e in select x from jsonb_array_elements(p_filas) x loop
    v_cod := upper(btrim(coalesce(e ->> 'codigo', '')));
    if v_cod <> '' then v_codigos := v_codigos || jsonb_build_object(v_cod, coalesce((v_codigos ->> v_cod)::integer, 0) + 1); end if;
  end loop;

  for e, k in select x, n from jsonb_array_elements(p_filas) with ordinality as t(x, n) loop
    if jsonb_typeof(e) <> 'object' then raise exception 'La fila % no es válida.', k; end if;
    fila := coalesce(public.acopio_numero(e ->> 'fila', 'El número de fila no es válido.')::integer, k::integer);
    nombre := nullif(btrim(regexp_replace(coalesce(e ->> 'nombre', ''), '\s+', ' ', 'g')), '');
    documento := nullif(btrim(regexp_replace(coalesce(e ->> 'documento', ''), '\s+', ' ', 'g')), '');
    zona := nullif(btrim(regexp_replace(coalesce(e ->> 'zona', ''), '\s+', ' ', 'g')), '');
    municipio := nullif(btrim(regexp_replace(coalesce(e ->> 'municipio', ''), '\s+', ' ', 'g')), '');
    -- Teléfono: se quitan guiones, puntos y paréntesis («(+591) 700-11-223» → «+591 70011223»).
    telefono := nullif(btrim(regexp_replace(regexp_replace(coalesce(e ->> 'telefono', ''), '[^0-9+ ]', '', 'g'), '\s+', ' ', 'g')), '');
    codigo := nullif(upper(btrim(coalesce(e ->> 'codigo', ''))), '');
    v_doc := public.documento_normal(documento);
    estado := 'error';
    mensaje := null;
    proveedor_id := null;
    agrega_tipo := false;

    if nombre is null then mensaje := 'Falta el nombre.';
    elsif length(nombre) not between 2 and 120 then mensaje := 'El nombre debe tener de 2 a 120 caracteres.';
    elsif v_doc is null then mensaje := 'Falta el CI o NIT.';
    elsif length(documento) not between 3 and 30 then mensaje := 'El CI o NIT debe tener de 3 a 30 caracteres.';
    elsif zona is not null and length(zona) not between 2 and 80 then mensaje := 'La comunidad o zona debe tener de 2 a 80 caracteres.';
    elsif municipio is not null and length(municipio) not between 2 and 80 then mensaje := 'El municipio debe tener de 2 a 80 caracteres.';
    elsif coalesce(e ->> 'telefono', '') ~ '[A-Za-z]' or (telefono is not null and telefono !~ '^\+?[0-9 ]{6,20}$') then mensaje := 'El teléfono no es válido: solo números (y + al inicio), de 6 a 20.';
    elsif codigo is not null and codigo !~ '^[A-Z0-9][A-Z0-9-]{0,19}$' then mensaje := 'El código lleva letras, números o guiones (hasta 20).';
    elsif v_vistos ? v_doc then
      estado := 'repetido';
      mensaje := format('El CI o NIT %s ya está en la fila %s de la planilla.', documento, v_vistos ->> v_doc);
    else
      -- Usa el índice proveedores_documento_normal_idx.
      select pr.id, pr.codigo, pr.nombre,
             exists (select 1 from public.proveedores_tipos pt where pt.proveedor_id = pr.id and pt.tipo_id = v_tipo) as es_productor
        into p from public.proveedores pr where public.documento_normal(pr.documento) = v_doc
       order by pr.activo desc, pr.creado_en limit 1;
      if found then
        estado := 'existe';
        proveedor_id := p.id;
        if v_tipo is not null and not p.es_productor then
          agrega_tipo := true;
          mensaje := format('Ya está registrado como otro tipo de proveedor: %s (%s). Se le agrega el tipo «%s».', p.nombre, p.codigo, v_nombre_tipo);
        else
          mensaje := format('Ya está registrado: %s (%s).', p.nombre, p.codigo);
        end if;
      elsif codigo is not null and exists (select 1 from public.proveedores pr where pr.codigo = codigo) then
        mensaje := format('El código %s ya es de otro proveedor.', codigo);
      elsif codigo is not null and (v_codigos ->> codigo)::integer > 1 then
        mensaje := format('El código %s está en más de una fila.', codigo);
      else
        estado := 'nuevo';
        mensaje := 'Se agrega como productor.';
      end if;
    end if;
    -- Solo una fila nueva o ya registrada hace «repetidas» a las siguientes con el mismo CI o NIT.
    if estado in ('nuevo', 'existe') and not (v_vistos ? v_doc) then v_vistos := v_vistos || jsonb_build_object(v_doc, fila); end if;

    if estado = 'nuevo' and codigo is null then
      loop
        v_n := v_n + 1;
        v_cod := 'PM-' || lpad(v_n::text, 4, '0');
        exit when not exists (select 1 from public.proveedores pr where pr.codigo = v_cod) and not (v_codigos ? v_cod);
      end loop;
      codigo := v_cod;
    end if;
    return next;
  end loop;
end $$;
revoke all on function public.acopio_filas_productores(jsonb) from public, anon, authenticated;

-- Vista previa: qué pasaría con cada fila (no guarda nada).
create or replace function public.acopio_revisar_productores(p_filas jsonb)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_filas jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_editar_planta(), 'Solo el administrador, gerencia o producción cargan productores.');
  if (select tipo_proveedor_id from public.acopio_configuracion where id) is null then
    raise exception 'Falta elegir el tipo de proveedor de los productores en Acopio → Configuración.';
  end if;
  select coalesce(jsonb_agg(to_jsonb(f) - 'proveedor_id' order by f.fila), '[]') into v_filas from public.acopio_filas_productores(p_filas) f;
  return jsonb_build_object(
    'filas', v_filas,
    'nuevos', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'estado' = 'nuevo'),
    'existen', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'estado' = 'existe'),
    'agregan_tipo', (select count(*) from jsonb_array_elements(v_filas) x where (x ->> 'agrega_tipo')::boolean),
    'repetidos', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'estado' = 'repetido'),
    'errores', (select count(*) from jsonb_array_elements(v_filas) x where x ->> 'estado' = 'error'));
end $$;
revoke all on function public.acopio_revisar_productores(jsonb) from public, anon;
grant execute on function public.acopio_revisar_productores(jsonb) to authenticated;

-- Confirmar: vuelve a revisar (otro pudo cargar productores entre la vista previa y la confirmación) y crea solo los
-- nuevos, con el tipo de productores de la configuración. A un proveedor ya registrado de otro tipo solo se le agrega
-- el tipo de los productores. Los demás que ya existen, los repetidos y los con error no se tocan.
create or replace function public.acopio_importar_productores(p_filas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_tipo uuid;
  v_filas jsonb := '[]';
  v_creados integer := 0;
  v_tipos integer := 0;
  v_id uuid;
  f record;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_editar_planta(), 'Solo el administrador, gerencia o producción cargan productores.');
  select tipo_proveedor_id into v_tipo from public.acopio_configuracion where id;
  if v_tipo is null then
    raise exception 'Falta elegir el tipo de proveedor de los productores en Acopio → Configuración.';
  end if;
  if not exists (select 1 from public.tipos_proveedor where id = v_tipo and activo) then
    raise exception 'El tipo de proveedor de los productores está inactivo: actívelo en Catálogos → Planta → Proveedores.';
  end if;
  -- Dos cargas a la vez no crean el mismo productor dos veces.
  lock table public.proveedores in share row exclusive mode;
  for f in select * from public.acopio_filas_productores(p_filas) x order by x.fila loop
    if f.estado = 'nuevo' then
      insert into public.proveedores (codigo, nombre, documento, zona, municipio, telefono)
      values (f.codigo, f.nombre, f.documento, f.zona, f.municipio, f.telefono)
      returning id into v_id;
      insert into public.proveedores_tipos (proveedor_id, tipo_id) values (v_id, v_tipo);
      v_creados := v_creados + 1;
    elsif f.estado = 'existe' and f.agrega_tipo then
      insert into public.proveedores_tipos (proveedor_id, tipo_id) values (f.proveedor_id, v_tipo) on conflict do nothing;
      v_tipos := v_tipos + 1;
    end if;
    v_filas := v_filas || jsonb_build_object('fila', f.fila, 'codigo', f.codigo, 'nombre', f.nombre, 'documento', f.documento,
      'zona', f.zona, 'municipio', f.municipio, 'telefono', f.telefono, 'agrega_tipo', f.agrega_tipo,
      'estado', case when f.estado = 'nuevo' then 'creado' else f.estado end,
      'mensaje', case when f.estado = 'nuevo' then 'Creado.'
                      when f.agrega_tipo then replace(f.mensaje, 'Se le agrega el tipo', 'Se le agregó el tipo')
                      else f.mensaje end);
  end loop;
  return jsonb_build_object('creados', v_creados, 'tipos_agregados', v_tipos, 'filas', v_filas);
end $$;
revoke all on function public.acopio_importar_productores(jsonb) from public, anon;
grant execute on function public.acopio_importar_productores(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Boleta de acopio
-- ---------------------------------------------------------------------------
create table public.boletas_acopio (
  id             uuid primary key default gen_random_uuid(),
  numero         integer not null unique check (numero between 1 and 99999999),
  fecha          date not null,
  proveedor_id   uuid not null references public.proveedores (id) on delete restrict,
  producto_id    uuid not null references public.productos (id) on delete restrict,
  sacos          integer not null check (sacos between 1 and 100000),
  bruto_kg       numeric(10, 1) not null check (bruto_kg > 0 and bruto_kg <= 75000),
  tara_saco_kg   numeric(6, 3) not null check (tara_saco_kg between 0 and 5),
  tara_saco_config_kg numeric(6, 3) not null check (tara_saco_config_kg between 0 and 5),
  tara_kg        numeric(10, 1) not null check (tara_kg >= 0),
  neto_kg        numeric(10, 1) generated always as (bruto_kg - tara_kg) stored,
  placa          text check (placa is null or length(placa) between 2 and 15),
  observaciones  text check (observaciones is null or length(observaciones) <= 300),
  registrado_por uuid references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now(),
  anulada_en     timestamptz,
  anulada_por    uuid references public.usuarios (id) on delete set null,
  anulada_motivo text check (anulada_motivo is null or length(anulada_motivo) between 5 and 300),
  constraint boletas_acopio_tara check (tara_kg < bruto_kg),
  constraint boletas_acopio_anulada check ((anulada_en is null) = (anulada_motivo is null))
);
comment on table public.boletas_acopio is
  'Boleta de acopio: una por entrega de un productor (sacos pesados en la báscula de plataforma). bruto = suma de las pesadas; tara = sacos × peso de un saco vacío; neto = bruto − tara. tara_saco_config_kg = el peso de un saco vacío de la configuración en ese momento (si difiere de tara_saco_kg, lo cambió el administrador o gerencia). Se registra con registrar_boleta_acopio() y se anula con anular_boleta_acopio().';
create index boletas_acopio_fecha_idx on public.boletas_acopio (fecha desc, numero desc);
create index boletas_acopio_proveedor_idx on public.boletas_acopio (proveedor_id, fecha desc);

create table public.pesadas_boleta_acopio (
  boleta_id uuid not null references public.boletas_acopio (id) on delete cascade,
  numero    smallint not null check (numero between 1 and 200),
  bruto_kg  numeric(10, 1) not null check (bruto_kg > 0 and bruto_kg <= 75000),
  sacos     integer not null check (sacos between 1 and 10000),
  primary key (boleta_id, numero)
);
comment on table public.pesadas_boleta_acopio is 'Pesadas de una boleta de acopio en la báscula de plataforma (sacos y kg de cada una).';

alter table public.boletas_acopio enable row level security;
alter table public.pesadas_boleta_acopio enable row level security;
create policy boletas_acopio_leer on public.boletas_acopio
  for select to authenticated using (public.ve_acopio());
create policy pesadas_boleta_acopio_leer on public.pesadas_boleta_acopio
  for select to authenticated using (public.ve_acopio());
revoke all on public.boletas_acopio, public.pesadas_boleta_acopio from anon;
revoke insert, update, delete, truncate on public.boletas_acopio, public.pesadas_boleta_acopio from authenticated;

-- p_datos: {id? (lo arma la pantalla; si llega dos veces se devuelve la misma boleta), proveedor_id, producto_id?
--   (vacío = el de la configuración), fecha? (vacío = hoy en La Paz), pesadas: [{bruto_kg, sacos}],
--   tara_saco_kg? (vacío = el de la configuración; distinto de la configuración solo administrador o gerencia),
--   placa?, observaciones?}
-- Los pesos llegan tal como se escribieron: se redondean aquí, cada pesada a 0,1 kg (hacia arriba desde ,05).
-- Devuelve {id, numero} (y repetida: true si ya estaba registrada).
create or replace function public.registrar_boleta_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_id uuid;
  v_previa jsonb;
  c public.acopio_configuracion;
  v_proveedor uuid;
  v_producto uuid;
  v_fecha date;
  v_pesadas jsonb := p_datos -> 'pesadas';
  v_bruto numeric := 0;
  v_sacos integer := 0;
  v_b numeric;
  v_s numeric;
  v_tara_saco numeric;
  v_tara numeric;
  v_numero integer;
  v_placa text;
  v_obs text;
  v_nombre_tipo text;
  e jsonb;
  k bigint;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.puede_registrar_recepcion(),
    'Las boletas de acopio las registran recepción (almacén), producción o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos de la boleta.'; end if;
  v_id := public.acopio_uuid(p_datos ->> 'id', 'El identificador de la boleta no es válido.');

  -- Una boleta a la vez: el número sale de la configuración sin huecos ni repetidos.
  select * into c from public.acopio_configuracion where id for update;

  -- Ya registrada (doble toque o reintento): se mira después del bloqueo, así dos envíos a la vez no chocan.
  if v_id is not null then
    select jsonb_build_object('id', b.id, 'numero', b.numero, 'repetida', true) into v_previa from public.boletas_acopio b where b.id = v_id;
    if v_previa is not null then return v_previa; end if;
  end if;

  -- Productor
  v_proveedor := public.acopio_uuid(p_datos ->> 'proveedor_id', 'Elija el productor.');
  if v_proveedor is null then raise exception 'Elija el productor.'; end if;
  if not exists (select 1 from public.proveedores where id = v_proveedor and activo) then
    raise exception 'El productor no existe o está inactivo.';
  end if;
  if c.tipo_proveedor_id is null then
    raise exception 'Falta elegir el tipo de proveedor de los productores en Acopio → Configuración.';
  end if;
  if not exists (select 1 from public.proveedores_tipos where proveedor_id = v_proveedor and tipo_id = c.tipo_proveedor_id) then
    select nombre into v_nombre_tipo from public.tipos_proveedor where id = c.tipo_proveedor_id;
    raise exception 'El proveedor elegido no es del tipo «%». Márquelo en Catálogos → Planta → Proveedores.', v_nombre_tipo;
  end if;

  -- Producto
  v_producto := coalesce(public.acopio_uuid(p_datos ->> 'producto_id', 'Elija el producto.'), c.producto_id);
  if v_producto is null then raise exception 'Elija el producto (o configúrelo en Acopio → Configuración).'; end if;
  if not exists (select 1 from public.productos where id = v_producto and activo and tipo_material = 'materia_prima') then
    raise exception 'El producto de la boleta debe ser una materia prima activa.';
  end if;

  -- Fecha
  begin
    v_fecha := coalesce(nullif(btrim(p_datos ->> 'fecha'), '')::date, v_hoy);
  exception when others then
    raise exception 'La fecha de la boleta no es válida.';
  end;
  if v_fecha > v_hoy then raise exception 'La fecha de la boleta no puede ser posterior a hoy.'; end if;
  if v_fecha < v_hoy - 30 then raise exception 'La fecha de la boleta es de hace más de 30 días: revísela.'; end if;

  -- Pesadas
  if v_pesadas is null or jsonb_typeof(v_pesadas) <> 'array' or jsonb_array_length(v_pesadas) = 0 then
    raise exception 'Escriba al menos una pesada de la báscula de plataforma.';
  end if;
  if jsonb_array_length(v_pesadas) > 200 then raise exception 'Una boleta lleva hasta 200 pesadas.'; end if;
  for e, k in select x, n from jsonb_array_elements(v_pesadas) with ordinality as t(x, n) loop
    if jsonb_typeof(e) <> 'object' then raise exception 'La pesada % no es válida.', k; end if;
    v_b := round(public.acopio_numero(e ->> 'bruto_kg', format('Pesada %s: el peso debe ser un número.', k)), 1);
    if v_b is null or v_b <= 0 or v_b > 75000 then
      raise exception 'Pesada %: escriba el peso (mayor que 0 y hasta 75.000 kg).', k;
    end if;
    v_s := public.acopio_numero(e ->> 'sacos', format('Pesada %s: los sacos deben ser un número entero.', k));
    if v_s is null or v_s <> trunc(v_s) or v_s < 1 or v_s > 10000 then
      raise exception 'Pesada %: escriba cuántos sacos se pesaron (entero, de 1 a 10.000).', k;
    end if;
    v_bruto := v_bruto + v_b;
    v_sacos := v_sacos + v_s::integer;
  end loop;
  if v_bruto > 75000 then raise exception 'La suma de las pesadas pasa de 75.000 kg: registre otra boleta.'; end if;
  if v_sacos > 100000 then raise exception 'Una boleta lleva hasta 100.000 sacos (esta suma %): registre otra boleta.', v_sacos; end if;

  -- Tara de sacos: la de la configuración. Solo el administrador o gerencia usan otro peso de saco vacío.
  if c.tara_saco_kg is null then
    raise exception 'Falta el peso de un saco vacío en Acopio → Configuración.';
  end if;
  v_tara_saco := public.acopio_numero(p_datos ->> 'tara_saco_kg', 'El peso de un saco vacío debe ser un número.');
  if v_tara_saco is not null and (v_tara_saco < 0 or v_tara_saco > 5) then raise exception 'El peso de un saco vacío va de 0 a 5 kg.'; end if;
  v_tara_saco := coalesce(round(v_tara_saco, 3), c.tara_saco_kg);
  if v_tara_saco <> c.tara_saco_kg and not public.acopio_cambia_tara() then
    raise exception 'Solo el administrador o gerencia usan un peso de saco vacío distinto del de la configuración (% kg).', c.tara_saco_kg
      using errcode = '42501';
  end if;
  v_tara := round(v_sacos * v_tara_saco, 1);
  if v_tara >= v_bruto then
    raise exception 'La tara de los sacos (% kg) no puede ser igual o mayor que el peso bruto (% kg).', v_tara, v_bruto;
  end if;

  v_placa := nullif(upper(regexp_replace(btrim(coalesce(p_datos ->> 'placa', '')), '\s+', '', 'g')), '');
  if v_placa is not null and length(v_placa) not between 2 and 15 then raise exception 'La placa va de 2 a 15 caracteres.'; end if;
  v_obs := nullif(btrim(p_datos ->> 'observaciones'), '');
  if length(v_obs) > 300 then raise exception 'Las observaciones van hasta 300 caracteres.'; end if;

  v_numero := greatest(c.siguiente_numero, coalesce((select max(numero) from public.boletas_acopio), 0) + 1);
  insert into public.boletas_acopio (id, numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg,
                                     tara_kg, placa, observaciones, registrado_por)
  values (coalesce(v_id, gen_random_uuid()), v_numero, v_fecha, v_proveedor, v_producto, v_sacos, v_bruto, v_tara_saco, c.tara_saco_kg,
          v_tara, v_placa, v_obs, auth.uid())
  returning id into v_id;
  insert into public.pesadas_boleta_acopio (boleta_id, numero, bruto_kg, sacos)
  select v_id, n, round((x ->> 'bruto_kg')::numeric, 1), (x ->> 'sacos')::numeric::integer
    from jsonb_array_elements(v_pesadas) with ordinality as t(x, n);
  update public.acopio_configuracion set siguiente_numero = v_numero + 1 where id;
  return jsonb_build_object('id', v_id, 'numero', v_numero);
end $$;
revoke all on function public.registrar_boleta_acopio(jsonb) from public, anon;
grant execute on function public.registrar_boleta_acopio(jsonb) to authenticated;

-- Anular con motivo (gerencia o administrador). La boleta queda con su número; no se borra ni se reutiliza.
create or replace function public.anular_boleta_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(btrim(p_motivo), '');
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia'),
    'Solo gerencia o el administrador anulan una boleta de acopio.');
  if v_motivo is null or length(v_motivo) < 5 then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 caracteres.'; end if;
  update public.boletas_acopio
     set anulada_en = now(), anulada_por = auth.uid(), anulada_motivo = v_motivo
   where id = p_id and anulada_en is null;
  if not found then
    if exists (select 1 from public.boletas_acopio where id = p_id) then
      raise exception 'La boleta ya está anulada.';
    end if;
    raise exception 'La boleta no existe.';
  end if;
end $$;
revoke all on function public.anular_boleta_acopio(uuid, text) from public, anon;
grant execute on function public.anular_boleta_acopio(uuid, text) to authenticated;
