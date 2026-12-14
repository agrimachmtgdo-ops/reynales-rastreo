-- =============================================================================
-- Finanzas · F1 (PR A): tercero único obligatorio y libro único de partidas abiertas (replanteo del módulo de
-- finanzas con SAP como referencia, aprobado por Ronald el 2026-12-14: «Apruebo todo»).
--
--  * Cada cliente, proveedor (también productores de maní), transportista y cuadrilla tiene su tercero: obligatorio.
--  * Un solo libro de deudas: «partidas». Cada deuda nace en su módulo y aquí queda una partida con su tercero,
--    lado (cobrar o pagar), moneda, tipo de cambio del día, saldo y estado (abierta, parcial, compensada, anulada).
--      - Cobranzas: cada cuota de venta (cxc_cuotas) es una partida por cobrar; un ajuste débito aprobado, otra.
--      - Acopio: cada cuenta por pagar aprobada de una liquidación de maní (cuentas_pagar_acopio).
--      - Estiba: cada semana aprobada de una cuadrilla (liquidaciones_estiba).
--      - Por pagar: cada cuota de un documento de proveedor no anulado; la cuota de retención es una partida por
--        pagar al SIN (tercero del sistema «Servicio de Impuestos Nacionales»).
--      - Anticipos entregados (Por pagar, Acopio, Estiba): partidas por cobrar «anticipo_proveedor».
--  * Lo que cancela deudas es una «compensación» con sus líneas: cobros de clientes confirmados, pagos de Acopio,
--    Estiba y Por pagar, aplicaciones de anticipos (cruce), devoluciones y ajustes crédito. La diferencia de cambio de
--    una partida en USD va en su propia línea (no cambia el saldo en USD).
--  * Todo se sincroniza solo, en la misma transacción del módulo, con disparadores defensivos: si la sincronización
--    falla, el módulo sigue y el error queda en fin_sinc_errores; fin_resincronizar() lo vuelve a armar todo.
--  * No se borra ni se cambia nada de los módulos. Los saldos de apertura de Tesorería son por cuenta de dinero,
--    no por tercero: no entran aquí (Ronald dejó la apertura con saldos reales para después).
--
-- Reversión: supabase/revertir/20280225000100_fin_f1_partidas.sql (se detiene si ya hay partidas).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- 1 · Tercero obligatorio
-- ---------------------------------------------------------------------------
-- Tercero del sistema (SIN para retenciones). Una marca única por tercero del sistema.
alter table public.terceros add column sistema text unique check (sistema is null or sistema in ('sin'));

-- Si el nombre del registro no alcanza para un tercero, se crea igual con un nombre de reemplazo.
create or replace function public.trg_tercero_origen()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  d record;
  v_usos integer;
  v_nombre text;
begin
  select * into d from public.tercero_datos_origen(tg_table_name, to_jsonb(new));
  if new.tercero_id is null then
    v_nombre := btrim(coalesce(d.nombre, ''));
    if length(v_nombre) < 2 then
      v_nombre := 'Sin nombre (' || tg_table_name || ' ' || left(new.id::text, 8) || ')';
    end if;
    insert into public.terceros (nombre, documento, pais)
    values (left(v_nombre, 160), case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end,
            case when d.pais ~ '^[A-Z]{2}$' then d.pais end)
    returning id into new.tercero_id;
  elsif tg_op = 'UPDATE' and new.tercero_id = old.tercero_id then
    select (select count(*) from public.clientes where tercero_id = new.tercero_id)
         + (select count(*) from public.proveedores where tercero_id = new.tercero_id)
         + (select count(*) from public.transportistas where tercero_id = new.tercero_id)
         + (select count(*) from public.cuadrillas where tercero_id = new.tercero_id)
      into v_usos;
    if v_usos <= 1 and coalesce(length(btrim(d.nombre)), 0) >= 2 then
      update public.terceros t
         set nombre = left(btrim(d.nombre), 160),
             documento = coalesce(t.documento, case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end)
       where t.id = new.tercero_id;
    end if;
  end if;
  return new;
end $$;

-- Los que aún no tienen tercero lo reciben (el disparador lo crea al tocar la columna).
update public.clientes set tercero_id = null where tercero_id is null;
update public.proveedores set tercero_id = null where tercero_id is null;
update public.transportistas set tercero_id = null where tercero_id is null;
update public.cuadrillas set tercero_id = null where tercero_id is null;

alter table public.clientes alter column tercero_id set not null;
alter table public.proveedores alter column tercero_id set not null;
alter table public.transportistas alter column tercero_id set not null;
alter table public.cuadrillas alter column tercero_id set not null;
alter table public.clientes drop constraint clientes_tercero_id_fkey,
  add constraint clientes_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete restrict;
alter table public.proveedores drop constraint proveedores_tercero_id_fkey,
  add constraint proveedores_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete restrict;
alter table public.transportistas drop constraint transportistas_tercero_id_fkey,
  add constraint transportistas_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete restrict;
alter table public.cuadrillas drop constraint cuadrillas_tercero_id_fkey,
  add constraint cuadrillas_tercero_id_fkey foreign key (tercero_id) references public.terceros (id) on delete restrict;

-- El SIN como tercero (retenciones por pagar).
create or replace function public.tercero_sin()
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  select id into v_id from public.terceros where sistema = 'sin';
  if v_id is null then
    insert into public.terceros (nombre, tipo_persona, pais, tipo_documento, documento, condicion_tributaria, sistema, notas)
    values ('Servicio de Impuestos Nacionales (SIN)', 'juridica', 'BO', 'nit', null, 'con_factura', 'sin',
            'Tercero del sistema: retenciones por pagar.')
    returning id into v_id;
  end if;
  return v_id;
end $$;
select public.tercero_sin();

-- ---------------------------------------------------------------------------
-- 2 · Libro de partidas y compensaciones
-- ---------------------------------------------------------------------------
create table public.partidas (
  id                 uuid primary key default gen_random_uuid(),
  tercero_id         uuid not null references public.terceros (id) on delete restrict,
  lado               text not null check (lado in ('cobrar', 'pagar')),
  clase              text not null check (clase in ('factura_venta', 'nota_credito_venta', 'anticipo_cliente', 'factura_proveedor',
                                                     'liquidacion_acopio', 'semana_estiba', 'flete', 'anticipo_proveedor',
                                                     'retencion', 'saldo_inicial', 'otro')),
  origen_tabla       text not null,
  origen_id          uuid not null,
  documento          text,
  descripcion        text,
  unidad_negocio_id  uuid references public.unidades_negocio (id) on delete restrict,
  centro_costo_id    uuid references public.centros_costo (id) on delete restrict,
  concepto_id        uuid references public.conceptos_financieros (id) on delete restrict,
  fecha              date not null,
  vence_el           date,
  moneda             text not null check (moneda in ('USD', 'BOB')),
  monto              numeric(14,2) not null check (monto > 0),
  tc                 numeric(10,4) not null check (tc > 0),
  monto_bs           numeric(16,2) not null,
  saldo              numeric(14,2) not null,
  estado             text not null default 'abierta' check (estado in ('abierta', 'parcial', 'compensada', 'anulada')),
  creado_en          timestamptz not null default now(),
  creado_por         uuid references public.usuarios (id) on delete set null,
  actualizado_en     timestamptz not null default now(),
  unique (origen_tabla, origen_id)
);
create index partidas_tercero_idx on public.partidas (tercero_id, lado) where estado in ('abierta', 'parcial');
create index partidas_estado_idx on public.partidas (estado, lado);

create table public.compensaciones (
  id            uuid primary key default gen_random_uuid(),
  tipo          text not null check (tipo in ('cobro', 'pago', 'cruce', 'ajuste', 'devolucion')),
  origen_tabla  text not null,
  origen_id     uuid not null,
  tercero_id    uuid not null references public.terceros (id) on delete restrict,
  fecha         date not null,
  moneda        text not null check (moneda in ('USD', 'BOB')),
  tc            numeric(10,4) not null check (tc > 0),
  documento     text,
  estado        text not null default 'vigente' check (estado in ('vigente', 'anulada')),
  creado_en     timestamptz not null default now(),
  creado_por    uuid references public.usuarios (id) on delete set null,
  actualizado_en timestamptz not null default now(),
  unique (origen_tabla, origen_id)
);
create index compensaciones_tercero_idx on public.compensaciones (tercero_id, fecha);

-- Línea «aplicacion»: rebaja el saldo de la partida en su moneda (monto) y vale monto_bs al tipo de cambio del pago.
-- Línea «diferencia_cambio»: solo bolivianos; para partidas en USD, monto × (tc del pago − tc de la partida).
create table public.compensacion_lineas (
  id               uuid primary key default gen_random_uuid(),
  compensacion_id  uuid not null references public.compensaciones (id) on delete cascade,
  partida_id       uuid not null references public.partidas (id) on delete restrict,
  tipo             text not null check (tipo in ('aplicacion', 'diferencia_cambio')),
  monto            numeric(14,2) not null,
  monto_bs         numeric(16,2) not null,
  check ((tipo = 'aplicacion' and monto > 0) or (tipo = 'diferencia_cambio' and monto = 0))
);
create index compensacion_lineas_partida_idx on public.compensacion_lineas (partida_id);
create index compensacion_lineas_comp_idx on public.compensacion_lineas (compensacion_id);

-- Errores de sincronización: el módulo no se detiene; aquí queda qué falló para corregirlo.
create table public.fin_sinc_errores (
  id          bigint generated always as identity primary key,
  origen      text not null,
  origen_id   text,
  error       text not null,
  en          timestamptz not null default now()
);

alter table public.partidas enable row level security;
alter table public.compensaciones enable row level security;
alter table public.compensacion_lineas enable row level security;
alter table public.fin_sinc_errores enable row level security;
-- Lo ven administración, gerencia y tesorería. El dinero de Estiba, solo quienes ven el dinero de estiba (como en E6a).
create policy partidas_leer on public.partidas for select to authenticated
  using (public.gestiona_tesoreria()
         and (origen_tabla not in ('liquidaciones_estiba', 'anticipos_estiba') or public.puede_dinero_estiba()));
create policy compensaciones_leer on public.compensaciones for select to authenticated
  using (public.gestiona_tesoreria()
         and (origen_tabla not in ('pagos_estiba', 'cruce_estiba') or public.puede_dinero_estiba()));
create policy compensacion_lineas_leer on public.compensacion_lineas for select to authenticated
  using (exists (select 1 from public.partidas p where p.id = partida_id)
         and exists (select 1 from public.compensaciones c where c.id = compensacion_id));
create policy fin_sinc_errores_leer on public.fin_sinc_errores for select to authenticated using (public.configura_tesoreria());
revoke all on public.partidas, public.compensaciones, public.compensacion_lineas, public.fin_sinc_errores from anon;
revoke insert, update, delete, truncate on public.partidas, public.compensaciones, public.compensacion_lineas, public.fin_sinc_errores
  from authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Núcleo: guardar partidas y compensaciones
-- ---------------------------------------------------------------------------
-- Saldo y estado de una partida a partir de las líneas de compensaciones vigentes.
create or replace function public.fin_partida_recalcular(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.partidas p
     set saldo = round(p.monto - coalesce((select sum(l.monto) from public.compensacion_lineas l
                                             join public.compensaciones c on c.id = l.compensacion_id
                                            where l.partida_id = p.id and l.tipo = 'aplicacion' and c.estado = 'vigente'), 0), 2),
         actualizado_en = now()
   where p.id = p_id;
  update public.partidas p
     set estado = case when p.estado = 'anulada' then 'anulada'
                       when p.saldo <= 0.005 then 'compensada'
                       when p.saldo < p.monto then 'parcial'
                       else 'abierta' end
   where p.id = p_id;
end $$;

-- Crea o actualiza la partida de un origen. Con p_anulada (o monto ≤ 0) queda anulada; si nunca existió, no se crea.
create or replace function public.fin_partida_guardar(
  p_origen_tabla text, p_origen_id uuid, p_tercero uuid, p_lado text, p_clase text, p_fecha date, p_vence date,
  p_moneda text, p_monto numeric, p_documento text, p_descripcion text, p_unidad uuid, p_centro uuid, p_concepto uuid,
  p_anulada boolean, p_creado_por uuid default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id  uuid;
  v_tc  numeric := coalesce(public.tipo_cambio_del_dia(p_fecha), 6.96);
  v_mon numeric := round(coalesce(p_monto, 0), 2);
begin
  select id into v_id from public.partidas where origen_tabla = p_origen_tabla and origen_id = p_origen_id;
  if p_anulada or v_mon <= 0 or p_tercero is null then
    if v_id is not null then
      update public.partidas set estado = 'anulada', actualizado_en = now() where id = v_id;
    end if;
    return v_id;
  end if;
  if v_id is null then
    insert into public.partidas (tercero_id, lado, clase, origen_tabla, origen_id, documento, descripcion, unidad_negocio_id,
                                 centro_costo_id, concepto_id, fecha, vence_el, moneda, monto, tc, monto_bs, saldo, creado_por)
    values (p_tercero, p_lado, p_clase, p_origen_tabla, p_origen_id, left(p_documento, 80), left(p_descripcion, 300),
            coalesce(p_unidad, (select unidad_id from public.centros_costo where id = p_centro)), p_centro, p_concepto,
            p_fecha, p_vence, p_moneda, v_mon, v_tc, case when p_moneda = 'USD' then round(v_mon * v_tc, 2) else v_mon end,
            v_mon, coalesce(p_creado_por, auth.uid()))
    returning id into v_id;
  else
    update public.partidas
       set tercero_id = p_tercero, lado = p_lado, clase = p_clase, documento = left(p_documento, 80),
           descripcion = left(p_descripcion, 300),
           unidad_negocio_id = coalesce(p_unidad, (select unidad_id from public.centros_costo where id = p_centro)),
           centro_costo_id = p_centro, concepto_id = p_concepto, fecha = p_fecha, vence_el = p_vence, moneda = p_moneda,
           monto = v_mon, tc = v_tc, monto_bs = case when p_moneda = 'USD' then round(v_mon * v_tc, 2) else v_mon end,
           estado = case when estado = 'anulada' then 'abierta' else estado end, actualizado_en = now()
     where id = v_id;
  end if;
  perform public.fin_partida_recalcular(v_id);
  return v_id;
end $$;

-- Crea o rehace una compensación con sus líneas. p_lineas: [{"partida_id":..., "monto":...}] en moneda de cada partida.
-- Las partidas tocadas (antes y ahora) se recalculan. Sin líneas válidas o con p_anulada, queda anulada.
create or replace function public.fin_compensacion_guardar(
  p_origen_tabla text, p_origen_id uuid, p_tipo text, p_fecha date, p_moneda text, p_tc numeric, p_documento text,
  p_lineas jsonb, p_anulada boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id      uuid;
  v_tc      numeric := coalesce(nullif(p_tc, 0), public.tipo_cambio_del_dia(p_fecha), 6.96);
  v_antes   uuid[];
  v_tercero uuid;
  l         record;
  p         public.partidas;
  v_n       integer := 0;
begin
  select id into v_id from public.compensaciones where origen_tabla = p_origen_tabla and origen_id = p_origen_id;
  if v_id is not null then
    select coalesce(array_agg(distinct partida_id), '{}') into v_antes from public.compensacion_lineas where compensacion_id = v_id;
    delete from public.compensacion_lineas where compensacion_id = v_id;
  else
    v_antes := '{}';
  end if;
  select pa.tercero_id into v_tercero
    from jsonb_array_elements(coalesce(p_lineas, '[]')) e join public.partidas pa on pa.id = (e ->> 'partida_id')::uuid
   order by (pa.clase = 'retencion'), pa.fecha limit 1;
  if v_tercero is null and v_id is null then
    return null;
  end if;
  if v_id is null then
    insert into public.compensaciones (tipo, origen_tabla, origen_id, tercero_id, fecha, moneda, tc, documento, estado, creado_por)
    values (p_tipo, p_origen_tabla, p_origen_id, v_tercero, p_fecha, p_moneda, v_tc, left(p_documento, 80),
            case when p_anulada then 'anulada' else 'vigente' end, auth.uid())
    returning id into v_id;
  else
    update public.compensaciones
       set tipo = p_tipo, tercero_id = coalesce(v_tercero, tercero_id), fecha = p_fecha, moneda = p_moneda, tc = v_tc,
           documento = left(p_documento, 80), estado = case when p_anulada then 'anulada' else 'vigente' end, actualizado_en = now()
     where id = v_id;
  end if;
  for l in select (e ->> 'partida_id')::uuid as partida_id, round((e ->> 'monto')::numeric, 2) as monto
             from jsonb_array_elements(coalesce(p_lineas, '[]')) e loop
    continue when l.partida_id is null or l.monto is null or l.monto <= 0;
    select * into p from public.partidas where id = l.partida_id;
    continue when p.id is null;
    insert into public.compensacion_lineas (compensacion_id, partida_id, tipo, monto, monto_bs)
    values (v_id, p.id, 'aplicacion', l.monto, case when p.moneda = 'USD' then round(l.monto * v_tc, 2) else l.monto end);
    if p.moneda = 'USD' and round(l.monto * (v_tc - p.tc), 2) <> 0 then
      insert into public.compensacion_lineas (compensacion_id, partida_id, tipo, monto, monto_bs)
      values (v_id, p.id, 'diferencia_cambio', 0, round(l.monto * (v_tc - p.tc), 2));
    end if;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then
    update public.compensaciones set estado = 'anulada', actualizado_en = now() where id = v_id;
  end if;
  perform public.fin_partida_recalcular(x)
     from (select unnest(v_antes) as x
           union select partida_id from public.compensacion_lineas where compensacion_id = v_id) s;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- 4 · Sincronización por origen
-- ---------------------------------------------------------------------------
-- Cobranzas · cuota de venta.
create or replace function public.fin_sinc_cxc_cuota(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  q public.cxc_cuotas;
  v_ter uuid;
begin
  select * into q from public.cxc_cuotas where id = p_id;
  if q.id is null then
    return public.fin_partida_guardar('cxc_cuotas', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null,
                                      null, null, null, true);
  end if;
  select tercero_id into v_ter from public.clientes where id = q.cliente_id;
  return public.fin_partida_guardar('cxc_cuotas', q.id, v_ter, 'cobrar',
           case when q.origen = 'saldo_inicial' then 'saldo_inicial' else 'factura_venta' end,
           coalesce(q.factura_fecha, q.creado_en::date), q.vence_el, q.moneda, q.monto,
           coalesce(q.factura_numero, (select codigo from public.pedidos where id = q.pedido_id) || ' · cuota ' || q.numero),
           'Venta' || coalesce(' ' || (select producto from public.pedidos where id = q.pedido_id), ''),
           null, null, null, coalesce(q.anulada, false), q.creado_por);
end $$;

-- Cobranzas · ajuste aprobado: débito = otra partida por cobrar; crédito = compensación que rebaja la cuota.
create or replace function public.fin_sinc_cxc_ajuste(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.cxc_ajustes;
  q public.cxc_cuotas;
  v_ter uuid;
  v_part uuid;
  v_fecha date;
begin
  select * into a from public.cxc_ajustes where id = p_id;
  if a.id is null then
    perform public.fin_partida_guardar('cxc_ajustes', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null, null, null, null, true);
    perform public.fin_compensacion_guardar('cxc_ajustes', p_id, 'ajuste', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  select * into q from public.cxc_cuotas where id = a.cuota_id;
  select tercero_id into v_ter from public.clientes where id = q.cliente_id;
  v_fecha := coalesce((to_jsonb(a) ->> 'aprobado_en')::timestamptz::date, (to_jsonb(a) ->> 'creado_en')::timestamptz::date, current_date);
  if a.tipo = 'debito' then
    perform public.fin_partida_guardar('cxc_ajustes', a.id, v_ter, 'cobrar', 'otro', v_fecha, q.vence_el, q.moneda, a.monto,
              'Ajuste débito', coalesce(to_jsonb(a) ->> 'categoria', 'Ajuste'), null, null, null,
              a.estado <> 'aprobado' or coalesce(q.anulada, false));
  else
    v_part := public.fin_sinc_cxc_cuota(q.id);
    perform public.fin_compensacion_guardar('cxc_ajustes', a.id, 'ajuste', v_fecha, q.moneda, null, 'Ajuste crédito',
              jsonb_build_array(jsonb_build_object('partida_id', v_part, 'monto', a.monto)), a.estado <> 'aprobado');
  end if;
end $$;

-- Cobranzas · abono confirmado y sus aplicaciones a cuotas.
create or replace function public.fin_sinc_cxc_abono(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  b public.cxc_abonos;
  v_lineas jsonb;
begin
  select * into b from public.cxc_abonos where id = p_id;
  if b.id is null then
    perform public.fin_compensacion_guardar('cxc_abonos', p_id, 'cobro', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('partida_id', public.fin_sinc_cxc_cuota(x.cuota_id), 'monto', x.monto)), '[]')
    into v_lineas
    from (select cuota_id, sum(monto) as monto from public.cxc_aplicaciones where abono_id = b.id group by cuota_id) x;
  perform public.fin_compensacion_guardar('cxc_abonos', b.id, 'cobro', b.fecha_valor, b.moneda, b.tipo_cambio,
            coalesce(b.numero_operacion, 'Cobro'), v_lineas, b.estado <> 'confirmado');
end $$;

-- Acopio · cuenta por pagar de una liquidación (aprobada y vigente).
create or replace function public.fin_sinc_cuenta_acopio(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cuentas_pagar_acopio;
  v_ter uuid;
begin
  select * into c from public.cuentas_pagar_acopio where id = p_id;
  if c.id is null then
    return public.fin_partida_guardar('cuentas_pagar_acopio', p_id, null, 'pagar', 'otro', current_date, null, 'BOB', 0, null, null, null, null, null, true);
  end if;
  select tercero_id into v_ter from public.proveedores where id = c.proveedor_id;
  return public.fin_partida_guardar('cuentas_pagar_acopio', c.id, v_ter, 'pagar', 'liquidacion_acopio', c.fecha, c.vence_el,
           c.moneda, c.monto_cts / 100.0, 'Cuenta ' || c.numero::text, 'Liquidación de maní', null, null, null,
           c.estado <> 'vigente' or c.aprobada_en is null);
end $$;

-- Acopio · pago o anticipo al productor. Un anticipo es una partida por cobrar; lo aplicado a liquidaciones cruza
-- ambas partidas. Un pago rebaja las liquidaciones a las que se aplicó.
create or replace function public.fin_sinc_pago_acopio(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g public.pagos_acopio;
  v_ter uuid;
  v_ant uuid;
  v_lineas jsonb;
  v_usado numeric;
begin
  select * into g from public.pagos_acopio where id = p_id;
  if g.id is null then
    perform public.fin_partida_guardar('pagos_acopio', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null, null, null, null, true);
    perform public.fin_compensacion_guardar('pagos_acopio', p_id, 'pago', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  select tercero_id into v_ter from public.proveedores where id = g.proveedor_id;
  if g.tipo = 'anticipo' then
    v_ant := public.fin_partida_guardar('pagos_acopio', g.id, v_ter, 'cobrar', 'anticipo_proveedor', g.fecha, null, g.moneda,
               g.monto_cts / 100.0, 'Anticipo de acopio', 'Anticipo a productor', null, null, null, g.anulado_en is not null);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('partida_id', public.fin_sinc_cuenta_acopio(x.cuenta_id), 'monto', x.monto)), '[]'),
         coalesce(sum(x.usado), 0)
    into v_lineas, v_usado
    from (select cuenta_id, sum(monto_cts) / 100.0 as monto, sum(monto_pago_cts) / 100.0 as usado
            from public.aplicaciones_pago_acopio where pago_id = g.id and anulada_en is null group by cuenta_id) x;
  if v_ant is not null and v_usado > 0 then
    v_lineas := v_lineas || jsonb_build_array(jsonb_build_object('partida_id', v_ant, 'monto', v_usado));
  end if;
  perform public.fin_compensacion_guardar('pagos_acopio', g.id, case when g.tipo = 'anticipo' then 'cruce' else 'pago' end,
            g.fecha, g.moneda, g.tipo_cambio, case when g.tipo = 'anticipo' then 'Anticipo aplicado' else 'Pago de acopio' end,
            v_lineas, g.anulado_en is not null);
end $$;

-- Estiba · todo lo de una cuadrilla, en orden de semanas: semanas aprobadas (por pagar), anticipos (por cobrar),
-- cruce de anticipos contra semanas (los más antiguos primero) y pagos contra las semanas abiertas más antiguas.
create or replace function public.fin_sinc_estiba_cuadrilla(p_cuadrilla uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_ter uuid;
  r record;
  s record;
  v_disp numeric;
  v_toma numeric;
  v_lineas jsonb;
  v_ant_saldo jsonb := '{}';
  v_sem_saldo jsonb := '{}';
  v_pid uuid;
begin
  select tercero_id into v_ter from public.cuadrillas where id = p_cuadrilla;
  -- Partidas: semanas y anticipos.
  for r in select * from public.liquidaciones_estiba where cuadrilla_id = p_cuadrilla loop
    perform public.fin_partida_guardar('liquidaciones_estiba', r.id, v_ter, 'pagar', 'semana_estiba', r.semana + 6, r.semana + 6,
              'BOB', r.total_bs, 'Estiba semana ' || to_char(r.semana, 'DD/MM/YYYY'), 'Semana de estiba', null, null, null,
              r.estado not in ('aprobada', 'pagada'));
  end loop;
  for r in select * from public.anticipos_estiba where cuadrilla_id = p_cuadrilla loop
    perform public.fin_partida_guardar('anticipos_estiba', r.id, v_ter, 'cobrar', 'anticipo_proveedor', r.fecha, null, 'BOB',
              r.monto_bs, coalesce(r.numero, 'Anticipo de estiba'), 'Anticipo a cuadrilla', null, null, null,
              r.anulado_en is not null or (coalesce(r.por_aprobar, false) and r.aprobado_en is null));
  end loop;
  -- Saldos de trabajo (sin compensaciones de estiba).
  select coalesce(jsonb_object_agg(p.id, p.monto), '{}') into v_ant_saldo
    from public.partidas p where p.origen_tabla = 'anticipos_estiba' and p.estado <> 'anulada'
     and p.origen_id in (select id from public.anticipos_estiba where cuadrilla_id = p_cuadrilla);
  select coalesce(jsonb_object_agg(p.id, p.monto), '{}') into v_sem_saldo
    from public.partidas p where p.origen_tabla = 'liquidaciones_estiba' and p.estado <> 'anulada'
     and p.origen_id in (select id from public.liquidaciones_estiba where cuadrilla_id = p_cuadrilla);
  -- Cruce por semana: anticipos de esa semana o anteriores aún no usados.
  for r in select l.*, p.id as pid from public.liquidaciones_estiba l
             left join public.partidas p on p.origen_tabla = 'liquidaciones_estiba' and p.origen_id = l.id
            where l.cuadrilla_id = p_cuadrilla order by l.semana loop
    v_lineas := '[]';
    if r.pid is not null and (v_sem_saldo ? r.pid::text) then
      v_disp := (v_sem_saldo ->> r.pid::text)::numeric;
      for s in select p.id from public.partidas p join public.anticipos_estiba a on a.id = p.origen_id
                where p.origen_tabla = 'anticipos_estiba' and a.cuadrilla_id = p_cuadrilla and a.semana <= r.semana
                  and (v_ant_saldo ? p.id::text) order by a.semana, a.fecha, a.id loop
        exit when v_disp <= 0;
        v_toma := least(v_disp, (v_ant_saldo ->> s.id::text)::numeric);
        continue when v_toma <= 0;
        v_lineas := v_lineas || jsonb_build_array(jsonb_build_object('partida_id', s.id, 'monto', v_toma),
                                                  jsonb_build_object('partida_id', r.pid, 'monto', v_toma));
        v_ant_saldo := jsonb_set(v_ant_saldo, array[s.id::text], to_jsonb((v_ant_saldo ->> s.id::text)::numeric - v_toma));
        v_disp := v_disp - v_toma;
      end loop;
      v_sem_saldo := jsonb_set(v_sem_saldo, array[r.pid::text], to_jsonb(v_disp));
    end if;
    -- Origen de la compensación de cruce: la misma semana (otra tabla lógica).
    v_pid := public.fin_compensacion_guardar('cruce_estiba', r.id, 'cruce', r.semana + 6, 'BOB', 1, 'Anticipos de la semana',
               (select coalesce(jsonb_agg(jsonb_build_object('partida_id', k, 'monto', m)), '[]')
                  from (select e ->> 'partida_id' as k, sum((e ->> 'monto')::numeric) as m
                          from jsonb_array_elements(v_lineas) e group by 1) z), jsonb_array_length(v_lineas) = 0);
  end loop;
  -- Pagos: contra las semanas abiertas más antiguas hasta esa semana.
  for r in select * from public.pagos_estiba where cuadrilla_id = p_cuadrilla order by semana, fecha_pago, id loop
    v_lineas := '[]';
    if r.anulado_en is null then
      v_disp := r.total_bs;
      for s in select p.id from public.partidas p join public.liquidaciones_estiba l on l.id = p.origen_id
                where p.origen_tabla = 'liquidaciones_estiba' and l.cuadrilla_id = p_cuadrilla and l.semana <= r.semana
                  and (v_sem_saldo ? p.id::text) order by l.semana loop
        exit when v_disp <= 0;
        v_toma := least(v_disp, (v_sem_saldo ->> s.id::text)::numeric);
        continue when v_toma <= 0;
        v_lineas := v_lineas || jsonb_build_array(jsonb_build_object('partida_id', s.id, 'monto', v_toma));
        v_sem_saldo := jsonb_set(v_sem_saldo, array[s.id::text], to_jsonb((v_sem_saldo ->> s.id::text)::numeric - v_toma));
        v_disp := v_disp - v_toma;
      end loop;
    end if;
    perform public.fin_compensacion_guardar('pagos_estiba', r.id, 'pago', coalesce(r.fecha_pago, r.semana + 6), 'BOB', 1,
              coalesce(r.numero, 'Pago de estiba'), v_lineas, r.anulado_en is not null);
  end loop;
end $$;

-- Por pagar · una cuota de un documento de proveedor (no anulado). La de retención se debe al SIN.
create or replace function public.fin_sinc_cxp_cuota(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  q public.cxp_cuotas;
  d public.cxp_documentos;
begin
  select * into q from public.cxp_cuotas where id = p_id;
  if q.id is null then
    return public.fin_partida_guardar('cxp_cuotas', p_id, null, 'pagar', 'otro', current_date, null, 'BOB', 0, null, null, null, null, null, true);
  end if;
  select * into d from public.cxp_documentos where id = q.documento_id;
  return public.fin_partida_guardar('cxp_cuotas', q.id,
           case when q.destino = 'retencion' then public.tercero_sin() else d.tercero_id end, 'pagar',
           case when q.destino = 'retencion' then 'retencion' when d.tipo = 'factura' then 'factura_proveedor' else 'otro' end,
           d.fecha, q.vence_el, d.moneda, q.monto,
           coalesce(d.numero_proveedor, to_jsonb(d) ->> 'numero', d.tipo) || case when q.numero > 1 then ' · cuota ' || q.numero else '' end,
           case when q.destino = 'retencion' then 'Retención ' || coalesce(d.retencion_tipo, '') else d.descripcion end,
           null, d.centro_id, d.concepto_id, d.estado = 'anulado');
end $$;

create or replace function public.fin_sinc_cxp_documento(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.fin_sinc_cxp_cuota(id) from public.cxp_cuotas where documento_id = p_id;
end $$;

-- Por pagar · pago vigente y sus aplicaciones.
create or replace function public.fin_sinc_cxp_pago(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  g public.cxp_pagos;
  v_lineas jsonb;
begin
  select * into g from public.cxp_pagos where id = p_id;
  if g.id is null then
    perform public.fin_compensacion_guardar('cxp_pagos', p_id, 'pago', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('partida_id', public.fin_sinc_cxp_cuota(x.cuota_id), 'monto', x.monto)), '[]')
    into v_lineas
    from (select cuota_id, sum(monto) as monto from public.cxp_aplicaciones where pago_id = g.id group by cuota_id) x;
  perform public.fin_compensacion_guardar('cxp_pagos', g.id, 'pago', g.fecha, g.moneda, null, coalesce(to_jsonb(g) ->> 'numero', 'Pago'),
            v_lineas, g.estado <> 'vigente');
end $$;

-- Por pagar · anticipo entregado (por cobrar al proveedor).
create or replace function public.fin_sinc_cxp_anticipo(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare a public.cxp_anticipos;
begin
  select * into a from public.cxp_anticipos where id = p_id;
  if a.id is null then
    return public.fin_partida_guardar('cxp_anticipos', p_id, null, 'cobrar', 'otro', current_date, null, 'BOB', 0, null, null, null, null, null, true);
  end if;
  return public.fin_partida_guardar('cxp_anticipos', a.id, a.tercero_id, 'cobrar', 'anticipo_proveedor', a.fecha,
           a.entrega_esperada, a.moneda, a.monto, a.numero, a.finalidad, null, a.centro_id, null, a.estado <> 'entregado');
end $$;

-- Por pagar · aplicación de un anticipo a una cuota (cruce) y devolución del anticipo.
create or replace function public.fin_sinc_cxp_anticipo_aplicacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare x public.cxp_anticipo_aplicaciones;
begin
  select * into x from public.cxp_anticipo_aplicaciones where id = p_id;
  if x.id is null then
    perform public.fin_compensacion_guardar('cxp_anticipo_aplicaciones', p_id, 'cruce', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  perform public.fin_compensacion_guardar('cxp_anticipo_aplicaciones', x.id, 'cruce', x.fecha,
            (select moneda from public.cxp_anticipos where id = x.anticipo_id), public.tipo_cambio_del_dia(x.fecha),
            'Anticipo aplicado',
            jsonb_build_array(jsonb_build_object('partida_id', public.fin_sinc_cxp_anticipo(x.anticipo_id), 'monto', x.monto),
                              jsonb_build_object('partida_id', public.fin_sinc_cxp_cuota(x.cuota_id), 'monto', x.monto)),
            x.estado <> 'vigente');
end $$;

create or replace function public.fin_sinc_cxp_anticipo_devolucion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare x public.cxp_anticipo_devoluciones;
begin
  select * into x from public.cxp_anticipo_devoluciones where id = p_id;
  if x.id is null then
    perform public.fin_compensacion_guardar('cxp_anticipo_devoluciones', p_id, 'devolucion', current_date, 'BOB', null, null, '[]', true);
    return;
  end if;
  perform public.fin_compensacion_guardar('cxp_anticipo_devoluciones', x.id, 'devolucion', x.fecha,
            (select moneda from public.cxp_anticipos where id = x.anticipo_id), public.tipo_cambio_del_dia(x.fecha),
            'Devolución de anticipo',
            jsonb_build_array(jsonb_build_object('partida_id', public.fin_sinc_cxp_anticipo(x.anticipo_id), 'monto', x.monto)),
            x.estado <> 'vigente');
end $$;

-- ---------------------------------------------------------------------------
-- 5 · Disparadores defensivos
-- ---------------------------------------------------------------------------
-- Llama la sincronización que corresponde; si falla, deja el error y el módulo sigue.
create or replace function public.fin_sinc(p_que text, p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if p_id is null then return; end if;
  begin
    case p_que
      when 'cxc_cuota' then perform public.fin_sinc_cxc_cuota(p_id);
      when 'cxc_ajuste' then perform public.fin_sinc_cxc_ajuste(p_id);
      when 'cxc_abono' then perform public.fin_sinc_cxc_abono(p_id);
      when 'cuenta_acopio' then perform public.fin_sinc_cuenta_acopio(p_id);
      when 'pago_acopio' then perform public.fin_sinc_pago_acopio(p_id);
      when 'estiba' then perform public.fin_sinc_estiba_cuadrilla(p_id);
      when 'cxp_documento' then perform public.fin_sinc_cxp_documento(p_id);
      when 'cxp_cuota' then perform public.fin_sinc_cxp_cuota(p_id);
      when 'cxp_pago' then perform public.fin_sinc_cxp_pago(p_id);
      when 'cxp_anticipo' then perform public.fin_sinc_cxp_anticipo(p_id);
      when 'cxp_anticipo_aplicacion' then perform public.fin_sinc_cxp_anticipo_aplicacion(p_id);
      when 'cxp_anticipo_devolucion' then perform public.fin_sinc_cxp_anticipo_devolucion(p_id);
      else raise exception 'origen desconocido: %', p_que;
    end case;
  exception when others then
    insert into public.fin_sinc_errores (origen, origen_id, error) values (p_que, p_id::text, left(sqlerrm, 500));
  end;
end $$;

-- Un disparador por tabla: TG_ARGV[0] = qué sincronizar, TG_ARGV[1] = columna con el id a sincronizar.
create or replace function public.trg_fin_sinc()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_nuevo uuid;
  v_viejo uuid;
begin
  if tg_op <> 'DELETE' then v_nuevo := (to_jsonb(new) ->> tg_argv[1])::uuid; end if;
  if tg_op <> 'INSERT' then v_viejo := (to_jsonb(old) ->> tg_argv[1])::uuid; end if;
  perform public.fin_sinc(tg_argv[0], v_nuevo);
  if v_viejo is distinct from v_nuevo then perform public.fin_sinc(tg_argv[0], v_viejo); end if;
  return null;
end $$;

create trigger fin_sinc after insert or update or delete on public.cxc_cuotas for each row execute function public.trg_fin_sinc('cxc_cuota', 'id');
create trigger fin_sinc after insert or update or delete on public.cxc_ajustes for each row execute function public.trg_fin_sinc('cxc_ajuste', 'id');
create trigger fin_sinc after insert or update or delete on public.cxc_abonos for each row execute function public.trg_fin_sinc('cxc_abono', 'id');
create trigger fin_sinc after insert or update or delete on public.cxc_aplicaciones for each row execute function public.trg_fin_sinc('cxc_abono', 'abono_id');
create trigger fin_sinc after insert or update or delete on public.cuentas_pagar_acopio for each row execute function public.trg_fin_sinc('cuenta_acopio', 'id');
create trigger fin_sinc after insert or update or delete on public.pagos_acopio for each row execute function public.trg_fin_sinc('pago_acopio', 'id');
create trigger fin_sinc after insert or update or delete on public.aplicaciones_pago_acopio for each row execute function public.trg_fin_sinc('pago_acopio', 'pago_id');
create trigger fin_sinc after insert or update or delete on public.liquidaciones_estiba for each row execute function public.trg_fin_sinc('estiba', 'cuadrilla_id');
create trigger fin_sinc after insert or update or delete on public.anticipos_estiba for each row execute function public.trg_fin_sinc('estiba', 'cuadrilla_id');
create trigger fin_sinc after insert or update or delete on public.pagos_estiba for each row execute function public.trg_fin_sinc('estiba', 'cuadrilla_id');
create trigger fin_sinc after insert or update or delete on public.cxp_documentos for each row execute function public.trg_fin_sinc('cxp_documento', 'id');
create trigger fin_sinc after insert or update or delete on public.cxp_cuotas for each row execute function public.trg_fin_sinc('cxp_cuota', 'id');
create trigger fin_sinc after insert or update or delete on public.cxp_pagos for each row execute function public.trg_fin_sinc('cxp_pago', 'id');
create trigger fin_sinc after insert or update or delete on public.cxp_aplicaciones for each row execute function public.trg_fin_sinc('cxp_pago', 'pago_id');
create trigger fin_sinc after insert or update or delete on public.cxp_anticipos for each row execute function public.trg_fin_sinc('cxp_anticipo', 'id');
create trigger fin_sinc after insert or update or delete on public.cxp_anticipo_aplicaciones for each row execute function public.trg_fin_sinc('cxp_anticipo_aplicacion', 'id');
create trigger fin_sinc after insert or update or delete on public.cxp_anticipo_devoluciones for each row execute function public.trg_fin_sinc('cxp_anticipo_devolucion', 'id');

-- ---------------------------------------------------------------------------
-- 6 · Unir terceros mueve también partidas, compensaciones y documentos de Por pagar
-- ---------------------------------------------------------------------------
create or replace function public.unir_terceros(p_queda uuid, p_sale uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  q public.terceros;
  s public.terceros;
begin
  if not public.configura_tesoreria() then
    raise exception 'Unir terceros lo hacen administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 10 then raise exception 'Escriba el motivo (al menos 10 letras).'; end if;
  if p_queda = p_sale then raise exception 'Elija dos terceros distintos.'; end if;
  select * into q from public.terceros where id = p_queda and fusionado_en is null for update;
  select * into s from public.terceros where id = p_sale and fusionado_en is null for update;
  if q.id is null or s.id is null then raise exception 'Uno de los terceros no existe o ya se unió a otro.'; end if;
  if s.sistema is not null then raise exception 'El tercero del sistema no se une a otro.'; end if;
  if q.documento_norm is not null and s.documento_norm is not null and q.documento_norm <> s.documento_norm then
    raise exception 'Tienen documentos distintos (% y %). Corrija el documento antes de unir.', q.documento, s.documento;
  end if;
  update public.clientes set tercero_id = p_queda where tercero_id = p_sale;
  update public.proveedores set tercero_id = p_queda where tercero_id = p_sale;
  update public.transportistas set tercero_id = p_queda where tercero_id = p_sale;
  update public.cuadrillas set tercero_id = p_queda where tercero_id = p_sale;
  update public.cxp_documentos set tercero_id = p_queda where tercero_id = p_sale;
  update public.cxp_pagos set tercero_id = p_queda where tercero_id = p_sale;
  update public.cxp_anticipos set tercero_id = p_queda where tercero_id = p_sale;
  update public.partidas set tercero_id = p_queda, actualizado_en = now() where tercero_id = p_sale;
  update public.compensaciones set tercero_id = p_queda, actualizado_en = now() where tercero_id = p_sale;
  update public.terceros
     set documento = coalesce(q.documento, s.documento), tipo_documento = coalesce(q.tipo_documento, s.tipo_documento),
         tipo_persona = coalesce(q.tipo_persona, s.tipo_persona), pais = coalesce(q.pais, s.pais),
         condicion_tributaria = coalesce(q.condicion_tributaria, s.condicion_tributaria),
         pago_medio = coalesce(q.pago_medio, s.pago_medio), pago_moneda = coalesce(q.pago_moneda, s.pago_moneda),
         notas = coalesce(q.notas, s.notas)
   where id = p_queda;
  update public.terceros set fusionado_en = p_queda, activo = false where id = p_sale;
  update public.terceros set fusionado_en = p_queda where fusionado_en = p_sale;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('tercero', p_queda, 'unir', jsonb_build_object('sale', p_sale, 'nombre_sale', s.nombre, 'motivo', btrim(p_motivo)));
end $$;

-- ---------------------------------------------------------------------------
-- 7 · Volver a armar todo (repetible) y carga de lo que ya existe
-- ---------------------------------------------------------------------------
create or replace function public.fin_resincronizar()
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_err_antes bigint := (select coalesce(max(id), 0) from public.fin_sinc_errores);
begin
  if auth.uid() is not null and not public.configura_tesoreria() then
    raise exception 'Volver a armar el libro lo hacen administración o gerencia.' using errcode = '42501';
  end if;
  perform public.fin_sinc('cxc_cuota', id) from public.cxc_cuotas;
  perform public.fin_sinc('cxc_ajuste', id) from public.cxc_ajustes;
  perform public.fin_sinc('cxc_abono', id) from public.cxc_abonos;
  perform public.fin_sinc('cuenta_acopio', id) from public.cuentas_pagar_acopio;
  perform public.fin_sinc('pago_acopio', id) from public.pagos_acopio;
  perform public.fin_sinc('estiba', id) from public.cuadrillas;
  perform public.fin_sinc('cxp_documento', id) from public.cxp_documentos;
  perform public.fin_sinc('cxp_pago', id) from public.cxp_pagos;
  perform public.fin_sinc('cxp_anticipo', id) from public.cxp_anticipos;
  perform public.fin_sinc('cxp_anticipo_aplicacion', id) from public.cxp_anticipo_aplicaciones;
  perform public.fin_sinc('cxp_anticipo_devolucion', id) from public.cxp_anticipo_devoluciones;
  perform public.fin_partida_recalcular(id) from public.partidas;
  return jsonb_build_object('partidas', (select count(*) from public.partidas),
                            'compensaciones', (select count(*) from public.compensaciones),
                            'errores_nuevos', (select count(*) from public.fin_sinc_errores where id > v_err_antes));
end $$;

select public.fin_resincronizar();

-- ---------------------------------------------------------------------------
-- 8 · Permisos
-- ---------------------------------------------------------------------------
revoke all on function public.tercero_sin(), public.fin_partida_recalcular(uuid),
  public.fin_partida_guardar(text, uuid, uuid, text, text, date, date, text, numeric, text, text, uuid, uuid, uuid, boolean, uuid),
  public.fin_compensacion_guardar(text, uuid, text, date, text, numeric, text, jsonb, boolean),
  public.fin_sinc_cxc_cuota(uuid), public.fin_sinc_cxc_ajuste(uuid), public.fin_sinc_cxc_abono(uuid),
  public.fin_sinc_cuenta_acopio(uuid), public.fin_sinc_pago_acopio(uuid), public.fin_sinc_estiba_cuadrilla(uuid),
  public.fin_sinc_cxp_cuota(uuid), public.fin_sinc_cxp_documento(uuid), public.fin_sinc_cxp_pago(uuid),
  public.fin_sinc_cxp_anticipo(uuid), public.fin_sinc_cxp_anticipo_aplicacion(uuid), public.fin_sinc_cxp_anticipo_devolucion(uuid),
  public.fin_sinc(text, uuid), public.trg_fin_sinc()
  from public, anon, authenticated;
revoke execute on function public.fin_resincronizar() from public, anon;
grant execute on function public.fin_resincronizar() to authenticated;
