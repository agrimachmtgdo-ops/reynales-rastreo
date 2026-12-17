-- Venta local · VL1 · Base de datos (plan y diseño aprobados por Ronald el 17-dic-2026, «Proceso de venta local — versión 1»).
--
-- La venta en Bolivia tiene su propio documento, la NOTA DE VENTA, distinta de la exportación:
--   · Numeración y caja propias por planta (NV-YAC-000143). Precio de lista en Bs por saco, por planta, sin IVA, con vigencia.
--   · Dos modalidades: retiro en planta (sin misión) o entrega en destino. Contado o crédito a 15 o 30 días.
--   · El vendedor descuenta hasta el 5 % (parámetro vl_descuento_max); más que eso espera a gerencia. El crédito solo con
--     límite fijado (ERP · erp_credito, en Bs): si pasa el límite o el cliente tiene deuda vencida, espera a gerencia.
--     Nadie aprueba lo que registró. El cliente ocasional se registra con nombre y NIT o CI obligatorios y paga al contado.
--   · Contado: cobra la contadora (efectivo a la caja de ventas de la planta; QR o transferencia a una cuenta de banco en Bs).
--     Decisión de Ronald: ese cobro NO espera la confirmación del Gerente General; el control es el cierre de caja del día.
--   · La nota entra al ERP Ventas como documento por cobrar (erp_facturas con nota_venta_id, sin venta ni camión), así el
--     estado de cuenta, la cartera y la posición del ERP la ven. La factura con IVA, si el cliente la pide, se emite en otro
--     sistema: aquí solo se anota su número.
--   · Almacén carga por lote (sale del inventario con un movimiento «carga» ligado a la nota) y portería deja salir con placa
--     y conductor. Devolución aprobada por gerencia: los sacos vuelven al lote y la deuda baja con una nota de crédito.
-- No cambia ni borra datos: agrega tablas, dos columnas (erp_facturas.nota_venta_id, movimientos_lote.nota_venta_id),
-- funciones y un parámetro. Reversión: supabase/revertir/20280328000100_venta_local_vl1.sql

-- 0. Parámetro --------------------------------------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values ('vl_descuento_max', '5'::jsonb) on conflict (clave) do nothing;

-- 1. Quién hace qué ---------------------------------------------------------------------------------------------------
create function public.vl_vende() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_vende()
$$;
create function public.vl_cobra() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('contadora', 'jefe_adm_financiero', 'gerente_general'), false) or public.es_administrador()
$$;
create function public.vl_aprueba() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_es_gg() or public.tiene_perfil('gerencia') or public.es_administrador()
$$;
create function public.vl_carga() returns boolean
language sql stable security definer set search_path = public as $$
  select public.puede_cargar()
$$;
create function public.vl_porteria() returns boolean
language sql stable security definer set search_path = public as $$
  select public.puede_cargar() or public.tiene_perfil('porteria') or public.tiene_perfil('logistica')
$$;
create function public.vl_configura() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_paga() or public.es_administrador()
$$;
create function public.vl_fija_precios() returns boolean
language sql stable security definer set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia') or public.erp_es_gg()
$$;
create function public.vl_ve() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_ve_ventas() or public.vl_cobra() or public.vl_aprueba()
$$;

-- 2. Plantas: numeración y caja de ventas ------------------------------------------------------------------------------
create table public.vl_plantas (
  unidad_id      uuid primary key references public.unidades_negocio (id) on delete restrict,
  prefijo        text not null unique check (prefijo ~ '^[A-Z]{2,5}$'),
  siguiente      bigint not null default 1 check (siguiente >= 1),
  caja_id        uuid references public.cuentas_bancarias (id) on delete restrict,
  activa         boolean not null default true,
  actualizado_por uuid references public.usuarios (id) on delete set null,
  actualizado_en timestamptz not null default now()
);
comment on table public.vl_plantas is 'Venta local: cada planta vende con su numeración (NV-<prefijo>-000001) y su caja de ventas.';

insert into public.vl_plantas (unidad_id, prefijo)
select u.id, upper(left(translate(u.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), 3))
  from public.unidades_negocio u
 where upper(left(translate(u.nombre, 'áéíóúÁÉÍÓÚñÑ', 'aeiouAEIOUnN'), 3)) ~ '^[A-Z]{3}$'
on conflict do nothing;

-- 3. Lista de precios en Bs por saco ----------------------------------------------------------------------------------
create table public.vl_precios (
  id             uuid primary key default gen_random_uuid(),
  unidad_id      uuid not null references public.unidades_negocio (id) on delete restrict,
  producto_id    uuid not null references public.productos (id) on delete restrict,
  precio_saco    numeric(12, 2) not null check (precio_saco > 0),
  vigente_desde  date not null,
  vigente_hasta  date,
  creado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  creado_en      timestamptz not null default now(),
  constraint vl_precios_fechas check (vigente_hasta is null or vigente_hasta >= vigente_desde),
  unique (unidad_id, producto_id, vigente_desde)
);
comment on table public.vl_precios is 'Venta local: precio de lista en Bs por saco (o big bag), por planta y producto, sin IVA, con vigencia.';

-- 4. Notas de venta ---------------------------------------------------------------------------------------------------
create table public.vl_notas (
  id             uuid primary key default gen_random_uuid(),
  unidad_id      uuid not null references public.unidades_negocio (id) on delete restrict,
  numero         bigint not null,
  codigo         text not null unique,
  fecha          date not null,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  ocasional      boolean not null default false,
  modalidad      text not null check (modalidad in ('retiro', 'entrega')),
  destino        text check (destino is null or length(btrim(destino)) between 3 and 200),
  fecha_entrega  date,
  flete_bs       numeric(12, 2) check (flete_bs is null or flete_bs >= 0),
  placa          text check (placa is null or length(btrim(placa)) between 3 and 20),
  conductor      text check (conductor is null or length(btrim(conductor)) between 3 and 80),
  forma_pago     text not null check (forma_pago in ('contado', 'credito')),
  plazo_dias     integer not null default 0 check (plazo_dias in (0, 15, 30)),
  factura_numero text check (factura_numero is null or length(btrim(factura_numero)) between 1 and 40),
  nota           text check (nota is null or length(nota) <= 500),
  total_lista    numeric(14, 2) not null check (total_lista > 0),
  total          numeric(14, 2) not null check (total > 0),
  descuento_max_pct numeric(6, 2) not null default 0,
  razones        text[] not null default '{}',
  estado         text not null check (estado in ('por_aprobar', 'por_cobrar', 'lista', 'cargada', 'salio', 'rechazada', 'anulada')),
  motivo         text,
  factura_id     uuid references public.erp_facturas (id) on delete restrict,
  cobro_id       uuid references public.erp_cobros (id) on delete restrict,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  decidido_por   uuid references public.usuarios (id) on delete set null,
  decidido_en    timestamptz,
  cobrado_por    uuid references public.usuarios (id) on delete set null,
  cobrado_en     timestamptz,
  cargada_por    uuid references public.usuarios (id) on delete set null,
  cargada_en     timestamptz,
  salida_por     uuid references public.usuarios (id) on delete set null,
  salida_en      timestamptz,
  anulada_por    uuid references public.usuarios (id) on delete set null,
  anulada_en     timestamptz,
  unique (unidad_id, numero),
  constraint vl_notas_plazo check ((forma_pago = 'contado') = (plazo_dias = 0)),
  constraint vl_notas_ocasional check (not ocasional or forma_pago = 'contado'),
  constraint vl_notas_destino check (modalidad = 'retiro' or destino is not null)
);
comment on table public.vl_notas is 'Venta local: nota de venta (documento propio de la venta en Bolivia). Entra al ERP como documento por cobrar.';
create index vl_notas_planta_fecha on public.vl_notas (unidad_id, fecha desc);
create index vl_notas_estado on public.vl_notas (estado) where estado in ('por_aprobar', 'por_cobrar', 'lista', 'cargada');
create index vl_notas_tercero on public.vl_notas (tercero_id);

create table public.vl_lineas (
  id             uuid primary key default gen_random_uuid(),
  nota_id        uuid not null references public.vl_notas (id) on delete restrict,
  orden          smallint not null,
  producto_id    uuid not null references public.productos (id) on delete restrict,
  presentacion   text not null check (presentacion in ('saco_50', 'saco_40', 'big_bag_1200')),
  kg_unidad      numeric(8, 2) not null check (kg_unidad > 0),
  sacos          integer not null check (sacos > 0 and sacos <= 100000),
  precio_lista   numeric(12, 2) not null check (precio_lista > 0),
  precio         numeric(12, 2) not null check (precio > 0),
  descuento_pct  numeric(6, 2) not null check (descuento_pct >= 0),
  importe        numeric(14, 2) not null check (importe > 0),
  unique (nota_id, orden)
);
create index vl_lineas_nota on public.vl_lineas (nota_id);

-- Lo que almacén subió de cada lote (la salida del inventario es el movimiento «carga» ligado a la nota).
create table public.vl_cargas (
  id             uuid primary key default gen_random_uuid(),
  nota_id        uuid not null references public.vl_notas (id) on delete restrict,
  linea_id       uuid not null references public.vl_lineas (id) on delete restrict,
  lote_id        uuid not null references public.lotes_producidos (id) on delete restrict,
  sacos          integer not null check (sacos > 0),
  kg             numeric(12, 2) not null check (kg > 0),
  devuelta       boolean not null default false,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now()
);
create index vl_cargas_nota on public.vl_cargas (nota_id);

-- Devolución después de la salida: la aprueba gerencia; los sacos vuelven al lote y la deuda baja con nota de crédito.
create table public.vl_devoluciones (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  nota_id        uuid not null references public.vl_notas (id) on delete restrict,
  detalle        jsonb not null,
  sacos          integer not null check (sacos > 0),
  monto          numeric(14, 2) not null check (monto > 0),
  motivo         text not null check (length(btrim(motivo)) between 3 and 300),
  estado         text not null default 'propuesta' check (estado in ('propuesta', 'aprobada', 'rechazada')),
  nota_credito_id uuid references public.erp_notas_credito (id) on delete restrict,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  decidido_por   uuid references public.usuarios (id) on delete set null,
  decidido_en    timestamptz,
  motivo_decision text
);
create index vl_devoluciones_nota on public.vl_devoluciones (nota_id);

-- Cierre de la caja de ventas del día (lo hace la contadora): efectivo según las notas frente a lo contado.
create table public.vl_cierres_caja (
  id               uuid primary key default gen_random_uuid(),
  unidad_id        uuid not null references public.unidades_negocio (id) on delete restrict,
  fecha            date not null,
  efectivo_sistema numeric(14, 2) not null,
  contado          numeric(14, 2) not null check (contado >= 0),
  diferencia       numeric(14, 2) generated always as (contado - efectivo_sistema) stored,
  motivo           text,
  estado           text not null check (estado in ('cuadra', 'con_diferencia')),
  cerrado_por      uuid references public.usuarios (id) on delete set null default auth.uid(),
  cerrado_en       timestamptz not null default now(),
  unique (unidad_id, fecha)
);

-- 5. Enlaces con el ERP y el inventario -------------------------------------------------------------------------------
alter table public.erp_facturas add column nota_venta_id uuid references public.vl_notas (id) on delete restrict;
comment on column public.erp_facturas.nota_venta_id is 'Venta local: la nota de venta que originó este documento por cobrar (sin venta ni camión).';
alter table public.erp_facturas drop constraint erp_facturas_origen;
alter table public.erp_facturas add constraint erp_facturas_origen check (
  (inicial and venta_id is null and nota_venta_id is null and vence_fijo is not null)
  or (not inicial and nota_venta_id is not null and venta_id is null and kg is not null and precio_t is not null and vence_fijo is not null)
  or (not inicial and nota_venta_id is null and venta_id is not null and kg is not null and precio_t is not null));
create unique index erp_facturas_nota_venta on public.erp_facturas (nota_venta_id) where nota_venta_id is not null and estado = 'emitida';

alter table public.movimientos_lote add column nota_venta_id uuid references public.vl_notas (id) on delete restrict;
comment on column public.movimientos_lote.nota_venta_id is 'Venta local: carga o devolución de sacos de una nota de venta (sin camión de misión).';
create index movimientos_lote_nota_venta on public.movimientos_lote (nota_venta_id) where nota_venta_id is not null;

-- 6. Cálculos internos ------------------------------------------------------------------------------------------------
create function public.vl__precio(p_unidad uuid, p_producto uuid, p_fecha date) returns numeric
language sql stable security definer set search_path = public as $$
  select precio_saco from public.vl_precios
   where unidad_id = p_unidad and producto_id = p_producto and vigente_desde <= p_fecha
     and (vigente_hasta is null or vigente_hasta >= p_fecha)
   order by vigente_desde desc limit 1
$$;

-- Situación de crédito del cliente en Bs (deuda abierta y vencida en el ERP) frente a su límite.
create function public.vl__credito(p_tercero uuid, p_monto numeric) returns jsonb
language sql stable security definer set search_path = public as $$
  with c as (select limite, plazo_dias from public.erp_credito where tercero_id = p_tercero and moneda = 'BOB'),
       d as (select coalesce(sum(public.erp__saldo_factura(f.id)), 0) deuda,
                    coalesce(sum(public.erp__saldo_factura(f.id)) filter (where public.erp__vence(f.id) < public.erp__hoy()), 0) vencido
               from public.erp_facturas f where f.tercero_id = p_tercero and f.moneda = 'BOB' and f.estado = 'emitida')
  select jsonb_build_object('limite', (select limite from c), 'plazo_dias', (select plazo_dias from c),
                            'deuda', d.deuda, 'vencido', d.vencido,
                            'libre', (select limite from c) - d.deuda,
                            'ok', coalesce((select limite from c) is not null and d.vencido <= 0.009
                                           and d.deuda + coalesce(p_monto, 0) <= (select limite from c) + 0.009, false))
    from d
$$;

-- El documento por cobrar de la nota en el ERP (en Bs; vence en la fecha de la nota + plazo).
create function public.vl__facturar(p_nota uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  v_kg numeric;
  v_sacos integer;
  v_peso numeric;
  v_id uuid;
begin
  select * into n from public.vl_notas where id = p_nota for update;
  if n.factura_id is not null then return n.factura_id; end if;
  select sum(sacos * kg_unidad), sum(sacos), case when count(distinct kg_unidad) = 1 then max(kg_unidad) end
    into v_kg, v_sacos, v_peso from public.vl_lineas where nota_id = p_nota;
  insert into public.erp_facturas (numero, venta_id, nota_venta_id, tercero_id, fecha, moneda, tc, sacos, peso_saco_kg, kg, precio_t,
                                   importe, flete, vence_fijo, registrado_por)
  values (n.codigo, null, n.id, n.tercero_id, n.fecha, 'BOB', 1, v_sacos, v_peso, v_kg, round(n.total / v_kg * 1000, 2),
          n.total, 0, n.fecha + n.plazo_dias, auth.uid())
  returning id into v_id;
  update public.vl_notas set factura_id = v_id where id = p_nota;
  return v_id;
end $$;

-- 7. Configuración: plantas y precios -------------------------------------------------------------------------------
-- p: {prefijo?, siguiente?, caja_id?, activa?}
create function public.vl_planta_guardar(p_unidad uuid, p jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  v public.vl_plantas;
  v_max bigint;
  v_caja uuid := nullif(p ->> 'caja_id', '')::uuid;
begin
  if not public.vl_configura() then raise exception 'La numeración y la caja de ventas las configura el Gerente General, el Jefe administrativo financiero o el administrador.'; end if;
  if not exists (select 1 from public.unidades_negocio where id = p_unidad) then raise exception 'Elija la planta.'; end if;
  if not exists (select 1 from public.vl_plantas where unidad_id = p_unidad) then
    if coalesce(upper(btrim(p ->> 'prefijo')), '') !~ '^[A-Z]{2,5}$' then raise exception 'Escriba el prefijo de la planta (2 a 5 letras).'; end if;
    insert into public.vl_plantas (unidad_id, prefijo) values (p_unidad, upper(btrim(p ->> 'prefijo')));
  end if;
  select * into v from public.vl_plantas where unidad_id = p_unidad for update;
  select coalesce(max(numero), 0) into v_max from public.vl_notas where unidad_id = p_unidad;
  if p ? 'siguiente' and (p ->> 'siguiente')::bigint <= v_max then
    raise exception 'La numeración ya llegó a %: el siguiente número debe ser mayor.', v_max;
  end if;
  if v_caja is not null and not exists (select 1 from public.cuentas_bancarias where id = v_caja and clase = 'caja' and moneda = 'BOB' and activa and fondo_fijo is null) then
    raise exception 'La caja de ventas debe ser una caja en bolivianos, activa y que no sea caja chica.';
  end if;
  if v_caja is not null and exists (select 1 from public.vl_plantas where caja_id = v_caja and unidad_id <> p_unidad) then
    raise exception 'Esa caja ya es la caja de ventas de otra planta.';
  end if;
  update public.vl_plantas set
    prefijo = coalesce(nullif(upper(btrim(p ->> 'prefijo')), ''), v.prefijo),
    siguiente = coalesce(nullif(p ->> 'siguiente', '')::bigint, v.siguiente),
    caja_id = case when p ? 'caja_id' then v_caja else v.caja_id end,
    activa = coalesce((p ->> 'activa')::boolean, v.activa),
    actualizado_por = auth.uid(), actualizado_en = now()
   where unidad_id = p_unidad;
  if exists (select 1 from public.vl_notas where unidad_id = p_unidad)
     and (select prefijo from public.vl_plantas where unidad_id = p_unidad) <> v.prefijo then
    raise exception 'La planta ya tiene notas con el prefijo %: no se cambia.', v.prefijo;
  end if;
end $$;

create function public.vl_plantas_lista()
returns table (unidad_id uuid, planta text, prefijo text, siguiente bigint, proximo text, caja_id uuid, caja text, activa boolean)
language sql stable security definer set search_path = public as $$
  select p.unidad_id, u.nombre, p.prefijo, p.siguiente, 'NV-' || p.prefijo || '-' || lpad(p.siguiente::text, 6, '0'),
         p.caja_id, c.banco, p.activa
    from public.vl_plantas p join public.unidades_negocio u on u.id = p.unidad_id
    left join public.cuentas_bancarias c on c.id = p.caja_id
   where auth.uid() is not null
   order by u.orden nulls last, u.nombre
$$;

-- Fija el precio desde una fecha (hoy o después): cierra el anterior el día antes.
create function public.vl_precio_fijar(p_unidad uuid, p_producto uuid, p_precio numeric, p_desde date) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_desde date := coalesce(p_desde, public.erp__hoy());
  v_id uuid;
begin
  if not public.vl_fija_precios() then raise exception 'Los precios de venta local los fija gerencia o el administrador.'; end if;
  if not exists (select 1 from public.vl_plantas where unidad_id = p_unidad) then raise exception 'Elija la planta.'; end if;
  if not exists (select 1 from public.productos where id = p_producto and activo) then raise exception 'Elija un producto activo.'; end if;
  if p_precio is null or p_precio <= 0 then raise exception 'Escriba el precio por saco en Bs.'; end if;
  if v_desde < public.erp__hoy() then raise exception 'El precio rige desde hoy o una fecha futura (no hacia atrás).'; end if;
  perform 1 from public.vl_precios where unidad_id = p_unidad and producto_id = p_producto for update;
  delete from public.vl_precios where unidad_id = p_unidad and producto_id = p_producto and vigente_desde >= v_desde;
  update public.vl_precios set vigente_hasta = v_desde - 1
   where unidad_id = p_unidad and producto_id = p_producto and (vigente_hasta is null or vigente_hasta >= v_desde);
  insert into public.vl_precios (unidad_id, producto_id, precio_saco, vigente_desde)
  values (p_unidad, p_producto, round(p_precio, 2), v_desde) returning id into v_id;
  return v_id;
end $$;

create function public.vl_precios_lista(p_unidad uuid, p_fecha date default null)
returns table (producto_id uuid, producto text, presentacion text, precio_saco numeric, vigente_desde date, proximo numeric, proximo_desde date)
language sql stable security definer set search_path = public as $$
  select pr.id, pr.nombre, pr.presentacion,
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde <= coalesce(p_fecha, public.erp__hoy()) and (v.vigente_hasta is null or v.vigente_hasta >= coalesce(p_fecha, public.erp__hoy()))
           order by v.vigente_desde desc limit 1),
         (select v.precio_saco from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1),
         (select v.vigente_desde from public.vl_precios v where v.unidad_id = p_unidad and v.producto_id = pr.id
             and v.vigente_desde > coalesce(p_fecha, public.erp__hoy()) order by v.vigente_desde limit 1)
    from public.productos pr
   where pr.activo and pr.presentacion in ('saco_50', 'saco_40', 'big_bag_1200') and public.vl_ve()
   order by pr.nombre
$$;

-- 8. Registrar la nota ------------------------------------------------------------------------------------------------
-- p: {unidad_id, tercero_id | ocasional: {nombre, documento, tipo_documento?, telefono?}, modalidad, destino?, fecha_entrega?,
--     flete_bs?, placa?, conductor?, forma_pago, plazo_dias?, factura_numero?, nota?, lineas: [{producto_id, sacos, precio}]}
create function public.vl_nota_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_unidad uuid := nullif(p ->> 'unidad_id', '')::uuid;
  v_tercero uuid := nullif(p ->> 'tercero_id', '')::uuid;
  v_ocasional boolean := false;
  v_forma text := coalesce(nullif(p ->> 'forma_pago', ''), 'contado');
  v_plazo integer := coalesce(nullif(p ->> 'plazo_dias', '')::integer, 0);
  v_modalidad text := coalesce(nullif(p ->> 'modalidad', ''), 'retiro');
  v_hoy date := public.erp__hoy();
  v_planta public.vl_plantas;
  v_doc text;
  v_l jsonb;
  v_prod public.productos;
  v_lista numeric;
  v_precio numeric;
  v_sacos integer;
  v_total numeric := 0;
  v_total_lista numeric := 0;
  v_desc numeric;
  v_desc_max numeric := 0;
  v_razones text[] := '{}';
  v_credito jsonb;
  v_id uuid := gen_random_uuid();
  v_orden integer := 0;
  v_estado text;
begin
  if not public.vl_vende() then raise exception 'Las notas de venta las registra el vendedor (Comercial) o administración.'; end if;
  select * into v_planta from public.vl_plantas where unidad_id = v_unidad for update;
  if not found then raise exception 'Elija la planta que vende.'; end if;
  if not v_planta.activa then raise exception 'La planta no está habilitada para venta local.'; end if;
  if v_modalidad not in ('retiro', 'entrega') then raise exception 'Elija retiro en planta o entrega en destino.'; end if;
  if v_modalidad = 'entrega' and coalesce(length(btrim(p ->> 'destino')), 0) < 3 then raise exception 'Escriba el destino de la entrega.'; end if;
  if v_forma not in ('contado', 'credito') then raise exception 'Elija contado o crédito.'; end if;

  -- Cliente: registrado o, si es ocasional, se registra con nombre y NIT o CI (o se usa el que ya tiene ese documento).
  if p ? 'ocasional' and jsonb_typeof(p -> 'ocasional') = 'object' then
    v_ocasional := true;
    v_doc := nullif(btrim(p -> 'ocasional' ->> 'documento'), '');
    if coalesce(length(btrim(p -> 'ocasional' ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre del cliente.'; end if;
    if v_doc is null then raise exception 'El NIT o CI del cliente es obligatorio.'; end if;
    if public.documento_normalizado(v_doc) is null then raise exception 'El documento «%» no es válido.', v_doc; end if;
    select id into v_tercero from public.terceros
     where documento_norm = public.documento_normalizado(v_doc) and activo and fusionado_en is null limit 1;
    if v_tercero is null then
      insert into public.terceros (nombre, documento, tipo_documento, pais, telefono)
      values (btrim(p -> 'ocasional' ->> 'nombre'), v_doc,
              coalesce(nullif(p -> 'ocasional' ->> 'tipo_documento', ''), 'ci'), 'BO',
              nullif(btrim(p -> 'ocasional' ->> 'telefono'), ''))
      returning id into v_tercero;
    end if;
    insert into public.erp_tercero_roles (tercero_id, rol) values (v_tercero, 'cliente') on conflict do nothing;
    if v_forma = 'credito' then raise exception 'El cliente ocasional paga al contado.'; end if;
  elsif v_tercero is null or not exists (select 1 from public.terceros where id = v_tercero and activo and fusionado_en is null) then
    raise exception 'Elija el cliente (o regístrelo como cliente ocasional).';
  end if;

  if v_forma = 'contado' then
    v_plazo := 0;
  elsif v_plazo not in (15, 30) then
    raise exception 'El crédito es a 15 o 30 días.';
  end if;

  if jsonb_typeof(p -> 'lineas') <> 'array' or jsonb_array_length(p -> 'lineas') = 0 then raise exception 'Agregue al menos un producto.'; end if;
  if jsonb_array_length(p -> 'lineas') > 10 then raise exception 'Una nota lleva hasta 10 productos.'; end if;

  insert into public.vl_notas (id, unidad_id, numero, codigo, fecha, tercero_id, ocasional, modalidad, destino, fecha_entrega, flete_bs,
                               placa, conductor, forma_pago, plazo_dias, factura_numero, nota, total_lista, total, estado)
  values (v_id, v_unidad, v_planta.siguiente, 'NV-' || v_planta.prefijo || '-' || lpad(v_planta.siguiente::text, 6, '0'), v_hoy,
          v_tercero, v_ocasional, v_modalidad, nullif(btrim(p ->> 'destino'), ''), nullif(p ->> 'fecha_entrega', '')::date,
          nullif(p ->> 'flete_bs', '')::numeric, nullif(upper(btrim(p ->> 'placa')), ''), nullif(btrim(p ->> 'conductor'), ''),
          v_forma, v_plazo, nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), 1, 1, 'por_cobrar');
  update public.vl_plantas set siguiente = siguiente + 1 where unidad_id = v_unidad;

  for v_l in select * from jsonb_array_elements(p -> 'lineas') loop
    v_orden := v_orden + 1;
    select * into v_prod from public.productos where id = nullif(v_l ->> 'producto_id', '')::uuid and activo;
    if not found then raise exception 'Producto % : elija un producto activo.', v_orden; end if;
    if v_prod.presentacion is null or v_prod.presentacion not in ('saco_50', 'saco_40', 'big_bag_1200') then
      raise exception '% no se vende por saco o big bag.', v_prod.nombre;
    end if;
    v_sacos := nullif(v_l ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos de %.', v_prod.nombre; end if;
    v_lista := public.vl__precio(v_unidad, v_prod.id, v_hoy);
    if v_lista is null then raise exception '% no tiene precio de lista en esta planta: pida a gerencia que lo cargue.', v_prod.nombre; end if;
    v_precio := round(coalesce(nullif(v_l ->> 'precio', '')::numeric, v_lista), 2);
    if v_precio <= 0 then raise exception 'El precio de % debe ser mayor a cero.', v_prod.nombre; end if;
    v_desc := case when v_precio < v_lista then round((v_lista - v_precio) / v_lista * 100, 2) else 0 end;
    v_desc_max := greatest(v_desc_max, v_desc);
    insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
    values (v_id, v_orden, v_prod.id, v_prod.presentacion, public.kg_por_unidad(v_prod.presentacion), v_sacos, v_lista, v_precio, v_desc,
            round(v_sacos * v_precio, 2));
    v_total := v_total + round(v_sacos * v_precio, 2);
    v_total_lista := v_total_lista + round(v_sacos * v_lista, 2);
  end loop;

  if v_desc_max > public.erp__param('vl_descuento_max', 5) then v_razones := array_append(v_razones, 'descuento'); end if;
  if v_forma = 'credito' then
    v_credito := public.vl__credito(v_tercero, v_total);
    if v_credito ->> 'limite' is null then
      raise exception 'Este cliente no tiene límite de crédito en Bs: la venta es al contado (o pida a gerencia que fije el límite).';
    end if;
    if not (v_credito ->> 'ok')::boolean then v_razones := array_append(v_razones, 'credito'); end if;
  end if;
  v_estado := case when cardinality(v_razones) > 0 then 'por_aprobar' when v_forma = 'contado' then 'por_cobrar' else 'lista' end;
  update public.vl_notas set total = v_total, total_lista = v_total_lista, descuento_max_pct = v_desc_max, razones = v_razones,
                             estado = v_estado
   where id = v_id;
  if v_estado = 'lista' then perform public.vl__facturar(v_id); end if;
  return v_id;
end $$;

-- Gerencia aprueba (o rechaza) el descuento mayor al permitido o el crédito fuera del límite. Nadie aprueba lo que registró.
create function public.vl_nota_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
begin
  if not public.vl_aprueba() then raise exception 'Esta nota la aprueba gerencia.'; end if;
  select * into n from public.vl_notas where id = p_id for update;
  if not found or n.estado <> 'por_aprobar' then raise exception 'La nota no espera aprobación.'; end if;
  if n.registrado_por = auth.uid() then raise exception 'Nadie aprueba la nota que registró.'; end if;
  if not p_aprobar and coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
  update public.vl_notas set
    estado = case when not p_aprobar then 'rechazada' when forma_pago = 'contado' then 'por_cobrar' else 'lista' end,
    motivo = nullif(btrim(p_motivo), ''), decidido_por = auth.uid(), decidido_en = now()
   where id = p_id;
  if p_aprobar and n.forma_pago = 'credito' then perform public.vl__facturar(p_id); end if;
end $$;

-- 9. Cobro al contado (la contadora): queda confirmado y descarga la nota; libera la carga. -------------------------------
-- p: {medio: efectivo|qr|transferencia, cuenta_id? (QR o transferencia: banco en Bs), referencia? (n.º de operación)}
create function public.vl_cobrar(p_nota uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  v_medio text := coalesce(nullif(p ->> 'medio', ''), 'efectivo');
  v_cuenta uuid := nullif(p ->> 'cuenta_id', '')::uuid;
  v_ref text := nullif(btrim(p ->> 'referencia'), '');
  v_factura uuid;
  v_cobro uuid;
begin
  if not public.vl_cobra() then raise exception 'El cobro de la venta local lo registra la contadora.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.forma_pago <> 'contado' then raise exception 'La nota es a crédito: se cobra en Cobros del ERP, como cualquier deuda.'; end if;
  if n.estado = 'por_aprobar' then raise exception 'La nota espera la aprobación de gerencia.'; end if;
  if n.estado <> 'por_cobrar' then raise exception 'La nota ya no está por cobrar.'; end if;
  if v_medio = 'efectivo' then
    select caja_id into v_cuenta from public.vl_plantas where unidad_id = n.unidad_id;
    if v_cuenta is null then raise exception 'La planta no tiene caja de ventas: configúrela antes de cobrar en efectivo.'; end if;
  elsif v_medio in ('qr', 'transferencia') then
    if v_cuenta is null or not exists (select 1 from public.cuentas_bancarias where id = v_cuenta and clase = 'banco' and moneda = 'BOB' and activa) then
      raise exception 'Elija la cuenta de banco en bolivianos donde entró el dinero.';
    end if;
    if v_ref is null then raise exception 'Escriba el número de operación del comprobante.'; end if;
  else
    raise exception 'El cobro es en efectivo, QR o transferencia.';
  end if;
  v_factura := public.vl__facturar(p_nota);
  insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, comision, medio, cuenta_id, referencia, estado,
                                 registrado_por, confirmado_por, confirmado_en)
  values ('cobro', n.tercero_id, public.erp__hoy(), 'BOB', 1, n.total, 0, v_medio, v_cuenta,
          coalesce(v_ref, n.codigo), 'confirmado', auth.uid(), auth.uid(), now())
  returning id into v_cobro;
  perform public.erp__aplicar(v_cobro, v_factura, n.total);
  update public.vl_notas set estado = 'lista', cobro_id = v_cobro, cobrado_por = auth.uid(), cobrado_en = now() where id = p_nota;
  return v_cobro;
end $$;

-- 10. Carga en almacén y salida por portería ---------------------------------------------------------------------------
-- p_cargas: [{linea_id, lote_id, sacos}] — toda la nota de una vez; cada producto debe quedar completo.
create function public.vl_cargar(p_nota uuid, p_cargas jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  c jsonb;
  v_li public.vl_lineas;
  l public.lotes_producidos;
  v_sacos integer;
  v_falta text;
begin
  if not public.vl_carga() then raise exception 'La carga la registra almacén o logística.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('por_cobrar', 'por_aprobar') then raise exception 'La nota todavía no está cobrada (o aprobada): no se carga.'; end if;
  if n.estado <> 'lista' then raise exception 'La nota no está esperando carga.'; end if;
  if jsonb_typeof(p_cargas) <> 'array' or jsonb_array_length(p_cargas) = 0 then raise exception 'Indique el lote y los sacos de cada producto.'; end if;
  for c in select * from jsonb_array_elements(p_cargas) loop
    select * into v_li from public.vl_lineas where id = nullif(c ->> 'linea_id', '')::uuid and nota_id = p_nota;
    if not found then raise exception 'Uno de los productos no es de esta nota.'; end if;
    select * into l from public.lotes_producidos where id = nullif(c ->> 'lote_id', '')::uuid for update;
    if not found then raise exception 'Elija el lote.'; end if;
    if l.producto_id <> v_li.producto_id or l.presentacion <> v_li.presentacion then raise exception 'El lote % es de otro producto o presentación.', l.codigo; end if;
    v_sacos := nullif(c ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos contados del lote %.', l.codigo; end if;
    if v_sacos > coalesce(l.saldo_unidades, 0) then raise exception 'Del lote % solo quedan % sacos.', l.codigo, coalesce(l.saldo_unidades, 0); end if;
    if public.lotes_bloquear_no_liberado() and (l.estado <> 'liberado' or (l.vence is not null and l.vence < public.erp__hoy())) then
      raise exception 'El lote % no está liberado o está vencido y el bloqueo está activo: no se carga.', l.codigo;
    end if;
    insert into public.vl_cargas (nota_id, linea_id, lote_id, sacos, kg) values (p_nota, v_li.id, l.id, v_sacos, v_sacos * v_li.kg_unidad);
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (l.id, 'carga', -v_sacos, -(v_sacos * v_li.kg_unidad), 'Venta local ' || n.codigo, p_nota, auth.uid());
  end loop;
  select string_agg(format('%s: %s de %s sacos', pr.nombre, coalesce(x.cargados, 0), li.sacos), '; ' order by li.orden) into v_falta
    from public.vl_lineas li join public.productos pr on pr.id = li.producto_id
    left join (select linea_id, sum(sacos) cargados from public.vl_cargas where nota_id = p_nota group by linea_id) x on x.linea_id = li.id
   where li.nota_id = p_nota and coalesce(x.cargados, 0) <> li.sacos;
  if v_falta is not null then raise exception 'Los sacos cargados no coinciden con la nota (%).', v_falta; end if;
  update public.vl_notas set estado = 'cargada', cargada_por = auth.uid(), cargada_en = now() where id = p_nota;
end $$;

create function public.vl_salida(p_nota uuid, p_placa text, p_conductor text) returns void
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
begin
  if not public.vl_porteria() then raise exception 'La salida la registra portería, almacén o logística.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado <> 'cargada' then
    raise exception '%', case when n.estado in ('por_cobrar', 'por_aprobar') then 'La nota no está pagada (o aprobada): no puede salir.'
                              when n.estado = 'lista' then 'La carga todavía no está lista en almacén.'
                              else 'La nota no está esperando salida.' end;
  end if;
  if coalesce(length(btrim(coalesce(p_placa, n.placa))), 0) < 3 then raise exception 'Escriba la placa del vehículo.'; end if;
  if coalesce(length(btrim(coalesce(p_conductor, n.conductor))), 0) < 3 then raise exception 'Escriba el nombre del conductor.'; end if;
  update public.vl_notas set placa = upper(btrim(coalesce(nullif(btrim(p_placa), ''), placa))),
                             conductor = btrim(coalesce(nullif(btrim(p_conductor), ''), conductor)),
                             estado = 'salio', salida_por = auth.uid(), salida_en = now()
   where id = p_nota;
end $$;

-- 11. Anular (antes de la salida) -------------------------------------------------------------------------------------
-- El vendedor anula su nota mientras no se cobró; después, solo gerencia. Los sacos cargados vuelven al lote y el
-- documento por cobrar se anula; si ya se cobró, el cobro queda a favor del cliente (se aplica a su otra deuda).
create function public.vl_nota_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  c record;
begin
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo.'; end if;
  select * into n from public.vl_notas where id = p_id for update;
  if not found then raise exception 'La nota no existe.'; end if;
  if n.estado in ('salio') then raise exception 'La mercadería ya salió: registre una devolución.'; end if;
  if n.estado in ('anulada', 'rechazada') then raise exception 'La nota ya está anulada o rechazada.'; end if;
  if not (public.vl_aprueba() or (n.registrado_por = auth.uid() and n.estado in ('por_aprobar', 'por_cobrar'))) then
    raise exception 'Una nota cobrada, a crédito o cargada la anula gerencia.';
  end if;
  for c in select * from public.vl_cargas where nota_id = p_id and not devuelta loop
    perform 1 from public.lotes_producidos where id = c.lote_id for update;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values (c.lote_id, 'devolucion', c.sacos, c.kg, 'Anulación ' || n.codigo, p_id, auth.uid());
    update public.vl_cargas set devuelta = true where id = c.id;
  end loop;
  if n.factura_id is not null then
    update public.erp_cobro_aplicaciones set activa = false, revertida_en = now() where factura_id = n.factura_id and activa;
    update public.erp_facturas set estado = 'anulada', motivo = 'Nota anulada: ' || btrim(p_motivo) where id = n.factura_id;
    perform public.erp__reaplicar(n.tercero_id, 'BOB');
  end if;
  update public.vl_notas set estado = 'anulada', motivo = btrim(p_motivo), anulada_por = auth.uid(), anulada_en = now() where id = p_id;
end $$;

-- 12. Devolución después de la salida ---------------------------------------------------------------------------------
-- p: {cargas: [{carga_id, sacos}], motivo}
create function public.vl_devolucion_registrar(p_nota uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  n public.vl_notas;
  c jsonb;
  k public.vl_cargas;
  v_sacos integer;
  v_ya integer;
  v_precio numeric;
  v_total_sacos integer := 0;
  v_monto numeric := 0;
  v_det jsonb := '[]'::jsonb;
  v_id uuid;
begin
  if not (public.vl_vende() or public.vl_cobra()) then raise exception 'La devolución la registra el vendedor o administración.'; end if;
  select * into n from public.vl_notas where id = p_nota for update;
  if not found or n.estado <> 'salio' then raise exception 'Solo se devuelve mercadería de una nota que ya salió.'; end if;
  if coalesce(length(btrim(p ->> 'motivo')), 0) < 3 then raise exception 'Escriba el motivo de la devolución.'; end if;
  if jsonb_typeof(p -> 'cargas') <> 'array' or jsonb_array_length(p -> 'cargas') = 0 then raise exception 'Indique qué sacos vuelven.'; end if;
  for c in select * from jsonb_array_elements(p -> 'cargas') loop
    select * into k from public.vl_cargas where id = nullif(c ->> 'carga_id', '')::uuid and nota_id = p_nota;
    if not found then raise exception 'Uno de los lotes no es de esta nota.'; end if;
    v_sacos := nullif(c ->> 'sacos', '')::integer;
    if v_sacos is null or v_sacos <= 0 then raise exception 'Escriba los sacos que vuelven.'; end if;
    select coalesce(sum((d ->> 'sacos')::integer), 0) into v_ya
      from public.vl_devoluciones x, jsonb_array_elements(x.detalle) d
     where x.nota_id = p_nota and x.estado in ('propuesta', 'aprobada') and (d ->> 'carga_id')::uuid = k.id;
    if v_ya + v_sacos > k.sacos then raise exception 'De ese lote salieron % sacos y ya hay % devueltos o por aprobar.', k.sacos, v_ya; end if;
    select precio into v_precio from public.vl_lineas where id = k.linea_id;
    v_total_sacos := v_total_sacos + v_sacos;
    v_monto := v_monto + round(v_sacos * v_precio, 2);
    v_det := v_det || jsonb_build_object('carga_id', k.id, 'lote_id', k.lote_id, 'sacos', v_sacos,
                                         'kg', round(k.kg / k.sacos * v_sacos, 2), 'monto', round(v_sacos * v_precio, 2));
  end loop;
  insert into public.vl_devoluciones (nota_id, detalle, sacos, monto, motivo)
  values (p_nota, v_det, v_total_sacos, v_monto, btrim(p ->> 'motivo')) returning id into v_id;
  return v_id;
end $$;

create function public.vl_devolucion_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  d public.vl_devoluciones;
  n public.vl_notas;
  x jsonb;
  v_nc uuid;
begin
  if not public.vl_aprueba() then raise exception 'La devolución la aprueba gerencia.'; end if;
  select * into d from public.vl_devoluciones where id = p_id for update;
  if not found or d.estado <> 'propuesta' then raise exception 'La devolución no espera aprobación.'; end if;
  if d.registrado_por = auth.uid() then raise exception 'Nadie aprueba la devolución que registró.'; end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.vl_devoluciones set estado = 'rechazada', motivo_decision = btrim(p_motivo), decidido_por = auth.uid(), decidido_en = now()
     where id = p_id;
    return;
  end if;
  select * into n from public.vl_notas where id = d.nota_id for update;
  for x in select * from jsonb_array_elements(d.detalle) loop
    perform 1 from public.lotes_producidos where id = (x ->> 'lote_id')::uuid for update;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, motivo, nota_venta_id, registrado_por)
    values ((x ->> 'lote_id')::uuid, 'devolucion', (x ->> 'sacos')::integer, (x ->> 'kg')::numeric,
            'Devolución ' || n.codigo, n.id, auth.uid());
  end loop;
  insert into public.erp_notas_credito (factura_id, tercero_id, tipo, fecha, moneda, monto, sacos, motivo, estado, registrado_por,
                                        registrado_en, decidido_por, decidido_en, motivo_decision)
  values (n.factura_id, n.tercero_id, 'devolucion', public.erp__hoy(), 'BOB', d.monto, d.sacos, 'Devolución ' || n.codigo || ': ' || d.motivo,
          'aprobada', d.registrado_por, d.registrado_en, auth.uid(), now(), nullif(btrim(p_motivo), ''))
  returning id into v_nc;
  perform public.erp__liberar_exceso(n.factura_id);
  perform public.erp__reaplicar(n.tercero_id, 'BOB');
  update public.vl_devoluciones set estado = 'aprobada', nota_credito_id = v_nc, motivo_decision = nullif(btrim(p_motivo), ''),
                                    decidido_por = auth.uid(), decidido_en = now()
   where id = p_id;
end $$;

-- 13. Caja del día y cierre ---------------------------------------------------------------------------------------------
create function public.vl__efectivo_dia(p_unidad uuid, p_fecha date) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(k.recibido), 0) from public.vl_notas n join public.erp_cobros k on k.id = n.cobro_id
   where n.unidad_id = p_unidad and k.fecha = p_fecha and k.medio = 'efectivo' and k.estado = 'confirmado'
$$;

create function public.vl_caja_dia(p_unidad uuid, p_fecha date default null) returns jsonb
language sql stable security definer set search_path = public as $$
  with f as (select coalesce(p_fecha, public.erp__hoy()) d),
       k as (select k.medio, k.recibido from public.vl_notas n join public.erp_cobros k on k.id = n.cobro_id, f
              where n.unidad_id = p_unidad and k.fecha = f.d and k.estado = 'confirmado')
  select case when public.vl_ve() then jsonb_build_object(
    'fecha', (select d from f),
    'por_cobrar', (select coalesce(sum(total), 0) from public.vl_notas where unidad_id = p_unidad and estado = 'por_cobrar'),
    'por_cobrar_notas', (select count(*) from public.vl_notas where unidad_id = p_unidad and estado = 'por_cobrar'),
    'cobrado', (select coalesce(sum(recibido), 0) from k),
    'efectivo', (select coalesce(sum(recibido), 0) from k where medio = 'efectivo'),
    'qr', (select coalesce(sum(recibido), 0) from k where medio = 'qr'),
    'transferencia', (select coalesce(sum(recibido), 0) from k where medio = 'transferencia'),
    'credito', (select coalesce(sum(n.total), 0) from public.vl_notas n, f where n.unidad_id = p_unidad and n.forma_pago = 'credito'
                  and n.fecha = f.d and n.estado in ('lista', 'cargada', 'salio')),
    'credito_notas', (select count(*) from public.vl_notas n, f where n.unidad_id = p_unidad and n.forma_pago = 'credito'
                  and n.fecha = f.d and n.estado in ('lista', 'cargada', 'salio')),
    'caja_id', (select caja_id from public.vl_plantas where unidad_id = p_unidad),
    'cierre', (select to_jsonb(c) - 'unidad_id' from public.vl_cierres_caja c, f where c.unidad_id = p_unidad and c.fecha = f.d))
  end
$$;

create function public.vl_caja_cerrar(p_unidad uuid, p_fecha date, p_contado numeric, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_fecha date := coalesce(p_fecha, public.erp__hoy());
  v_sistema numeric;
  v_id uuid;
begin
  if not public.vl_cobra() then raise exception 'La caja del día la cierra la contadora.'; end if;
  if not exists (select 1 from public.vl_plantas where unidad_id = p_unidad) then raise exception 'Elija la planta.'; end if;
  if v_fecha > public.erp__hoy() then raise exception 'No se cierra un día que no llegó.'; end if;
  if exists (select 1 from public.vl_cierres_caja where unidad_id = p_unidad and fecha = v_fecha) then raise exception 'La caja de ese día ya está cerrada.'; end if;
  if p_contado is null or p_contado < 0 then raise exception 'Escriba el efectivo contado.'; end if;
  v_sistema := public.vl__efectivo_dia(p_unidad, v_fecha);
  if round(p_contado, 2) <> v_sistema and coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Hay una diferencia de Bs %: escriba el motivo.', to_char(round(p_contado, 2) - v_sistema, 'FM999G999G990D00');
  end if;
  insert into public.vl_cierres_caja (unidad_id, fecha, efectivo_sistema, contado, motivo, estado)
  values (p_unidad, v_fecha, v_sistema, round(p_contado, 2), nullif(btrim(p_motivo), ''),
          case when round(p_contado, 2) = v_sistema then 'cuadra' else 'con_diferencia' end)
  returning id into v_id;
  return v_id;
end $$;

-- 14. Consultas para las pantallas ------------------------------------------------------------------------------------
create function public.vl_notas_lista(p_unidad uuid default null, p_desde date default null, p_hasta date default null, p_estado text default null)
returns table (id uuid, codigo text, unidad_id uuid, planta text, fecha date, tercero_id uuid, cliente text, documento text, ocasional boolean,
               modalidad text, forma_pago text, plazo_dias integer, sacos bigint, total numeric, descuento_max_pct numeric, razones text[],
               estado text, factura_numero text, vendedor text, registrado_en timestamptz, saldo numeric)
language sql stable security definer set search_path = public as $$
  select n.id, n.codigo, n.unidad_id, u.nombre, n.fecha, n.tercero_id, t.nombre, t.documento, n.ocasional, n.modalidad, n.forma_pago,
         n.plazo_dias, (select sum(sacos) from public.vl_lineas where nota_id = n.id), n.total, n.descuento_max_pct, n.razones,
         n.estado, n.factura_numero, us.nombre, n.registrado_en,
         case when n.factura_id is not null then public.erp__saldo_factura(n.factura_id) end
    from public.vl_notas n join public.unidades_negocio u on u.id = n.unidad_id join public.terceros t on t.id = n.tercero_id
    left join public.usuarios us on us.id = n.registrado_por
   where public.vl_ve() and (p_unidad is null or n.unidad_id = p_unidad)
     and (p_desde is null or n.fecha >= p_desde) and (p_hasta is null or n.fecha <= p_hasta)
     and (p_estado is null or n.estado = p_estado)
   order by n.fecha desc, n.numero desc
$$;

create function public.vl_nota_detalle(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select case when public.vl_ve() then
    to_jsonb(n) || jsonb_build_object(
      'planta', u.nombre, 'cliente', t.nombre, 'documento', t.documento, 'tipo_documento', t.tipo_documento, 'telefono', t.telefono,
      'vendedor', (select nombre from public.usuarios where id = n.registrado_por),
      'lineas', (select coalesce(jsonb_agg(to_jsonb(l) || jsonb_build_object('producto', p.nombre) order by l.orden), '[]')
                   from public.vl_lineas l join public.productos p on p.id = l.producto_id where l.nota_id = n.id),
      'cargas', (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('lote', lp.codigo) order by c.registrado_en), '[]')
                   from public.vl_cargas c join public.lotes_producidos lp on lp.id = c.lote_id where c.nota_id = n.id),
      'cobro', (select jsonb_build_object('medio', k.medio, 'cuenta', cb.banco, 'referencia', k.referencia, 'fecha', k.fecha, 'numero', k.numero)
                  from public.erp_cobros k left join public.cuentas_bancarias cb on cb.id = k.cuenta_id where k.id = n.cobro_id),
      'saldo', case when n.factura_id is not null then public.erp__saldo_factura(n.factura_id) end,
      'vence', case when n.factura_id is not null then public.erp__vence(n.factura_id) end,
      'devoluciones', (select coalesce(jsonb_agg(to_jsonb(d) order by d.registrado_en), '[]') from public.vl_devoluciones d where d.nota_id = n.id),
      'credito', case when n.forma_pago = 'credito' then public.vl__credito(n.tercero_id, 0) end)
  end
    from public.vl_notas n join public.unidades_negocio u on u.id = n.unidad_id join public.terceros t on t.id = n.tercero_id
   where n.id = p_id
$$;

-- Lo que almacén y portería ven: sin montos (solo si está pagada o es a crédito aprobado).
create function public.vl_carga_dia(p_unidad uuid)
returns table (id uuid, codigo text, cliente text, modalidad text, destino text, forma_pago text, pagada boolean, estado text,
               placa text, conductor text, lineas jsonb, cargas jsonb, salida_en timestamptz)
language sql stable security definer set search_path = public as $$
  select n.id, n.codigo, t.nombre, n.modalidad, n.destino, n.forma_pago, n.estado not in ('por_cobrar', 'por_aprobar'), n.estado,
         n.placa, n.conductor,
         (select jsonb_agg(jsonb_build_object('linea_id', l.id, 'producto_id', l.producto_id, 'producto', p.nombre,
                                              'presentacion', l.presentacion, 'sacos', l.sacos) order by l.orden)
            from public.vl_lineas l join public.productos p on p.id = l.producto_id where l.nota_id = n.id),
         (select coalesce(jsonb_agg(jsonb_build_object('linea_id', c.linea_id, 'lote', lp.codigo, 'sacos', c.sacos)), '[]')
            from public.vl_cargas c join public.lotes_producidos lp on lp.id = c.lote_id where c.nota_id = n.id),
         n.salida_en
    from public.vl_notas n join public.terceros t on t.id = n.tercero_id
   where (public.vl_carga() or public.vl_porteria() or public.vl_ve()) and n.unidad_id = p_unidad
     and (n.estado in ('por_cobrar', 'lista', 'cargada')
          or (n.estado = 'salio' and (n.salida_en at time zone 'America/La_Paz')::date = public.erp__hoy()))
   order by case n.estado when 'lista' then 1 when 'cargada' then 2 when 'por_cobrar' then 3 else 4 end, n.numero
$$;

create function public.vl_por_aprobar()
returns table (clase text, id uuid, codigo text, cliente text, detalle text, monto numeric, registrado_por text, registrado_en timestamptz,
               puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select 'nota', n.id, n.codigo, t.nombre,
         array_to_string(array(select case r when 'descuento' then 'Descuento de ' || n.descuento_max_pct || ' %'
                                             when 'credito' then 'Crédito fuera del límite' end from unnest(n.razones) r), ' · '),
         n.total, u.nombre, n.registrado_en, public.vl_aprueba() and n.registrado_por is distinct from auth.uid()
    from public.vl_notas n join public.terceros t on t.id = n.tercero_id left join public.usuarios u on u.id = n.registrado_por
   where n.estado = 'por_aprobar' and public.vl_ve()
  union all
  select 'devolucion', d.id, n.codigo, t.nombre, d.sacos || ' sacos · ' || d.motivo, d.monto, u.nombre, d.registrado_en,
         public.vl_aprueba() and d.registrado_por is distinct from auth.uid()
    from public.vl_devoluciones d join public.vl_notas n on n.id = d.nota_id join public.terceros t on t.id = n.tercero_id
    left join public.usuarios u on u.id = d.registrado_por
   where d.estado = 'propuesta' and public.vl_ve()
  order by registrado_en
$$;

create function public.vl_yo() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('ve', public.vl_ve(), 'vende', public.vl_vende(), 'cobra', public.vl_cobra(), 'aprueba', public.vl_aprueba(),
                            'carga', public.vl_carga(), 'porteria', public.vl_porteria(), 'configura', public.vl_configura(),
                            'fija_precios', public.vl_fija_precios(), 'descuento_max', public.erp__param('vl_descuento_max', 5))
$$;

-- 15. ERP: la lista de documentos por cobrar muestra la venta local ---------------------------------------------------
create or replace function public.erp_facturas_lista(p_tercero uuid default null, p_abiertas boolean default false)
returns table (id uuid, numero_int bigint, numero text, venta_numero bigint, tipo text, tercero_id uuid, cliente text, fecha date,
               moneda text, tc numeric, sacos integer, peso_saco_kg numeric, kg numeric, precio_t numeric, importe numeric,
               flete numeric, total numeric, cobrado numeric, notas_credito numeric, saldo numeric, vence date,
               dias_vencida integer, camiones text, dex text, certificados text, estado text, motivo text)
language sql stable security definer set search_path = public as $$
  select * from (
    select f.id, f.numero_int, f.numero, v.numero,
           case when f.inicial then 'saldo_inicial' when f.nota_venta_id is not null then 'venta_local' else v.tipo end,
           f.tercero_id, t.nombre, f.fecha,
           f.moneda, f.tc, f.sacos, f.peso_saco_kg,
           f.kg, f.precio_t, f.importe, f.flete, f.total,
           coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0),
           coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0),
           coalesce(public.erp__saldo_factura(f.id), 0) saldo, public.erp__vence(f.id),
           greatest(0, public.erp__hoy() - public.erp__vence(f.id))::integer,
           (select string_agg(coalesce(ve.placa, '¿placa?'), ', ') from public.erp_factura_camiones fc
              join public.asignaciones a on a.id = fc.asignacion_id left join public.vehiculos ve on ve.id = a.vehiculo_id
             where fc.factura_id = f.id and (fc.activa or f.estado = 'anulada')),
           f.dex, f.certificados, f.estado, f.motivo
      from public.erp_facturas f left join public.erp_ventas v on v.id = f.venta_id join public.terceros t on t.id = f.tercero_id
     where public.erp_ve_ventas() and (p_tercero is null or f.tercero_id = p_tercero)
  ) x
  where not p_abiertas or (x.estado = 'emitida' and x.saldo > 0)
  order by x.fecha desc, x.numero_int desc
$$;

-- 16. Seguridad: se lee con permiso de venta local; nadie escribe directo en las tablas. --------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['vl_plantas', 'vl_precios', 'vl_notas', 'vl_lineas', 'vl_cargas', 'vl_devoluciones', 'vl_cierres_caja'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (%s)', t || '_leer', t,
                   case when t = 'vl_plantas' then 'auth.uid() is not null'
                        when t = 'vl_cargas' then 'public.vl_ve() or public.vl_carga()'
                        else 'public.vl_ve()' end);
  end loop;
end $$;

do $$
declare
  r record;
begin
  for r in select p.oid::regprocedure as f, p.proname from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.proname like 'vl\_%' loop
    execute format('revoke all on function %s from public, anon', r.f);
    if r.proname like 'vl\_\_%' then
      execute format('revoke all on function %s from authenticated', r.f);
    else
      execute format('grant execute on function %s to authenticated', r.f);
    end if;
  end loop;
end $$;
