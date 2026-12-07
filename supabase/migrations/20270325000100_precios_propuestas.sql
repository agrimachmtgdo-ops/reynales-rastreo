-- Módulo Precios · fase 2: el comercial propone un precio y administración o gerencia lo aprueba o lo devuelve.
-- Administración y gerencia siguen cargando precios directo con fijar_precio_referencia (decisión de Ronald, 2026-12-04).
-- Reversible: supabase/revertir/20270325000100_precios_propuestas.sql (borra solo las propuestas; los precios quedan).

create table public.precios_propuestas (
  id             uuid primary key default gen_random_uuid(),
  producto_id    uuid not null references public.productos (id) on delete cascade,
  incoterm       text not null check (incoterm in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF')),
  precio_lista   numeric(12, 2) check (precio_lista is null or precio_lista > 0),
  precio_piso    numeric(12, 2) check (precio_piso is null or precio_piso > 0),
  vigente_desde  date not null,
  vigente_hasta  date,
  motivo         text not null check (length(btrim(motivo)) between 3 and 200),
  estado         text not null default 'pendiente' check (estado in ('pendiente', 'aprobada', 'devuelta', 'retirada')),
  propuesto_por  uuid references public.usuarios (id) on delete set null,
  propuesto_en   timestamptz not null default now(),
  resuelto_por   uuid references public.usuarios (id) on delete set null,
  resuelto_en    timestamptz,
  comentario     text check (comentario is null or length(comentario) <= 300),
  precio_id      uuid references public.precios_referencia (id) on delete set null,
  check (precio_lista is not null or precio_piso is not null),
  check (precio_lista is null or precio_piso is null or precio_piso <= precio_lista),
  check (vigente_hasta is null or vigente_hasta >= vigente_desde),
  check ((estado = 'pendiente') = (resuelto_en is null))
);
comment on table public.precios_propuestas is
  'Precios propuestos por el comercial. Administración o gerencia los aprueban (pasan a precios_referencia) o los devuelven con comentario.';
-- Una sola propuesta pendiente por producto e Incoterm.
create unique index precios_propuestas_pendiente on public.precios_propuestas (producto_id, incoterm) where estado = 'pendiente';
create index precios_propuestas_producto on public.precios_propuestas (producto_id, incoterm, propuesto_en desc);

alter table public.precios_propuestas enable row level security;
-- Quien fija precios ve todas; el comercial, las suyas.
create policy precios_propuestas_leer on public.precios_propuestas for select to authenticated
  using (public.puede_fijar_precios() or propuesto_por = auth.uid());
revoke all on public.precios_propuestas from anon;
revoke insert, update, delete on public.precios_propuestas from authenticated;

-- Propone un precio (comercial). Quien fija precios no propone: lo carga directo.
create or replace function public.proponer_precio(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_inc text := upper(btrim(coalesce(p_incoterm, '')));
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_id uuid;
begin
  if not public.es_comercial() then raise exception 'Solo el comercial propone precios; administración y gerencia los cargan directo.'; end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if v_inc not in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF') then raise exception 'Elija el Incoterm.'; end if;
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then raise exception 'El piso no puede ser mayor que el precio de lista.'; end if;
  if p_desde is null then raise exception 'Anote desde qué fecha regiría el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if length(v_motivo) < 3 then raise exception 'Anote el motivo de la propuesta.'; end if;
  if length(v_motivo) > 200 then raise exception 'El motivo no puede pasar de 200 caracteres.'; end if;
  if exists (select 1 from public.precios_propuestas where producto_id = p_producto and incoterm = v_inc and estado = 'pendiente') then
    raise exception 'Ya hay una propuesta pendiente para este producto e Incoterm. Espere la respuesta o retírela.';
  end if;
  insert into public.precios_propuestas (producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, motivo, propuesto_por)
  values (p_producto, v_inc, p_lista, p_piso, p_desde, p_hasta, v_motivo, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Aprueba una propuesta: el precio entra a la lista con las mismas reglas que una carga directa.
create or replace function public.aprobar_propuesta_precio(p_id uuid, p_comentario text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  p public.precios_propuestas;
  v_nombre text;
  v_precio uuid;
begin
  if not public.puede_fijar_precios() then raise exception 'Solo administración o gerencia aprueban precios.'; end if;
  select * into p from public.precios_propuestas where id = p_id for update;
  if p.id is null then raise exception 'La propuesta no existe.'; end if;
  if p.estado <> 'pendiente' then raise exception 'La propuesta ya fue respondida.'; end if;
  select nombre into v_nombre from public.usuarios where id = p.propuesto_por;
  v_precio := public.fijar_precio_referencia(p.producto_id, p.incoterm, p.precio_lista, p.precio_piso, p.vigente_desde, p.vigente_hasta,
    left(p.motivo || coalesce(' · propuesta de ' || nullif(btrim(v_nombre), ''), ''), 200));
  update public.precios_propuestas
     set estado = 'aprobada', resuelto_por = auth.uid(), resuelto_en = now(), precio_id = v_precio,
         comentario = nullif(btrim(coalesce(p_comentario, '')), '')
   where id = p_id;
  return v_precio;
end $$;

-- Devuelve una propuesta con un comentario obligatorio.
create or replace function public.devolver_propuesta_precio(p_id uuid, p_comentario text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.precios_propuestas;
  v_com text := btrim(coalesce(p_comentario, ''));
begin
  if not public.puede_fijar_precios() then raise exception 'Solo administración o gerencia responden propuestas de precio.'; end if;
  if length(v_com) < 3 then raise exception 'Escriba por qué la devuelve.'; end if;
  select * into p from public.precios_propuestas where id = p_id for update;
  if p.id is null then raise exception 'La propuesta no existe.'; end if;
  if p.estado <> 'pendiente' then raise exception 'La propuesta ya fue respondida.'; end if;
  update public.precios_propuestas
     set estado = 'devuelta', resuelto_por = auth.uid(), resuelto_en = now(), comentario = left(v_com, 300)
   where id = p_id;
end $$;

-- Quien propuso la retira mientras sigue pendiente.
create or replace function public.retirar_propuesta_precio(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare p public.precios_propuestas;
begin
  select * into p from public.precios_propuestas where id = p_id for update;
  if p.id is null or p.propuesto_por is distinct from auth.uid() then raise exception 'Solo quien hizo la propuesta puede retirarla.'; end if;
  if p.estado <> 'pendiente' then raise exception 'La propuesta ya fue respondida.'; end if;
  update public.precios_propuestas set estado = 'retirada', resuelto_por = auth.uid(), resuelto_en = now() where id = p_id;
end $$;

revoke execute on function public.proponer_precio(uuid, text, numeric, numeric, date, date, text),
  public.aprobar_propuesta_precio(uuid, text), public.devolver_propuesta_precio(uuid, text), public.retirar_propuesta_precio(uuid)
  from public, anon;
grant execute on function public.proponer_precio(uuid, text, numeric, numeric, date, date, text),
  public.aprobar_propuesta_precio(uuid, text), public.devolver_propuesta_precio(uuid, text), public.retirar_propuesta_precio(uuid)
  to authenticated;
