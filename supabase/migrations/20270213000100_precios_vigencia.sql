-- Lista de precios con vigencia (pedido de Ronald, 2026-12-03).
--  * Un precio por producto e Incoterm, con «vigente desde» y «vigente hasta» (vacío = sin fecha de fin).
--  * Dos precios del mismo producto e Incoterm no se cruzan en fechas. Al cargar uno nuevo, el anterior que
--    seguía abierto se cierra solo el día antes.
--  * La cotización toma el piso vigente el día que se emite, según su producto e Incoterm.
--  * Un precio que ya rigió no se borra: se cierra con fecha «hasta». Uno futuro sí se puede quitar.
-- La tabla anterior (un precio por producto, sin fechas) estaba vacía: se reemplaza.
-- Reversión: supabase/revertir/20270213000100_precios_vigencia.sql (se detiene si hay precios cargados).

do $$ begin
  if exists (select 1 from public.precios_referencia) then
    raise exception 'Hay precios de referencia cargados: esta migración reemplaza la tabla y no los convierte.';
  end if;
end $$;

drop function if exists public.fijar_precio_referencia(uuid, numeric, numeric, text, text);
drop table public.precios_referencia;

create table public.precios_referencia (
  id              uuid primary key default gen_random_uuid(),
  producto_id     uuid not null references public.productos (id) on delete cascade,
  incoterm        text not null check (incoterm in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF')),
  precio_lista    numeric(12, 2) check (precio_lista is null or precio_lista > 0),
  precio_piso     numeric(12, 2) check (precio_piso is null or precio_piso > 0),
  vigente_desde   date not null,
  vigente_hasta   date,
  nota            text check (nota is null or length(nota) <= 200),
  creado_en       timestamptz not null default now(),
  creado_por      uuid references public.usuarios (id) on delete set null,
  actualizado_en  timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null,
  check (precio_lista is not null or precio_piso is not null),
  check (precio_lista is null or precio_piso is null or precio_piso <= precio_lista),
  check (vigente_hasta is null or vigente_hasta >= vigente_desde)
);
create index precios_referencia_producto_idx on public.precios_referencia (producto_id, incoterm, vigente_desde);
comment on table public.precios_referencia is
  'Precio de lista y piso en USD por tonelada, por producto e Incoterm, con vigencia desde/hasta. Bajo el piso, la cotización espera a gerencia.';
alter table public.precios_referencia enable row level security;
create policy precios_referencia_leer on public.precios_referencia for select to authenticated
  using (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.es_comercial());
revoke all on public.precios_referencia from anon;
revoke insert, update, delete on public.precios_referencia from authenticated;

create or replace function public.puede_fijar_precios()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;

-- Carga un precio. Si el anterior del mismo producto e Incoterm seguía abierto y empezó antes, lo cierra el día previo.
create or replace function public.fijar_precio_referencia(
  p_producto uuid, p_incoterm text, p_lista numeric, p_piso numeric, p_desde date, p_hasta date, p_nota text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_inc text := upper(btrim(coalesce(p_incoterm, '')));
  v_choque public.precios_referencia;
  v_id uuid;
begin
  if not public.puede_fijar_precios() then
    raise exception 'Solo el administrador o gerencia fijan precios de referencia.';
  end if;
  if p_producto is null or not exists (select 1 from public.productos where id = p_producto) then raise exception 'Elija el producto.'; end if;
  if v_inc not in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF') then raise exception 'Elija el Incoterm.'; end if;
  if p_lista is null and p_piso is null then raise exception 'Anote el precio de lista o el piso.'; end if;
  if (p_lista is not null and p_lista <= 0) or (p_piso is not null and p_piso <= 0) then raise exception 'Los precios deben ser mayores que cero.'; end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then
    raise exception 'El piso no puede ser mayor que el precio de lista.';
  end if;
  if p_desde is null then raise exception 'Anote desde qué fecha rige el precio.'; end if;
  if p_hasta is not null and p_hasta < p_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  -- Un precio a la vez por producto e Incoterm.
  perform pg_advisory_xact_lock(hashtext('precio:' || p_producto || ':' || v_inc));
  update public.precios_referencia
     set vigente_hasta = p_desde - 1, actualizado_en = now(), actualizado_por = auth.uid()
   where producto_id = p_producto and incoterm = v_inc and vigente_hasta is null and vigente_desde < p_desde;
  select * into v_choque from public.precios_referencia
   where producto_id = p_producto and incoterm = v_inc
     and daterange(vigente_desde, vigente_hasta, '[]') && daterange(p_desde, p_hasta, '[]')
   order by vigente_desde limit 1;
  if v_choque.id is not null then
    raise exception 'Se cruza con el precio vigente desde el % %. Cambie las fechas o cierre ese precio.',
      to_char(v_choque.vigente_desde, 'DD/MM/YYYY'),
      coalesce('hasta el ' || to_char(v_choque.vigente_hasta, 'DD/MM/YYYY'), 'sin fecha de fin');
  end if;
  insert into public.precios_referencia (producto_id, incoterm, precio_lista, precio_piso, vigente_desde, vigente_hasta, nota, creado_por, actualizado_por)
  values (p_producto, v_inc, p_lista, p_piso, p_desde, p_hasta, nullif(btrim(coalesce(p_nota, '')), ''), auth.uid(), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Pone o cambia la fecha «hasta» de un precio (null = sin fecha de fin, si no choca con otro).
create or replace function public.cerrar_precio_referencia(p_id uuid, p_hasta date)
returns void language plpgsql security definer
set search_path = public as $$
declare p public.precios_referencia;
begin
  if not public.puede_fijar_precios() then raise exception 'Solo el administrador o gerencia cambian precios de referencia.'; end if;
  select * into p from public.precios_referencia where id = p_id for update;
  if p.id is null then raise exception 'El precio no existe.'; end if;
  if p_hasta is not null and p_hasta < p.vigente_desde then raise exception 'La fecha «hasta» no puede ser anterior a «desde».'; end if;
  if exists (select 1 from public.precios_referencia o
              where o.producto_id = p.producto_id and o.incoterm = p.incoterm and o.id <> p.id
                and daterange(o.vigente_desde, o.vigente_hasta, '[]') && daterange(p.vigente_desde, p_hasta, '[]')) then
    raise exception 'Con esa fecha se cruzaría con otro precio del mismo producto e Incoterm.';
  end if;
  update public.precios_referencia set vigente_hasta = p_hasta, actualizado_en = now(), actualizado_por = auth.uid() where id = p_id;
end $$;

-- Quita un precio que todavía no empezó a regir (uno que ya rigió se cierra, no se borra).
create or replace function public.quitar_precio_referencia(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare p public.precios_referencia;
begin
  if not public.puede_fijar_precios() then raise exception 'Solo el administrador o gerencia quitan precios de referencia.'; end if;
  select * into p from public.precios_referencia where id = p_id for update;
  if p.id is null then raise exception 'El precio no existe.'; end if;
  if p.vigente_desde <= (now() at time zone 'America/La_Paz')::date then
    raise exception 'Ese precio ya rigió: póngale fecha «hasta» en lugar de quitarlo.';
  end if;
  delete from public.precios_referencia where id = p_id;
end $$;

-- Precio vigente en una fecha para un producto e Incoterm (respeta quién puede ver precios).
create or replace function public.precio_vigente(p_producto uuid, p_incoterm text, p_fecha date)
returns setof public.precios_referencia language sql stable security invoker
set search_path = public as $$
  select * from public.precios_referencia
   where producto_id = p_producto and incoterm = upper(btrim(coalesce(p_incoterm, '')))
     and vigente_desde <= p_fecha and (vigente_hasta is null or vigente_hasta >= p_fecha)
   order by vigente_desde desc limit 1
$$;

-- La cotización toma el piso vigente el día de la emisión, según su producto e Incoterm.
create or replace function public.emitir_cotizacion(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_piso numeric;
  v_neto numeric;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  select precio_piso into v_piso from public.precio_vigente(c.producto_id, c.incoterm, (now() at time zone 'America/La_Paz')::date);
  v_neto := public.precio_neto_cotizacion(p_id);
  update public.cotizaciones set precio_piso = v_piso where id = p_id;
  if c.moneda = 'USD' and v_piso is not null and v_neto < v_piso
     and not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
    return 'pendiente_aprobacion';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

revoke execute on function public.puede_fijar_precios(), public.fijar_precio_referencia(uuid, text, numeric, numeric, date, date, text),
  public.cerrar_precio_referencia(uuid, date), public.quitar_precio_referencia(uuid), public.precio_vigente(uuid, text, date) from public, anon;
grant execute on function public.puede_fijar_precios(), public.fijar_precio_referencia(uuid, text, numeric, numeric, date, date, text),
  public.cerrar_precio_referencia(uuid, date), public.quitar_precio_referencia(uuid), public.precio_vigente(uuid, text, date) to authenticated;
