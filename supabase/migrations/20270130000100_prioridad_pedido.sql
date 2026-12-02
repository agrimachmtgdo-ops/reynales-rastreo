-- =============================================================================
-- Pedidos · prioridad de despacho (entrega 3 del plan «Pedidos avance y saldo», aprobado por
-- Ronald el 2026-12-02)
--
--  * pedidos.prioridad: 'normal' (por defecto), 'alta' o 'urgente'. Ordena el Programa y la cola
--    de Almacén (urgente primero, luego alta, luego normal; dentro de cada nivel, la regla de hoy).
--  * Alta y urgente exigen un motivo. Cada cambio queda en el historial cambios_prioridad.
--  * La cambian el administrador, logística (despacho) y el comercial de sus propios clientes
--    (puede_programar). Gerencia y almacén solo la ven.
--  * No se puede cambiar en un pedido cumplido o cancelado.
--
-- No modifica datos existentes: todos los pedidos quedan en 'normal'.
-- Reversión: supabase/revertir/20270130000100_prioridad_pedido.sql
-- =============================================================================
set search_path = public, extensions;

alter table public.pedidos
  add column prioridad text not null default 'normal' check (prioridad in ('normal', 'alta', 'urgente')),
  add column prioridad_motivo text check (prioridad_motivo is null or length(prioridad_motivo) <= 300),
  add column prioridad_cambiada_en timestamptz,
  add column prioridad_cambiada_por uuid references public.usuarios (id) on delete set null;
comment on column public.pedidos.prioridad is 'Prioridad de despacho en fábrica: normal, alta o urgente. Se cambia solo con cambiar_prioridad_pedido.';
comment on column public.pedidos.prioridad_motivo is 'Motivo de la prioridad vigente (obligatorio para alta y urgente).';
create index pedidos_prioridad_idx on public.pedidos (prioridad) where prioridad <> 'normal';

create table public.cambios_prioridad (
  id          uuid primary key default gen_random_uuid(),
  pedido_id   uuid not null references public.pedidos (id) on delete cascade,
  anterior    text not null,
  nueva       text not null,
  motivo      text,
  usuario_id  uuid references public.usuarios (id) on delete set null default auth.uid(),
  -- Nombre de quien cambió, copiado al guardar: el resto del personal no lee la tabla usuarios.
  usuario_nombre text,
  creado_en   timestamptz not null default now()
);
create index cambios_prioridad_pedido_idx on public.cambios_prioridad (pedido_id, creado_en desc);
comment on table public.cambios_prioridad is 'Historial de cambios de prioridad de un pedido. Se escribe solo con cambiar_prioridad_pedido.';

alter table public.cambios_prioridad enable row level security;
create policy cambios_prioridad_leer on public.cambios_prioridad for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id));
revoke insert, update, delete on public.cambios_prioridad from anon, authenticated;
grant select on public.cambios_prioridad to authenticated;

create or replace function public.cambiar_prioridad_pedido(p_pedido uuid, p_prioridad text, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_ped public.pedidos;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  select * into v_ped from public.pedidos where id = p_pedido for update;
  if not found then raise exception 'No se encontró el pedido.'; end if;
  if not public.puede_programar(v_ped.cliente_id) then
    raise exception 'Solo el administrador, logística o el comercial del cliente cambian la prioridad.' using errcode = '42501';
  end if;
  if p_prioridad is null or p_prioridad not in ('normal', 'alta', 'urgente') then
    raise exception 'Prioridad no válida.';
  end if;
  if v_ped.estado in ('cumplido', 'cancelado') then
    raise exception 'El pedido está %; ya no se cambia su prioridad.', v_ped.estado;
  end if;
  if p_prioridad <> 'normal' and (v_motivo is null or length(v_motivo) < 3) then
    raise exception 'Escriba el motivo de la prioridad.';
  end if;
  if v_motivo is not null and length(v_motivo) > 300 then
    raise exception 'El motivo admite hasta 300 caracteres.';
  end if;
  if p_prioridad = v_ped.prioridad and v_motivo is not distinct from v_ped.prioridad_motivo then
    return;
  end if;

  update public.pedidos
     set prioridad = p_prioridad,
         prioridad_motivo = v_motivo,
         prioridad_cambiada_en = now(),
         prioridad_cambiada_por = auth.uid(),
         actualizado_en = now()
   where id = p_pedido;

  insert into public.cambios_prioridad (pedido_id, anterior, nueva, motivo, usuario_nombre)
  values (p_pedido, v_ped.prioridad, p_prioridad, v_motivo, (select u.nombre from public.usuarios u where u.id = auth.uid()));
end $$;
revoke all on function public.cambiar_prioridad_pedido(uuid, text, text) from public, anon;
grant execute on function public.cambiar_prioridad_pedido(uuid, text, text) to authenticated;
