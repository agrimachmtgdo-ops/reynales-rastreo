-- =============================================================================
-- Precios → Mercado · M1: datos de importación de la SUNAT (Perú)
-- (plan aprobado por Ronald el 2026-12-04, M1 ajustado).
--
--   * La SUNAT publica cada semana dos archivos en Aduanet:
--       ma<DDDDMMAA>.zip  declaraciones por serie (importador, origen, descripción, FOB, flete, seguro, kilos)
--       mb<DDDDMMAA>.zip  ítems (proveedor, nombre comercial, marca, cantidad, FOB unitario, Incoterm)
--     Solo quedan publicados unas 8 semanas: la serie crece desde que empieza la lectura.
--   * La función de Supabase «mercado-sunat» los lee cada martes y guarda solo las subpartidas
--     vigiladas (1208.10 harina de soya y 1201.90 soya en grano) de la aduana de Desaguadero (262).
--   * Lo ven administración, gerencia y comercial. Solo la función escribe.
--   * Carga inicial: una tarea temporal llama a la función cada 10 minutos hasta leer las
--     semanas publicadas y se borra sola.
-- Reversión: supabase/revertir/20270405000100_mercado_sunat.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1. Quién ve el mercado.
-- ---------------------------------------------------------------------------
create or replace function public.puede_ver_mercado()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
      or public.es_comercial()
$$;
comment on function public.puede_ver_mercado() is 'Administración, gerencia y comercial (decisión 4 del plan de mercado).';

-- ---------------------------------------------------------------------------
-- 2. Qué se vigila.
-- ---------------------------------------------------------------------------
create table public.mercado_subpartidas (
  subpartida text primary key check (subpartida ~ '^[0-9]{10}$'),
  nombre     text not null check (length(trim(nombre)) between 2 and 80),
  activa     boolean not null default true,
  orden      smallint not null default 0,
  creado_en  timestamptz not null default now()
);
comment on table public.mercado_subpartidas is 'Subpartidas nacionales (NANDINA, 10 dígitos) que se guardan de los archivos de la SUNAT.';
insert into public.mercado_subpartidas (subpartida, nombre, orden) values
  ('1208100000', 'Harina de soya', 1),
  ('1201900000', 'Soya en grano', 2);

-- Aduanas que se guardan (decisión de Ronald: solo Desaguadero).
insert into public.configuracion (clave, valor, actualizado_en)
values ('mercado_aduanas', '["262"]'::jsonb, now())
on conflict (clave) do nothing;

-- ---------------------------------------------------------------------------
-- 3. Declaraciones (una fila por serie) — archivo «ma».
-- ---------------------------------------------------------------------------
create table public.mercado_importaciones (
  id               bigint generated always as identity primary key,
  aduana           text not null,
  anio             text not null,
  numero           text not null,
  serie            integer not null,
  fecha_numeracion date,
  fecha_llegada    date,
  fecha_embarque   date,
  importador_ruc   text,
  importador       text,
  pais_origen      text,
  pais_adquisicion text,
  puerto_embarque  text,
  via_transporte   text,
  subpartida       text not null,
  desc_comercial   text,
  desc_material    text,
  desc_uso         text,
  desc_forma       text,
  desc_otros       text,
  fob_usd          numeric(16, 3),
  flete_usd        numeric(14, 3),
  seguro_usd       numeric(14, 3),
  cif_usd          numeric(16, 3) generated always as (coalesce(fob_usd, 0) + coalesce(flete_usd, 0) + coalesce(seguro_usd, 0)) stored,
  peso_neto_kg     numeric(16, 3),
  peso_bruto_kg    numeric(16, 3),
  cantidad         numeric(16, 3),
  unidad           text,
  bultos           numeric(14, 0),
  archivo          text not null,
  cargado_en       timestamptz not null default now(),
  unique (aduana, anio, numero, serie)
);
comment on table public.mercado_importaciones is
  'Importaciones de Perú leídas de los archivos semanales de la SUNAT (ma*.zip), solo subpartidas vigiladas y aduanas elegidas. Montos en USD.';
create index mercado_importaciones_fecha on public.mercado_importaciones (fecha_numeracion desc);
create index mercado_importaciones_sub on public.mercado_importaciones (subpartida, fecha_numeracion desc);

-- ---------------------------------------------------------------------------
-- 4. Ítems de cada declaración — archivo «mb».
-- ---------------------------------------------------------------------------
create table public.mercado_items (
  id               bigint generated always as identity primary key,
  aduana           text not null,
  anio             text not null,
  numero           text not null,
  sec_proveedor    integer not null,
  sec_factura      integer not null,
  item             text not null,
  fecha_numeracion date,
  proveedor_codigo text,
  proveedor        text,
  subpartida       text not null,
  fob_item_usd     numeric(18, 6),
  nombre_comercial text,
  marca            text,
  modelo           text,
  cantidad         numeric(18, 6),
  unidad           text,
  caracteristicas  text,
  pais_origen      text,
  estado           text,
  fob_unitario_usd numeric(18, 6),
  incoterm         text,
  lugar_entrega    text,
  archivo          text not null,
  cargado_en       timestamptz not null default now(),
  unique (aduana, anio, numero, sec_proveedor, sec_factura, item)
);
comment on table public.mercado_items is
  'Ítems de las declaraciones (mb*.zip): proveedor, marca, cantidad, FOB unitario e Incoterm. Se une con mercado_importaciones por aduana, año y número.';
create index mercado_items_declaracion on public.mercado_items (aduana, anio, numero);

-- ---------------------------------------------------------------------------
-- 5. Bitácora de lecturas (un renglón por archivo leído o intento fallido).
-- ---------------------------------------------------------------------------
create table public.mercado_lecturas (
  id               bigint generated always as identity primary key,
  leido_en         timestamptz not null default now(),
  semana           text,
  archivo          text,
  tipo             text check (tipo is null or tipo in ('ma', 'mb')),
  ok               boolean not null,
  lineas_leidas    integer not null default 0,
  lineas_guardadas integer not null default 0,
  ms               integer,
  mensaje          text
);
create index mercado_lecturas_leido on public.mercado_lecturas (leido_en desc);
create index mercado_lecturas_archivo on public.mercado_lecturas (archivo) where ok;
comment on table public.mercado_lecturas is 'Cada lectura de un archivo de la SUNAT (bien o mal). Un archivo con una lectura correcta no se vuelve a leer.';

-- ---------------------------------------------------------------------------
-- 6. Permisos: leer administración, gerencia y comercial; escribir solo la función.
-- ---------------------------------------------------------------------------
alter table public.mercado_subpartidas   enable row level security;
alter table public.mercado_importaciones enable row level security;
alter table public.mercado_items         enable row level security;
alter table public.mercado_lecturas      enable row level security;
create policy mercado_subpartidas_leer   on public.mercado_subpartidas   for select to authenticated using (public.puede_ver_mercado());
create policy mercado_importaciones_leer on public.mercado_importaciones for select to authenticated using (public.puede_ver_mercado());
create policy mercado_items_leer         on public.mercado_items         for select to authenticated using (public.puede_ver_mercado());
create policy mercado_lecturas_leer      on public.mercado_lecturas      for select to authenticated using (public.puede_ver_mercado());
revoke all on public.mercado_subpartidas, public.mercado_importaciones, public.mercado_items, public.mercado_lecturas from anon;
revoke insert, update, delete, truncate on public.mercado_subpartidas, public.mercado_importaciones, public.mercado_items, public.mercado_lecturas from authenticated;
grant select on public.mercado_subpartidas, public.mercado_importaciones, public.mercado_items, public.mercado_lecturas to authenticated;
grant select, insert, update, delete on public.mercado_subpartidas, public.mercado_importaciones, public.mercado_items, public.mercado_lecturas to service_role;

-- ---------------------------------------------------------------------------
-- 7. Lo que usa la función (clave de servicio).
-- ---------------------------------------------------------------------------
/** Qué leer: subpartidas activas, aduanas y archivos ya leídos bien. */
create or replace function public.mercado_parametros()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'subpartidas', coalesce((select jsonb_agg(subpartida order by orden) from public.mercado_subpartidas where activa), '[]'::jsonb),
    'aduanas', coalesce((select valor from public.configuracion where clave = 'mercado_aduanas'), '["262"]'::jsonb),
    'leidos', coalesce((select jsonb_agg(distinct archivo) from public.mercado_lecturas where ok and archivo is not null), '[]'::jsonb)
  )
$$;

/** Guarda un lote de declaraciones (p_filas: lista de objetos con las columnas de mercado_importaciones). */
create or replace function public.mercado_guardar_importaciones(p_archivo text, p_filas jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare v integer;
begin
  if jsonb_typeof(p_filas) is distinct from 'array' then raise exception 'p_filas debe ser una lista.'; end if;
  insert into public.mercado_importaciones (
    aduana, anio, numero, serie, fecha_numeracion, fecha_llegada, fecha_embarque, importador_ruc, importador,
    pais_origen, pais_adquisicion, puerto_embarque, via_transporte, subpartida, desc_comercial, desc_material,
    desc_uso, desc_forma, desc_otros, fob_usd, flete_usd, seguro_usd, peso_neto_kg, peso_bruto_kg, cantidad,
    unidad, bultos, archivo)
  select f.aduana, f.anio, f.numero, f.serie, f.fecha_numeracion, f.fecha_llegada, f.fecha_embarque, f.importador_ruc,
         f.importador, f.pais_origen, f.pais_adquisicion, f.puerto_embarque, f.via_transporte, f.subpartida,
         f.desc_comercial, f.desc_material, f.desc_uso, f.desc_forma, f.desc_otros, f.fob_usd, f.flete_usd,
         f.seguro_usd, f.peso_neto_kg, f.peso_bruto_kg, f.cantidad, f.unidad, f.bultos, p_archivo
    from jsonb_to_recordset(p_filas) as f(
      aduana text, anio text, numero text, serie integer, fecha_numeracion date, fecha_llegada date, fecha_embarque date,
      importador_ruc text, importador text, pais_origen text, pais_adquisicion text, puerto_embarque text,
      via_transporte text, subpartida text, desc_comercial text, desc_material text, desc_uso text, desc_forma text,
      desc_otros text, fob_usd numeric, flete_usd numeric, seguro_usd numeric, peso_neto_kg numeric,
      peso_bruto_kg numeric, cantidad numeric, unidad text, bultos numeric)
  on conflict (aduana, anio, numero, serie) do update set
    fecha_numeracion = excluded.fecha_numeracion, fecha_llegada = excluded.fecha_llegada,
    fecha_embarque = excluded.fecha_embarque, importador_ruc = excluded.importador_ruc, importador = excluded.importador,
    pais_origen = excluded.pais_origen, pais_adquisicion = excluded.pais_adquisicion,
    puerto_embarque = excluded.puerto_embarque, via_transporte = excluded.via_transporte,
    subpartida = excluded.subpartida, desc_comercial = excluded.desc_comercial, desc_material = excluded.desc_material,
    desc_uso = excluded.desc_uso, desc_forma = excluded.desc_forma, desc_otros = excluded.desc_otros,
    fob_usd = excluded.fob_usd, flete_usd = excluded.flete_usd, seguro_usd = excluded.seguro_usd,
    peso_neto_kg = excluded.peso_neto_kg, peso_bruto_kg = excluded.peso_bruto_kg, cantidad = excluded.cantidad,
    unidad = excluded.unidad, bultos = excluded.bultos, archivo = excluded.archivo, cargado_en = now();
  get diagnostics v = row_count;
  return v;
end $$;

/** Guarda un lote de ítems (p_filas: lista de objetos con las columnas de mercado_items). */
create or replace function public.mercado_guardar_items(p_archivo text, p_filas jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare v integer;
begin
  if jsonb_typeof(p_filas) is distinct from 'array' then raise exception 'p_filas debe ser una lista.'; end if;
  insert into public.mercado_items (
    aduana, anio, numero, sec_proveedor, sec_factura, item, fecha_numeracion, proveedor_codigo, proveedor, subpartida,
    fob_item_usd, nombre_comercial, marca, modelo, cantidad, unidad, caracteristicas, pais_origen, estado,
    fob_unitario_usd, incoterm, lugar_entrega, archivo)
  select f.aduana, f.anio, f.numero, f.sec_proveedor, f.sec_factura, f.item, f.fecha_numeracion, f.proveedor_codigo,
         f.proveedor, f.subpartida, f.fob_item_usd, f.nombre_comercial, f.marca, f.modelo, f.cantidad, f.unidad,
         f.caracteristicas, f.pais_origen, f.estado, f.fob_unitario_usd, f.incoterm, f.lugar_entrega, p_archivo
    from jsonb_to_recordset(p_filas) as f(
      aduana text, anio text, numero text, sec_proveedor integer, sec_factura integer, item text, fecha_numeracion date,
      proveedor_codigo text, proveedor text, subpartida text, fob_item_usd numeric, nombre_comercial text, marca text,
      modelo text, cantidad numeric, unidad text, caracteristicas text, pais_origen text, estado text,
      fob_unitario_usd numeric, incoterm text, lugar_entrega text)
  on conflict (aduana, anio, numero, sec_proveedor, sec_factura, item) do update set
    fecha_numeracion = excluded.fecha_numeracion, proveedor_codigo = excluded.proveedor_codigo,
    proveedor = excluded.proveedor, subpartida = excluded.subpartida, fob_item_usd = excluded.fob_item_usd,
    nombre_comercial = excluded.nombre_comercial, marca = excluded.marca, modelo = excluded.modelo,
    cantidad = excluded.cantidad, unidad = excluded.unidad, caracteristicas = excluded.caracteristicas,
    pais_origen = excluded.pais_origen, estado = excluded.estado, fob_unitario_usd = excluded.fob_unitario_usd,
    incoterm = excluded.incoterm, lugar_entrega = excluded.lugar_entrega, archivo = excluded.archivo, cargado_en = now();
  get diagnostics v = row_count;
  return v;
end $$;

/** Anota una lectura (bien o mal). */
create or replace function public.mercado_registrar_lectura(
  p_semana text, p_archivo text, p_tipo text, p_ok boolean, p_leidas integer, p_guardadas integer, p_ms integer, p_mensaje text)
returns void language sql security definer
set search_path = public as $$
  insert into public.mercado_lecturas (semana, archivo, tipo, ok, lineas_leidas, lineas_guardadas, ms, mensaje)
  values (p_semana, p_archivo, p_tipo, coalesce(p_ok, false), coalesce(p_leidas, 0), coalesce(p_guardadas, 0), p_ms,
          left(p_mensaje, 500));
$$;

/** La carga inicial terminó: se borra la tarea temporal. */
create or replace function public.mercado_terminar_carga_inicial()
returns void language plpgsql security definer
set search_path = public as $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-inicial';
  end if;
end $$;

revoke all on function public.mercado_parametros(), public.mercado_guardar_importaciones(text, jsonb),
  public.mercado_guardar_items(text, jsonb),
  public.mercado_registrar_lectura(text, text, text, boolean, integer, integer, integer, text),
  public.mercado_terminar_carga_inicial()
  from public, anon, authenticated;
grant execute on function public.mercado_parametros(), public.mercado_guardar_importaciones(text, jsonb),
  public.mercado_guardar_items(text, jsonb),
  public.mercado_registrar_lectura(text, text, text, boolean, integer, integer, integer, text),
  public.mercado_terminar_carga_inicial()
  to service_role;
revoke all on function public.puede_ver_mercado() from public, anon;
grant execute on function public.puede_ver_mercado() to authenticated;

-- ---------------------------------------------------------------------------
-- 8. Estado para el panel (aviso en Precios).
--    Alerta si la última lectura falló, o si desde el miércoles no hay un archivo nuevo
--    leído en los últimos 9 días (la SUNAT no publicó o la lectura no corrió).
-- ---------------------------------------------------------------------------
create or replace function public.estado_mercado()
returns jsonb language sql stable security definer
set search_path = public as $$
  with u as (select * from public.mercado_lecturas order by leido_en desc limit 1),
       ok as (select max(leido_en) as en from public.mercado_lecturas where ok),
       hoy as (select (now() at time zone 'America/La_Paz') as ahora)
  select jsonb_build_object(
    'ultima_lectura', (select jsonb_build_object('leido_en', u.leido_en, 'ok', u.ok, 'archivo', u.archivo, 'mensaje', u.mensaje) from u),
    'ultima_lectura_ok', (select en from ok),
    'ultima_semana', (select max(semana) filter (where ok) from public.mercado_lecturas),
    'declaraciones', (select count(*) from public.mercado_importaciones),
    'desde', (select min(fecha_numeracion) from public.mercado_importaciones),
    'hasta', (select max(fecha_numeracion) from public.mercado_importaciones),
    'alerta', coalesce((select not u.ok from u), false)
              or ((select en from ok) is not null
                  and (select extract(isodow from ahora) >= 3 from hoy)
                  and (select en from ok) < now() - interval '9 days')
  )
  where public.puede_ver_mercado()
$$;
revoke all on function public.estado_mercado() from public, anon;
grant execute on function public.estado_mercado() to authenticated;

-- ---------------------------------------------------------------------------
-- 9. Lectura programada: martes 08:00, 12:00 y 18:00 de La Paz (12:00, 16:00 y 22:00 UTC).
--    Carga inicial: cada 10 minutos hasta que la función avise que no quedan semanas.
-- ---------------------------------------------------------------------------
do $cron$
declare
  v_llamada text := $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/mercado-sunat',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        );
      $job$;
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('mercado-sunat', 'mercado-sunat-inicial');
    perform cron.schedule('mercado-sunat', '0 12,16,22 * * 2', v_llamada);
    perform cron.schedule('mercado-sunat-inicial', '*/10 * * * *', v_llamada);
  end if;
end
$cron$;
