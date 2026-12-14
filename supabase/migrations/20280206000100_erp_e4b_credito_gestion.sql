-- =============================================================================
-- ERP · E4b · Gestión de cobranza, antigüedad de la deuda y límite de crédito
-- Diseño aprobado por Ronald el 13-dic-2026 («Ventas - E4 gestión de cobranza y límite de crédito»):
--   · Antigüedad en 9 tramos (por vencer, vence hoy, 1–7, 8–15, 16–30, 31–60, 61–90, más de 90, sin fecha),
--     separada por moneda y calculable a cualquier fecha pasada. Solo cuenta lo confirmado en banco.
--   · Seguimiento: contacto, promesa de pago (monto y fecha) o disputa, con próxima acción.
--   · Límite de crédito por cliente y moneda (lo fija gerencia).
--     Crédito libre = límite − deuda facturada sin pagar − cuotas a crédito sin facturar.
--   · Un pedido a crédito que pasa el límite (o de un cliente sin límite) se guarda, pero NO se confirma
--     hasta que gerencia lo apruebe. Si confirma gerencia o el administrador, queda aprobado con su nombre.
--     Pedido anticipado = sin control; anticipo y saldo = solo el saldo cuenta.
-- Reversión: supabase/revertir/20280206000100_erp_e4b_credito_gestion.sql
-- Prueba:    supabase/tests/496_erp_e4b_credito_gestion.sql
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1 · Tablas
-- ---------------------------------------------------------------------------
create table public.cxc_limites_credito (
  cliente_id      uuid not null references public.clientes (id) on delete cascade,
  moneda          text not null check (moneda in ('USD', 'BOB')),
  limite          numeric(14, 2) not null check (limite >= 0),
  nota            text check (nota is null or length(btrim(nota)) between 1 and 300),
  actualizado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  actualizado_en  timestamptz not null default now(),
  primary key (cliente_id, moneda)
);
comment on table public.cxc_limites_credito is 'E4b · Límite de crédito por cliente y moneda (lo fija gerencia). Sin fila = sin crédito: solo anticipado o con aprobación.';
alter table public.cxc_limites_credito enable row level security;
create policy cxc_limites_credito_leer on public.cxc_limites_credito for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke insert, update, delete, truncate on public.cxc_limites_credito from public, anon, authenticated;

create table public.cxc_credito_aprobaciones (
  id             uuid primary key default gen_random_uuid(),
  pedido_id      uuid not null references public.pedidos (id) on delete cascade,
  cliente_id     uuid not null references public.clientes (id) on delete cascade,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  monto_pedido   numeric(14, 2) not null check (monto_pedido >= 0),
  limite         numeric(14, 2),
  deuda          numeric(14, 2) not null default 0,
  por_facturar   numeric(14, 2) not null default 0,
  exceso         numeric(14, 2) not null default 0,
  estado         text not null default 'solicitada' check (estado in ('solicitada', 'aprobada', 'rechazada')),
  motivo         text check (motivo is null or length(btrim(motivo)) between 1 and 500),
  solicitado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  solicitado_en  timestamptz not null default now(),
  resuelto_por   uuid references public.usuarios (id) on delete set null,
  resuelto_en    timestamptz,
  nota           text check (nota is null or length(btrim(nota)) between 1 and 500)
);
comment on table public.cxc_credito_aprobaciones is 'E4b · Pedidos a crédito que pasan el límite: gerencia aprueba o rechaza antes de confirmar.';
create unique index cxc_credito_aprobaciones_una_pendiente on public.cxc_credito_aprobaciones (pedido_id) where estado = 'solicitada';
create index cxc_credito_aprobaciones_pedido_idx on public.cxc_credito_aprobaciones (pedido_id, estado);
alter table public.cxc_credito_aprobaciones enable row level security;
create policy cxc_credito_aprobaciones_leer on public.cxc_credito_aprobaciones for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke insert, update, delete, truncate on public.cxc_credito_aprobaciones from public, anon, authenticated;

create table public.cxc_gestiones (
  id              uuid primary key default gen_random_uuid(),
  cliente_id      uuid not null references public.clientes (id) on delete cascade,
  cuota_id        uuid references public.cxc_cuotas (id) on delete set null,
  tipo            text not null check (tipo in ('contacto', 'promesa', 'disputa')),
  medio           text not null check (medio in ('llamada', 'whatsapp', 'correo', 'visita', 'reunion', 'otro')),
  fecha           date not null,
  detalle         text not null check (length(btrim(detalle)) between 3 and 500),
  promesa_monto   numeric(14, 2) check (promesa_monto is null or promesa_monto > 0),
  promesa_moneda  text check (promesa_moneda is null or promesa_moneda in ('USD', 'BOB')),
  promesa_fecha   date,
  proxima_accion  text check (proxima_accion is null or length(btrim(proxima_accion)) between 1 and 200),
  proxima_fecha   date,
  estado          text not null default 'abierta' check (estado in ('abierta', 'cumplida', 'incumplida', 'cerrada')),
  cierre_nota     text check (cierre_nota is null or length(btrim(cierre_nota)) between 1 and 300),
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  cerrado_por     uuid references public.usuarios (id) on delete set null,
  cerrado_en      timestamptz,
  constraint cxc_gestiones_promesa check (tipo <> 'promesa' or (promesa_monto is not null and promesa_moneda is not null and promesa_fecha is not null)),
  constraint cxc_gestiones_estado check (estado in ('abierta', 'cerrada') or tipo = 'promesa')
);
comment on table public.cxc_gestiones is 'E4b · Seguimiento de cobranza: contactos, promesas de pago y disputas. Un mensaje del cliente nunca confirma un pago.';
create index cxc_gestiones_cliente_idx on public.cxc_gestiones (cliente_id, fecha desc);
alter table public.cxc_gestiones enable row level security;
create policy cxc_gestiones_leer on public.cxc_gestiones for select to authenticated using (public.ve_cobranzas(cliente_id));
revoke insert, update, delete, truncate on public.cxc_gestiones from public, anon, authenticated;

alter table public.cxc_bitacora drop constraint cxc_bitacora_entidad_check;
alter table public.cxc_bitacora add constraint cxc_bitacora_entidad_check
  check (entidad in ('cuenta', 'cuota', 'abono', 'ajuste', 'mes', 'documento', 'limite', 'credito', 'gestion'));

-- ---------------------------------------------------------------------------
-- 2 · Cálculos internos
-- ---------------------------------------------------------------------------
-- Lo pagado de una cuota con abonos CONFIRMADOS en banco (lo declarado no cuenta para crédito ni antigüedad).
create or replace function public.cxc_pagado_confirmado(p_cuota uuid, p_hasta date default null)
returns numeric language sql stable security definer
set search_path = public as $$
  select coalesce(sum(a.monto), 0) from public.cxc_aplicaciones a
    join public.cxc_abonos b on b.id = a.abono_id
   where a.cuota_id = p_cuota and b.estado = 'confirmado' and (p_hasta is null or b.fecha_valor <= p_hasta)
$$;

-- Cuánto del pedido queda a crédito según sus condiciones (null = sin precio cargado).
create or replace function public.cxc_exposicion_pedido(p_pedido uuid)
returns table (moneda text, monto numeric)
language sql stable security definer
set search_path = public as $$
  select c.moneda,
         round(p.toneladas * c.precio_t * case c.terminos_pago
                 when 'anticipado' then 0
                 when 'anticipo_y_saldo' then (100 - coalesce(c.anticipo_pct, 0)) / 100
                 else 1 end, 2)
    from public.pedidos p join public.condiciones_pedido c on c.pedido_id = p.id
   where p.id = p_pedido
$$;

-- Límite, deuda y lo comprometido de un cliente en una moneda (sin contar un pedido, el que se está confirmando).
create or replace function public.cxc_credito(p_cliente uuid, p_moneda text, p_excluir uuid default null)
returns jsonb language sql stable security definer
set search_path = public as $$
  with q as (
    select x.*, greatest(x.monto + public.cxc_ajuste_cuota(x.id) - public.cxc_pagado_confirmado(x.id), 0) as saldo
      from public.cxc_cuotas x
      left join public.pedidos p on p.id = x.pedido_id
     where x.cliente_id = p_cliente and x.moneda = p_moneda and not x.anulada
       and (p.id is null or p.estado <> 'cancelado')
       and (p_excluir is null or x.pedido_id is distinct from p_excluir)
  ), t as (
    select coalesce(sum(saldo) filter (where factura_id is not null or factura_numero is not null or origen = 'saldo_inicial'), 0) as deuda,
           coalesce(sum(saldo) filter (where factura_id is null and factura_numero is null and origen = 'pedido'
                                         and termino not in ('anticipado', 'anticipo')), 0) as por_facturar
      from q
  )
  select jsonb_build_object(
           'moneda', p_moneda,
           'limite', l.limite,
           'nota', l.nota,
           'actualizado_en', l.actualizado_en,
           'deuda', round(t.deuda, 2),
           'por_facturar', round(t.por_facturar, 2),
           'libre', case when l.limite is null then null else round(l.limite - t.deuda - t.por_facturar, 2) end)
    from t left join public.cxc_limites_credito l on l.cliente_id = p_cliente and l.moneda = p_moneda
$$;

-- Control de crédito de un pedido: ¿pasa el límite? ¿está aprobado?
create or replace function public.cxc_control_pedido(p_pedido uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  p   public.pedidos;
  e   record;
  c   jsonb;
  v_libre  numeric;
  v_exceso numeric;
  a   public.cxc_credito_aprobaciones;
begin
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null then return null; end if;
  select * into e from public.cxc_exposicion_pedido(p_pedido);
  if e.moneda is null then
    return jsonb_build_object('aplica', false, 'razon', 'sin_precio');
  end if;
  if e.monto <= 0 then
    return jsonb_build_object('aplica', false, 'razon', 'anticipado', 'moneda', e.moneda);
  end if;
  c := public.cxc_credito(p.cliente_id, e.moneda, p_pedido);
  v_libre := (c ->> 'libre')::numeric;
  v_exceso := round(e.monto - coalesce(v_libre, 0), 2);
  select * into a from public.cxc_credito_aprobaciones where pedido_id = p_pedido order by solicitado_en desc limit 1;
  return c || jsonb_build_object(
    'aplica', true, 'monto_pedido', e.monto, 'exceso', greatest(v_exceso, 0), 'sin_limite', (c ->> 'limite') is null,
    'pasa', v_exceso > 0.005,
    'aprobado', exists (select 1 from public.cxc_credito_aprobaciones x where x.pedido_id = p_pedido and x.estado = 'aprobada'
                          and x.monto_pedido >= e.monto - 0.005),
    'aprobacion', case when a.id is null then null else jsonb_build_object(
      'id', a.id, 'estado', a.estado, 'monto_pedido', a.monto_pedido, 'motivo', a.motivo, 'nota', a.nota,
      'solicitado_en', a.solicitado_en, 'resuelto_en', a.resuelto_en) end);
end $$;

-- ---------------------------------------------------------------------------
-- 3 · Al confirmar un pedido: si pasa el límite, necesita gerencia
-- ---------------------------------------------------------------------------
create or replace function public.cxc_credito_al_confirmar()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  k jsonb;
begin
  k := public.cxc_control_pedido(new.id);
  if k is null or not coalesce((k ->> 'aplica')::boolean, false) or not (k ->> 'pasa')::boolean or (k ->> 'aprobado')::boolean then
    return new;
  end if;
  if public.aprueba_cobranzas() then
    -- Confirma gerencia o el administrador: queda aprobado con su nombre.
    update public.cxc_credito_aprobaciones set estado = 'rechazada', resuelto_por = auth.uid(), resuelto_en = now(),
           nota = 'Reemplazada: confirmó gerencia directamente.'
     where pedido_id = new.id and estado = 'solicitada';
    insert into public.cxc_credito_aprobaciones (pedido_id, cliente_id, moneda, monto_pedido, limite, deuda, por_facturar, exceso,
                                                 estado, motivo, resuelto_por, resuelto_en, nota)
    values (new.id, new.cliente_id, k ->> 'moneda', (k ->> 'monto_pedido')::numeric, (k ->> 'limite')::numeric,
            (k ->> 'deuda')::numeric, (k ->> 'por_facturar')::numeric, (k ->> 'exceso')::numeric,
            'aprobada', 'Confirmado por gerencia o administración', auth.uid(), now(), 'Aprobado al confirmar el pedido.');
    insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
    values ('credito', new.id, new.cliente_id, 'aprobar_al_confirmar', k - 'aprobacion');
    return new;
  end if;
  if (k ->> 'sin_limite')::boolean then
    raise exception 'El cliente no tiene límite de crédito en %: el pedido (% % a crédito) no se confirma sin aprobación de gerencia, o cámbielo a anticipado.',
      k ->> 'moneda', k ->> 'moneda', to_char((k ->> 'monto_pedido')::numeric, 'FM999G999G990D00') using errcode = 'P0001';
  end if;
  raise exception 'El pedido pasa el límite de crédito del cliente en % %: no se confirma sin aprobación de gerencia, o cámbielo a anticipado.',
    k ->> 'moneda', to_char((k ->> 'exceso')::numeric, 'FM999G999G990D00') using errcode = 'P0001';
end $$;

create trigger cxc_credito_al_confirmar
  before update of estado on public.pedidos
  for each row when (old.estado = 'borrador' and new.estado = 'confirmado')
  execute function public.cxc_credito_al_confirmar();

-- ---------------------------------------------------------------------------
-- 4 · RPC: límite, control y aprobación
-- ---------------------------------------------------------------------------
create or replace function public.credito_cliente(p_cliente uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when not public.ve_cobranzas(p_cliente) then null else
    (select coalesce(jsonb_agg(public.cxc_credito(p_cliente, m) order by m desc), '[]'::jsonb)
       from (select moneda m from public.cxc_limites_credito where cliente_id = p_cliente
             union select moneda from public.cxc_cuotas where cliente_id = p_cliente and not anulada) x)
  end
$$;

create or replace function public.control_credito_pedido(p_pedido uuid)
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when exists (select 1 from public.pedidos p where p.id = p_pedido and public.ve_cobranzas(p.cliente_id))
              then public.cxc_control_pedido(p_pedido) end
$$;

create or replace function public.guardar_limite_credito(p_cliente uuid, p_moneda text, p_limite numeric, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_ant numeric;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'El límite de crédito lo fija gerencia o el administrador.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.clientes where id = p_cliente) then raise exception 'No existe ese cliente.'; end if;
  if p_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda.'; end if;
  if p_limite is not null and (p_limite < 0 or p_limite > 100000000) then raise exception 'Revise el límite.'; end if;
  select limite into v_ant from public.cxc_limites_credito where cliente_id = p_cliente and moneda = p_moneda;
  if p_limite is null then
    delete from public.cxc_limites_credito where cliente_id = p_cliente and moneda = p_moneda;
  else
    insert into public.cxc_limites_credito (cliente_id, moneda, limite, nota, actualizado_por, actualizado_en)
    values (p_cliente, p_moneda, round(p_limite, 2), nullif(btrim(p_nota), ''), auth.uid(), now())
    on conflict (cliente_id, moneda) do update
      set limite = excluded.limite, nota = excluded.nota, actualizado_por = excluded.actualizado_por, actualizado_en = now();
  end if;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('limite', p_cliente, p_cliente, case when p_limite is null then 'quitar' else 'guardar' end,
          jsonb_build_object('moneda', p_moneda, 'antes', v_ant, 'ahora', p_limite, 'nota', p_nota));
end $$;

create or replace function public.solicitar_credito_pedido(p_pedido uuid, p_motivo text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  k jsonb;
  v_id uuid;
begin
  select * into p from public.pedidos where id = p_pedido;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not (public.puede_editar_pedidos(p.cliente_id) or public.gestiona_cobranzas()) then
    raise exception 'Pide la aprobación el comercial del cliente, tesorería o el administrador.' using errcode = '42501';
  end if;
  if p.estado <> 'borrador' then raise exception 'El pedido ya está confirmado o cancelado.'; end if;
  if nullif(btrim(p_motivo), '') is null or length(btrim(p_motivo)) < 10 then
    raise exception 'Explique por qué conviene darle crédito (al menos 10 letras).';
  end if;
  k := public.cxc_control_pedido(p_pedido);
  if not coalesce((k ->> 'aplica')::boolean, false) then raise exception 'El pedido no es a crédito o no tiene precio cargado.'; end if;
  if not (k ->> 'pasa')::boolean then raise exception 'El pedido no pasa el límite: se puede confirmar.'; end if;
  if (k ->> 'aprobado')::boolean then raise exception 'Gerencia ya lo aprobó: se puede confirmar.'; end if;
  if exists (select 1 from public.cxc_credito_aprobaciones where pedido_id = p_pedido and estado = 'solicitada') then
    raise exception 'Ya hay una solicitud pendiente para este pedido.';
  end if;
  insert into public.cxc_credito_aprobaciones (pedido_id, cliente_id, moneda, monto_pedido, limite, deuda, por_facturar, exceso, motivo)
  values (p_pedido, p.cliente_id, k ->> 'moneda', (k ->> 'monto_pedido')::numeric, (k ->> 'limite')::numeric,
          (k ->> 'deuda')::numeric, (k ->> 'por_facturar')::numeric, (k ->> 'exceso')::numeric, btrim(p_motivo))
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('credito', p_pedido, p.cliente_id, 'solicitar', (k - 'aprobacion') || jsonb_build_object('motivo', btrim(p_motivo)));
  return v_id;
end $$;

create or replace function public.resolver_credito_pedido(p_id uuid, p_aprobar boolean, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.cxc_credito_aprobaciones;
begin
  if not public.aprueba_cobranzas() then
    raise exception 'Los pedidos que pasan el límite los aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  select * into a from public.cxc_credito_aprobaciones where id = p_id for update;
  if a.id is null then raise exception 'No existe esa solicitud.'; end if;
  if a.estado <> 'solicitada' then raise exception 'La solicitud ya fue resuelta.'; end if;
  if not p_aprobar and (nullif(btrim(p_nota), '') is null or length(btrim(p_nota)) < 5) then
    raise exception 'Explique por qué la rechaza (al menos 5 letras).';
  end if;
  update public.cxc_credito_aprobaciones
     set estado = case when p_aprobar then 'aprobada' else 'rechazada' end, resuelto_por = auth.uid(), resuelto_en = now(),
         nota = nullif(btrim(p_nota), '')
   where id = p_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('credito', a.pedido_id, a.cliente_id, case when p_aprobar then 'aprobar' else 'rechazar' end,
          jsonb_build_object('monto_pedido', a.monto_pedido, 'exceso', a.exceso, 'nota', p_nota));
end $$;

create or replace function public.creditos_por_aprobar()
returns table (id uuid, pedido_id uuid, codigo text, cliente_id uuid, cliente text, moneda text, monto_pedido numeric, limite numeric,
               deuda numeric, por_facturar numeric, exceso numeric, motivo text, solicitado_en timestamptz, terminos_pago text)
language sql stable security definer
set search_path = public as $$
  select a.id, a.pedido_id, p.codigo, a.cliente_id, c.razon_social, a.moneda, a.monto_pedido, a.limite, a.deuda, a.por_facturar,
         a.exceso, a.motivo, a.solicitado_en, k.terminos_pago
    from public.cxc_credito_aprobaciones a
    join public.pedidos p on p.id = a.pedido_id
    join public.clientes c on c.id = a.cliente_id
    left join public.condiciones_pedido k on k.pedido_id = a.pedido_id
   where a.estado = 'solicitada' and public.ve_cobranzas(a.cliente_id)
   order by a.solicitado_en
$$;

-- ---------------------------------------------------------------------------
-- 5 · RPC: seguimiento de cobranza
-- ---------------------------------------------------------------------------
-- p: {cliente_id, cuota_id?, tipo, medio, fecha, detalle, promesa_monto?, promesa_moneda?, promesa_fecha?, proxima_accion?, proxima_fecha?}
create or replace function public.registrar_gestion_cobranza(p jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cli   uuid := nullif(p ->> 'cliente_id', '')::uuid;
  v_tipo  text := p ->> 'tipo';
  v_fecha date := coalesce(nullif(p ->> 'fecha', '')::date, (now() at time zone 'America/La_Paz')::date);
  v_pf    date := nullif(p ->> 'promesa_fecha', '')::date;
  v_cuota uuid := nullif(p ->> 'cuota_id', '')::uuid;
  v_id    uuid;
begin
  if v_cli is null or not exists (select 1 from public.clientes where id = v_cli) then raise exception 'Elija el cliente.'; end if;
  if not (public.gestiona_cobranzas() or (public.es_comercial() and public.ve_cobranzas(v_cli))) then
    raise exception 'Anotan gestiones el comercial del cliente, tesorería, gerencia o el administrador.' using errcode = '42501';
  end if;
  if v_tipo not in ('contacto', 'promesa', 'disputa') then raise exception 'Elija el tipo de gestión.'; end if;
  if v_fecha > (now() at time zone 'America/La_Paz')::date then raise exception 'La fecha de la gestión no puede ser futura.'; end if;
  if nullif(btrim(p ->> 'detalle'), '') is null or length(btrim(p ->> 'detalle')) < 3 then raise exception 'Escriba qué pasó.'; end if;
  if v_tipo = 'promesa' then
    if nullif(p ->> 'promesa_monto', '') is null or (p ->> 'promesa_monto')::numeric <= 0 then raise exception 'Escriba cuánto promete pagar.'; end if;
    if v_pf is null then raise exception 'Escriba cuándo promete pagar.'; end if;
    if v_pf < v_fecha then raise exception 'La fecha prometida no puede ser anterior a la gestión.'; end if;
  end if;
  if v_cuota is not null and not exists (select 1 from public.cxc_cuotas where id = v_cuota and cliente_id = v_cli) then
    raise exception 'Esa cuota no es del cliente.';
  end if;
  insert into public.cxc_gestiones (cliente_id, cuota_id, tipo, medio, fecha, detalle, promesa_monto, promesa_moneda, promesa_fecha,
                                    proxima_accion, proxima_fecha)
  values (v_cli, v_cuota, v_tipo, coalesce(nullif(p ->> 'medio', ''), 'otro'), v_fecha, btrim(p ->> 'detalle'),
          case when v_tipo = 'promesa' then round((p ->> 'promesa_monto')::numeric, 2) end,
          case when v_tipo = 'promesa' then coalesce(nullif(p ->> 'promesa_moneda', ''), 'USD') end,
          case when v_tipo = 'promesa' then v_pf end,
          nullif(btrim(p ->> 'proxima_accion'), ''), nullif(p ->> 'proxima_fecha', '')::date)
  returning id into v_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('gestion', v_id, v_cli, 'registrar', p);
  return v_id;
end $$;

-- Cerrar una gestión: promesa cumplida o incumplida; contacto o disputa cerrada.
create or replace function public.cerrar_gestion_cobranza(p_id uuid, p_estado text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g public.cxc_gestiones;
begin
  select * into g from public.cxc_gestiones where id = p_id for update;
  if g.id is null then raise exception 'No existe esa gestión.'; end if;
  if not (public.gestiona_cobranzas() or (public.es_comercial() and public.ve_cobranzas(g.cliente_id))) then
    raise exception 'No tiene permiso para las gestiones de este cliente.' using errcode = '42501';
  end if;
  if g.estado <> 'abierta' then raise exception 'La gestión ya está cerrada.'; end if;
  if p_estado not in ('cumplida', 'incumplida', 'cerrada') then raise exception 'Elija cómo se cierra.'; end if;
  if p_estado in ('cumplida', 'incumplida') and g.tipo <> 'promesa' then raise exception 'Solo una promesa se cumple o se incumple.'; end if;
  update public.cxc_gestiones set estado = p_estado, cierre_nota = nullif(btrim(p_nota), ''), cerrado_por = auth.uid(), cerrado_en = now()
   where id = p_id;
  insert into public.cxc_bitacora (entidad, entidad_id, cliente_id, accion, detalle)
  values ('gestion', p_id, g.cliente_id, 'cerrar', jsonb_build_object('estado', p_estado, 'nota', p_nota));
end $$;

-- ---------------------------------------------------------------------------
-- 6 · Antigüedad de la deuda a una fecha (solo lo exigible y lo confirmado en banco a esa fecha)
-- ---------------------------------------------------------------------------
create or replace function public.cxc_antiguedad(p_fecha date default null, p_cliente uuid default null)
returns table (cliente_id uuid, cliente text, moneda text, tramo text, monto numeric, cuotas integer)
language sql stable security definer
set search_path = public as $$
  with f as (select coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date) as d),
  q as (
    select x.id, x.cliente_id, x.moneda, x.vence_el,
           x.monto
           + coalesce((select sum(case when j.tipo = 'debito' then j.monto else -j.monto end) from public.cxc_ajustes j
                        where j.cuota_id = x.id and j.estado = 'aprobado'
                          and (j.resuelto_en at time zone 'America/La_Paz')::date <= f.d), 0)
           - public.cxc_pagado_confirmado(x.id, f.d) as saldo,
           f.d
      from public.cxc_cuotas x cross join f
      left join public.pedidos p on p.id = x.pedido_id
     where not x.anulada
       and (x.creado_en at time zone 'America/La_Paz')::date <= f.d
       and (p.id is null or p.estado <> 'cancelado')
       and (p_cliente is null or x.cliente_id = p_cliente)
       and public.ve_cobranzas(x.cliente_id)
       and ((x.factura_fecha is not null and x.factura_fecha <= f.d) or x.origen = 'saldo_inicial' or x.termino in ('anticipado', 'anticipo'))
  )
  select q.cliente_id, c.razon_social, q.moneda,
         case when q.vence_el is null then 'sin_fecha'
              when q.vence_el > q.d then 'por_vencer'
              when q.vence_el = q.d then 'hoy'
              when q.d - q.vence_el <= 7 then 'd1_7'
              when q.d - q.vence_el <= 15 then 'd8_15'
              when q.d - q.vence_el <= 30 then 'd16_30'
              when q.d - q.vence_el <= 60 then 'd31_60'
              when q.d - q.vence_el <= 90 then 'd61_90'
              else 'd90' end,
         round(sum(q.saldo), 2), count(*)::int
    from q join public.clientes c on c.id = q.cliente_id
   where q.saldo > 0.005
   group by 1, 2, 3, 4
   order by 2, 3, 4
$$;

-- ---------------------------------------------------------------------------
-- 7 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.cxc_pagado_confirmado(uuid, date), public.cxc_exposicion_pedido(uuid), public.cxc_credito(uuid, text, uuid),
  public.cxc_control_pedido(uuid), public.cxc_credito_al_confirmar() from public, anon, authenticated;
revoke execute on function public.credito_cliente(uuid), public.control_credito_pedido(uuid), public.guardar_limite_credito(uuid, text, numeric, text),
  public.solicitar_credito_pedido(uuid, text), public.resolver_credito_pedido(uuid, boolean, text), public.creditos_por_aprobar(),
  public.registrar_gestion_cobranza(jsonb), public.cerrar_gestion_cobranza(uuid, text, text), public.cxc_antiguedad(date, uuid)
  from public, anon;
grant execute on function public.credito_cliente(uuid), public.control_credito_pedido(uuid), public.guardar_limite_credito(uuid, text, numeric, text),
  public.solicitar_credito_pedido(uuid, text), public.resolver_credito_pedido(uuid, boolean, text), public.creditos_por_aprobar(),
  public.registrar_gestion_cobranza(jsonb), public.cerrar_gestion_cobranza(uuid, text, text), public.cxc_antiguedad(date, uuid)
  to authenticated;
