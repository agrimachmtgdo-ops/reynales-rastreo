-- =============================================================================
-- ERP financiero · E1: base de tesorería (Plan Maestro v2 adoptado por Ronald el
-- 2026-12-13 con ajustes; diseño E1 aprobado el mismo día)
--
--  * empresas y unidades: la dueña de esta base (tabla empresa; Yacuiba y
--    Monteagudo), Grano King (Aceite, Expeller) y AGRIMACH (Comisión, Compra y
--    reventa). Cada cuenta, caja y saldo pertenece a una empresa.
--  * empresa_usuarios: a qué empresas entra cada usuario de tesorería. El
--    administrador y gerencia entran a todas. Los permisos de una empresa no se
--    heredan en otra.
--  * centros_costo: 16 centros iniciales (plantilla E0, hoja 11b).
--  * conceptos_financieros: 41 conceptos iniciales (plantilla E0, hoja 11a),
--    con tipo (ingreso, egreso, neutro) y grupo del flujo (operación, inversión,
--    financiamiento, sin efecto).
--  * terceros: una sola ficha por persona o empresa con la que hay dinero de por
--    medio. Se crea una ficha por cada cliente, proveedor, transportista y
--    cuadrilla que ya existe (sin unir nada solo); los nuevos la reciben al
--    crearse. Unir dos fichas lo decide una persona (administrador o gerencia),
--    con motivo. Un NIT «0» no es válido y queda vacío.
--  * cuentas_bancarias pasa a ser el catálogo de cuentas de dinero: bancos y
--    cajas, con empresa, planta, custodio y fondo fijo. Cobranzas sigue igual
--    (sus pantallas muestran solo bancos).
--  * saldos_apertura: saldo inicial de cada cuenta o caja al corte (31-dic-2026),
--    con soporte, quién lo cargó y quién lo revisó (otra persona). Un cambio
--    después de revisado lo hace administración o gerencia, con motivo; la
--    versión anterior se conserva.
--  * tesoreria_bitacora: quién hizo qué y cuándo.
--
-- No mueve dinero ni crea saldos: el libro de tesorería es E2.
-- Rango de migraciones reservado para el ERP: 202802xx.
-- Reversión: supabase/revertir/20280201000100_erp_e1_base.sql (se detiene si ya
-- hay datos cargados en E1).
-- =============================================================================
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
-- Opera tesorería: administrador, gerencia o tesorería.
create or replace function public.gestiona_tesoreria()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
      or public.tiene_perfil('gerencia') or public.tiene_perfil('tesoreria')
$$;

-- Configura la estructura (empresas, centros, conceptos, unir terceros, accesos):
-- administrador o gerencia.
create or replace function public.configura_tesoreria()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;

-- ---------------------------------------------------------------------------
-- Bitácora
-- ---------------------------------------------------------------------------
create table public.tesoreria_bitacora (
  id          bigint generated always as identity primary key,
  entidad     text not null check (entidad in ('empresa', 'unidad', 'acceso', 'centro', 'concepto', 'tercero', 'cuenta', 'saldo')),
  entidad_id  uuid not null,
  accion      text not null,
  detalle     jsonb not null default '{}'::jsonb,
  usuario_id  uuid default auth.uid() references public.usuarios (id) on delete set null,
  en          timestamptz not null default now()
);
create index tesoreria_bitacora_entidad_idx on public.tesoreria_bitacora (entidad, entidad_id, en desc);
alter table public.tesoreria_bitacora enable row level security;
create policy tesoreria_bitacora_leer on public.tesoreria_bitacora for select to authenticated
  using (public.gestiona_tesoreria());
revoke all on public.tesoreria_bitacora from anon;
revoke insert, update, delete, truncate on public.tesoreria_bitacora from authenticated;

-- ---------------------------------------------------------------------------
-- Empresas, unidades y accesos
-- ---------------------------------------------------------------------------
create table public.empresas (
  id            uuid primary key default gen_random_uuid(),
  codigo        text not null unique check (codigo ~ '^[A-Z]{2,5}$'),
  nombre        text not null unique check (length(btrim(nombre)) between 2 and 80),
  razon_social  text check (razon_social is null or length(btrim(razon_social)) between 2 and 160),
  nit           text check (nit is null or nit ~ '^[0-9]{5,15}$'),
  moneda_base   text not null default 'BOB' check (moneda_base in ('BOB', 'USD')),
  -- Corte de apertura: los saldos iniciales son al cierre de este día. Vacío = por decidir.
  fecha_corte   date,
  principal     boolean not null default false,
  activa        boolean not null default true,
  creado_en     timestamptz not null default now()
);
create unique index empresas_una_principal on public.empresas (principal) where principal;
comment on table public.empresas is
  'Empresas del grupo. Cada cuenta, caja, saldo y (desde E2) movimiento pertenece a una. La principal recibe lo que ya existía.';

create table public.empresa_unidades (
  id          uuid primary key default gen_random_uuid(),
  empresa_id  uuid not null references public.empresas (id) on delete restrict,
  nombre      text not null check (length(btrim(nombre)) between 2 and 60),
  activa      boolean not null default true,
  unique (empresa_id, nombre)
);
comment on table public.empresa_unidades is 'Plantas o modalidades de cada empresa (Yacuiba, Monteagudo, Aceite, Comisión…).';

create table public.empresa_usuarios (
  empresa_id   uuid not null references public.empresas (id) on delete cascade,
  usuario_id   uuid not null references public.usuarios (id) on delete cascade,
  asignado_por uuid references public.usuarios (id) on delete set null,
  asignado_en  timestamptz not null default now(),
  primary key (empresa_id, usuario_id)
);
create index empresa_usuarios_usuario_idx on public.empresa_usuarios (usuario_id);
comment on table public.empresa_usuarios is
  'Empresas a las que entra cada usuario de tesorería. Administrador y gerencia entran a todas.';

-- Entra a los datos de dinero de esa empresa.
create or replace function public.ve_empresa(p_empresa uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.configura_tesoreria()
      or (public.gestiona_tesoreria() and exists (
            select 1 from public.empresa_usuarios eu where eu.empresa_id = p_empresa and eu.usuario_id = auth.uid()))
$$;

alter table public.empresas enable row level security;
alter table public.empresa_unidades enable row level security;
alter table public.empresa_usuarios enable row level security;
create policy empresas_leer on public.empresas for select to authenticated using (public.gestiona_tesoreria());
create policy empresa_unidades_leer on public.empresa_unidades for select to authenticated using (public.gestiona_tesoreria());
create policy empresa_usuarios_leer on public.empresa_usuarios for select to authenticated
  using (public.configura_tesoreria() or usuario_id = auth.uid());
revoke all on public.empresas, public.empresa_unidades, public.empresa_usuarios from anon;
revoke insert, update, delete, truncate on public.empresas, public.empresa_unidades, public.empresa_usuarios from authenticated;

-- La principal es la dueña de esta base (tabla empresa, Fase 0 B): su nombre no va fijo en el código.
insert into public.empresas (codigo, nombre, razon_social, nit, fecha_corte, principal)
select coalesce(nullif(left(regexp_replace(initcap(e.nombre_corto), '[^A-Z]', '', 'g'), 5), ''), 'PRIN'),
       left(btrim(e.nombre_corto), 80),
       case when length(btrim(e.razon_social)) between 2 and 160 then btrim(e.razon_social) end,
       case when regexp_replace(coalesce(e.nit, ''), '[^0-9]', '', 'g') ~ '^[0-9]{5,15}$' then regexp_replace(e.nit, '[^0-9]', '', 'g') end,
       date '2026-12-31', true
  from public.empresa e;
insert into public.empresas (codigo, nombre, fecha_corte, principal)
select x.codigo, x.nombre, null, false
  from (values ('GK', 'Grano King'), ('AGR', 'AGRIMACH')) x (codigo, nombre)
 where not exists (select 1 from public.empresas e where e.codigo = x.codigo or lower(e.nombre) = lower(x.nombre));
insert into public.empresa_unidades (empresa_id, nombre)
select e.id, u.nombre
  from (values ('principal', 'Yacuiba'), ('principal', 'Monteagudo'), ('GK', 'Aceite'), ('GK', 'Expeller'),
               ('AGR', 'Comisión'), ('AGR', 'Compra y reventa')) u (codigo, nombre)
  join public.empresas e on (u.codigo = 'principal' and e.principal) or (u.codigo <> 'principal' and e.codigo = u.codigo and not e.principal);

create or replace function public.empresa_principal()
returns uuid language sql stable security definer
set search_path = public as $$
  select id from public.empresas where principal
$$;

-- ---------------------------------------------------------------------------
-- Centros de costo
-- ---------------------------------------------------------------------------
create table public.centros_costo (
  id              uuid primary key default gen_random_uuid(),
  codigo          text not null unique check (codigo ~ '^[A-Z]{2,4}-[0-9]{3}$'),
  nombre          text not null check (length(btrim(nombre)) between 2 and 60),
  empresa_id      uuid not null references public.empresas (id) on delete restrict,
  unidad_id       uuid references public.empresa_unidades (id) on delete restrict,
  responsable_id  uuid references public.usuarios (id) on delete set null,
  activo          boolean not null default true,
  orden           integer not null default 0,
  creado_en       timestamptz not null default now()
);
create index centros_costo_empresa_idx on public.centros_costo (empresa_id);
comment on table public.centros_costo is
  'A qué parte del negocio corresponde un gasto o ingreso. Sin unidad = general de la empresa. No se borra: se desactiva.';
alter table public.centros_costo enable row level security;
create policy centros_costo_leer on public.centros_costo for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.centros_costo from anon;
revoke insert, update, delete, truncate on public.centros_costo from authenticated;

insert into public.centros_costo (codigo, nombre, empresa_id, unidad_id, orden)
select c.codigo, c.nombre, e.id, u.id, c.orden
  from (values
    ('ADM-001', 'Administración', 'IR', null, 1), ('COM-001', 'Comercialización', 'IR', null, 2),
    ('LOG-001', 'Transporte y logística', 'IR', null, 3),
    ('YAC-001', 'Harina integral', 'IR', 'Yacuiba', 4), ('YAC-002', 'Soya para leche', 'IR', 'Yacuiba', 5),
    ('MON-001', 'Maní en grano', 'IR', 'Monteagudo', 6), ('MON-002', 'Blancheado', 'IR', 'Monteagudo', 7),
    ('MON-003', 'Acopio', 'IR', 'Monteagudo', 8), ('MON-004', 'Clasificación', 'IR', 'Monteagudo', 9),
    ('CAL-001', 'Calidad', 'IR', null, 10), ('MAN-001', 'Mantenimiento', 'IR', null, 11),
    ('INV-001', 'Proyecto de inversión', 'IR', null, 12),
    ('GK-001', 'Aceite', 'GK', 'Aceite', 13), ('GK-002', 'Expeller', 'GK', 'Expeller', 14),
    ('AGR-001', 'Comisiones', 'AGR', 'Comisión', 15), ('AGR-002', 'Compra y reventa', 'AGR', 'Compra y reventa', 16)
  ) c (codigo, nombre, empresa, unidad, orden)
  join public.empresas e on (c.empresa = 'IR' and e.principal) or (c.empresa <> 'IR' and e.codigo = c.empresa and not e.principal)
  left join public.empresa_unidades u on u.empresa_id = e.id and u.nombre = c.unidad;

-- ---------------------------------------------------------------------------
-- Conceptos financieros
-- ---------------------------------------------------------------------------
create table public.conceptos_financieros (
  id           uuid primary key default gen_random_uuid(),
  codigo       text not null unique check (codigo ~ '^(ING|EGR|NEU)-[0-9]{2,3}$'),
  nombre       text not null unique check (length(btrim(nombre)) between 2 and 80),
  tipo         text not null check (tipo in ('ingreso', 'egreso', 'neutro')),
  grupo        text not null check (grupo in ('operacion', 'inversion', 'financiamiento', 'sin_efecto')),
  -- Un ingreso o egreso pide centro de costo; los neutros (transferencias propias) no.
  pide_centro  boolean not null default true,
  activo       boolean not null default true,
  orden        integer not null default 0,
  creado_en    timestamptz not null default now(),
  check ((tipo = 'neutro') = (grupo = 'sin_efecto')),
  check (tipo <> 'neutro' or not pide_centro)
);
comment on table public.conceptos_financieros is
  'Para qué entra o sale el dinero. Concepto, centro de costo y cuenta contable son cosas distintas.';
alter table public.conceptos_financieros enable row level security;
create policy conceptos_financieros_leer on public.conceptos_financieros for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.conceptos_financieros from anon;
revoke insert, update, delete, truncate on public.conceptos_financieros from authenticated;

insert into public.conceptos_financieros (codigo, nombre, tipo, grupo, pide_centro, orden)
select case c.tipo when 'ingreso' then 'ING' when 'egreso' then 'EGR' else 'NEU' end || '-'
         || lpad((row_number() over (partition by c.tipo order by c.orden))::text, 2, '0'),
       c.nombre, c.tipo, c.grupo, c.tipo <> 'neutro', c.orden
  from (values
    (1, 'ingreso', 'operacion', 'Cobro de exportación'), (2, 'ingreso', 'operacion', 'Cobro de venta nacional'),
    (3, 'ingreso', 'operacion', 'Venta de subproductos'), (4, 'ingreso', 'operacion', 'Anticipo de cliente'),
    (5, 'ingreso', 'operacion', 'Comisión por intermediación (AGRIMACH)'),
    (6, 'ingreso', 'operacion', 'Devolución de impuestos (CEDEIM)'), (7, 'ingreso', 'operacion', 'Otros ingresos'),
    (8, 'egreso', 'operacion', 'Materia prima: soya'), (9, 'egreso', 'operacion', 'Materia prima: maní'),
    (10, 'egreso', 'operacion', 'Aditivos e insumos'), (11, 'egreso', 'operacion', 'Sacos y envases'),
    (12, 'egreso', 'operacion', 'Fletes a transportistas'), (13, 'egreso', 'operacion', 'Estiba (cuadrillas)'),
    (14, 'egreso', 'operacion', 'Sueldos y salarios'), (15, 'egreso', 'operacion', 'Cargas sociales y aportes'),
    (16, 'egreso', 'operacion', 'Energía eléctrica'), (17, 'egreso', 'operacion', 'Combustible y lubricantes'),
    (18, 'egreso', 'operacion', 'Gas'), (19, 'egreso', 'operacion', 'Agua y servicios básicos'),
    (20, 'egreso', 'operacion', 'Repuestos y mantenimiento'), (21, 'egreso', 'operacion', 'Análisis de laboratorio'),
    (22, 'egreso', 'operacion', 'Trámites de exportación y aduana'), (23, 'egreso', 'operacion', 'Alquileres'),
    (24, 'egreso', 'operacion', 'Seguros'), (25, 'egreso', 'operacion', 'Teléfono, internet y sistemas'),
    (26, 'egreso', 'operacion', 'Honorarios (contador, abogado)'), (27, 'egreso', 'operacion', 'Impuestos (IVA, IT, IUE)'),
    (28, 'egreso', 'operacion', 'Retenciones pagadas al SIN'), (29, 'egreso', 'operacion', 'Comisiones bancarias'),
    (30, 'egreso', 'operacion', 'Gastos de oficina y varios'),
    (31, 'egreso', 'inversion', 'Maquinaria y equipos'), (32, 'egreso', 'inversion', 'Vehículos'),
    (33, 'egreso', 'inversion', 'Obras e instalaciones'),
    (34, 'ingreso', 'financiamiento', 'Préstamo recibido'), (35, 'egreso', 'financiamiento', 'Pago de capital de préstamo'),
    (36, 'egreso', 'financiamiento', 'Intereses de préstamo'), (37, 'ingreso', 'financiamiento', 'Aporte de socios'),
    (38, 'egreso', 'financiamiento', 'Retiro de socios'),
    (39, 'neutro', 'sin_efecto', 'Transferencia entre cuentas propias'), (40, 'neutro', 'sin_efecto', 'Compra o venta de dólares'),
    (41, 'neutro', 'sin_efecto', 'Fondos en tránsito')
  ) c (orden, tipo, grupo, nombre);

-- ---------------------------------------------------------------------------
-- Terceros
-- ---------------------------------------------------------------------------
-- Documento normalizado: solo letras y números, en mayúsculas. Vacío o solo ceros = sin documento.
create or replace function public.documento_normalizado(p text)
returns text language sql immutable
set search_path = public as $$
  select case when x.n = '' or x.n ~ '^0+$' then null else x.n end
    from (select regexp_replace(upper(coalesce(p, '')), '[^0-9A-Z]', '', 'g') as n) x
$$;

-- Nombre normalizado para buscar repetidos: minúsculas, sin tildes ni signos, espacios simples.
create or replace function public.nombre_normalizado(p text)
returns text language sql immutable
set search_path = public as $$
  select btrim(regexp_replace(
           translate(lower(coalesce(p, '')), 'áàäâãéèëêíìïîóòöôõúùüûñç', 'aaaaaeeeeiiiiooooouuuunc'),
           '[^a-z0-9]+', ' ', 'g'))
$$;

create table public.terceros (
  id                    uuid primary key default gen_random_uuid(),
  nombre                text not null check (length(btrim(nombre)) between 2 and 160),
  tipo_persona          text check (tipo_persona in ('natural', 'juridica')),
  pais                  char(2) check (pais is null or pais ~ '^[A-Z]{2}$'),
  tipo_documento        text check (tipo_documento in ('nit', 'ci', 'ruc', 'otro')),
  documento             text check (documento is null or public.documento_normalizado(documento) is not null),
  documento_norm        text generated always as (public.documento_normalizado(documento)) stored,
  condicion_tributaria  text check (condicion_tributaria in ('con_factura', 'sin_factura', 'rau', 'exterior')),
  pago_medio            text check (pago_medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  pago_moneda           text check (pago_moneda in ('BOB', 'USD')),
  notas                 text check (notas is null or length(notas) <= 500),
  activo                boolean not null default true,
  fusionado_en          uuid references public.terceros (id) on delete restrict,
  creado_en             timestamptz not null default now(),
  check (fusionado_en is null or (fusionado_en <> id and not activo))
);
create index terceros_documento_idx on public.terceros (documento_norm) where documento_norm is not null;
comment on table public.terceros is
  'Una sola ficha por persona o empresa con la que hay dinero de por medio, aunque sea cliente y transportista a la vez. '
  'Unir dos fichas lo decide una persona (unir_terceros); fusionado_en apunta a la ficha que queda.';
alter table public.terceros enable row level security;
create policy terceros_leer on public.terceros for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.terceros from anon;
revoke insert, update, delete, truncate on public.terceros from authenticated;

-- Pares que una persona marcó como «No es la misma»: ya no se sugieren.
create table public.terceros_distintos (
  tercero_a   uuid not null references public.terceros (id) on delete cascade,
  tercero_b   uuid not null references public.terceros (id) on delete cascade,
  marcado_por uuid references public.usuarios (id) on delete set null,
  marcado_en  timestamptz not null default now(),
  primary key (tercero_a, tercero_b),
  check (tercero_a < tercero_b)
);
alter table public.terceros_distintos enable row level security;
create policy terceros_distintos_leer on public.terceros_distintos for select to authenticated using (public.gestiona_tesoreria());
revoke all on public.terceros_distintos from anon;
revoke insert, update, delete, truncate on public.terceros_distintos from authenticated;

alter table public.clientes       add column tercero_id uuid references public.terceros (id) on delete set null;
alter table public.proveedores    add column tercero_id uuid references public.terceros (id) on delete set null;
alter table public.transportistas add column tercero_id uuid references public.terceros (id) on delete set null;
alter table public.cuadrillas     add column tercero_id uuid references public.terceros (id) on delete set null;
create index clientes_tercero_idx on public.clientes (tercero_id);
create index proveedores_tercero_idx on public.proveedores (tercero_id);
create index transportistas_tercero_idx on public.transportistas (tercero_id);
create index cuadrillas_tercero_idx on public.cuadrillas (tercero_id);

-- Nombre y documento de un registro de catálogo, según su tabla.
create or replace function public.tercero_datos_origen(p_tabla text, p_fila jsonb, out nombre text, out documento text, out pais text)
language sql immutable
set search_path = public as $$
  select case p_tabla when 'clientes' then p_fila ->> 'razon_social' when 'transportistas' then p_fila ->> 'razon_social'
                      else p_fila ->> 'nombre' end,
         case p_tabla when 'clientes' then p_fila ->> 'nit_ruc' when 'transportistas' then p_fila ->> 'nit'
                      when 'proveedores' then p_fila ->> 'documento' else null end,
         case when p_tabla = 'clientes' then nullif(upper(btrim(p_fila ->> 'pais')), '') else 'BO' end
$$;

-- Al crear un cliente, proveedor, transportista o cuadrilla se le crea su ficha de tercero.
-- Al cambiar su nombre o documento en Catálogos, la ficha se pone al día si solo la usa ese registro.
create or replace function public.trg_tercero_origen()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  d record;
  v_usos integer;
begin
  select * into d from public.tercero_datos_origen(tg_table_name, to_jsonb(new));
  if new.tercero_id is null then
    if coalesce(length(btrim(d.nombre)), 0) < 2 then return new; end if;
    insert into public.terceros (nombre, documento, pais)
    values (left(btrim(d.nombre), 160), case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end,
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

-- Una ficha por cada registro que ya existe. No se une nada solo: lo decide una persona.
do $$
declare
  v_tabla text;
  r record;
  d record;
  v_id uuid;
begin
  foreach v_tabla in array array['clientes', 'proveedores', 'transportistas', 'cuadrillas'] loop
    for r in execute format('select id, to_jsonb(x) as fila from public.%I x order by creado_en, id', v_tabla) loop
      select * into d from public.tercero_datos_origen(v_tabla, r.fila);
      continue when coalesce(length(btrim(d.nombre)), 0) < 2;
      insert into public.terceros (nombre, documento, pais)
      values (left(btrim(d.nombre), 160), case when public.documento_normalizado(d.documento) is not null then btrim(d.documento) end,
              case when d.pais ~ '^[A-Z]{2}$' then d.pais end)
      returning id into v_id;
      execute format('update public.%I set tercero_id = $1 where id = $2', v_tabla) using v_id, r.id;
    end loop;
  end loop;
end $$;

create trigger tercero_origen before insert or update of razon_social, nit_ruc, tercero_id on public.clientes
  for each row execute function public.trg_tercero_origen();
create trigger tercero_origen before insert or update of nombre, documento, tercero_id on public.proveedores
  for each row execute function public.trg_tercero_origen();
create trigger tercero_origen before insert or update of razon_social, nit, tercero_id on public.transportistas
  for each row execute function public.trg_tercero_origen();
create trigger tercero_origen before insert or update of nombre, tercero_id on public.cuadrillas
  for each row execute function public.trg_tercero_origen();

-- Lista de terceros con sus roles y los datos que faltan (documento, condición tributaria, pago habitual).
create or replace function public.terceros_lista()
returns table (id uuid, nombre text, roles text[], detalle text, pais text, documento text, documento_valido boolean,
               tipo_persona text, tipo_documento text, condicion_tributaria text, pago_medio text, pago_moneda text,
               notas text, faltan integer, documento_origen text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los terceros los ven administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with usos as (
    select c.tercero_id, 'cliente'::text as rol, c.nit_ruc as doc from public.clientes c where c.tercero_id is not null
    union all select p.tercero_id, 'proveedor', p.documento from public.proveedores p where p.tercero_id is not null
    union all select t.tercero_id, 'transportista', t.nit from public.transportistas t where t.tercero_id is not null
    union all select q.tercero_id, 'cuadrilla', null from public.cuadrillas q where q.tercero_id is not null
  ), roles as (
    select u.tercero_id, array_agg(distinct u.rol order by u.rol) as roles,
           min(nullif(btrim(u.doc), '')) filter (where public.documento_normalizado(u.doc) is null) as doc_malo
      from usos u group by u.tercero_id
  )
  select t.id, t.nombre, coalesce(r.roles, '{}'::text[]),
         case when 'cuadrilla' = any(coalesce(r.roles, '{}')) then 'Cuadrilla de estiba'
              when t.pais is not null and t.pais <> 'BO' then 'Exterior · ' || t.pais else null end,
         t.pais::text, t.documento, t.documento_norm is not null,
         t.tipo_persona, t.tipo_documento, t.condicion_tributaria, t.pago_medio, t.pago_moneda, t.notas,
         ((t.documento_norm is null)::int + (t.condicion_tributaria is null)::int + (t.pago_medio is null)::int),
         r.doc_malo
    from public.terceros t
    left join roles r on r.tercero_id = t.id
   where t.fusionado_en is null
   order by t.nombre;
end $$;

-- Posibles repetidos: mismo documento, o un nombre que contiene al otro (palabras completas).
-- Un nombre o teléfono igual es solo una pista: lo confirma una persona.
create or replace function public.terceros_posibles_duplicados()
returns table (tercero_a uuid, nombre_a text, tercero_b uuid, nombre_b text, motivo text)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los terceros los ven administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with t as (
    select x.id, x.nombre, x.documento_norm, public.nombre_normalizado(x.nombre) as n
      from public.terceros x where x.fusionado_en is null and x.activo
  )
  select a.id, a.nombre, b.id, b.nombre,
         case when a.documento_norm = b.documento_norm then 'Mismo documento' else 'Nombre parecido' end
    from t a join t b on a.id < b.id
   where (a.documento_norm = b.documento_norm
          or (a.n = b.n)
          or (array_length(regexp_split_to_array(least(a.n, b.n), ' '), 1) >= 3
              and (a.n like b.n || ' %' or b.n like a.n || ' %')))
     and not exists (select 1 from public.terceros_distintos d where d.tercero_a = a.id and d.tercero_b = b.id)
   order by a.nombre;
end $$;

-- p_datos: {nombre?, tipo_persona?, pais?, tipo_documento?, documento?, condicion_tributaria?, pago_medio?, pago_moneda?, notas?}
-- Sin p_id crea un tercero sin catálogo (ej. un banco o el SIN).
create or replace function public.guardar_tercero(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id   uuid;
  v_doc  text := nullif(btrim(p_datos ->> 'documento'), '');
  v_ant  jsonb;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los terceros los cambian administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if v_doc is not null and public.documento_normalizado(v_doc) is null then
    raise exception 'El documento «%» no es válido. Déjelo vacío si no lo conoce.', v_doc;
  end if;
  if p_id is null then
    if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre.'; end if;
    insert into public.terceros (nombre, tipo_persona, pais, tipo_documento, documento, condicion_tributaria, pago_medio, pago_moneda, notas)
    values (btrim(p_datos ->> 'nombre'), nullif(p_datos ->> 'tipo_persona', ''), nullif(upper(p_datos ->> 'pais'), ''),
            nullif(p_datos ->> 'tipo_documento', ''), v_doc, nullif(p_datos ->> 'condicion_tributaria', ''),
            nullif(p_datos ->> 'pago_medio', ''), nullif(p_datos ->> 'pago_moneda', ''), nullif(btrim(p_datos ->> 'notas'), ''))
    returning id into v_id;
  else
    select to_jsonb(t) into v_ant from public.terceros t where t.id = p_id and t.fusionado_en is null;
    if v_ant is null then raise exception 'No existe ese tercero (o ya se unió a otro).'; end if;
    update public.terceros t
       set nombre = case when coalesce(length(btrim(p_datos ->> 'nombre')), 0) >= 2 then btrim(p_datos ->> 'nombre') else t.nombre end,
           tipo_persona = nullif(p_datos ->> 'tipo_persona', ''),
           pais = nullif(upper(p_datos ->> 'pais'), ''),
           tipo_documento = nullif(p_datos ->> 'tipo_documento', ''),
           documento = v_doc,
           condicion_tributaria = nullif(p_datos ->> 'condicion_tributaria', ''),
           pago_medio = nullif(p_datos ->> 'pago_medio', ''),
           pago_moneda = nullif(p_datos ->> 'pago_moneda', ''),
           notas = nullif(btrim(p_datos ->> 'notas'), '')
     where t.id = p_id
    returning t.id into v_id;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('tercero', v_id, case when p_id is null then 'crear' else 'cambiar' end,
          jsonb_build_object('nuevo', p_datos, 'anterior', v_ant));
  return v_id;
end $$;

-- Une p_sale en p_queda: los registros de catálogo pasan a la ficha que queda y los datos vacíos se completan.
-- Lo hace administración o gerencia, con motivo. La ficha que sale se conserva (fusionado_en).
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
  if q.documento_norm is not null and s.documento_norm is not null and q.documento_norm <> s.documento_norm then
    raise exception 'Tienen documentos distintos (% y %). Corrija el documento antes de unir.', q.documento, s.documento;
  end if;
  update public.clientes set tercero_id = p_queda where tercero_id = p_sale;
  update public.proveedores set tercero_id = p_queda where tercero_id = p_sale;
  update public.transportistas set tercero_id = p_queda where tercero_id = p_sale;
  update public.cuadrillas set tercero_id = p_queda where tercero_id = p_sale;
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

-- «No es la misma»: el par deja de sugerirse.
create or replace function public.marcar_terceros_distintos(p_a uuid, p_b uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los terceros los revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if p_a = p_b or not exists (select 1 from public.terceros where id = p_a) or not exists (select 1 from public.terceros where id = p_b) then
    raise exception 'Elija dos terceros distintos.';
  end if;
  insert into public.terceros_distintos (tercero_a, tercero_b, marcado_por)
  values (least(p_a, p_b), greatest(p_a, p_b), auth.uid())
  on conflict do nothing;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('tercero', least(p_a, p_b), 'distintos', jsonb_build_object('otro', greatest(p_a, p_b)));
end $$;

-- ---------------------------------------------------------------------------
-- Cuentas de dinero: bancos y cajas (amplía cuentas_bancarias de Cobranzas)
-- ---------------------------------------------------------------------------
alter table public.cuentas_bancarias
  add column empresa_id   uuid references public.empresas (id) on delete restrict,
  add column clase        text not null default 'banco' check (clase in ('banco', 'caja')),
  add column unidad_id    uuid references public.empresa_unidades (id) on delete restrict,
  add column custodio_id  uuid references public.usuarios (id) on delete set null,
  add column fondo_fijo   numeric(14, 2) check (fondo_fijo is null or fondo_fijo > 0);
update public.cuentas_bancarias set empresa_id = public.empresa_principal() where empresa_id is null;
alter table public.cuentas_bancarias alter column empresa_id set not null;
alter table public.cuentas_bancarias alter column ultimos4 drop not null;
alter table public.cuentas_bancarias drop constraint cuentas_bancarias_tipo_check;
alter table public.cuentas_bancarias add constraint cuentas_bancarias_tipo_check
  check (tipo in ('corriente', 'ahorro', 'efectivo'));
alter table public.cuentas_bancarias drop constraint cuentas_bancarias_uso_check;
alter table public.cuentas_bancarias add constraint cuentas_bancarias_uso_check
  check (uso in ('cobros', 'pagos', 'cobros_pagos', 'pagos_menores', 'otro'));
alter table public.cuentas_bancarias add constraint cuentas_bancarias_clase_datos check (
  (clase = 'banco' and ultimos4 is not null and tipo <> 'efectivo' and fondo_fijo is null)
  or (clase = 'caja' and ultimos4 is null and tipo = 'efectivo'));
create unique index cuentas_bancarias_caja_unica on public.cuentas_bancarias (empresa_id, lower(banco), moneda) where clase = 'caja';
create index cuentas_bancarias_empresa_idx on public.cuentas_bancarias (empresa_id);
comment on table public.cuentas_bancarias is
  'Cuentas de dinero de cada empresa: bancos (solo los 4 últimos dígitos) y cajas de efectivo (banco = nombre de la caja). '
  'Cobranzas ofrece solo los bancos.';

-- Lo que ya se crea desde Cobranzas (sin empresa) pertenece a la empresa principal.
create or replace function public.trg_cuenta_empresa()
returns trigger language plpgsql
set search_path = public as $$
begin
  if new.empresa_id is null then new.empresa_id := public.empresa_principal(); end if;
  return new;
end $$;
create trigger cuenta_empresa before insert on public.cuentas_bancarias
  for each row execute function public.trg_cuenta_empresa();

-- p_datos: {empresa_id, clase, nombre (banco o nombre de la caja), moneda, tipo?, ultimos4?, titular?, uso,
--           unidad_id?, custodio_id?, fondo_fijo?, activa?}
create or replace function public.guardar_cuenta_dinero(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id      uuid;
  v_ant     public.cuentas_bancarias;
  v_emp     uuid := nullif(p_datos ->> 'empresa_id', '')::uuid;
  v_clase   text := coalesce(nullif(p_datos ->> 'clase', ''), 'banco');
  v_unidad  uuid := nullif(p_datos ->> 'unidad_id', '')::uuid;
  v_cust    uuid := nullif(p_datos ->> 'custodio_id', '')::uuid;
  v_digitos text := nullif(regexp_replace(coalesce(p_datos ->> 'ultimos4', ''), '[^0-9]', '', 'g'), '');
  v_fondo   numeric := nullif(p_datos ->> 'fondo_fijo', '')::numeric;
  v_tipo    text;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Las cuentas y cajas las cambian administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  if p_id is not null then
    select * into v_ant from public.cuentas_bancarias where id = p_id for update;
    if v_ant.id is null then raise exception 'No existe esa cuenta.'; end if;
    if not public.ve_empresa(v_ant.empresa_id) then
      raise exception 'No tiene acceso a esa empresa.' using errcode = '42501';
    end if;
    v_clase := v_ant.clase;
    v_emp := coalesce(v_emp, v_ant.empresa_id);
  end if;
  if v_emp is null or not exists (select 1 from public.empresas where id = v_emp and activa) then
    raise exception 'Elija la empresa.';
  end if;
  if not public.ve_empresa(v_emp) then raise exception 'No tiene acceso a esa empresa.' using errcode = '42501'; end if;
  if v_clase not in ('banco', 'caja') then raise exception 'Elija banco o caja.'; end if;
  if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then
    raise exception '%', case v_clase when 'caja' then 'Escriba el nombre de la caja.' else 'Escriba el nombre del banco.' end;
  end if;
  if coalesce(p_datos ->> 'moneda', '') not in ('USD', 'BOB') then raise exception 'Elija la moneda (USD o Bs).'; end if;
  if v_unidad is not null and not exists (select 1 from public.empresa_unidades where id = v_unidad and empresa_id = v_emp) then
    raise exception 'La planta elegida no es de esa empresa.';
  end if;
  if v_cust is not null and not exists (select 1 from public.usuarios where id = v_cust and activo) then
    raise exception 'El responsable elegido no es un usuario activo.';
  end if;
  if v_clase = 'banco' then
    if v_digitos is null or length(v_digitos) < 4 then raise exception 'Escriba los 4 últimos dígitos de la cuenta.'; end if;
    v_digitos := right(v_digitos, 4);
    v_tipo := coalesce(nullif(p_datos ->> 'tipo', ''), v_ant.tipo, 'corriente');
    if v_tipo not in ('corriente', 'ahorro') then raise exception 'Elija cuenta corriente o caja de ahorro.'; end if;
    v_fondo := null;
  else
    v_digitos := null;
    v_tipo := 'efectivo';
    if v_fondo is not null and v_fondo <= 0 then raise exception 'El fondo fijo debe ser mayor a cero.'; end if;
  end if;
  -- La moneda no cambia si ya hay saldo de apertura o abonos: se crea otra cuenta.
  if v_ant.id is not null and v_ant.moneda <> p_datos ->> 'moneda'
     and (exists (select 1 from public.saldos_apertura where cuenta_id = p_id)
          or exists (select 1 from public.cxc_abonos where cuenta_id = p_id)) then
    raise exception 'Esta cuenta ya tiene saldo inicial o abonos: no se cambia su moneda. Cree otra cuenta.';
  end if;
  if v_ant.id is not null and v_ant.empresa_id <> v_emp and exists (select 1 from public.saldos_apertura where cuenta_id = p_id) then
    raise exception 'Esta cuenta ya tiene saldo inicial: no se cambia de empresa.';
  end if;
  if p_id is null then
    insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, titular, uso, empresa_id, clase, unidad_id, custodio_id, fondo_fijo, creado_por)
    values (btrim(p_datos ->> 'nombre'), p_datos ->> 'moneda', v_tipo, v_digitos, nullif(btrim(p_datos ->> 'titular'), ''),
            coalesce(nullif(p_datos ->> 'uso', ''), case v_clase when 'caja' then 'pagos_menores' else 'cobros' end),
            v_emp, v_clase, v_unidad, v_cust, v_fondo, auth.uid())
    returning id into v_id;
  else
    update public.cuentas_bancarias
       set banco = btrim(p_datos ->> 'nombre'), moneda = p_datos ->> 'moneda', tipo = v_tipo, ultimos4 = v_digitos,
           titular = nullif(btrim(p_datos ->> 'titular'), ''), uso = coalesce(nullif(p_datos ->> 'uso', ''), uso),
           empresa_id = v_emp, unidad_id = v_unidad, custodio_id = v_cust, fondo_fijo = v_fondo,
           activa = coalesce((p_datos ->> 'activa')::boolean, activa)
     where id = p_id
    returning id into v_id;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('cuenta', v_id, case when p_id is null then 'crear' else 'cambiar' end,
          (p_datos - 'ultimos4') || jsonb_build_object('ultimos4', v_digitos, 'clase', v_clase));
  return v_id;
exception when unique_violation then
  raise exception 'Esa cuenta o caja ya está registrada (mismo nombre, moneda y número).';
end $$;

-- ---------------------------------------------------------------------------
-- Saldos de apertura (al corte de la empresa)
-- ---------------------------------------------------------------------------
create table public.saldos_apertura (
  id            uuid primary key default gen_random_uuid(),
  cuenta_id     uuid not null references public.cuentas_bancarias (id) on delete restrict,
  empresa_id    uuid not null references public.empresas (id) on delete restrict,
  fecha_corte   date not null,
  moneda        text not null check (moneda in ('USD', 'BOB')),
  monto         numeric(14, 2) not null,
  soporte       text not null check (length(btrim(soporte)) between 5 and 300),
  vigente       boolean not null default true,
  motivo_cambio text,
  cargado_por   uuid references public.usuarios (id) on delete set null,
  cargado_en    timestamptz not null default now(),
  revisado_por  uuid references public.usuarios (id) on delete set null,
  revisado_en   timestamptz,
  check (revisado_por is null or revisado_por is distinct from cargado_por)
);
create unique index saldos_apertura_vigente on public.saldos_apertura (cuenta_id) where vigente;
comment on table public.saldos_apertura is
  'Saldo inicial de cada cuenta o caja al corte. Lo revisa otra persona. Un cambio deja la versión anterior no vigente. '
  'No es un ingreso ni un gasto del año nuevo.';
alter table public.saldos_apertura enable row level security;
create policy saldos_apertura_leer on public.saldos_apertura for select to authenticated
  using (public.gestiona_tesoreria() and public.ve_empresa(empresa_id));
revoke all on public.saldos_apertura from anon;
revoke insert, update, delete, truncate on public.saldos_apertura from authenticated;

-- Carga (o corrige) el saldo inicial de una cuenta al corte de su empresa.
-- Si el vigente ya fue revisado, solo administración o gerencia lo cambian, con motivo.
create or replace function public.cargar_saldo_apertura(p_cuenta uuid, p_monto numeric, p_soporte text, p_motivo text default null)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c     public.cuentas_bancarias;
  v_cor date;
  v_ant public.saldos_apertura;
  v_id  uuid;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los saldos iniciales los cargan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into c from public.cuentas_bancarias where id = p_cuenta for update;
  if c.id is null then raise exception 'No existe esa cuenta.'; end if;
  if not public.ve_empresa(c.empresa_id) then raise exception 'No tiene acceso a esa empresa.' using errcode = '42501'; end if;
  select fecha_corte into v_cor from public.empresas where id = c.empresa_id;
  if v_cor is null then raise exception 'Esta empresa todavía no tiene fecha de corte. Anótela en Empresas.'; end if;
  if p_monto is null then raise exception 'Escriba el saldo.'; end if;
  if c.clase = 'caja' and p_monto < 0 then raise exception 'Una caja no puede tener saldo negativo.'; end if;
  if coalesce(length(btrim(p_soporte)), 0) < 5 then
    raise exception 'Anote el soporte del saldo (extracto, arqueo u otro), al menos 5 letras.';
  end if;
  select * into v_ant from public.saldos_apertura where cuenta_id = p_cuenta and vigente for update;
  if v_ant.id is not null then
    if v_ant.revisado_por is not null and not public.configura_tesoreria() then
      raise exception 'Este saldo ya fue revisado: lo corrige administración o gerencia.' using errcode = '42501';
    end if;
    if coalesce(length(btrim(p_motivo)), 0) < 10 then
      raise exception 'Escriba el motivo del cambio (al menos 10 letras).';
    end if;
    update public.saldos_apertura set vigente = false where id = v_ant.id;
  end if;
  insert into public.saldos_apertura (cuenta_id, empresa_id, fecha_corte, moneda, monto, soporte, motivo_cambio, cargado_por)
  values (p_cuenta, c.empresa_id, v_cor, c.moneda, round(p_monto, 2), btrim(p_soporte), nullif(btrim(p_motivo), ''), auth.uid())
  returning id into v_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('saldo', v_id, case when v_ant.id is null then 'cargar' else 'corregir' end,
          jsonb_build_object('cuenta_id', p_cuenta, 'monto', round(p_monto, 2), 'moneda', c.moneda, 'fecha_corte', v_cor,
                             'soporte', btrim(p_soporte), 'anterior', v_ant.monto, 'motivo', nullif(btrim(p_motivo), '')));
  return v_id;
end $$;

-- Revisa el saldo contra su soporte: otra persona que la que lo cargó.
create or replace function public.revisar_saldo_apertura(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  s public.saldos_apertura;
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Los saldos los revisan administración, gerencia o tesorería.' using errcode = '42501';
  end if;
  select * into s from public.saldos_apertura where id = p_id and vigente for update;
  if s.id is null then raise exception 'No existe ese saldo (o ya fue reemplazado).'; end if;
  if not public.ve_empresa(s.empresa_id) then raise exception 'No tiene acceso a esa empresa.' using errcode = '42501'; end if;
  if s.revisado_por is not null then raise exception 'Este saldo ya fue revisado.'; end if;
  if s.cargado_por = auth.uid() then raise exception 'Lo revisa otra persona, no quien lo cargó.'; end if;
  update public.saldos_apertura set revisado_por = auth.uid(), revisado_en = now() where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('saldo', p_id, 'revisar', jsonb_build_object('cuenta_id', s.cuenta_id, 'monto', s.monto));
end $$;

-- ---------------------------------------------------------------------------
-- Estructura: empresas, unidades, accesos, centros y conceptos
-- ---------------------------------------------------------------------------
-- p_datos: {nombre, razon_social?, nit?, fecha_corte?, activa?}. Solo cambia empresas existentes.
create or replace function public.guardar_empresa_grupo(p_id uuid, p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_ant public.empresas;
  v_nit text := nullif(regexp_replace(coalesce(p_datos ->> 'nit', ''), '[^0-9]', '', 'g'), '');
  v_cor date := nullif(p_datos ->> 'fecha_corte', '')::date;
begin
  if not public.configura_tesoreria() then
    raise exception 'Las empresas las cambian administración o gerencia.' using errcode = '42501';
  end if;
  select * into v_ant from public.empresas where id = p_id for update;
  if v_ant.id is null then raise exception 'No existe esa empresa.'; end if;
  if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre.'; end if;
  if v_nit is not null and length(v_nit) not between 5 and 15 then raise exception 'El NIT debe tener entre 5 y 15 dígitos.'; end if;
  if v_cor is distinct from v_ant.fecha_corte and exists (select 1 from public.saldos_apertura where empresa_id = p_id) then
    raise exception 'Ya hay saldos iniciales al corte actual: no se cambia la fecha de corte.';
  end if;
  if v_ant.principal and not coalesce((p_datos ->> 'activa')::boolean, true) then
    raise exception 'La empresa principal no se desactiva.';
  end if;
  update public.empresas
     set nombre = btrim(p_datos ->> 'nombre'), razon_social = nullif(btrim(p_datos ->> 'razon_social'), ''),
         nit = v_nit, fecha_corte = v_cor, activa = coalesce((p_datos ->> 'activa')::boolean, activa)
   where id = p_id;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('empresa', p_id, 'cambiar', jsonb_build_object('nuevo', p_datos, 'anterior', to_jsonb(v_ant)));
exception when unique_violation then
  raise exception 'Ya hay otra empresa con ese nombre.';
end $$;

-- p_datos: {empresa_id, nombre, activa?}
create or replace function public.guardar_unidad(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id  uuid;
  v_emp uuid := nullif(p_datos ->> 'empresa_id', '')::uuid;
begin
  if not public.configura_tesoreria() then
    raise exception 'Las plantas las cambian administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre de la planta.'; end if;
  if p_id is null then
    if not exists (select 1 from public.empresas where id = v_emp) then raise exception 'Elija la empresa.'; end if;
    insert into public.empresa_unidades (empresa_id, nombre) values (v_emp, btrim(p_datos ->> 'nombre')) returning id into v_id;
  else
    update public.empresa_unidades
       set nombre = btrim(p_datos ->> 'nombre'), activa = coalesce((p_datos ->> 'activa')::boolean, activa)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe esa planta.'; end if;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('unidad', v_id, case when p_id is null then 'crear' else 'cambiar' end, p_datos);
  return v_id;
exception when unique_violation then
  raise exception 'Esa empresa ya tiene una planta con ese nombre.';
end $$;

-- Da o quita a un usuario de tesorería el acceso a una empresa.
create or replace function public.asignar_empresa_usuario(p_empresa uuid, p_usuario uuid, p_dar boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.configura_tesoreria() then
    raise exception 'Los accesos los dan administración o gerencia.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.empresas where id = p_empresa) then raise exception 'No existe esa empresa.'; end if;
  if not exists (select 1 from public.usuarios where id = p_usuario) then raise exception 'No existe ese usuario.'; end if;
  if p_dar then
    insert into public.empresa_usuarios (empresa_id, usuario_id, asignado_por) values (p_empresa, p_usuario, auth.uid())
    on conflict do nothing;
  else
    delete from public.empresa_usuarios where empresa_id = p_empresa and usuario_id = p_usuario;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('acceso', p_empresa, case when p_dar then 'dar' else 'quitar' end, jsonb_build_object('usuario_id', p_usuario));
end $$;

-- p_datos: {codigo, nombre, empresa_id, unidad_id?, responsable_id?, activo?}
create or replace function public.guardar_centro_costo(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id   uuid;
  v_cod  text := upper(btrim(coalesce(p_datos ->> 'codigo', '')));
  v_emp  uuid := nullif(p_datos ->> 'empresa_id', '')::uuid;
  v_uni  uuid := nullif(p_datos ->> 'unidad_id', '')::uuid;
  v_resp uuid := nullif(p_datos ->> 'responsable_id', '')::uuid;
begin
  if not public.configura_tesoreria() then
    raise exception 'Los centros de costo los cambian administración o gerencia.' using errcode = '42501';
  end if;
  if v_cod !~ '^[A-Z]{2,4}-[0-9]{3}$' then raise exception 'El código va como ADM-001 (2 a 4 letras, guion y 3 números).'; end if;
  if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre del centro.'; end if;
  if not exists (select 1 from public.empresas where id = v_emp) then raise exception 'Elija la empresa.'; end if;
  if v_uni is not null and not exists (select 1 from public.empresa_unidades where id = v_uni and empresa_id = v_emp) then
    raise exception 'La planta elegida no es de esa empresa.';
  end if;
  if v_resp is not null and not exists (select 1 from public.usuarios where id = v_resp and activo) then
    raise exception 'El responsable elegido no es un usuario activo.';
  end if;
  if p_id is null then
    insert into public.centros_costo (codigo, nombre, empresa_id, unidad_id, responsable_id, orden)
    values (v_cod, btrim(p_datos ->> 'nombre'), v_emp, v_uni, v_resp, (select coalesce(max(orden), 0) + 1 from public.centros_costo))
    returning id into v_id;
  else
    update public.centros_costo
       set codigo = v_cod, nombre = btrim(p_datos ->> 'nombre'), empresa_id = v_emp, unidad_id = v_uni,
           responsable_id = v_resp, activo = coalesce((p_datos ->> 'activo')::boolean, activo)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'No existe ese centro.'; end if;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('centro', v_id, case when p_id is null then 'crear' else 'cambiar' end, p_datos);
  return v_id;
exception when unique_violation then
  raise exception 'Ya hay un centro con el código %.', v_cod;
end $$;

-- p_datos: {nombre, tipo, grupo, activo?}. El código se asigna solo al crear.
create or replace function public.guardar_concepto(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id    uuid;
  v_tipo  text := p_datos ->> 'tipo';
  v_grupo text := p_datos ->> 'grupo';
  v_ant   public.conceptos_financieros;
  v_pref  text;
begin
  if not public.configura_tesoreria() then
    raise exception 'Los conceptos los cambian administración o gerencia.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_datos ->> 'nombre')), 0) < 2 then raise exception 'Escriba el nombre del concepto.'; end if;
  if v_tipo not in ('ingreso', 'egreso', 'neutro') then raise exception 'Elija si es ingreso, egreso o neutro.'; end if;
  if v_tipo = 'neutro' then v_grupo := 'sin_efecto';
  elsif v_grupo not in ('operacion', 'inversion', 'financiamiento') then raise exception 'Elija el grupo del flujo.';
  end if;
  if p_id is null then
    v_pref := case v_tipo when 'ingreso' then 'ING' when 'egreso' then 'EGR' else 'NEU' end;
    insert into public.conceptos_financieros (codigo, nombre, tipo, grupo, pide_centro, orden)
    values (v_pref || '-' || lpad(((select count(*) from public.conceptos_financieros where tipo = v_tipo) + 1)::text, 2, '0'),
            btrim(p_datos ->> 'nombre'), v_tipo, v_grupo, v_tipo <> 'neutro',
            (select coalesce(max(orden), 0) + 1 from public.conceptos_financieros))
    returning id into v_id;
  else
    select * into v_ant from public.conceptos_financieros where id = p_id for update;
    if v_ant.id is null then raise exception 'No existe ese concepto.'; end if;
    if v_ant.tipo <> v_tipo then raise exception 'El tipo de un concepto no se cambia: desactívelo y cree otro.'; end if;
    update public.conceptos_financieros
       set nombre = btrim(p_datos ->> 'nombre'), grupo = v_grupo, activo = coalesce((p_datos ->> 'activo')::boolean, activo)
     where id = p_id returning id into v_id;
  end if;
  insert into public.tesoreria_bitacora (entidad, entidad_id, accion, detalle)
  values ('concepto', v_id, case when p_id is null then 'crear' else 'cambiar' end, p_datos);
  return v_id;
exception when unique_violation then
  raise exception 'Ya hay un concepto con ese nombre.';
end $$;

-- Personas activas para elegir custodio, responsable o acceso (la tabla usuarios solo la lee el administrador).
create or replace function public.personas_tesoreria()
returns table (id uuid, nombre text, perfiles text[], activo boolean)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Solo administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query select u.id, u.nombre, u.perfiles, u.activo from public.usuarios u
                where u.activo and not ('planta' = any(u.perfiles)) order by u.nombre;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke execute on function
  public.trg_tercero_origen(), public.trg_cuenta_empresa(), public.tercero_datos_origen(text, jsonb)
from public, anon, authenticated;
revoke execute on function
  public.gestiona_tesoreria(), public.configura_tesoreria(), public.ve_empresa(uuid), public.empresa_principal(),
  public.documento_normalizado(text), public.nombre_normalizado(text),
  public.terceros_lista(), public.terceros_posibles_duplicados(), public.guardar_tercero(uuid, jsonb),
  public.unir_terceros(uuid, uuid, text), public.marcar_terceros_distintos(uuid, uuid),
  public.guardar_cuenta_dinero(uuid, jsonb), public.cargar_saldo_apertura(uuid, numeric, text, text),
  public.revisar_saldo_apertura(uuid), public.guardar_empresa_grupo(uuid, jsonb), public.guardar_unidad(uuid, jsonb),
  public.asignar_empresa_usuario(uuid, uuid, boolean), public.guardar_centro_costo(uuid, jsonb), public.guardar_concepto(uuid, jsonb),
  public.personas_tesoreria()
from public, anon;
grant execute on function
  public.gestiona_tesoreria(), public.configura_tesoreria(), public.ve_empresa(uuid), public.empresa_principal(),
  public.documento_normalizado(text), public.nombre_normalizado(text),
  public.terceros_lista(), public.terceros_posibles_duplicados(), public.guardar_tercero(uuid, jsonb),
  public.unir_terceros(uuid, uuid, text), public.marcar_terceros_distintos(uuid, uuid),
  public.guardar_cuenta_dinero(uuid, jsonb), public.cargar_saldo_apertura(uuid, numeric, text, text),
  public.revisar_saldo_apertura(uuid), public.guardar_empresa_grupo(uuid, jsonb), public.guardar_unidad(uuid, jsonb),
  public.asignar_empresa_usuario(uuid, uuid, boolean), public.guardar_centro_costo(uuid, jsonb), public.guardar_concepto(uuid, jsonb),
  public.personas_tesoreria()
to authenticated;
