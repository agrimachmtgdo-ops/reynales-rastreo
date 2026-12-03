-- Revierte 20270213000100_precios_vigencia: vuelve a un precio por producto sin fechas.
-- Se detiene si hay precios cargados (no se pueden convertir sin perder la vigencia).
do $$ begin
  if exists (select 1 from public.precios_referencia) then
    raise exception 'Hay precios cargados con vigencia: bórrelos a mano antes de revertir.';
  end if;
end $$;

drop function if exists public.fijar_precio_referencia(uuid, text, numeric, numeric, date, date, text);
drop function if exists public.cerrar_precio_referencia(uuid, date);
drop function if exists public.quitar_precio_referencia(uuid);
drop function if exists public.precio_vigente(uuid, text, date);
drop function if exists public.puede_fijar_precios();
drop table public.precios_referencia;

create table public.precios_referencia (
  producto_id    uuid primary key references public.productos (id) on delete cascade,
  precio_lista   numeric(12, 2) check (precio_lista is null or precio_lista > 0),
  precio_piso    numeric(12, 2) check (precio_piso is null or precio_piso > 0),
  incoterm       text,
  nota           text check (nota is null or length(nota) <= 200),
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.precios_referencia is 'Precio de lista y piso en USD por tonelada por producto. Bajo el piso, la cotización espera a gerencia.';
alter table public.precios_referencia enable row level security;
create policy precios_referencia_leer on public.precios_referencia for select to authenticated
  using (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.es_comercial());
revoke all on public.precios_referencia from anon;
revoke insert, update, delete on public.precios_referencia from authenticated;

create or replace function public.fijar_precio_referencia(p_producto uuid, p_lista numeric, p_piso numeric, p_incoterm text, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia fijan precios de referencia.';
  end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then
    raise exception 'El piso no puede ser mayor que el precio de lista.';
  end if;
  insert into public.precios_referencia (producto_id, precio_lista, precio_piso, incoterm, nota, actualizado_en, actualizado_por)
  values (p_producto, p_lista, p_piso, nullif(btrim(coalesce(p_incoterm, '')), ''), nullif(btrim(coalesce(p_nota, '')), ''), now(), auth.uid())
  on conflict (producto_id) do update
     set precio_lista = excluded.precio_lista, precio_piso = excluded.precio_piso, incoterm = excluded.incoterm,
         nota = excluded.nota, actualizado_en = now(), actualizado_por = auth.uid();
end $$;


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
  select precio_piso into v_piso from public.precios_referencia where producto_id = c.producto_id;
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

revoke execute on function public.fijar_precio_referencia(uuid, numeric, numeric, text, text) from public, anon;
grant execute on function public.fijar_precio_referencia(uuid, numeric, numeric, text, text) to authenticated;
