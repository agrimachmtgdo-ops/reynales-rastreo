-- =============================================================================
-- Pedir camiones T2: formas de cobro configurables y tarifario por ruta
-- (aprobado por Ronald el 2026-11-30: viaje, tonelada, bolsa y qq; tarifario con aviso si la
-- tarifa supera la de referencia en más de 10 %, porcentaje configurable).
--
--   * tipos_tarifa: catálogo de formas de cobro. Por camión (kg_por_unidad vacío) o por peso
--     (kg por unidad: tonelada 1.000, bolsa 50, quintal 46). El costo por peso es
--     tarifa × toneladas × 1.000 / kg por unidad. Una forma ya usada no cambia sus kg (se crea
--     otra, por ejemplo «bolsa 40 kg»); se puede desactivar.
--   * solicitudes_camiones.tarifa_tipo y costos_viaje.tarifa_tipo pasan de lista fija a
--     referencia del catálogo (viaje y tonelada siguen igual: los datos no cambian).
--   * tarifas_ruta: tarifa de referencia por destino (o punto de transbordo), origen opcional,
--     transportista opcional y vigencia. La lee quien ve costos; la escribe logística.
--   * configuracion.tarifa_alerta_pct (10): el panel avisa si la tarifa escrita supera la de
--     referencia en más de ese porcentaje.
-- Reversión: supabase/revertir/20270112000100_tipos_tarifa.sql
-- =============================================================================
set search_path = public, extensions;

create table public.tipos_tarifa (
  clave          text primary key check (clave ~ '^[a-z0-9_]{2,30}$'),
  nombre         text not null check (length(btrim(nombre)) between 2 and 40),
  kg_por_unidad  numeric(9, 2) check (kg_por_unidad is null or (kg_por_unidad > 0 and kg_por_unidad <= 100000)),
  activo         boolean not null default true,
  orden          smallint not null default 0,
  creado_en      timestamptz not null default now()
);
comment on table public.tipos_tarifa is 'Formas de cobro del flete. kg_por_unidad vacío = por camión (viaje); con valor = por peso.';
create unique index tipos_tarifa_nombre_unico on public.tipos_tarifa (lower(btrim(nombre)), coalesce(kg_por_unidad, 0));
insert into public.tipos_tarifa (clave, nombre, kg_por_unidad, orden) values
  ('viaje', 'viaje', null, 1),
  ('tonelada', 'tonelada', 1000, 2),
  ('bolsa', 'bolsa', 50, 3),
  ('qq', 'quintal', 46, 4);
alter table public.tipos_tarifa enable row level security;
create policy tipos_tarifa_leer on public.tipos_tarifa for select to authenticated using (public.es_personal());
revoke all on public.tipos_tarifa from anon;
revoke insert, update, delete on public.tipos_tarifa from authenticated;

alter table public.solicitudes_camiones
  drop constraint solicitudes_camiones_tarifa_tipo_check,
  add constraint solicitudes_camiones_tarifa_tipo_fkey foreign key (tarifa_tipo) references public.tipos_tarifa (clave);
alter table public.costos_viaje
  drop constraint costos_viaje_tarifa_tipo_check,
  add constraint costos_viaje_tarifa_tipo_fkey foreign key (tarifa_tipo) references public.tipos_tarifa (clave);

-- Unidades de cobro por tonelada (nulo = por camión).
create or replace function public.unidades_por_tonelada(p_tipo text)
returns numeric language sql stable security definer
set search_path = public as $$
  select 1000 / kg_por_unidad from public.tipos_tarifa where clave = p_tipo and kg_por_unidad is not null
$$;

create or replace function public.tipo_tarifa_valido(p_tipo text)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.tipos_tarifa where clave = p_tipo and activo)
$$;

-- Crea o corrige una forma de cobro (administrador o logística). Devuelve la clave.
create or replace function public.guardar_tipo_tarifa(
  p_clave text, p_nombre text, p_kg numeric, p_activo boolean default true
) returns text language plpgsql security definer
set search_path = public as $$
declare
  t public.tipos_tarifa;
  v_clave text;
  v_nombre text := btrim(coalesce(p_nombre, ''));
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística cambian las formas de cobro.' using errcode = '42501';
  end if;
  if length(v_nombre) < 2 or length(v_nombre) > 40 then
    raise exception 'Escriba el nombre de la forma de cobro (por ejemplo «bolsa»).';
  end if;
  if p_kg is not null and (p_kg <= 0 or p_kg > 100000) then
    raise exception 'Los kg por unidad deben ser mayores que cero.';
  end if;
  if p_clave is null then
    v_clave := 'tt_' || substr(md5(gen_random_uuid()::text), 1, 8);
    insert into public.tipos_tarifa (clave, nombre, kg_por_unidad, activo, orden)
    values (v_clave, v_nombre, p_kg, coalesce(p_activo, true),
            coalesce((select max(orden) from public.tipos_tarifa), 0) + 1);
    return v_clave;
  end if;
  select * into t from public.tipos_tarifa where clave = p_clave for update;
  if t.clave is null then raise exception 'No existe esa forma de cobro.'; end if;
  if t.kg_por_unidad is distinct from p_kg and (
       exists (select 1 from public.solicitudes_camiones where tarifa_tipo = t.clave)
       or exists (select 1 from public.costos_viaje where tarifa_tipo = t.clave)
       or exists (select 1 from public.tarifas_ruta where tarifa_tipo = t.clave)) then
    raise exception 'Esta forma de cobro ya se usó: no se cambian sus kg. Cree otra (por ejemplo «% 40 kg») y desactive esta.', v_nombre;
  end if;
  if t.clave = 'viaje' and (p_kg is not null or not coalesce(p_activo, true)) then
    raise exception '«Viaje» es la forma de cobro base: no se desactiva ni pasa a ser por peso.';
  end if;
  update public.tipos_tarifa set nombre = v_nombre, kg_por_unidad = p_kg, activo = coalesce(p_activo, true) where clave = t.clave;
  return t.clave;
end $$;

-- ---------------------------------------------------------------------------
-- Tarifario por ruta
-- ---------------------------------------------------------------------------
create table public.tarifas_ruta (
  id                uuid primary key default gen_random_uuid(),
  transportista_id  uuid references public.transportistas (id) on delete cascade,
  origen_id         uuid references public.ubicaciones (id) on delete restrict,
  hasta_id          uuid not null references public.ubicaciones (id) on delete restrict,
  tarifa            numeric(12, 2) not null check (tarifa > 0 and tarifa <= 1000000),
  tarifa_tipo       text not null references public.tipos_tarifa (clave),
  moneda            text not null default 'BOB' check (moneda in ('BOB', 'USD')),
  vigente_desde     date not null default ((now() at time zone 'America/La_Paz')::date),
  vigente_hasta     date,
  nota              text check (nota is null or length(nota) <= 300),
  creado_por        uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en         timestamptz not null default now(),
  check (vigente_hasta is null or vigente_hasta >= vigente_desde),
  check (origen_id is null or origen_id <> hasta_id)
);
comment on table public.tarifas_ruta is 'Tarifa de referencia del flete por destino o punto de transbordo (origen y transportista opcionales).';
create index tarifas_ruta_hasta_idx on public.tarifas_ruta (hasta_id, vigente_desde desc);
alter table public.tarifas_ruta enable row level security;
create policy tarifas_ruta_leer on public.tarifas_ruta for select to authenticated using (public.puede_ver_costos());
create policy tarifas_ruta_crear on public.tarifas_ruta for insert to authenticated with check (public.puede_editar());
create policy tarifas_ruta_editar on public.tarifas_ruta for update to authenticated using (public.puede_editar()) with check (public.puede_editar());
create policy tarifas_ruta_borrar on public.tarifas_ruta for delete to authenticated using (public.puede_editar());
revoke all on public.tarifas_ruta from anon;

-- Porcentaje sobre la tarifa de referencia desde el que el panel avisa.
insert into public.configuracion (clave, valor) values ('tarifa_alerta_pct', '10') on conflict (clave) do nothing;

create or replace function public.fijar_tarifa_alerta_pct(p_pct numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística cambian el aviso de tarifa alta.' using errcode = '42501';
  end if;
  if p_pct is null or p_pct < 0 or p_pct > 200 then
    raise exception 'El porcentaje debe estar entre 0 y 200.';
  end if;
  insert into public.configuracion (clave, valor, actualizado_en) values ('tarifa_alerta_pct', to_jsonb(p_pct), now())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

-- ---------------------------------------------------------------------------
-- Cálculos con la forma de cobro del catálogo
-- ---------------------------------------------------------------------------
create or replace function public.costo_solicitud(p_solicitud uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select case
    when s.tarifa is null or s.estado <> 'confirmado' then null
    when public.unidades_por_tonelada(s.tarifa_tipo) is null then s.tarifa * coalesce(s.camiones_confirmados, 0)
    else s.tarifa * public.unidades_por_tonelada(s.tarifa_tipo) * coalesce(
      (select sum(coalesce(a.toneladas_cargadas, a.toneladas_declaradas)) from public.asignaciones a
        where a.solicitud_id = s.id and a.etapa <> 'cancelado'
          and coalesce(a.toneladas_cargadas, a.toneladas_declaradas) is not null),
      e.toneladas * coalesce(s.camiones_confirmados, 0)
        / greatest(coalesce(e.camiones_necesarios, public.camiones_estimados(e.toneladas)), 1))
  end
  from public.solicitudes_camiones s join public.programa_envios e on e.id = s.envio_id
  where s.id = p_solicitud
$$;

create or replace function public.costos_camiones(p_tc numeric)
returns table (
  asignacion_id uuid, mision_id uuid, tramo int, transportista_id uuid, etapa text, toneladas numeric,
  tarifa numeric, tarifa_tipo text, moneda text, origen_tarifa text,
  costo_tarifa_bs numeric, costo_tarifa_usd numeric,
  ajuste numeric, ajuste_moneda text, ajuste_motivo text, ajuste_bs numeric, ajuste_usd numeric,
  costo_bs numeric, costo_usd numeric
) language sql stable security definer
set search_path = public as $$
  with base as (
    select a.id, a.mision_id, coalesce(a.tramo, 1) as tramo, a.transportista_id, a.etapa::text as etapa,
           coalesce(a.toneladas_cargadas, a.toneladas_declaradas) as tn,
           case when d.asignacion_id is not null then d.tarifa
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa end as tarifa,
           case when d.asignacion_id is not null then d.tarifa_tipo
                when s.estado = 'confirmado' and s.tarifa is not null then s.tarifa_tipo::text end as tarifa_tipo,
           case when d.asignacion_id is not null then d.moneda
                when s.estado = 'confirmado' and s.tarifa is not null then s.moneda::text end as moneda,
           case when d.asignacion_id is not null then 'directo'
                when s.estado = 'confirmado' and s.tarifa is not null then 'solicitud' end as origen,
           j.monto, j.moneda as j_moneda, j.motivo
      from public.asignaciones a
      left join public.costos_viaje d on d.asignacion_id = a.id
      left join public.solicitudes_camiones s on s.id = a.solicitud_id
      left join public.costos_ajuste j on j.asignacion_id = a.id
     where a.etapa <> 'cancelado'
  ),
  monto as (
    select b.*,
           case when b.tarifa is null then null
                when public.unidades_por_tonelada(b.tarifa_tipo) is not null
                  then b.tarifa * b.tn * public.unidades_por_tonelada(b.tarifa_tipo)
                else b.tarifa end as base_moneda
      from base b
  ),
  conv as (
    select m.*,
           m.base_moneda * case when m.moneda = 'USD' then p_tc else 1 end as t_bs,
           m.base_moneda / case when m.moneda = 'USD' then 1 else p_tc end as t_usd,
           m.monto * case when m.j_moneda = 'USD' then p_tc else 1 end as j_bs,
           m.monto / case when m.j_moneda = 'USD' then 1 else p_tc end as j_usd
      from monto m
  )
  select c.id, c.mision_id, c.tramo, c.transportista_id, c.etapa, c.tn,
         c.tarifa, c.tarifa_tipo, c.moneda, c.origen,
         round(c.t_bs, 2), round(c.t_usd, 2),
         c.monto, coalesce(c.j_moneda, 'BOB'), c.motivo, round(c.j_bs, 2), round(c.j_usd, 2),
         case when c.t_bs is null and c.j_bs is null then null else round(coalesce(c.t_bs, 0) + coalesce(c.j_bs, 0), 2) end,
         case when c.t_usd is null and c.j_usd is null then null else round(coalesce(c.t_usd, 0) + coalesce(c.j_usd, 0), 2) end
    from conv c
$$;

create or replace function public.fijar_costo_viaje(
  p_asignacion uuid, p_tarifa numeric, p_tipo text default 'viaje', p_moneda text default 'BOB'
) returns void language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
  v_habia boolean;
begin
  if not public.puede_editar() then
    raise exception 'Solo el administrador o logística anotan el costo del flete.' using errcode = '42501';
  end if;
  select id into v_id from public.asignaciones where id = p_asignacion;
  if v_id is null then raise exception 'No existe ese camión.' using errcode = 'P0002'; end if;
  if p_tarifa is not null and (p_tarifa <= 0 or p_tarifa > 1000000) then
    raise exception 'La tarifa debe ser mayor que cero.' using errcode = '23514';
  end if;
  if not public.tipo_tarifa_valido(coalesce(p_tipo, 'viaje')) then
    raise exception 'Elija una forma de cobro activa del catálogo de tarifas.' using errcode = '23514';
  end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then
    raise exception 'La moneda debe ser BOB o USD.' using errcode = '23514';
  end if;
  v_habia := exists (select 1 from public.costos_viaje where asignacion_id = v_id);
  if p_tarifa is null then
    delete from public.costos_viaje where asignacion_id = v_id;
  else
    insert into public.costos_viaje (asignacion_id, tarifa, tarifa_tipo, moneda, actualizado_en, actualizado_por)
    values (v_id, p_tarifa, coalesce(p_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), now(), auth.uid())
    on conflict (asignacion_id) do update
      set tarifa = excluded.tarifa, tarifa_tipo = excluded.tarifa_tipo, moneda = excluded.moneda,
          actualizado_en = now(), actualizado_por = auth.uid();
  end if;
  -- El historial lo ve todo el personal: registra el cambio, no el monto.
  insert into public.eventos (asignacion_id, tipo, origen, ocurrido_en, detalle)
  values (v_id, 'nota', 'despacho', now(),
          jsonb_build_object('motivo', 'costo_viaje',
                             'nota', case when p_tarifa is null then 'Se quitó el costo del viaje.'
                                          when v_habia then 'Se cambió el costo del viaje.'
                                          else 'Se anotó el costo del viaje.' end));
end $$;

create or replace function public.pedir_camiones(
  p_envio uuid, p_transportista uuid, p_camiones integer, p_presentacion timestamptz default null,
  p_tarifa numeric default null, p_tarifa_tipo text default 'viaje', p_moneda text default 'BOB', p_nota text default null,
  p_tramo smallint default 1, p_hasta uuid default null
) returns uuid language plpgsql security definer
set search_path = public as $$
declare
  e public.programa_envios := public.envio_para_camiones(p_envio);
  v_tramo smallint := coalesce(p_tramo, 1);
  v_destino uuid;
  v_otro uuid;
  v_id uuid;
begin
  if not exists (select 1 from public.transportistas where id = p_transportista) then
    raise exception 'Elija el transportista.';
  end if;
  if p_camiones is null or p_camiones < 1 or p_camiones > 60 then
    raise exception 'Escriba cuántos camiones pide (entre 1 y 60).';
  end if;
  if p_tarifa is not null and p_tarifa < 0 then raise exception 'La tarifa no puede ser negativa.'; end if;
  if not public.tipo_tarifa_valido(coalesce(p_tarifa_tipo, 'viaje')) then
    raise exception 'Elija una forma de cobro activa del catálogo de tarifas.';
  end if;
  if coalesce(p_moneda, 'BOB') not in ('BOB', 'USD') then raise exception 'La moneda es BOB o USD.'; end if;
  if v_tramo not in (1, 2) then raise exception 'El tramo es 1 (desde fábrica) o 2 (desde el transbordo).'; end if;

  select destino_id into v_destino from public.pedidos where id = e.pedido_id;
  if v_tramo = 1 then
    if p_hasta is not null then
      if not exists (select 1 from public.ubicaciones where id = p_hasta and tipo <> 'fabrica') then
        raise exception 'Elija el punto de transbordo del catálogo de Ubicaciones.';
      end if;
      if p_hasta = v_destino then
        raise exception 'El punto de transbordo es el mismo destino final: elija «Destino final».';
      end if;
    end if;
    -- Todos los camiones del tramo 1 terminan en el mismo lugar (la misión tiene un solo tramo 2).
    select coalesce(hasta_id, v_destino) into v_otro from public.solicitudes_camiones
     where envio_id = e.id and tramo = 1 and estado in ('pedido', 'confirmado')
       and hasta_id is distinct from p_hasta
     limit 1;
    if v_otro is not null then
      if v_otro = v_destino then
        raise exception 'Este envío ya tiene camiones pedidos directo a %: todos los del tramo 1 van al mismo lugar. Elija «Destino final» o anule antes esos pedidos.',
          (select nombre from public.ubicaciones where id = v_otro);
      end if;
      raise exception 'Los otros camiones de este envío van hasta % (transbordo): todos los del tramo 1 deben ir al mismo lugar.',
        (select nombre from public.ubicaciones where id = v_otro);
    end if;
  else
    if p_hasta is not null then raise exception 'El tramo 2 va siempre al destino final del pedido.'; end if;
    if public.transbordo_de_envio(e.id) is null then
      raise exception 'Primero pida los camiones del tramo 1 con transbordo («Este camión va hasta»).';
    end if;
  end if;

  if exists (select 1 from public.solicitudes_camiones
              where envio_id = e.id and tramo = v_tramo and transportista_id = p_transportista and estado in ('pedido', 'confirmado')) then
    raise exception 'Ese transportista ya tiene un pedido abierto para este tramo del envío: cambie su respuesta o anúlelo.';
  end if;
  insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, moneda, nota, tramo, hasta_id)
  values (e.id, p_transportista, p_camiones,
          case when v_tramo = 1 then coalesce(p_presentacion, e.presentacion) else p_presentacion end,
          p_tarifa, coalesce(p_tarifa_tipo, 'viaje'), coalesce(p_moneda, 'BOB'), nullif(trim(coalesce(p_nota, '')), ''),
          v_tramo, case when v_tramo = 1 then p_hasta end)
  returning id into v_id;
  perform public.asegurar_tramo_transbordo(e.id);
  return v_id;
end $$;

revoke execute on function public.unidades_por_tonelada(text), public.tipo_tarifa_valido(text),
  public.guardar_tipo_tarifa(text, text, numeric, boolean), public.fijar_tarifa_alerta_pct(numeric) from public, anon;
grant execute on function public.unidades_por_tonelada(text), public.tipo_tarifa_valido(text),
  public.guardar_tipo_tarifa(text, text, numeric, boolean), public.fijar_tarifa_alerta_pct(numeric) to authenticated;
