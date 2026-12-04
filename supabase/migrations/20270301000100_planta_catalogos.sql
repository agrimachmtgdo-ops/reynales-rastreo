-- =============================================================================
-- Control de producción · Fase 1a: catálogos de planta
--   * productos: tipo de material y alérgeno.
--   * productores, líneas, etapas, equipos, silos, motivos de merma y parada, turnos.
--   * guardar_catalogo_planta(): única vía de escritura (administrador, gerencia, producción).
-- Valores iniciales: la propuesta del levantamiento de la Fase 0 (se corrigen en pantalla).
-- Reversión: supabase/revertir/20270301000100_planta_catalogos.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Productos: qué clase de material es y si contiene alérgeno
-- ---------------------------------------------------------------------------
alter table public.productos
  add column tipo_material text not null default 'terminado'
    check (tipo_material in ('materia_prima', 'en_proceso', 'subproducto', 'aditivo', 'terminado', 'merma')),
  add column alergeno text not null default 'ninguno'
    check (alergeno in ('ninguno', 'mani', 'sesamo'));

-- ---------------------------------------------------------------------------
-- Quién edita los catálogos de planta
-- ---------------------------------------------------------------------------
create or replace function public.puede_editar_planta()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
      or public.tiene_perfil('gerencia') or public.tiene_perfil('produccion')
$$;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
create table public.productores (
  id          uuid primary key default gen_random_uuid(),
  codigo      text not null unique check (codigo ~ '^[A-Z0-9][A-Z0-9-]{0,19}$'),
  nombre      text not null check (length(btrim(nombre)) between 2 and 120),
  documento   text check (documento is null or length(btrim(documento)) between 3 and 30),
  zona        text check (zona is null or length(btrim(zona)) between 2 and 80),
  telefono    text check (telefono is null or telefono ~ '^\+?[0-9 ]{6,20}$'),
  activo      boolean not null default true,
  creado_en   timestamptz not null default now()
);

create table public.lineas_planta (
  id        uuid primary key default gen_random_uuid(),
  codigo    text not null unique check (codigo ~ '^[a-z_]{2,30}$'),
  nombre    text not null unique check (length(btrim(nombre)) between 2 and 60),
  orden     integer not null default 0,
  activo    boolean not null default true,
  creado_en timestamptz not null default now()
);

create table public.etapas_planta (
  id             uuid primary key default gen_random_uuid(),
  linea_id       uuid not null references public.lineas_planta (id) on delete restrict,
  orden          integer not null check (orden between 1 and 50),
  nombre         text not null check (length(btrim(nombre)) between 2 and 60),
  medicion       text not null default 'estimado' check (medicion in ('pesado', 'calculado', 'estimado')),
  tolerancia_pct numeric(5, 2) check (tolerancia_pct is null or tolerancia_pct between 0 and 20),
  activo         boolean not null default true,
  creado_en      timestamptz not null default now(),
  unique (linea_id, nombre)
);

create table public.equipos_planta (
  id              uuid primary key default gen_random_uuid(),
  linea_id        uuid not null references public.lineas_planta (id) on delete restrict,
  etapa_id        uuid references public.etapas_planta (id) on delete set null,
  nombre          text not null check (length(btrim(nombre)) between 2 and 60),
  capacidad_kg_h  numeric(10, 1) check (capacidad_kg_h is null or capacidad_kg_h between 1 and 1000000),
  medidor_energia boolean not null default false,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now(),
  unique (linea_id, nombre)
);

create table public.silos (
  id              uuid primary key default gen_random_uuid(),
  codigo          text not null unique check (codigo ~ '^[A-Z0-9][A-Z0-9-]{0,19}$'),
  nombre          text check (nombre is null or length(btrim(nombre)) between 2 and 60),
  tipo            text not null default 'silo' check (tipo in ('silo', 'almacen', 'tolva')),
  capacidad_kg    numeric(12, 1) check (capacidad_kg is null or capacidad_kg between 1 and 50000000),
  producto_id     uuid references public.productos (id) on delete set null,
  admite_alergeno boolean not null default false,
  activo          boolean not null default true,
  creado_en       timestamptz not null default now()
);

create table public.motivos_planta (
  id        uuid primary key default gen_random_uuid(),
  tipo      text not null check (tipo in ('merma', 'parada')),
  nombre    text not null check (length(btrim(nombre)) between 2 and 60),
  destino   text check (destino is null or destino in ('descarte', 'alimento_animal', 'reproceso', 'harina')),
  orden     integer not null default 0,
  activo    boolean not null default true,
  creado_en timestamptz not null default now(),
  unique (tipo, nombre),
  constraint motivos_planta_destino check (tipo = 'merma' or destino is null)
);

create table public.turnos_plantilla (
  id          uuid primary key default gen_random_uuid(),
  nombre      text not null unique check (length(btrim(nombre)) between 2 and 30),
  hora_inicio time not null,
  hora_fin    time not null,
  orden       integer not null default 0,
  activo      boolean not null default true,
  creado_en   timestamptz not null default now(),
  constraint turnos_plantilla_horas check (hora_inicio <> hora_fin)
);

-- ---------------------------------------------------------------------------
-- Seguridad: todo el personal lee; nadie escribe directo (solo por la función)
-- ---------------------------------------------------------------------------
alter table public.productores      enable row level security;
alter table public.lineas_planta    enable row level security;
alter table public.etapas_planta    enable row level security;
alter table public.equipos_planta   enable row level security;
alter table public.silos            enable row level security;
alter table public.motivos_planta   enable row level security;
alter table public.turnos_plantilla enable row level security;
create policy productores_leer      on public.productores      for select to authenticated using (public.es_personal());
create policy lineas_planta_leer    on public.lineas_planta    for select to authenticated using (public.es_personal());
create policy etapas_planta_leer    on public.etapas_planta    for select to authenticated using (public.es_personal());
create policy equipos_planta_leer   on public.equipos_planta   for select to authenticated using (public.es_personal());
create policy silos_leer            on public.silos            for select to authenticated using (public.es_personal());
create policy motivos_planta_leer   on public.motivos_planta   for select to authenticated using (public.es_personal());
create policy turnos_plantilla_leer on public.turnos_plantilla for select to authenticated using (public.es_personal());
revoke all on public.productores, public.lineas_planta, public.etapas_planta, public.equipos_planta,
  public.silos, public.motivos_planta, public.turnos_plantilla from anon;
revoke insert, update, delete on public.productores, public.lineas_planta, public.etapas_planta, public.equipos_planta,
  public.silos, public.motivos_planta, public.turnos_plantilla from authenticated;

-- ---------------------------------------------------------------------------
-- Guardar (crear o corregir) un registro de un catálogo de planta.
-- p_tabla: productores | lineas_planta | etapas_planta | equipos_planta | silos | motivos_planta | turnos_plantilla
-- p_id: null = nuevo. p_datos: solo las columnas que se cambian.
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

revoke execute on function public.puede_editar_planta(), public.guardar_catalogo_planta(text, uuid, jsonb) from public, anon;
grant execute on function public.puede_editar_planta(), public.guardar_catalogo_planta(text, uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- Valores iniciales (propuesta del levantamiento; se corrigen en Catálogos → Planta)
-- ---------------------------------------------------------------------------
insert into public.lineas_planta (codigo, nombre, orden) values
  ('harina', 'Harina integral', 1),
  ('leche', 'Soya para leche', 2);

insert into public.etapas_planta (linea_id, orden, nombre, medicion, tolerancia_pct)
select l.id, e.orden, e.nombre, e.medicion, e.tol
  from public.lineas_planta l
  join (values
    ('harina', 1, 'Recepción', 'pesado', 0.5),
    ('harina', 2, 'Prelimpieza', 'estimado', 3),
    ('harina', 3, 'Limpieza', 'estimado', 3),
    ('harina', 4, 'Molienda', 'estimado', 3),
    ('harina', 5, 'Extrusado', 'calculado', 2),
    ('harina', 6, 'Enfriado y mezcla', 'calculado', 2),
    ('harina', 7, 'Silos', 'estimado', 3),
    ('harina', 8, 'Envasado y costurado', 'pesado', 0.5),
    ('leche', 1, 'Recepción', 'pesado', 0.5),
    ('leche', 2, 'Limpieza', 'estimado', 3),
    ('leche', 3, 'Selección por densidad', 'estimado', 3),
    ('leche', 4, 'Selección electrónica', 'estimado', 3),
    ('leche', 5, 'Calibrado', 'estimado', 3),
    ('leche', 6, 'Envasado de clases', 'pesado', 0.5)
  ) as e(linea, orden, nombre, medicion, tol) on e.linea = l.codigo;

insert into public.motivos_planta (tipo, nombre, destino, orden) values
  ('merma', 'Tierra, piedras y palos', 'descarte', 1),
  ('merma', 'Polvo', 'descarte', 2),
  ('merma', 'Grano quebrado no apto', 'alimento_animal', 3),
  ('merma', 'Purga de arranque o parada', 'reproceso', 4),
  ('merma', 'Barrido limpio', 'reproceso', 5),
  ('merma', 'Barrido sucio', 'descarte', 6),
  ('merma', 'Sacos rotos', 'reproceso', 7),
  ('merma', 'Otro', null, 99),
  ('parada', 'Falta de materia prima', null, 1),
  ('parada', 'Falla mecánica', null, 2),
  ('parada', 'Falla eléctrica', null, 3),
  ('parada', 'Corte de energía', null, 4),
  ('parada', 'Limpieza', null, 5),
  ('parada', 'Cambio de fórmula', null, 6),
  ('parada', 'Cambio de clase o mallas', null, 7),
  ('parada', 'Mantenimiento programado', null, 8),
  ('parada', 'Falta de personal', null, 9),
  ('parada', 'Falta de sacos o hilo', null, 10),
  ('parada', 'Silo lleno', null, 11),
  ('parada', 'Otro', null, 99);

insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values
  ('Mañana', '06:00', '14:00', 1),
  ('Tarde', '14:00', '22:00', 2),
  ('Noche', '22:00', '06:00', 3);

