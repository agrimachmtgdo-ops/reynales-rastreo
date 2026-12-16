-- ERP · Fase 2 · Ventas y cobros (plan rehecho del 15-dic-2026).
-- Solo agrega: tablas, funciones, un interruptor y un disparador nuevos. No cambia ni borra datos existentes ni toca la fase 1.
-- Qué hace
--   · Ventas de exportación (proforma o contrato con Incoterm y forma de pago; las aprueba el Gerente General) y nacionales
--     (pedido o proforma con precio confirmado; factura por camión o por pedido; flete incluido, recoge en planta o aparte).
--   · Cuentas por cobrar por factura y por camión: factura por sacos × peso por saco; N° de factura comercial, DEX y
--     certificados guardados en cada factura. El sistema no calcula impuestos.
--   · Anticipos como saldo a favor del cliente, descontados de cada factura en proporción o completos en los primeros envíos.
--   · Cobros a distintas cuentas, con comisión bancaria aparte (la factura se cobra por su monto completo). Los confirma el
--     Gerente General; lo que registra él lo confirma el Jefe administrativo financiero. Cheques en cartera hasta acreditarse;
--     si se rechaza un cobro ya confirmado, la deuda vuelve.
--   · Dólares: la factura queda al tipo de cambio oficial de su fecha y el cobro al de la suya; la diferencia en bolivianos
--     queda como ganancia o pérdida de cambio.
--   · Notas de crédito (diferencias en destino, devoluciones) que solo aprueba el Gerente General.
--   · Límite de crédito por cliente y control antes de despachar (deuda vencida, límite superado, báscula fuera de ±100 kg).
--     El control solo avisa mientras el interruptor erp_control_despacho esté apagado (así queda al instalarse).

-- 1. Parámetros --------------------------------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values
  ('erp_control_despacho', 'false'::jsonb),
  ('erp_margen_bascula_kg', '100'::jsonb),
  ('erp_peso_saco_vacio_kg', '0.1'::jsonb),
  ('erp_ventas_desde', to_jsonb(((now() at time zone 'America/La_Paz')::date)::text))
on conflict (clave) do nothing;

create function public.erp__hoy() returns date
language sql stable security definer set search_path = public as $$
  select (now() at time zone 'America/La_Paz')::date
$$;

create function public.erp__param(p_clave text, p_defecto numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = p_clave), p_defecto)
$$;

create function public.erp_control_despacho_activo() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select (valor #>> '{}')::boolean from public.configuracion where clave = 'erp_control_despacho'), false)
$$;

-- Quién hace qué en ventas.
create function public.erp_vende() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_registra() or coalesce(public.erp_cargo() = 'comercial', false) or public.tiene_perfil('comercial')
$$;
create function public.erp_ve_ventas() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_acceso() or public.tiene_perfil('comercial')
$$;
create function public.erp_es_gg() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() = 'gerente_general', false)
$$;
-- Confirma cobros: el Gerente General; si el cobro lo registró él, el Jefe administrativo financiero.
create function public.erp_confirma_cobro(p_registrado_por uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select case when public.erp_cargo_de(p_registrado_por) = 'gerente_general'
              then coalesce(public.erp_cargo() = 'jefe_adm_financiero', false)
              else public.erp_es_gg() end
$$;
-- Autoriza la salida de un camión con diferencia de báscula: el gerente (Gerente General, gerencia de planta o administrador).
create function public.erp_autoriza_peso() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_es_gg() or public.tiene_perfil('gerencia') or public.es_administrador()
$$;

-- 2. Ventas --------------------------------------------------------------------------------------------------------
create table public.erp_ventas (
  id                  uuid primary key default gen_random_uuid(),
  numero              bigint generated always as identity,
  tipo                text not null check (tipo in ('exportacion', 'nacional')),
  documento           text not null check (documento in ('proforma', 'contrato', 'pedido')),
  referencia          text check (referencia is null or length(btrim(referencia)) between 1 and 60),
  tercero_id          uuid not null references public.terceros (id) on delete restrict,
  cotizacion_id       uuid references public.cotizaciones (id) on delete set null,
  contrato_id         uuid references public.contratos (id) on delete set null,
  pedido_id           uuid references public.pedidos (id) on delete set null,
  producto_id         uuid references public.productos (id) on delete restrict,
  toneladas           numeric(12,3) check (toneladas is null or toneladas > 0),
  moneda              text not null check (moneda in ('USD', 'BOB')),
  precio_t            numeric(14,2) not null check (precio_t > 0),
  incoterm            text check (incoterm is null or length(btrim(incoterm)) between 3 and 30),
  forma_pago          text not null check (forma_pago in ('contado', 'credito', 'anticipado', 'anticipo_y_saldo', 'contra_documentos')),
  anticipo_aplicacion text not null default 'proporcional' check (anticipo_aplicacion in ('proporcional', 'primeros')),
  anticipo_pct        numeric(5,2) check (anticipo_pct is null or (anticipo_pct > 0 and anticipo_pct <= 100)),
  plazo_dias          integer not null default 0 check (plazo_dias between 0 and 365),
  plazo_desde         text not null default 'factura' check (plazo_desde in ('factura', 'entrega')),
  facturacion         text not null default 'camion' check (facturacion in ('camion', 'pedido')),
  flete               text not null default 'incluido' check (flete in ('incluido', 'recoge', 'aparte')),
  nota                text check (nota is null or length(nota) <= 500),
  estado              text not null default 'registrada' check (estado in ('registrada', 'aprobada', 'rechazada', 'cerrada', 'anulada')),
  motivo              text,
  registrado_por      uuid references public.usuarios (id) on delete set null,
  registrado_en       timestamptz not null default now(),
  decidido_por        uuid references public.usuarios (id) on delete set null,
  decidido_en         timestamptz,
  constraint erp_ventas_incoterm check (tipo = 'nacional' or incoterm is not null),
  constraint erp_ventas_anticipo check (forma_pago <> 'anticipo_y_saldo' or anticipo_aplicacion = 'primeros' or anticipo_pct is not null)
);
comment on table public.erp_ventas is 'ERP fase 2: venta (proforma, contrato o pedido) con sus condiciones de precio, pago, plazo, facturación y flete.';
create index erp_ventas_tercero on public.erp_ventas (tercero_id, estado);

-- Límite de crédito por cliente (lo fija el Gerente General).
create table public.erp_credito (
  tercero_id  uuid primary key references public.terceros (id) on delete cascade,
  moneda      text not null check (moneda in ('USD', 'BOB')),
  limite      numeric(14,2) not null check (limite >= 0),
  plazo_dias  integer not null default 0 check (plazo_dias between 0 and 365),
  fijado_por  uuid references public.usuarios (id) on delete set null,
  fijado_en   timestamptz not null default now()
);
comment on table public.erp_credito is 'ERP fase 2: límite de crédito y plazo por cliente.';

-- 3. Facturas (cuentas por cobrar) ---------------------------------------------------------------------------------
create table public.erp_facturas (
  id             uuid primary key default gen_random_uuid(),
  numero_int     bigint generated always as identity,
  numero         text not null check (length(btrim(numero)) between 1 and 40),
  venta_id       uuid not null references public.erp_ventas (id) on delete restrict,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  fecha          date not null,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  tc             numeric(10,4) not null check (tc > 0),
  sacos          integer check (sacos is null or sacos > 0),
  peso_saco_kg   numeric(8,3) check (peso_saco_kg is null or peso_saco_kg > 0),
  kg             numeric(12,2) not null check (kg > 0),
  precio_t       numeric(14,2) not null check (precio_t > 0),
  importe        numeric(14,2) not null check (importe > 0),
  flete          numeric(14,2) not null default 0 check (flete >= 0),
  total          numeric(14,2) generated always as (importe + flete) stored,
  dex            text check (dex is null or length(btrim(dex)) between 1 and 60),
  certificados   text check (certificados is null or length(certificados) <= 300),
  estado         text not null default 'emitida' check (estado in ('emitida', 'anulada')),
  motivo         text,
  registrado_por uuid references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now()
);
comment on table public.erp_facturas is 'ERP fase 2: factura de venta (cuenta por cobrar). Sacos × peso por saco; impuestos fuera del sistema.';
create index erp_facturas_tercero on public.erp_facturas (tercero_id, estado, fecha);
create index erp_facturas_venta on public.erp_facturas (venta_id);

create table public.erp_factura_camiones (
  id            uuid primary key default gen_random_uuid(),
  factura_id    uuid not null references public.erp_facturas (id) on delete restrict,
  asignacion_id uuid not null references public.asignaciones (id) on delete restrict,
  sacos         integer,
  kg_neto       numeric(12,2),
  activa        boolean not null default true
);
create unique index erp_factura_camiones_unico on public.erp_factura_camiones (asignacion_id) where activa;
create index erp_factura_camiones_factura on public.erp_factura_camiones (factura_id);

-- 4. Cobros, anticipos y aplicaciones ---------------------------------------------------------------------------------
create table public.erp_cobros (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  tipo           text not null check (tipo in ('anticipo', 'cobro')),
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  venta_id       uuid references public.erp_ventas (id) on delete restrict,
  fecha          date not null,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  tc             numeric(10,4) not null check (tc > 0),
  recibido       numeric(14,2) not null check (recibido > 0),
  comision       numeric(14,2) not null default 0 check (comision >= 0),
  importe        numeric(14,2) generated always as (recibido + comision) stored,
  medio          text not null check (medio in ('transferencia', 'deposito', 'efectivo', 'cheque', 'qr')),
  cuenta_id      uuid references public.cuentas_bancarias (id) on delete restrict,
  referencia     text check (referencia is null or length(btrim(referencia)) between 1 and 80),
  cheque_numero  text check (cheque_numero is null or length(btrim(cheque_numero)) between 1 and 30),
  cheque_banco   text check (cheque_banco is null or length(btrim(cheque_banco)) between 2 and 60),
  cheque_fecha   date,
  estado         text not null check (estado in ('registrado', 'en_cartera', 'confirmado', 'rechazado', 'anulado')),
  motivo         text,
  registrado_por uuid references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now(),
  confirmado_por uuid references public.usuarios (id) on delete set null,
  confirmado_en  timestamptz,
  constraint erp_cobros_anticipo check (tipo = 'cobro' or venta_id is not null),
  constraint erp_cobros_cuenta check (medio = 'efectivo' or cuenta_id is not null),
  constraint erp_cobros_cheque check (medio <> 'cheque' or (cheque_numero is not null and cheque_fecha is not null))
);
comment on table public.erp_cobros is 'ERP fase 2: anticipos y cobros de clientes. La factura se descarga por recibido + comisión bancaria.';
create index erp_cobros_tercero on public.erp_cobros (tercero_id, estado);

create table public.erp_cobro_aplicaciones (
  id            uuid primary key default gen_random_uuid(),
  cobro_id      uuid not null references public.erp_cobros (id) on delete restrict,
  factura_id    uuid not null references public.erp_facturas (id) on delete restrict,
  monto         numeric(14,2) not null check (monto > 0),
  dif_cambio_bs numeric(14,2) not null default 0,
  fecha         date not null,
  activa        boolean not null default true,
  creado_en     timestamptz not null default clock_timestamp(),
  revertida_en  timestamptz
);
comment on table public.erp_cobro_aplicaciones is 'ERP fase 2: qué parte de cada cobro o anticipo descargó cada factura, con su diferencia de cambio en Bs.';
create index erp_cobro_aplicaciones_factura on public.erp_cobro_aplicaciones (factura_id) where activa;
create index erp_cobro_aplicaciones_cobro on public.erp_cobro_aplicaciones (cobro_id) where activa;

-- 5. Notas de crédito ---------------------------------------------------------------------------------------------
create table public.erp_notas_credito (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  factura_id     uuid not null references public.erp_facturas (id) on delete restrict,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  tipo           text not null check (tipo in ('diferencia_destino', 'devolucion', 'otro')),
  fecha          date not null,
  moneda         text not null check (moneda in ('USD', 'BOB')),
  monto          numeric(14,2) not null check (monto > 0),
  sacos          integer check (sacos is null or sacos > 0),
  motivo         text not null check (length(btrim(motivo)) between 3 and 500),
  estado         text not null default 'propuesta' check (estado in ('propuesta', 'aprobada', 'rechazada')),
  registrado_por uuid references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now(),
  decidido_por   uuid references public.usuarios (id) on delete set null,
  decidido_en    timestamptz,
  motivo_decision text
);
comment on table public.erp_notas_credito is 'ERP fase 2: notas de crédito sobre una factura; solo las aprueba el Gerente General.';

-- 6. Control antes de despachar ------------------------------------------------------------------------------------
create table public.erp_despacho_autorizaciones (
  id             uuid primary key default gen_random_uuid(),
  asignacion_id  uuid not null references public.asignaciones (id) on delete cascade,
  tipo           text not null check (tipo in ('credito', 'peso')),
  accion         text check (accion is null or accion in ('recontado', 'repesado', 'completado', 'otro')),
  motivo         text not null check (length(btrim(motivo)) between 3 and 300),
  autorizado_por uuid references public.usuarios (id) on delete set null,
  autorizado_en  timestamptz not null default now()
);
comment on table public.erp_despacho_autorizaciones is 'ERP fase 2: autorización de salida de un camión (crédito o báscula fuera de margen), con motivo.';
create index erp_despacho_autorizaciones_asig on public.erp_despacho_autorizaciones (asignacion_id, tipo);

-- 7. Cálculos internos ---------------------------------------------------------------------------------------------
create function public.erp__peso_presentacion(p_presentacion text) returns numeric
language sql immutable set search_path = public as $$
  select case p_presentacion when 'saco_50' then 50 when 'saco_40' then 40 when 'big_bag_1200' then 1200 end::numeric
$$;

-- Cliente (tercero) del camión, por su misión.
create function public.erp__cliente_camion(p_asignacion uuid) returns uuid
language sql stable security definer set search_path = public as $$
  select c.tercero_id from public.asignaciones a join public.misiones m on m.id = a.mision_id
    join public.clientes c on c.id = m.cliente_id where a.id = p_asignacion
$$;

-- Sacos, peso por saco (si es uno solo), kilos nominales y neto de báscula de un camión.
create function public.erp__carga_camion(p_asignacion uuid,
  out sacos integer, out peso_saco numeric, out kg_nominal numeric, out neto_kg numeric, out pesado boolean)
language sql stable security definer set search_path = public as $$
  select (select sum(l.unidades)::integer from public.cargas_lote l where l.asignacion_id = a.id and l.presentacion <> 'granel'),
         (select case when count(distinct l.presentacion) = 1 then max(public.erp__peso_presentacion(l.presentacion)) end
            from public.cargas_lote l where l.asignacion_id = a.id and l.presentacion <> 'granel'),
         (select sum(l.unidades * public.erp__peso_presentacion(l.presentacion)) from public.cargas_lote l
           where l.asignacion_id = a.id and l.presentacion <> 'granel'),
         case when a.peso_bruto_kg is not null and a.tara_kg is not null then a.peso_bruto_kg - a.tara_kg
              else a.toneladas_cargadas * 1000 end,
         a.peso_bruto_kg is not null and a.tara_kg is not null
    from public.asignaciones a where a.id = p_asignacion
$$;

create function public.erp__saldo_factura(p_factura uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select f.total
         - coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0)
         - coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0)
    from public.erp_facturas f where f.id = p_factura and f.estado = 'emitida'
$$;

create function public.erp__vence(p_factura uuid) returns date
language sql stable security definer set search_path = public as $$
  select case when v.plazo_desde = 'entrega'
              then (select max(a.llegada_destino at time zone 'America/La_Paz')::date from public.erp_factura_camiones fc
                      join public.asignaciones a on a.id = fc.asignacion_id where fc.factura_id = f.id and fc.activa) + v.plazo_dias
              else f.fecha + v.plazo_dias end
    from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id where f.id = p_factura
$$;

create function public.erp__disponible(p_cobro uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select case when c.estado = 'confirmado'
              then c.importe - coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.cobro_id = c.id and a.activa), 0)
              else 0 end
    from public.erp_cobros c where c.id = p_cobro
$$;

create function public.erp__aplicar(p_cobro uuid, p_factura uuid, p_monto numeric) returns void
language sql security definer set search_path = public as $$
  insert into public.erp_cobro_aplicaciones (cobro_id, factura_id, monto, dif_cambio_bs, fecha)
  select c.id, f.id, round(p_monto, 2),
         case when f.moneda = 'USD' then round(round(p_monto, 2) * (c.tc - f.tc), 2) else 0 end,
         greatest(c.fecha, f.fecha)
    from public.erp_cobros c, public.erp_facturas f
   where c.id = p_cobro and f.id = p_factura and round(p_monto, 2) > 0
$$;

-- Anticipos de una venta a sus facturas: en proporción (anticipo_pct de cada factura) o completos en los primeros envíos.
create function public.erp__aplicar_anticipos(p_venta uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
  f record;
  c record;
  v_falta numeric;
  v_toma numeric;
begin
  select * into v from public.erp_ventas where id = p_venta;
  if not found or v.estado not in ('aprobada') then return; end if;
  for f in select x.id, x.total, x.moneda from public.erp_facturas x
            where x.venta_id = p_venta and x.estado = 'emitida' order by x.fecha, x.numero_int loop
    v_falta := public.erp__saldo_factura(f.id);
    if v.anticipo_aplicacion = 'proporcional' then
      v_falta := least(v_falta, greatest(0, round(f.total * coalesce(v.anticipo_pct, 100) / 100, 2)
                 - coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a join public.erp_cobros k on k.id = a.cobro_id
                              where a.factura_id = f.id and a.activa and k.tipo = 'anticipo'), 0)));
    end if;
    continue when v_falta <= 0;
    for c in select k.id from public.erp_cobros k
              where k.venta_id = p_venta and k.tipo = 'anticipo' and k.estado = 'confirmado' and k.moneda = f.moneda
              order by k.fecha, k.numero loop
      v_toma := least(v_falta, public.erp__disponible(c.id));
      if v_toma > 0 then
        perform public.erp__aplicar(c.id, f.id, v_toma);
        v_falta := v_falta - v_toma;
      end if;
      exit when v_falta <= 0;
    end loop;
  end loop;
end $$;

-- Cobros (y anticipos de ventas ya cerradas o anuladas) a las facturas abiertas del cliente, de la más antigua a la nueva.
create function public.erp__aplicar_cobros(p_tercero uuid, p_moneda text) returns void
language plpgsql security definer set search_path = public as $$
declare
  f record;
  c record;
  v_falta numeric;
  v_toma numeric;
begin
  for f in select x.id from public.erp_facturas x
            where x.tercero_id = p_tercero and x.moneda = p_moneda and x.estado = 'emitida'
            order by x.fecha, x.numero_int loop
    v_falta := public.erp__saldo_factura(f.id);
    continue when v_falta <= 0;
    for c in select k.id from public.erp_cobros k left join public.erp_ventas v on v.id = k.venta_id
              where k.tercero_id = p_tercero and k.moneda = p_moneda and k.estado = 'confirmado'
                and (k.tipo = 'cobro' or v.estado in ('cerrada', 'anulada'))
              order by k.fecha, k.numero loop
      v_toma := least(v_falta, public.erp__disponible(c.id));
      if v_toma > 0 then
        perform public.erp__aplicar(c.id, f.id, v_toma);
        v_falta := v_falta - v_toma;
      end if;
      exit when v_falta <= 0;
    end loop;
  end loop;
end $$;

-- Si una factura quedó con saldo negativo (nota de crédito sobre algo ya cobrado), devuelve el exceso al cobro más reciente.
create function public.erp__liberar_exceso(p_factura uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  a record;
  v_exceso numeric := -public.erp__saldo_factura(p_factura);
begin
  -- Primero se devuelve lo de cobros (no lo de anticipos) y lo más reciente.
  for a in select x.* from public.erp_cobro_aplicaciones x join public.erp_cobros k on k.id = x.cobro_id
            where x.factura_id = p_factura and x.activa order by k.tipo = 'anticipo', x.creado_en desc, x.id loop
    exit when v_exceso <= 0;
    update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where id = a.id;
    if a.monto > v_exceso then
      perform public.erp__aplicar(a.cobro_id, p_factura, a.monto - v_exceso);
      v_exceso := 0;
    else
      v_exceso := v_exceso - a.monto;
    end if;
  end loop;
end $$;

create function public.erp__reaplicar(p_tercero uuid, p_moneda text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v uuid;
begin
  for v in select distinct x.venta_id from public.erp_facturas x where x.tercero_id = p_tercero and x.moneda = p_moneda and x.estado = 'emitida' loop
    perform public.erp__aplicar_anticipos(v);
  end loop;
  perform public.erp__aplicar_cobros(p_tercero, p_moneda);
end $$;

-- Control de un camión antes de salir (sin revisar permisos: lo usan el disparador y las consultas).
create function public.erp__control(p_asignacion uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  v_tercero uuid := public.erp__cliente_camion(p_asignacion);
  v_carga record;
  v_nacional boolean := false;
  v_vencido numeric := 0;
  v_pendiente numeric := 0;
  v_limite numeric := 0;
  v_esperado numeric;
  v_dif numeric;
  v_margen numeric := public.erp__param('erp_margen_bascula_kg', 100);
  v_credito_req boolean := false;
  v_peso_req boolean := false;
begin
  select * into v_carga from public.erp__carga_camion(p_asignacion);
  if v_tercero is not null then
    v_nacional := exists (select 1 from public.erp_ventas where tercero_id = v_tercero and tipo = 'nacional' and estado = 'aprobada')
                  or exists (select 1 from public.erp_credito where tercero_id = v_tercero);
    select coalesce(sum(public.erp_bs(f.moneda, public.erp__saldo_factura(f.id))), 0),
           coalesce(sum(public.erp_bs(f.moneda, public.erp__saldo_factura(f.id))) filter (where public.erp__vence(f.id) < public.erp__hoy()), 0)
      into v_pendiente, v_vencido
      from public.erp_facturas f where f.tercero_id = v_tercero and f.estado = 'emitida';
    v_limite := coalesce((select public.erp_bs(moneda, limite) from public.erp_credito where tercero_id = v_tercero), 0);
    v_credito_req := v_nacional and (v_vencido > 0.009 or v_pendiente > v_limite + 0.009);
  end if;
  if v_carga.sacos is not null and v_carga.pesado then
    v_esperado := v_carga.kg_nominal + v_carga.sacos * public.erp__param('erp_peso_saco_vacio_kg', 0.1);
    v_dif := v_carga.neto_kg - v_esperado;
    v_peso_req := abs(v_dif) > v_margen;
  end if;
  return jsonb_build_object(
    'tercero_id', v_tercero, 'nacional', v_nacional, 'vencido_bs', round(v_vencido, 2), 'pendiente_bs', round(v_pendiente, 2),
    'limite_bs', round(v_limite, 2), 'credito_requiere', v_credito_req,
    'credito_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'credito'),
    'pesado', coalesce(v_carga.pesado, false), 'sacos', v_carga.sacos, 'kg_nominal', v_carga.kg_nominal,
    'esperado_kg', round(v_esperado, 1), 'neto_kg', v_carga.neto_kg, 'diferencia_kg', round(v_dif, 1), 'margen_kg', v_margen,
    'peso_requiere', v_peso_req,
    'peso_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'peso'));
end $$;

-- 8. Ventas: registrar, decidir, cerrar, anular ---------------------------------------------------------------------
-- p: tipo, documento, referencia, tercero_id, cotizacion_id, contrato_id, pedido_id, producto_id, toneladas, moneda, precio_t,
--    incoterm, forma_pago, anticipo_aplicacion, anticipo_pct, plazo_dias, plazo_desde, facturacion, flete, nota.
create function public.erp_venta_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_tipo text := p->>'tipo';
  v_estado text;
begin
  if not public.erp_vende() then raise exception 'Solo Comercial o administración registran ventas.'; end if;
  if v_tipo not in ('exportacion', 'nacional') then raise exception 'Indique si la venta es de exportación o nacional.'; end if;
  if nullif(p->>'tercero_id', '') is null then raise exception 'Elija el cliente.'; end if;
  perform public.erp__exigir_documento((p->>'tercero_id')::uuid);
  if v_tipo = 'exportacion' and coalesce(p->>'documento', '') not in ('proforma', 'contrato') then
    raise exception 'Una exportación se registra con su proforma o contrato.';
  end if;
  -- Exportación: la aprueba el Gerente General (si él la registra, queda aprobada). Nacional: el precio ya viene confirmado.
  v_estado := case when v_tipo = 'nacional' or public.erp_es_gg() then 'aprobada' else 'registrada' end;
  insert into public.erp_ventas (tipo, documento, referencia, tercero_id, cotizacion_id, contrato_id, pedido_id, producto_id, toneladas,
                                 moneda, precio_t, incoterm, forma_pago, anticipo_aplicacion, anticipo_pct, plazo_dias, plazo_desde,
                                 facturacion, flete, nota, estado, registrado_por, decidido_por, decidido_en)
  values (v_tipo, coalesce(p->>'documento', 'pedido'), nullif(btrim(p->>'referencia'), ''), (p->>'tercero_id')::uuid,
          nullif(p->>'cotizacion_id', '')::uuid, nullif(p->>'contrato_id', '')::uuid, nullif(p->>'pedido_id', '')::uuid,
          nullif(p->>'producto_id', '')::uuid, nullif(p->>'toneladas', '')::numeric, coalesce(p->>'moneda', 'USD'),
          (p->>'precio_t')::numeric, nullif(btrim(p->>'incoterm'), ''), coalesce(p->>'forma_pago', 'contado'),
          coalesce(nullif(p->>'anticipo_aplicacion', ''), 'proporcional'),
          coalesce(nullif(p->>'anticipo_pct', '')::numeric, case when p->>'forma_pago' = 'anticipado' then 100 end),
          coalesce(nullif(p->>'plazo_dias', '')::integer, 0), coalesce(nullif(p->>'plazo_desde', ''), 'factura'),
          coalesce(nullif(p->>'facturacion', ''), 'camion'), coalesce(nullif(p->>'flete', ''), 'incluido'),
          nullif(btrim(p->>'nota'), ''), v_estado, auth.uid(),
          case when v_estado = 'aprobada' then auth.uid() end, case when v_estado = 'aprobada' then now() end)
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_venta_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
begin
  select * into v from public.erp_ventas where id = p_id for update;
  if not found or v.estado <> 'registrada' then raise exception 'La venta no está esperando aprobación.'; end if;
  if not public.erp_es_gg() then raise exception 'Las proformas y contratos de exportación los aprueba el Gerente General.'; end if;
  if not p_aprobar and coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo del rechazo.'; end if;
  update public.erp_ventas set estado = case when p_aprobar then 'aprobada' else 'rechazada' end,
         motivo = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now() where id = p_id;
end $$;

-- Cerrar: la venta se cumplió. El anticipo que sobre pasa a saldo a favor general del cliente.
create function public.erp_venta_cerrar(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
begin
  if not (public.erp_registra() or public.erp_es_gg()) then raise exception 'Solo administración cierra ventas.'; end if;
  select * into v from public.erp_ventas where id = p_id for update;
  if not found or v.estado <> 'aprobada' then raise exception 'Solo se cierra una venta aprobada.'; end if;
  update public.erp_ventas set estado = 'cerrada' where id = p_id;
  perform public.erp__aplicar_cobros(v.tercero_id, v.moneda);
end $$;

create function public.erp_venta_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
begin
  if not public.erp_vende() then raise exception 'Solo Comercial o administración anulan ventas.'; end if;
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  select * into v from public.erp_ventas where id = p_id for update;
  if not found or v.estado not in ('registrada', 'aprobada') then raise exception 'La venta no se puede anular en su estado.'; end if;
  if exists (select 1 from public.erp_facturas where venta_id = p_id and estado = 'emitida') then
    raise exception 'La venta tiene facturas; anule primero las facturas o ciérrela.';
  end if;
  update public.erp_ventas set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
  perform public.erp__aplicar_cobros(v.tercero_id, v.moneda);
end $$;

-- Límite de crédito (solo el Gerente General). Límite nulo = quita el límite.
create function public.erp_credito_fijar(p_tercero uuid, p_moneda text, p_limite numeric, p_plazo_dias integer) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_es_gg() then raise exception 'El límite de crédito lo fija el Gerente General.'; end if;
  if p_limite is null then
    delete from public.erp_credito where tercero_id = p_tercero;
    return;
  end if;
  insert into public.erp_credito (tercero_id, moneda, limite, plazo_dias, fijado_por)
  values (p_tercero, coalesce(p_moneda, 'BOB'), p_limite, coalesce(p_plazo_dias, 0), auth.uid())
  on conflict (tercero_id) do update set moneda = excluded.moneda, limite = excluded.limite, plazo_dias = excluded.plazo_dias,
     fijado_por = excluded.fijado_por, fijado_en = now();
end $$;

-- 9. Facturas ------------------------------------------------------------------------------------------------------
-- p: venta_id, numero, fecha, camiones [uuid], sacos, peso_saco_kg, kg (solo granel), precio_t, flete, dex, certificados.
create function public.erp_factura_emitir(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v public.erp_ventas;
  v_id uuid;
  v_camiones uuid[] := coalesce(array(select (jsonb_array_elements_text(coalesce(p->'camiones', '[]'::jsonb)))::uuid), '{}');
  v_fecha date := coalesce(nullif(p->>'fecha', '')::date, public.erp__hoy());
  v_sacos integer := nullif(p->>'sacos', '')::integer;
  v_peso numeric := nullif(p->>'peso_saco_kg', '')::numeric;
  v_kg numeric := nullif(p->>'kg', '')::numeric;
  v_precio numeric;
  v_flete numeric := coalesce(nullif(p->>'flete', '')::numeric, 0);
  v_cli uuid;
  v_carga record;
  v_sacos_cam integer := 0;
  v_pesos numeric[] := '{}';
  a uuid;
begin
  if not public.erp_registra() then raise exception 'Las facturas las registra administración.'; end if;
  select * into v from public.erp_ventas where id = nullif(p->>'venta_id', '')::uuid;
  if not found then raise exception 'Elija la venta.'; end if;
  if v.estado <> 'aprobada' then raise exception 'La venta debe estar aprobada (y no cerrada) para facturar.'; end if;
  if coalesce(btrim(p->>'numero'), '') = '' then raise exception 'Indique el número de la factura comercial.'; end if;
  if exists (select 1 from public.erp_facturas where numero = btrim(p->>'numero') and estado = 'emitida' and venta_id in
             (select id from public.erp_ventas where tipo = v.tipo)) then
    raise exception 'Ya hay una factura vigente con el número %.', btrim(p->>'numero');
  end if;
  if cardinality(v_camiones) = 0 then raise exception 'Elija el camión (o los camiones) de esta factura.'; end if;
  if v.facturacion = 'camion' and cardinality(v_camiones) <> 1 then
    raise exception 'Esta venta se factura por camión: una factura por cada camión.';
  end if;
  foreach a in array v_camiones loop
    if not exists (select 1 from public.asignaciones where id = a and coalesce(tramo, 1) = 1 and etapa <> 'cancelado') then
      raise exception 'Uno de los camiones no existe o está cancelado.';
    end if;
    if exists (select 1 from public.erp_factura_camiones where asignacion_id = a and activa) then
      raise exception 'Uno de los camiones ya tiene factura.';
    end if;
    v_cli := public.erp__cliente_camion(a);
    if v_cli is not null and v_cli <> v.tercero_id then
      raise exception 'Uno de los camiones es de otro cliente.';
    end if;
    select * into v_carga from public.erp__carga_camion(a);
    v_sacos_cam := v_sacos_cam + coalesce(v_carga.sacos, 0);
    if v_carga.peso_saco is not null then v_pesos := array_append(v_pesos, v_carga.peso_saco); end if;
  end loop;
  v_sacos := coalesce(v_sacos, nullif(v_sacos_cam, 0));
  if v_peso is null and (select count(distinct x) from unnest(v_pesos) x) = 1 then v_peso := v_pesos[1]; end if;
  if v_kg is null then
    if v_sacos is null or v_peso is null then
      raise exception 'Indique los sacos y el peso por saco (o los kilos si es a granel).';
    end if;
    v_kg := v_sacos * v_peso;
  end if;
  v_precio := coalesce(nullif(p->>'precio_t', '')::numeric, v.precio_t);
  if v.flete <> 'aparte' then v_flete := 0; end if;
  insert into public.erp_facturas (numero, venta_id, tercero_id, fecha, moneda, tc, sacos, peso_saco_kg, kg, precio_t, importe, flete,
                                   dex, certificados, registrado_por)
  values (btrim(p->>'numero'), v.id, v.tercero_id, v_fecha, v.moneda,
          case when v.moneda = 'USD' then public.tipo_cambio_del_dia(v_fecha) else 1 end,
          v_sacos, v_peso, v_kg, v_precio, round(v_kg / 1000 * v_precio, 2), v_flete,
          nullif(btrim(p->>'dex'), ''), nullif(btrim(p->>'certificados'), ''), auth.uid())
  returning id into v_id;
  insert into public.erp_factura_camiones (factura_id, asignacion_id, sacos, kg_neto)
  select v_id, x, (public.erp__carga_camion(x)).sacos, (public.erp__carga_camion(x)).neto_kg from unnest(v_camiones) x;
  perform public.erp__aplicar_anticipos(v.id);
  perform public.erp__aplicar_cobros(v.tercero_id, v.moneda);
  return v_id;
end $$;

-- Datos del despacho que se completan después (DEX, certificados).
create function public.erp_factura_documentos(p_id uuid, p_dex text, p_certificados text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_registra() then raise exception 'Solo administración corrige facturas.'; end if;
  update public.erp_facturas set dex = nullif(btrim(p_dex), ''), certificados = nullif(btrim(p_certificados), '')
   where id = p_id and estado = 'emitida';
  if not found then raise exception 'La factura no existe o está anulada.'; end if;
end $$;

create function public.erp_factura_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  f public.erp_facturas;
begin
  if not public.erp_registra() then raise exception 'Solo administración anula facturas.'; end if;
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  select * into f from public.erp_facturas where id = p_id for update;
  if not found or f.estado <> 'emitida' then raise exception 'La factura no existe o ya está anulada.'; end if;
  if exists (select 1 from public.erp_notas_credito where factura_id = p_id and estado = 'aprobada') then
    raise exception 'La factura tiene notas de crédito aprobadas; no se puede anular.';
  end if;
  update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where factura_id = p_id and activa;
  update public.erp_factura_camiones set activa = false where factura_id = p_id;
  update public.erp_notas_credito set estado = 'rechazada', motivo_decision = 'Factura anulada', decidido_en = now()
   where factura_id = p_id and estado = 'propuesta';
  update public.erp_facturas set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
  perform public.erp__reaplicar(f.tercero_id, f.moneda);
end $$;

-- 10. Cobros ------------------------------------------------------------------------------------------------------
-- p: tipo, tercero_id, venta_id, fecha, moneda, recibido, comision, medio, cuenta_id, referencia, cheque_numero, cheque_banco, cheque_fecha.
create function public.erp_cobro_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_tipo text := coalesce(p->>'tipo', 'cobro');
  v_tercero uuid := nullif(p->>'tercero_id', '')::uuid;
  v_venta public.erp_ventas;
  v_fecha date := coalesce(nullif(p->>'fecha', '')::date, public.erp__hoy());
  v_moneda text := coalesce(p->>'moneda', 'BOB');
  v_medio text := coalesce(p->>'medio', 'transferencia');
  v_cuenta uuid := nullif(p->>'cuenta_id', '')::uuid;
begin
  if not (public.erp_registra() or public.erp_vende()) then raise exception 'No tiene permiso para registrar cobros.'; end if;
  if nullif(p->>'venta_id', '') is not null then
    select * into v_venta from public.erp_ventas where id = (p->>'venta_id')::uuid;
    if not found then raise exception 'La venta no existe.'; end if;
    v_tercero := coalesce(v_tercero, v_venta.tercero_id);
    if v_venta.tercero_id <> v_tercero then raise exception 'La venta es de otro cliente.'; end if;
    if v_venta.moneda <> v_moneda then raise exception 'El anticipo debe estar en la moneda de la venta (%).', v_venta.moneda; end if;
    if v_venta.estado not in ('registrada', 'aprobada') then raise exception 'La venta ya no está vigente.'; end if;
  elsif v_tipo = 'anticipo' then
    raise exception 'Un anticipo se registra sobre una venta.';
  end if;
  if v_tercero is null then raise exception 'Elija el cliente.'; end if;
  if v_medio <> 'efectivo' and v_cuenta is null then raise exception 'Elija la cuenta donde entró el dinero.'; end if;
  if v_cuenta is not null and not exists (select 1 from public.cuentas_bancarias where id = v_cuenta and activa and moneda = v_moneda) then
    raise exception 'La cuenta de destino no existe, no está activa o es de otra moneda.';
  end if;
  insert into public.erp_cobros (tipo, tercero_id, venta_id, fecha, moneda, tc, recibido, comision, medio, cuenta_id, referencia,
                                 cheque_numero, cheque_banco, cheque_fecha, estado, registrado_por)
  values (v_tipo, v_tercero, v_venta.id, v_fecha, v_moneda,
          case when v_moneda = 'USD' then public.tipo_cambio_del_dia(v_fecha) else 1 end,
          (p->>'recibido')::numeric, coalesce(nullif(p->>'comision', '')::numeric, 0), v_medio, v_cuenta,
          nullif(btrim(p->>'referencia'), ''), nullif(btrim(p->>'cheque_numero'), ''), nullif(btrim(p->>'cheque_banco'), ''),
          nullif(p->>'cheque_fecha', '')::date, case when v_medio = 'cheque' then 'en_cartera' else 'registrado' end, auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- Confirmar = el dinero llegó a la cuenta (en un cheque: se acreditó). Recién ahí descarga facturas.
create function public.erp_cobro_confirmar(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  c public.erp_cobros;
begin
  select * into c from public.erp_cobros where id = p_id for update;
  if not found or c.estado not in ('registrado', 'en_cartera') then raise exception 'El cobro no está esperando confirmación.'; end if;
  if not public.erp_confirma_cobro(c.registrado_por) then
    raise exception 'Este cobro lo confirma %.', case when public.erp_cargo_de(c.registrado_por) = 'gerente_general'
                                                     then 'el Jefe administrativo financiero' else 'el Gerente General' end;
  end if;
  update public.erp_cobros set estado = 'confirmado', confirmado_por = auth.uid(), confirmado_en = now() where id = p_id;
  if c.tipo = 'anticipo' then perform public.erp__aplicar_anticipos(c.venta_id); end if;
  perform public.erp__aplicar_cobros(c.tercero_id, c.moneda);
end $$;

-- Rechazar: el dinero no llegó o el cheque fue rechazado. Si ya estaba confirmado, la deuda vuelve.
create function public.erp_cobro_rechazar(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  c public.erp_cobros;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  select * into c from public.erp_cobros where id = p_id for update;
  if not found or c.estado not in ('registrado', 'en_cartera', 'confirmado') then raise exception 'El cobro no se puede rechazar en su estado.'; end if;
  if not (public.erp_confirma_cobro(c.registrado_por) or public.erp_es_gg()) then
    raise exception 'Solo quien confirma cobros puede rechazarlos.';
  end if;
  update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where cobro_id = p_id and activa;
  update public.erp_cobros set estado = 'rechazado', motivo = btrim(p_motivo) where id = p_id;
  perform public.erp__reaplicar(c.tercero_id, c.moneda);
end $$;

-- Anular un registro equivocado (antes de confirmarlo), por quien lo registró o administración.
create function public.erp_cobro_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  c public.erp_cobros;
begin
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  select * into c from public.erp_cobros where id = p_id for update;
  if not found or c.estado not in ('registrado', 'en_cartera') then raise exception 'Solo se anula un cobro aún no confirmado.'; end if;
  if not (c.registrado_por = auth.uid() or public.erp_registra()) then raise exception 'No tiene permiso para anular este cobro.'; end if;
  update public.erp_cobros set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id;
end $$;

-- 11. Notas de crédito -------------------------------------------------------------------------------------------------
create function public.erp_nc_registrar(p_factura uuid, p_tipo text, p_monto numeric, p_motivo text, p_sacos integer) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  f public.erp_facturas;
  v_id uuid;
begin
  if not (public.erp_registra() or public.erp_vende()) then raise exception 'No tiene permiso para proponer notas de crédito.'; end if;
  select * into f from public.erp_facturas where id = p_factura;
  if not found or f.estado <> 'emitida' then raise exception 'La factura no existe o está anulada.'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Indique el monto.'; end if;
  if p_monto > f.total - coalesce((select sum(monto) from public.erp_notas_credito where factura_id = f.id and estado = 'aprobada'), 0) then
    raise exception 'La nota de crédito supera lo facturado.';
  end if;
  insert into public.erp_notas_credito (factura_id, tercero_id, tipo, fecha, moneda, monto, sacos, motivo, registrado_por)
  values (f.id, f.tercero_id, coalesce(p_tipo, 'otro'), public.erp__hoy(), f.moneda, round(p_monto, 2), p_sacos, btrim(p_motivo), auth.uid())
  returning id into v_id;
  -- Si la propone el Gerente General, es su decisión: queda aprobada.
  if public.erp_es_gg() then perform public.erp_nc_decidir(v_id, true, null); end if;
  return v_id;
end $$;

create function public.erp_nc_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  n public.erp_notas_credito;
begin
  if not public.erp_es_gg() then raise exception 'Las notas de crédito las aprueba solo el Gerente General.'; end if;
  select * into n from public.erp_notas_credito where id = p_id for update;
  if not found or n.estado <> 'propuesta' then raise exception 'La nota de crédito no está esperando aprobación.'; end if;
  if not p_aprobar and coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo del rechazo.'; end if;
  update public.erp_notas_credito set estado = case when p_aprobar then 'aprobada' else 'rechazada' end,
         decidido_por = auth.uid(), decidido_en = now(), motivo_decision = nullif(btrim(p_motivo), '') where id = p_id;
  if p_aprobar then
    perform public.erp__liberar_exceso(n.factura_id);
    perform public.erp__reaplicar(n.tercero_id, n.moneda);
  end if;
end $$;

-- 12. Despacho: autorizar salida -------------------------------------------------------------------------------------
create function public.erp_despacho_autorizar(p_asignacion uuid, p_tipo text, p_accion text, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_tipo = 'credito' and not public.erp_es_gg() then
    raise exception 'El despacho con deuda vencida o sobre el límite lo autoriza el Gerente General.';
  end if;
  if p_tipo = 'peso' and not public.erp_autoriza_peso() then
    raise exception 'La salida con diferencia de báscula la autoriza el gerente.';
  end if;
  if p_tipo not in ('credito', 'peso') then raise exception 'Tipo de autorización desconocido.'; end if;
  if coalesce(btrim(p_motivo), '') = '' then raise exception 'Indique el motivo.'; end if;
  if not exists (select 1 from public.asignaciones where id = p_asignacion) then raise exception 'El camión no existe.'; end if;
  insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, accion, motivo, autorizado_por)
  values (p_asignacion, p_tipo, case when p_tipo = 'peso' then coalesce(nullif(p_accion, ''), 'otro') end, btrim(p_motivo), auth.uid());
end $$;

create function public.erp_control_camion(p_asignacion uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select public.erp__control(p_asignacion)
   where public.erp_acceso() or public.erp_autoriza_peso() or public.tiene_perfil('logistica') or public.tiene_perfil('almacen')
$$;

-- Interruptor (solo el Gerente General): encendido, el camión no sale sin la autorización; apagado, solo queda la alerta.
create function public.erp_control_despacho_fijar(p_activo boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.erp_es_gg() then raise exception 'Solo el Gerente General enciende o apaga el control de despacho.'; end if;
  insert into public.configuracion (clave, valor) values ('erp_control_despacho', to_jsonb(coalesce(p_activo, false)))
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
end $$;

create function public.erp__trg_control_despacho() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  j jsonb;
begin
  if coalesce(new.tramo, 1) = 1 and old.etapa = 'programado'
     and new.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')
     and public.erp_control_despacho_activo() then
    j := public.erp__control(new.id);
    if (j->>'credito_requiere')::boolean and not (j->>'credito_autorizado')::boolean then
      raise exception 'El cliente tiene deuda vencida o superó su límite de crédito: el camión sale con la autorización del Gerente General.';
    end if;
    if (j->>'peso_requiere')::boolean and not (j->>'peso_autorizado')::boolean then
      raise exception 'La báscula difiere % kg de lo esperado (margen % kg): recuente los sacos o vuelva a pesar; la salida la autoriza el gerente.',
        j->>'diferencia_kg', j->>'margen_kg';
    end if;
  end if;
  return new;
end $$;
create trigger asignaciones_erp_control_despacho
  before update of etapa on public.asignaciones
  for each row execute function public.erp__trg_control_despacho();

-- 13. Consultas -------------------------------------------------------------------------------------------------------
create function public.erp_cuentas_cobro()
returns table (id uuid, nombre text, moneda text, clase text)
language sql stable security definer set search_path = public as $$
  select c.id, c.banco || coalesce(' · ' || c.ultimos4, '') || ' · ' || c.moneda, c.moneda, c.clase
    from public.cuentas_bancarias c
   where public.erp_ve_ventas() and c.activa and c.uso in ('cobros', 'cobros_pagos', 'otro')
   order by c.clase, c.banco
$$;

create function public.erp_ventas_lista(p_estado text default null)
returns table (id uuid, numero bigint, tipo text, documento text, referencia text, tercero_id uuid, cliente text, producto text,
               toneladas numeric, facturado_t numeric, moneda text, precio_t numeric, incoterm text, forma_pago text,
               anticipo_aplicacion text, anticipo_pct numeric, plazo_dias integer, plazo_desde text, facturacion text, flete text,
               estado text, motivo text, nota text, anticipo_saldo numeric, registrado_por text, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select v.id, v.numero, v.tipo, v.documento, v.referencia, v.tercero_id, t.nombre, pr.nombre, v.toneladas,
         coalesce((select sum(f.kg) / 1000 from public.erp_facturas f where f.venta_id = v.id and f.estado = 'emitida'), 0),
         v.moneda, v.precio_t, v.incoterm, v.forma_pago, v.anticipo_aplicacion, v.anticipo_pct, v.plazo_dias, v.plazo_desde,
         v.facturacion, v.flete, v.estado, v.motivo, v.nota,
         coalesce((select sum(public.erp__disponible(k.id)) from public.erp_cobros k where k.venta_id = v.id and k.tipo = 'anticipo'), 0),
         u.nombre, v.registrado_en
    from public.erp_ventas v join public.terceros t on t.id = v.tercero_id
    left join public.productos pr on pr.id = v.producto_id left join public.usuarios u on u.id = v.registrado_por
   where public.erp_ve_ventas() and (p_estado is null or v.estado = p_estado)
   order by case v.estado when 'registrada' then 0 when 'aprobada' then 1 else 2 end, v.numero desc
$$;

-- Camiones que salieron de planta desde que empezó la fase 2 y aún no tienen factura.
create function public.erp_camiones_por_facturar()
returns table (asignacion_id uuid, fecha date, placa text, mision text, tercero_id uuid, cliente text, etapa text,
               sacos integer, peso_saco numeric, kg_nominal numeric, neto_kg numeric, ventas_abiertas bigint)
language sql stable security definer set search_path = public as $$
  select a.id, (coalesce(a.fin_carga, a.inicio_carga, a.creado_en) at time zone 'America/La_Paz')::date, ve.placa, m.codigo,
         c.tercero_id, t.nombre, a.etapa::text, k.sacos, k.peso_saco, k.kg_nominal, k.neto_kg,
         (select count(*) from public.erp_ventas v where v.tercero_id = c.tercero_id and v.estado = 'aprobada')
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id
    left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
    cross join lateral public.erp__carga_camion(a.id) k
   where public.erp_acceso() and coalesce(a.tramo, 1) = 1
     and (a.etapa not in ('programado', 'cancelado') or a.fin_carga is not null) and a.etapa <> 'cancelado'
     and exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
     and coalesce(a.fin_carga, a.inicio_carga, a.creado_en) >=
         (coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'erp_ventas_desde'), public.erp__hoy())::timestamp
          at time zone 'America/La_Paz')
     and not exists (select 1 from public.erp_factura_camiones fc where fc.asignacion_id = a.id and fc.activa)
   order by 2, 3
$$;

create function public.erp_facturas_lista(p_tercero uuid default null, p_abiertas boolean default false)
returns table (id uuid, numero_int bigint, numero text, venta_numero bigint, tipo text, tercero_id uuid, cliente text, fecha date,
               moneda text, tc numeric, sacos integer, peso_saco_kg numeric, kg numeric, precio_t numeric, importe numeric,
               flete numeric, total numeric, cobrado numeric, notas_credito numeric, saldo numeric, vence date,
               dias_vencida integer, camiones text, dex text, certificados text, estado text, motivo text)
language sql stable security definer set search_path = public as $$
  select * from (
    select f.id, f.numero_int, f.numero, v.numero, v.tipo, f.tercero_id, t.nombre, f.fecha, f.moneda, f.tc, f.sacos, f.peso_saco_kg,
           f.kg, f.precio_t, f.importe, f.flete, f.total,
           coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0),
           coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0),
           coalesce(public.erp__saldo_factura(f.id), 0) saldo, public.erp__vence(f.id),
           greatest(0, public.erp__hoy() - public.erp__vence(f.id))::integer,
           (select string_agg(coalesce(ve.placa, '¿placa?'), ', ') from public.erp_factura_camiones fc
              join public.asignaciones a on a.id = fc.asignacion_id left join public.vehiculos ve on ve.id = a.vehiculo_id
             where fc.factura_id = f.id and (fc.activa or f.estado = 'anulada')),
           f.dex, f.certificados, f.estado, f.motivo
      from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id join public.terceros t on t.id = f.tercero_id
     where public.erp_ve_ventas() and (p_tercero is null or f.tercero_id = p_tercero)
  ) x
  where not p_abiertas or (x.estado = 'emitida' and x.saldo > 0)
  order by x.fecha desc, x.numero_int desc
$$;

create function public.erp_cobros_lista(p_tercero uuid default null)
returns table (id uuid, numero bigint, tipo text, tercero_id uuid, cliente text, venta_numero bigint, fecha date, moneda text, tc numeric,
               recibido numeric, comision numeric, importe numeric, aplicado numeric, disponible numeric, medio text, cuenta text,
               referencia text, cheque_numero text, cheque_banco text, cheque_fecha date, estado text, motivo text,
               registrado_por uuid, registrado_por_nombre text, registrado_en timestamptz, confirmado_por text, puedo_confirmar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.tipo, k.tercero_id, t.nombre, v.numero, k.fecha, k.moneda, k.tc, k.recibido, k.comision, k.importe,
         coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.cobro_id = k.id and a.activa), 0),
         coalesce(public.erp__disponible(k.id), 0), k.medio,
         (select cb.banco || coalesce(' · ' || cb.ultimos4, '') from public.cuentas_bancarias cb where cb.id = k.cuenta_id),
         k.referencia, k.cheque_numero, k.cheque_banco, k.cheque_fecha, k.estado, k.motivo,
         k.registrado_por, u.nombre, k.registrado_en, uc.nombre,
         k.estado in ('registrado', 'en_cartera') and public.erp_confirma_cobro(k.registrado_por)
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
    left join public.erp_ventas v on v.id = k.venta_id
    left join public.usuarios u on u.id = k.registrado_por left join public.usuarios uc on uc.id = k.confirmado_por
   where public.erp_ve_ventas() and (p_tercero is null or k.tercero_id = p_tercero)
   order by case k.estado when 'en_cartera' then 0 when 'registrado' then 1 else 2 end, k.fecha desc, k.numero desc
$$;

-- Cartera por cliente y moneda: pendiente, vencido, saldo a favor, cheques en cartera y límite.
create function public.erp_cartera()
returns table (tercero_id uuid, cliente text, moneda text, pendiente numeric, vencido numeric, a_favor numeric, cheques_cartera numeric,
               limite numeric, limite_moneda text, plazo_dias integer, facturas_abiertas bigint, vence_proxima date)
language sql stable security definer set search_path = public as $$
  with fac as (
    select f.tercero_id, f.moneda, public.erp__saldo_factura(f.id) saldo, public.erp__vence(f.id) vence
      from public.erp_facturas f where f.estado = 'emitida'
  ), f2 as (
    select tercero_id, moneda, sum(saldo) filter (where saldo > 0) pendiente,
           sum(saldo) filter (where saldo > 0 and vence < public.erp__hoy()) vencido,
           count(*) filter (where saldo > 0) abiertas, min(vence) filter (where saldo > 0 and vence >= public.erp__hoy()) proxima
      from fac group by 1, 2
  ), cob as (
    select k.tercero_id, k.moneda, sum(public.erp__disponible(k.id)) a_favor,
           sum(k.importe) filter (where k.estado = 'en_cartera') cartera
      from public.erp_cobros k where k.estado in ('confirmado', 'en_cartera') group by 1, 2
  ), todo as (
    select tercero_id, moneda from f2 union select tercero_id, moneda from cob
  )
  select x.tercero_id, t.nombre, x.moneda, coalesce(f2.pendiente, 0), coalesce(f2.vencido, 0), coalesce(cob.a_favor, 0),
         coalesce(cob.cartera, 0), cr.limite, cr.moneda, cr.plazo_dias, coalesce(f2.abiertas, 0), f2.proxima
    from todo x join public.terceros t on t.id = x.tercero_id
    left join f2 on f2.tercero_id = x.tercero_id and f2.moneda = x.moneda
    left join cob on cob.tercero_id = x.tercero_id and cob.moneda = x.moneda
    left join public.erp_credito cr on cr.tercero_id = x.tercero_id
   where public.erp_ve_ventas()
   order by coalesce(f2.vencido, 0) desc, coalesce(f2.pendiente, 0) desc, t.nombre
$$;

-- Estado de cuenta: facturas (+), notas de crédito y cobros confirmados (−), con saldo acumulado por moneda.
create function public.erp_estado_cuenta(p_tercero uuid)
returns table (fecha date, tipo text, documento text, detalle text, moneda text, cargo numeric, abono numeric, saldo numeric)
language sql stable security definer set search_path = public as $$
  with mov as (
    select f.fecha, 'factura' tipo, f.numero documento, coalesce(f.sacos || ' sacos · ', '') || f.kg || ' kg' detalle, f.moneda,
           f.total cargo, 0::numeric abono, f.registrado_en orden
      from public.erp_facturas f where f.tercero_id = p_tercero and f.estado = 'emitida'
    union all
    select n.fecha, 'nota_credito', 'NC-' || n.numero, n.motivo, n.moneda, 0, n.monto, n.decidido_en
      from public.erp_notas_credito n where n.tercero_id = p_tercero and n.estado = 'aprobada'
    union all
    select k.fecha, k.tipo, 'C-' || k.numero, k.medio || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, 0, k.importe, k.confirmado_en
      from public.erp_cobros k where k.tercero_id = p_tercero and k.estado = 'confirmado'
  )
  select fecha, tipo, documento, detalle, moneda, cargo, abono,
         sum(cargo - abono) over (partition by moneda order by fecha, orden rows unbounded preceding)
    from mov where public.erp_ve_ventas()
   order by moneda, fecha, orden
$$;

create function public.erp_cheques_cartera()
returns table (id uuid, numero bigint, cliente text, cheque_numero text, cheque_banco text, cheque_fecha date, moneda text, importe numeric,
               cuenta text, puedo_confirmar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, t.nombre, k.cheque_numero, k.cheque_banco, k.cheque_fecha, k.moneda, k.importe,
         (select cb.banco || coalesce(' · ' || cb.ultimos4, '') from public.cuentas_bancarias cb where cb.id = k.cuenta_id),
         public.erp_confirma_cobro(k.registrado_por)
    from public.erp_cobros k join public.terceros t on t.id = k.tercero_id
   where public.erp_acceso() and k.estado = 'en_cartera'
   order by k.cheque_fecha, k.numero
$$;

-- Diferencia de cambio en Bs (ganancia > 0, pérdida < 0) de los cobros en dólares aplicados en el periodo.
create function public.erp_dif_cambio(p_desde date, p_hasta date)
returns table (fecha date, cliente text, factura text, cobro bigint, monto_usd numeric, tc_factura numeric, tc_cobro numeric, dif_bs numeric)
language sql stable security definer set search_path = public as $$
  select a.fecha, t.nombre, f.numero, k.numero, a.monto, f.tc, k.tc, a.dif_cambio_bs
    from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id
    join public.erp_cobros k on k.id = a.cobro_id join public.terceros t on t.id = f.tercero_id
   where public.erp_acceso() and a.activa and f.moneda = 'USD' and a.fecha between p_desde and p_hasta and a.dif_cambio_bs <> 0
   order by a.fecha
$$;

-- Camiones de planta para el control antes de despachar (los que esperan salir y los que salieron en los últimos días).
create function public.erp_despachos_control(p_dias integer default 7)
returns table (asignacion_id uuid, placa text, mision text, cliente text, etapa text, fecha timestamptz, control jsonb,
               autorizaciones text)
language sql stable security definer set search_path = public as $$
  select a.id, ve.placa, m.codigo, t.nombre, a.etapa::text, coalesce(a.fin_carga, a.inicio_carga, a.creado_en),
         public.erp__control(a.id),
         (select string_agg(d.tipo || ': ' || d.motivo || ' (' || coalesce(u.nombre, '?') || ')', ' · ' order by d.autorizado_en)
            from public.erp_despacho_autorizaciones d left join public.usuarios u on u.id = d.autorizado_por where d.asignacion_id = a.id)
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
   where (public.erp_acceso() or public.erp_autoriza_peso() or public.tiene_perfil('logistica') or public.tiene_perfil('almacen'))
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
     and (a.etapa = 'programado' or coalesce(a.fin_carga, a.creado_en) >= now() - make_interval(days => greatest(coalesce(p_dias, 7), 1)))
     and exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
   order by a.etapa <> 'programado', 6 desc
$$;

-- Reporte mensual de báscula: sobrante (+) o faltante (−) por camión contra sacos × peso + sacos vacíos.
create function public.erp_bascula_mensual(p_mes date)
returns table (asignacion_id uuid, fecha date, placa text, cliente text, sacos integer, esperado_kg numeric, neto_kg numeric,
               diferencia_kg numeric, fuera_margen boolean, autorizacion text)
language sql stable security definer set search_path = public as $$
  select a.id, (coalesce(a.fin_carga, a.creado_en) at time zone 'America/La_Paz')::date, ve.placa, t.nombre,
         (j->>'sacos')::integer, (j->>'esperado_kg')::numeric, (j->>'neto_kg')::numeric, (j->>'diferencia_kg')::numeric,
         (j->>'peso_requiere')::boolean,
         (select string_agg(coalesce(d.accion || ': ', '') || d.motivo, ' · ') from public.erp_despacho_autorizaciones d
           where d.asignacion_id = a.id and d.tipo = 'peso')
    from public.asignaciones a join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
    cross join lateral (select public.erp__control(a.id) j) x
   where (public.erp_acceso() or public.erp_autoriza_peso())
     and coalesce(a.tramo, 1) = 1 and a.etapa not in ('programado', 'cancelado') and (j->>'pesado')::boolean and j->>'sacos' is not null
     and (coalesce(a.fin_carga, a.creado_en) at time zone 'America/La_Paz')::date
         between date_trunc('month', p_mes)::date and (date_trunc('month', p_mes) + interval '1 month - 1 day')::date
   order by 2, 3
$$;

-- Bandeja de firmas de ventas y cobros (mismas columnas que erp_pendientes de la fase 1).
create function public.erp_pendientes_ventas()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric, registrado_por text,
               registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'venta', v.id, v.numero, t.nombre,
           'Exportación · ' || v.documento || coalesce(' ' || v.referencia, '') || ' · ' || v.incoterm || ' · ' || coalesce(v.toneladas || ' t', '')
             || ' a ' || v.precio_t || '/t', v.moneda, round(coalesce(v.toneladas, 0) * v.precio_t, 2), u.nombre, v.registrado_en,
           'Gerente General', public.erp_es_gg()
      from public.erp_ventas v join public.terceros t on t.id = v.tercero_id left join public.usuarios u on u.id = v.registrado_por
     where v.estado = 'registrada'
    union all
    select 'cobro', k.id, k.numero, t.nombre,
           initcap(k.tipo) || ' · ' || k.medio || case when k.medio = 'cheque' then ' (cobrar el ' || to_char(k.cheque_fecha, 'DD/MM') || ')' else '' end
             || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, k.importe, u.nombre, k.registrado_en,
           case when public.erp_cargo_de(k.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           public.erp_confirma_cobro(k.registrado_por)
      from public.erp_cobros k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado in ('registrado', 'en_cartera')
    union all
    select 'nota_credito', n.id, n.numero, t.nombre, 'Nota de crédito · factura ' || f.numero || ' · ' || n.motivo, n.moneda, n.monto,
           u.nombre, n.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
      left join public.usuarios u on u.id = n.registrado_por
     where n.estado = 'propuesta'
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

create function public.erp_yo_ventas() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ve', public.erp_ve_ventas(), 'vende', public.erp_vende(), 'factura', public.erp_registra(),
                            'gg', public.erp_es_gg(), 'confirma', coalesce(public.erp_cargo() in ('gerente_general', 'jefe_adm_financiero'), false),
                            'autoriza_peso', public.erp_autoriza_peso(), 'control_activo', public.erp_control_despacho_activo())
$$;

-- 14. Seguridad: lectura con acceso al ERP (ventas también Comercial); nadie escribe directo en las tablas. -----------------
do $$
declare
  t text;
begin
  foreach t in array array['erp_ventas', 'erp_credito', 'erp_facturas', 'erp_factura_camiones', 'erp_cobros', 'erp_cobro_aplicaciones',
                           'erp_notas_credito', 'erp_despacho_autorizaciones'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (%s)', t || '_leer', t,
                   case when t in ('erp_ventas', 'erp_facturas', 'erp_cobros', 'erp_notas_credito') then 'public.erp_ve_ventas()'
                        else 'public.erp_acceso()' end);
  end loop;
end $$;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname like 'erp\_%' loop
    execute format('revoke all on function %s from public, anon', r.f);
    if r.proname like 'erp\_\_%' then
      execute format('revoke all on function %s from authenticated', r.f);
    else
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;
