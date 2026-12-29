-- Un pedido cancelado no se reabre: se crea un pedido nuevo vinculado al anterior (decisión 3 de Gerencia, 29/12/2026).
-- 1) Nadie devuelve un pedido cancelado a otro estado, tampoco escribiendo en la tabla.
-- 2) crear_pedido_vinculado: pedido nuevo en borrador, con los datos que confirma el usuario, y el vínculo con fecha, motivo y responsable.
--    Copia las condiciones comerciales; no copia envíos, cargas, reservas, cobros ni facturas. Un reintento devuelve el mismo pedido.
-- 3) El vínculo se lee desde los dos pedidos y desde la lista, con las reglas de acceso de cada pedido.
-- Permisos: los de crear pedidos. No cambia pedidos existentes.
-- Reversión: supabase/revertir/20280827000200_pedido_nuevo_desde_cancelado.sql

create function public.trg_pedido_cancelado_fijo() returns trigger
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
begin
  raise exception 'Un pedido cancelado no se reabre: cree un pedido nuevo a partir de este, desde su ficha.';
end $$;
create trigger pedidos_cancelado_fijo before update of estado on public.pedidos for each row
  when (old.estado = 'cancelado' and new.estado is distinct from 'cancelado') execute function public.trg_pedido_cancelado_fijo();

create table public.pedidos_vinculos (
  id uuid primary key default gen_random_uuid(),
  pedido_anterior_id uuid not null references public.pedidos (id) on delete restrict,
  pedido_nuevo_id uuid not null unique references public.pedidos (id) on delete restrict,
  motivo text not null check (length(btrim(motivo)) between 10 and 500),
  -- Identificador que manda la pantalla: un reintento o un doble clic no crea otro pedido.
  uid text not null unique check (length(uid) between 8 and 100),
  usuario_id uuid default auth.uid() references public.usuarios (id) on delete set null,
  creado_en timestamptz not null default now(),
  check (pedido_anterior_id <> pedido_nuevo_id)
);
create index pedidos_vinculos_anterior on public.pedidos_vinculos (pedido_anterior_id);
create index pedidos_vinculos_usuario on public.pedidos_vinculos (usuario_id);
comment on table public.pedidos_vinculos is 'Pedido nuevo creado a partir de uno cancelado, con su motivo.';
alter table public.pedidos_vinculos enable row level security;
revoke all on public.pedidos_vinculos from public, anon, authenticated;
grant select on public.pedidos_vinculos to authenticated;
-- La misma regla que los pedidos: el comercial, solo los de sus clientes.
create policy pedidos_vinculos_leer on public.pedidos_vinculos for select to authenticated
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.pedido_propio(pedido_nuevo_id)));

-- El pedido nuevo que sigue en pie (no cancelado) de un pedido cancelado.
create function public.pedido__reemplazo(p_pedido uuid) returns uuid
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select v.pedido_nuevo_id from public.pedidos_vinculos v join public.pedidos n on n.id = v.pedido_nuevo_id
   where v.pedido_anterior_id = p_pedido and n.estado <> 'cancelado' order by v.creado_en desc limit 1
$$;

-- Para la ficha y el formulario: de qué pedido viene, cuáles salieron de él, si puede crear uno nuevo y lo que quedó sin entregar.
create function public.pedido_vinculos(p_pedido uuid) returns jsonb
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select jsonb_build_object(
      'puede', p.estado = 'cancelado' and public.puede_editar_pedidos(p.cliente_id) and public.pedido__reemplazo(p.id) is null,
      'pendiente_t', greatest(p.toneladas - round(coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e where e.pedido_id = p.id and e.estado in ('en_curso', 'cumplido')), 0)
                                                  + public.reg__local_kg(p.id) / 1000, 2), 0),
      'anterior', (select jsonb_build_object('id', a.id, 'codigo', a.codigo, 'estado', a.estado, 'motivo', v.motivo, 'creado_en', v.creado_en, 'usuario', u.nombre)
                     from public.pedidos_vinculos v join public.pedidos a on a.id = v.pedido_anterior_id left join public.usuarios u on u.id = v.usuario_id where v.pedido_nuevo_id = p.id),
      'nuevos', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'codigo', n.codigo, 'estado', n.estado, 'motivo', v.motivo, 'creado_en', v.creado_en, 'usuario', u.nombre) order by v.creado_en desc)
                     from public.pedidos_vinculos v join public.pedidos n on n.id = v.pedido_nuevo_id left join public.usuarios u on u.id = v.usuario_id where v.pedido_anterior_id = p.id), '[]'))
    from public.pedidos p
   where p.id = p_pedido and public.es_personal() and (not public.solo_clientes_propios() or public.cliente_propio(p.cliente_id))
$$;

create function public.crear_pedido_vinculado(p_anterior uuid, p_datos jsonb, p_motivo text, p_uid text) returns uuid
language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  a public.pedidos; n public.pedidos; v public.pedidos_vinculos; k public.condiciones_pedido; v_id uuid; v_igual boolean;
  v_motivo text := btrim(coalesce(p_motivo, ''));
begin
  if length(btrim(coalesce(p_uid, ''))) not between 8 and 100 then raise exception 'Falta el identificador del pedido: recargue la pantalla.'; end if;
  -- Una operación a la vez por pedido anterior: el segundo clic espera y encuentra el pedido ya creado.
  select * into a from public.pedidos where id = p_anterior for update;
  if a.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_editar_pedidos(a.cliente_id) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden cargar sus pedidos.' using errcode = '42501';
  end if;
  select * into v from public.pedidos_vinculos where uid = btrim(p_uid);
  if v.id is not null then
    if v.pedido_anterior_id <> a.id or v.usuario_id is distinct from auth.uid() then raise exception 'Esa solicitud ya se usó para otra cosa: recargue la pantalla.'; end if;
    return v.pedido_nuevo_id;
  end if;
  if a.estado <> 'cancelado' then raise exception 'Solo se crea un pedido a partir de otro que está cancelado. Este sigue vigente o ya se cumplió.'; end if;
  v_id := public.pedido__reemplazo(a.id);
  if v_id is not null then raise exception 'Este pedido ya tiene uno nuevo: %. Si hace falta otro, regístrelo como pedido nuevo.', (select codigo from public.pedidos where id = v_id); end if;
  if length(v_motivo) not between 10 and 500 then raise exception 'Escriba por qué se crea el pedido nuevo (de 10 a 500 letras).'; end if;
  if nullif(p_datos ->> 'cliente_id', '')::uuid is distinct from a.cliente_id then raise exception 'El pedido nuevo es del mismo cliente que el anterior.'; end if;

  v_id := public.guardar_pedido(null, p_datos - 'origen');
  if nullif(p_datos ->> 'presentacion', '') is not null then perform public.fijar_presentacion_pedido(v_id, p_datos ->> 'presentacion'); end if;
  if coalesce(nullif(p_datos ->> 'prioridad', ''), 'normal') <> 'normal' then
    perform public.cambiar_prioridad_pedido(v_id, p_datos ->> 'prioridad', p_datos ->> 'prioridad_motivo');
  end if;
  select * into n from public.pedidos where id = v_id;
  -- Lugares del trayecto: valen mientras no cambien el Incoterm ni el destino.
  if n.incoterm = a.incoterm and n.destino_id = a.destino_id then
    update public.pedidos set frontera_salida_id = a.frontera_salida_id, lugar_carga_id = a.lugar_carga_id, lugar_incoterm_id = a.lugar_incoterm_id where id = v_id;
  end if;
  -- El precio es del producto: si se cambió, las condiciones se anotan de nuevo.
  v_igual := n.producto_id is not distinct from a.producto_id and lower(btrim(n.producto)) = lower(btrim(a.producto));
  select * into k from public.condiciones_pedido where pedido_id = a.id;
  if v_igual and k.pedido_id is not null then
    k.nota := left(concat_ws(' · ', 'Condiciones del pedido ' || a.codigo, k.nota), 500);
    k.pedido_id := v_id; k.actualizado_en := now(); k.actualizado_por := auth.uid();
    insert into public.condiciones_pedido select k.*;
  end if;
  insert into public.pedidos_vinculos (pedido_anterior_id, pedido_nuevo_id, motivo, uid) values (a.id, v_id, v_motivo, btrim(p_uid));
  -- La proforma aprobada queda con el pedido nuevo si no tiene otro vigente: así no se ofrece para generar un pedido repetido.
  if v_igual and exists (select 1 from public.cotizaciones c join public.cotizacion_lineas l on l.cotizacion_id = c.id where c.id = a.cotizacion_id and c.estado = 'aprobada' and c.cliente_id = a.cliente_id and l.producto_id = a.producto_id)
     and not exists (select 1 from public.cotizacion_pedidos_activos(a.cotizacion_id)) then
    perform public.vincular_pedido_cotizacion(v_id, a.cotizacion_id, left('Pedido nuevo a partir de ' || a.codigo || ', cancelado: ' || v_motivo, 300));
  end if;
  return v_id;
end $$;

revoke all on function public.trg_pedido_cancelado_fijo(), public.pedido__reemplazo(uuid) from public, anon, authenticated;
revoke all on function public.pedido_vinculos(uuid), public.crear_pedido_vinculado(uuid, jsonb, text, text) from public, anon;
grant execute on function public.pedido_vinculos(uuid), public.crear_pedido_vinculado(uuid, jsonb, text, text) to authenticated;
