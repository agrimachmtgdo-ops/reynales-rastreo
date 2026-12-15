-- ERP · Fase 1 · Compras y deudas (plan rehecho desde el plan cero, aprobado por la gerencia el 15-dic-2026).
-- Módulo nuevo, separado del de finanzas anterior (no lo usa ni lo cambia). Solo agrega: tablas erp_*, columnas de
-- contacto en terceros y funciones erp_*. No toca báscula, despacho ni rastreo: solo los lee.
--
-- Qué trae:
--   · Cargos del módulo (Gerente General, Jefe administrativo financiero, auxiliar, despacho, comercial).
--   · Registro único de terceros: contacto, varios roles, NIT/CI obligatorio, búsqueda contra duplicados,
--     cuenta bancaria que solo registra el Jefe administrativo financiero (con aviso al Gerente General).
--   · Un solo libro de deudas por tercero y moneda (lo que se debe, anticipos como saldo a favor).
--   · Soya por lote: los camiones cerrados en báscula entran solos al lote abierto del proveedor; precio
--     por tonelada que aprueba el Gerente General; ajustes de precio o kilos con motivo.
--   · Compras de insumos y servicios (con orden de compra cuando corresponde), fletes y estiba.
--   · Anticipos y pagos (también parciales) con firma en dos niveles.
-- Reglas de firma: menos de Bs 20.000 aprueba el Jefe administrativo financiero o el Gerente General; desde Bs 20.000,
-- solo el Gerente General. Precio y ajustes de soya: Gerente General. Estiba: cualquiera de los dos, sin límite.
-- Nadie aprueba lo que él mismo registró; lo que registra el Gerente General lo aprueba el Jefe administrativo
-- financiero. Pagos desde Bs 50.000: por banco, no en efectivo.

-- 1. Cargos ---------------------------------------------------------------------------------------------------
create table public.erp_cargos (
  usuario_id   uuid primary key references public.usuarios (id) on delete cascade,
  cargo        text not null check (cargo in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm', 'despacho', 'comercial')),
  asignado_por uuid references public.usuarios (id) on delete set null,
  asignado_en  timestamptz not null default now()
);
comment on table public.erp_cargos is 'Cargo de cada usuario en el módulo ERP (fase 1). Decide quién registra, aprueba y paga.';

create function public.erp_cargo() returns text
language sql stable security definer set search_path = public as $$
  select c.cargo from public.erp_cargos c join public.usuarios u on u.id = c.usuario_id
   where c.usuario_id = auth.uid() and u.activo
$$;
create function public.erp_cargo_de(p_usuario uuid) returns text
language sql stable security definer set search_path = public as $$
  select cargo from public.erp_cargos where usuario_id = p_usuario
$$;
create function public.erp_acceso() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_cargo() is not null or public.es_administrador()
$$;
create function public.erp_puede_terceros() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_acceso() or public.tiene_perfil('comercial')
$$;
create function public.erp_registra() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm'), false) or public.es_administrador()
$$;
create function public.erp_liquida_fletes() returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_registra() or coalesce(public.erp_cargo() = 'despacho', false)
$$;
create function public.erp_paga() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('gerente_general', 'jefe_adm_financiero'), false)
$$;

-- Monto en bolivianos para comparar con los límites de firma.
create function public.erp_bs(p_moneda text, p_monto numeric) returns numeric
language sql stable security definer set search_path = public as $$
  select case when p_moneda = 'USD' then p_monto * coalesce(public.tipo_cambio_usd(), 6.96) else p_monto end
$$;

-- ¿El usuario actual puede aprobar esto? p_clase: 'soya' (precio y ajustes), 'estiba' o 'general'.
create function public.erp_puede_aprobar(p_clase text, p_monto_bs numeric, p_registrado_por uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare
  c text := public.erp_cargo();
begin
  if c is null or c not in ('gerente_general', 'jefe_adm_financiero') then return false; end if;
  if p_registrado_por is not null and p_registrado_por = auth.uid() then return false; end if;
  if public.erp_cargo_de(p_registrado_por) = 'gerente_general' then return c = 'jefe_adm_financiero'; end if;
  if p_clase = 'estiba' then return true; end if;
  if p_clase = 'soya' then return c = 'gerente_general'; end if;
  if coalesce(p_monto_bs, 0) >= 20000 then return c = 'gerente_general'; end if;
  return true;
end $$;

create function public.erp_cargos_lista() returns table (usuario_id uuid, nombre text, activo boolean, cargo text)
language sql stable security definer set search_path = public as $$
  select u.id, u.nombre, u.activo, c.cargo
    from public.usuarios u left join public.erp_cargos c on c.usuario_id = u.id
   where public.erp_acceso()
   order by u.activo desc, u.nombre
$$;

-- Solo el Gerente General asigna cargos (si todavía no hay uno, puede hacerlo un administrador).
create function public.erp_cargo_asignar(p_usuario uuid, p_cargo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not (coalesce(public.erp_cargo() = 'gerente_general', false)
          or (public.es_administrador() and not exists (select 1 from public.erp_cargos where cargo = 'gerente_general'))) then
    raise exception 'Solo el Gerente General asigna cargos.';
  end if;
  if p_usuario = auth.uid() and coalesce(p_cargo, '') <> 'gerente_general' and public.erp_cargo() = 'gerente_general' then
    raise exception 'El Gerente General no puede quitarse su propio cargo.';
  end if;
  if p_cargo is null or btrim(p_cargo) = '' then
    delete from public.erp_cargos where usuario_id = p_usuario;
  else
    insert into public.erp_cargos (usuario_id, cargo, asignado_por) values (p_usuario, p_cargo, auth.uid())
    on conflict (usuario_id) do update set cargo = excluded.cargo, asignado_por = excluded.asignado_por, asignado_en = now();
  end if;
end $$;

-- 2. Terceros: contacto, roles y cuenta bancaria ----------------------------------------------------------------
alter table public.terceros
  add column telefono  text check (telefono is null or length(btrim(telefono)) between 5 and 40),
  add column correo    text check (correo is null or correo ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  add column direccion text check (direccion is null or length(btrim(direccion)) between 3 and 200),
  add column ciudad    text check (ciudad is null or length(btrim(ciudad)) between 2 and 80);

create table public.erp_tercero_roles (
  tercero_id uuid not null references public.terceros (id) on delete cascade,
  rol        text not null check (rol in ('cliente', 'proveedor', 'transportista', 'cuadrilla', 'chofer')),
  primary key (tercero_id, rol)
);
comment on table public.erp_tercero_roles is
  'Roles marcados en el ERP. Se suman a los que ya salen del catálogo (clientes, proveedores, transportistas, cuadrillas).';

create table public.erp_cuentas_bancarias (
  id             uuid primary key default gen_random_uuid(),
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  banco          text not null check (length(btrim(banco)) between 2 and 80),
  numero         text not null check (length(btrim(numero)) between 4 and 40),
  titular        text not null check (length(btrim(titular)) between 2 and 120),
  moneda         text not null check (moneda in ('BOB', 'USD')),
  vigente        boolean not null default true,
  registrada_por uuid references public.usuarios (id) on delete set null,
  registrada_en  timestamptz not null default now(),
  reemplazada_en timestamptz
);
create unique index erp_cuentas_bancarias_vigente on public.erp_cuentas_bancarias (tercero_id) where vigente;

create table public.erp_avisos (
  id         uuid primary key default gen_random_uuid(),
  tercero_id uuid references public.terceros (id) on delete set null,
  texto      text not null,
  creado_por uuid references public.usuarios (id) on delete set null,
  creado_en  timestamptz not null default now(),
  visto_por  uuid references public.usuarios (id) on delete set null,
  visto_en   timestamptz
);
comment on table public.erp_avisos is 'Avisos para el Gerente General (por ahora: cambio de cuenta bancaria de un tercero).';

create function public.erp_roles_tercero(p_tercero uuid) returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(distinct r order by r), '{}') from (
    select rol as r from public.erp_tercero_roles where tercero_id = p_tercero
    union all select 'cliente' from public.clientes where tercero_id = p_tercero
    union all select 'proveedor' from public.proveedores where tercero_id = p_tercero
    union all select 'transportista' from public.transportistas where tercero_id = p_tercero
    union all select 'cuadrilla' from public.cuadrillas where tercero_id = p_tercero
  ) x
$$;

create function public.erp_terceros(p_buscar text default null)
returns table (id uuid, nombre text, tipo_persona text, pais text, tipo_documento text, documento text, telefono text,
               correo text, direccion text, ciudad text, condicion_tributaria text, pago_medio text, pago_moneda text,
               roles text[], cuenta text)
language sql stable security definer set search_path = public as $$
  select t.id, t.nombre, t.tipo_persona, t.pais::text, t.tipo_documento, t.documento, t.telefono, t.correo, t.direccion,
         t.ciudad, t.condicion_tributaria, t.pago_medio, t.pago_moneda, public.erp_roles_tercero(t.id),
         (select c.banco || ' · ' || c.numero || ' · ' || c.moneda from public.erp_cuentas_bancarias c
           where c.tercero_id = t.id and c.vigente)
    from public.terceros t
   where public.erp_puede_terceros() and t.activo and t.fusionado_en is null and t.sistema is null
     and (p_buscar is null or btrim(p_buscar) = ''
          or t.nombre ilike '%' || btrim(p_buscar) || '%'
          or t.documento_norm = public.documento_normalizado(p_buscar))
   order by t.nombre
$$;

-- Crea (p_id nulo) o corrige un tercero. NIT o CI obligatorio. Si el documento ya existe, no deja crear otro;
-- si el nombre ya existe, pide confirmarlo (p.confirmar = true).
create function public.erp_tercero_guardar(p_id uuid, p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid := p_id;
  v_nombre text := nullif(btrim(p ->> 'nombre'), '');
  v_doc text := nullif(btrim(p ->> 'documento'), '');
  v_otro record;
  v_rol text;
begin
  if not public.erp_puede_terceros() then raise exception 'No tiene permiso para registrar terceros.'; end if;
  if v_nombre is null then raise exception 'Escriba el nombre.'; end if;
  if v_doc is null then raise exception 'El NIT o CI es obligatorio (extranjeros: el documento de su país).'; end if;
  if public.documento_normalizado(v_doc) is null then raise exception 'El documento «%» no es válido.', v_doc; end if;
  select t.id, t.nombre into v_otro from public.terceros t
   where t.documento_norm = public.documento_normalizado(v_doc) and t.activo and t.fusionado_en is null
     and t.id is distinct from v_id limit 1;
  if found then raise exception 'Ya existe «%» con el documento %. Use ese registro.', v_otro.nombre, v_doc; end if;
  if not coalesce((p ->> 'confirmar')::boolean, false) then
    select t.id, t.nombre into v_otro from public.terceros t
     where lower(btrim(t.nombre)) = lower(v_nombre) and t.activo and t.fusionado_en is null and t.id is distinct from v_id limit 1;
    if found then raise exception 'Ya existe un tercero llamado «%». Si es otra persona o empresa, confirme y guarde de nuevo.', v_otro.nombre; end if;
  end if;
  if v_id is null then
    insert into public.terceros (nombre, documento) values (v_nombre, v_doc) returning id into v_id;
  elsif not exists (select 1 from public.terceros where id = v_id and activo and fusionado_en is null and sistema is null) then
    raise exception 'Ese tercero no existe o está dado de baja.';
  end if;
  update public.terceros set
    nombre = v_nombre, documento = v_doc,
    tipo_persona = nullif(p ->> 'tipo_persona', ''),
    pais = coalesce(nullif(upper(p ->> 'pais'), ''), 'BO'),
    tipo_documento = coalesce(nullif(p ->> 'tipo_documento', ''), 'ci'),
    condicion_tributaria = nullif(p ->> 'condicion_tributaria', ''),
    pago_medio = nullif(p ->> 'pago_medio', ''),
    pago_moneda = nullif(p ->> 'pago_moneda', ''),
    telefono = nullif(btrim(p ->> 'telefono'), ''),
    correo = nullif(lower(btrim(p ->> 'correo')), ''),
    direccion = nullif(btrim(p ->> 'direccion'), ''),
    ciudad = nullif(btrim(p ->> 'ciudad'), '')
   where id = v_id;
  if p ? 'roles' then
    delete from public.erp_tercero_roles where tercero_id = v_id;
    for v_rol in select jsonb_array_elements_text(p -> 'roles') loop
      insert into public.erp_tercero_roles (tercero_id, rol) values (v_id, v_rol) on conflict do nothing;
    end loop;
  end if;
  return v_id;
end $$;

-- Cuenta bancaria: solo el Jefe administrativo financiero. Avisa al Gerente General y anula las firmas de los
-- pagos aprobados y aún no pagados a ese tercero (hay que volver a aprobarlos con la cuenta nueva).
create function public.erp_cuenta_registrar(p_tercero uuid, p_banco text, p_numero text, p_titular text, p_moneda text)
returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_nombre text;
  v_habia boolean;
  v_anulados int;
begin
  if coalesce(public.erp_cargo(), '') <> 'jefe_adm_financiero' then
    raise exception 'La cuenta bancaria solo la registra o cambia el Jefe administrativo financiero.';
  end if;
  select nombre into v_nombre from public.terceros where id = p_tercero and activo;
  if not found then raise exception 'Ese tercero no existe.'; end if;
  update public.erp_cuentas_bancarias set vigente = false, reemplazada_en = now()
   where tercero_id = p_tercero and vigente returning true into v_habia;
  insert into public.erp_cuentas_bancarias (tercero_id, banco, numero, titular, moneda, registrada_por)
  values (p_tercero, btrim(p_banco), btrim(p_numero), btrim(p_titular), p_moneda, auth.uid()) returning id into v_id;
  update public.erp_pagos set estado = 'registrado', aprobado_por = null, aprobado_en = null, cuenta_id = null,
         nota = left(coalesce(nota || ' · ', '') || 'Firma anulada: cambió la cuenta bancaria', 300)
   where beneficiario_id = p_tercero and estado = 'aprobado';
  get diagnostics v_anulados = row_count;
  insert into public.erp_avisos (tercero_id, texto, creado_por)
  values (p_tercero,
          format('%s la cuenta bancaria de %s: %s · %s · %s.', case when coalesce(v_habia, false) then 'Cambió' else 'Se registró' end,
                 v_nombre, btrim(p_banco), btrim(p_numero), p_moneda)
          || case when v_anulados > 0 then format(' Se anuló la firma de %s pago(s) aprobado(s).', v_anulados) else '' end,
          auth.uid());
  return v_id;
end $$;

create function public.erp_avisos_pendientes() returns table (id uuid, texto text, creado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select a.id, a.texto, a.creado_en from public.erp_avisos a
   where coalesce(public.erp_cargo() = 'gerente_general', false) and a.visto_en is null
   order by a.creado_en desc
$$;
create function public.erp_aviso_visto(p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.erp_cargo(), '') <> 'gerente_general' then raise exception 'Solo el Gerente General.'; end if;
  update public.erp_avisos set visto_por = auth.uid(), visto_en = now() where id = p_id and visto_en is null;
end $$;

-- Anticipos y pagos (las funciones están en la parte 8).
create table public.erp_pagos (
  id              uuid primary key default gen_random_uuid(),
  numero          bigint generated always as identity,
  tipo            text not null check (tipo in ('anticipo', 'pago')),
  tercero_id      uuid not null references public.terceros (id) on delete restrict,
  beneficiario_id uuid not null references public.terceros (id) on delete restrict,
  origen_tipo     text check (origen_tipo in ('soya', 'compra', 'flete', 'estiba')),
  origen_id       uuid,
  fecha           date not null default current_date,
  moneda          text not null check (moneda in ('BOB', 'USD')),
  monto           numeric(14, 2) not null check (monto > 0),
  medio           text not null check (medio in ('transferencia', 'cheque', 'efectivo', 'qr', 'deposito')),
  nota            text check (nota is null or length(nota) <= 300),
  estado          text not null default 'registrado' check (estado in ('registrado', 'aprobado', 'pagado', 'rechazado', 'anulado')),
  registrado_por  uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en   timestamptz not null default now(),
  aprobado_por    uuid references public.usuarios (id) on delete set null,
  aprobado_en     timestamptz,
  cuenta_id       uuid references public.erp_cuentas_bancarias (id) on delete restrict,
  pagado_por      uuid references public.usuarios (id) on delete set null,
  pagado_en       timestamptz,
  referencia      text check (referencia is null or length(btrim(referencia)) between 1 and 80),
  motivo          text,
  check ((origen_tipo is null) = (origen_id is null))
);
create index erp_pagos_tercero_idx on public.erp_pagos (tercero_id, estado);
create index erp_pagos_origen_idx on public.erp_pagos (origen_tipo, origen_id);
comment on table public.erp_pagos is
  'Anticipos y pagos (también parciales) con firma. tercero_id: a cuenta de quién va en el libro; beneficiario_id: quién recibe el dinero '
  '(p. ej. el chofer del transportista). La deuda baja en el libro solo cuando el pago se marca pagado.';

-- 3. Libro de deudas ------------------------------------------------------------------------------------------
-- Un renglón por movimiento. monto > 0: nace o sube la deuda; monto < 0: pago, anticipo o rebaja.
-- Saldo > 0: se le debe al tercero; saldo < 0: el tercero tiene saldo a favor (anticipos).
create table public.erp_libro (
  id             uuid primary key default gen_random_uuid(),
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  moneda         text not null check (moneda in ('BOB', 'USD')),
  fecha          date not null,
  tipo           text not null check (tipo in ('deuda', 'ajuste', 'anticipo', 'pago', 'anulacion')),
  concepto       text not null,
  monto          numeric(14, 2) not null check (monto <> 0),
  origen_tipo    text not null check (origen_tipo in ('soya', 'soya_ajuste', 'compra', 'flete', 'estiba', 'pago')),
  origen_id      uuid not null,
  registrado_por uuid references public.usuarios (id) on delete set null,
  registrado_en  timestamptz not null default now()
);
create index erp_libro_tercero_idx on public.erp_libro (tercero_id, moneda, fecha);
comment on table public.erp_libro is 'Libro único de lo que se debe a cada tercero. Solo lo escriben las funciones erp_*; no se edita.';

create function public.erp__asentar(p_tercero uuid, p_moneda text, p_fecha date, p_tipo text, p_concepto text,
                                    p_monto numeric, p_origen_tipo text, p_origen_id uuid) returns void
language sql security definer set search_path = public as $$
  insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id, registrado_por)
  select p_tercero, p_moneda, p_fecha, p_tipo, left(p_concepto, 300), round(p_monto, 2), p_origen_tipo, p_origen_id, auth.uid()
   where round(p_monto, 2) <> 0
$$;


-- Un tercero sin NIT o CI no se usa en compras, lotes, liquidaciones ni pagos: primero se completa su ficha.
create function public.erp__exigir_documento(p_tercero uuid) returns void
language plpgsql stable security definer set search_path = public as $$
declare
  v_nombre text;
begin
  select nombre into v_nombre from public.terceros where id = p_tercero and documento_norm is null;
  if found then raise exception 'Complete primero el NIT o CI de «%» en Terceros.', v_nombre; end if;
end $$;

-- 4. Soya por lote ----------------------------------------------------------------------------------------------
create table public.erp_compras (
  id                 uuid primary key default gen_random_uuid(),
  numero             bigint generated always as identity,
  tercero_id         uuid not null references public.terceros (id) on delete restrict,
  fecha              date not null default current_date,
  area               text check (area is null or length(btrim(area)) between 2 and 80),
  solicitante        text check (solicitante is null or length(btrim(solicitante)) between 2 and 80),
  con_oc             boolean not null default false,
  moneda             text not null check (moneda in ('BOB', 'USD')),
  forma_pago         text not null check (forma_pago in ('contado', 'credito', 'anticipo')),
  plazo_dias         integer check (plazo_dias is null or plazo_dias between 0 and 365),
  con_factura        boolean not null default false,
  factura_numero     text check (factura_numero is null or length(btrim(factura_numero)) between 1 and 40),
  nota               text check (nota is null or length(nota) <= 500),
  total              numeric(14, 2) not null check (total > 0),
  estado             text not null default 'registrada'
                     check (estado in ('registrada', 'aprobada', 'recibida', 'rechazada', 'anulada')),
  registrado_por     uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en      timestamptz not null default now(),
  aprobado_por       uuid references public.usuarios (id) on delete set null,
  aprobado_en        timestamptz,
  recibido_por       uuid references public.usuarios (id) on delete set null,
  recibido_en        timestamptz,
  motivo             text check (motivo is null or length(btrim(motivo)) between 3 and 300)
);
create table public.erp_compra_lineas (
  id          uuid primary key default gen_random_uuid(),
  compra_id   uuid not null references public.erp_compras (id) on delete cascade,
  descripcion text not null check (length(btrim(descripcion)) between 2 and 200),
  cantidad    numeric(14, 3) not null check (cantidad > 0),
  unidad      text check (unidad is null or length(btrim(unidad)) between 1 and 20),
  precio      numeric(14, 4) not null check (precio >= 0),
  importe     numeric(14, 2) generated always as (round(cantidad * precio, 2)) stored
);
create index erp_compra_lineas_compra_idx on public.erp_compra_lineas (compra_id);

create table public.erp_lotes_soya (
  id                    uuid primary key default gen_random_uuid(),
  numero                bigint generated always as identity,
  tercero_id            uuid not null references public.terceros (id) on delete restrict,
  producto_id           uuid not null references public.productos (id) on delete restrict,
  estado                text not null default 'abierto' check (estado in ('abierto', 'en_precio', 'aprobado')),
  abierto_en            timestamptz not null default now(),
  moneda                text check (moneda in ('BOB', 'USD')),
  precio_t              numeric(14, 4) check (precio_t is null or precio_t > 0),
  kilos                 numeric(14, 1),
  monto                 numeric(14, 2),
  rau_copia             boolean not null default false,
  compra_id             uuid references public.erp_compras (id) on delete set null,
  nota                  text check (nota is null or length(nota) <= 500),
  precio_registrado_por uuid references public.usuarios (id) on delete set null,
  precio_registrado_en  timestamptz,
  aprobado_por          uuid references public.usuarios (id) on delete set null,
  aprobado_en           timestamptz,
  rechazo_motivo        text,
  check ((estado = 'aprobado') = (kilos is not null and monto is not null and precio_t is not null))
);
create unique index erp_lotes_soya_abierto on public.erp_lotes_soya (tercero_id, producto_id) where estado = 'abierto';
comment on table public.erp_lotes_soya is
  'Lote de soya por proveedor y producto. Abierto: recibe los camiones cerrados en báscula (kilos sin precio). '
  'En precio: ya no recibe camiones; espera la aprobación del precio. Aprobado: nace la deuda en el libro.';

create table public.erp_lote_camiones (
  recepcion_id uuid primary key references public.recepciones_planta (id) on delete restrict,
  lote_id      uuid not null references public.erp_lotes_soya (id) on delete cascade,
  agregado_en  timestamptz not null default now()
);
create index erp_lote_camiones_lote_idx on public.erp_lote_camiones (lote_id);

create table public.erp_lote_ajustes (
  id             uuid primary key default gen_random_uuid(),
  lote_id        uuid not null references public.erp_lotes_soya (id) on delete restrict,
  tipo           text not null check (tipo in ('precio', 'kilos')),
  valor          numeric(14, 4) not null,
  monto          numeric(14, 2) not null,
  motivo         text not null check (length(btrim(motivo)) between 3 and 300),
  estado         text not null default 'propuesto' check (estado in ('propuesto', 'aprobado', 'rechazado')),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  decidido_por   uuid references public.usuarios (id) on delete set null,
  decidido_en    timestamptz,
  rechazo_motivo text
);
comment on column public.erp_lote_ajustes.valor is 'Precio: el nuevo precio por tonelada. Kilos: kilos que se suman (+) o restan (−).';

-- Kilos que cuenta un camión: neto de báscula menos el descuento por calidad.
create function public.erp_kilos_recepcion(p_recepcion uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(neto_kg, 0) - coalesce(descuento_kg, 0) from public.recepciones_planta where id = p_recepcion
$$;

-- Pasa los camiones de soya cerrados en báscula al lote abierto de su proveedor y producto (lo crea si no hay).
-- Los camiones anulados en báscula salen de los lotes abiertos. Devuelve cuántos camiones entraron.
create function public.erp_soya_sincronizar() returns integer
language plpgsql security definer set search_path = public as $$
declare
  r record;
  v_lote uuid;
  n integer := 0;
begin
  if not public.erp_acceso() then raise exception 'No tiene acceso al ERP.'; end if;
  delete from public.erp_lote_camiones c using public.erp_lotes_soya l, public.recepciones_planta rp
   where l.id = c.lote_id and l.estado = 'abierto' and rp.id = c.recepcion_id and rp.anulada_en is not null;
  for r in
    select rp.id, rp.producto_id, p.tercero_id
      from public.recepciones_planta rp
      join public.proveedores p on p.id = rp.proveedor_id
     where rp.tipo = 'materia_prima' and rp.estado = 'cerrada' and rp.anulada_en is null and p.tercero_id is not null
       and not exists (select 1 from public.erp_lote_camiones c where c.recepcion_id = rp.id)
     order by rp.fecha
  loop
    select id into v_lote from public.erp_lotes_soya where tercero_id = r.tercero_id and producto_id = r.producto_id and estado = 'abierto';
    if v_lote is null then
      insert into public.erp_lotes_soya (tercero_id, producto_id) values (r.tercero_id, r.producto_id) returning id into v_lote;
    end if;
    insert into public.erp_lote_camiones (recepcion_id, lote_id) values (r.id, v_lote);
    n := n + 1;
  end loop;
  return n;
end $$;

-- Camiones de soya cerrados en báscula cuyo proveedor todavía no está ligado a un tercero (no entran a ningún lote).
create function public.erp_soya_sin_tercero() returns table (proveedor text, camiones bigint, kilos numeric)
language sql stable security definer set search_path = public as $$
  select coalesce(p.nombre, '(sin proveedor)'), count(*), sum(coalesce(rp.neto_kg, 0) - coalesce(rp.descuento_kg, 0))
    from public.recepciones_planta rp left join public.proveedores p on p.id = rp.proveedor_id
   where public.erp_acceso() and rp.tipo = 'materia_prima' and rp.estado = 'cerrada' and rp.anulada_en is null
     and p.tercero_id is null
   group by 1
$$;

create function public.erp_soya_lotes()
returns table (id uuid, numero bigint, tercero_id uuid, proveedor text, producto text, estado text, camiones bigint,
               kilos numeric, desde timestamptz, hasta timestamptz, moneda text, precio_t numeric, monto numeric,
               ajustes_pendientes bigint, pagado numeric, rau_copia boolean, compra_numero bigint, nota text,
               precio_registrado_por text, precio_registrado_en timestamptz, rechazo_motivo text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select l.id, l.numero, l.tercero_id, t.nombre, pr.nombre, l.estado,
         (select count(*) from public.erp_lote_camiones c where c.lote_id = l.id),
         coalesce(l.kilos, (select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id), 0),
         (select min(rp.fecha) from public.erp_lote_camiones c join public.recepciones_planta rp on rp.id = c.recepcion_id where c.lote_id = l.id),
         (select max(rp.fecha) from public.erp_lote_camiones c join public.recepciones_planta rp on rp.id = c.recepcion_id where c.lote_id = l.id),
         l.moneda, l.precio_t, l.monto,
         (select count(*) from public.erp_lote_ajustes a where a.lote_id = l.id and a.estado = 'propuesto'),
         coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'soya' and g.origen_id = l.id and g.estado = 'pagado'), 0),
         l.rau_copia, (select k.numero from public.erp_compras k where k.id = l.compra_id), l.nota,
         (select u.nombre from public.usuarios u where u.id = l.precio_registrado_por), l.precio_registrado_en, l.rechazo_motivo,
         l.estado = 'en_precio' and l.precio_t is not null
           and public.erp_puede_aprobar('soya', null, l.precio_registrado_por)
    from public.erp_lotes_soya l
    join public.terceros t on t.id = l.tercero_id
    join public.productos pr on pr.id = l.producto_id
   where public.erp_acceso()
   order by case l.estado when 'en_precio' then 0 when 'abierto' then 1 else 2 end, l.numero desc
$$;

create function public.erp_soya_lote_camiones(p_lote uuid)
returns table (recepcion_id uuid, fecha timestamptz, placa text, guia text, ticket text, neto_kg numeric, descuento_kg numeric, kilos numeric)
language sql stable security definer set search_path = public as $$
  select rp.id, rp.fecha, rp.placa, rp.guia, coalesce(rp.ticket_salida, rp.ticket_entrada), rp.neto_kg, rp.descuento_kg,
         coalesce(rp.neto_kg, 0) - coalesce(rp.descuento_kg, 0)
    from public.erp_lote_camiones c join public.recepciones_planta rp on rp.id = c.recepcion_id
   where public.erp_acceso() and c.lote_id = p_lote
   order by rp.fecha
$$;

create function public.erp_soya_lote_ajustes(p_lote uuid)
returns table (id uuid, tipo text, valor numeric, monto numeric, motivo text, estado text, registrado_por text,
               registrado_en timestamptz, rechazo_motivo text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select a.id, a.tipo, a.valor, a.monto, a.motivo, a.estado, u.nombre, a.registrado_en, a.rechazo_motivo,
         a.estado = 'propuesto' and public.erp_puede_aprobar('soya', null, a.registrado_por)
    from public.erp_lote_ajustes a left join public.usuarios u on u.id = a.registrado_por
   where public.erp_acceso() and a.lote_id = p_lote
   order by a.registrado_en
$$;

-- Precio negociado por tonelada: cierra el lote a nuevos camiones y queda para la aprobación del Gerente General.
create function public.erp_soya_proponer_precio(p_lote uuid, p_moneda text, p_precio_t numeric, p_rau boolean,
                                                p_compra uuid, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare
  l record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar precios de soya.'; end if;
  select * into l from public.erp_lotes_soya where id = p_lote for update;
  if not found or l.estado = 'aprobado' then raise exception 'Ese lote ya tiene precio aprobado; use un ajuste.'; end if;
  if not exists (select 1 from public.erp_lote_camiones where lote_id = p_lote) then raise exception 'El lote no tiene camiones.'; end if;
  if coalesce(p_precio_t, 0) <= 0 then raise exception 'Escriba el precio por tonelada.'; end if;
  perform public.erp__exigir_documento(l.tercero_id);
  if p_moneda not in ('BOB', 'USD') then raise exception 'Elija la moneda.'; end if;
  update public.erp_lotes_soya set estado = 'en_precio', moneda = p_moneda, precio_t = p_precio_t,
         rau_copia = coalesce(p_rau, false), compra_id = p_compra, nota = nullif(btrim(p_nota), ''),
         precio_registrado_por = auth.uid(), precio_registrado_en = now(), rechazo_motivo = null
   where id = p_lote;
end $$;

create function public.erp_soya_decidir_precio(p_lote uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  l record;
  v_kilos numeric;
  v_monto numeric;
begin
  select * into l from public.erp_lotes_soya where id = p_lote for update;
  if not found or l.estado <> 'en_precio' or l.precio_t is null then raise exception 'Ese lote no tiene un precio por aprobar.'; end if;
  if not public.erp_puede_aprobar('soya', null, l.precio_registrado_por) then
    raise exception 'El precio de la soya lo aprueba el Gerente General, y nadie aprueba lo que él mismo registró.';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_lotes_soya set precio_t = null, moneda = null, rechazo_motivo = btrim(p_motivo) where id = p_lote;
    return;
  end if;
  select sum(public.erp_kilos_recepcion(recepcion_id)) into v_kilos from public.erp_lote_camiones where lote_id = p_lote;
  v_monto := round(v_kilos / 1000 * l.precio_t, 2);
  update public.erp_lotes_soya set estado = 'aprobado', kilos = v_kilos, monto = v_monto,
         aprobado_por = auth.uid(), aprobado_en = now()
   where id = p_lote;
  perform public.erp__asentar(l.tercero_id, l.moneda, current_date, 'deuda',
    format('Soya lote %s: %s kg a %s %s/t', l.numero, v_kilos, l.precio_t, l.moneda), v_monto, 'soya', p_lote);
end $$;

-- Ajuste de un lote aprobado: nuevo precio por tonelada o kilos de más o de menos, siempre con motivo.
create function public.erp_soya_ajuste_registrar(p_lote uuid, p_tipo text, p_valor numeric, p_motivo text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  l record;
  v_monto numeric;
  v_id uuid;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar ajustes.'; end if;
  select * into l from public.erp_lotes_soya where id = p_lote;
  if not found or l.estado <> 'aprobado' then raise exception 'Solo se ajusta un lote con precio aprobado.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if p_tipo = 'precio' then
    if coalesce(p_valor, 0) <= 0 then raise exception 'Escriba el nuevo precio por tonelada.'; end if;
    v_monto := round(l.kilos / 1000 * (p_valor - l.precio_t), 2);
  elsif p_tipo = 'kilos' then
    if coalesce(p_valor, 0) = 0 or l.kilos + p_valor < 0 then raise exception 'Escriba los kilos que se suman o restan.'; end if;
    v_monto := round(p_valor / 1000 * l.precio_t, 2);
  else
    raise exception 'Tipo de ajuste no válido.';
  end if;
  if v_monto = 0 then raise exception 'El ajuste no cambia el monto.'; end if;
  insert into public.erp_lote_ajustes (lote_id, tipo, valor, monto, motivo) values (p_lote, p_tipo, p_valor, v_monto, btrim(p_motivo))
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_soya_ajuste_decidir(p_ajuste uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  a record;
  l record;
  v_monto numeric;
begin
  select * into a from public.erp_lote_ajustes where id = p_ajuste for update;
  if not found or a.estado <> 'propuesto' then raise exception 'Ese ajuste ya fue decidido.'; end if;
  if not public.erp_puede_aprobar('soya', null, a.registrado_por) then
    raise exception 'Los ajustes de soya los aprueba el Gerente General, y nadie aprueba lo que él mismo registró.';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_lote_ajustes set estado = 'rechazado', decidido_por = auth.uid(), decidido_en = now(), rechazo_motivo = btrim(p_motivo)
     where id = p_ajuste;
    return;
  end if;
  select * into l from public.erp_lotes_soya where id = a.lote_id for update;
  -- Se recalcula con los valores vigentes del lote (otro ajuste pudo aprobarse antes).
  if a.tipo = 'precio' then
    v_monto := round(l.kilos / 1000 * (a.valor - l.precio_t), 2);
    update public.erp_lotes_soya set precio_t = a.valor, monto = monto + v_monto where id = l.id;
  else
    if l.kilos + a.valor < 0 then raise exception 'El lote quedaría con kilos negativos.'; end if;
    v_monto := round(a.valor / 1000 * l.precio_t, 2);
    update public.erp_lotes_soya set kilos = kilos + a.valor, monto = monto + v_monto where id = l.id;
  end if;
  update public.erp_lote_ajustes set estado = 'aprobado', monto = v_monto, decidido_por = auth.uid(), decidido_en = now()
   where id = p_ajuste;
  perform public.erp__asentar(l.tercero_id, l.moneda, current_date, 'ajuste',
    format('Ajuste lote %s (%s): %s', l.numero, a.tipo, a.motivo), v_monto, 'soya_ajuste', p_ajuste);
end $$;

-- 5. Compras de insumos y servicios -------------------------------------------------------------------------------
create function public.erp_compra_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_linea jsonb;
  v_total numeric := 0;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para registrar compras.'; end if;
  if not exists (select 1 from public.terceros where id = (p ->> 'tercero_id')::uuid and activo and fusionado_en is null) then
    raise exception 'Elija el proveedor.';
  end if;
  perform public.erp__exigir_documento((p ->> 'tercero_id')::uuid);
  if jsonb_array_length(coalesce(p -> 'lineas', '[]')) = 0 then raise exception 'Agregue al menos un renglón.'; end if;
  if coalesce((p ->> 'con_factura')::boolean, false) is false and nullif(btrim(p ->> 'factura_numero'), '') is not null then
    raise exception 'Marque «con factura» si anota el número de factura.';
  end if;
  for v_linea in select * from jsonb_array_elements(p -> 'lineas') loop
    v_total := v_total + round((v_linea ->> 'cantidad')::numeric * (v_linea ->> 'precio')::numeric, 2);
  end loop;
  insert into public.erp_compras (tercero_id, fecha, area, solicitante, con_oc, moneda, forma_pago, plazo_dias, con_factura,
                                  factura_numero, nota, total)
  values ((p ->> 'tercero_id')::uuid, coalesce((p ->> 'fecha')::date, current_date), nullif(btrim(p ->> 'area'), ''),
          nullif(btrim(p ->> 'solicitante'), ''), coalesce((p ->> 'con_oc')::boolean, false), p ->> 'moneda',
          p ->> 'forma_pago', nullif(p ->> 'plazo_dias', '')::integer, coalesce((p ->> 'con_factura')::boolean, false),
          nullif(btrim(p ->> 'factura_numero'), ''), nullif(btrim(p ->> 'nota'), ''), v_total)
  returning id into v_id;
  insert into public.erp_compra_lineas (compra_id, descripcion, cantidad, unidad, precio)
  select v_id, btrim(x ->> 'descripcion'), (x ->> 'cantidad')::numeric, nullif(btrim(x ->> 'unidad'), ''), (x ->> 'precio')::numeric
    from jsonb_array_elements(p -> 'lineas') x;
  return v_id;
end $$;

create function public.erp_compras_lista(p_estado text default null)
returns table (id uuid, numero bigint, fecha date, tercero_id uuid, proveedor text, area text, solicitante text, con_oc boolean,
               moneda text, forma_pago text, plazo_dias integer, con_factura boolean, factura_numero text, total numeric,
               estado text, registrado_por text, motivo text, pagado numeric, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select k.id, k.numero, k.fecha, k.tercero_id, t.nombre, k.area, k.solicitante, k.con_oc, k.moneda, k.forma_pago, k.plazo_dias,
         k.con_factura, k.factura_numero, k.total, k.estado, u.nombre, k.motivo,
         coalesce((select sum(g.monto) from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = k.id and g.estado = 'pagado'), 0),
         k.estado = 'registrada' and public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por)
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
    left join public.usuarios u on u.id = k.registrado_por
   where public.erp_acceso() and (p_estado is null or k.estado = p_estado)
   order by k.numero desc
$$;

create function public.erp_compra_detalle(p_id uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
           'compra', to_jsonb(k) || jsonb_build_object('proveedor', t.nombre, 'documento', t.documento, 'telefono', t.telefono,
                                                     'direccion', t.direccion, 'ciudad', t.ciudad,
                                                     'registrado', (select nombre from public.usuarios where id = k.registrado_por),
                                                     'aprobado', (select nombre from public.usuarios where id = k.aprobado_por)),
           'lineas', coalesce((select jsonb_agg(to_jsonb(x) order by x.descripcion) from public.erp_compra_lineas x where x.compra_id = k.id), '[]'))
    from public.erp_compras k join public.terceros t on t.id = k.tercero_id
   where public.erp_acceso() and k.id = p_id
$$;

create function public.erp_compra_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado <> 'registrada' then raise exception 'Esa compra ya fue decidida.'; end if;
  if not public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por) then
    raise exception 'No le corresponde aprobar esta compra (desde Bs 20.000 aprueba el Gerente General; nadie aprueba lo que registró).';
  end if;
  if p_aprobar then
    update public.erp_compras set estado = 'aprobada', aprobado_por = auth.uid(), aprobado_en = now() where id = p_id;
  else
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_compras set estado = 'rechazada', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
  end if;
end $$;

-- Quien pidió (o administración) confirma que llegó: recién ahí nace la deuda.
create function public.erp_compra_recibir(p_id uuid, p_factura_numero text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para confirmar la recepción.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado <> 'aprobada' then raise exception 'Solo se recibe una compra aprobada.'; end if;
  update public.erp_compras set estado = 'recibida', recibido_por = auth.uid(), recibido_en = now(),
         factura_numero = coalesce(nullif(btrim(p_factura_numero), ''), factura_numero),
         con_factura = con_factura or nullif(btrim(p_factura_numero), '') is not null
   where id = p_id;
  perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'deuda',
    format('Compra %s%s', k.numero, coalesce(' · factura ' || coalesce(nullif(btrim(p_factura_numero), ''), k.factura_numero), '')),
    k.total, 'compra', p_id);
end $$;

-- Anular con motivo (no se edita lo aprobado). Si ya había nacido la deuda, se revierte en el libro.
create function public.erp_compra_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  k record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para anular compras.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into k from public.erp_compras where id = p_id for update;
  if not found or k.estado in ('anulada', 'rechazada') then raise exception 'Esa compra ya está anulada o rechazada.'; end if;
  if k.estado = 'aprobada' or k.estado = 'recibida' then
    if not public.erp_paga() then raise exception 'Una compra aprobada la anula el Jefe administrativo financiero o el Gerente General.'; end if;
  end if;
  if exists (select 1 from public.erp_pagos g where g.origen_tipo = 'compra' and g.origen_id = p_id and g.estado in ('registrado', 'aprobado')) then
    raise exception 'La compra tiene pagos en trámite; anúlelos primero.';
  end if;
  if k.estado = 'recibida' then
    perform public.erp__asentar(k.tercero_id, k.moneda, current_date, 'anulacion',
      format('Anulación compra %s: %s', k.numero, btrim(p_motivo)), -k.total, 'compra', p_id);
  end if;
  update public.erp_compras set estado = 'anulada', motivo = btrim(p_motivo) where id = p_id;
end $$;

-- 6. Fletes -------------------------------------------------------------------------------------------------------
create table public.erp_fletes (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  modalidad      text not null check (modalidad in ('viaje', 'quincena')),
  total          numeric(14, 2) not null check (total > 0),
  nota           text check (nota is null or length(nota) <= 500),
  estado         text not null default 'registrada' check (estado in ('registrada', 'aprobada', 'rechazada', 'anulada')),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz,
  motivo         text
);
create table public.erp_flete_viajes (
  liquidacion_id uuid not null references public.erp_fletes (id) on delete cascade,
  asignacion_id  uuid not null references public.asignaciones (id) on delete restrict,
  monto          numeric(14, 2) not null,
  primary key (liquidacion_id, asignacion_id)
);
create index erp_flete_viajes_asignacion_idx on public.erp_flete_viajes (asignacion_id);

-- Viajes entregados con costo que todavía no están en una liquidación vigente.
create function public.erp_fletes_pendientes()
returns table (asignacion_id uuid, tercero_id uuid, transportista text, mision text, placa text, conductor text, fecha date,
               toneladas numeric, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select c.asignacion_id, tr.tercero_id, coalesce(t.nombre, tr.razon_social), m.codigo, v.placa, co.nombre,
         (coalesce(a.llegada_destino, a.fin_carga, a.creado_en) at time zone 'America/La_Paz')::date,
         c.toneladas, round(c.costo_bs, 2)
    from public.costos_camiones(coalesce(public.tipo_cambio_usd(), 6.96)) c
    join public.asignaciones a on a.id = c.asignacion_id
    join public.transportistas tr on tr.id = a.transportista_id
    left join public.terceros t on t.id = tr.tercero_id
    left join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores co on co.id = a.conductor_id
   where public.erp_liquida_fletes() and a.etapa = 'entregado' and c.costo_bs is not null and c.costo_bs > 0
     and not exists (select 1 from public.erp_flete_viajes fv join public.erp_fletes f on f.id = fv.liquidacion_id
                      where fv.asignacion_id = c.asignacion_id and f.estado in ('registrada', 'aprobada'))
   order by 3, 7
$$;

create function public.erp_flete_liquidar(p_modalidad text, p_asignaciones uuid[], p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_terceros uuid[];
  v_id uuid;
  v_total numeric;
begin
  if not public.erp_liquida_fletes() then raise exception 'No tiene permiso para liquidar fletes.'; end if;
  create temp table if not exists erp_tmp_viajes (asignacion_id uuid, tercero_id uuid, monto numeric) on commit drop;
  delete from erp_tmp_viajes;
  insert into erp_tmp_viajes
  select p.asignacion_id, p.tercero_id, p.monto_bs from public.erp_fletes_pendientes() p where p.asignacion_id = any (p_asignaciones);
  if (select count(*) from erp_tmp_viajes) <> coalesce(cardinality(p_asignaciones), 0) or cardinality(p_asignaciones) = 0 then
    raise exception 'Algún viaje ya está liquidado, no está entregado o no tiene costo.';
  end if;
  select array_agg(distinct tercero_id), sum(monto) into v_terceros, v_total from erp_tmp_viajes;
  if cardinality(v_terceros) <> 1 or v_terceros[1] is null then
    raise exception 'Liquide los viajes de un solo transportista, y que esté ligado a un tercero.';
  end if;
  perform public.erp__exigir_documento(v_terceros[1]);
  if p_modalidad = 'viaje' and cardinality(p_asignaciones) <> 1 then raise exception 'Por viaje se liquida un viaje a la vez.'; end if;
  insert into public.erp_fletes (tercero_id, modalidad, total, nota) values (v_terceros[1], p_modalidad, v_total, nullif(btrim(p_nota), ''))
  returning id into v_id;
  insert into public.erp_flete_viajes (liquidacion_id, asignacion_id, monto) select v_id, asignacion_id, monto from erp_tmp_viajes;
  return v_id;
end $$;

create function public.erp_fletes_lista()
returns table (id uuid, numero bigint, tercero_id uuid, transportista text, modalidad text, viajes bigint, total numeric,
               estado text, registrado_por text, registrado_en timestamptz, motivo text, nota text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select f.id, f.numero, f.tercero_id, t.nombre, f.modalidad, (select count(*) from public.erp_flete_viajes v where v.liquidacion_id = f.id),
         f.total, f.estado, u.nombre, f.registrado_en, f.motivo, f.nota,
         f.estado = 'registrada' and public.erp_puede_aprobar('general', f.total, f.registrado_por)
    from public.erp_fletes f join public.terceros t on t.id = f.tercero_id left join public.usuarios u on u.id = f.registrado_por
   where public.erp_liquida_fletes()
   order by f.numero desc
$$;

create function public.erp_flete_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  f record;
begin
  select * into f from public.erp_fletes where id = p_id for update;
  if not found or f.estado <> 'registrada' then raise exception 'Esa liquidación ya fue decidida.'; end if;
  if not public.erp_puede_aprobar('general', f.total, f.registrado_por) then
    raise exception 'No le corresponde aprobar esta liquidación (desde Bs 20.000 aprueba el Gerente General; nadie aprueba lo que registró).';
  end if;
  if p_aprobar then
    update public.erp_fletes set estado = 'aprobada', aprobado_por = auth.uid(), aprobado_en = now() where id = p_id;
    perform public.erp__asentar(f.tercero_id, 'BOB', current_date, 'deuda',
      format('Fletes liquidación %s (%s viaje/s)', f.numero, (select count(*) from public.erp_flete_viajes where liquidacion_id = p_id)),
      f.total, 'flete', p_id);
  else
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_fletes set estado = 'rechazada', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
  end if;
end $$;

-- 7. Estiba --------------------------------------------------------------------------------------------------------
create table public.erp_estiba (
  id             uuid primary key default gen_random_uuid(),
  numero         bigint generated always as identity,
  cuadrilla_id   uuid not null references public.cuadrillas (id) on delete restrict,
  tercero_id     uuid not null references public.terceros (id) on delete restrict,
  modalidad      text not null check (modalidad in ('dia', 'acumulada')),
  total          numeric(14, 2) not null check (total > 0),
  nota           text check (nota is null or length(nota) <= 500),
  estado         text not null default 'registrada' check (estado in ('registrada', 'aprobada', 'rechazada', 'anulada')),
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  aprobado_por   uuid references public.usuarios (id) on delete set null,
  aprobado_en    timestamptz,
  motivo         text
);
create table public.erp_estiba_cargas (
  liquidacion_id uuid not null references public.erp_estiba (id) on delete cascade,
  asignacion_id  uuid not null references public.asignaciones (id) on delete restrict,
  cuadrilla_id   uuid not null references public.cuadrillas (id) on delete restrict,
  monto          numeric(14, 2) not null,
  primary key (liquidacion_id, asignacion_id, cuadrilla_id)
);
create index erp_estiba_cargas_asig_idx on public.erp_estiba_cargas (asignacion_id, cuadrilla_id);

create function public.erp_estiba_pendientes()
returns table (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select x.asignacion_id, x.cuadrilla_id, cu.tercero_id, cu.nombre, public.fecha_estiba(x.fin_carga), m.codigo, v.placa, x.monto
    from (
      select a.id as asignacion_id, q.cuadrilla_id, a.fin_carga, a.mision_id, a.vehiculo_id,
             round(public.monto_vivo_estiba(a.id, q.cuadrilla_id), 2) as monto
        from public.asignaciones a
        cross join lateral (select distinct c from unnest(array[a.cuadrilla_id, a.cuadrilla_relevo_id]) c where c is not null) q(cuadrilla_id)
       where a.fin_carga is not null and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1
    ) x
    join public.cuadrillas cu on cu.id = x.cuadrilla_id
    left join public.misiones m on m.id = x.mision_id
    left join public.vehiculos v on v.id = x.vehiculo_id
   where public.erp_registra() and x.monto > 0
     and not exists (select 1 from public.erp_estiba_cargas ec join public.erp_estiba e on e.id = ec.liquidacion_id
                      where ec.asignacion_id = x.asignacion_id and ec.cuadrilla_id = x.cuadrilla_id and e.estado in ('registrada', 'aprobada'))
   order by 4, 5
$$;

-- p_cargas: [{"asignacion_id": ..., "cuadrilla_id": ...}]
create function public.erp_estiba_liquidar(p_modalidad text, p_cargas jsonb, p_nota text) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_cuadrillas uuid[];
  v_tercero uuid;
  v_total numeric;
  v_id uuid;
  v_n integer := jsonb_array_length(coalesce(p_cargas, '[]'));
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para liquidar estiba.'; end if;
  create temp table if not exists erp_tmp_cargas (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, fecha date, monto numeric) on commit drop;
  delete from erp_tmp_cargas;
  insert into erp_tmp_cargas
  select p.asignacion_id, p.cuadrilla_id, p.tercero_id, p.fecha, p.monto_bs from public.erp_estiba_pendientes() p
   where exists (select 1 from jsonb_array_elements(p_cargas) j
                  where (j ->> 'asignacion_id')::uuid = p.asignacion_id and (j ->> 'cuadrilla_id')::uuid = p.cuadrilla_id);
  if v_n = 0 or (select count(*) from erp_tmp_cargas) <> v_n then raise exception 'Alguna carga ya está liquidada o no tiene monto.'; end if;
  select array_agg(distinct cuadrilla_id), max(tercero_id::text)::uuid, sum(monto) into v_cuadrillas, v_tercero, v_total from erp_tmp_cargas;
  if cardinality(v_cuadrillas) <> 1 then raise exception 'Liquide las cargas de una sola cuadrilla.'; end if;
  if v_tercero is null then raise exception 'La cuadrilla no está ligada a un tercero; regístrela primero.'; end if;
  perform public.erp__exigir_documento(v_tercero);
  if p_modalidad = 'dia' and (select count(distinct fecha) from erp_tmp_cargas) <> 1 then
    raise exception 'La liquidación del día lleva cargas de un solo día.';
  end if;
  insert into public.erp_estiba (cuadrilla_id, tercero_id, modalidad, total, nota)
  values (v_cuadrillas[1], v_tercero, p_modalidad, v_total, nullif(btrim(p_nota), '')) returning id into v_id;
  insert into public.erp_estiba_cargas (liquidacion_id, asignacion_id, cuadrilla_id, monto)
  select v_id, asignacion_id, cuadrilla_id, monto from erp_tmp_cargas;
  return v_id;
end $$;

create function public.erp_estiba_lista()
returns table (id uuid, numero bigint, tercero_id uuid, cuadrilla text, modalidad text, cargas bigint, total numeric, estado text,
               registrado_por text, registrado_en timestamptz, motivo text, nota text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select e.id, e.numero, e.tercero_id, cu.nombre, e.modalidad, (select count(*) from public.erp_estiba_cargas c where c.liquidacion_id = e.id),
         e.total, e.estado, u.nombre, e.registrado_en, e.motivo, e.nota,
         e.estado = 'registrada' and public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
    from public.erp_estiba e join public.cuadrillas cu on cu.id = e.cuadrilla_id left join public.usuarios u on u.id = e.registrado_por
   where public.erp_registra()
   order by e.numero desc
$$;

create function public.erp_estiba_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  e record;
begin
  select * into e from public.erp_estiba where id = p_id for update;
  if not found or e.estado <> 'registrada' then raise exception 'Esa liquidación ya fue decidida.'; end if;
  if not public.erp_puede_aprobar('estiba', e.total, e.registrado_por) then
    raise exception 'La estiba la aprueba el Jefe administrativo financiero o el Gerente General, y nadie aprueba lo que registró.';
  end if;
  if p_aprobar then
    update public.erp_estiba set estado = 'aprobada', aprobado_por = auth.uid(), aprobado_en = now() where id = p_id;
    perform public.erp__asentar(e.tercero_id, 'BOB', current_date, 'deuda',
      format('Estiba liquidación %s (%s)', e.numero, case e.modalidad when 'dia' then 'del día' else 'acumulada' end), e.total, 'estiba', p_id);
  else
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_estiba set estado = 'rechazada', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
  end if;
end $$;

-- 8. Anticipos y pagos -------------------------------------------------------------------------------------------
create function public.erp_saldo(p_tercero uuid, p_moneda text) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(monto), 0) from public.erp_libro where tercero_id = p_tercero and moneda = p_moneda
$$;

create function public.erp_pago_registrar(p jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_tipo text := p ->> 'tipo';
  v_tercero uuid := (p ->> 'tercero_id')::uuid;
  v_benef uuid := coalesce(nullif(p ->> 'beneficiario_id', '')::uuid, (p ->> 'tercero_id')::uuid);
  v_moneda text := p ->> 'moneda';
  v_monto numeric := round((p ->> 'monto')::numeric, 2);
  v_medio text := p ->> 'medio';
  v_origen_tipo text := nullif(p ->> 'origen_tipo', '');
  v_origen uuid := nullif(p ->> 'origen_id', '')::uuid;
  v_en_tramite numeric;
  v_id uuid;
begin
  if not (public.erp_registra() or (v_origen_tipo = 'flete' and public.erp_liquida_fletes())) then
    raise exception 'No tiene permiso para registrar pagos.';
  end if;
  if v_tipo not in ('anticipo', 'pago') then raise exception 'Elija anticipo o pago.'; end if;
  if coalesce(v_monto, 0) <= 0 then raise exception 'Escriba el monto.'; end if;
  if not exists (select 1 from public.terceros where id = v_tercero and activo) or not exists (select 1 from public.terceros where id = v_benef and activo) then
    raise exception 'Elija a quién se paga.';
  end if;
  perform public.erp__exigir_documento(v_tercero);
  perform public.erp__exigir_documento(v_benef);
  if v_origen_tipo is not null and not exists (
       select 1 from public.erp_lotes_soya where v_origen_tipo = 'soya' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_compras where v_origen_tipo = 'compra' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_fletes where v_origen_tipo = 'flete' and id = v_origen and tercero_id = v_tercero
       union all select 1 from public.erp_estiba where v_origen_tipo = 'estiba' and id = v_origen and tercero_id = v_tercero) then
    raise exception 'Ese documento no es de este tercero.';
  end if;
  if v_medio = 'efectivo' and public.erp_bs(v_moneda, v_monto) >= 50000 then
    raise exception 'Desde Bs 50.000 el pago va por banco, no en efectivo.';
  end if;
  if v_tipo = 'pago' then
    select coalesce(sum(monto), 0) into v_en_tramite from public.erp_pagos
     where tercero_id = v_tercero and moneda = v_moneda and tipo = 'pago' and estado in ('registrado', 'aprobado');
    if v_monto + v_en_tramite > public.erp_saldo(v_tercero, v_moneda) then
      raise exception 'El pago supera lo que se le debe (% %, con lo que ya está en trámite). Si es adelantado, regístrelo como anticipo.',
        public.erp_saldo(v_tercero, v_moneda) - v_en_tramite, v_moneda;
    end if;
  end if;
  insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, origen_tipo, origen_id, fecha, moneda, monto, medio, nota)
  values (v_tipo, v_tercero, v_benef, v_origen_tipo, v_origen, coalesce((p ->> 'fecha')::date, current_date), v_moneda, v_monto, v_medio,
          nullif(btrim(p ->> 'nota'), ''))
  returning id into v_id;
  return v_id;
end $$;

create function public.erp_pagos_lista(p_estado text default null)
returns table (id uuid, numero bigint, tipo text, tercero_id uuid, tercero text, beneficiario text, origen_tipo text, origen_id uuid,
               fecha date, moneda text, monto numeric, medio text, nota text, estado text, registrado_por text, aprobado_por text,
               cuenta text, referencia text, motivo text, puedo_aprobar boolean, puedo_pagar boolean)
language sql stable security definer set search_path = public as $$
  select g.id, g.numero, g.tipo, g.tercero_id, t.nombre, b.nombre, g.origen_tipo, g.origen_id, g.fecha, g.moneda, g.monto, g.medio, g.nota,
         g.estado, ur.nombre, ua.nombre,
         (select c.banco || ' · ' || c.numero from public.erp_cuentas_bancarias c where c.id = coalesce(g.cuenta_id,
            (select c2.id from public.erp_cuentas_bancarias c2 where c2.tercero_id = g.beneficiario_id and c2.vigente))),
         g.referencia, g.motivo,
         g.estado = 'registrado' and public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end,
                                                              public.erp_bs(g.moneda, g.monto), g.registrado_por),
         g.estado = 'aprobado' and public.erp_paga()
    from public.erp_pagos g
    join public.terceros t on t.id = g.tercero_id
    join public.terceros b on b.id = g.beneficiario_id
    left join public.usuarios ur on ur.id = g.registrado_por
    left join public.usuarios ua on ua.id = g.aprobado_por
   where public.erp_acceso() and (p_estado is null or g.estado = p_estado)
     and (g.origen_tipo is distinct from 'estiba' or public.erp_registra())
   order by g.numero desc
$$;

create function public.erp_pago_decidir(p_id uuid, p_aprobar boolean, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
  v_cuenta uuid;
begin
  select * into g from public.erp_pagos where id = p_id for update;
  if not found or g.estado <> 'registrado' then raise exception 'Ese pago ya fue decidido.'; end if;
  if not public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por) then
    raise exception 'No le corresponde aprobar este pago (desde Bs 20.000 aprueba el Gerente General; nadie aprueba lo que registró).';
  end if;
  if not p_aprobar then
    if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo del rechazo.'; end if;
    update public.erp_pagos set estado = 'rechazado', aprobado_por = auth.uid(), aprobado_en = now(), motivo = btrim(p_motivo) where id = p_id;
    return;
  end if;
  if g.medio in ('transferencia', 'deposito') then
    select id into v_cuenta from public.erp_cuentas_bancarias where tercero_id = g.beneficiario_id and vigente;
    if v_cuenta is null then raise exception 'El beneficiario no tiene cuenta bancaria registrada.'; end if;
  end if;
  update public.erp_pagos set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), cuenta_id = v_cuenta where id = p_id;
end $$;

-- Marca pagado (lo hacen el Jefe administrativo financiero o el Gerente General). Recién ahí baja la deuda en el libro.
create function public.erp_pago_pagado(p_id uuid, p_referencia text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
begin
  if not public.erp_paga() then raise exception 'Los pagos los hacen el Jefe administrativo financiero o el Gerente General.'; end if;
  select * into g from public.erp_pagos where id = p_id for update;
  if not found or g.estado <> 'aprobado' then raise exception 'Solo se paga lo aprobado.'; end if;
  if g.cuenta_id is not null and not exists (select 1 from public.erp_cuentas_bancarias where id = g.cuenta_id and vigente) then
    raise exception 'La cuenta bancaria cambió después de la firma: hay que volver a aprobar el pago.';
  end if;
  if g.medio <> 'efectivo' and nullif(btrim(p_referencia), '') is null then
    raise exception 'Anote el número de transferencia, cheque o comprobante.';
  end if;
  update public.erp_pagos set estado = 'pagado', pagado_por = auth.uid(), pagado_en = now(), referencia = nullif(btrim(p_referencia), '')
   where id = p_id;
  perform public.erp__asentar(g.tercero_id, g.moneda, current_date, g.tipo,
    format('%s %s%s%s', case g.tipo when 'anticipo' then 'Anticipo' else 'Pago' end, g.numero,
           case when g.beneficiario_id <> g.tercero_id then ' a ' || (select nombre from public.terceros where id = g.beneficiario_id) else '' end,
           coalesce(' · ' || nullif(btrim(p_referencia), ''), '')),
    -g.monto, 'pago', p_id);
end $$;

create function public.erp_pago_anular(p_id uuid, p_motivo text) returns void
language plpgsql security definer set search_path = public as $$
declare
  g record;
begin
  if not public.erp_registra() then raise exception 'No tiene permiso para anular pagos.'; end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then raise exception 'Escriba el motivo de la anulación.'; end if;
  select * into g from public.erp_pagos where id = p_id for update;
  if not found or g.estado not in ('registrado', 'aprobado') then raise exception 'Solo se anula un pago que todavía no se hizo.'; end if;
  update public.erp_pagos set estado = 'anulado', motivo = btrim(p_motivo) where id = p_id;
end $$;

-- 9. Consultas: libro, saldos y bandeja de firmas ------------------------------------------------------------------
create function public.erp_saldos()
returns table (tercero_id uuid, nombre text, roles text[], saldo_bob numeric, saldo_usd numeric, soya_kg_sin_precio numeric,
               soya_lotes_sin_precio bigint, ultimo_movimiento date)
language sql stable security definer set search_path = public as $$
  with mov as (
    select l.tercero_id, sum(l.monto) filter (where l.moneda = 'BOB') bob, sum(l.monto) filter (where l.moneda = 'USD') usd, max(l.fecha) ult
      from public.erp_libro l
     where public.erp_acceso() and (l.origen_tipo <> 'estiba' or public.erp_registra())
     group by 1
  ), soya as (
    select s.tercero_id, sum(public.erp_kilos_recepcion(c.recepcion_id)) kg, count(distinct s.id) lotes
      from public.erp_lotes_soya s join public.erp_lote_camiones c on c.lote_id = s.id
     where public.erp_acceso() and s.estado <> 'aprobado'
     group by 1
  )
  select t.id, t.nombre, public.erp_roles_tercero(t.id), coalesce(m.bob, 0), coalesce(m.usd, 0), coalesce(s.kg, 0), coalesce(s.lotes, 0), m.ult
    from public.terceros t
    left join mov m on m.tercero_id = t.id
    left join soya s on s.tercero_id = t.id
   where public.erp_acceso() and (m.tercero_id is not null or s.tercero_id is not null)
   order by coalesce(s.kg, 0) > 0 desc, abs(coalesce(m.bob, 0)) + abs(coalesce(m.usd, 0)) desc, t.nombre
$$;

create function public.erp_libro_tercero(p_tercero uuid)
returns table (id uuid, fecha date, tipo text, concepto text, moneda text, monto numeric, saldo numeric, origen_tipo text,
               origen_id uuid, registrado_por text, registrado_en timestamptz)
language sql stable security definer set search_path = public as $$
  select l.id, l.fecha, l.tipo, l.concepto, l.moneda, l.monto,
         sum(l.monto) over (partition by l.moneda order by l.fecha, l.registrado_en, l.id),
         l.origen_tipo, l.origen_id, u.nombre, l.registrado_en
    from public.erp_libro l left join public.usuarios u on u.id = l.registrado_por
   where public.erp_acceso() and l.tercero_id = p_tercero and (l.origen_tipo <> 'estiba' or public.erp_registra())
   order by l.moneda, l.fecha, l.registrado_en, l.id
$$;

-- Todo lo que espera firma, con quién lo puede aprobar ahora.
create function public.erp_pendientes()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric,
               registrado_por text, registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'soya_precio'::text, l.id, l.numero, t.nombre,
           format('Precio de soya: %s kg a %s %s/t', (select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id), l.precio_t, l.moneda),
           l.moneda, round((select sum(public.erp_kilos_recepcion(c.recepcion_id)) from public.erp_lote_camiones c where c.lote_id = l.id) / 1000 * l.precio_t, 2),
           u.nombre, l.precio_registrado_en, 'Gerente General'::text, public.erp_puede_aprobar('soya', null, l.precio_registrado_por)
      from public.erp_lotes_soya l join public.terceros t on t.id = l.tercero_id left join public.usuarios u on u.id = l.precio_registrado_por
     where l.estado = 'en_precio' and l.precio_t is not null
    union all
    select 'soya_ajuste', a.id, l.numero, t.nombre, format('Ajuste de %s: %s', a.tipo, a.motivo), l.moneda, a.monto, u.nombre, a.registrado_en,
           'Gerente General', public.erp_puede_aprobar('soya', null, a.registrado_por)
      from public.erp_lote_ajustes a join public.erp_lotes_soya l on l.id = a.lote_id join public.terceros t on t.id = l.tercero_id
      left join public.usuarios u on u.id = a.registrado_por
     where a.estado = 'propuesto'
    union all
    select 'compra', k.id, k.numero, t.nombre, case when k.con_oc then 'Orden de compra' else 'Compra' end || coalesce(' · ' || k.area, ''),
           k.moneda, k.total, u.nombre, k.registrado_en,
           case when public.erp_bs(k.moneda, k.total) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', public.erp_bs(k.moneda, k.total), k.registrado_por)
      from public.erp_compras k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado = 'registrada'
    union all
    select 'flete', f.id, f.numero, t.nombre, 'Liquidación de fletes (' || f.modalidad || ')', 'BOB', f.total, u.nombre, f.registrado_en,
           case when f.total >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar('general', f.total, f.registrado_por)
      from public.erp_fletes f join public.terceros t on t.id = f.tercero_id left join public.usuarios u on u.id = f.registrado_por
     where f.estado = 'registrada'
    union all
    select 'estiba', e.id, e.numero, t.nombre, 'Liquidación de estiba (' || e.modalidad || ')', 'BOB', e.total, u.nombre, e.registrado_en,
           'Jefe adm. financiero o Gerente General', public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
      from public.erp_estiba e join public.terceros t on t.id = e.tercero_id left join public.usuarios u on u.id = e.registrado_por
     where e.estado = 'registrada' and public.erp_registra()
    union all
    select 'pago', g.id, g.numero, t.nombre, initcap(g.tipo) || ' · ' || g.medio || case when g.beneficiario_id <> g.tercero_id then ' · a ' || b.nombre else '' end,
           g.moneda, g.monto, u.nombre, g.registrado_en,
           case when g.origen_tipo = 'estiba' then 'Jefe adm. financiero o Gerente General'
                when public.erp_bs(g.moneda, g.monto) >= 20000 then 'Gerente General' else 'Jefe adm. financiero' end,
           public.erp_puede_aprobar(case when g.origen_tipo = 'estiba' then 'estiba' else 'general' end, public.erp_bs(g.moneda, g.monto), g.registrado_por)
      from public.erp_pagos g join public.terceros t on t.id = g.tercero_id join public.terceros b on b.id = g.beneficiario_id
      left join public.usuarios u on u.id = g.registrado_por
     where g.estado = 'registrado' and (g.origen_tipo is distinct from 'estiba' or public.erp_registra())
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

-- Lo que ve la pantalla para decidir qué mostrar.
create function public.erp_yo() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('cargo', public.erp_cargo(), 'acceso', public.erp_acceso(), 'terceros', public.erp_puede_terceros(),
                            'registra', public.erp_registra(), 'fletes', public.erp_liquida_fletes(), 'paga', public.erp_paga(),
                            'asigna_cargos', coalesce(public.erp_cargo() = 'gerente_general', false)
                              or (public.es_administrador() and not exists (select 1 from public.erp_cargos where cargo = 'gerente_general')))
$$;

-- 10. Seguridad: lectura solo con acceso al ERP; nadie escribe directo en las tablas. ---------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['erp_cargos', 'erp_tercero_roles', 'erp_cuentas_bancarias', 'erp_avisos', 'erp_libro', 'erp_compras',
                           'erp_compra_lineas', 'erp_lotes_soya', 'erp_lote_camiones', 'erp_lote_ajustes', 'erp_fletes',
                           'erp_flete_viajes', 'erp_estiba', 'erp_estiba_cargas', 'erp_pagos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('revoke insert, update, delete, truncate on public.%I from authenticated', t);
    execute format('create policy %I on public.%I for select to authenticated using (%s)', t || '_leer', t,
                   case when t in ('erp_estiba', 'erp_estiba_cargas') then 'public.erp_registra()'
                        when t = 'erp_avisos' then 'coalesce(public.erp_cargo() = ''gerente_general'', false)'
                        when t = 'erp_tercero_roles' then 'public.erp_puede_terceros()'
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

-- 11. Cargo inicial: Ronald, Gerente General (los demás los asigna él desde la pantalla).
insert into public.erp_cargos (usuario_id, cargo)
select id, 'gerente_general' from public.usuarios where nombre = 'Ronald' and rol = 'administrador' and activo
on conflict do nothing;
