-- =============================================================================
-- Pedidos · Entrega 1: ciclo de vida del pedido (revisión del 7-dic-2026, plan aprobado)
--
--  P1  Un pedido confirmado se puede AJUSTAR (toneladas y plazo) con causa e historial,
--      y CERRAR CON LO ENTREGADO cuando el cliente acepta el saldo o se anula.
--      Cerrar: administrador, gerencia o el comercial del cliente, con motivo.
--      El pedido cerrado queda «cumplido» con la marca cerrado_en (no vuelve a abrirse solo).
--  P2  Reprogramar o cancelar un envío con la causa «cliente» (mueve el compromiso):
--      solo el administrador o el comercial del cliente, con nota obligatoria.
--      Reprogramar después de la fecha límite del pedido pide confirmarlo (p_fuera_plazo).
--  M2  Una cotización cuyos pedidos se cancelaron todos puede generar el pedido otra vez.
--  B1  Un pedido nuevo (o un cambio de plazo) no acepta una fecha límite ya pasada.
--  B2  «Cumplido» ya se mide con lo despachado con balanza (Programa · Entrega 1).
--
-- No borra ni cambia datos. Reversión: supabase/revertir/20270611000100_pedidos_e1.sql
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Columnas del cierre y tabla de cambios del pedido
-- ---------------------------------------------------------------------------
alter table public.pedidos
  add column if not exists cerrado_en     timestamptz,
  add column if not exists cerrado_por    uuid references public.usuarios (id) on delete set null,
  add column if not exists cierre_motivo  text check (cierre_motivo is null or cierre_motivo in ('cliente_acepta_saldo', 'saldo_anulado', 'otro')),
  add column if not exists cierre_nota    text check (cierre_nota is null or length(cierre_nota) <= 500);
comment on column public.pedidos.cerrado_en is 'Cerrado con lo entregado (saldo aceptado o anulado). El estado queda «cumplido».';

create table if not exists public.cambios_pedido (
  id                  uuid primary key default gen_random_uuid(),
  pedido_id           uuid not null references public.pedidos (id) on delete cascade,
  tipo                text not null check (tipo in ('ajuste', 'cierre')),
  toneladas_anterior  numeric(10, 2),
  toneladas_nueva     numeric(10, 2),
  desde_anterior      date,
  desde_nueva         date,
  hasta_anterior      date,
  hasta_nueva         date,
  causa               text not null check (causa in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra',
                                                     'cliente_acepta_saldo', 'saldo_anulado', 'otro')),
  nota                text check (nota is null or length(nota) <= 500),
  saldo_toneladas     numeric(10, 2),
  usuario_id          uuid references public.usuarios (id) on delete set null default auth.uid(),
  usuario_nombre      text,
  creado_en           timestamptz not null default now()
);
create index if not exists cambios_pedido_idx on public.cambios_pedido (pedido_id, creado_en desc);
alter table public.cambios_pedido enable row level security;
drop policy if exists cambios_pedido_leer on public.cambios_pedido;
create policy cambios_pedido_leer on public.cambios_pedido for select to authenticated
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.pedido_propio(pedido_id)));
revoke all on public.cambios_pedido from anon;
revoke insert, update, delete on public.cambios_pedido from authenticated;
grant select on public.cambios_pedido to authenticated;
comment on table public.cambios_pedido is 'Ajustes de toneladas o plazo y cierres de un pedido confirmado. Se escribe solo con ajustar_pedido y cerrar_pedido_entregado.';

create or replace function public.hoy_la_paz()
returns date language sql stable
set search_path = public as $$
  select (now() at time zone 'America/La_Paz')::date
$$;

-- ¿Es el usuario el administrador o el comercial de este cliente? (quien puede mover el compromiso)
create or replace function public.puede_causa_cliente(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador()
      or (public.es_comercial() and exists (
            select 1 from public.clientes c
             where c.id = p_cliente and (c.comercial_id is null or c.comercial_id = auth.uid())))
$$;

-- ---------------------------------------------------------------------------
-- B1. guardar_pedido: la fecha límite no puede estar en el pasado (al crear o al cambiarla)
-- ---------------------------------------------------------------------------
create or replace function public.guardar_pedido(p_pedido uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_pedido;
  v_cliente uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_incoterm text := upper(trim(coalesce(p_datos ->> 'incoterm', '')));
  v_ton numeric := nullif(p_datos ->> 'toneladas', '')::numeric;
  v_desde date := nullif(p_datos ->> 'entrega_desde', '')::date;
  v_hasta date := nullif(p_datos ->> 'entrega_hasta', '')::date;
  v_actual public.pedidos;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then
    raise exception 'Elija el cliente.';
  end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial de este cliente pueden cargar sus pedidos.' using errcode = '42501';
  end if;
  if coalesce(trim(p_datos ->> 'producto'), '') = '' then raise exception 'Escriba el producto.'; end if;
  if coalesce(v_ton, 0) <= 0 then raise exception 'Escriba las toneladas que pidió el cliente (mayor que 0).'; end if;
  if v_hasta is null then raise exception 'Elija la fecha límite de entrega que pide el cliente.'; end if;
  if v_desde is not null and v_desde > v_hasta then
    raise exception 'La fecha «desde» no puede ser posterior a la fecha límite.';
  end if;
  if not exists (select 1 from public.ubicaciones where id = nullif(p_datos ->> 'destino_id', '')::uuid) then
    raise exception 'Elija el destino.';
  end if;

  if v_id is not null then
    select * into v_actual from public.pedidos where id = v_id for update;
    if v_actual.id is null then raise exception 'No existe ese pedido.'; end if;
    if v_actual.estado <> 'borrador' then
      raise exception 'El pedido ya está confirmado: use «Ajustar toneladas o plazo» en su ficha.';
    end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then
      raise exception 'Solo el administrador o el comercial de este cliente pueden cambiar sus pedidos.' using errcode = '42501';
    end if;
    if v_hasta is distinct from v_actual.entrega_hasta and v_hasta < public.hoy_la_paz() then
      raise exception 'La fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
    end if;
    if public.toneladas_programadas(v_id) > v_ton * 1.03 then
      raise exception 'El programa ya tiene % t: quite envíos antes de bajar el pedido a % t.', public.toneladas_programadas(v_id), v_ton;
    end if;
    update public.pedidos set
      cliente_id = v_cliente,
      orden_compra = nullif(trim(p_datos ->> 'orden_compra'), ''),
      producto = trim(p_datos ->> 'producto'),
      toneladas = v_ton, entrega_desde = v_desde, entrega_hasta = v_hasta,
      destino_id = (p_datos ->> 'destino_id')::uuid,
      incoterm = v_incoterm,
      hito = coalesce(nullif(p_datos ->> 'hito', ''), case when v_incoterm = 'EXW' then 'carga' else 'entrega' end),
      notas = nullif(trim(coalesce(p_datos ->> 'notas', '')), ''),
      comercial_id = coalesce((select comercial_id from public.clientes where id = v_cliente), comercial_id),
      actualizado_en = now()
     where id = v_id;
  else
    if v_hasta < public.hoy_la_paz() then
      raise exception 'La fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
    end if;
    insert into public.pedidos (cliente_id, comercial_id, orden_compra, producto, toneladas, entrega_desde, entrega_hasta,
                                destino_id, incoterm, hito, notas, origen)
    values (v_cliente,
            coalesce((select comercial_id from public.clientes where id = v_cliente),
                     case when public.es_comercial() then auth.uid() end),
            nullif(trim(p_datos ->> 'orden_compra'), ''), trim(p_datos ->> 'producto'), v_ton, v_desde, v_hasta,
            (p_datos ->> 'destino_id')::uuid, v_incoterm,
            coalesce(nullif(p_datos ->> 'hito', ''), case when v_incoterm = 'EXW' then 'carga' else 'entrega' end),
            nullif(trim(coalesce(p_datos ->> 'notas', '')), ''),
            coalesce(nullif(p_datos ->> 'origen', ''), 'manual'))
    returning id into v_id;
  end if;
  return v_id;
exception
  when unique_violation then
    raise exception 'Ese cliente ya tiene un pedido con la orden de compra «%». Revise si es el mismo.', p_datos ->> 'orden_compra';
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revise los datos: hay una fecha o un número con formato incorrecto.';
end $$;

-- ---------------------------------------------------------------------------
-- P1a. Ajustar toneladas o plazo de un pedido confirmado (con causa e historial)
-- p_datos: {toneladas?, entrega_desde?, entrega_hasta?, causa, nota?}
-- ---------------------------------------------------------------------------
create or replace function public.ajustar_pedido(p_pedido uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  v_ton numeric := coalesce(nullif(p_datos ->> 'toneladas', '')::numeric, 0);
  v_desde date;
  v_hasta date := nullif(p_datos ->> 'entrega_hasta', '')::date;
  v_causa text := nullif(trim(coalesce(p_datos ->> 'causa', '')), '');
  v_nota text := nullif(trim(coalesce(p_datos ->> 'nota', '')), '');
  v_prog numeric;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not public.puede_editar_pedidos(p.cliente_id) then
    raise exception 'Solo el administrador o el comercial de este cliente ajustan sus pedidos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') then
    raise exception 'Solo se ajusta un pedido confirmado o en ejecución. Un borrador se cambia con «Editar».';
  end if;
  if v_ton <= 0 then v_ton := p.toneladas; end if;
  if v_ton > 100000 then raise exception 'Revise las toneladas: % t es demasiado.', v_ton; end if;
  v_desde := case when p_datos ? 'entrega_desde' then nullif(p_datos ->> 'entrega_desde', '')::date else p.entrega_desde end;
  v_hasta := coalesce(v_hasta, p.entrega_hasta);
  if v_causa is null or v_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa del ajuste.';
  end if;
  if v_causa in ('cliente', 'otra') and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Escriba una nota: quién lo pidió y cómo (por ejemplo, «correo de Juan Pérez del 05/12»).';
  end if;
  if v_desde is not null and v_desde > v_hasta then
    raise exception 'La fecha «desde» no puede ser posterior a la fecha límite.';
  end if;
  if v_hasta is distinct from p.entrega_hasta and v_hasta < public.hoy_la_paz() then
    raise exception 'La nueva fecha límite (%) ya pasó. Elija hoy o una fecha posterior.', to_char(v_hasta, 'DD/MM/YYYY');
  end if;
  if v_ton = p.toneladas and v_hasta = p.entrega_hasta and v_desde is not distinct from p.entrega_desde then
    raise exception 'No hay cambios: las toneladas y el plazo son los mismos.';
  end if;
  v_prog := public.toneladas_programadas(p.id);
  if v_prog > v_ton * 1.03 then
    raise exception 'El programa ya tiene % t: cancele o reduzca envíos antes de bajar el pedido a % t.', v_prog, v_ton;
  end if;
  insert into public.cambios_pedido (pedido_id, tipo, toneladas_anterior, toneladas_nueva, desde_anterior, desde_nueva,
                                     hasta_anterior, hasta_nueva, causa, nota, usuario_nombre)
  values (p.id, 'ajuste', p.toneladas, v_ton, p.entrega_desde, v_desde, p.entrega_hasta, v_hasta, v_causa, v_nota,
          (select nombre from public.usuarios where id = auth.uid()));
  update public.pedidos
     set toneladas = v_ton, entrega_desde = v_desde, entrega_hasta = v_hasta, actualizado_en = now()
   where id = p.id;
  perform public.recalcular_estado_pedido(p.id);
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise exception 'Revise los datos: hay una fecha o un número con formato incorrecto.';
end $$;

-- ---------------------------------------------------------------------------
-- P1b. Cerrar el pedido con lo entregado (el saldo no se despacha)
-- ---------------------------------------------------------------------------
create or replace function public.cerrar_pedido_entregado(p_pedido uuid, p_motivo text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
  v_desp numeric;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null then raise exception 'No existe ese pedido.'; end if;
  if not (public.puede_editar_pedidos(p.cliente_id) or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador, gerencia o el comercial de este cliente cierran el pedido.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') then
    raise exception 'Solo se cierra un pedido confirmado o en ejecución.';
  end if;
  if p_motivo is null or p_motivo not in ('cliente_acepta_saldo', 'saldo_anulado', 'otro') then
    raise exception 'Elija el motivo del cierre.';
  end if;
  if p_motivo = 'otro' and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Con el motivo «Otro», escriba una nota que explique el cierre.';
  end if;
  if exists (select 1 from public.programa_envios where pedido_id = p.id and estado = 'en_curso') then
    raise exception 'Hay envíos en camino: espere a que se entreguen (o cancele sus camiones) antes de cerrar el pedido.';
  end if;
  if not exists (select 1 from public.programa_envios where pedido_id = p.id and estado = 'cumplido') then
    raise exception 'Todavía no se entregó nada de este pedido: use «Cancelar el pedido».';
  end if;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_desp
    from public.programa_envios where pedido_id = p.id and estado = 'cumplido';

  -- Los envíos que no salieron se cancelan con el motivo del cierre (la misión sin camiones se cancela sola).
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, toneladas_anterior, causa, nota, mueve_compromiso)
  select id, 'cancelado', entrega_vigente, toneladas,
         case when p_motivo = 'cliente_acepta_saldo' then 'cliente' else 'otra' end,
         left('Pedido cerrado con lo entregado' || coalesce(': ' || v_nota, ''), 500),
         p_motivo = 'cliente_acepta_saldo'
    from public.programa_envios where pedido_id = p.id and estado = 'pendiente';
  update public.programa_envios set estado = 'cancelado' where pedido_id = p.id and estado in ('pendiente', 'planificado');

  insert into public.cambios_pedido (pedido_id, tipo, toneladas_anterior, toneladas_nueva, hasta_anterior, hasta_nueva,
                                     causa, nota, saldo_toneladas, usuario_nombre)
  values (p.id, 'cierre', p.toneladas, p.toneladas, p.entrega_hasta, p.entrega_hasta, p_motivo, v_nota,
          greatest(p.toneladas - v_desp, 0), (select nombre from public.usuarios where id = auth.uid()));
  update public.pedidos
     set estado = 'cumplido', cerrado_en = now(), cerrado_por = auth.uid(), cierre_motivo = p_motivo, cierre_nota = v_nota,
         actualizado_en = now()
   where id = p.id;
end $$;

-- El pedido cerrado a mano no vuelve a abrirse con el recálculo automático.
create or replace function public.recalcular_estado_pedido(p_pedido uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  v_despachadas numeric;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') or p.cerrado_en is not null then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_despachadas
    from public.programa_envios where pedido_id = p_pedido and estado = 'cumplido';
  nuevo := case
    when vivos > 0 and cumplidos = vivos and v_despachadas >= p.toneladas * 0.97 then 'cumplido'
    when movidos > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- P2. Reprogramar: la causa «cliente» solo el administrador o el comercial del cliente, con nota;
--     después de la fecha límite del pedido hay que confirmarlo (p_fuera_plazo).
-- ---------------------------------------------------------------------------
drop function if exists public.reprogramar_envio(uuid, date, numeric, text, text);
create or replace function public.reprogramar_envio(
  p_envio uuid, p_fecha date, p_toneladas numeric, p_causa text, p_nota text default null, p_fuera_plazo boolean default false
) returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  v_ton numeric := coalesce(p_toneladas, 0);
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística reprograman envíos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado not in ('pendiente', 'en_curso') then
    raise exception 'Solo se reprograman envíos confirmados y pendientes. Un envío planificado se cambia en el programa.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa del cambio.';
  end if;
  if p_causa = 'cliente' and not public.puede_causa_cliente(p.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente registran un cambio pedido por el cliente. Elija otra causa o pídaselo a ellos.' using errcode = '42501';
  end if;
  if p_causa = 'cliente' and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Con la causa «Pedido del cliente», escriba quién lo pidió y cómo (por ejemplo, «correo de Juan Pérez del 05/12»).';
  end if;
  if p_causa = 'otra' and v_nota is null then
    raise exception 'Con la causa «Otra», escriba una nota que explique el cambio.';
  end if;
  if p_fecha is null then raise exception 'Elija la nueva fecha de entrega.'; end if;
  if v_ton <= 0 then v_ton := e.toneladas; end if;
  if p_fecha = e.entrega_vigente and v_ton = e.toneladas then
    raise exception 'No hay cambios: la fecha y las toneladas son las mismas.';
  end if;
  if p_fecha > p.entrega_hasta and p_fecha > e.entrega_vigente and not coalesce(p_fuera_plazo, false) then
    raise exception 'FUERA_DE_PLAZO: la nueva fecha (%) queda después de la fecha límite del pedido (%). Confirme el cambio o ajuste el plazo del pedido.',
      to_char(p_fecha, 'DD/MM/YYYY'), to_char(p.entrega_hasta, 'DD/MM/YYYY');
  end if;
  if public.toneladas_programadas(p.id, e.id) + v_ton > p.toneladas * 1.03 then
    raise exception 'Con % t el programa superaría las % t del pedido.', v_ton, p.toneladas;
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva,
                                         causa, nota, mueve_compromiso)
  values (p_envio, 'reprogramado', e.entrega_vigente, p_fecha, e.toneladas, v_ton, p_causa, v_nota, p_causa = 'cliente');
  update public.programa_envios
     set entrega_vigente = p_fecha,
         toneladas = v_ton,
         entrega_comprometida = case when p_causa = 'cliente' then p_fecha else entrega_comprometida end
   where id = p_envio;
  update public.pedidos set actualizado_en = now() where id = p.id;
end $$;
revoke execute on function public.reprogramar_envio(uuid, date, numeric, text, text, boolean) from public, anon;
grant execute on function public.reprogramar_envio(uuid, date, numeric, text, text, boolean) to authenticated;

-- Cancelar un envío con la causa «cliente» sigue la misma regla (mueve el compromiso).
create or replace function public.cancelar_envio(p_envio uuid, p_causa text, p_nota text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios;
  p public.pedidos;
  v_nota text := nullif(trim(coalesce(p_nota, '')), '');
begin
  select * into e from public.programa_envios where id = p_envio for update;
  if e.id is null then raise exception 'No existe ese envío.'; end if;
  select * into p from public.pedidos where id = e.pedido_id for update;
  if not public.puede_programar(p.cliente_id) then
    raise exception 'Solo el administrador, el comercial del cliente o logística cancelan envíos.' using errcode = '42501';
  end if;
  if p.estado not in ('confirmado', 'en_ejecucion') or e.estado <> 'pendiente' then
    raise exception 'Solo se cancelan envíos confirmados y pendientes. Un envío planificado se quita en el programa.';
  end if;
  if p_causa is null or p_causa not in ('cliente', 'produccion', 'transporte', 'aduana', 'clima_via', 'otra') then
    raise exception 'Elija la causa.';
  end if;
  if p_causa = 'cliente' and not public.puede_causa_cliente(p.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente registran una cancelación pedida por el cliente. Elija otra causa o pídaselo a ellos.' using errcode = '42501';
  end if;
  if p_causa = 'cliente' and coalesce(length(v_nota), 0) < 3 then
    raise exception 'Con la causa «Pedido del cliente», escriba quién lo pidió y cómo.';
  end if;
  if p_causa = 'otra' and v_nota is null then
    raise exception 'Con la causa «Otra», escriba una nota que explique la cancelación.';
  end if;
  insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, toneladas_anterior, causa, nota, mueve_compromiso)
  values (p_envio, 'cancelado', e.entrega_vigente, e.toneladas, p_causa, v_nota, p_causa = 'cliente');
  update public.programa_envios set estado = 'cancelado' where id = p_envio;
  update public.pedidos set actualizado_en = now() where id = p.id;
  perform public.recalcular_estado_pedido(p.id);
end $$;

-- ---------------------------------------------------------------------------
-- M2. Volver a generar el pedido de una cotización cuyos pedidos se cancelaron todos
-- ---------------------------------------------------------------------------
do $$
declare
  v_src text;
  v_viejo text := 'if c.pedido_id is not null or exists (select 1 from public.cotizacion_lineas where cotizacion_id = p_id and pedido_id is not null) then';
  v_nuevo text := 'if exists (select 1 from public.cotizacion_pedidos_activos(p_id)) then';
begin
  select pg_get_functiondef('public.generar_pedido_cotizacion(uuid)'::regprocedure) into v_src;
  if position(v_viejo in v_src) = 0 then
    raise exception 'generar_pedido_cotizacion cambió: revise la migración de Pedidos · Entrega 1 antes de aplicarla.';
  end if;
  execute replace(v_src, v_viejo, v_nuevo);
end $$;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
revoke execute on function public.ajustar_pedido(uuid, jsonb), public.cerrar_pedido_entregado(uuid, text, text),
  public.puede_causa_cliente(uuid), public.hoy_la_paz() from public, anon;
grant execute on function public.ajustar_pedido(uuid, jsonb), public.cerrar_pedido_entregado(uuid, text, text),
  public.puede_causa_cliente(uuid), public.hoy_la_paz() to authenticated;
