-- F5 · Existencias, calidad, reservas y trazabilidad.
-- Cada kilo de un lote terminado está en UN solo estado: retenido, reservado, disponible o en carga (cargado, sin salir).
--   físico = saldo del lote + en carga = retenido + reservado + disponible + en carga.
-- La reserva se consume con el mismo movimiento que carga el lote: así no se descuenta dos veces.
-- No crea reservas ni retenciones sobre lo existente. Dos controles independientes, los dos en aviso hasta que Gerencia los active:
--   calidad_obligatoria: lo que Calidad no liberó no se carga ni sale, aunque haya autorización comercial, financiera o documental.
--   proteger_reservas: no se carga lo reservado para otra venta.

create table public.exi_politica (
  id boolean primary key default true check (id),
  proteger_reservas boolean not null default false,
  calidad_obligatoria boolean not null default false,
  actualizado_por uuid references public.usuarios(id) on delete set null,
  actualizado_en timestamptz
);
insert into public.exi_politica default values;
comment on column public.exi_politica.proteger_reservas is 'Encendido, no se carga lo reservado para otra venta. Apagado, se carga y queda un aviso.';
comment on column public.exi_politica.calidad_obligatoria is 'Encendido, lo retenido, en análisis, rechazado o vencido no se carga ni sale. Apagado, rige el interruptor anterior (lotes_bloquear_no_liberado) y queda un aviso.';

create table public.exi_reservas (
  id uuid primary key default gen_random_uuid(),
  numero bigint generated always as identity unique,
  pedido_id uuid references public.pedidos(id) on delete restrict,
  envio_id uuid references public.programa_envios(id) on delete set null,
  linea_id uuid references public.vl_lineas(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  unidad_id uuid references public.unidades_negocio(id) on delete restrict,
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  producto_id uuid not null references public.productos(id) on delete restrict,
  presentacion text not null,
  kg numeric(12,1) not null check (kg > 0),
  consumido_kg numeric(12,1) not null default 0 check (consumido_kg >= 0),
  liberado_kg numeric(12,1) not null default 0 check (liberado_kg >= 0),
  estado text not null default 'activa' check (estado in ('activa', 'consumida', 'liberada')),
  motivo_liberacion text check (length(motivo_liberacion) <= 300),
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now(),
  check ((pedido_id is not null) <> (linea_id is not null)),
  check ((linea_id is null) = (nota_id is null)),
  check (consumido_kg + liberado_kg <= kg),
  check ((estado = 'activa') = (consumido_kg + liberado_kg < kg))
);
create index exi_reservas_lote on public.exi_reservas (lote_id) where estado = 'activa';
create index exi_reservas_pedido on public.exi_reservas (pedido_id);
create index exi_reservas_linea on public.exi_reservas (linea_id);
create index exi_reservas_nota on public.exi_reservas (nota_id);
create index exi_reservas_envio on public.exi_reservas (envio_id);
create index exi_reservas_producto on public.exi_reservas (producto_id);

create table public.exi_consumos (
  id uuid primary key default gen_random_uuid(),
  reserva_id uuid not null references public.exi_reservas(id) on delete restrict,
  movimiento_id uuid not null references public.movimientos_lote(id) on delete restrict,
  kg numeric(12,1) not null check (kg <> 0),
  creado_en timestamptz not null default now(),
  unique (reserva_id, movimiento_id)
);
create index exi_consumos_movimiento on public.exi_consumos (movimiento_id);
comment on table public.exi_consumos is 'Reserva convertida en salida (kg > 0) o devuelta a la reserva (kg < 0), con el movimiento del lote que la causó.';

create table public.exi_retenciones (
  id uuid primary key default gen_random_uuid(),
  lote_id uuid not null references public.lotes_producidos(id) on delete restrict,
  origen text not null check (origen in ('calidad', 'devolucion')),
  kg numeric(12,1) not null check (kg > 0),
  resuelto_kg numeric(12,1) not null default 0 check (resuelto_kg between 0 and kg),
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  movimiento_id uuid unique references public.movimientos_lote(id) on delete restrict,
  nota_id uuid references public.vl_notas(id) on delete restrict,
  solicitud_id uuid unique references public.ajustes_lote_solicitudes(id) on delete set null,
  registrado_por uuid default auth.uid() references public.usuarios(id) on delete set null,
  registrado_en timestamptz not null default now()
);
create index exi_retenciones_lote on public.exi_retenciones (lote_id) where resuelto_kg < kg;
create index exi_retenciones_nota on public.exi_retenciones (nota_id);
comment on table public.exi_retenciones is 'Parte de un lote liberado que todavía no se puede vender: retención parcial de Calidad o producto devuelto por decidir.';

create table public.exi_eventos (
  id bigint generated always as identity primary key,
  lote_id uuid not null references public.lotes_producidos(id) on delete cascade,
  reserva_id uuid references public.exi_reservas(id) on delete cascade,
  retencion_id uuid references public.exi_retenciones(id) on delete cascade,
  pedido_id uuid references public.pedidos(id) on delete set null,
  nota_id uuid references public.vl_notas(id) on delete set null,
  accion text not null check (accion in ('reservada', 'consumida', 'devuelta', 'liberada', 'retenida', 'aprobada', 'baja', 'carga_sobre_reserva', 'carga_sobre_retenido', 'salida_retenida', 'vuelve_tras_salida')),
  kg numeric(12,1) not null,
  motivo text,
  usuario_id uuid default auth.uid() references public.usuarios(id) on delete set null,
  creado_en timestamptz not null default now()
);
create index exi_eventos_lote on public.exi_eventos (lote_id, creado_en desc);
create index exi_eventos_reserva on public.exi_eventos (reserva_id);
create index exi_eventos_retencion on public.exi_eventos (retencion_id);
create index exi_eventos_pedido on public.exi_eventos (pedido_id);
create index exi_eventos_nota on public.exi_eventos (nota_id);

-- Solo se leen y escriben con las funciones de abajo.
alter table public.exi_politica enable row level security;
alter table public.exi_reservas enable row level security;
alter table public.exi_consumos enable row level security;
alter table public.exi_retenciones enable row level security;
alter table public.exi_eventos enable row level security;
revoke all on public.exi_politica, public.exi_reservas, public.exi_consumos, public.exi_retenciones, public.exi_eventos from public, anon, authenticated;

-- ───────────────────────── Cálculo único ─────────────────────────

-- Estados excluyentes de cada lote terminado, en kg.
create function public.exi__lotes(p_lotes uuid[] default null)
returns table (lote_id uuid, producto_id uuid, presentacion text, apto boolean, impedimento text, saldo_kg numeric, en_carga_kg numeric,
               retenido_kg numeric, reservado_kg numeric, disponible_kg numeric, sin_respaldo_kg numeric)
language sql stable security definer set search_path = public as $$
  with l as (
    select l.id, l.producto_id, l.presentacion, l.saldo_kg,
           case when l.estado = 'retenido' then 'Retenido' when l.estado = 'en_analisis' then 'En análisis'
                when l.estado = 'en_produccion' then 'En producción' when l.estado <> 'liberado' then 'Rechazado'
                when l.vence < public.erp__hoy() then 'Vencido' end as impedimento
      from public.lotes_producidos l
     where l.clase = 'terminado' and (p_lotes is null or l.id = any (p_lotes))
  ), carga as (
    select x.lote, sum(x.kg) as kg from (
      select c.lote_producido_id as lote, c.kg from public.cargas_lote c join public.asignaciones a on a.id = c.asignacion_id
       where c.lote_producido_id is not null and a.salida_porteria is null
         -- Un camión cancelado antes de salir sigue cargado en planta hasta que Almacén lo descarga y quita sus lotes.
         and (a.etapa in ('programado', 'cargado') or (a.etapa = 'cancelado' and not exists (
               select 1 from public.eventos v where v.asignacion_id = a.id and v.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'))))
      union all
      select c.lote_id, c.kg from public.vl_cargas c join public.vl_notas n on n.id = c.nota_id where n.estado = 'cargada' and not c.devuelta) x
     group by 1
  ), ret as (
    select r.lote_id as lote, sum(r.kg - r.resuelto_kg) as kg from public.exi_retenciones r where r.resuelto_kg < r.kg group by 1
  ), res as (
    select r.lote_id as lote, sum(r.kg - r.consumido_kg - r.liberado_kg) as kg from public.exi_reservas r where r.estado = 'activa' group by 1
  ), t as (
    select l.*, coalesce(carga.kg, 0) as carga, coalesce(res.kg, 0) as res,
           case when l.impedimento is not null then l.saldo_kg else least(l.saldo_kg, coalesce(ret.kg, 0)) end as retenido
      from l left join carga on carga.lote = l.id left join ret on ret.lote = l.id left join res on res.lote = l.id
  )
  select t.id, t.producto_id, t.presentacion, t.impedimento is null, t.impedimento, t.saldo_kg, t.carga, t.retenido,
         least(t.saldo_kg - t.retenido, t.res), greatest(t.saldo_kg - t.retenido - t.res, 0), greatest(t.res - (t.saldo_kg - t.retenido), 0)
    from t
$$;

-- El lote sirve para un pedido si es su producto, o una variante (calibre o clase) de su producto.
create function public.exi__producto_sirve(p_lote_producto uuid, p_pedido uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_lote_producto = p_pedido or exists (select 1 from public.productos where id = p_lote_producto and producto_base_id = p_pedido)
$$;

-- Kilos del pedido: comprometidos, ya cargados y reservados.
create function public.exi__pedido(p_pedido uuid, out tope_kg numeric, out cargado_kg numeric, out reservado_kg numeric, out pendiente_kg numeric, out por_reservar_kg numeric)
language sql stable security definer set search_path = public as $$
  with c as (
    select coalesce(sum(coalesce(a.kg_lotes, a.peso_bruto_kg - a.tara_kg,
                                 case when a.etapa <> 'programado' then a.toneladas_cargadas * 1000 end)), 0) as kg
      from public.programa_envios e join public.misiones m on m.envio_id = e.id join public.asignaciones a on a.mision_id = m.id
     where e.pedido_id = p_pedido and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
  ), r as (
    select coalesce(sum(kg - consumido_kg - liberado_kg), 0) as kg from public.exi_reservas where pedido_id = p_pedido and estado = 'activa'
  )
  select p.toneladas * 1000, c.kg, r.kg, greatest(p.toneladas * 1000 - c.kg, 0), greatest(p.toneladas * 1000 - c.kg - r.kg, 0)
    from public.pedidos p, c, r where p.id = p_pedido
$$;

create function public.exi__linea(p_linea uuid, out tope_kg numeric, out cargado_kg numeric, out reservado_kg numeric, out pendiente_kg numeric, out por_reservar_kg numeric)
language sql stable security definer set search_path = public as $$
  with c as (select coalesce(sum(kg), 0) as kg from public.vl_cargas where linea_id = p_linea and not devuelta),
       r as (select coalesce(sum(kg - consumido_kg - liberado_kg), 0) as kg from public.exi_reservas where linea_id = p_linea and estado = 'activa')
  select li.sacos * li.kg_unidad, c.kg, r.kg, greatest(li.sacos * li.kg_unidad - c.kg, 0), greatest(li.sacos * li.kg_unidad - c.kg - r.kg, 0)
    from public.vl_lineas li, c, r where li.id = p_linea
$$;

create function public.exi__pedido_de_asignacion(p_asignacion uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select e.pedido_id from public.asignaciones a join public.misiones m on m.id = a.mision_id join public.programa_envios e on e.id = m.envio_id where a.id = p_asignacion
$$;

create function public.exi__cantidad(p_presentacion text, p_kg numeric) returns text
language sql immutable set search_path = public as $$
  select case when p_presentacion = 'granel' then to_char(p_kg, 'FM999G999G990D0') || ' kg'
              else round(p_kg / public.kg_por_unidad(p_presentacion))::bigint || case when p_presentacion = 'big_bag_1200' then ' big bags' else ' sacos' end end
$$;

-- Cantidad escrita por la persona (sacos, big bags o kg) → kg.
create function public.exi__a_kg(p_presentacion text, p_cantidad numeric) returns numeric
language plpgsql immutable set search_path = public as $$
begin
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'Escriba la cantidad.'; end if;
  if p_presentacion = 'granel' then return round(p_cantidad, 1); end if;
  if p_cantidad <> trunc(p_cantidad) then raise exception 'Los sacos o big bags van en números enteros.'; end if;
  return p_cantidad * public.kg_por_unidad(p_presentacion);
end $$;

-- ───────────────────────── Reservas ─────────────────────────

create function public.exi_puede_reservar(p_cliente uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.puede_cargar() or (p_cliente is not null and public.puede_editar_pedidos(p_cliente))
$$;

-- p: {pedido_id | linea_id, envio_id, unidad_id, presentacion, lote_id, cantidad}. Sin lote, reparte por vencimiento más próximo.
-- Reserva hasta donde alcanza lo disponible y devuelve el faltante: dos personas a la vez nunca reservan más de lo que hay.
create function public.exi_reservar(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_pedido uuid := nullif(p ->> 'pedido_id', '')::uuid;
  v_linea uuid := nullif(p ->> 'linea_id', '')::uuid;
  v_envio uuid := nullif(p ->> 'envio_id', '')::uuid;
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_lote uuid := nullif(p ->> 'lote_id', '')::uuid;
  v_pres text := nullif(p ->> 'presentacion', '');
  ped public.pedidos; li public.vl_lineas; n public.vl_notas;
  v_producto uuid; v_pide numeric; v_tope numeric; v_falta numeric; v_toma numeric; v_id uuid; v_ids uuid[];
  v_lotes jsonb := '[]'; r record;
begin
  if (v_pedido is null) = (v_linea is null) then raise exception 'Elija el pedido o el producto de la nota de venta.'; end if;
  if v_pedido is not null then
    select * into ped from public.pedidos where id = v_pedido for update;
    if not found then raise exception 'No existe ese pedido.'; end if;
    if not public.exi_puede_reservar(ped.cliente_id) then raise exception 'No puede reservar para este pedido.' using errcode = '42501'; end if;
    if ped.estado not in ('confirmado', 'en_ejecucion') or ped.cerrado_en is not null then raise exception 'Solo se reserva para un pedido confirmado y abierto.'; end if;
    if ped.producto_id is null then raise exception 'El pedido no tiene un producto del catálogo: complételo antes de reservar.'; end if;
    if ped.presentacion is not null and v_pres is not null and v_pres <> ped.presentacion then raise exception 'El pedido es en otra presentación.'; end if;
    v_pres := coalesce(ped.presentacion, v_pres); v_producto := ped.producto_id;
    if v_envio is not null and not exists (select 1 from public.programa_envios where id = v_envio and pedido_id = v_pedido and estado not in ('cancelado', 'cumplido')) then
      raise exception 'Ese envío no es de este pedido o ya se cerró.';
    end if;
    v_tope := (public.exi__pedido(v_pedido)).por_reservar_kg + ped.toneladas * 10 * coalesce(ped.tolerancia_pct, 0);
  else
    select * into li from public.vl_lineas where id = v_linea;
    if not found then raise exception 'No existe ese producto de la nota.'; end if;
    select * into n from public.vl_notas where id = li.nota_id for update;
    if not public.exi_puede_reservar(null) then raise exception 'No puede reservar para esta nota.' using errcode = '42501'; end if;
    if n.estado not in ('por_aprobar', 'por_cobrar', 'lista') then raise exception 'La nota ya se cargó o se cerró.'; end if;
    v_pres := li.presentacion; v_producto := li.producto_id; v_unidad := n.unidad_id; v_envio := null;
    v_tope := (public.exi__linea(v_linea)).por_reservar_kg;
  end if;
  if v_unidad is not null and not exists (select 1 from public.unidades_negocio where id = v_unidad and activa) then raise exception 'Elija una planta activa.'; end if;
  if v_lote is not null then
    select l.presentacion into v_pres from public.lotes_producidos l
     where l.id = v_lote and l.clase = 'terminado' and public.exi__producto_sirve(l.producto_id, v_producto) and (v_pres is null or l.presentacion = v_pres);
    if not found then raise exception 'Ese lote es de otro producto o presentación.'; end if;
  end if;
  if v_pres is null then raise exception 'Elija la presentación.'; end if;
  v_pide := public.exi__a_kg(v_pres, (p ->> 'cantidad')::numeric);
  if v_pide > v_tope then raise exception 'Al pedido solo le falta reservar %.', public.exi__cantidad(v_pres, greatest(v_tope, 0)); end if;

  -- Bloquear en un orden fijo y recién después medir: la segunda persona ve lo que reservó la primera.
  select array_agg(x.id) into v_ids from (
    select l.id from public.lotes_producidos l
     where l.clase = 'terminado' and l.presentacion = v_pres and public.exi__producto_sirve(l.producto_id, v_producto)
       and (v_lote is null or l.id = v_lote) and l.saldo_kg > 0
     order by l.id for update) x;
  v_falta := v_pide;
  for r in select e.*, l.codigo, l.vence from public.exi__lotes(coalesce(v_ids, '{}')) e join public.lotes_producidos l on l.id = e.lote_id
            where e.disponible_kg > 0 order by l.vence nulls last, l.fecha_produccion, l.codigo loop
    v_toma := least(v_falta, r.disponible_kg);
    if v_pres <> 'granel' then v_toma := trunc(v_toma / public.kg_por_unidad(v_pres)) * public.kg_por_unidad(v_pres); end if;
    continue when v_toma <= 0;
    insert into public.exi_reservas (pedido_id, envio_id, linea_id, nota_id, unidad_id, lote_id, producto_id, presentacion, kg)
    values (v_pedido, v_envio, v_linea, li.nota_id, v_unidad, r.lote_id, r.producto_id, v_pres, v_toma) returning id into v_id;
    insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg) values (r.lote_id, v_id, v_pedido, li.nota_id, 'reservada', v_toma);
    v_lotes := v_lotes || jsonb_build_object('reserva_id', v_id, 'lote', r.codigo, 'kg', v_toma);
    v_falta := v_falta - v_toma;
    exit when v_falta <= 0;
  end loop;
  return jsonb_build_object('presentacion', v_pres, 'pedido_kg', v_pide, 'reservado_kg', v_pide - v_falta, 'faltante_kg', v_falta, 'lotes', v_lotes);
end $$;

create function public.exi__liberar(p_reserva uuid, p_kg numeric, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare r public.exi_reservas; v numeric;
begin
  select * into r from public.exi_reservas where id = p_reserva for update;
  v := least(coalesce(p_kg, r.kg), r.kg - r.consumido_kg - r.liberado_kg);
  if r.estado <> 'activa' or v <= 0 then return; end if;
  update public.exi_reservas set liberado_kg = liberado_kg + v, motivo_liberacion = left(p_motivo, 300),
         estado = case when consumido_kg + liberado_kg + v < kg then 'activa' else 'liberada' end where id = p_reserva;
  insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg, motivo)
  values (r.lote_id, r.id, r.pedido_id, r.nota_id, 'liberada', v, left(p_motivo, 300));
end $$;

create function public.exi_reserva_liberar(p_id uuid, p_cantidad numeric, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare r public.exi_reservas; v_kg numeric;
begin
  select * into r from public.exi_reservas where id = p_id for update;
  if not found then raise exception 'No existe esa reserva.'; end if;
  if not public.exi_puede_reservar((select cliente_id from public.pedidos where id = r.pedido_id)) then raise exception 'No puede liberar esta reserva.' using errcode = '42501'; end if;
  if r.estado <> 'activa' then raise exception 'La reserva ya se cargó o se liberó.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se libera la reserva.'; end if;
  if p_cantidad is not null then
    v_kg := public.exi__a_kg(r.presentacion, p_cantidad);
    if v_kg > r.kg - r.consumido_kg - r.liberado_kg then raise exception 'A la reserva solo le quedan %.', public.exi__cantidad(r.presentacion, r.kg - r.consumido_kg - r.liberado_kg); end if;
  end if;
  perform public.exi__liberar(p_id, v_kg, btrim(p_motivo));
end $$;

-- Cancelar o cerrar la venta libera solo lo que no se cargó.
create function public.exi__trg_venta_cerrada() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select x.id from public.exi_reservas x
            where x.estado = 'activa' and case tg_table_name when 'pedidos' then x.pedido_id when 'programa_envios' then x.envio_id else x.nota_id end = new.id loop
    perform public.exi__liberar(r.id, null, case tg_table_name when 'pedidos' then case when new.estado = 'cancelado' then 'Pedido cancelado' else 'Pedido cerrado' end
                                                               when 'programa_envios' then 'Envío cancelado' else 'Nota de venta cerrada' end);
  end loop;
  return null;
end $$;
create trigger exi_pedido_cerrado after update on public.pedidos for each row
  when (new.estado in ('cancelado', 'cumplido') or new.cerrado_en is not null) execute function public.exi__trg_venta_cerrada();
create trigger exi_envio_cancelado after update of estado on public.programa_envios for each row
  when (new.estado = 'cancelado' and old.estado <> 'cancelado') execute function public.exi__trg_venta_cerrada();
create trigger exi_nota_cerrada after update of estado on public.vl_notas for each row
  when (new.estado in ('cargada', 'salio', 'anulada', 'rechazada') and new.estado <> old.estado) execute function public.exi__trg_venta_cerrada();

-- ───────────────────────── Carga y devolución ─────────────────────────

-- Antes de cargar: ¿alcanza lo liberado sin tocar lo retenido ni lo reservado para otras ventas?
-- El bloqueo de Calidad no mira ventas, créditos, documentos ni reservas: solo el estado del producto.
create function public.exi_calidad_obligatoria() returns boolean
language sql stable security definer set search_path = public as $$
  select (select calidad_obligatoria from public.exi_politica) or public.lotes_bloquear_no_liberado()
$$;

-- Toda carga pasa por aquí (camión o venta local). Calidad y reservas se calculan siempre las dos: ninguna tapa a la otra.
create function public.exi__trg_antes_carga() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_pedido uuid := public.exi__pedido_de_asignacion(new.asignacion_id);
  v_kg numeric := -new.kg; e record; v_otros numeric; v_cod text;
  v_libre numeric; v_propio numeric; v_x_calidad numeric; v_x_reserva numeric; v_traba_c boolean; v_protege boolean;
begin
  select codigo into v_cod from public.lotes_producidos where id = new.lote_id for update;
  select * into e from public.exi__lotes(array[new.lote_id]);
  if not found then return new; end if;
  select coalesce(sum(kg - consumido_kg - liberado_kg), 0) into v_otros from public.exi_reservas
   where lote_id = new.lote_id and estado = 'activa'
     and case when pedido_id is not null then pedido_id is distinct from v_pedido else nota_id is distinct from new.nota_venta_id end;
  v_libre := e.saldo_kg - e.retenido_kg;                              -- liberado por Calidad
  v_propio := greatest(v_libre - v_otros, 0);                         -- liberado y sin reservar para otra venta
  v_x_calidad := greatest(v_kg - v_libre, 0);                         -- kilos pedidos que Calidad no liberó
  v_x_reserva := greatest(least(v_kg, v_libre) - v_propio, 0);        -- kilos pedidos que son de otra venta
  v_traba_c := v_x_calidad > 0 and public.exi_calidad_obligatoria();
  v_protege := (select proteger_reservas from public.exi_politica);
  if v_traba_c or (v_protege and v_x_reserva > 0) then
    raise exception 'Del lote % solo se cargan %:%.', v_cod, public.exi__cantidad(e.presentacion, case when v_protege then v_propio else v_libre end),
      concat_ws(' y',
        case when v_x_calidad > 0 then ' ' || case when e.apto then public.exi__cantidad(e.presentacion, e.retenido_kg) || ' están retenidos por Calidad' else 'el lote está «' || lower(e.impedimento) || '» y Calidad no lo liberó' end end,
        case when v_protege and v_x_reserva > 0 then ' ' || public.exi__cantidad(e.presentacion, least(v_otros, v_libre)) || ' están reservados para otra venta' end);
  end if;
  if v_x_calidad > 0 then
    insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg) values (new.lote_id, v_pedido, new.nota_venta_id, 'carga_sobre_retenido', v_x_calidad);
  end if;
  if v_x_reserva > 0 then
    insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg) values (new.lote_id, v_pedido, new.nota_venta_id, 'carga_sobre_reserva', v_x_reserva);
  end if;
  return new;
end $$;
create trigger movimientos_lote_exi_antes before insert on public.movimientos_lote for each row when (new.tipo = 'carga') execute function public.exi__trg_antes_carga();

-- Un lote escrito a mano no esquiva a Calidad: si ese código existe en inventario y no está liberado, tampoco se carga.
create function public.exi__trg_lote_a_mano() returns trigger
language plpgsql security definer set search_path = public as $$
declare e record;
begin
  select x.* into e from public.lotes_producidos l cross join lateral public.exi__lotes(array[l.id]) x where l.clase = 'terminado' and l.codigo = upper(btrim(new.lote)) and not x.apto limit 1;
  if not found then return new; end if;
  if public.exi_calidad_obligatoria() then raise exception 'El lote % está «%» y Calidad no lo liberó: no se carga.', new.lote, lower(e.impedimento); end if;
  insert into public.exi_eventos (lote_id, pedido_id, accion, kg) values (e.lote_id, public.exi__pedido_de_asignacion(new.asignacion_id), 'carga_sobre_retenido', coalesce(new.kg, 0));
  return new;
end $$;
create trigger cargas_lote_exi_a_mano before insert on public.cargas_lote for each row when (new.lote_producido_id is null) execute function public.exi__trg_lote_a_mano();

-- Lo que Calidad objeta de un camión o de una venta local YA cargados. Se mira el producto en el momento de salir, no el día de la carga:
-- retenido, en análisis, rechazado, liberación revocada o vencido mientras esperaba, y la parte retenida que ya está arriba del camión.
-- Una carga sin lote de inventario no se puede verificar: tampoco se da por buena.
create function public.exi__salida_observada(p_asignacion uuid, p_nota uuid)
returns table (lote_id uuid, codigo text, causa text, kg numeric)
language sql stable security definer set search_path = public as $$
  with c as (
    select coalesce(x.lote_producido_id, (select l.id from public.lotes_producidos l where l.clase = 'terminado' and l.codigo = upper(btrim(x.lote)) limit 1)) as lote, btrim(x.lote) as escrito, x.kg
      from public.cargas_lote x where x.asignacion_id = p_asignacion
    union all
    select v.lote_id, null, v.kg from public.vl_cargas v where v.nota_id = p_nota and not v.devuelta
  ), g as (select c.lote, case when c.lote is null then c.escrito end as escrito, sum(c.kg) as kg from c group by 1, 2)
  select g.lote, coalesce(l.codigo, g.escrito),
         case when g.lote is null then 'sin lote de inventario'
              when coalesce(e.impedimento, case when l.estado <> 'liberado' then l.estado end) is not null then lower(coalesce(e.impedimento, l.estado))
              else 'retenido en parte' end,
         case when g.lote is null or e.impedimento is not null or l.estado <> 'liberado' then g.kg else least(g.kg, r.kg - e.saldo_kg) end
    from g left join public.lotes_producidos l on l.id = g.lote
    left join lateral public.exi__lotes(array[g.lote]) e on g.lote is not null
    -- Lo retenido que no está en el piso está cargado: mientras no se resuelva, cualquier camión con ese lote puede llevarlo.
    left join lateral (select coalesce(sum(t.kg - t.resuelto_kg), 0) as kg from public.exi_retenciones t where t.lote_id = g.lote and t.resuelto_kg < t.kg) r on true
   where g.lote is null or e.impedimento is not null or l.estado <> 'liberado' or r.kg > e.saldo_kg
  union all
  select null, null, 'sin lotes registrados', null
    from public.asignaciones a where a.id = p_asignacion and coalesce(a.tramo, 1) = 1 and not exists (select 1 from public.cargas_lote x where x.asignacion_id = a.id)
$$;

-- Lo mismo en palabras para Portería. Vacío si Calidad no es obligatoria: entonces solo queda el aviso.
create function public.exi__salida_pendientes(p_asignacion uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select case when public.exi_calidad_obligatoria() then coalesce((select array_agg('Calidad: ' || coalesce('lote ' || o.codigo || ' ', '') || o.causa order by o.codigo) from public.exi__salida_observada(p_asignacion, null) o), '{}') else '{}' end
$$;

-- Portería no autoriza la salida de un producto que Calidad objeta, aunque Comercial o Finanzas la hayan autorizado.
-- Si el camión ya se fue igual, la salida se registra como irregular (con motivo, desde Portería) o por el teléfono del chofer: queda el aviso.
create function public.exi__trg_salida() returns trigger
language plpgsql security definer set search_path = public as $$
declare r record; v_local boolean := tg_table_name = 'vl_notas'; j jsonb := to_jsonb(new);
begin
  for r in select * from public.exi__salida_observada(case when not v_local then new.id end, case when v_local then new.id end) loop
    if public.exi_calidad_obligatoria() and (v_local or (j ->> 'salida_porteria' is not null and coalesce((j ->> 'salida_porteria_autorizada')::boolean, true))) then
      if r.lote_id is null then raise exception 'No puede salir: %. Almacén debe registrar el lote de inventario para que Calidad lo verifique.',
        case when r.codigo is null then 'el camión no tiene lotes registrados' else 'el lote ' || r.codigo || ' no está en inventario' end; end if;
      raise exception 'No puede salir: el lote % está % y Calidad no lo liberó. Quítelo de la carga o pida su liberación.', r.codigo, r.causa;
    end if;
    if r.lote_id is not null then
      insert into public.exi_eventos (lote_id, pedido_id, nota_id, accion, kg, motivo)
      values (r.lote_id, case when not v_local then public.exi__pedido_de_asignacion(new.id) end, case when v_local then new.id end, 'salida_retenida', r.kg, 'Salió ' || r.causa);
    end if;
  end loop;
  return new;
end $$;
create trigger asignaciones_exi_salida before update of etapa, salida_porteria on public.asignaciones for each row
  when (old.etapa in ('programado', 'cargado') and old.salida_porteria is null and new.etapa <> 'cancelado' and (new.salida_porteria is not null or new.etapa not in ('programado', 'cargado')))
  execute function public.exi__trg_salida();
create trigger vl_notas_exi_salida before update of estado on public.vl_notas for each row when (old.estado = 'cargada' and new.estado = 'salio') execute function public.exi__trg_salida();

-- Al cargar, la reserva de esa venta y ese lote se convierte en salida. Al quitar la carga, vuelve a la reserva.
-- Lo que devuelve el cliente queda retenido hasta que Calidad decide.
create function public.exi__trg_despues_mov() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_pedido uuid := public.exi__pedido_de_asignacion(new.asignacion_id);
  v_resta numeric := abs(new.kg); v numeric; v_id uuid; n public.vl_notas; r record;
begin
  if new.tipo = 'devolucion' and new.nota_venta_id is not null then
    select * into n from public.vl_notas where id = new.nota_venta_id;
    if n.estado = 'salio' then
      insert into public.exi_retenciones (lote_id, origen, kg, motivo, movimiento_id, nota_id)
      values (new.lote_id, 'devolucion', new.kg, 'Devuelto por el cliente · ' || n.codigo, new.id, n.id) returning id into v_id;
      insert into public.exi_eventos (lote_id, retencion_id, nota_id, accion, kg, motivo) values (new.lote_id, v_id, n.id, 'retenida', new.kg, 'Devuelto por el cliente · ' || n.codigo);
      return null;
    end if;
  end if;
  -- Quitar un lote de un camión que ya salió repone el saldo: puede ser una corrección, pero hay que contarlo.
  if new.tipo = 'devolucion' and exists (select 1 from public.asignaciones a where a.id = new.asignacion_id and (a.salida_porteria is not null or a.etapa not in ('programado', 'cargado', 'cancelado'))) then
    insert into public.exi_eventos (lote_id, pedido_id, accion, kg) values (new.lote_id, v_pedido, 'vuelve_tras_salida', new.kg);
  end if;
  if v_pedido is null and new.nota_venta_id is null then return null; end if;
  if new.tipo = 'carga' then
    for r in select x.* from public.exi_reservas x where x.lote_id = new.lote_id and x.estado = 'activa'
                and (x.pedido_id = v_pedido or x.nota_id = new.nota_venta_id) order by x.registrado_en, x.numero for update loop
      v := least(v_resta, r.kg - r.consumido_kg - r.liberado_kg);
      update public.exi_reservas set consumido_kg = consumido_kg + v, estado = case when consumido_kg + v + liberado_kg < kg then 'activa' else 'consumida' end where id = r.id;
      insert into public.exi_consumos (reserva_id, movimiento_id, kg) values (r.id, new.id, v);
      insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg) values (r.lote_id, r.id, r.pedido_id, r.nota_id, 'consumida', v);
      v_resta := v_resta - v;
      exit when v_resta <= 0;
    end loop;
  else
    for r in select x.*, s.kg as usado from public.exi_reservas x
               join lateral (select sum(c.kg) as kg from public.exi_consumos c join public.movimientos_lote m on m.id = c.movimiento_id
                              where c.reserva_id = x.id and m.asignacion_id is not distinct from new.asignacion_id and m.nota_venta_id is not distinct from new.nota_venta_id) s on s.kg > 0
              where x.lote_id = new.lote_id and x.estado <> 'liberada' order by x.registrado_en desc, x.numero desc for update of x loop
      v := least(v_resta, r.usado);
      update public.exi_reservas set consumido_kg = consumido_kg - v, estado = 'activa' where id = r.id;
      insert into public.exi_consumos (reserva_id, movimiento_id, kg) values (r.id, new.id, -v);
      insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg) values (r.lote_id, r.id, r.pedido_id, r.nota_id, 'devuelta', v);
      v_resta := v_resta - v;
      exit when v_resta <= 0;
    end loop;
  end if;
  return null;
end $$;
create trigger movimientos_lote_exi_despues after insert on public.movimientos_lote for each row when (new.tipo in ('carga', 'devolucion')) execute function public.exi__trg_despues_mov();

-- ───────────────────────── Calidad ─────────────────────────

create function public.exi_retener(p_lote uuid, p_cantidad numeric, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare e record; v_kg numeric; v_libre numeric; v_id uuid;
begin
  if not public.puede_registrar_lotes() then raise exception 'No puede retener lotes.' using errcode = '42501'; end if;
  perform 1 from public.lotes_producidos where id = p_lote for update;
  select * into e from public.exi__lotes(array[p_lote]);
  if not found then raise exception 'No existe ese lote terminado.'; end if;
  if not e.apto then raise exception 'El lote completo ya está sin liberar.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se retiene.'; end if;
  v_kg := public.exi__a_kg(e.presentacion, p_cantidad);
  -- Alcanza también lo cargado que todavía no salió: esa parte frena al camión.
  v_libre := e.saldo_kg + e.en_carga_kg - (select coalesce(sum(kg - resuelto_kg), 0) from public.exi_retenciones where lote_id = p_lote and resuelto_kg < kg);
  if v_kg > v_libre then raise exception 'Solo se pueden retener %.', public.exi__cantidad(e.presentacion, greatest(v_libre, 0)); end if;
  insert into public.exi_retenciones (lote_id, origen, kg, motivo) values (p_lote, 'calidad', v_kg, btrim(p_motivo)) returning id into v_id;
  insert into public.exi_eventos (lote_id, retencion_id, accion, kg, motivo) values (p_lote, v_id, 'retenida', v_kg, btrim(p_motivo));
  return v_id;
end $$;

-- Libera una parte del lote con los mismos requisitos de la liberación completa; el resto sigue retenido.
create function public.exi_liberar_parcial(p_lote uuid, p_cantidad numeric, p_motivo text, p_nave text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare l public.lotes_producidos; v_kg numeric; v_antes numeric; v_id uuid;
begin
  if not public.puede_registrar_lotes() then raise exception 'No puede liberar lotes.' using errcode = '42501'; end if;
  select * into l from public.lotes_producidos where id = p_lote and clase = 'terminado' for update;
  if not found then raise exception 'No existe ese lote terminado.'; end if;
  if l.estado = 'liberado' then raise exception 'El lote ya está liberado: decida sobre su parte retenida.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Escriba por qué se libera solo una parte.'; end if;
  v_kg := public.exi__a_kg(l.presentacion, p_cantidad);
  select coalesce(sum(kg - resuelto_kg), 0) into v_antes from public.exi_retenciones where lote_id = p_lote and resuelto_kg < kg;
  if v_kg >= l.saldo_kg - v_antes then raise exception 'Para liberar todo use «Liberar» en la ficha del lote. Una parte es menos de %.', public.exi__cantidad(l.presentacion, l.saldo_kg - v_antes); end if;
  perform public.decidir_lote(p_lote, 'liberar', btrim(p_motivo), p_nave);
  insert into public.exi_retenciones (lote_id, origen, kg, motivo) values (p_lote, 'calidad', l.saldo_kg - v_antes - v_kg, left('Liberación parcial · ' || btrim(p_motivo), 300)) returning id into v_id;
  insert into public.exi_eventos (lote_id, retencion_id, accion, kg, motivo) values (p_lote, v_id, 'retenida', l.saldo_kg - v_antes - v_kg, left('Liberación parcial · ' || btrim(p_motivo), 300));
  return v_id;
end $$;

create function public.exi__resolver(p_id uuid, p_kg numeric, p_accion text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare t public.exi_retenciones;
begin
  update public.exi_retenciones set resuelto_kg = least(kg, resuelto_kg + p_kg) where id = p_id returning * into t;
  insert into public.exi_eventos (lote_id, retencion_id, nota_id, accion, kg, motivo) values (t.lote_id, t.id, t.nota_id, p_accion, p_kg, p_motivo);
end $$;

-- «liberar» vuelve a disponible; «baja» la descuenta del lote con el ajuste de siempre (si pasa el límite, espera aprobación).
create function public.exi_retencion_decidir(p_id uuid, p_decision text, p_cantidad numeric, p_motivo text) returns text
language plpgsql security definer set search_path = public as $$
declare t public.exi_retenciones; l public.lotes_producidos; v_kg numeric; v jsonb;
begin
  if not public.puede_registrar_lotes() then raise exception 'No puede decidir sobre lotes retenidos.' using errcode = '42501'; end if;
  select r.* into t from public.exi_retenciones r where r.id = p_id;
  if not found then raise exception 'No existe esa retención.'; end if;
  select * into l from public.lotes_producidos where id = t.lote_id for update;
  select * into t from public.exi_retenciones where id = p_id for update;
  if t.resuelto_kg >= t.kg then raise exception 'Esa retención ya se resolvió.'; end if;
  if t.solicitud_id is not null then raise exception 'La baja espera aprobación en Ajustes por aprobar.'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Explique la decisión (al menos 10 letras).'; end if;
  v_kg := case when p_cantidad is null then t.kg - t.resuelto_kg else public.exi__a_kg(l.presentacion, p_cantidad) end;
  if v_kg > t.kg - t.resuelto_kg then raise exception 'Solo quedan % retenidos.', public.exi__cantidad(l.presentacion, t.kg - t.resuelto_kg); end if;
  if p_decision = 'liberar' then
    perform public.exi__resolver(p_id, v_kg, 'aprobada', btrim(p_motivo));
    return 'liberada';
  elsif p_decision = 'baja' then
    v := public.ajustar_lote(l.id, -case when l.presentacion = 'granel' then v_kg else v_kg / public.kg_por_unidad(l.presentacion) end, 'merma', btrim(p_motivo));
    if v ->> 'estado' = 'pendiente' then
      update public.exi_retenciones set solicitud_id = (v ->> 'solicitud')::uuid where id = p_id;
      return 'por_aprobar';
    end if;
    perform public.exi__resolver(p_id, v_kg, 'baja', btrim(p_motivo));
    return 'baja';
  end if;
  raise exception 'Elija liberar o dar de baja.';
end $$;

create function public.exi__trg_solicitud() returns trigger
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from public.exi_retenciones where solicitud_id = new.id for update;
  if v_id is null then return null; end if;
  if new.estado = 'aprobada' then perform public.exi__resolver(v_id, abs(new.kg), 'baja', new.motivo); end if;
  update public.exi_retenciones set solicitud_id = null where id = v_id;
  return null;
end $$;
create trigger exi_solicitud_resuelta after update of estado on public.ajustes_lote_solicitudes for each row
  when (old.estado = 'pendiente' and new.estado <> 'pendiente') execute function public.exi__trg_solicitud();

-- ───────────────────────── Consultas ─────────────────────────

create function public.exi_politica_ver() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('proteger_reservas', proteger_reservas, 'calidad_obligatoria', public.exi_calidad_obligatoria(), 'puede', public.erp_es_gg() or public.es_administrador())
    from public.exi_politica where public.es_personal()
$$;

-- Cada interruptor se cambia por separado; el que no se indica queda igual.
create function public.exi_politica_guardar(p_proteger boolean default null, p_calidad boolean default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (public.erp_es_gg() or public.es_administrador()) then raise exception 'Estos controles los define Gerencia.' using errcode = '42501'; end if;
  if p_proteger is null and p_calidad is null then raise exception 'Elija una opción.'; end if;
  update public.exi_politica set proteger_reservas = coalesce(p_proteger, proteger_reservas), calidad_obligatoria = coalesce(p_calidad, calidad_obligatoria), actualizado_por = auth.uid(), actualizado_en = now();
end $$;

create function public.exi_existencias() returns table (
  lote_id uuid, codigo text, producto_id uuid, producto text, presentacion text, kg_unidad numeric, nave text, vence date, impedimento text,
  fisico_kg numeric, retenido_kg numeric, reservado_kg numeric, disponible_kg numeric, en_carga_kg numeric, sin_respaldo_kg numeric)
language sql stable security definer set search_path = public as $$
  select l.id, l.codigo, l.producto_id, pr.nombre, l.presentacion, public.kg_por_unidad(l.presentacion), l.nave, l.vence, e.impedimento,
         e.saldo_kg + e.en_carga_kg, e.retenido_kg, e.reservado_kg, e.disponible_kg, e.en_carga_kg, e.sin_respaldo_kg
    from public.exi__lotes() e join public.lotes_producidos l on l.id = e.lote_id join public.productos pr on pr.id = l.producto_id
   where public.es_personal() and (e.saldo_kg > 0 or e.en_carga_kg > 0 or e.sin_respaldo_kg > 0)
   order by pr.nombre, l.vence nulls last, l.codigo
$$;

-- Un comercial con cartera propia no ve el nombre de las ventas ajenas.
create function public.exi_reservas_lista(p_estado text default 'activa', p_pedido uuid default null, p_lote uuid default null) returns table (
  id uuid, numero bigint, venta text, cliente text, pedido_id uuid, nota_id uuid, envio integer, planta text, lote_id uuid, lote text, producto text, presentacion text,
  kg numeric, consumido_kg numeric, liberado_kg numeric, pendiente_kg numeric, estado text, motivo text, sin_respaldo boolean, registro text, registrado_en timestamptz, puede boolean, fecha date, lote_vencido boolean, venta_cerrada boolean)
language sql stable security definer set search_path = public as $$
  select r.id, r.numero, case when v.ve then coalesce(p.codigo, n.codigo) else 'Otra venta' end, case when v.ve then coalesce(c.razon_social, t.nombre) end,
         case when v.ve then r.pedido_id end, case when v.ve then r.nota_id end, e.numero::integer, un.nombre, r.lote_id, l.codigo, pr.nombre, r.presentacion,
         r.kg, r.consumido_kg, r.liberado_kg, r.kg - r.consumido_kg - r.liberado_kg, r.estado, r.motivo_liberacion, r.estado = 'activa' and x.sin_respaldo_kg > 0,
         us.nombre, r.registrado_en, r.estado = 'activa' and public.exi_puede_reservar(p.cliente_id),
         case when p.id is not null then coalesce(e.fecha_carga_planificada, (select min(z.fecha_carga_planificada) from public.programa_envios z where z.pedido_id = p.id and z.estado in ('planificado', 'pendiente')), p.entrega_hasta)
              else coalesce(n.fecha_entrega, n.fecha) end,
         coalesce(l.vence < public.erp__hoy(), false), coalesce(p.cerrado_en is not null or p.estado in ('cancelado', 'cumplido') or n.estado in ('anulada', 'rechazada', 'salio'), false)
    from public.exi_reservas r
    join public.lotes_producidos l on l.id = r.lote_id join public.productos pr on pr.id = r.producto_id
    left join public.pedidos p on p.id = r.pedido_id left join public.clientes c on c.id = p.cliente_id left join public.programa_envios e on e.id = r.envio_id
    left join public.vl_notas n on n.id = r.nota_id left join public.terceros t on t.id = n.tercero_id
    left join public.unidades_negocio un on un.id = r.unidad_id left join public.usuarios us on us.id = r.registrado_por
    left join lateral public.exi__lotes(array[r.lote_id]) x on r.estado = 'activa'
    cross join lateral (select not public.solo_clientes_propios() or (p.cliente_id is not null and public.cliente_propio(p.cliente_id)) as ve) v
   where public.es_personal() and (p_estado is null or r.estado = p_estado) and (p_pedido is null or r.pedido_id = p_pedido and v.ve) and (p_lote is null or r.lote_id = p_lote)
   order by r.registrado_en desc, r.numero desc limit 500
$$;

create function public.exi_retenciones_lista(p_lote uuid default null) returns table (
  id uuid, lote_id uuid, lote text, producto text, presentacion text, origen text, kg numeric, pendiente_kg numeric, motivo text, nota text, por_aprobar boolean, registro text, registrado_en timestamptz, puede boolean)
language sql stable security definer set search_path = public as $$
  select r.id, r.lote_id, l.codigo, pr.nombre, l.presentacion, r.origen, r.kg, r.kg - r.resuelto_kg, r.motivo, n.codigo, r.solicitud_id is not null, us.nombre, r.registrado_en, public.puede_registrar_lotes()
    from public.exi_retenciones r join public.lotes_producidos l on l.id = r.lote_id join public.productos pr on pr.id = l.producto_id
    left join public.vl_notas n on n.id = r.nota_id left join public.usuarios us on us.id = r.registrado_por
   where public.es_personal() and r.resuelto_kg < r.kg and (p_lote is null or r.lote_id = p_lote) order by r.registrado_en
$$;

-- Compromisos por fecha. Lo disponible se reparte por orden de fecha: el faltante es lo que hay que producir o liberar.
create function public.exi_compromisos() returns table (
  tipo text, id uuid, linea_id uuid, venta text, cliente text, producto_id uuid, producto text, presentacion text, fecha date, prioridad text,
  tope_kg numeric, cargado_kg numeric, reservado_kg numeric, por_reservar_kg numeric, disponible_kg numeric, faltante_kg numeric, retenido_kg numeric, puede boolean,
  por_liberar_kg numeric, por_producir_kg numeric, de_otros_kg numeric)
language sql stable security definer set search_path = public as $$
  with stock as (
    select l.producto_id, pr.producto_base_id, l.presentacion, sum(l.disponible_kg) as disp, sum(l.retenido_kg) as ret, sum(l.reservado_kg) as res
      from public.exi__lotes() l join public.productos pr on pr.id = l.producto_id group by 1, 2, 3
  ), v as (
    select 'pedido' as tipo, p.id, null::uuid as linea, p.codigo as venta, c.razon_social as cliente, p.cliente_id, p.producto_id, coalesce(pr.nombre, p.producto) as producto, p.presentacion,
           coalesce((select min(e.fecha_carga_planificada) from public.programa_envios e where e.pedido_id = p.id and e.estado in ('planificado', 'pendiente')), p.entrega_hasta) as fecha,
           p.prioridad, x.*
      from public.pedidos p join public.clientes c on c.id = p.cliente_id left join public.productos pr on pr.id = p.producto_id cross join lateral public.exi__pedido(p.id) x
     where p.estado in ('confirmado', 'en_ejecucion') and p.cerrado_en is null
    union all
    select 'nota', n.id, li.id, n.codigo, t.nombre, null, li.producto_id, pr.nombre, li.presentacion, coalesce(n.fecha_entrega, n.fecha), 'normal', x.*
      from public.vl_notas n join public.vl_lineas li on li.nota_id = n.id join public.productos pr on pr.id = li.producto_id left join public.terceros t on t.id = n.tercero_id
      cross join lateral public.exi__linea(li.id) x where n.estado in ('por_aprobar', 'por_cobrar', 'lista')
  ), a as (
    select v.*, coalesce((select sum(s.disp) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as disp,
           coalesce((select sum(s.ret) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as ret,
           coalesce((select sum(s.res) from stock s where (s.producto_id = v.producto_id or s.producto_base_id = v.producto_id) and (v.presentacion is null or s.presentacion = v.presentacion)), 0) as res,
           coalesce(sum(v.por_reservar_kg) over (partition by v.producto_id order by v.fecha, case v.prioridad when 'urgente' then 0 when 'alta' then 1 else 2 end, v.venta, v.linea
                                                 rows between unbounded preceding and 1 preceding), 0) as antes
      from v
  ), f as (
    -- Primero se reparte lo disponible y, para lo que falta, lo retenido; el resto hay que producirlo.
    select a.*, greatest(a.por_reservar_kg - greatest(a.disp - a.antes, 0), 0) as falta, greatest(a.antes - a.disp, 0) as falta_antes from a
  )
  select a.tipo, a.id, a.linea, a.venta, a.cliente, a.producto_id, a.producto, a.presentacion, a.fecha, a.prioridad, a.tope_kg, a.cargado_kg, a.reservado_kg, a.por_reservar_kg,
         a.disp, a.falta, a.ret, public.exi_puede_reservar(a.cliente_id),
         least(a.falta, greatest(a.ret - a.falta_antes, 0)), a.falta - least(a.falta, greatest(a.ret - a.falta_antes, 0)), least(a.falta, greatest(a.res - a.reservado_kg, 0))
    from f a
   where public.es_personal() and (not public.solo_clientes_propios() or (a.cliente_id is not null and public.cliente_propio(a.cliente_id)))
     and (a.pendiente_kg > 0 or a.reservado_kg > 0)
   order by a.fecha, a.venta, a.linea
$$;

-- Cuánto de cada lote puede subir a ese camión sin tocar lo retenido ni lo reservado para otra venta. «propio» es lo reservado para su pedido.
create function public.exi_para_cargar(p_asignacion uuid) returns table (lote_id uuid, libre_kg numeric, propio_kg numeric)
language sql stable security definer set search_path = public as $$
  select x.lote_id, x.disponible_kg + least(p.kg, greatest(0, x.saldo_kg - x.retenido_kg - x.disponible_kg)), p.kg
    from public.exi__lotes() x
    cross join lateral (select coalesce(sum(r.kg - r.consumido_kg - r.liberado_kg), 0) as kg from public.exi_reservas r
                         where r.lote_id = x.lote_id and r.estado = 'activa' and r.pedido_id = public.exi__pedido_de_asignacion(p_asignacion)) p
   where public.puede_cargar() and x.apto and x.saldo_kg > 0
$$;

-- Vínculos que faltan: se señalan con su dato original, no se corrigen solos.
create function public.exi_vinculos(p_dias integer default 90) returns table (caso text, referencia text, mision_id uuid, lote_id uuid, detalle text, kg numeric, fecha timestamptz)
language sql stable security definer set search_path = public as $$
  with a as (
    select a.*, m.codigo as mision, v.placa, coalesce(a.fin_carga, a.salida_porteria, a.creado_en) as cuando
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and (not public.solo_clientes_propios() or public.asignacion_propia(a.id))
       and coalesce(a.fin_carga, a.salida_porteria, a.creado_en) > now() - make_interval(days => greatest(1, least(coalesce(p_dias, 90), 730)))
  )
  select x.* from (
    select 'lote_a_mano', a.mision || coalesce(' · ' || a.placa, ''), a.mision_id, null::uuid, 'Lote ' || c.lote || ' escrito a mano', c.kg, c.creado_en
      from a join public.cargas_lote c on c.asignacion_id = a.id where c.lote_producido_id is null and a.etapa <> 'cancelado'
    union all
    select 'sin_lote', a.mision || coalesce(' · ' || a.placa, ''), a.mision_id, null, 'Salió sin lotes registrados', coalesce(a.peso_bruto_kg - a.tara_kg, a.toneladas_cargadas * 1000), a.cuando
      from a where a.etapa not in ('programado', 'cancelado') and not exists (select 1 from public.cargas_lote c where c.asignacion_id = a.id)
    union all
    select 'carga_cancelada', a.mision || coalesce(' · ' || a.placa, ''), a.mision_id, c.lote_producido_id, 'Camión cancelado con el lote ' || c.lote || ' todavía cargado: descárguelo y quítelo en Preparación y carga', c.kg, a.cuando
      from a join public.cargas_lote c on c.asignacion_id = a.id where a.etapa = 'cancelado' and c.lote_producido_id is not null
    union all
    select 'saldo', l.codigo, null, l.id, 'El saldo no coincide con la suma de sus movimientos', l.saldo_kg - s.kg, l.actualizado_en
      from public.lotes_producidos l join lateral (select coalesce(sum(kg), 0) as kg from public.movimientos_lote where lote_id = l.id) s on s.kg <> l.saldo_kg where l.clase = 'terminado'
    union all
    select 'sin_respaldo', l.codigo, null, l.id, 'Hay reservas por más de lo que queda liberado', e.sin_respaldo_kg, l.actualizado_en
      from public.exi__lotes() e join public.lotes_producidos l on l.id = e.lote_id where e.sin_respaldo_kg > 0
    union all
    select v.accion, l.codigo, null, v.lote_id, case v.accion when 'carga_sobre_reserva' then 'Se cargó producto reservado para otra venta' when 'salida_retenida' then 'Salió con el lote sin liberar' when 'vuelve_tras_salida' then 'Volvió al saldo desde un camión que ya había salido: cuente el lote' else 'Se cargó producto que Calidad no liberó' end, v.kg, v.creado_en
      from public.exi_eventos v join public.lotes_producidos l on l.id = v.lote_id
     where v.accion in ('carga_sobre_reserva', 'carga_sobre_retenido', 'salida_retenida', 'vuelve_tras_salida') and v.creado_en > now() - make_interval(days => greatest(1, least(coalesce(p_dias, 90), 730)))
  ) x (caso, referencia, mision_id, lote_id, detalle, kg, fecha)
   where public.es_personal() order by x.fecha desc limit 300
$$;

-- Lo que la trazabilidad no mostraba: ventas locales, devoluciones, reservas y el cuadre de kilos del lote.
create function public.exi_lote(p_lote uuid, p_lotes uuid[] default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_cadena uuid[] := array[p_lote] || coalesce(p_lotes, '{}'); v jsonb;
begin
  if not public.es_personal() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  select jsonb_build_object(
    'estado', (select to_jsonb(e) from public.exi__lotes(array[p_lote]) e),
    'cuadre', (select coalesce(jsonb_agg(jsonb_build_object('tipo', q.tipo, 'kg', q.kg) order by q.tipo), '[]') from (select tipo, sum(kg) as kg from public.movimientos_lote where lote_id = p_lote group by tipo) q),
    'ventas', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'nota', case when s.ve then n.codigo else 'Otra venta' end, 'cliente', case when s.ve then t.nombre end, 'fecha', c.registrado_en,
                                                            'placa', n.placa, 'kg', c.kg, 'sacos', c.sacos, 'estado', n.estado, 'devuelta', c.devuelta) order by c.registrado_en), '[]')
                 from public.vl_cargas c join public.vl_notas n on n.id = c.nota_id join public.lotes_producidos l on l.id = c.lote_id left join public.terceros t on t.id = n.tercero_id
                 cross join (select not public.solo_clientes_propios() as ve) s where c.lote_id = any (v_cadena)),
    'devoluciones', (select coalesce(jsonb_agg(jsonb_build_object('lote', l.codigo, 'nota', case when s.ve then n.codigo else 'Otra venta' end, 'fecha', m.creado_en, 'kg', m.kg,
                                                                  'pendiente_kg', coalesce(r.kg - r.resuelto_kg, 0)) order by m.creado_en), '[]')
                       from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id join public.vl_notas n on n.id = m.nota_venta_id
                       left join public.exi_retenciones r on r.movimiento_id = m.id cross join (select not public.solo_clientes_propios() as ve) s
                      where m.tipo = 'devolucion' and m.lote_id = any (v_cadena)),
    'historial', (select coalesce(jsonb_agg(to_jsonb(h) order by h.creado_en desc), '[]') from (
                    select v.accion, v.kg, v.motivo, v.creado_en, u.nombre as usuario,
                           case when not public.solo_clientes_propios() then coalesce(p.codigo, n.codigo) end as venta
                      from public.exi_eventos v left join public.usuarios u on u.id = v.usuario_id left join public.pedidos p on p.id = v.pedido_id left join public.vl_notas n on n.id = v.nota_id
                     where v.lote_id = p_lote order by v.creado_en desc, v.id desc limit 50) h)) into v;
  return v;
end $$;

-- ───────────────────────── Permisos ─────────────────────────
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as firma, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname like 'exi\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.firma);
    if f.proname not like 'exi\_\_%' then execute format('grant execute on function %s to authenticated', f.firma); end if;
  end loop;
end $$;
