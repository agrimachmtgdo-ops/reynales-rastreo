-- Flujo comercial V0: condiciones comerciales y documentos del pedido (plan aprobado por Ronald el 2026-12-03).
--  * Cada pedido puede llevar sus condiciones: precio por tonelada, moneda, tipo de cambio, términos y medio
--    de pago, anticipo, plazo del saldo, seguro y tolerancia de cantidad. Cada cambio deja el valor anterior
--    en un historial.
--  * Documentos del pedido (proforma, contrato, orden de compra, aceptación del cliente u otro) en el
--    almacenamiento privado «comercial», con huella SHA-256, tamaño, fecha y usuario. No se borran: se anulan
--    con motivo.
--  * Ven el precio y los documentos solo el administrador, gerencia y el comercial del cliente (decisión 6).
--    Logística y almacén consultan el pedido sin precio: lo controla la base de datos, no solo la pantalla.
--  * Los cambia quien puede editar pedidos del cliente (administrador o su comercial).
-- No toca datos existentes. Reversión: supabase/revertir/20270210000100_comercial_pedido.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Quién ve el precio de un cliente
-- ---------------------------------------------------------------------------
create or replace function public.puede_ver_precio(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
      or (public.es_comercial() and exists (
            select 1 from public.clientes c
             where c.id = p_cliente and (c.comercial_id is null or c.comercial_id = auth.uid())))
$$;
comment on function public.puede_ver_precio(uuid) is
  'Administrador, gerencia o el comercial del cliente (o cualquier comercial si el cliente no tiene uno asignado).';

-- ---------------------------------------------------------------------------
-- Condiciones comerciales del pedido
-- ---------------------------------------------------------------------------
create table public.condiciones_pedido (
  pedido_id       uuid primary key references public.pedidos (id) on delete cascade,
  precio_t        numeric(12, 2) not null check (precio_t > 0 and precio_t < 100000),
  moneda          text not null default 'USD' check (moneda in ('USD', 'BOB')),
  tipo_cambio     numeric(8, 4) check (tipo_cambio is null or tipo_cambio between 1 and 50),
  terminos_pago   text not null check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos')),
  anticipo_pct    numeric(5, 2) check (anticipo_pct is null or anticipo_pct between 0 and 100),
  saldo_dias      smallint check (saldo_dias is null or saldo_dias between 0 and 365),
  medio_pago      text not null check (medio_pago in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro')),
  seguro          text not null default 'comprador' check (seguro in ('comprador', 'vendedor', 'no_aplica')),
  tolerancia_pct  numeric(4, 2) check (tolerancia_pct is null or tolerancia_pct between 0 and 20),
  nota            text check (nota is null or length(btrim(nota)) between 1 and 500),
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.condiciones_pedido is
  'Precio y condiciones de pago del pedido. Solo las ven administrador, gerencia y el comercial del cliente.';
comment on column public.condiciones_pedido.tipo_cambio is 'Bs por USD del día en que se fijó el precio (referencia).';

create table public.historial_condiciones_pedido (
  id          bigint generated always as identity primary key,
  pedido_id   uuid not null references public.pedidos (id) on delete cascade,
  anterior    jsonb not null,
  cambiado_en timestamptz not null default now(),
  cambiado_por uuid references public.usuarios (id) on delete set null
);
create index historial_condiciones_pedido_pedido on public.historial_condiciones_pedido (pedido_id, cambiado_en desc);

alter table public.condiciones_pedido enable row level security;
alter table public.historial_condiciones_pedido enable row level security;
create policy condiciones_pedido_leer on public.condiciones_pedido for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id and public.puede_ver_precio(p.cliente_id)));
create policy historial_condiciones_pedido_leer on public.historial_condiciones_pedido for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id and public.puede_ver_precio(p.cliente_id)));
revoke all on public.condiciones_pedido, public.historial_condiciones_pedido from anon;
revoke insert, update, delete on public.condiciones_pedido, public.historial_condiciones_pedido from authenticated;

-- p_datos: {precio_t, moneda?, tipo_cambio?, terminos_pago, anticipo_pct?, saldo_dias?, medio_pago, seguro?,
--           tolerancia_pct?, nota?}. Sin tipo_cambio en USD toma el último cargado en Reportes → Costos.
create or replace function public.guardar_condiciones_pedido(p_pedido uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_pedido   public.pedidos;
  v_actual   public.condiciones_pedido;
  v_precio   numeric := nullif(p_datos ->> 'precio_t', '')::numeric;
  v_moneda   text := coalesce(nullif(p_datos ->> 'moneda', ''), 'USD');
  v_tc       numeric := nullif(p_datos ->> 'tipo_cambio', '')::numeric;
  v_terminos text := nullif(p_datos ->> 'terminos_pago', '');
  v_anticipo numeric := nullif(p_datos ->> 'anticipo_pct', '')::numeric;
  v_saldo    integer := nullif(p_datos ->> 'saldo_dias', '')::integer;
  v_medio    text := nullif(p_datos ->> 'medio_pago', '');
  v_seguro   text := coalesce(nullif(p_datos ->> 'seguro', ''), 'comprador');
  v_tol      numeric := nullif(p_datos ->> 'tolerancia_pct', '')::numeric;
  v_nota     text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
begin
  select * into v_pedido from public.pedidos where id = p_pedido;
  if v_pedido.id is null then raise exception 'El pedido no existe.'; end if;
  if not public.puede_editar_pedidos(v_pedido.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente cambian las condiciones comerciales.';
  end if;
  if v_pedido.estado = 'cancelado' then raise exception 'El pedido está cancelado.'; end if;
  if v_precio is null or v_precio <= 0 then raise exception 'Anote el precio por tonelada.'; end if;
  if v_terminos is null then raise exception 'Elija los términos de pago.'; end if;
  if v_medio is null then raise exception 'Elija el medio de pago.'; end if;

  -- Los términos ordenan los demás datos de pago.
  if v_terminos = 'anticipado' then
    v_anticipo := 100; v_saldo := null;
  elsif v_terminos = 'anticipo_y_saldo' then
    if v_anticipo is null or v_anticipo <= 0 or v_anticipo >= 100 then
      raise exception 'Con anticipo y saldo, el anticipo va entre 1 %% y 99 %%.';
    end if;
    if v_saldo is null then raise exception 'Anote en cuántos días se paga el saldo (0 = antes de cada embarque).'; end if;
  elsif v_terminos = 'credito' then
    v_anticipo := null;
    if v_saldo is null or v_saldo <= 0 then raise exception 'Con crédito, anote el plazo en días.'; end if;
  else
    v_anticipo := null; v_saldo := null;
  end if;

  if v_moneda = 'USD' and v_tc is null then
    select bs_por_usd into v_tc from public.tipos_cambio
     where fecha <= (now() at time zone 'America/La_Paz')::date order by fecha desc limit 1;
  end if;
  if v_moneda = 'BOB' then v_tc := null; end if;

  select * into v_actual from public.condiciones_pedido where pedido_id = p_pedido;
  if v_actual.pedido_id is not null then
    insert into public.historial_condiciones_pedido (pedido_id, anterior, cambiado_por)
    values (p_pedido, to_jsonb(v_actual) - 'pedido_id', auth.uid());
  end if;

  insert into public.condiciones_pedido as c (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias,
                                              medio_pago, seguro, tolerancia_pct, nota, actualizado_en, actualizado_por)
  values (p_pedido, v_precio, v_moneda, v_tc, v_terminos, v_anticipo, v_saldo, v_medio, v_seguro, v_tol, v_nota, now(), auth.uid())
  on conflict (pedido_id) do update
     set precio_t = excluded.precio_t, moneda = excluded.moneda, tipo_cambio = excluded.tipo_cambio,
         terminos_pago = excluded.terminos_pago, anticipo_pct = excluded.anticipo_pct, saldo_dias = excluded.saldo_dias,
         medio_pago = excluded.medio_pago, seguro = excluded.seguro, tolerancia_pct = excluded.tolerancia_pct,
         nota = excluded.nota, actualizado_en = now(), actualizado_por = auth.uid();
end $$;

-- ---------------------------------------------------------------------------
-- Documentos comerciales del pedido
-- ---------------------------------------------------------------------------
create table public.documentos_comerciales (
  id               uuid primary key default gen_random_uuid(),
  pedido_id        uuid not null references public.pedidos (id) on delete cascade,
  tipo             text not null check (tipo in ('proforma', 'contrato', 'orden_compra', 'aceptacion', 'otro')),
  descripcion      text check (descripcion is null or length(btrim(descripcion)) between 1 and 120),
  ruta             text not null unique,
  sha256           text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  bytes            integer not null check (bytes > 0 and bytes <= 10485760),
  mime             text not null,
  subido_por       uuid default auth.uid() references public.usuarios (id) on delete set null,
  subido_en        timestamptz not null default now(),
  anulado_en       timestamptz,
  anulado_por      uuid references public.usuarios (id) on delete set null,
  motivo_anulacion text
);
comment on table public.documentos_comerciales is
  'Proforma, contrato, orden de compra y aceptación del cliente de cada pedido. Archivo en el almacenamiento «comercial»: pedidos/<pedido>/<archivo>.';
create index documentos_comerciales_pedido on public.documentos_comerciales (pedido_id, subido_en desc);

alter table public.documentos_comerciales enable row level security;
create policy documentos_comerciales_leer on public.documentos_comerciales for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id and public.puede_ver_precio(p.cliente_id)));
revoke all on public.documentos_comerciales from anon;
revoke insert, update, delete on public.documentos_comerciales from authenticated;

create or replace function public.registrar_documento_comercial(
  p_pedido uuid, p_tipo text, p_descripcion text, p_ruta text, p_sha256 text, p_bytes integer, p_mime text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_id uuid;
begin
  select cliente_id into v_cliente from public.pedidos where id = p_pedido;
  if v_cliente is null then raise exception 'El pedido no existe.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente suben documentos comerciales.';
  end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'pedidos' or split_part(p_ruta, '/', 2) <> p_pedido::text then
    raise exception 'La ruta del archivo no corresponde a este pedido.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el archivo subido. Vuelva a intentarlo.';
  end if;
  insert into public.documentos_comerciales (pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
  values (p_pedido, p_tipo, nullif(btrim(coalesce(p_descripcion, '')), ''), p_ruta, lower(p_sha256), p_bytes, p_mime)
  returning id into v_id;
  return v_id;
end $$;

-- Anula (no borra): el administrador o quien lo subió, con motivo.
create or replace function public.anular_documento_comercial(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  d public.documentos_comerciales;
begin
  select * into d from public.documentos_comerciales where id = p_id;
  if d.id is null then raise exception 'El documento no existe.'; end if;
  if d.anulado_en is not null then raise exception 'El documento ya estaba anulado.'; end if;
  if not (public.es_administrador() or public.tiene_perfil('administrador')
          or (d.subido_por = auth.uid() and public.puede_editar_pedidos((select cliente_id from public.pedidos where id = d.pedido_id)))) then
    raise exception 'Solo el administrador o quien subió el documento lo anula.';
  end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Anote el motivo de la anulación.'; end if;
  update public.documentos_comerciales
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_id;
end $$;

-- ---------------------------------------------------------------------------
-- Almacenamiento privado «comercial»: pedidos/<id del pedido>/<archivo>
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('comercial', 'comercial', false, 10485760, array['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy comercial_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'comercial' and split_part(name, '/', 1) = 'pedidos'
         and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_ver_precio(p.cliente_id)));
create policy comercial_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'comercial' and split_part(name, '/', 1) = 'pedidos'
              and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_editar_pedidos(p.cliente_id)));

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke execute on function public.puede_ver_precio(uuid), public.guardar_condiciones_pedido(uuid, jsonb),
  public.registrar_documento_comercial(uuid, text, text, text, text, integer, text), public.anular_documento_comercial(uuid, text)
  from public, anon;
grant execute on function public.puede_ver_precio(uuid), public.guardar_condiciones_pedido(uuid, jsonb),
  public.registrar_documento_comercial(uuid, text, text, text, text, integer, text), public.anular_documento_comercial(uuid, text)
  to authenticated;
