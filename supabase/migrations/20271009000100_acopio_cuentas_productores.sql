-- =============================================================================
-- Fase 1 · Parte D · Acopio de maní en la Planta Monteagudo: cuentas por pagar a productores, anticipos y pagos
-- (plan aprobado por Ronald el 12-dic-2026; encargo «Fase 1 · acopio de maní en la Planta Monteagudo», PR 4).
-- Se apoya en las Partes A, B y C (20271006000100, 20271007000100, 20271008000100) y, como ellas, va detrás del módulo
-- «acopio»: con el módulo apagado (Yacuiba) las tablas no muestran filas y todas las funciones se niegan.
-- Tablas PROPIAS de cuentas por pagar: no usa ni toca las cuentas por cobrar (cxc_*). La app registra pagos; no mueve
-- dinero ni se conecta a bancos. No trae ningún monto, plazo ni pago real.
--
--  1 · Cuenta por pagar (cuentas_pagar_acopio): una por cada liquidación APROBADA con total mayor que cero, en la moneda
--      de la liquidación y por su total exacto en centavos (enteros). Se crea sola al aprobar (disparador) y, para las
--      liquidaciones ya aprobadas, al aplicar esta migración. Vence a los pago_plazo_dias días de la aprobación (vacío =
--      sin plazo; lo cambia gerencia con motivo y vale para las cuentas nuevas). Si la liquidación se anula (solo
--      cuando no tiene pagos ni anticipos aplicados), la cuenta queda anulada.
--  2 · Pagos y anticipos (pagos_acopio): numerados con un contador propio (comprobante CP-00001…), solo a productores
--      del tipo de proveedor del acopio, con fecha (no futura; tesorería hasta pago_fecha_atras_dias días atrás, 7 por
--      omisión; más atrás, alguien que además decide: gerencia o el administrador, y queda marcado), moneda (USD o
--      BOB), monto, medio (efectivo, transferencia, cheque o depósito), referencia (obligatoria salvo en efectivo, con
--      al menos 2 letras o números: no se repite el mismo número de operación o cheque del mismo medio entre pagos sin
--      anular), tipo de cambio y observaciones.
--      Tipo de cambio: el cargado a la fecha del pago (o el último anterior) si no tiene más de tipo_cambio_max_dias días
--      (Parte C); uno más viejo no se usa (si el pago lo necesita, se escribe a mano). Uno escrito a mano lleva motivo y
--      guarda al lado el oficial; tesorería lo escribe solo dentro de ±tc_manual_tolerancia_pct % (2 por omisión) del
--      cargado vigente; fuera de esa banda, o sin cargado vigente, lo registra alguien que además decide (gerencia o el
--      administrador) y queda marcado «fuera de banda» (tc_fuera_banda). A un anticipo registrado sin tipo de cambio se
--      lo pone después gerencia o el administrador, con motivo (fijar_tipo_cambio_pago_acopio).
--      · Un «pago» se aplica al registrarlo a una o más liquidaciones del productor; lo que sobre queda a favor de la
--        empresa (como un anticipo), para aplicarlo después. Un pago no tiene fecha anterior a la aprobación de las
--        liquidaciones que paga (lo entregado antes es un anticipo).
--      · Un «anticipo» se entrega antes de liquidar y se aplica después, a mano, a una o varias liquidaciones (el panel
--        sugiere empezar por la más antigua). Se puede aplicar en partes: lo no aplicado queda disponible.
--  3 · Aplicaciones (aplicaciones_pago_acopio): qué parte de un pago o anticipo (monto_pago_cts, en la moneda del pago)
--      paga qué cuenta (monto_cts, en la moneda de la cuenta). En la misma moneda son iguales; en otra se convierte con
--      el tipo de cambio del pago, en enteros y redondeando a centavos una sola vez (desde ,5 hacia arriba): Bs → USD
--      = Bs ÷ tc; USD → Bs = USD × tc. Lo aplicado a una cuenta nunca pasa su saldo; si lo pasa por menos de un centavo
--      de la moneda del pago (pagar en USD una cuenta en Bs), el abono se topa en el saldo y la cuenta se cierra (la
--      historia guarda lo calculado y lo topado).
--      No se paga (ni se aplica un anticipo a) una liquidación con avisos sin resolver de la Parte C (un microlote
--      cambió después de aprobarla), ni una anulada.
--  4 · Anulación con motivo (gerencia o el administrador), nunca se borra: un pago o anticipo anulado deja sin efecto
--      sus aplicaciones (los saldos vuelven). También se anula una aplicación sola (el monto vuelve a quedar
--      disponible). Separación de funciones: quien registró el pago (o hizo la aplicación) no lo anula; el
--      administrador sí, y la anulación queda marcada «sin separación de funciones».
--  5 · Una liquidación aprobada con pagos o anticipos aplicados NO se anula (anular_liquidacion_acopio de la Parte C,
--      con la negativa que la Parte C dejó pendiente): primero gerencia anula esos pagos o aplicaciones. Un disparador
--      lo vigila también para escrituras directas en la tabla.
--  6 · Historia (acopio_pagos_eventos): cuentas creadas y anuladas, pagos, anticipos, aplicaciones, anulaciones y
--      cambios del plazo, con usuario, hora, motivo y detalle.
--  7 · Lectura: saldos_productores_acopio() (saldo por productor y moneda; cuenta también las pagadas con avisos) y
--      cuentas_pagar_productor_acopio() (las cuentas de un productor con su saldo y si tienen avisos, que tesorería no
--      lee en las tablas de la Parte C).
--  8 · Parte C: el aviso automático de un microlote (acopio_alerta_liquidacion) bloquea la liquidación (for no key
--      update) antes de dejar el aviso, para no cruzarse con un pago que la está aplicando.
--
-- Permisos: ven las cuentas administrador, gerencia, producción y tesorería (acopio_ve_pagos()); registran pagos,
-- anticipos y aplicaciones tesorería o el administrador; anulan gerencia o el administrador. Almacén, logística y
-- comercial no ven nada. Tesorería ve lo que se debe por liquidación (número, fecha, monto), no los precios ni las
-- líneas de la liquidación.
-- Reversión: supabase/revertir/20271009000100_acopio_cuentas_productores.sql (se detiene si hay pagos o anticipos,
-- también anulados; devuelve acopio_alerta_liquidacion y anular_liquidacion_acopio a la Parte C).
-- =============================================================================

-- ¿Quién ve las cuentas por pagar a productores? (políticas de lectura; el panel pide lo mismo)
create or replace function public.acopio_ve_pagos()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.acopio_activo()
     and (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
          or public.tiene_perfil('produccion') or public.tiene_perfil('tesoreria'))
$$;
comment on function public.acopio_ve_pagos() is 'true si el usuario ve las cuentas por pagar a productores del acopio: módulo prendido y perfil administrador, gerencia, producción o tesorería.';
revoke all on function public.acopio_ve_pagos() from public, anon;
grant execute on function public.acopio_ve_pagos() to authenticated, service_role;

-- ¿Quién registra pagos, anticipos y aplicaciones? Tesorería o el administrador. Anulan: acopio_decide() (Parte B).
create or replace function public.acopio_registra_pagos()
returns boolean language sql stable
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('tesoreria')
$$;
revoke all on function public.acopio_registra_pagos() from public, anon, authenticated;

-- Conversión exacta de centavos entre monedas con el tipo de cambio (Bs por USD, 4 decimales), en enteros y redondeando
-- una vez (desde ,5 hacia arriba). El panel hace la misma cuenta (convertirCts en acopioPagos.ts).
create or replace function public.acopio_convertir_cts(p_cts bigint, p_de text, p_a text, p_tc numeric)
returns bigint language plpgsql immutable
set search_path = public as $$
declare
  t numeric := round(p_tc * 10000);
begin
  if p_cts is null or p_cts <= 0 then return 0; end if;
  if p_de = p_a then return p_cts; end if;
  if t is null or t <= 0 then raise exception 'Falta el tipo de cambio para convertir de % a %.', p_de, p_a; end if;
  if p_de = 'USD' then return div(2 * p_cts * t + 10000, 20000)::bigint; end if;
  return div(2 * p_cts * 10000 + t, 2 * t)::bigint;
end $$;
revoke all on function public.acopio_convertir_cts(bigint, text, text, numeric) from public, anon, authenticated;

-- «1.234,56 USD» / «98,40 Bs» para los mensajes.
create or replace function public.acopio_texto_cts(p_cts bigint, p_moneda text)
returns text language sql immutable
set search_path = public as $$
  select translate(to_char(p_cts / 100.0, 'FM999,999,999,990.00'), ',.', '.,')
         || case p_moneda when 'BOB' then ' Bs' else ' ' || p_moneda end
$$;
revoke all on function public.acopio_texto_cts(bigint, text) from public, anon, authenticated;

-- «CP-00012» (5 cifras como mínimo; un número más largo sale entero, sin cortarse como con lpad).
create or replace function public.acopio_texto_comprobante(p_numero integer)
returns text language sql immutable
set search_path = public as $$
  select 'CP-' || case when p_numero between 0 and 99999 then lpad(p_numero::text, 5, '0') else p_numero::text end
$$;
revoke all on function public.acopio_texto_comprobante(integer) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 1 · Configuración: plazo de pago, banda del tipo de cambio escrito, días atrás; contador de comprobantes
-- ---------------------------------------------------------------------------
alter table public.acopio_configuracion
  add column pago_plazo_dias smallint check (pago_plazo_dias is null or pago_plazo_dias between 0 and 365),
  add column tc_manual_tolerancia_pct numeric(4, 2) not null default 2 check (tc_manual_tolerancia_pct between 0 and 20),
  add column pago_fecha_atras_dias smallint not null default 7 check (pago_fecha_atras_dias between 0 and 366);
comment on column public.acopio_configuracion.pago_plazo_dias is
  'Días desde la aprobación de una liquidación hasta su vencimiento (vacío = sin plazo). Vale para las cuentas que se crean después del cambio.';
comment on column public.acopio_configuracion.tc_manual_tolerancia_pct is
  'Cuánto (en %, 2 por omisión) puede apartarse del tipo de cambio cargado vigente uno escrito a mano por tesorería en un pago. Fuera de la banda, o sin cargado vigente, lo registra alguien que además decide (gerencia o el administrador) y queda marcado.';
comment on column public.acopio_configuracion.pago_fecha_atras_dias is
  'Días hacia atrás (7 por omisión) que tesorería puede poner como fecha de un pago o anticipo. Más atrás, alguien que además decide (gerencia o el administrador), y queda marcado.';

-- Contador de comprobantes de pago (una fila): se bloquea solo al numerar un pago, no la configuración del acopio.
create table public.acopio_pagos_numeracion (
  id        boolean primary key default true check (id),
  siguiente integer not null default 1 check (siguiente between 1 and 99999999)
);
comment on table public.acopio_pagos_numeracion is 'Siguiente número de comprobante de pago o anticipo a productores (CP-00001…). Una fila; sin huecos (se numera dentro de la misma transacción que el pago).';
insert into public.acopio_pagos_numeracion (id, siguiente) values (true, 1);
alter table public.acopio_pagos_numeracion enable row level security;
revoke all on public.acopio_pagos_numeracion from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2 · Tablas
-- ---------------------------------------------------------------------------
create table public.cuentas_pagar_acopio (
  id             uuid primary key default gen_random_uuid(),
  liquidacion_id uuid not null unique references public.liquidaciones_acopio (id) on delete restrict,
  proveedor_id   uuid not null references public.proveedores (id) on delete restrict,
  numero         integer not null,
  fecha          date not null,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  monto_cts      bigint not null check (monto_cts > 0 and monto_cts <= 100000000000),
  aprobada_en    timestamptz not null,
  vence_el       date,
  estado         text not null default 'vigente' check (estado in ('vigente', 'anulada')),
  creada_en      timestamptz not null default now(),
  anulada_en     timestamptz,
  constraint cuentas_pagar_acopio_anulada check ((estado = 'anulada') = (anulada_en is not null))
);
comment on table public.cuentas_pagar_acopio is
  'Cuenta por pagar a un productor: una por liquidación aprobada (total mayor que cero), en su moneda y por su total en centavos. Se crea sola al aprobar; queda anulada si la liquidación se anula (sin pagos aplicados). Saldo = monto − lo aplicado (aplicaciones sin anular).';
create index cuentas_pagar_acopio_proveedor_idx on public.cuentas_pagar_acopio (proveedor_id, fecha, numero);

create table public.pagos_acopio (
  id                 uuid primary key default gen_random_uuid(),
  numero             integer not null unique check (numero between 1 and 99999999),
  tipo               text not null check (tipo in ('pago', 'anticipo')),
  proveedor_id       uuid not null references public.proveedores (id) on delete restrict,
  fecha              date not null,
  moneda             text not null check (moneda in ('USD', 'BOB')),
  monto_cts          bigint not null check (monto_cts > 0 and monto_cts <= 100000000000),
  medio              text not null check (medio in ('efectivo', 'transferencia', 'cheque', 'deposito')),
  referencia         text check (referencia is null or length(referencia) between 2 and 60),
  tipo_cambio        numeric(8, 4) check (tipo_cambio is null or tipo_cambio between 1 and 50),
  tipo_cambio_fuente text check (tipo_cambio_fuente in ('tipos_cambio', 'manual')),
  tipo_cambio_fecha  date,
  tipo_cambio_motivo text check (tipo_cambio_motivo is null or length(tipo_cambio_motivo) between 5 and 300),
  -- Con uno escrito a mano: el oficial (el cargado a la fecha del pago o el último anterior) y su fecha, para mostrarlo
  -- al lado; tc_fuera_banda = se apartó más de la banda o no había cargado vigente (lo registró quien decide).
  tipo_cambio_oficial numeric(8, 4),
  tipo_cambio_oficial_fecha date,
  tc_fuera_banda     boolean not null default false,
  -- Tipo de cambio puesto después de registrar (un anticipo registrado sin él), por gerencia o el administrador.
  tipo_cambio_puesto_por uuid references public.usuarios (id) on delete set null,
  tipo_cambio_puesto_en timestamptz,
  -- Fecha más atrás de lo que registra tesorería (pago_fecha_atras_dias): la puso quien decide.
  fecha_atrasada     boolean not null default false,
  observaciones      text check (observaciones is null or length(observaciones) <= 300),
  registrado_por     uuid references public.usuarios (id) on delete set null,
  registrado_en      timestamptz not null default now(),
  anulado_por        uuid references public.usuarios (id) on delete set null,
  anulado_en         timestamptz,
  anulado_motivo     text check (anulado_motivo is null or length(anulado_motivo) between 5 and 300),
  anulado_sin_separacion boolean not null default false,
  constraint pagos_acopio_referencia check (medio = 'efectivo' or coalesce(length(public.documento_normal(referencia)), 0) >= 2),
  constraint pagos_acopio_tipo_cambio check ((tipo_cambio is null) = (tipo_cambio_fuente is null)
                                             and (tipo_cambio_fuente = 'manual') = (tipo_cambio_motivo is not null)
                                             and (tipo_cambio_fuente is distinct from 'tipos_cambio' or tipo_cambio_fecha is not null)
                                             and (tipo_cambio_oficial is null) = (tipo_cambio_oficial_fecha is null)
                                             and (not tc_fuera_banda or tipo_cambio_fuente = 'manual')
                                             and (tipo_cambio_puesto_en is null or tipo_cambio_fuente = 'manual')),
  constraint pagos_acopio_anulado check ((anulado_en is null) = (anulado_motivo is null))
);
comment on table public.pagos_acopio is
  'Pagos y anticipos entregados a productores (registro; la app no mueve dinero). monto_cts en centavos de su moneda. Un pago se aplica al registrarlo a liquidaciones; un anticipo, después. Lo no aplicado queda a favor de la empresa. Anulado con motivo, nunca se borra. Se registra con registrar_pago_acopio().';
create index pagos_acopio_proveedor_idx on public.pagos_acopio (proveedor_id, fecha, numero);
-- El mismo número de operación o de cheque de un medio no se registra dos veces (sin contar los anulados).
create unique index pagos_acopio_referencia_idx on public.pagos_acopio (medio, public.documento_normal(referencia))
  where anulado_en is null and medio <> 'efectivo';

create table public.aplicaciones_pago_acopio (
  id               bigint generated always as identity primary key,
  pago_id          uuid not null references public.pagos_acopio (id) on delete restrict,
  cuenta_id        uuid not null references public.cuentas_pagar_acopio (id) on delete restrict,
  -- Lo que se usa del pago, en la moneda del pago, y lo que se abona a la cuenta, en la moneda de la cuenta.
  monto_pago_cts   bigint not null check (monto_pago_cts > 0),
  monto_cts        bigint not null check (monto_cts > 0),
  tipo_cambio      numeric(8, 4),
  al_registrar     boolean not null default false,
  aplicado_por     uuid references public.usuarios (id) on delete set null,
  aplicado_en      timestamptz not null default now(),
  anulada_por      uuid references public.usuarios (id) on delete set null,
  anulada_en       timestamptz,
  anulada_motivo   text check (anulada_motivo is null or length(anulada_motivo) between 5 and 300),
  anulada_sin_separacion boolean not null default false,
  constraint aplicaciones_pago_acopio_anulada check ((anulada_en is null) = (anulada_motivo is null))
);
comment on table public.aplicaciones_pago_acopio is
  'Qué parte de un pago o anticipo (monto_pago_cts, en la moneda del pago) paga qué cuenta (monto_cts, en la moneda de la cuenta; convertido con el tipo de cambio del pago si las monedas difieren). al_registrar = se aplicó al registrar el pago. Anulada con motivo: el monto vuelve al pago y a la cuenta.';
create index aplicaciones_pago_acopio_pago_idx on public.aplicaciones_pago_acopio (pago_id) where anulada_en is null;
create index aplicaciones_pago_acopio_cuenta_idx on public.aplicaciones_pago_acopio (cuenta_id) where anulada_en is null;

create table public.acopio_pagos_eventos (
  id           bigint generated always as identity primary key,
  evento       text not null check (evento in ('cuenta_creada', 'cuenta_anulada', 'pago', 'anticipo', 'aplicacion', 'pago_anulado',
                                               'aplicacion_anulada', 'plazo', 'reglas', 'tipo_cambio')),
  proveedor_id uuid references public.proveedores (id) on delete restrict,
  cuenta_id    uuid references public.cuentas_pagar_acopio (id) on delete restrict,
  pago_id      uuid references public.pagos_acopio (id) on delete restrict,
  aplicacion_id bigint references public.aplicaciones_pago_acopio (id) on delete restrict,
  motivo       text,
  detalle      jsonb not null default '{}' check (jsonb_typeof(detalle) = 'object'),
  usuario      uuid references public.usuarios (id) on delete set null,
  en           timestamptz not null default now()
);
comment on table public.acopio_pagos_eventos is
  'Historia de las cuentas por pagar a productores: cuentas creadas y anuladas, pagos, anticipos, aplicaciones (detalle.tope_saldo = el abono se topó en el saldo por menos de un centavo de la moneda del pago), anulaciones (detalle.sin_separacion = la anuló el administrador que la registró), tipos de cambio puestos después y cambios del plazo y de las reglas de los pagos, con usuario y hora.';
create index acopio_pagos_eventos_proveedor_idx on public.acopio_pagos_eventos (proveedor_id, en);

alter table public.cuentas_pagar_acopio enable row level security;
alter table public.pagos_acopio enable row level security;
alter table public.aplicaciones_pago_acopio enable row level security;
alter table public.acopio_pagos_eventos enable row level security;
create policy cuentas_pagar_acopio_leer on public.cuentas_pagar_acopio for select to authenticated using (public.acopio_ve_pagos());
create policy pagos_acopio_leer on public.pagos_acopio for select to authenticated using (public.acopio_ve_pagos());
create policy aplicaciones_pago_acopio_leer on public.aplicaciones_pago_acopio for select to authenticated using (public.acopio_ve_pagos());
create policy acopio_pagos_eventos_leer on public.acopio_pagos_eventos for select to authenticated using (public.acopio_ve_pagos());
revoke all on public.cuentas_pagar_acopio, public.pagos_acopio, public.aplicaciones_pago_acopio, public.acopio_pagos_eventos from anon, authenticated;
grant select on public.cuentas_pagar_acopio, public.pagos_acopio, public.aplicaciones_pago_acopio, public.acopio_pagos_eventos to authenticated;

-- ---------------------------------------------------------------------------
-- 3 · Saldos
-- ---------------------------------------------------------------------------
-- Saldo de una cuenta en centavos de su moneda (0 si está anulada).
create or replace function public.acopio_saldo_cuenta(p_cuenta uuid)
returns bigint language sql stable
set search_path = public as $$
  select case when c.estado = 'anulada' then 0
              else c.monto_cts - coalesce((select sum(a.monto_cts) from public.aplicaciones_pago_acopio a
                                            where a.cuenta_id = c.id and a.anulada_en is null), 0) end::bigint
    from public.cuentas_pagar_acopio c where c.id = p_cuenta
$$;
revoke all on function public.acopio_saldo_cuenta(uuid) from public, anon, authenticated;

-- Lo que queda por aplicar de un pago o anticipo, en centavos de su moneda (0 si está anulado).
create or replace function public.acopio_disponible_pago(p_pago uuid)
returns bigint language sql stable
set search_path = public as $$
  select case when p.anulado_en is not null then 0
              else p.monto_cts - coalesce((select sum(a.monto_pago_cts) from public.aplicaciones_pago_acopio a
                                            where a.pago_id = p.id and a.anulada_en is null), 0) end::bigint
    from public.pagos_acopio p where p.id = p_pago
$$;
revoke all on function public.acopio_disponible_pago(uuid) from public, anon, authenticated;

-- Avisos sin resolver de la liquidación de una cuenta (Parte C), en texto (null si no tiene).
create or replace function public.acopio_avisos_cuenta(p_liquidacion uuid)
returns text language sql stable
set search_path = public as $$
  select string_agg(a.texto, ' ' order by a.id) from public.liquidaciones_acopio_alertas a
   where a.liquidacion_id = p_liquidacion and a.resuelta_en is null
$$;
revoke all on function public.acopio_avisos_cuenta(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4 · La cuenta nace al aprobar la liquidación y se anula con ella
-- ---------------------------------------------------------------------------
create or replace function public.acopio_cuenta_de_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_plazo smallint;
  v_cuenta public.cuentas_pagar_acopio;
  v_aplicado bigint;
begin
  if new.estado = 'aprobada' and (tg_op = 'INSERT' or old.estado is distinct from 'aprobada') then
    if new.total > 0 then
      select pago_plazo_dias into v_plazo from public.acopio_configuracion where id;
      insert into public.cuentas_pagar_acopio (liquidacion_id, proveedor_id, numero, fecha, moneda, monto_cts, aprobada_en, vence_el)
      values (new.id, new.proveedor_id, new.numero, new.fecha, new.moneda, round(new.total * 100)::bigint, coalesce(new.aprobado_en, now()),
              ((coalesce(new.aprobado_en, now()) at time zone 'America/La_Paz')::date) + v_plazo)
      on conflict (liquidacion_id) do nothing
      returning * into v_cuenta;
      if v_cuenta.id is not null then
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, detalle, usuario)
        values ('cuenta_creada', new.proveedor_id, v_cuenta.id,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', new.moneda, 'vence_el', v_cuenta.vence_el),
                auth.uid());
      end if;
    end if;
  elsif tg_op = 'UPDATE' and old.estado = 'aprobada' and new.estado is distinct from 'aprobada' then
    select * into v_cuenta from public.cuentas_pagar_acopio where liquidacion_id = new.id for update;
    if v_cuenta.id is not null then
      select coalesce(sum(monto_cts), 0) into v_aplicado from public.aplicaciones_pago_acopio where cuenta_id = v_cuenta.id and anulada_en is null;
      if v_aplicado > 0 then
        raise exception 'La liquidación % tiene pagos o anticipos aplicados por %: no se anula. Primero gerencia anula esos pagos o aplicaciones (Acopio → Cuentas de productores).',
          new.numero, public.acopio_texto_cts(v_aplicado, v_cuenta.moneda) using errcode = '23503';
      end if;
      if v_cuenta.estado = 'vigente' then
        update public.cuentas_pagar_acopio set estado = 'anulada', anulada_en = now() where id = v_cuenta.id;
        insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, motivo, detalle, usuario)
        values ('cuenta_anulada', new.proveedor_id, v_cuenta.id, new.anulada_motivo,
                jsonb_build_object('liquidacion', new.numero, 'monto_cts', v_cuenta.monto_cts, 'moneda', v_cuenta.moneda), auth.uid());
      end if;
    end if;
  end if;
  return null;
end $$;
revoke all on function public.acopio_cuenta_de_liquidacion() from public, anon, authenticated;
create trigger acopio_cuenta_de_liquidacion after insert or update of estado on public.liquidaciones_acopio
  for each row execute function public.acopio_cuenta_de_liquidacion();

-- Liquidaciones ya aprobadas al aplicar esta migración (sin plazo: el plazo se configura después).
insert into public.cuentas_pagar_acopio (liquidacion_id, proveedor_id, numero, fecha, moneda, monto_cts, aprobada_en)
select l.id, l.proveedor_id, l.numero, l.fecha, l.moneda, round(l.total * 100)::bigint, coalesce(l.aprobado_en, now())
  from public.liquidaciones_acopio l
 where l.estado = 'aprobada' and l.total > 0;
insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, detalle)
select 'cuenta_creada', c.proveedor_id, c.id, jsonb_build_object('liquidacion', c.numero, 'monto_cts', c.monto_cts, 'moneda', c.moneda, 'al_migrar', true)
  from public.cuentas_pagar_acopio c;

-- ---------------------------------------------------------------------------
-- 5 · Anular una liquidación: no con pagos o anticipos aplicados (el pendiente de la Parte C)
-- ---------------------------------------------------------------------------
-- Copia de 20271008000100 con la negativa. Anular con motivo. En borrador o en revisión: quien prepara o quien
-- aprueba; aprobada: gerencia o el administrador, y solo si su cuenta no tiene pagos ni anticipos aplicados (su
-- cuenta queda anulada). Sus microlotes quedan libres para otra liquidación y sus avisos, resueltos.
create or replace function public.anular_liquidacion_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  l public.liquidaciones_acopio;
  v_motivo text;
  v_cuenta public.cuentas_pagar_acopio;
  v_aplicado bigint;
  v_pagos text;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_prepara_liquidacion() or public.acopio_decide(),
    'Las liquidaciones las anulan producción, gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into l from public.liquidaciones_acopio where id = p_id for no key update;
  if l.id is null then raise exception 'La liquidación no existe.'; end if;
  if l.estado = 'anulada' then raise exception 'La liquidación ya está anulada.'; end if;
  if l.estado = 'aprobada' then
    perform public.exigir_permiso(public.acopio_decide(), 'Una liquidación aprobada la anulan gerencia o el administrador.');
    -- Parte D: con pagos o anticipos aplicados no se anula (primero se anulan esos pagos o aplicaciones).
    select * into v_cuenta from public.cuentas_pagar_acopio where liquidacion_id = l.id for update;
    if v_cuenta.id is not null then
      select coalesce(sum(a.monto_cts), 0), string_agg(distinct public.acopio_texto_comprobante(p.numero), ', ')
        into v_aplicado, v_pagos
        from public.aplicaciones_pago_acopio a join public.pagos_acopio p on p.id = a.pago_id
       where a.cuenta_id = v_cuenta.id and a.anulada_en is null;
      if v_aplicado > 0 then
        raise exception 'La liquidación % tiene pagos o anticipos aplicados por % (%): no se anula. Primero gerencia anula esos pagos o sus aplicaciones en Acopio → Cuentas de productores.',
          l.numero, public.acopio_texto_cts(v_aplicado, v_cuenta.moneda), v_pagos;
      end if;
    end if;
  end if;
  update public.liquidaciones_acopio
     set estado = 'anulada', estado_al_anular = l.estado, anulada_por = auth.uid(), anulada_en = now(), anulada_motivo = v_motivo
   where id = l.id;
  update public.lineas_liquidacion_acopio set activa = false where liquidacion_id = l.id;
  perform public.acopio_resolver_alertas(l.id, 'anulada', 'Liquidación anulada: ' || left(v_motivo, 270));
  insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
  values (l.id, 'anulada', 'anulada', v_motivo, jsonb_build_object('estado_antes', l.estado, 'total', l.total), auth.uid());
end $$;
revoke all on function public.anular_liquidacion_acopio(uuid, text) from public, anon;
grant execute on function public.anular_liquidacion_acopio(uuid, text) to authenticated;

-- Copia de acopio_alerta_liquidacion de 20271008000100 que bloquea la liquidación (for no key update, en orden) antes de
-- dejar el aviso: un pago que la está aplicando (for share de la liquidación en acopio_aplicar) termina antes o ve el
-- aviso y se niega; así no se paga una liquidación cuyo microlote acaba de cambiar. La reversión vuelve a la de la Parte C.
create or replace function public.acopio_alerta_liquidacion()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  r record;
  v_texto text;
  v_cuando text;
begin
  for r in select l.id, l.estado, li.estado_microlote, m.codigo
             from public.lineas_liquidacion_acopio li
             join public.liquidaciones_acopio l on l.id = li.liquidacion_id and l.estado in ('en_revision', 'aprobada')
             join public.microlotes_acopio m on m.id = li.microlote_id
            where li.microlote_id = new.microlote_id and li.activa
            order by l.id
              for no key update of l loop
    if new.evento = 'laboratorio' or new.estado is distinct from r.estado_microlote then
      v_cuando := case r.estado when 'aprobada' then 'después de aprobar' else 'después de enviar a revisión' end;
      if new.estado is distinct from r.estado_microlote then
        v_texto := format('Microlote %s cambió a %s %s.', r.codigo, replace(new.estado, '_', ' '), v_cuando);
      else
        v_texto := format('Microlote %s recibió un resultado de laboratorio (%s ppb, %s) %s; sigue %s.', r.codigo,
          coalesce(public.acopio_texto_numero((new.detalle ->> 'ppb')::numeric), '—'),
          case new.detalle ->> 'dictamen' when 'fuera_limite' then 'fuera de límite' else 'dentro del límite' end, v_cuando,
          replace(new.estado, '_', ' '));
      end if;
      insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo,
                                                       estado_liquidacion, texto, detalle)
      values (r.id, new.microlote_id, new.evento, r.estado_microlote, new.estado, r.estado, v_texto,
              jsonb_build_object('evento_microlote_id', new.id, 'motivo', new.motivo));
      insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado, motivo, detalle, usuario)
      values (r.id, 'alerta', r.estado, v_texto, jsonb_build_object('microlote_id', new.microlote_id, 'evento_microlote', new.evento), new.usuario);
    end if;
  end loop;
  return null;
end $$;
revoke all on function public.acopio_alerta_liquidacion() from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6 · Registrar pagos y anticipos, y aplicarlos
-- ---------------------------------------------------------------------------
-- Monto escrito («1234.5», con punto) → centavos; mayor que cero y con hasta 2 decimales.
create or replace function public.acopio_monto_cts(p_texto text, p_mensaje text)
returns bigint language plpgsql immutable
set search_path = public as $$
declare
  v numeric := public.acopio_numero(p_texto, p_mensaje);
begin
  if v is null then return null; end if;
  if v <= 0 or v > 1000000000 or v <> round(v, 2) then raise exception '%', p_mensaje; end if;
  return round(v * 100)::bigint;
end $$;
revoke all on function public.acopio_monto_cts(text, text) from public, anon, authenticated;

-- Tipo de cambio de un pago a su fecha (p_fecha). El oficial es el cargado a esa fecha o el último anterior; vale si no
-- tiene más de tipo_cambio_max_dias días (Parte C) antes del pago. Fuente «tipos_cambio» (o sin fuente ni número
-- escrito): el oficial vigente; si no hay uno vigente, el pago queda sin tipo de cambio, salvo que lo necesite
-- (p_necesita: va a liquidaciones en la otra moneda), y entonces se niega: hay que escribirlo a mano. Fuente «manual» (o
-- un número escrito): ese número, con motivo; dentro de ±tc_manual_tolerancia_pct % del oficial vigente lo escribe
-- tesorería; fuera de la banda o sin oficial vigente, solo quien decide (acopio_decide(): gerencia o el administrador),
-- y queda fuera_banda. Con uno manual devuelve también el oficial (aunque sea viejo) y su fecha, para mostrarlo al lado.
create or replace function public.acopio_tc_pago(p_fecha date, p_fuente text, p_escrito numeric, p_motivo text, p_necesita boolean,
                                                 out tipo_cambio numeric, out fuente text, out tc_fecha date, out tc_motivo text,
                                                 out oficial numeric, out oficial_fecha date, out fuera_banda boolean)
language plpgsql stable
set search_path = public as $$
declare
  v_max smallint;
  v_tol numeric;
  v_vigente boolean;
begin
  select c.tipo_cambio_max_dias, c.tc_manual_tolerancia_pct into v_max, v_tol from public.acopio_configuracion c where c.id;
  select t.bs_por_usd, t.fecha into oficial, oficial_fecha from public.tipos_cambio t where t.fecha <= p_fecha order by t.fecha desc limit 1;
  v_vigente := oficial is not null and p_fecha - oficial_fecha <= v_max;
  fuera_banda := false;
  if p_fuente is not null and p_fuente not in ('tipos_cambio', 'manual') then
    raise exception 'Elija de dónde sale el tipo de cambio: el cargado a la fecha del pago o uno escrito.';
  end if;
  fuente := coalesce(p_fuente, case when p_escrito is null then 'tipos_cambio' else 'manual' end);
  if fuente = 'manual' then
    if p_escrito is null then raise exception 'Escriba el tipo de cambio del pago (bolivianos por dólar).'; end if;
    tipo_cambio := round(p_escrito, 4);
    if tipo_cambio < 1 or tipo_cambio > 50 then raise exception 'El tipo de cambio va de 1 a 50 bolivianos por dólar.'; end if;
    tc_motivo := public.acopio_motivo(p_motivo, 'Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras).');
    if tc_motivo is null then raise exception 'Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras).'; end if;
    if not v_vigente or abs(tipo_cambio - oficial) * 100 > v_tol * oficial then
      if not public.acopio_decide() then
        if v_vigente then
          raise exception 'El tipo de cambio escrito (%) se aparta más de % %% del cargado (% del %): tesorería escribe uno dentro de esa banda; fuera de ella lo registra el administrador (o alguien de tesorería que también sea de gerencia).',
            public.acopio_texto_numero(tipo_cambio), public.acopio_texto_numero(v_tol), public.acopio_texto_numero(oficial), to_char(oficial_fecha, 'DD/MM/YYYY')
            using errcode = '42501';
        end if;
        raise exception 'No hay tipo de cambio cargado de los % días anteriores al pago para compararlo: uno escrito a mano lo registra entonces el administrador (o alguien de tesorería que también sea de gerencia). Pida que carguen el tipo de cambio del día.',
          v_max using errcode = '42501';
      end if;
      fuera_banda := true;
    end if;
  elsif v_vigente then
    tipo_cambio := oficial;
    tc_fecha := oficial_fecha;
    oficial := null;
    oficial_fecha := null;
  elsif p_necesita then
    if oficial is null then
      raise exception 'No hay tipo de cambio cargado a la fecha del pago y el pago va a liquidaciones en la otra moneda: escriba el tipo de cambio a mano, con su motivo.';
    end if;
    raise exception 'El tipo de cambio cargado es del % (% días antes del pago; más de %): no se usa. Escriba el tipo de cambio a mano, con su motivo.',
      to_char(oficial_fecha, 'DD/MM/YYYY'), p_fecha - oficial_fecha, v_max;
  else
    -- Sin oficial vigente y sin necesidad: el pago queda sin tipo de cambio (gerencia se lo pone después si hace falta).
    fuente := null;
    oficial := null;
    oficial_fecha := null;
  end if;
end $$;
revoke all on function public.acopio_tc_pago(date, text, numeric, text, boolean) from public, anon, authenticated;

-- Aplica parte de un pago (ya bloqueado) a cuentas del mismo productor. p_aplicaciones: [{cuenta_id, monto}] con el
-- monto en la moneda del pago. Cada cuenta: vigente, de una liquidación aprobada sin avisos sin resolver, y lo que se le
-- abona (convertido si hace falta) no pasa su saldo; si lo pasa por menos de un centavo de la moneda del pago (pagar en
-- USD una cuenta en Bs), el abono se topa en el saldo para que la cuenta se cierre (la historia guarda lo calculado). La
-- suma no pasa lo disponible del pago. Al registrar un pago, su fecha no es anterior a la aprobación de las
-- liquidaciones que paga. Se revisan todas primero y las cuentas se bloquean en orden de id (como al anular un pago),
-- para que dos pagos a las mismas liquidaciones no se traben. Devuelve cuántas aplicó.
create or replace function public.acopio_aplicar(p public.pagos_acopio, p_aplicaciones jsonb, p_al_registrar boolean)
returns integer language plpgsql
set search_path = public as $$
declare
  x jsonb;
  r record;
  v_cuenta_id uuid;
  v_monto bigint;
  v_ids uuid[] := '{}';
  v_montos bigint[] := '{}';
  v_calculado bigint;
  v_credito bigint;
  v_saldo bigint;
  v_disponible bigint := public.acopio_disponible_pago(p.id);
  v_avisos text;
  v_estado text;
  v_aprobada date;
  c public.cuentas_pagar_acopio;
  v_ap public.aplicaciones_pago_acopio;
  n integer := 0;
begin
  if p_aplicaciones is null or jsonb_typeof(p_aplicaciones) <> 'array' then raise exception 'Faltan las liquidaciones a las que se aplica.'; end if;
  if jsonb_array_length(p_aplicaciones) > 200 then raise exception 'Se aplica a hasta 200 liquidaciones a la vez.'; end if;
  for x in select e from jsonb_array_elements(p_aplicaciones) e loop
    if jsonb_typeof(x) <> 'object' then raise exception 'Una de las aplicaciones no es válida.'; end if;
    v_cuenta_id := public.acopio_uuid(x ->> 'cuenta_id', 'Una de las liquidaciones no es válida.');
    v_monto := public.acopio_monto_cts(x ->> 'monto', 'El monto aplicado a cada liquidación debe ser un número mayor que cero, con hasta 2 decimales.');
    if v_cuenta_id is null or v_monto is null then continue; end if;
    if v_cuenta_id = any (v_ids) then raise exception 'Una liquidación va una sola vez en la misma aplicación.'; end if;
    v_ids := v_ids || v_cuenta_id;
    v_montos := v_montos || v_monto;
  end loop;
  for r in select u.cuenta_id, u.monto from unnest(v_ids, v_montos) as u (cuenta_id, monto) order by u.cuenta_id loop
    -- La liquidación primero (se cruza con su anulación y con un aviso nuevo, que la bloquean igual) y después la cuenta.
    select l.estado, (l.aprobado_en at time zone 'America/La_Paz')::date into v_estado, v_aprobada
      from public.cuentas_pagar_acopio k join public.liquidaciones_acopio l on l.id = k.liquidacion_id
     where k.id = r.cuenta_id for share of l;
    select * into c from public.cuentas_pagar_acopio where id = r.cuenta_id for update;
    if c.id is null then raise exception 'La liquidación elegida no tiene cuenta por pagar.'; end if;
    if c.proveedor_id <> p.proveedor_id then raise exception 'La liquidación % es de otro productor.', c.numero; end if;
    if c.estado <> 'vigente' or v_estado <> 'aprobada' then raise exception 'La liquidación % está anulada: no se paga.', c.numero; end if;
    v_avisos := public.acopio_avisos_cuenta(c.liquidacion_id);
    if v_avisos is not null then
      raise exception 'La liquidación % tiene avisos sin resolver (%): no se paga hasta que gerencia los resuelva o la anule y rehaga.', c.numero, v_avisos;
    end if;
    v_aprobada := greatest(c.fecha, coalesce(v_aprobada, (c.aprobada_en at time zone 'America/La_Paz')::date));
    if p_al_registrar and p.fecha < v_aprobada then
      raise exception 'El pago es del % y la liquidación % se aprobó el %: un pago no tiene fecha anterior a la liquidación que paga (lo entregado antes se registra como anticipo y se aplica después).',
        to_char(p.fecha, 'DD/MM/YYYY'), c.numero, to_char(v_aprobada, 'DD/MM/YYYY');
    end if;
    if c.moneda <> p.moneda and p.tipo_cambio is null then
      raise exception 'La liquidación % es en % y el pago en %: el pago necesita su tipo de cambio (a un anticipo sin él se lo ponen gerencia o el administrador).',
        c.numero, c.moneda, p.moneda;
    end if;
    v_calculado := public.acopio_convertir_cts(r.monto, p.moneda, c.moneda, p.tipo_cambio);
    if v_calculado <= 0 then raise exception 'El monto aplicado a la liquidación % no llega a un centavo en %.', c.numero, c.moneda; end if;
    v_saldo := public.acopio_saldo_cuenta(c.id);
    v_credito := v_calculado;
    -- Lo que pasa del saldo, en centavos de Bs, contra un centavo de la moneda del pago en centavos de Bs.
    if v_calculado > v_saldo and v_saldo > 0 and c.moneda <> p.moneda
       and (v_calculado - v_saldo) * (case c.moneda when 'USD' then p.tipo_cambio else 1 end) < (case p.moneda when 'USD' then p.tipo_cambio else 1 end) then
      v_credito := v_saldo;
    end if;
    if v_credito > v_saldo then
      raise exception 'A la liquidación % se le abonaría % y su saldo es %: aplique menos.', c.numero,
        public.acopio_texto_cts(v_credito, c.moneda), public.acopio_texto_cts(v_saldo, c.moneda);
    end if;
    if r.monto > v_disponible then
      raise exception 'Lo aplicado pasa lo disponible del comprobante % (%).', public.acopio_texto_comprobante(p.numero), public.acopio_texto_cts(v_disponible, p.moneda);
    end if;
    v_disponible := v_disponible - r.monto;
    insert into public.aplicaciones_pago_acopio (pago_id, cuenta_id, monto_pago_cts, monto_cts, tipo_cambio, al_registrar, aplicado_por)
    values (p.id, c.id, r.monto, v_credito, case when c.moneda <> p.moneda then p.tipo_cambio end, p_al_registrar, auth.uid())
    returning * into v_ap;
    insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, pago_id, aplicacion_id, detalle, usuario)
    values ('aplicacion', p.proveedor_id, c.id, p.id, v_ap.id,
            jsonb_build_object('liquidacion', c.numero, 'comprobante', p.numero, 'monto_pago_cts', r.monto, 'moneda_pago', p.moneda,
                               'monto_cts', v_credito, 'moneda', c.moneda, 'tipo_cambio', v_ap.tipo_cambio, 'saldo_despues_cts', v_saldo - v_credito)
            || case when v_credito <> v_calculado
                    then jsonb_build_object('tope_saldo', true, 'credito_calculado_cts', v_calculado, 'ajuste_cts', v_calculado - v_credito)
                    else '{}'::jsonb end,
            auth.uid());
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.acopio_aplicar(public.pagos_acopio, jsonb, boolean) from public, anon, authenticated;

-- Registrar un pago o anticipo. p_datos: {tipo (pago | anticipo), proveedor_id, fecha?, moneda, monto, medio, referencia?,
-- tipo_cambio_fuente? (tipos_cambio | manual), tipo_cambio?, tipo_cambio_motivo?, observaciones?, aplicaciones?:
-- [{cuenta_id, monto}] (en la moneda del pago)}. Un pago lleva al menos una aplicación; un anticipo, ninguna. Solo a
-- productores (el tipo de proveedor del acopio). Tipo de cambio: acopio_tc_pago. Fecha: tesorería hasta
-- pago_fecha_atras_dias días atrás; más atrás, quien además decide (queda fecha_atrasada). Devuelve {id, numero,
-- disponible_cts}.
create or replace function public.registrar_pago_acopio(p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  cfg public.acopio_configuracion;
  v_tipo text;
  v_prov uuid;
  v_nombre_tipo text;
  v_fecha date;
  v_atrasada boolean := false;
  v_moneda text;
  v_monto bigint;
  v_medio text;
  v_ref text;
  v_obs text;
  v_necesita boolean;
  tc record;
  v_num integer;
  v_apl jsonb := coalesce(p_datos -> 'aplicaciones', '[]'::jsonb);
  v_n integer;
  p public.pagos_acopio;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_registra_pagos(), 'Los pagos y anticipos a productores los registran tesorería o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del pago.'; end if;
  select * into cfg from public.acopio_configuracion where id;
  v_tipo := nullif(btrim(p_datos ->> 'tipo'), '');
  if v_tipo is null or v_tipo not in ('pago', 'anticipo') then raise exception 'Elija si es un pago de liquidaciones o un anticipo.'; end if;
  v_prov := public.acopio_uuid(p_datos ->> 'proveedor_id', 'El productor no es válido.');
  if v_prov is null or not exists (select 1 from public.proveedores where id = v_prov) then raise exception 'Elija el productor.'; end if;
  if cfg.tipo_proveedor_id is null
     or not exists (select 1 from public.proveedores_tipos where proveedor_id = v_prov and tipo_id = cfg.tipo_proveedor_id) then
    select nombre into v_nombre_tipo from public.tipos_proveedor where id = cfg.tipo_proveedor_id;
    raise exception 'Los pagos y anticipos del acopio son solo para productores (proveedores del tipo «%»): el elegido no lo es.',
      coalesce(v_nombre_tipo, 'sin elegir en Acopio → Configuración');
  end if;
  begin
    v_fecha := coalesce(nullif(btrim(p_datos ->> 'fecha'), '')::date, v_hoy);
  exception when others then
    raise exception 'La fecha del pago no es válida.';
  end;
  if v_fecha > v_hoy then raise exception 'La fecha del pago no puede ser posterior a hoy.'; end if;
  if v_fecha < v_hoy - 366 then raise exception 'La fecha del pago tiene más de un año: revísela.'; end if;
  if v_fecha < v_hoy - cfg.pago_fecha_atras_dias then
    if not public.acopio_decide() then
      raise exception 'La fecha del pago es de hace % días y tesorería registra hasta % días atrás: con esa fecha lo registra el administrador (o alguien de tesorería que también sea de gerencia).',
        v_hoy - v_fecha, cfg.pago_fecha_atras_dias using errcode = '42501';
    end if;
    v_atrasada := true;
  end if;
  v_moneda := nullif(btrim(p_datos ->> 'moneda'), '');
  if v_moneda is null or v_moneda not in ('USD', 'BOB') then raise exception 'Elija la moneda del pago (USD o BOB).'; end if;
  v_monto := public.acopio_monto_cts(p_datos ->> 'monto', 'El monto debe ser un número mayor que cero, con hasta 2 decimales.');
  if v_monto is null then raise exception 'Escriba el monto.'; end if;
  v_medio := nullif(btrim(p_datos ->> 'medio'), '');
  if v_medio is null or v_medio not in ('efectivo', 'transferencia', 'cheque', 'deposito') then
    raise exception 'Elija el medio de pago: efectivo, transferencia, cheque o depósito.';
  end if;
  v_ref := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'referencia', ''), '\s+', ' ', 'g')), '');
  if v_ref is null and v_medio <> 'efectivo' then
    raise exception 'Escriba la referencia: número de operación, de cheque o de depósito.';
  end if;
  if length(v_ref) not between 2 and 60 then raise exception 'La referencia va de 2 a 60 caracteres.'; end if;
  if v_medio <> 'efectivo' and coalesce(length(public.documento_normal(v_ref)), 0) < 2 then
    raise exception 'La referencia lleva al menos 2 letras o números: el número de operación, de cheque o de depósito.';
  end if;
  v_obs := nullif(btrim(regexp_replace(coalesce(p_datos ->> 'observaciones', ''), '\s+', ' ', 'g')), '');
  if length(v_obs) > 300 then raise exception 'Las observaciones van hasta 300 caracteres.'; end if;
  if jsonb_typeof(v_apl) <> 'array' then raise exception 'Las liquidaciones a pagar no son válidas.'; end if;
  if v_tipo = 'pago' and jsonb_array_length(v_apl) = 0 then
    raise exception 'Un pago se aplica al menos a una liquidación (si se entrega antes de liquidar, regístrelo como anticipo).';
  end if;
  if v_tipo = 'anticipo' and jsonb_array_length(v_apl) > 0 then
    raise exception 'Un anticipo se registra sin liquidaciones: se aplica después, cuando haya liquidaciones aprobadas.';
  end if;

  -- Tipo de cambio (acopio_tc_pago): ¿el pago va a alguna liquidación en la otra moneda?
  select exists (select 1 from jsonb_array_elements(v_apl) e join public.cuentas_pagar_acopio k
                   on jsonb_typeof(e) = 'object' and k.id = public.acopio_uuid(e ->> 'cuenta_id', 'Una de las liquidaciones no es válida.')
                  where k.moneda <> v_moneda) into v_necesita;
  select * into tc from public.acopio_tc_pago(v_fecha, nullif(btrim(p_datos ->> 'tipo_cambio_fuente'), ''),
    public.acopio_numero(p_datos ->> 'tipo_cambio', 'El tipo de cambio debe ser un número (bolivianos por dólar).'),
    p_datos ->> 'tipo_cambio_motivo', v_necesita);

  -- Número de comprobante (contador propio, sin huecos: se numera en la misma transacción que el pago).
  select siguiente into v_num from public.acopio_pagos_numeracion where id for update;
  while exists (select 1 from public.pagos_acopio where numero = v_num) loop v_num := v_num + 1; end loop;
  update public.acopio_pagos_numeracion set siguiente = v_num + 1 where id;
  begin
    insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, tipo_cambio, tipo_cambio_fuente,
                                      tipo_cambio_fecha, tipo_cambio_motivo, tipo_cambio_oficial, tipo_cambio_oficial_fecha, tc_fuera_banda,
                                      fecha_atrasada, observaciones, registrado_por)
    values (v_num, v_tipo, v_prov, v_fecha, v_moneda, v_monto, v_medio, v_ref, tc.tipo_cambio, tc.fuente, tc.tc_fecha, tc.tc_motivo,
            tc.oficial, tc.oficial_fecha, tc.fuera_banda, v_atrasada, v_obs, auth.uid())
    returning * into p;
  exception when unique_violation then
    raise exception 'Ya hay un pago sin anular con la referencia «%» por %: revise que no lo esté registrando dos veces.', v_ref, v_medio;
  end;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, pago_id, detalle, usuario)
  values (v_tipo, v_prov, p.id, jsonb_build_object('comprobante', p.numero, 'monto_cts', v_monto, 'moneda', v_moneda, 'medio', v_medio,
          'referencia', v_ref, 'fecha', v_fecha, 'tipo_cambio', tc.tipo_cambio, 'tipo_cambio_fuente', tc.fuente,
          'tipo_cambio_oficial', tc.oficial, 'tc_fuera_banda', tc.fuera_banda, 'fecha_atrasada', v_atrasada), auth.uid());
  if v_tipo = 'pago' then
    v_n := public.acopio_aplicar(p, v_apl, true);
    if v_n = 0 then raise exception 'Escriba cuánto del pago va a cada liquidación.'; end if;
  end if;
  return jsonb_build_object('id', p.id, 'numero', p.numero, 'disponible_cts', public.acopio_disponible_pago(p.id));
end $$;
revoke all on function public.registrar_pago_acopio(jsonb) from public, anon;
grant execute on function public.registrar_pago_acopio(jsonb) to authenticated;

-- Poner el tipo de cambio a un pago o anticipo registrado sin él (no había uno cargado vigente y no hacía falta), para
-- poder aplicarlo a liquidaciones en la otra moneda. Gerencia o el administrador, con motivo; queda escrito a mano, con
-- el oficial al lado y fuera de banda si se aparta (o no había oficial vigente a la fecha del pago).
-- p_datos: {tipo_cambio, motivo}. Devuelve {id, tipo_cambio, tc_fuera_banda}.
create or replace function public.fijar_tipo_cambio_pago_acopio(p_pago uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  p public.pagos_acopio;
  tc record;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'El tipo de cambio de un anticipo registrado sin él lo ponen gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan el tipo de cambio y el motivo.'; end if;
  select * into p from public.pagos_acopio where id = p_pago for update;
  if p.id is null then raise exception 'El pago no existe.'; end if;
  if p.anulado_en is not null then raise exception 'El comprobante % está anulado.', public.acopio_texto_comprobante(p.numero); end if;
  if p.tipo_cambio is not null then
    raise exception 'El comprobante % ya tiene tipo de cambio (%): no se cambia.', public.acopio_texto_comprobante(p.numero), public.acopio_texto_numero(p.tipo_cambio);
  end if;
  select * into tc from public.acopio_tc_pago(p.fecha, 'manual',
    public.acopio_numero(p_datos ->> 'tipo_cambio', 'El tipo de cambio debe ser un número (bolivianos por dólar).'), p_datos ->> 'motivo', true);
  update public.pagos_acopio
     set tipo_cambio = tc.tipo_cambio, tipo_cambio_fuente = 'manual', tipo_cambio_motivo = tc.tc_motivo, tipo_cambio_oficial = tc.oficial,
         tipo_cambio_oficial_fecha = tc.oficial_fecha, tc_fuera_banda = tc.fuera_banda, tipo_cambio_puesto_por = auth.uid(), tipo_cambio_puesto_en = now()
   where id = p.id;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, pago_id, motivo, detalle, usuario)
  values ('tipo_cambio', p.proveedor_id, p.id, tc.tc_motivo,
          jsonb_build_object('comprobante', p.numero, 'tipo_cambio', tc.tipo_cambio, 'tipo_cambio_oficial', tc.oficial,
                             'tipo_cambio_oficial_fecha', tc.oficial_fecha, 'tc_fuera_banda', tc.fuera_banda,
                             'sin_separacion', auth.uid() is not distinct from p.registrado_por), auth.uid());
  return jsonb_build_object('id', p.id, 'tipo_cambio', tc.tipo_cambio, 'tc_fuera_banda', tc.fuera_banda);
end $$;
revoke all on function public.fijar_tipo_cambio_pago_acopio(uuid, jsonb) from public, anon;
grant execute on function public.fijar_tipo_cambio_pago_acopio(uuid, jsonb) to authenticated;

-- Aplicar lo disponible de un pago o anticipo a liquidaciones del mismo productor (tesorería o el administrador).
create or replace function public.aplicar_pago_acopio(p_pago uuid, p_aplicaciones jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  p public.pagos_acopio;
  v_n integer;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_registra_pagos(), 'Los anticipos y pagos los aplican tesorería o el administrador.');
  select * into p from public.pagos_acopio where id = p_pago for update;
  if p.id is null then raise exception 'El pago no existe.'; end if;
  if p.anulado_en is not null then raise exception 'El comprobante % está anulado.', public.acopio_texto_comprobante(p.numero); end if;
  if public.acopio_disponible_pago(p.id) <= 0 then raise exception 'El comprobante % ya está aplicado completo.', public.acopio_texto_comprobante(p.numero); end if;
  v_n := public.acopio_aplicar(p, p_aplicaciones, false);
  if v_n = 0 then raise exception 'Escriba cuánto se aplica a cada liquidación.'; end if;
  return jsonb_build_object('id', p.id, 'aplicadas', v_n, 'disponible_cts', public.acopio_disponible_pago(p.id));
end $$;
revoke all on function public.aplicar_pago_acopio(uuid, jsonb) from public, anon;
grant execute on function public.aplicar_pago_acopio(uuid, jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 7 · Anulaciones (gerencia o el administrador, con motivo; nunca se borra)
-- ---------------------------------------------------------------------------
-- Anular un pago o anticipo: sus aplicaciones quedan anuladas (los saldos vuelven). Quien lo registró no lo anula
-- (el administrador sí, y queda marcado sin separación de funciones).
create or replace function public.anular_pago_acopio(p_id uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.pagos_acopio;
  v_motivo text;
  v_sin_sep boolean;
  v_apl jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Los pagos y anticipos los anulan gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  select * into p from public.pagos_acopio where id = p_id for update;
  if p.id is null then raise exception 'El pago no existe.'; end if;
  if p.anulado_en is not null then raise exception 'El comprobante % ya está anulado.', public.acopio_texto_comprobante(p.numero); end if;
  v_sin_sep := auth.uid() is not distinct from p.registrado_por;
  if v_sin_sep and not public.acopio_es_admin() then
    raise exception 'Quien registró el pago no lo anula: lo anula otra persona de gerencia o el administrador.' using errcode = '42501';
  end if;
  -- Las cuentas que tocan sus aplicaciones, bloqueadas (en orden) antes de devolverles el saldo.
  perform 1 from public.cuentas_pagar_acopio c
   where c.id in (select a.cuenta_id from public.aplicaciones_pago_acopio a where a.pago_id = p.id and a.anulada_en is null)
   order by c.id for update;
  with anuladas as (
    update public.aplicaciones_pago_acopio
       set anulada_en = now(), anulada_por = auth.uid(), anulada_motivo = left('Pago anulado: ' || v_motivo, 300), anulada_sin_separacion = v_sin_sep
     where pago_id = p.id and anulada_en is null
    returning id, cuenta_id, monto_cts, monto_pago_cts)
  select coalesce(jsonb_agg(jsonb_build_object('aplicacion_id', id, 'cuenta_id', cuenta_id, 'monto_cts', monto_cts, 'monto_pago_cts', monto_pago_cts)), '[]')
    into v_apl from anuladas;
  update public.pagos_acopio
     set anulado_en = now(), anulado_por = auth.uid(), anulado_motivo = v_motivo, anulado_sin_separacion = v_sin_sep
   where id = p.id;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, pago_id, motivo, detalle, usuario)
  values ('pago_anulado', p.proveedor_id, p.id, v_motivo,
          jsonb_build_object('comprobante', p.numero, 'tipo', p.tipo, 'monto_cts', p.monto_cts, 'moneda', p.moneda, 'sin_separacion', v_sin_sep,
                             'aplicaciones', v_apl), auth.uid());
end $$;
revoke all on function public.anular_pago_acopio(uuid, text) from public, anon;
grant execute on function public.anular_pago_acopio(uuid, text) to authenticated;

-- Anular una aplicación (el monto vuelve a quedar disponible en el pago y la cuenta recupera su saldo). Quien la hizo no
-- la anula (el administrador sí, marcado).
create or replace function public.anular_aplicacion_acopio(p_id bigint, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  a public.aplicaciones_pago_acopio;
  p public.pagos_acopio;
  c public.cuentas_pagar_acopio;
  v_pago uuid;
  v_motivo text;
  v_sin_sep boolean;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Las aplicaciones las anulan gerencia o el administrador.');
  v_motivo := public.acopio_motivo(p_motivo, 'Escriba el motivo de la anulación (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo de la anulación (al menos 5 letras).'; end if;
  -- El pago primero (como al aplicar y al anular un pago) y después la aplicación y su cuenta.
  select x.pago_id into v_pago from public.aplicaciones_pago_acopio x where x.id = p_id;
  if v_pago is null then raise exception 'La aplicación no existe.'; end if;
  select * into p from public.pagos_acopio where id = v_pago for update;
  select * into a from public.aplicaciones_pago_acopio where id = p_id for update;
  select * into c from public.cuentas_pagar_acopio where id = a.cuenta_id for update;
  if a.anulada_en is not null then raise exception 'La aplicación ya está anulada.'; end if;
  v_sin_sep := auth.uid() is not distinct from a.aplicado_por;
  if v_sin_sep and not public.acopio_es_admin() then
    raise exception 'Quien aplicó el pago no anula la aplicación: la anula otra persona de gerencia o el administrador.' using errcode = '42501';
  end if;
  update public.aplicaciones_pago_acopio
     set anulada_en = now(), anulada_por = auth.uid(), anulada_motivo = v_motivo, anulada_sin_separacion = v_sin_sep
   where id = a.id;
  insert into public.acopio_pagos_eventos (evento, proveedor_id, cuenta_id, pago_id, aplicacion_id, motivo, detalle, usuario)
  values ('aplicacion_anulada', p.proveedor_id, c.id, p.id, a.id, v_motivo,
          jsonb_build_object('liquidacion', c.numero, 'comprobante', p.numero, 'monto_cts', a.monto_cts, 'moneda', c.moneda,
                             'monto_pago_cts', a.monto_pago_cts, 'moneda_pago', p.moneda, 'sin_separacion', v_sin_sep), auth.uid());
end $$;
revoke all on function public.anular_aplicacion_acopio(bigint, text) from public, anon;
grant execute on function public.anular_aplicacion_acopio(bigint, text) to authenticated;

-- Plazo de pago de las liquidaciones (gerencia o el administrador, con motivo). p_datos: {plazo_dias (vacío = sin
-- plazo), motivo}. Vale para las cuentas que se crean desde ahora.
create or replace function public.guardar_plazo_pago_acopio(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_dias numeric;
  v_antes smallint;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'El plazo de pago lo cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos del plazo.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  v_dias := public.acopio_numero(p_datos ->> 'plazo_dias', 'El plazo va en días enteros, de 0 a 365 (vacío = sin plazo).');
  if v_dias is not null and (v_dias <> trunc(v_dias) or v_dias < 0 or v_dias > 365) then
    raise exception 'El plazo va en días enteros, de 0 a 365 (vacío = sin plazo).';
  end if;
  select pago_plazo_dias into v_antes from public.acopio_configuracion where id for update;
  update public.acopio_configuracion set pago_plazo_dias = v_dias, actualizado_en = now(), actualizado_por = auth.uid() where id;
  insert into public.acopio_pagos_eventos (evento, motivo, detalle, usuario)
  values ('plazo', v_motivo, jsonb_build_object('antes', v_antes, 'despues', v_dias), auth.uid());
end $$;
revoke all on function public.guardar_plazo_pago_acopio(jsonb) from public, anon;
grant execute on function public.guardar_plazo_pago_acopio(jsonb) to authenticated;

-- Reglas de los pagos (gerencia o el administrador, con motivo; solo cambia lo que llega). p_datos:
-- {tc_manual_tolerancia_pct? (0 a 20), fecha_atras_dias? (0 a 366), motivo}.
create or replace function public.guardar_reglas_pagos_acopio(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text;
  v_tol numeric;
  v_dias numeric;
  c public.acopio_configuracion;
  v_antes jsonb;
  v_despues jsonb;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_decide(), 'Las reglas de los pagos las cambian gerencia o el administrador.');
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' then raise exception 'Faltan los datos de las reglas.'; end if;
  v_motivo := public.acopio_motivo(p_datos ->> 'motivo', 'Escriba el motivo del cambio (al menos 5 letras).');
  if v_motivo is null then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  select * into c from public.acopio_configuracion where id for update;
  v_antes := jsonb_build_object('tc_manual_tolerancia_pct', c.tc_manual_tolerancia_pct, 'fecha_atras_dias', c.pago_fecha_atras_dias);
  if p_datos ? 'tc_manual_tolerancia_pct' then
    v_tol := public.acopio_numero(p_datos ->> 'tc_manual_tolerancia_pct', 'La banda del tipo de cambio escrito va en %, de 0 a 20, con hasta 2 decimales.');
    if v_tol is null or v_tol < 0 or v_tol > 20 or v_tol <> round(v_tol, 2) then
      raise exception 'La banda del tipo de cambio escrito va en %%, de 0 a 20, con hasta 2 decimales.';
    end if;
    c.tc_manual_tolerancia_pct := v_tol;
  end if;
  if p_datos ? 'fecha_atras_dias' then
    v_dias := public.acopio_numero(p_datos ->> 'fecha_atras_dias', 'Los días hacia atrás van en días enteros, de 0 a 366.');
    if v_dias is null or v_dias <> trunc(v_dias) or v_dias < 0 or v_dias > 366 then
      raise exception 'Los días hacia atrás van en días enteros, de 0 a 366.';
    end if;
    c.pago_fecha_atras_dias := v_dias;
  end if;
  v_despues := jsonb_build_object('tc_manual_tolerancia_pct', c.tc_manual_tolerancia_pct, 'fecha_atras_dias', c.pago_fecha_atras_dias);
  if v_despues = v_antes then raise exception 'No hay cambios en las reglas de los pagos.'; end if;
  update public.acopio_configuracion
     set tc_manual_tolerancia_pct = c.tc_manual_tolerancia_pct, pago_fecha_atras_dias = c.pago_fecha_atras_dias,
         actualizado_en = now(), actualizado_por = auth.uid()
   where id;
  insert into public.acopio_pagos_eventos (evento, motivo, detalle, usuario)
  values ('reglas', v_motivo, jsonb_build_object('antes', v_antes, 'despues', v_despues), auth.uid());
end $$;
revoke all on function public.guardar_reglas_pagos_acopio(jsonb) from public, anon;
grant execute on function public.guardar_reglas_pagos_acopio(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 8 · Lecturas
-- ---------------------------------------------------------------------------
-- Saldo por productor y moneda: por_pagar = saldos de sus cuentas vigentes; a_favor = lo no aplicado de sus pagos y
-- anticipos sin anular; saldo = por_pagar − a_favor. con_avisos cuenta las cuentas vigentes con avisos sin resolver,
-- tengan saldo o no (pagadas_con_aviso: las ya pagadas, que gerencia igual revisa). Solo productores con algún
-- movimiento.
create or replace function public.saldos_productores_acopio()
returns table (proveedor_id uuid, moneda text, por_pagar_cts bigint, a_favor_cts bigint, saldo_cts bigint, cuentas_abiertas integer,
               vencidas integer, con_avisos integer, pagadas_con_aviso integer, ultimo_movimiento date)
language plpgsql stable security definer
set search_path = public as $$
declare
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_ve_pagos(), 'Las cuentas de productores las ven administrador, gerencia, producción y tesorería.');
  return query
  with cuentas as (
    select c.proveedor_id, c.moneda, c.fecha, c.vence_el, c.liquidacion_id, public.acopio_saldo_cuenta(c.id) as saldo
      from public.cuentas_pagar_acopio c where c.estado = 'vigente'
  ), pagos as (
    select p.proveedor_id, p.moneda, p.fecha, public.acopio_disponible_pago(p.id) as disponible
      from public.pagos_acopio p
  ), juntos as (
    select k.proveedor_id, k.moneda, k.saldo, 0::bigint as disponible, k.fecha,
           (k.saldo > 0)::int as abierta, (k.saldo > 0 and k.vence_el < v_hoy)::int as vencida,
           k.aviso::int as aviso, (k.aviso and k.saldo <= 0)::int as pagada_aviso
      from (select c.*, public.acopio_avisos_cuenta(c.liquidacion_id) is not null as aviso from cuentas c) k
    union all
    select g.proveedor_id, g.moneda, 0, g.disponible, g.fecha, 0, 0, 0, 0 from pagos g
  )
  select j.proveedor_id, j.moneda, sum(j.saldo)::bigint, sum(j.disponible)::bigint, (sum(j.saldo) - sum(j.disponible))::bigint,
         sum(j.abierta)::int, sum(j.vencida)::int, sum(j.aviso)::int, sum(j.pagada_aviso)::int, max(j.fecha)
    from juntos j
   group by j.proveedor_id, j.moneda
   order by j.proveedor_id, j.moneda;
end $$;
revoke all on function public.saldos_productores_acopio() from public, anon;
grant execute on function public.saldos_productores_acopio() to authenticated;

-- Cuentas de un productor con su saldo y los avisos de su liquidación (que tesorería no lee en las tablas de la Parte C).
create or replace function public.cuentas_pagar_productor_acopio(p_proveedor uuid)
returns table (id uuid, liquidacion_id uuid, numero integer, fecha date, moneda text, monto_cts bigint, saldo_cts bigint, vence_el date,
               estado text, aprobada_en timestamptz, anulada_en timestamptz, avisos text)
language plpgsql stable security definer
set search_path = public as $$
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_ve_pagos(), 'Las cuentas de productores las ven administrador, gerencia, producción y tesorería.');
  return query
  select c.id, c.liquidacion_id, c.numero, c.fecha, c.moneda, c.monto_cts, public.acopio_saldo_cuenta(c.id), c.vence_el, c.estado,
         c.aprobada_en, c.anulada_en, case when c.estado = 'vigente' then public.acopio_avisos_cuenta(c.liquidacion_id) end
    from public.cuentas_pagar_acopio c
   where c.proveedor_id = p_proveedor
   order by c.fecha, c.numero;
end $$;
revoke all on function public.cuentas_pagar_productor_acopio(uuid) from public, anon;
grant execute on function public.cuentas_pagar_productor_acopio(uuid) to authenticated;

-- Tipo de cambio cargado a una fecha (o el último anterior) y las reglas de los pagos, para el formulario del pago:
-- {valor, fecha (null si no hay), vigente (no tiene más de max_dias días), max_dias, tolerancia_pct, atras_dias}.
-- Tesorería no lee la configuración del acopio: las reglas salen de aquí.
create or replace function public.tipo_cambio_pago_acopio(p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_fecha date := coalesce(p_fecha, (now() at time zone 'America/La_Paz')::date);
  c public.acopio_configuracion;
  t record;
begin
  perform public.exigir_acopio();
  perform public.exigir_permiso(public.acopio_ve_pagos(), 'Las cuentas de productores las ven administrador, gerencia, producción y tesorería.');
  select * into c from public.acopio_configuracion where id;
  select x.bs_por_usd, x.fecha into t from public.tipos_cambio x where x.fecha <= v_fecha order by x.fecha desc limit 1;
  return jsonb_build_object('valor', t.bs_por_usd, 'fecha', t.fecha, 'vigente', t.fecha is not null and v_fecha - t.fecha <= c.tipo_cambio_max_dias,
                            'max_dias', c.tipo_cambio_max_dias, 'tolerancia_pct', c.tc_manual_tolerancia_pct, 'atras_dias', c.pago_fecha_atras_dias);
end $$;
revoke all on function public.tipo_cambio_pago_acopio(date) from public, anon;
grant execute on function public.tipo_cambio_pago_acopio(date) to authenticated;
