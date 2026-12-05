-- W5a · Contrato con copia fija, huella, QR de verificación y firma de Reynales.
-- • Al aprobarse la proforma, el panel arma el contrato y lo «emite»: el contenido queda congelado (jsonb) y su huella
--   SHA-256 la calcula la base, no el panel. El PDF se vuelve a dibujar desde ese contenido (con las firmas que tenga),
--   así la huella es la misma antes y después de firmar.
-- • Firma de Reynales: automática si todas las líneas están a precio de lista o mayor (regla encendible); si no,
--   la firma el titular o el suplente con su PIN de 4 dígitos (3 intentos, bloqueo de 15 minutos).
-- • La imagen de la firma y el PIN viven en una tabla sin acceso directo: solo las funciones los usan.
-- • La página pública /v/<código> confirma que el contrato existe y su huella, sin precios.
-- • Los datos que falten del cliente (dirección, NIT/RUC) generan la tarea «Completar datos» para el comercial.
-- Reversión: supabase/revertir/20270516000100_contrato_w5a.sql
set search_path = public, extensions;

-- ── Firmantes de Reynales ───────────────────────────────────────────────────────────────────
create table public.firmantes_empresa (
  id             uuid primary key default gen_random_uuid(),
  rol            text not null unique check (rol in ('titular', 'suplente')),
  usuario_id     uuid not null unique references public.usuarios (id) on delete restrict,
  nombre         text not null check (length(btrim(nombre)) between 3 and 120),
  cargo          text not null check (length(btrim(cargo)) between 3 and 120),
  activo         boolean not null default true,
  tiene_firma    boolean not null default false,
  tiene_pin      boolean not null default false,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.firmantes_empresa is
  'W5a · Quién firma los contratos por Reynales (titular y suplente). La imagen de firma y el PIN están en firmantes_secretos.';

create table public.firmantes_secretos (
  firmante_id         uuid primary key references public.firmantes_empresa (id) on delete cascade,
  firma_png           bytea check (firma_png is null or octet_length(firma_png) <= 307200),
  pin_hash            text,
  pin_intentos        integer not null default 0,
  pin_bloqueado_hasta timestamptz
);
comment on table public.firmantes_secretos is 'W5a · Imagen de firma y PIN (bcrypt). Sin acceso directo: solo funciones.';

create table public.contrato_reglas (
  id                 boolean primary key default true check (id),
  firma_automatica   boolean not null default true,
  recordatorio_horas integer not null default 48 check (recordatorio_horas between 12 and 168),
  original_papel     boolean not null default false,
  actualizado_en     timestamptz not null default now(),
  actualizado_por    uuid references public.usuarios (id) on delete set null
);
insert into public.contrato_reglas (id) values (true);
comment on table public.contrato_reglas is
  'W5a · Reglas de firma: firma automática de Reynales a precio de lista o mayor; recordatorio y original en papel (W5c).';

-- ── Contratos emitidos ──────────────────────────────────────────────────────────────────────
create table public.contratos (
  id                      uuid primary key default gen_random_uuid(),
  cotizacion_id           uuid not null references public.cotizaciones (id) on delete restrict,
  numero                  text not null,
  contenido               jsonb not null check (jsonb_typeof(contenido) = 'object'),
  huella                  text not null check (huella ~ '^[0-9a-f]{64}$'),
  codigo                  text not null unique check (codigo ~ '^[0-9A-Z]{10}$'),
  estado                  text not null default 'generado'
                          check (estado in ('generado', 'firmado_reynales', 'firmado', 'anulado')),
  firma_reynales_firmante uuid references public.firmantes_empresa (id) on delete restrict,
  firma_reynales_nombre   text,
  firma_reynales_cargo    text,
  firma_reynales_en       timestamptz,
  firma_reynales_modo     text check (firma_reynales_modo in ('automatica', 'pin')),
  firma_reynales_usuario  uuid references public.usuarios (id) on delete set null,
  pdf_ruta                text,
  pdf_sha256              text,
  pdf_bytes               integer,
  pdf_estado              text,
  generado_en             timestamptz not null default now(),
  generado_por            uuid references public.usuarios (id) on delete set null,
  anulado_en              timestamptz,
  anulado_por             uuid references public.usuarios (id) on delete set null,
  motivo_anulacion        text,
  constraint contratos_firma_reynales check (
    (estado = 'generado') = (firma_reynales_en is null) or estado = 'anulado'),
  constraint contratos_anulado check ((estado = 'anulado') = (anulado_en is not null))
);
create unique index contratos_uno_vigente on public.contratos (cotizacion_id) where anulado_en is null;
comment on table public.contratos is
  'W5a · Contrato emitido desde una proforma aprobada: contenido congelado, huella SHA-256 del contenido, código del QR y firmas.';

create table public.contrato_eventos (
  id          bigint generated always as identity primary key,
  contrato_id uuid not null references public.contratos (id) on delete cascade,
  tipo        text not null check (tipo in ('generado', 'firmado_reynales', 'pin_fallido', 'pdf', 'anulado',
                                            'enviado', 'abierto', 'firmado_cliente', 'foto_confirmada', 'copia_enviada', 'recordatorio')),
  detalle     jsonb not null default '{}'::jsonb,
  en          timestamptz not null default now(),
  por         uuid references public.usuarios (id) on delete set null
);
create index contrato_eventos_contrato_idx on public.contrato_eventos (contrato_id, en);
comment on table public.contrato_eventos is 'W5a · Línea de tiempo y hoja de constancia del contrato.';

-- ── Quién ve ────────────────────────────────────────────────────────────────────────────────
alter table public.firmantes_empresa enable row level security;
alter table public.firmantes_secretos enable row level security;
alter table public.contrato_reglas enable row level security;
alter table public.contratos enable row level security;
alter table public.contrato_eventos enable row level security;

create policy firmantes_empresa_leer on public.firmantes_empresa for select to authenticated
  using (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
         or usuario_id = auth.uid());
create policy contrato_reglas_leer on public.contrato_reglas for select to authenticated using (true);
create policy contratos_leer on public.contratos for select to authenticated
  using (public.puede_ver_precio((select cliente_id from public.cotizaciones where id = cotizacion_id)));
create policy contrato_eventos_leer on public.contrato_eventos for select to authenticated
  using (exists (select 1 from public.contratos k where k.id = contrato_id));

revoke all on public.firmantes_empresa, public.firmantes_secretos, public.contrato_reglas,
  public.contratos, public.contrato_eventos from anon, authenticated;
grant select on public.firmantes_empresa, public.contrato_reglas, public.contratos, public.contrato_eventos to authenticated;

-- ── Ayudas internas ─────────────────────────────────────────────────────────────────────────
create or replace function public.contrato_es_admin()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador')
$$;

-- Precio de lista o mayor en TODAS las líneas (sin precio de lista cargado no hay firma automática).
create or replace function public.contrato_a_precio_lista(p_cotizacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.cotizacion_lineas where cotizacion_id = p_cotizacion)
     and not exists (
       select 1
         from public.cotizacion_lineas l
         join public.cotizaciones c on c.id = l.cotizacion_id
         left join lateral (
           select pr.precio_lista from public.precio_vigente(l.producto_id, c.incoterm, c.lugar_id,
                    coalesce((c.emitida_en at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date)) pr
         ) lista on true
        where l.cotizacion_id = p_cotizacion
          and (lista.precio_lista is null
               or round(l.precio_base
                        - coalesce((select sum(valor) from public.cotizacion_descuentos d where d.linea_id = l.id and d.tipo = 'monto_t'), 0)
                        - l.precio_base * coalesce((select sum(valor) from public.cotizacion_descuentos d where d.linea_id = l.id and d.tipo = 'pct'), 0) / 100, 2)
                  < lista.precio_lista))
$$;

create or replace function public.contrato_evento(p_contrato uuid, p_tipo text, p_detalle jsonb default '{}'::jsonb)
returns void language sql security definer
set search_path = public as $$
  insert into public.contrato_eventos (contrato_id, tipo, detalle, por) values (p_contrato, p_tipo, coalesce(p_detalle, '{}'::jsonb), auth.uid());
$$;

-- Firma de Reynales (interna): copia nombre y cargo del firmante al contrato.
create or replace function public.contrato_firmar_reynales(p_contrato uuid, p_firmante uuid, p_modo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.firmantes_empresa;
begin
  select * into f from public.firmantes_empresa where id = p_firmante;
  update public.contratos
     set estado = 'firmado_reynales', firma_reynales_firmante = f.id, firma_reynales_nombre = f.nombre,
         firma_reynales_cargo = f.cargo, firma_reynales_en = now(), firma_reynales_modo = p_modo,
         firma_reynales_usuario = auth.uid()
   where id = p_contrato and estado = 'generado';
  perform public.contrato_evento(p_contrato, 'firmado_reynales',
    jsonb_build_object('firmante', f.nombre, 'cargo', f.cargo, 'rol', f.rol, 'modo', p_modo));
end $$;

-- ── Emitir ──────────────────────────────────────────────────────────────────────────────────
-- p_contenido: el contrato ya armado por el panel (títulos, partes, cláusulas, firmas). Devuelve el contrato vigente
-- si ya existía (no duplica). La firma automática se aplica aquí mismo.
create or replace function public.emitir_contrato(p_cotizacion uuid, p_contenido jsonb)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  c      public.cotizaciones;
  cli    public.clientes;
  r      public.contrato_reglas;
  v      public.contratos;
  v_tit  public.firmantes_empresa;
  v_cod  text;
  v_auto boolean := false;
  v_falta text[];
  v_resp uuid;
begin
  select * into c from public.cotizaciones where id = p_cotizacion for update;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente generan el contrato.' using errcode = '42501';
  end if;
  select * into v from public.contratos where cotizacion_id = p_cotizacion and anulado_en is null;
  if v.id is not null then
    return jsonb_build_object('id', v.id, 'codigo', v.codigo, 'huella', v.huella, 'nuevo', false, 'estado', v.estado);
  end if;
  if c.estado <> 'aprobada' then raise exception 'El contrato se genera cuando el cliente aprueba la proforma.'; end if;
  if c.numero is null or c.anio is null then raise exception 'La proforma no tiene número.'; end if;
  if p_contenido is null or jsonb_typeof(p_contenido) <> 'object' or jsonb_typeof(p_contenido -> 'clausulas') <> 'array'
     or jsonb_array_length(p_contenido -> 'clausulas') = 0 then
    raise exception 'El contrato llegó vacío. Vuelva a intentarlo.';
  end if;

  loop
    v_cod := upper(substr(translate(encode(gen_random_bytes(12), 'base64'), '+/=lIO0', ''), 1, 10));
    exit when v_cod ~ '^[0-9A-Z]{10}$' and not exists (select 1 from public.contratos where codigo = v_cod);
  end loop;

  insert into public.contratos (cotizacion_id, numero, contenido, huella, codigo, generado_por)
  values (p_cotizacion, lpad(c.numero::text, 3, '0') || '/' || c.anio, p_contenido,
          encode(digest(convert_to(p_contenido::text, 'UTF8'), 'sha256'), 'hex'), v_cod, auth.uid())
  returning * into v;
  perform public.contrato_evento(v.id, 'generado', jsonb_build_object('proforma', v.numero, 'version', c.version));

  -- Firma automática de Reynales.
  select * into r from public.contrato_reglas;
  select * into v_tit from public.firmantes_empresa where rol = 'titular' and activo and tiene_firma;
  if coalesce(r.firma_automatica, false) and v_tit.id is not null and public.contrato_a_precio_lista(p_cotizacion) then
    perform public.contrato_firmar_reynales(v.id, v_tit.id, 'automatica');
    v_auto := true;
  end if;

  -- Datos del cliente que faltan: una tarea para el comercial (o para quien generó).
  select * into cli from public.clientes where id = c.cliente_id;
  v_falta := array_remove(array[
    case when nullif(btrim(coalesce(cli.direccion, '')), '') is null then 'dirección' end,
    case when nullif(btrim(coalesce(cli.nit_ruc, '')), '') is null then 'NIT/RUC' end], null);
  if array_length(v_falta, 1) > 0 then
    select u.id into v_resp from public.usuarios u where u.id = cli.comercial_id and u.activo;
    v_resp := coalesce(v_resp, auth.uid());
    if v_resp is not null and not exists (
         select 1 from public.tareas_comerciales t
          where t.cliente_id = c.cliente_id and t.estado = 'pendiente' and t.titulo like 'Completar datos del cliente%') then
      insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, origen, creado_por)
      values ('Completar datos del cliente para el contrato',
              'Falta ' || array_to_string(v_falta, ' y ') || ' de ' || coalesce(cli.razon_social, 'el cliente')
                || ' en Catálogos → Clientes. El contrato ' || v.numero || ' salió sin ese dato.',
              now() + interval '1 day', v_resp, c.cliente_id, c.id, 'manual', auth.uid());
    end if;
  end if;

  select * into v from public.contratos where id = v.id;
  return jsonb_build_object('id', v.id, 'codigo', v.codigo, 'huella', v.huella, 'nuevo', true, 'estado', v.estado,
                            'firma_automatica', v_auto, 'falta', to_jsonb(coalesce(v_falta, '{}'::text[])));
end $$;

-- ── Firmar con PIN ──────────────────────────────────────────────────────────────────────────
-- Devuelve {estado: ok | pin_incorrecto (con intentos restantes) | bloqueado (hasta) | sin_pin | sin_firma}.
-- No lanza error en un PIN equivocado: así el intento fallido queda contado.
create or replace function public.firmar_contrato_reynales(p_contrato uuid, p_pin text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  k  public.contratos;
  f  public.firmantes_empresa;
  s  public.firmantes_secretos;
begin
  select * into k from public.contratos where id = p_contrato for update;
  if k.id is null or not public.puede_ver_precio((select cliente_id from public.cotizaciones where id = k.cotizacion_id)) then
    raise exception 'El contrato no existe.';
  end if;
  if k.estado = 'anulado' then raise exception 'El contrato está anulado.'; end if;
  if k.estado <> 'generado' then raise exception 'Reynales ya firmó este contrato.'; end if;
  select * into f from public.firmantes_empresa where usuario_id = auth.uid() and activo;
  if f.id is null then
    raise exception 'Solo el titular o el suplente registrados firman por Reynales.' using errcode = '42501';
  end if;
  select * into s from public.firmantes_secretos where firmante_id = f.id for update;
  if s.firmante_id is null or s.firma_png is null then return jsonb_build_object('estado', 'sin_firma'); end if;
  if s.pin_hash is null then return jsonb_build_object('estado', 'sin_pin'); end if;
  if s.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', s.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' or crypt(p_pin, s.pin_hash) <> s.pin_hash then
    if s.pin_intentos + 1 >= 3 then
      update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = now() + interval '15 minutes' where firmante_id = f.id;
      perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre, 'bloqueado', true));
      return jsonb_build_object('estado', 'bloqueado', 'hasta', now() + interval '15 minutes');
    end if;
    update public.firmantes_secretos set pin_intentos = s.pin_intentos + 1 where firmante_id = f.id;
    perform public.contrato_evento(k.id, 'pin_fallido', jsonb_build_object('firmante', f.nombre));
    return jsonb_build_object('estado', 'pin_incorrecto', 'quedan', 3 - (s.pin_intentos + 1));
  end if;
  update public.firmantes_secretos set pin_intentos = 0, pin_bloqueado_hasta = null where firmante_id = f.id;
  perform public.contrato_firmar_reynales(k.id, f.id, 'pin');
  return jsonb_build_object('estado', 'ok');
end $$;

-- ── PDF y firma en el PDF ───────────────────────────────────────────────────────────────────
create or replace function public.registrar_pdf_contrato(p_contrato uuid, p_ruta text, p_sha256 text, p_bytes integer)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.contratos;
  v_cliente uuid;
begin
  select * into k from public.contratos where id = p_contrato for update;
  if k.id is null then raise exception 'El contrato no existe.'; end if;
  select cliente_id into v_cliente from public.cotizaciones where id = k.cotizacion_id;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente guardan el PDF del contrato.' using errcode = '42501';
  end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'cotizaciones' or split_part(p_ruta, '/', 2) <> k.cotizacion_id::text
     or p_ruta !~* '\.pdf$' then
    raise exception 'La ruta del archivo no corresponde a esta cotización.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el PDF subido. Vuelva a intentarlo.';
  end if;
  if p_sha256 is null or lower(p_sha256) !~ '^[0-9a-f]{64}$' then raise exception 'Huella del archivo no válida.'; end if;
  update public.contratos set pdf_ruta = p_ruta, pdf_sha256 = lower(p_sha256), pdf_bytes = p_bytes, pdf_estado = k.estado where id = k.id;
  perform public.contrato_evento(k.id, 'pdf', jsonb_build_object('estado', k.estado, 'bytes', p_bytes));
end $$;

-- Imagen de la firma de Reynales para dibujar el PDF (base64). Solo para un contrato ya firmado y para quien ve su precio.
create or replace function public.imagen_firma_contrato(p_contrato uuid)
returns text language sql stable security definer
set search_path = public as $$
  select encode(s.firma_png, 'base64')
    from public.contratos k
    join public.cotizaciones c on c.id = k.cotizacion_id
    join public.firmantes_secretos s on s.firmante_id = k.firma_reynales_firmante
   where k.id = p_contrato and k.firma_reynales_en is not null and k.estado <> 'anulado'
     and public.puede_ver_precio(c.cliente_id)
$$;

create or replace function public.anular_contrato(p_contrato uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador anula un contrato.' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_motivo, ''))) < 5 then raise exception 'Anote el motivo de la anulación.'; end if;
  update public.contratos set estado = 'anulado', anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = p_contrato and anulado_en is null;
  if not found then raise exception 'El contrato no existe o ya estaba anulado.'; end if;
  perform public.contrato_evento(p_contrato, 'anulado', jsonb_build_object('motivo', btrim(p_motivo)));
end $$;

-- ── Configuración de firmantes ──────────────────────────────────────────────────────────────
create or replace function public.guardar_firmante(p_rol text, p_usuario uuid, p_nombre text, p_cargo text, p_activo boolean default true)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador define quién firma por Reynales.' using errcode = '42501'; end if;
  if p_rol not in ('titular', 'suplente') then raise exception 'El firmante es titular o suplente.'; end if;
  if not exists (select 1 from public.usuarios where id = p_usuario and activo) then
    raise exception 'Elija un usuario activo del panel.';
  end if;
  if exists (select 1 from public.firmantes_empresa where usuario_id = p_usuario and rol <> p_rol) then
    raise exception 'Ese usuario ya es el otro firmante.';
  end if;
  insert into public.firmantes_empresa (rol, usuario_id, nombre, cargo, activo, actualizado_por)
  values (p_rol, p_usuario, btrim(p_nombre), btrim(p_cargo), coalesce(p_activo, true), auth.uid())
  on conflict (rol) do update
     set usuario_id = excluded.usuario_id, nombre = excluded.nombre, cargo = excluded.cargo, activo = excluded.activo,
         actualizado_en = now(), actualizado_por = auth.uid(),
         -- Otra persona en el mismo rol: firma y PIN empiezan de nuevo.
         tiene_firma = case when firmantes_empresa.usuario_id = excluded.usuario_id then firmantes_empresa.tiene_firma else false end,
         tiene_pin = case when firmantes_empresa.usuario_id = excluded.usuario_id then firmantes_empresa.tiene_pin else false end
  returning id into v_id;
  insert into public.firmantes_secretos (firmante_id) values (v_id) on conflict do nothing;
  if not (select tiene_firma from public.firmantes_empresa where id = v_id) then
    update public.firmantes_secretos set firma_png = null where firmante_id = v_id;
  end if;
  if not (select tiene_pin from public.firmantes_empresa where id = v_id) then
    update public.firmantes_secretos set pin_hash = null, pin_intentos = 0, pin_bloqueado_hasta = null where firmante_id = v_id;
  end if;
  return v_id;
end $$;

-- Imagen PNG en base64 (máx. 300 KB). La carga el administrador o el propio firmante.
create or replace function public.fijar_firma_firmante(p_firmante uuid, p_png_base64 text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  f public.firmantes_empresa;
  v_png bytea;
begin
  select * into f from public.firmantes_empresa where id = p_firmante;
  if f.id is null then raise exception 'El firmante no existe.'; end if;
  if not (public.contrato_es_admin() or f.usuario_id = auth.uid()) then
    raise exception 'Solo el administrador o el propio firmante cargan la firma.' using errcode = '42501';
  end if;
  begin
    v_png := decode(p_png_base64, 'base64');
  exception when others then
    raise exception 'La imagen no es válida.';
  end;
  if v_png is null or octet_length(v_png) < 100 or substr(v_png, 1, 8) <> '\x89504e470d0a1a0a'::bytea then
    raise exception 'La firma debe ser una imagen PNG.';
  end if;
  if octet_length(v_png) > 307200 then raise exception 'La imagen pesa más de 300 KB.'; end if;
  insert into public.firmantes_secretos (firmante_id, firma_png) values (f.id, v_png)
  on conflict (firmante_id) do update set firma_png = excluded.firma_png;
  update public.firmantes_empresa set tiene_firma = true, actualizado_en = now(), actualizado_por = auth.uid() where id = f.id;
end $$;

-- Vista previa de la firma cargada: solo el administrador o el propio firmante.
create or replace function public.ver_firma_firmante(p_firmante uuid)
returns text language sql stable security definer
set search_path = public as $$
  select encode(s.firma_png, 'base64')
    from public.firmantes_secretos s join public.firmantes_empresa f on f.id = s.firmante_id
   where s.firmante_id = p_firmante and (public.contrato_es_admin() or f.usuario_id = auth.uid())
$$;

-- El PIN lo pone solo el propio firmante; si ya tenía uno, pide el actual. Devuelve false si el actual no coincide
-- (sin error, para que el intento quede contado).
create or replace function public.fijar_pin_firmante(p_pin_actual text, p_pin_nuevo text)
returns boolean language plpgsql security definer
set search_path = public, extensions as $$
declare
  f public.firmantes_empresa;
  s public.firmantes_secretos;
begin
  select * into f from public.firmantes_empresa where usuario_id = auth.uid();
  if f.id is null then raise exception 'Usted no está registrado como firmante de Reynales.' using errcode = '42501'; end if;
  if p_pin_nuevo is null or p_pin_nuevo !~ '^[0-9]{4}$' then raise exception 'El PIN tiene 4 números.'; end if;
  if p_pin_nuevo in ('0000', '1111', '2222', '3333', '4444', '5555', '6666', '7777', '8888', '9999', '1234', '4321') then
    raise exception 'Elija un PIN menos fácil de adivinar.';
  end if;
  select * into s from public.firmantes_secretos where firmante_id = f.id for update;
  if s.pin_hash is not null then
    if s.pin_bloqueado_hasta > now() then raise exception 'PIN bloqueado por intentos fallidos. Espere 15 minutos.'; end if;
    if p_pin_actual is null or crypt(p_pin_actual, s.pin_hash) <> s.pin_hash then
      update public.firmantes_secretos
         set pin_intentos = case when pin_intentos + 1 >= 3 then 0 else pin_intentos + 1 end,
             pin_bloqueado_hasta = case when pin_intentos + 1 >= 3 then now() + interval '15 minutes' else pin_bloqueado_hasta end
       where firmante_id = f.id;
      return false;
    end if;
  end if;
  insert into public.firmantes_secretos (firmante_id, pin_hash) values (f.id, crypt(p_pin_nuevo, gen_salt('bf', 8)))
  on conflict (firmante_id) do update set pin_hash = excluded.pin_hash, pin_intentos = 0, pin_bloqueado_hasta = null;
  update public.firmantes_empresa set tiene_pin = true, actualizado_en = now(), actualizado_por = auth.uid() where id = f.id;
  return true;
end $$;

-- Si el firmante olvidó su PIN, el administrador lo borra y el firmante pone uno nuevo.
create or replace function public.quitar_pin_firmante(p_firmante uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador borra un PIN.' using errcode = '42501'; end if;
  update public.firmantes_secretos set pin_hash = null, pin_intentos = 0, pin_bloqueado_hasta = null where firmante_id = p_firmante;
  update public.firmantes_empresa set tiene_pin = false, actualizado_en = now(), actualizado_por = auth.uid() where id = p_firmante;
end $$;

create or replace function public.fijar_reglas_contrato(p_firma_automatica boolean, p_recordatorio_horas integer, p_original_papel boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.contrato_es_admin() then raise exception 'Solo el administrador cambia las reglas de firma.' using errcode = '42501'; end if;
  update public.contrato_reglas
     set firma_automatica = coalesce(p_firma_automatica, firma_automatica),
         recordatorio_horas = coalesce(p_recordatorio_horas, recordatorio_horas),
         original_papel = coalesce(p_original_papel, original_papel),
         actualizado_en = now(), actualizado_por = auth.uid();
end $$;

-- ── Verificación pública (QR) ───────────────────────────────────────────────────────────────
-- Sin precios: número, fecha, partes, huella y estado de las firmas.
create or replace function public.verificar_contrato(p_codigo text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
           'numero', k.numero, 'generado_en', k.generado_en, 'huella', k.huella, 'estado', k.estado,
           'vendedor', coalesce(k.contenido #>> '{partes,vendedor}', 'Industrias Reynales'),
           'comprador', coalesce(k.contenido #>> '{partes,comprador}', cl.razon_social),
           'firma_reynales', case when k.firma_reynales_en is null then null
                                  else jsonb_build_object('nombre', k.firma_reynales_nombre, 'cargo', k.firma_reynales_cargo, 'en', k.firma_reynales_en) end,
           'anulado_en', k.anulado_en)
    from public.contratos k
    join public.cotizaciones c on c.id = k.cotizacion_id
    left join public.clientes cl on cl.id = c.cliente_id
   where k.codigo = upper(btrim(coalesce(p_codigo, '')))
$$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.contrato_es_admin(), public.contrato_a_precio_lista(uuid), public.contrato_evento(uuid, text, jsonb),
  public.contrato_firmar_reynales(uuid, uuid, text), public.emitir_contrato(uuid, jsonb), public.firmar_contrato_reynales(uuid, text),
  public.registrar_pdf_contrato(uuid, text, text, integer), public.imagen_firma_contrato(uuid), public.anular_contrato(uuid, text),
  public.guardar_firmante(text, uuid, text, text, boolean), public.fijar_firma_firmante(uuid, text), public.fijar_pin_firmante(text, text),
  public.quitar_pin_firmante(uuid), public.fijar_reglas_contrato(boolean, integer, boolean), public.verificar_contrato(text), public.ver_firma_firmante(uuid)
  from public, anon, authenticated;
grant execute on function public.emitir_contrato(uuid, jsonb), public.firmar_contrato_reynales(uuid, text),
  public.registrar_pdf_contrato(uuid, text, text, integer), public.imagen_firma_contrato(uuid), public.anular_contrato(uuid, text),
  public.guardar_firmante(text, uuid, text, text, boolean), public.fijar_firma_firmante(uuid, text), public.fijar_pin_firmante(text, text),
  public.quitar_pin_firmante(uuid), public.fijar_reglas_contrato(boolean, integer, boolean), public.contrato_a_precio_lista(uuid),
  public.ver_firma_firmante(uuid)
  to authenticated;
grant execute on function public.verificar_contrato(text) to anon, authenticated;
