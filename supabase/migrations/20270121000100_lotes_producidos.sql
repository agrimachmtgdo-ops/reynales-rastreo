-- =============================================================================
-- Almacén · Fase B1: lotes producidos con saldo e inventario
-- (diseño Fase B v3, aprobado por Ronald el 2026-12-01)
--
--  * Perfil nuevo «produccion»: registra lotes y ve el inventario. Almacén,
--    logística y el administrador también registran (puede_registrar_lotes()).
--  * productos.vida_util_dias: con la fecha de producción da el vencimiento.
--    productos.prefijo_lote: comienzo del número de lote sugerido (ej. HI).
--  * lotes_producidos: cada lote con producto, número, fecha, presentación,
--    cantidad producida, nave, estado de calidad y saldo (sacos y kg).
--    Estado inicial «en_produccion»; el inventario del día de arranque entra
--    como «liberado» (origen inventario_inicial). La liberación con
--    certificado llega en B2; la carga al camión descuenta el saldo en B3.
--  * movimientos_lote: producción, inventario inicial y ajustes con motivo.
--    Solo se agregan (no se editan ni se borran). El saldo es su suma.
--  * Parámetro lotes_aviso_vencimiento_dias (30).
--
-- No borra ni modifica datos existentes. Los camiones y sus lotes (cargas_lote)
-- no cambian. Reversión: supabase/revertir/20270121000100_lotes_producidos.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Perfil «produccion»
-- ---------------------------------------------------------------------------
alter table public.usuarios drop constraint usuarios_perfiles_validos;
alter table public.usuarios add constraint usuarios_perfiles_validos check (
  cardinality(perfiles) > 0
  and perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[]);

create or replace function public.normalizar_perfiles(p_perfiles text[])
returns text[] language sql immutable
set search_path = public as $$
  select coalesce(array_agg(p order by array_position(
           array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[], p)), '{}')
    from (select distinct p from unnest(p_perfiles) p where p is not null) x
$$;

create or replace function public.guardar_personal(p_usuario uuid, p_nombre text, p_perfiles text[], p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_perfiles text[] := public.normalizar_perfiles(p_perfiles);
begin
  if not public.es_administrador() then
    raise exception 'Solo un administrador cambia usuarios.' using errcode = '42501';
  end if;
  if coalesce(trim(p_nombre), '') = '' then
    raise exception 'Escriba el nombre.';
  end if;
  if cardinality(v_perfiles) = 0 then
    raise exception 'Elija al menos un perfil.';
  end if;
  if not v_perfiles <@ array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia']::text[] then
    raise exception 'Elija un perfil válido.';
  end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then
    raise exception 'No existe ese usuario.';
  end if;
  if p_usuario = auth.uid() and (not 'administrador' = any(v_perfiles) or not p_activo) then
    raise exception 'No puede quitarse a sí mismo el perfil de administrador ni desactivarse. Pídaselo a otro administrador.';
  end if;
  update public.usuarios
     set nombre = trim(p_nombre), perfiles = v_perfiles, activo = p_activo
   where id = p_usuario;
  if not exists (select 1 from public.usuarios where 'administrador' = any(perfiles) and activo) then
    raise exception 'Debe quedar al menos un administrador activo.';
  end if;
  -- Un cliente no queda asignado a alguien que ya no es comercial activo.
  if not 'comercial' = any(v_perfiles) or not p_activo then
    update public.clientes set comercial_id = null where comercial_id = p_usuario;
  end if;
end $$;

create or replace function public.puede_registrar_lotes()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.puede_cargar() or public.tiene_perfil('produccion')
$$;

-- ---------------------------------------------------------------------------
-- Producto: vida útil y prefijo del lote
-- ---------------------------------------------------------------------------
alter table public.productos
  add column vida_util_dias integer check (vida_util_dias is null or vida_util_dias between 1 and 3650),
  add column prefijo_lote   text check (prefijo_lote is null or prefijo_lote ~ '^[A-Z]{1,6}$');
comment on column public.productos.vida_util_dias is 'Días desde la producción hasta el vencimiento del lote. NULL = sin vencimiento.';
comment on column public.productos.prefijo_lote is 'Comienzo del número de lote sugerido (ej. HI → HI-0112-01). NULL = iniciales del nombre.';

insert into public.configuracion (clave, valor) values ('lotes_aviso_vencimiento_dias', '30')
  on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- Lotes producidos y sus movimientos
-- ---------------------------------------------------------------------------
create table public.lotes_producidos (
  id                  uuid primary key default gen_random_uuid(),
  producto_id         uuid not null references public.productos (id) on delete restrict,
  codigo              text not null check (codigo ~ '^[A-Z0-9][A-Z0-9./-]{0,39}$'),
  fecha_produccion    date not null,
  vence               date,
  presentacion        text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200', 'granel')),
  nave                text check (nave is null or length(btrim(nave)) between 1 and 40),
  estado              text not null default 'en_produccion'
                        check (estado in ('en_produccion', 'en_analisis', 'liberado', 'retenido')),
  origen              text not null default 'produccion' check (origen in ('produccion', 'inventario_inicial')),
  unidades_producidas integer check (unidades_producidas is null or unidades_producidas between 1 and 200000),
  kg_producidos       numeric(12, 1) not null check (kg_producidos > 0 and kg_producidos <= 5000000),
  saldo_unidades      integer check (saldo_unidades is null or saldo_unidades >= 0),
  saldo_kg            numeric(12, 1) not null default 0 check (saldo_kg >= 0),
  observaciones       text check (observaciones is null or length(observaciones) <= 500),
  registrado_por      uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  constraint lotes_producidos_unidades check ((presentacion = 'granel') = (unidades_producidas is null)),
  unique (producto_id, codigo)
);
create index lotes_producidos_codigo_idx on public.lotes_producidos (codigo text_pattern_ops);
create index lotes_producidos_disponibles_idx on public.lotes_producidos (producto_id, vence) where saldo_kg > 0;
create trigger lotes_producidos_actualizado before update on public.lotes_producidos
  for each row execute function public.tocar_actualizado_en();
comment on table public.lotes_producidos is
  'Lotes producidos en planta con su saldo. Se escriben solo con registrar_lote_producido, corregir_lote_producido y ajustar_lote.';

create table public.movimientos_lote (
  id             uuid primary key default gen_random_uuid(),
  lote_id        uuid not null references public.lotes_producidos (id) on delete cascade,
  tipo           text not null check (tipo in ('produccion', 'inventario_inicial', 'ajuste')),
  motivo_tipo    text check (motivo_tipo is null or motivo_tipo in ('merma', 'rotura', 'conteo', 'muestra', 'reproceso', 'otro')),
  unidades       integer,
  kg             numeric(12, 1) not null check (kg <> 0),
  motivo         text check (motivo is null or length(btrim(motivo)) between 1 and 300),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  constraint movimientos_lote_ajuste check ((tipo = 'ajuste') = (motivo_tipo is not null and motivo is not null))
);
create index movimientos_lote_lote_idx on public.movimientos_lote (lote_id, creado_en);
comment on table public.movimientos_lote is 'Entradas y salidas de cada lote producido. Solo se agregan; el saldo del lote es su suma.';

alter table public.lotes_producidos enable row level security;
alter table public.movimientos_lote enable row level security;
create policy lotes_producidos_leer on public.lotes_producidos for select to authenticated using (public.es_personal());
create policy movimientos_lote_leer on public.movimientos_lote for select to authenticated using (public.es_personal());
revoke all on public.lotes_producidos, public.movimientos_lote from anon;
revoke insert, update, delete on public.lotes_producidos, public.movimientos_lote from authenticated;

-- Saldo = suma de los movimientos.
create or replace function public.trg_saldo_lote()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  update public.lotes_producidos l
     set saldo_kg = coalesce((select sum(kg) from public.movimientos_lote where lote_id = l.id), 0),
         saldo_unidades = case when l.presentacion = 'granel' then null
                               else coalesce((select sum(unidades) from public.movimientos_lote where lote_id = l.id), 0) end
   where l.id = new.lote_id;
  return null;
end $$;
create trigger movimientos_lote_saldo after insert on public.movimientos_lote
  for each row execute function public.trg_saldo_lote();

-- ---------------------------------------------------------------------------
-- Número de lote sugerido: PREFIJO-DDMM-NN (ej. HI-0112-01)
-- ---------------------------------------------------------------------------
create or replace function public.sugerir_codigo_lote(p_producto uuid, p_fecha date)
returns text language plpgsql stable security definer
set search_path = public as $$
declare
  v_prefijo text;
  v_base text;
  n integer := 1;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select coalesce(p.prefijo_lote,
           nullif(upper(left(string_agg(left(w, 1), '' order by o), 6)), ''))
    into v_prefijo
    from public.productos p
    left join lateral unnest(regexp_split_to_array(
           translate(p.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), '[^A-Za-z]+')) with ordinality as t(w, o)
      on length(w) > 2
   where p.id = p_producto
   group by p.prefijo_lote;
  v_prefijo := coalesce(v_prefijo, 'L');
  v_base := v_prefijo || '-' || to_char(coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date), 'DDMM') || '-';
  while exists (select 1 from public.lotes_producidos where producto_id = p_producto and codigo = v_base || lpad(n::text, 2, '0')) loop
    n := n + 1;
  end loop;
  return v_base || lpad(n::text, 2, '0');
end $$;

-- ---------------------------------------------------------------------------
-- Registrar un lote
-- p_datos: {producto_id, codigo?, fecha_produccion?, presentacion, unidades?, kg?,
--           nave?, observaciones?, inicial?}
-- ---------------------------------------------------------------------------
create or replace function public.registrar_lote_producido(p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_producto uuid := nullif(p_datos ->> 'producto_id', '')::uuid;
  v_codigo text := upper(regexp_replace(btrim(coalesce(p_datos ->> 'codigo', '')), '\s+', '', 'g'));
  v_fecha date := coalesce(nullif(p_datos ->> 'fecha_produccion', '')::date, v_hoy);
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer := nullif(p_datos ->> 'unidades', '')::numeric::integer;
  v_kg numeric := nullif(p_datos ->> 'kg', '')::numeric;
  v_inicial boolean := coalesce((p_datos ->> 'inicial')::boolean, false);
  v_vida integer;
  v_id uuid;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador registran lotes.' using errcode = '42501';
  end if;
  select vida_util_dias into v_vida from public.productos where id = v_producto;
  if v_producto is null or not found then raise exception 'Elija el producto del lote.'; end if;
  if v_fecha > v_hoy then raise exception 'La fecha de producción no puede ser futura.'; end if;
  if v_fecha < v_hoy - 1095 then raise exception 'La fecha de producción tiene más de 3 años. Revísela.'; end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Elija la presentación.';
  end if;
  if v_pres = 'granel' then
    v_unid := null;
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg producidos.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se produjeron.'; end if;
    if v_unid > 200000 then raise exception 'La cantidad es demasiado grande. Revísela.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
  end if;
  if v_kg > 5000000 then raise exception 'La cantidad es demasiado grande. Revísela.'; end if;
  if v_codigo = '' then
    v_codigo := public.sugerir_codigo_lote(v_producto, v_fecha);
  elsif v_codigo !~ '^[A-Z0-9][A-Z0-9./-]{0,39}$' then
    raise exception 'El número de lote solo admite letras, números, punto, guion y barra (hasta 40).';
  end if;
  if exists (select 1 from public.lotes_producidos where producto_id = v_producto and codigo = v_codigo) then
    raise exception 'Ya existe el lote % de este producto.', v_codigo;
  end if;

  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen,
                                       unidades_producidas, kg_producidos, observaciones)
  values (v_producto, v_codigo, v_fecha, v_fecha + v_vida, v_pres,
          nullif(btrim(coalesce(p_datos ->> 'nave', '')), ''),
          case when v_inicial then 'liberado' else 'en_produccion' end,
          case when v_inicial then 'inventario_inicial' else 'produccion' end,
          v_unid, v_kg, nullif(btrim(coalesce(p_datos ->> 'observaciones', '')), ''))
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg)
  values (v_id, case when v_inicial then 'inventario_inicial' else 'produccion' end, v_unid, v_kg);
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Corregir número, fecha, nave u observaciones (la cantidad se corrige con un ajuste)
-- ---------------------------------------------------------------------------
create or replace function public.corregir_lote_producido(p_lote uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_codigo text;
  v_fecha date;
  v_vida integer;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador corrigen lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  v_codigo := coalesce(nullif(upper(regexp_replace(btrim(coalesce(p_datos ->> 'codigo', '')), '\s+', '', 'g')), ''), l.codigo);
  v_fecha := coalesce(nullif(p_datos ->> 'fecha_produccion', '')::date, l.fecha_produccion);
  if v_codigo !~ '^[A-Z0-9][A-Z0-9./-]{0,39}$' then
    raise exception 'El número de lote solo admite letras, números, punto, guion y barra (hasta 40).';
  end if;
  if v_codigo <> l.codigo and exists (select 1 from public.lotes_producidos
                                       where producto_id = l.producto_id and codigo = v_codigo) then
    raise exception 'Ya existe el lote % de este producto.', v_codigo;
  end if;
  if v_fecha > v_hoy then raise exception 'La fecha de producción no puede ser futura.'; end if;
  if v_fecha < v_hoy - 1095 then raise exception 'La fecha de producción tiene más de 3 años. Revísela.'; end if;
  select vida_util_dias into v_vida from public.productos where id = l.producto_id;
  update public.lotes_producidos
     set codigo = v_codigo,
         fecha_produccion = v_fecha,
         vence = case when v_fecha <> l.fecha_produccion then v_fecha + v_vida else l.vence end,
         nave = case when p_datos ? 'nave' then nullif(btrim(coalesce(p_datos ->> 'nave', '')), '') else l.nave end,
         observaciones = case when p_datos ? 'observaciones' then nullif(btrim(coalesce(p_datos ->> 'observaciones', '')), '') else l.observaciones end
   where id = p_lote;
end $$;

-- ---------------------------------------------------------------------------
-- Ajuste de inventario con motivo (cantidad con signo: −3 = salen 3 sacos)
-- ---------------------------------------------------------------------------
create or replace function public.ajustar_lote(p_lote uuid, p_cantidad numeric, p_motivo_tipo text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.lotes_producidos;
  v_unid integer;
  v_kg numeric;
begin
  if not public.puede_registrar_lotes() then
    raise exception 'Solo producción, almacén, logística o el administrador ajustan lotes.' using errcode = '42501';
  end if;
  select * into l from public.lotes_producidos where id = p_lote for update;
  if l.id is null then raise exception 'No existe ese lote.'; end if;
  if p_motivo_tipo is null or p_motivo_tipo not in ('merma', 'rotura', 'conteo', 'muestra', 'reproceso', 'otro') then
    raise exception 'Elija el tipo de ajuste.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba el motivo del ajuste (al menos 5 letras).'; end if;
  if p_cantidad is null or p_cantidad = 0 then raise exception 'Escriba la cantidad del ajuste.'; end if;
  if l.presentacion = 'granel' then
    v_kg := round(p_cantidad, 1);
  else
    if p_cantidad <> trunc(p_cantidad) then raise exception 'Escriba sacos o big bags enteros.'; end if;
    v_unid := p_cantidad::integer;
    v_kg := v_unid * public.kg_por_unidad(l.presentacion);
  end if;
  if l.saldo_kg + v_kg < 0 then
    raise exception 'El ajuste dejaría el saldo en negativo (saldo actual: %).',
      case when l.presentacion = 'granel' then l.saldo_kg || ' kg' else l.saldo_unidades || ' unidades' end;
  end if;
  insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, unidades, kg, motivo)
  values (p_lote, 'ajuste', p_motivo_tipo, v_unid, v_kg, btrim(p_motivo));
end $$;

revoke execute on function public.puede_registrar_lotes(), public.trg_saldo_lote(), public.sugerir_codigo_lote(uuid, date),
  public.registrar_lote_producido(jsonb), public.corregir_lote_producido(uuid, jsonb),
  public.ajustar_lote(uuid, numeric, text, text) from public, anon;
revoke execute on function public.trg_saldo_lote() from authenticated;
grant execute on function public.puede_registrar_lotes(), public.sugerir_codigo_lote(uuid, date),
  public.registrar_lote_producido(jsonb), public.corregir_lote_producido(uuid, jsonb),
  public.ajustar_lote(uuid, numeric, text, text) to authenticated;
