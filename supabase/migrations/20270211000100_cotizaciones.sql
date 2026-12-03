-- Flujo comercial V1a: cotizaciones (= proformas) que terminan en el pedido (plan aprobado por Ronald el 2026-12-03,
-- con las mejoras 2, 4 y 5).
--  * Una cotización es la proforma: un solo registro con versiones (v1, v2…) sobre el mismo número.
--  * Estados: borrador → (espera a gerencia si el precio queda bajo el piso) → enviada → aprobada / perdida.
--    «Vencida» se calcula: enviada y pasada su fecha de vencimiento.
--  * Al emitir recibe el número real NNN/AA (138/26), que continúa desde la última proforma hecha a mano;
--    congela el tipo de cambio del día y copia los datos del exportador. Después ya no se edita: se crea otra versión.
--  * Vence en días hábiles (lunes a viernes sin feriados), 2 por defecto.
--  * Aprobar exige una constancia del cliente: un documento subido (proforma firmada, correo o captura de
--    WhatsApp) o, si aprobó por teléfono, una nota con fecha y nombre de quien aprobó.
--  * «Generar pedido» crea el pedido con los mismos datos, sus condiciones comerciales y los documentos.
--  * Datos del exportador, validez, recargo por retraso en el recojo y número inicial en Configuración
--    (solo el administrador los cambia). Precios de referencia con piso por producto. Ficha técnica por producto.
--  * Plantilla del contrato con número de versión (la usa V1b); la versión 1 queda en borrador hasta la
--    revisión del abogado.
-- No toca datos existentes. Reversión: supabase/revertir/20270211000100_cotizaciones.sql
set search_path = public, extensions;

-- ---------------------------------------------------------------------------
-- Configuración comercial (en la tabla configuracion existente)
-- ---------------------------------------------------------------------------
insert into public.configuracion (clave, valor) values
  ('exportador', jsonb_build_object('razon_social', 'Industrias Reynales', 'nit', '', 'direccion', '', 'ciudad', '', 'pais', 'Bolivia',
                                    'telefono', '', 'correo', '', 'banco', '', 'cuenta', '', 'swift', '', 'firmante', '',
                                    'cargo', 'Gerente General', 'lugar_emision', '')),
  ('cotizacion_validez_dias_habiles', '2'),
  ('recargo_recojo', '{"pct_semana": 1, "tope_pct": 10}'),
  ('proforma_numero_inicial', jsonb_build_object('anio', extract(year from now() at time zone 'America/La_Paz')::int, 'ultimo', 0))
on conflict (clave) do nothing;

create or replace function public.config_comercial(p_clave text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select valor from public.configuracion where clave = p_clave
$$;

-- Solo el administrador: {exportador?, validez_dias_habiles?, recargo_recojo?, numero_inicial?}
create or replace function public.fijar_config_comercial(p_datos jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_validez integer := nullif(p_datos ->> 'validez_dias_habiles', '')::integer;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia la configuración comercial.';
  end if;
  if p_datos ? 'exportador' then
    if jsonb_typeof(p_datos -> 'exportador') <> 'object' or length(btrim(coalesce(p_datos #>> '{exportador,razon_social}', ''))) < 3 then
      raise exception 'Anote la razón social del exportador.';
    end if;
    update public.configuracion set valor = p_datos -> 'exportador', actualizado_en = now() where clave = 'exportador';
  end if;
  if v_validez is not null then
    if v_validez not between 1 and 30 then raise exception 'La validez va de 1 a 30 días hábiles.'; end if;
    update public.configuracion set valor = to_jsonb(v_validez), actualizado_en = now() where clave = 'cotizacion_validez_dias_habiles';
  end if;
  if p_datos ? 'recargo_recojo' then
    if coalesce((p_datos #>> '{recargo_recojo,pct_semana}')::numeric, -1) not between 0 and 10
       or coalesce((p_datos #>> '{recargo_recojo,tope_pct}')::numeric, -1) not between 0 and 50 then
      raise exception 'El recargo va de 0 %% a 10 %% por semana, con tope de hasta 50 %%.';
    end if;
    update public.configuracion set valor = p_datos -> 'recargo_recojo', actualizado_en = now() where clave = 'recargo_recojo';
  end if;
  if p_datos ? 'numero_inicial' then
    if coalesce((p_datos #>> '{numero_inicial,ultimo}')::integer, -1) not between 0 and 9998
       or coalesce((p_datos #>> '{numero_inicial,anio}')::integer, 0) not between 2025 and 2100 then
      raise exception 'Anote el año y el último número de proforma hecho a mano (0 a 9998).';
    end if;
    if exists (select 1 from public.proforma_numeros where anio = (p_datos #>> '{numero_inicial,anio}')::integer) then
      raise exception 'Ese año ya tiene proformas emitidas por el sistema: el número sigue solo.';
    end if;
    update public.configuracion set valor = p_datos -> 'numero_inicial', actualizado_en = now() where clave = 'proforma_numero_inicial';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Feriados y días hábiles (lunes a viernes sin feriados)
-- ---------------------------------------------------------------------------
create table public.feriados (
  fecha  date primary key,
  nombre text not null check (length(btrim(nombre)) between 2 and 80)
);
comment on table public.feriados is 'Feriados para contar días hábiles (validez de las cotizaciones). Los carga el administrador.';
alter table public.feriados enable row level security;
create policy feriados_leer on public.feriados for select to authenticated using (public.es_personal());
revoke all on public.feriados from anon;
revoke insert, update, delete on public.feriados from authenticated;
-- Feriados nacionales de Bolivia (a revisar cada año; los departamentales los suma el administrador).
insert into public.feriados (fecha, nombre) values
  ('2026-12-25', 'Navidad'),
  ('2027-01-01', 'Año Nuevo'), ('2027-01-22', 'Día del Estado Plurinacional'),
  ('2027-02-08', 'Carnaval'), ('2027-02-09', 'Carnaval'), ('2027-03-26', 'Viernes Santo'),
  ('2027-05-01', 'Día del Trabajo'), ('2027-05-27', 'Corpus Christi'), ('2027-06-21', 'Año Nuevo Andino Amazónico'),
  ('2027-08-06', 'Día de la Independencia'), ('2027-11-02', 'Todos Santos'), ('2027-12-25', 'Navidad')
on conflict (fecha) do nothing;

create or replace function public.fijar_feriado(p_fecha date, p_nombre text, p_quitar boolean default false)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia los feriados.';
  end if;
  if p_quitar then
    delete from public.feriados where fecha = p_fecha;
  else
    insert into public.feriados (fecha, nombre) values (p_fecha, btrim(p_nombre))
    on conflict (fecha) do update set nombre = excluded.nombre;
  end if;
end $$;

create or replace function public.sumar_dias_habiles(p_desde date, p_dias integer)
returns date language plpgsql stable security definer
set search_path = public as $$
declare
  d date := p_desde;
  n integer := 0;
begin
  while n < greatest(p_dias, 0) loop
    d := d + 1;
    if extract(isodow from d) < 6 and not exists (select 1 from public.feriados where fecha = d) then
      n := n + 1;
    end if;
  end loop;
  return d;
end $$;

-- ---------------------------------------------------------------------------
-- Precios de referencia con piso (hasta la lista de precios de V3)
-- ---------------------------------------------------------------------------
create table public.precios_referencia (
  producto_id    uuid primary key references public.productos (id) on delete cascade,
  precio_lista   numeric(12, 2) check (precio_lista is null or precio_lista > 0),
  precio_piso    numeric(12, 2) check (precio_piso is null or precio_piso > 0),
  incoterm       text,
  nota           text check (nota is null or length(nota) <= 200),
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.precios_referencia is 'Precio de lista y piso en USD por tonelada por producto. Bajo el piso, la cotización espera a gerencia.';
alter table public.precios_referencia enable row level security;
create policy precios_referencia_leer on public.precios_referencia for select to authenticated
  using (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.es_comercial());
revoke all on public.precios_referencia from anon;
revoke insert, update, delete on public.precios_referencia from authenticated;

create or replace function public.fijar_precio_referencia(p_producto uuid, p_lista numeric, p_piso numeric, p_incoterm text, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo el administrador o gerencia fijan precios de referencia.';
  end if;
  if p_lista is not null and p_piso is not null and p_piso > p_lista then
    raise exception 'El piso no puede ser mayor que el precio de lista.';
  end if;
  insert into public.precios_referencia (producto_id, precio_lista, precio_piso, incoterm, nota, actualizado_en, actualizado_por)
  values (p_producto, p_lista, p_piso, nullif(btrim(coalesce(p_incoterm, '')), ''), nullif(btrim(coalesce(p_nota, '')), ''), now(), auth.uid())
  on conflict (producto_id) do update
     set precio_lista = excluded.precio_lista, precio_piso = excluded.precio_piso, incoterm = excluded.incoterm,
         nota = excluded.nota, actualizado_en = now(), actualizado_por = auth.uid();
end $$;

-- ---------------------------------------------------------------------------
-- Ficha técnica por producto (archivo en «comercial»: productos/<producto>/<archivo>)
-- ---------------------------------------------------------------------------
create table public.fichas_tecnicas (
  id          uuid primary key default gen_random_uuid(),
  producto_id uuid not null references public.productos (id) on delete cascade,
  version     text not null check (length(btrim(version)) between 1 and 30),
  ruta        text not null unique,
  sha256      text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  bytes       integer not null check (bytes > 0 and bytes <= 10485760),
  subida_por  uuid default auth.uid() references public.usuarios (id) on delete set null,
  subida_en   timestamptz not null default now(),
  vigente     boolean not null default true
);
create unique index fichas_tecnicas_vigente on public.fichas_tecnicas (producto_id) where vigente;
alter table public.fichas_tecnicas enable row level security;
create policy fichas_tecnicas_leer on public.fichas_tecnicas for select to authenticated using (public.es_personal());
revoke all on public.fichas_tecnicas from anon;
revoke insert, update, delete on public.fichas_tecnicas from authenticated;

create or replace function public.registrar_ficha_tecnica(p_producto uuid, p_version text, p_ruta text, p_sha256 text, p_bytes integer)
returns uuid language plpgsql security definer
set search_path = public as $$
declare v_id uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador sube fichas técnicas.';
  end if;
  if split_part(p_ruta, '/', 1) <> 'productos' or split_part(p_ruta, '/', 2) <> p_producto::text then
    raise exception 'La ruta del archivo no corresponde a este producto.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el archivo subido. Vuelva a intentarlo.';
  end if;
  update public.fichas_tecnicas set vigente = false where producto_id = p_producto and vigente;
  insert into public.fichas_tecnicas (producto_id, version, ruta, sha256, bytes)
  values (p_producto, btrim(p_version), p_ruta, lower(p_sha256), p_bytes) returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Plantilla del contrato (con versión; V1b la usa para el contrato de una hoja)
-- ---------------------------------------------------------------------------
create table public.plantillas_contrato (
  version      integer primary key check (version > 0),
  estado       text not null default 'borrador' check (estado in ('borrador', 'vigente', 'reemplazada')),
  clausulas    jsonb not null check (jsonb_typeof(clausulas) = 'array'),
  nota         text,
  creada_en    timestamptz not null default now(),
  creada_por   uuid default auth.uid() references public.usuarios (id) on delete set null,
  publicada_en timestamptz,
  publicada_por uuid references public.usuarios (id) on delete set null
);
comment on table public.plantillas_contrato is
  'Cláusulas fijas del contrato de compraventa. {campo} se llena con los datos de la cotización. Solo el administrador publica una versión.';
create unique index plantillas_contrato_vigente on public.plantillas_contrato ((true)) where estado = 'vigente';
alter table public.plantillas_contrato enable row level security;
create policy plantillas_contrato_leer on public.plantillas_contrato for select to authenticated
  using (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia') or public.es_comercial());
revoke all on public.plantillas_contrato from anon;
revoke insert, update, delete on public.plantillas_contrato from authenticated;
insert into public.plantillas_contrato (version, estado, clausulas, nota, creada_por) values (1, 'borrador', $j$[
  {"titulo": "Características", "texto": "Según ficha técnica adjunta. Certificado de peso y calidad emitido por certificadora acordada entre las partes."},
  {"titulo": "Despacho", "texto": "Embarques parciales permitidos. Por cada semana de retraso del comprador en el recojo se aplica un recargo de {recargo_pct_semana} % del valor, hasta un máximo de {recargo_tope_pct} %."},
  {"titulo": "Entrega de documentos", "texto": "El comprador responde por los documentos de exportación que le correspondan (CRT, DEX, MIC/DTA) dentro de los 25 días siguientes a cada despacho."},
  {"titulo": "Reclamos", "texto": "Por escrito, dentro de los 10 días de recibida la carga, con el certificado de calidad como referencia."},
  {"titulo": "Fuerza mayor", "texto": "Bloqueos de carreteras, cierre de frontera o disposiciones de autoridad suspenden los plazos mientras duren, sin penalidad para ninguna de las partes."},
  {"titulo": "Ley y controversias", "texto": "Este contrato se rige por la ley boliviana. Las controversias se resolverán por conciliación y, de no lograrse, por arbitraje."}
]$j$::jsonb, 'Texto tomado del contrato modelo 420/2026. Pendiente de revisión del abogado.', null);

create or replace function public.guardar_plantilla_contrato(p_clausulas jsonb, p_nota text, p_publicar boolean)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_version integer;
  c jsonb;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador cambia la plantilla del contrato.';
  end if;
  if jsonb_typeof(p_clausulas) <> 'array' or jsonb_array_length(p_clausulas) = 0 then
    raise exception 'La plantilla necesita al menos una cláusula.';
  end if;
  for c in select * from jsonb_array_elements(p_clausulas) loop
    if length(btrim(coalesce(c ->> 'titulo', ''))) < 3 or length(btrim(coalesce(c ->> 'texto', ''))) < 10 then
      raise exception 'Cada cláusula necesita título y texto.';
    end if;
  end loop;
  select coalesce(max(version), 0) + 1 into v_version from public.plantillas_contrato;
  if p_publicar then
    update public.plantillas_contrato set estado = 'reemplazada' where estado = 'vigente';
  end if;
  insert into public.plantillas_contrato (version, estado, clausulas, nota, publicada_en, publicada_por)
  values (v_version, case when p_publicar then 'vigente' else 'borrador' end, p_clausulas, nullif(btrim(coalesce(p_nota, '')), ''),
          case when p_publicar then now() end, case when p_publicar then auth.uid() end);
  return v_version;
end $$;

-- ---------------------------------------------------------------------------
-- Cotizaciones
-- ---------------------------------------------------------------------------
create table public.proforma_numeros (
  anio   integer primary key,
  ultimo integer not null check (ultimo >= 0)
);
alter table public.proforma_numeros enable row level security;
revoke all on public.proforma_numeros from anon, authenticated;

create table public.cotizaciones (
  id                  uuid primary key default gen_random_uuid(),
  anio                integer,
  numero              integer,
  version             integer not null default 1 check (version between 1 and 99),
  anterior_id         uuid references public.cotizaciones (id) on delete set null,
  estado              text not null default 'borrador'
                      check (estado in ('borrador', 'pendiente_aprobacion', 'enviada', 'aprobada', 'perdida', 'reemplazada')),
  cliente_id          uuid not null references public.clientes (id) on delete restrict,
  contacto            text check (contacto is null or length(contacto) <= 120),
  comercial_id        uuid references public.usuarios (id) on delete set null default auth.uid(),
  producto_id         uuid not null references public.productos (id) on delete restrict,
  presentacion        text check (presentacion is null or length(presentacion) <= 60),
  toneladas           numeric(10, 2) not null check (toneladas > 0),
  tolerancia_pct      numeric(4, 2) check (tolerancia_pct is null or tolerancia_pct between 0 and 20),
  incoterm            text not null check (incoterm in ('EXW', 'FCA', 'CPT', 'CIP', 'DAP', 'DPU', 'DDP', 'FAS', 'FOB', 'CFR', 'CIF')),
  lugar_id            uuid not null references public.ubicaciones (id) on delete restrict,
  despacho_desde      date,
  despacho_hasta      date not null,
  precio_base         numeric(12, 2) not null check (precio_base > 0),
  moneda              text not null default 'USD' check (moneda in ('USD', 'BOB')),
  tipo_cambio         numeric(8, 4),
  terminos_pago       text not null check (terminos_pago in ('anticipado', 'anticipo_y_saldo', 'credito', 'contra_documentos')),
  anticipo_pct        numeric(5, 2),
  saldo_dias          smallint,
  medio_pago          text not null check (medio_pago in ('transferencia', 'carta_credito', 'cheque', 'efectivo', 'otro')),
  seguro              text not null default 'comprador' check (seguro in ('comprador', 'vendedor', 'no_aplica')),
  recargo_pct_semana  numeric(4, 2),
  recargo_tope_pct    numeric(4, 2),
  validez_dias        smallint not null default 2 check (validez_dias between 1 and 30),
  proximo_seguimiento timestamptz,
  nota_interna        text check (nota_interna is null or length(nota_interna) <= 500),
  -- Al emitir (fijo desde entonces)
  emitida_en          timestamptz,
  emitida_por         uuid references public.usuarios (id) on delete set null,
  vence_el            date,
  exportador          jsonb,
  precio_piso         numeric(12, 2),
  -- Autorización de gerencia (precio bajo el piso)
  autorizada_en       timestamptz,
  autorizada_por      uuid references public.usuarios (id) on delete set null,
  nota_autorizacion   text,
  -- Cierre
  aprobada_en         timestamptz,
  aprobada_registro   uuid references public.usuarios (id) on delete set null,
  aprobacion_tipo     text check (aprobacion_tipo in ('documento', 'telefono')),
  aprobacion_nota     text,
  perdida_motivo      text check (perdida_motivo in ('precio', 'plazo', 'calidad', 'competidor', 'no_compro', 'flete', 'pago', 'vencida', 'otro')),
  perdida_detalle     text,
  pedido_id           uuid references public.pedidos (id) on delete set null,
  creado_en           timestamptz not null default now(),
  actualizado_en      timestamptz not null default now(),
  unique (anio, numero, version),
  check (despacho_desde is null or despacho_desde <= despacho_hasta)
);
comment on table public.cotizaciones is 'Cotización = proforma. Número NNN/AA al emitir; versiones sobre el mismo número.';
create index cotizaciones_cliente on public.cotizaciones (cliente_id, creado_en desc);
create index cotizaciones_estado on public.cotizaciones (estado, vence_el);
create unique index cotizaciones_pedido on public.cotizaciones (pedido_id) where pedido_id is not null;

create table public.cotizacion_descuentos (
  id            uuid primary key default gen_random_uuid(),
  cotizacion_id uuid not null references public.cotizaciones (id) on delete cascade,
  orden         smallint not null default 1,
  concepto      text not null check (length(btrim(concepto)) between 2 and 120),
  tipo          text not null check (tipo in ('monto_t', 'pct')),
  valor         numeric(10, 2) not null check (valor > 0)
);
create index cotizacion_descuentos_cot on public.cotizacion_descuentos (cotizacion_id, orden);

alter table public.cotizaciones enable row level security;
alter table public.cotizacion_descuentos enable row level security;
create policy cotizaciones_leer on public.cotizaciones for select to authenticated using (public.puede_ver_precio(cliente_id));
create policy cotizacion_descuentos_leer on public.cotizacion_descuentos for select to authenticated
  using (exists (select 1 from public.cotizaciones c where c.id = cotizacion_id and public.puede_ver_precio(c.cliente_id)));
revoke all on public.cotizaciones, public.cotizacion_descuentos from anon;
revoke insert, update, delete on public.cotizaciones, public.cotizacion_descuentos from authenticated;
create trigger cotizaciones_actualizado before update on public.cotizaciones
  for each row execute function public.tocar_actualizado_en();

alter table public.pedidos add column cotizacion_id uuid references public.cotizaciones (id) on delete set null;
do $$
declare c text;
begin
  for c in select conname from pg_constraint
            where conrelid = 'public.pedidos'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%origen%'
  loop
    execute format('alter table public.pedidos drop constraint %I', c);
  end loop;
end $$;
alter table public.pedidos add constraint pedidos_origen_check check (origen in ('manual', 'excel', 'cotizacion'));

-- Los documentos comerciales también pueden ser de una cotización (cotizaciones/<cotización>/<archivo>).
alter table public.documentos_comerciales alter column pedido_id drop not null,
  add column cotizacion_id uuid references public.cotizaciones (id) on delete cascade,
  add constraint documentos_comerciales_duenio check (pedido_id is not null or cotizacion_id is not null);
create index documentos_comerciales_cotizacion on public.documentos_comerciales (cotizacion_id) where cotizacion_id is not null;
drop policy documentos_comerciales_leer on public.documentos_comerciales;
create policy documentos_comerciales_leer on public.documentos_comerciales for select to authenticated
  using (exists (select 1 from public.pedidos p where p.id = pedido_id and public.puede_ver_precio(p.cliente_id))
         or exists (select 1 from public.cotizaciones c where c.id = cotizacion_id and public.puede_ver_precio(c.cliente_id)));

drop policy comercial_archivo_leer on storage.objects;
drop policy comercial_archivo_subir on storage.objects;
create policy comercial_archivo_leer on storage.objects for select to authenticated
  using (bucket_id = 'comercial' and (
           (split_part(name, '/', 1) = 'pedidos'
            and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_ver_precio(p.cliente_id)))
        or (split_part(name, '/', 1) = 'cotizaciones'
            and exists (select 1 from public.cotizaciones c where c.id::text = split_part(name, '/', 2) and public.puede_ver_precio(c.cliente_id)))
        or (split_part(name, '/', 1) = 'productos' and public.es_personal())));
create policy comercial_archivo_subir on storage.objects for insert to authenticated
  with check (bucket_id = 'comercial' and (
           (split_part(name, '/', 1) = 'pedidos'
            and exists (select 1 from public.pedidos p where p.id::text = split_part(name, '/', 2) and public.puede_editar_pedidos(p.cliente_id)))
        or (split_part(name, '/', 1) = 'cotizaciones'
            and exists (select 1 from public.cotizaciones c where c.id::text = split_part(name, '/', 2) and public.puede_editar_pedidos(c.cliente_id)))
        or (split_part(name, '/', 1) = 'productos' and (public.es_administrador() or public.tiene_perfil('administrador'))
            and exists (select 1 from public.productos x where x.id::text = split_part(name, '/', 2)))));

create or replace function public.registrar_documento_cotizacion(
  p_cotizacion uuid, p_tipo text, p_descripcion text, p_ruta text, p_sha256 text, p_bytes integer, p_mime text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_id uuid;
begin
  select cliente_id into v_cliente from public.cotizaciones where id = p_cotizacion;
  if v_cliente is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente suben documentos comerciales.';
  end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'cotizaciones' or split_part(p_ruta, '/', 2) <> p_cotizacion::text then
    raise exception 'La ruta del archivo no corresponde a esta cotización.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el archivo subido. Vuelva a intentarlo.';
  end if;
  insert into public.documentos_comerciales (cotizacion_id, pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
  values (p_cotizacion, (select pedido_id from public.cotizaciones where id = p_cotizacion), p_tipo,
          nullif(btrim(coalesce(p_descripcion, '')), ''), p_ruta, lower(p_sha256), p_bytes, p_mime)
  returning id into v_id;
  return v_id;
end $$;

-- Precio neto por tonelada: base menos descuentos (montos por tonelada y luego porcentajes sobre la base).
create or replace function public.precio_neto_cotizacion(p_id uuid)
returns numeric language sql stable security definer
set search_path = public as $$
  select round(c.precio_base
               - coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'monto_t'), 0)
               - c.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos where cotizacion_id = c.id and tipo = 'pct'), 0) / 100, 2)
    from public.cotizaciones c where c.id = p_id and public.puede_ver_precio(c.cliente_id)
$$;

-- Código visible: 138/26 (y «v2» aparte en pantalla).
create or replace function public.codigo_cotizacion(p_anio integer, p_numero integer)
returns text language sql immutable as $$
  select case when p_numero is null then null else lpad(p_numero::text, 3, '0') || '/' || lpad((p_anio % 100)::text, 2, '0') end
$$;

-- Número que recibiría la próxima proforma emitida hoy (solo para mostrarlo; el real se asigna al emitir).
create or replace function public.siguiente_numero_proforma()
returns text language sql stable security definer
set search_path = public as $$
  with h as (select extract(year from now() at time zone 'America/La_Paz')::integer as anio),
       ini as (select public.config_comercial('proforma_numero_inicial') as v)
  select public.codigo_cotizacion(h.anio,
           coalesce((select ultimo from public.proforma_numeros where anio = h.anio),
                    case when (ini.v ->> 'anio')::integer = h.anio then coalesce((ini.v ->> 'ultimo')::integer, 0) else 0 end) + 1)
    from h, ini
$$;

-- Crea (p_id null) o cambia una cotización en borrador, con sus descuentos.
-- p_datos: {cliente_id, contacto?, producto_id, presentacion?, toneladas, tolerancia_pct?, incoterm, lugar_id,
--           despacho_desde?, despacho_hasta, precio_base, moneda?, terminos_pago, anticipo_pct?, saldo_dias?, medio_pago,
--           seguro?, recargo_pct_semana?, recargo_tope_pct?, validez_dias?, proximo_seguimiento?, nota_interna?}
-- p_descuentos: [{concepto, tipo: monto_t|pct, valor}, …]
create or replace function public.guardar_cotizacion(p_id uuid, p_datos jsonb, p_descuentos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_actual public.cotizaciones;
  v_cliente uuid := nullif(p_datos ->> 'cliente_id', '')::uuid;
  v_terminos text := nullif(p_datos ->> 'terminos_pago', '');
  v_anticipo numeric := nullif(p_datos ->> 'anticipo_pct', '')::numeric;
  v_saldo integer := nullif(p_datos ->> 'saldo_dias', '')::integer;
  v_recargo jsonb := public.config_comercial('recargo_recojo');
  d jsonb;
  n integer := 0;
begin
  if v_cliente is null or not exists (select 1 from public.clientes where id = v_cliente) then raise exception 'Elija el cliente.'; end if;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente cotizan a este cliente.';
  end if;
  if not exists (select 1 from public.productos where id = nullif(p_datos ->> 'producto_id', '')::uuid) then raise exception 'Elija el producto.'; end if;
  if coalesce(nullif(p_datos ->> 'toneladas', '')::numeric, 0) <= 0 then raise exception 'Anote las toneladas.'; end if;
  if not exists (select 1 from public.ubicaciones where id = nullif(p_datos ->> 'lugar_id', '')::uuid) then raise exception 'Elija el lugar de entrega.'; end if;
  if nullif(p_datos ->> 'despacho_hasta', '') is null then raise exception 'Anote hasta qué fecha se despacha.'; end if;
  if coalesce(nullif(p_datos ->> 'precio_base', '')::numeric, 0) <= 0 then raise exception 'Anote el precio base por tonelada.'; end if;
  if v_terminos is null then raise exception 'Elija los términos de pago.'; end if;
  if nullif(p_datos ->> 'medio_pago', '') is null then raise exception 'Elija el medio de pago.'; end if;
  if v_terminos = 'anticipado' then v_anticipo := 100; v_saldo := null;
  elsif v_terminos = 'anticipo_y_saldo' then
    if v_anticipo is null or v_anticipo <= 0 or v_anticipo >= 100 then raise exception 'Con anticipo y saldo, el anticipo va entre 1 %% y 99 %%.'; end if;
    if v_saldo is null then raise exception 'Anote en cuántos días se paga el saldo (0 = antes de cada embarque).'; end if;
  elsif v_terminos = 'credito' then
    v_anticipo := null;
    if v_saldo is null or v_saldo <= 0 then raise exception 'Con crédito, anote el plazo en días.'; end if;
  else v_anticipo := null; v_saldo := null;
  end if;
  if jsonb_typeof(coalesce(p_descuentos, '[]'::jsonb)) <> 'array' then raise exception 'Los descuentos no son válidos.'; end if;

  if v_id is not null then
    select * into v_actual from public.cotizaciones where id = v_id for update;
    if v_actual.id is null then raise exception 'La cotización no existe.'; end if;
    if v_actual.estado <> 'borrador' then raise exception 'Solo un borrador se cambia. Para cambiar una cotización emitida, cree una nueva versión.'; end if;
    if not public.puede_editar_pedidos(v_actual.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
    if v_actual.numero is not null and v_actual.cliente_id <> v_cliente then
      raise exception 'Una nueva versión mantiene el cliente de la cotización original.';
    end if;
  end if;

  if v_id is null then
    insert into public.cotizaciones (cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, precio_base, terminos_pago, medio_pago,
                                     comercial_id)
    values (v_cliente, (p_datos ->> 'producto_id')::uuid, (p_datos ->> 'toneladas')::numeric, upper(p_datos ->> 'incoterm'),
            (p_datos ->> 'lugar_id')::uuid, (p_datos ->> 'despacho_hasta')::date, (p_datos ->> 'precio_base')::numeric, v_terminos,
            p_datos ->> 'medio_pago',
            coalesce((select comercial_id from public.clientes where id = v_cliente), case when public.es_comercial() then auth.uid() end))
    returning id into v_id;
  end if;

  update public.cotizaciones set
    cliente_id = v_cliente,
    contacto = nullif(btrim(coalesce(p_datos ->> 'contacto', '')), ''),
    producto_id = (p_datos ->> 'producto_id')::uuid,
    presentacion = coalesce(nullif(btrim(coalesce(p_datos ->> 'presentacion', '')), ''), (select presentacion from public.productos where id = (p_datos ->> 'producto_id')::uuid)),
    toneladas = (p_datos ->> 'toneladas')::numeric,
    tolerancia_pct = nullif(p_datos ->> 'tolerancia_pct', '')::numeric,
    incoterm = upper(p_datos ->> 'incoterm'),
    lugar_id = (p_datos ->> 'lugar_id')::uuid,
    despacho_desde = nullif(p_datos ->> 'despacho_desde', '')::date,
    despacho_hasta = (p_datos ->> 'despacho_hasta')::date,
    precio_base = (p_datos ->> 'precio_base')::numeric,
    moneda = coalesce(nullif(p_datos ->> 'moneda', ''), 'USD'),
    terminos_pago = v_terminos,
    anticipo_pct = v_anticipo,
    saldo_dias = v_saldo,
    medio_pago = p_datos ->> 'medio_pago',
    seguro = coalesce(nullif(p_datos ->> 'seguro', ''), 'comprador'),
    recargo_pct_semana = coalesce(nullif(p_datos ->> 'recargo_pct_semana', '')::numeric, (v_recargo ->> 'pct_semana')::numeric),
    recargo_tope_pct = coalesce(nullif(p_datos ->> 'recargo_tope_pct', '')::numeric, (v_recargo ->> 'tope_pct')::numeric),
    validez_dias = coalesce(nullif(p_datos ->> 'validez_dias', '')::integer, (public.config_comercial('cotizacion_validez_dias_habiles') #>> '{}')::integer, 2),
    proximo_seguimiento = nullif(p_datos ->> 'proximo_seguimiento', '')::timestamptz,
    nota_interna = nullif(btrim(coalesce(p_datos ->> 'nota_interna', '')), '')
  where id = v_id;

  delete from public.cotizacion_descuentos where cotizacion_id = v_id;
  for d in select * from jsonb_array_elements(coalesce(p_descuentos, '[]'::jsonb)) loop
    n := n + 1;
    if length(btrim(coalesce(d ->> 'concepto', ''))) < 2 then raise exception 'Descuento %: escriba el concepto.', n; end if;
    if coalesce(nullif(d ->> 'valor', '')::numeric, 0) <= 0 then raise exception 'Descuento %: anote el valor.', n; end if;
    insert into public.cotizacion_descuentos (cotizacion_id, orden, concepto, tipo, valor)
    values (v_id, n, btrim(d ->> 'concepto'), coalesce(nullif(d ->> 'tipo', ''), 'monto_t'), (d ->> 'valor')::numeric);
  end loop;
  if public.precio_neto_cotizacion(v_id) <= 0 then raise exception 'Los descuentos dejan el precio en cero o menos.'; end if;
  return v_id;
end $$;

-- Asigna número, fija tipo de cambio, exportador y vencimiento, y la deja «enviada».
create or replace function public.fijar_emision_cotizacion(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_anio integer := extract(year from v_hoy)::integer;
  v_num integer;
  v_ini jsonb := public.config_comercial('proforma_numero_inicial');
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.numero is null then
    insert into public.proforma_numeros (anio, ultimo)
    values (v_anio, case when (v_ini ->> 'anio')::integer = v_anio then coalesce((v_ini ->> 'ultimo')::integer, 0) else 0 end + 1)
    on conflict (anio) do update set ultimo = public.proforma_numeros.ultimo + 1
    returning ultimo into v_num;
  else
    v_anio := c.anio; v_num := c.numero;
  end if;
  update public.cotizaciones set
    anio = v_anio, numero = v_num, estado = 'enviada', emitida_en = now(), emitida_por = auth.uid(),
    vence_el = public.sumar_dias_habiles(v_hoy, c.validez_dias),
    tipo_cambio = case when c.moneda = 'USD' then
                    (select bs_por_usd from public.tipos_cambio where fecha <= v_hoy order by fecha desc limit 1) end,
    exportador = public.config_comercial('exportador')
  where id = p_id;
  -- La versión anterior queda reemplazada.
  if c.anterior_id is not null then
    update public.cotizaciones set estado = 'reemplazada' where id = c.anterior_id and estado in ('enviada', 'pendiente_aprobacion', 'borrador');
  end if;
end $$;

create or replace function public.emitir_cotizacion(p_id uuid)
returns text language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_piso numeric;
  v_neto numeric;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede emitir esta cotización.'; end if;
  if c.estado <> 'borrador' then raise exception 'Solo se emite un borrador.'; end if;
  select precio_piso into v_piso from public.precios_referencia where producto_id = c.producto_id;
  v_neto := public.precio_neto_cotizacion(p_id);
  update public.cotizaciones set precio_piso = v_piso where id = p_id;
  if c.moneda = 'USD' and v_piso is not null and v_neto < v_piso
     and not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    update public.cotizaciones set estado = 'pendiente_aprobacion' where id = p_id;
    return 'pendiente_aprobacion';
  end if;
  perform public.fijar_emision_cotizacion(p_id);
  return 'enviada';
end $$;

-- Gerencia (o el administrador) autoriza o devuelve una cotización bajo el piso.
create or replace function public.autorizar_cotizacion(p_id uuid, p_autorizar boolean, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo gerencia o el administrador autorizan precios bajo el piso.';
  end if;
  if c.estado <> 'pendiente_aprobacion' then raise exception 'La cotización no espera autorización.'; end if;
  if not p_autorizar and length(btrim(coalesce(p_nota, ''))) < 3 then raise exception 'Anote por qué se devuelve.'; end if;
  update public.cotizaciones set autorizada_en = case when p_autorizar then now() end, autorizada_por = case when p_autorizar then auth.uid() end,
         nota_autorizacion = nullif(btrim(coalesce(p_nota, '')), ''), estado = case when p_autorizar then estado else 'borrador' end
   where id = p_id;
  if p_autorizar then perform public.fijar_emision_cotizacion(p_id); end if;
end $$;

-- Nueva versión: copia la cotización (enviada, vencida o perdida) como borrador con el mismo número.
create or replace function public.nueva_version_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_id uuid;
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.numero is null or c.estado not in ('enviada', 'perdida') then
    raise exception 'Solo una cotización emitida (enviada, vencida o perdida) tiene nueva versión.';
  end if;
  if exists (select 1 from public.cotizaciones where anterior_id = p_id) then raise exception 'Esta versión ya tiene una versión siguiente.'; end if;
  insert into public.cotizaciones (anio, numero, version, anterior_id, cliente_id, contacto, comercial_id, producto_id, presentacion, toneladas,
                                   tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base, moneda, terminos_pago,
                                   anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
                                   proximo_seguimiento, nota_interna)
  select anio, numero, (select max(version) + 1 from public.cotizaciones where anio = c.anio and numero = c.numero), id, cliente_id, contacto,
         comercial_id, producto_id, presentacion, toneladas, tolerancia_pct, incoterm, lugar_id, despacho_desde, despacho_hasta, precio_base,
         moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro, recargo_pct_semana, recargo_tope_pct, validez_dias,
         proximo_seguimiento, nota_interna
    from public.cotizaciones where id = p_id
  returning id into v_id;
  insert into public.cotizacion_descuentos (cotizacion_id, orden, concepto, tipo, valor)
  select v_id, orden, concepto, tipo, valor from public.cotizacion_descuentos where cotizacion_id = p_id;
  return v_id;
end $$;

-- Aprobada por el cliente, con constancia (mejora 5).
--  p_tipo 'documento': debe haber un documento de aceptación (o proforma/contrato firmado) subido a la cotización.
--  p_tipo 'telefono': nota con fecha y nombre de quien aprobó (mínimo 15 caracteres).
create or replace function public.aprobar_cotizacion(p_id uuid, p_tipo text, p_nota text)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado <> 'enviada' then raise exception 'Solo se aprueba una cotización enviada al cliente.'; end if;
  if c.vence_el < (now() at time zone 'America/La_Paz')::date then
    raise exception 'La cotización venció el %. Cree una nueva versión con la fecha y el tipo de cambio de hoy.', to_char(c.vence_el, 'DD/MM/YYYY');
  end if;
  if p_tipo = 'documento' then
    if not exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null
                     and tipo in ('aceptacion', 'proforma', 'contrato')) then
      raise exception 'Suba primero la constancia del cliente: proforma firmada, correo o captura de WhatsApp.';
    end if;
  elsif p_tipo = 'telefono' then
    if length(btrim(coalesce(p_nota, ''))) < 15 then
      raise exception 'Anote quién aprobó, cuándo y por qué medio (por ejemplo: «Juana Quispe por teléfono el 05/12 a las 10:30»).';
    end if;
  else
    raise exception 'Indique la constancia de la aprobación.';
  end if;
  update public.cotizaciones set estado = 'aprobada', aprobada_en = now(), aprobada_registro = auth.uid(),
         aprobacion_tipo = p_tipo, aprobacion_nota = nullif(btrim(coalesce(p_nota, '')), '')
   where id = p_id;
end $$;

create or replace function public.perder_cotizacion(p_id uuid, p_motivo text, p_detalle text)
returns void language plpgsql security definer
set search_path = public as $$
declare c public.cotizaciones;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede cambiar esta cotización.'; end if;
  if c.estado not in ('borrador', 'pendiente_aprobacion', 'enviada') then raise exception 'Esta cotización ya está cerrada.'; end if;
  if p_motivo is null then raise exception 'Elija el motivo.'; end if;
  if p_motivo = 'otro' and length(btrim(coalesce(p_detalle, ''))) < 3 then raise exception 'Explique el motivo.'; end if;
  update public.cotizaciones set estado = 'perdida', perdida_motivo = p_motivo, perdida_detalle = nullif(btrim(coalesce(p_detalle, '')), '')
   where id = p_id;
end $$;

-- Genera el pedido desde la cotización aprobada: mismos datos, condiciones comerciales y documentos.
create or replace function public.generar_pedido_cotizacion(p_id uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_pedido uuid;
  v_producto text;
begin
  select * into c from public.cotizaciones where id = p_id for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then raise exception 'No puede generar el pedido de esta cotización.'; end if;
  if c.estado <> 'aprobada' then raise exception 'Solo una cotización aprobada genera el pedido.'; end if;
  if c.pedido_id is not null then raise exception 'Esta cotización ya generó su pedido.'; end if;
  select nombre into v_producto from public.productos where id = c.producto_id;
  v_pedido := public.guardar_pedido(null, jsonb_build_object(
    'cliente_id', c.cliente_id, 'orden_compra', 'Prof. ' || public.codigo_cotizacion(c.anio, c.numero),
    'producto', v_producto || coalesce(' · ' || c.presentacion, ''), 'toneladas', c.toneladas,
    'entrega_desde', c.despacho_desde, 'entrega_hasta', c.despacho_hasta, 'destino_id', c.lugar_id, 'incoterm', c.incoterm,
    'origen', 'cotizacion',
    'notas', 'Generado desde la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || case when c.version > 1 then ' v' || c.version else '' end || '.'));
  update public.pedidos set cotizacion_id = p_id where id = v_pedido;
  insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, anticipo_pct, saldo_dias, medio_pago, seguro,
                                         tolerancia_pct, nota, actualizado_por)
  values (v_pedido, public.precio_neto_cotizacion(p_id), c.moneda, c.tipo_cambio, c.terminos_pago, c.anticipo_pct, c.saldo_dias, c.medio_pago,
          c.seguro, c.tolerancia_pct, 'Precio neto de la proforma ' || public.codigo_cotizacion(c.anio, c.numero) || '.', auth.uid());
  update public.documentos_comerciales set pedido_id = v_pedido where cotizacion_id = p_id;
  update public.cotizaciones set pedido_id = v_pedido where id = p_id;
  return v_pedido;
end $$;

-- ---------------------------------------------------------------------------
-- Permisos de las funciones
-- ---------------------------------------------------------------------------
revoke execute on function public.config_comercial(text), public.fijar_config_comercial(jsonb), public.fijar_feriado(date, text, boolean),
  public.sumar_dias_habiles(date, integer), public.fijar_precio_referencia(uuid, numeric, numeric, text, text),
  public.registrar_ficha_tecnica(uuid, text, text, text, integer), public.guardar_plantilla_contrato(jsonb, text, boolean),
  public.registrar_documento_cotizacion(uuid, text, text, text, text, integer, text), public.precio_neto_cotizacion(uuid), public.siguiente_numero_proforma(),
  public.guardar_cotizacion(uuid, jsonb, jsonb), public.fijar_emision_cotizacion(uuid), public.emitir_cotizacion(uuid),
  public.autorizar_cotizacion(uuid, boolean, text), public.nueva_version_cotizacion(uuid), public.aprobar_cotizacion(uuid, text, text),
  public.perder_cotizacion(uuid, text, text), public.generar_pedido_cotizacion(uuid)
  from public, anon;
grant execute on function public.config_comercial(text), public.fijar_config_comercial(jsonb), public.fijar_feriado(date, text, boolean),
  public.sumar_dias_habiles(date, integer), public.fijar_precio_referencia(uuid, numeric, numeric, text, text),
  public.registrar_ficha_tecnica(uuid, text, text, text, integer), public.guardar_plantilla_contrato(jsonb, text, boolean),
  public.registrar_documento_cotizacion(uuid, text, text, text, text, integer, text), public.precio_neto_cotizacion(uuid), public.siguiente_numero_proforma(),
  public.guardar_cotizacion(uuid, jsonb, jsonb), public.emitir_cotizacion(uuid),
  public.autorizar_cotizacion(uuid, boolean, text), public.nueva_version_cotizacion(uuid), public.aprobar_cotizacion(uuid, text, text),
  public.perder_cotizacion(uuid, text, text), public.generar_pedido_cotizacion(uuid)
  to authenticated;
-- fijar_emision_cotizacion solo la llaman emitir y autorizar (no se expone).
revoke execute on function public.fijar_emision_cotizacion(uuid) from authenticated;
