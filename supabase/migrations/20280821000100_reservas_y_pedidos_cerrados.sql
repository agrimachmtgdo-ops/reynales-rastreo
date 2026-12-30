-- Reservas sin duplicar y pedidos cerrados que no se reabren solos (decisiones 4 y 6 de Gerencia).
-- 1) Reservar y cargar para un mismo pedido van uno detrás de otro: el tope y la tolerancia se miden con lo ya confirmado.
-- 2) Un reintento con el mismo identificador no reserva ni carga otra vez: devuelve lo que se hizo la primera.
-- 3) Con el pedido cerrado o cancelado, quitar una carga devuelve los kilos a disponible; la reserva no revive y queda anotado.
-- 4) Un pedido cumplido o cerrado solo se reabre con motivo (gerencia o administrador); la reserva se reabre aparte.
-- 5) Comprobación previa: qué pasaría al proteger las reservas. No enciende nada: exi_politica.proteger_reservas no se toca.
-- No cambia reservas, saldos ni pedidos existentes.
-- Reversión: supabase/revertir/20280821000100_reservas_y_pedidos_cerrados.sql

-- ───────────────────────── Una sola vez ─────────────────────────

create table public.exi_solicitudes (
  uid text primary key check (length(uid) between 8 and 100),
  clase text not null check (clase in ('reserva', 'carga', 'reabrir_reserva')),
  usuario_id uuid default auth.uid() references public.usuarios(id) on delete set null,
  resultado jsonb not null,
  creado_en timestamptz not null default now()
);
comment on table public.exi_solicitudes is 'Reservas y cargas ya atendidas, por el identificador que manda la pantalla: un reintento devuelve el mismo resultado.';
alter table public.exi_solicitudes enable row level security;
revoke all on public.exi_solicitudes from public, anon, authenticated;
create index exi_solicitudes_usuario on public.exi_solicitudes (usuario_id);

-- Espera a la solicitud igual que esté en curso y devuelve su resultado; null si es la primera vez.
create function public.exi__solicitud_previa(p_uid text, p_clase text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s public.exi_solicitudes;
begin
  if nullif(btrim(p_uid), '') is null then return null; end if;
  if length(p_uid) not between 8 and 100 then raise exception 'El identificador de la solicitud no es válido: recargue la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('exi_solicitud:' || p_uid, 0));
  select * into s from public.exi_solicitudes where uid = p_uid;
  if not found then return null; end if;
  if s.clase <> p_clase or s.usuario_id is distinct from auth.uid() then raise exception 'Esa solicitud ya se usó para otra cosa: recargue la pantalla.'; end if;
  return s.resultado || '{"repetida": true}';
end $$;

create function public.exi__solicitud_guardar(p_uid text, p_clase text, p_resultado jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if nullif(btrim(p_uid), '') is not null then insert into public.exi_solicitudes (uid, clase, resultado) values (p_uid, p_clase, p_resultado); end if;
  return p_resultado;
end $$;

-- ───────────────────────── Orden entre operaciones del mismo pedido ─────────────────────────

create function public.exi__turno_pedido(p_pedido uuid) returns void
language sql security definer set search_path = public as $$ select pg_advisory_xact_lock(hashtextextended('exi_pedido:' || p_pedido::text, 0)) $$;

-- Camión, su pedido y los pedidos cuyas reservas llevó: siempre en este orden y antes de tocar lotes.
create function public.exi__bloquear_venta(p_asignacion uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  perform 1 from public.asignaciones where id = p_asignacion for no key update;
  for r in select x.id from (
             select public.exi__pedido_de_asignacion(p_asignacion) as id
             union
             select z.pedido_id from public.movimientos_lote m join public.exi_consumos c on c.movimiento_id = m.id join public.exi_reservas z on z.id = c.reserva_id where m.asignacion_id = p_asignacion
           ) x where x.id is not null order by x.id loop
    perform public.exi__turno_pedido(r.id);
    -- Si el pedido se está cerrando en este momento, se espera y se ve ya cerrado.
    perform 1 from public.pedidos where id = r.id for share;
  end loop;
end $$;

create function public.exi__venta_cerrada(p_pedido uuid, p_nota uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select cerrado_en is not null or estado in ('cancelado', 'cumplido') from public.pedidos where id = p_pedido),
                  (select estado in ('salio', 'anulada', 'rechazada') from public.vl_notas where id = p_nota), false)
$$;

-- Lo que el pedido todavía puede reservar: su cantidad más la tolerancia, una sola vez, menos lo cargado, lo reservado
-- y lo que volverá a su reserva cuando Almacén descargue un camión cancelado.
create function public.exi__tope_reserva(p_pedido uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select greatest(x.tope_kg * (1 + coalesce(p.tolerancia_pct, 0) / 100) - x.cargado_kg - x.reservado_kg
                  - coalesce((select sum(c.kg) from public.exi_reservas r join public.exi_consumos c on c.reserva_id = r.id join public.movimientos_lote m on m.id = c.movimiento_id
                               join public.asignaciones a on a.id = m.asignacion_id where r.pedido_id = p.id and r.estado <> 'liberada' and a.etapa = 'cancelado' and a.salida_porteria is null
                                 and not exists (select 1 from public.eventos v where v.asignacion_id = a.id and v.etapa_nueva in ('en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado'))), 0), 0)
    from public.pedidos p cross join lateral public.exi__pedido(p.id) x where p.id = p_pedido
$$;

-- ───────────────────────── Carga de camión: varios lotes, todo o nada, una sola vez ─────────────────────────

-- p_lineas: [{lote_id, cantidad}]. Los lotes se bloquean en orden fijo antes de medir.
create function public.cargar_lotes_camion(p_asignacion uuid, p_lineas jsonb, p_uid text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v jsonb; x jsonb; v_lotes jsonb := '[]';
begin
  if not public.puede_cargar() then raise exception 'Solo almacén, logística o el administrador cargan lotes.' using errcode = '42501'; end if;
  if nullif(btrim(p_uid), '') is null then raise exception 'Falta el identificador de la carga: recargue la pantalla.'; end if;
  v := public.exi__solicitud_previa(p_uid, 'carga');
  if v is not null then return v; end if;
  if coalesce(jsonb_typeof(p_lineas), '') <> 'array' or jsonb_array_length(p_lineas) = 0 then raise exception 'Indique el lote y la cantidad que sube al camión.'; end if;
  if (select count(distinct y ->> 'lote_id') from jsonb_array_elements(p_lineas) y) <> jsonb_array_length(p_lineas) then raise exception 'Hay un lote repetido: junte su cantidad en una sola fila.'; end if;
  perform public.exi__bloquear_venta(p_asignacion);
  perform 1 from public.lotes_producidos where id in (select nullif(y ->> 'lote_id', '')::uuid from jsonb_array_elements(p_lineas) y) order by id for update;
  for x in select * from jsonb_array_elements(p_lineas) loop
    perform public.cargar_lote_producido(p_asignacion, nullif(x ->> 'lote_id', '')::uuid, nullif(x ->> 'cantidad', '')::numeric);
    v_lotes := v_lotes || jsonb_build_object('lote', (select codigo from public.lotes_producidos where id = (x ->> 'lote_id')::uuid), 'cantidad', (x ->> 'cantidad')::numeric);
  end loop;
  return public.exi__solicitud_guardar(p_uid, 'carga', jsonb_build_object('lotes', v_lotes));
end $$;

-- ───────────────────────── Reapertura expresa ─────────────────────────

create table public.pedidos_reaperturas (
  id uuid primary key default gen_random_uuid(),
  pedido_id uuid not null references public.pedidos(id) on delete cascade,
  clase text not null check (clase in ('reapertura', 'aviso')),
  estado_anterior text not null,
  cerrado_en_anterior timestamptz,
  cerrado_por_anterior uuid references public.usuarios(id) on delete set null,
  cierre_motivo_anterior text,
  cierre_nota_anterior text,
  motivo text not null check (length(btrim(motivo)) between 10 and 500),
  usuario_id uuid default auth.uid() references public.usuarios(id) on delete set null,
  creado_en timestamptz not null default clock_timestamp()
);
create index pedidos_reaperturas_pedido on public.pedidos_reaperturas (pedido_id, creado_en desc);
create index pedidos_reaperturas_cerrado_por on public.pedidos_reaperturas (cerrado_por_anterior);
create index pedidos_reaperturas_usuario on public.pedidos_reaperturas (usuario_id);
comment on table public.pedidos_reaperturas is 'reapertura: alguien autorizado reabrió el pedido, con motivo. aviso: un cambio dejó corto un pedido ya cumplido; sigue cumplido hasta que lo reabran.';
alter table public.pedidos_reaperturas enable row level security;
revoke all on public.pedidos_reaperturas from public, anon, authenticated;

create function public.puede_reabrir_pedido() returns boolean
language sql stable security definer set search_path = public as $$ select public.es_administrador() or public.tiene_perfil('gerencia') $$;

-- Un pedido cancelado no se reabre: no tuvo entregas y al cancelarlo se movieron su crédito, sus cuotas y su cotización. Se hace otro.
create function public.reabrir_pedido(p_pedido uuid, p_motivo text) returns text
language plpgsql security definer set search_path = public as $$
declare p public.pedidos; v_nuevo text;
begin
  if not public.puede_reabrir_pedido() then raise exception 'Solo gerencia o el administrador reabren un pedido.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Explique por qué se reabre (al menos 10 letras).'; end if;
  if length(btrim(p_motivo)) > 500 then raise exception 'El motivo va hasta 500 letras.'; end if;
  perform public.exi__turno_pedido(p_pedido);
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if p.estado = 'cancelado' then raise exception 'Un pedido cancelado no se reabre: registre un pedido nuevo.'; end if;
  if p.estado <> 'cumplido' and p.cerrado_en is null then raise exception 'El pedido ya está abierto.'; end if;
  insert into public.pedidos_reaperturas (pedido_id, clase, estado_anterior, cerrado_en_anterior, cerrado_por_anterior, cierre_motivo_anterior, cierre_nota_anterior, motivo)
  values (p.id, 'reapertura', p.estado, p.cerrado_en, p.cerrado_por, p.cierre_motivo, p.cierre_nota, btrim(p_motivo));
  v_nuevo := case when public.reg__local_kg(p.id) > 0 or exists (select 1 from public.programa_envios where pedido_id = p.id and estado in ('en_curso', 'cumplido')) then 'en_ejecucion' else 'confirmado' end;
  update public.pedidos set estado = v_nuevo, cerrado_en = null, cerrado_por = null, cierre_motivo = null, cierre_nota = null, actualizado_en = now() where id = p.id;
  return v_nuevo;
end $$;

create function public.pedido_reaperturas(p_pedido uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('puede', public.puede_reabrir_pedido(), 'historial', coalesce((
      select jsonb_agg(jsonb_build_object('id', r.id, 'clase', r.clase, 'motivo', r.motivo, 'usuario', u.nombre, 'creado_en', r.creado_en,
                                          'estado_anterior', r.estado_anterior, 'cerrado_en', r.cerrado_en_anterior) order by r.creado_en desc)
        from public.pedidos_reaperturas r left join public.usuarios u on u.id = r.usuario_id where r.pedido_id = p_pedido), '[]'))
   where public.es_personal() and (not public.solo_clientes_propios() or public.pedido_propio(p_pedido))
$$;

-- Vuelve a apartar lo que se liberó de una reserva, hasta donde alcanzan el pedido y el lote. No ocurre sola al reabrir el pedido.
create function public.exi_reserva_reabrir(p_id uuid, p_cantidad numeric, p_motivo text, p_uid text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r public.exi_reservas; e record; v jsonb; v_kg numeric; v_max numeric; ped public.pedidos;
begin
  select * into r from public.exi_reservas where id = p_id;
  if not found then raise exception 'No existe esa reserva.'; end if;
  if not public.exi_puede_reservar((select cliente_id from public.pedidos where id = r.pedido_id)) then raise exception 'No puede reabrir esta reserva.' using errcode = '42501'; end if;
  v := public.exi__solicitud_previa(p_uid, 'reabrir_reserva');
  if v is not null then return v; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Explique por qué se reabre la reserva (al menos 10 letras).'; end if;
  if r.pedido_id is null then raise exception 'La reserva de una nota de venta no se reabre: reserve de nuevo en una nota vigente.'; end if;
  perform public.exi__turno_pedido(r.pedido_id);
  select * into ped from public.pedidos where id = r.pedido_id for update;
  if public.exi__venta_cerrada(ped.id, null) or ped.estado not in ('confirmado', 'en_ejecucion') then raise exception 'El pedido está cerrado: gerencia o el administrador lo reabren primero, con motivo.'; end if;
  perform 1 from public.lotes_producidos where id = r.lote_id for update;
  select * into r from public.exi_reservas where id = p_id for update;
  if r.liberado_kg <= 0 then raise exception 'Esa reserva no tiene nada liberado para reabrir.'; end if;
  v_kg := case when p_cantidad is null then r.liberado_kg else public.exi__a_kg(r.presentacion, p_cantidad) end;
  select * into e from public.exi__lotes(array[r.lote_id]);
  v_max := least(r.liberado_kg, coalesce(e.disponible_kg, 0), public.exi__tope_reserva(r.pedido_id));
  if v_kg > v_max then
    raise exception 'Solo se pueden reabrir %: es lo que permiten la reserva, lo disponible del lote y lo que falta del pedido.',
      public.exi__cantidad(r.presentacion, case when r.presentacion = 'granel' then v_max else trunc(v_max / public.kg_por_unidad(r.presentacion)) * public.kg_por_unidad(r.presentacion) end);
  end if;
  update public.exi_reservas set liberado_kg = liberado_kg - v_kg, estado = 'activa', motivo_liberacion = case when liberado_kg - v_kg > 0 then motivo_liberacion end where id = p_id;
  insert into public.exi_eventos (lote_id, reserva_id, pedido_id, accion, kg, motivo) values (r.lote_id, r.id, r.pedido_id, 'reservada', v_kg, left('Reserva reabierta: ' || btrim(p_motivo), 300));
  return public.exi__solicitud_guardar(p_uid, 'reabrir_reserva', jsonb_build_object('reserva_id', r.id, 'kg', v_kg));
end $$;

-- ───────────────────────── Qué pasaría al proteger las reservas ─────────────────────────

create function public.exi_proteccion_revisar() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  -- La ven quienes responden por el control; a los demás no les dice nada.
  if not (public.erp_es_gg() or public.es_administrador() or public.tiene_perfil('gerencia')) then return null; end if;
  with res as (
    select r.*, r.kg - r.consumido_kg - r.liberado_kg as queda from public.exi_reservas r where r.estado = 'activa'
  ), lot as (
    select e.*, l.codigo from public.exi__lotes((select array_agg(distinct lote_id) from res)) e join public.lotes_producidos l on l.id = e.lote_id where e.sin_respaldo_kg > 0
  ), libre as (
    select e.lote_id, e.producto_id, e.presentacion, e.disponible_kg, e.reservado_kg from public.exi__lotes() e where e.apto and e.saldo_kg > 0
  ), cam as (
    -- Camiones de fábrica todavía sin cerrar su carga: lo previsto menos lo que ya subió.
    select a.id, a.mision_id, m.codigo as mision, v.placa, p.id as pedido_id, p.codigo as pedido, coalesce(p.producto_id, m.producto_id) as producto_id, p.presentacion,
           coalesce(a.toneladas_cargadas * 1000, 0) - coalesce(a.kg_lotes, 0) as falta
      from public.asignaciones a join public.misiones m on m.id = a.mision_id left join public.vehiculos v on v.id = a.vehiculo_id
      left join public.programa_envios en on en.id = m.envio_id left join public.pedidos p on p.id = en.pedido_id
     where coalesce(a.tramo, 1) = 1 and a.etapa = 'programado' and a.salida_porteria is null and a.fin_carga is null
  ), cho as (
    select c.*, x.puede, x.otros from cam c
      cross join lateral (select coalesce(sum(l.disponible_kg + least(l.reservado_kg, coalesce(q.propio, 0))), 0) as puede, coalesce(sum(l.reservado_kg - least(l.reservado_kg, coalesce(q.propio, 0))), 0) as otros
                            from libre l left join lateral (select sum(r.queda) as propio from res r where r.lote_id = l.lote_id and r.pedido_id = c.pedido_id) q on true
                           where public.exi__producto_sirve(l.producto_id, c.producto_id) and (c.presentacion is null or l.presentacion = c.presentacion)) x
     where c.falta > 0 and c.producto_id is not null and x.puede < c.falta and x.otros > 0
  ), ped as (
    select p.id, p.codigo, coalesce(p.presentacion, 'granel') as presentacion, x.cargado_kg, x.reservado_kg, round(x.tope_kg * (1 + coalesce(p.tolerancia_pct, 0) / 100), 1) as tope
      from public.pedidos p cross join lateral public.exi__pedido(p.id) x where p.id in (select pedido_id from res where pedido_id is not null)
  )
  select jsonb_build_object(
    'protegido', (select proteger_reservas from public.exi_politica),
    'reservas', (select jsonb_build_object('n', count(*), 'kg', coalesce(sum(queda), 0), 'ventas', count(distinct coalesce(pedido_id, nota_id))) from res),
    'lotes', coalesce((select jsonb_agg(jsonb_build_object('lote_id', lote_id, 'lote', codigo, 'presentacion', presentacion, 'reservado_kg', reservado_kg + sin_respaldo_kg, 'respaldo_kg', reservado_kg, 'falta_kg', sin_respaldo_kg) order by codigo) from lot), '[]'),
    'cargas', coalesce((select jsonb_agg(jsonb_build_object('mision_id', mision_id, 'mision', mision, 'placa', placa, 'pedido', pedido, 'presentacion', presentacion, 'por_cargar_kg', falta, 'libre_kg', puede, 'de_otros_kg', otros) order by mision, placa) from cho), '[]'),
    'pedidos', coalesce((select jsonb_agg(jsonb_build_object('pedido_id', id, 'pedido', codigo, 'presentacion', presentacion, 'tope_kg', tope, 'cargado_kg', cargado_kg, 'reservado_kg', reservado_kg, 'exceso_kg', cargado_kg + reservado_kg - tope) order by codigo) from ped where cargado_kg + reservado_kg > tope), '[]'),
    'cerradas', (select count(*) from res where public.exi__venta_cerrada(pedido_id, nota_id))) into v;
  return v;
end $$;

-- ───────────────────────── Funciones vigentes: cambios puntuales ─────────────────────────

do $parche$
declare r record; v text;
begin
  for r in select * from (values
    ('public.exi_reservar(jsonb)', $a$begin
  if (v_pedido is null) = (v_linea is null) then raise exception 'Elija el pedido o el producto de la nota de venta.'; end if;
  if v_pedido is not null then
$a$, $a$begin
  if (v_pedido is null) = (v_linea is null) then raise exception 'Elija el pedido o el producto de la nota de venta.'; end if;
  -- Un reintento de la misma pantalla no reserva otra vez.
  v_lotes := public.exi__solicitud_previa(p ->> 'uid', 'reserva');
  if v_lotes is not null then return v_lotes; end if;
  v_lotes := '[]';
  if v_pedido is not null then
    perform public.exi__turno_pedido(v_pedido);
$a$),
    ('public.exi_reservar(jsonb)', $a$    select greatest(x.tope_kg * (1 + coalesce(ped.tolerancia_pct, 0) / 100) - x.cargado_kg - x.reservado_kg, 0) into v_tope from public.exi__pedido(v_pedido) x;
$a$, $a$    v_tope := public.exi__tope_reserva(v_pedido);
$a$),
    ('public.exi_reservar(jsonb)', $a$  return jsonb_build_object('presentacion', v_pres, 'pedido_kg', v_pide, 'reservado_kg', v_pide - v_falta, 'faltante_kg', v_falta, 'lotes', v_lotes);
$a$, $a$  return public.exi__solicitud_guardar(p ->> 'uid', 'reserva', jsonb_build_object('presentacion', v_pres, 'pedido_kg', v_pide, 'reservado_kg', v_pide - v_falta, 'faltante_kg', v_falta, 'lotes', v_lotes));
$a$),
    ('public.cargar_lote_producido(uuid, uuid, numeric)', $a$  select * into a from public.asignaciones where id = p_asignacion;
$a$, $a$  perform public.exi__bloquear_venta(p_asignacion);
  select * into a from public.asignaciones where id = p_asignacion;
$a$),
    ('public.guardar_lote(uuid, uuid, jsonb)', $a$  select * into a from public.asignaciones where id = p_asignacion;
$a$, $a$  perform public.exi__bloquear_venta(p_asignacion);
  select * into a from public.asignaciones where id = p_asignacion;
$a$),
    ('public.quitar_lote(uuid)', $a$  delete from public.cargas_lote where id = p_lote_id returning * into l;
$a$, $a$  perform public.exi__bloquear_venta((select asignacion_id from public.cargas_lote where id = p_lote_id));
  delete from public.cargas_lote where id = p_lote_id returning * into l;
$a$),
    ('public.exi__trg_despues_mov()', $a$              where x.lote_id = new.lote_id and x.estado <> 'liberada' order by$a$,
     $a$              where x.lote_id = new.lote_id and (x.estado <> 'liberada' or public.exi__venta_cerrada(x.pedido_id, x.nota_id)) order by$a$),
    ('public.exi__trg_despues_mov()', $a$      v := least(v_resta, r.usado);
      update$a$, $a$      v := least(v_resta, r.usado);
      -- Venta cerrada: los kilos vuelven a disponible y la reserva no revive. Reabrirla es un acto expreso.
      if public.exi__venta_cerrada(r.pedido_id, r.nota_id) then
        update public.exi_reservas set consumido_kg = consumido_kg - v, liberado_kg = kg - consumido_kg + v, estado = 'liberada',
               motivo_liberacion = coalesce(motivo_liberacion, 'Se quitó la carga con la venta cerrada') where id = r.id;
        insert into public.exi_consumos (reserva_id, movimiento_id, kg) values (r.id, new.id, -v);
        insert into public.exi_eventos (lote_id, reserva_id, pedido_id, nota_id, accion, kg, motivo)
        values (r.lote_id, r.id, r.pedido_id, r.nota_id, 'liberada', v, 'Se quitó la carga con la venta cerrada: vuelve a disponible y la reserva no revive');
        v_resta := v_resta - v;
        exit when v_resta <= 0;
        continue;
      end if;
      update$a$),
    ('public.recalcular_estado_pedido(uuid)', $a$  if nuevo <> p.estado then
$a$, $a$  -- Un pedido cumplido no se reabre solo: queda el aviso y lo reabre gerencia o el administrador.
  if p.estado = 'cumplido' and nuevo <> 'cumplido' and coalesce(current_setting('reynales.reapertura', true), '') <> 'si' then
    if (select clase from public.pedidos_reaperturas where pedido_id = p_pedido order by creado_en desc limit 1) is distinct from 'aviso' then
      insert into public.pedidos_reaperturas (pedido_id, clase, estado_anterior, motivo) values (p_pedido, 'aviso', p.estado, 'Un cambio posterior dejó lo despachado por debajo de lo pedido');
    end if;
    return;
  end if;
  if nuevo <> p.estado then
$a$),
    -- Anular una regularización ya es un acto expreso de Gerencia General, con motivo.
    ('public.reg_pedido_anular(uuid, text)', $a$  perform public.reg__recalcular(r.pedido_id);
$a$, $a$  perform set_config('reynales.reapertura', 'si', true);
  perform public.reg__recalcular(r.pedido_id);
  perform set_config('reynales.reapertura', '', true);
$a$)
  ) x (funcion, antes, despues) loop
    -- En producción algunas funciones tienen fines de línea de Windows: se quitan antes de buscar.
    v := replace(pg_get_functiondef(r.funcion::regprocedure), chr(13), '');
    if (length(v) - length(replace(v, r.antes, ''))) / length(r.antes) <> 1 then raise exception 'La función % no es la esperada: no se cambió nada.', r.funcion; end if;
    execute replace(v, r.antes, r.despues);
  end loop;
end $parche$;

-- ───────────────────────── Permisos ─────────────────────────
do $$
declare f regprocedure;
begin
  foreach f in array array['public.exi__solicitud_previa(text,text)', 'public.exi__solicitud_guardar(text,text,jsonb)', 'public.exi__turno_pedido(uuid)', 'public.exi__bloquear_venta(uuid)',
    'public.exi__venta_cerrada(uuid,uuid)', 'public.exi__tope_reserva(uuid)']::regprocedure[] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['public.cargar_lotes_camion(uuid,jsonb,text)', 'public.puede_reabrir_pedido()', 'public.reabrir_pedido(uuid,text)', 'public.pedido_reaperturas(uuid)',
    'public.exi_reserva_reabrir(uuid,numeric,text,text)', 'public.exi_proteccion_revisar()']::regprocedure[] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
