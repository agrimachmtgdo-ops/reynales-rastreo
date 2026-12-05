-- W5b · Firma del cliente desde el celular (y respaldo en papel), copia final por WhatsApp.
-- • Con el contrato firmado por Reynales, el panel envía por WhatsApp un enlace de un solo uso al número registrado del
--   contacto del cliente. El cliente abre /f/<enlace>, revisa el contrato, firma con el dedo y confirma (3 toques).
-- • Firmar: la base guarda la imagen de la firma (sin acceso directo), el nombre y cargo del contacto registrado, la hora,
--   la IP y el navegador; el contrato pasa a «firmado». La huella no cambia (el contenido sigue congelado).
-- • Respaldo: si el cliente firma en papel y manda la foto por WhatsApp, el comercial la confirma con un clic (el panel
--   lee el QR de la foto y avisa si no coincide).
-- • La copia final (PDF con ambas firmas y la hoja de constancia) se envía sola por el mismo WhatsApp (cron cada minuto).
-- • «Contrato firmado por ambas partes» para generar el pedido también se cumple con el contrato firmado aquí.
-- Reversión: supabase/revertir/20270518000100_contrato_w5b.sql
set search_path = public, extensions;

-- ── Datos de la firma del cliente en el contrato ──────────────────────────────────────────────
alter table public.contratos
  add column firma_cliente_en     timestamptz,
  add column firma_cliente_nombre text,
  add column firma_cliente_cargo  text,
  add column firma_cliente_modo   text check (firma_cliente_modo in ('celular', 'papel'));
alter table public.contratos add constraint contratos_firma_cliente
  check ((estado = 'firmado') = (firma_cliente_en is not null) or estado = 'anulado');

-- ── Enlaces de firma ───────────────────────────────────────────────────────────────────────
create table public.contrato_enlaces (
  id              uuid primary key default gen_random_uuid(),
  contrato_id     uuid not null references public.contratos (id) on delete cascade,
  token           text not null unique check (token ~ '^[0-9a-f]{32}$'),
  contacto_id     uuid references public.clientes_contactos (id) on delete set null,
  contacto_nombre text not null,
  contacto_cargo  text,
  telefono        text not null,
  conversacion_id uuid references public.wa_conversaciones (id) on delete set null,
  modo            text check (modo in ('interactivo', 'plantilla')),
  wa_id           text,
  creado_por      uuid references public.usuarios (id) on delete set null,
  creado_en       timestamptz not null default now(),
  enviado_en      timestamptz,
  vence_en        timestamptz not null default now() + interval '7 days',
  abierto_en      timestamptz,
  firmado_en      timestamptz,
  anulado_en      timestamptz,
  copia_estado    text check (copia_estado in ('pendiente', 'enviando', 'enviada', 'fallida')),
  copia_intentos  integer not null default 0,
  copia_intento_en timestamptz,
  copia_wa_id     text,
  copia_error     text
);
create index contrato_enlaces_contrato_idx on public.contrato_enlaces (contrato_id, creado_en);
create index contrato_enlaces_copia_idx on public.contrato_enlaces (copia_intento_en) where copia_estado in ('pendiente', 'enviando');
comment on table public.contrato_enlaces is
  'W5b · Enlaces de firma enviados por WhatsApp (uno vigente por contrato) y envío de la copia final. Sin acceso directo.';

create table public.contrato_firmas_cliente (
  contrato_id uuid primary key references public.contratos (id) on delete cascade,
  enlace_id   uuid references public.contrato_enlaces (id) on delete set null,
  modo        text not null check (modo in ('celular', 'papel')),
  firma_png   bytea check (firma_png is null or octet_length(firma_png) <= 307200),
  mensaje_id  uuid references public.wa_mensajes (id) on delete set null,
  qr_leido    boolean,
  nombre      text not null,
  cargo       text,
  telefono    text,
  ip          text,
  agente      text,
  en          timestamptz not null default now(),
  confirmado_por uuid references public.usuarios (id) on delete set null
);
comment on table public.contrato_firmas_cliente is
  'W5b · Firma del cliente: imagen (celular) o foto del papel (mensaje de WhatsApp), con IP y navegador. Sin acceso directo.';

alter table public.contrato_enlaces enable row level security;
alter table public.contrato_firmas_cliente enable row level security;
revoke all on public.contrato_enlaces, public.contrato_firmas_cliente from anon, authenticated;

insert into public.configuracion (clave, valor) values
  ('panel_url', '"https://reynales-rastreo-despacho.netlify.app"'),
  ('whatsapp_plantilla_contrato', '"contrato_reynales"'),
  ('whatsapp_plantilla_contrato_copia', '"contrato_copia_reynales"')
on conflict (clave) do nothing;

-- ── Ayudas ──────────────────────────────────────────────────────────────────────────────────
create or replace function public.contrato_config_texto(p_clave text, p_defecto text)
returns text language sql stable security definer
set search_path = public as $$
  select coalesce((select valor #>> '{}' from public.configuracion where clave = p_clave), p_defecto)
$$;

-- Enlace válido para firmar o ver (no anulado; para firmar además: sin vencer y sin firmar).
create or replace function public.contrato_enlace_de(p_token text)
returns public.contrato_enlaces language sql stable security definer
set search_path = public as $$
  select * from public.contrato_enlaces
   where token = lower(btrim(coalesce(p_token, ''))) and p_token ~* '^[0-9a-f]{32}$' and anulado_en is null
$$;

-- ── Preparar el envío del enlace (con la sesión de quien envía) ──────────────────────────────
create or replace function public.contrato_enlace_preparar(p_contrato uuid, p_contacto uuid)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  k     public.contratos;
  c     public.cotizaciones;
  ct    public.clientes_contactos;
  v_conv record;
  v_tok text;
  v_id  uuid;
  v_cli text;
begin
  select * into k from public.contratos where id = p_contrato for update;
  if k.id is null then raise exception 'El contrato no existe.'; end if;
  select * into c from public.cotizaciones where id = k.cotizacion_id;
  if not public.puede_editar_pedidos(c.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente envían el contrato.' using errcode = '42501';
  end if;
  if not public.wa_puede_enviar() then
    raise exception 'Enviar por WhatsApp todavía no está habilitado para usted (modo de prueba).' using errcode = '42501';
  end if;
  if k.estado = 'generado' then raise exception 'Primero firma Reynales; después se envía al cliente.'; end if;
  if k.estado = 'firmado' then raise exception 'El cliente ya firmó este contrato.'; end if;
  if k.estado = 'anulado' then raise exception 'El contrato está anulado.'; end if;
  select * into ct from public.clientes_contactos where id = p_contacto;
  if ct.id is null or ct.cliente_id <> c.cliente_id then raise exception 'Elija un contacto de este cliente.'; end if;
  if ct.telefono is null then raise exception 'El contacto no tiene número de WhatsApp.'; end if;

  select id, ultimo_entrante_en, cliente_id into v_conv from public.wa_conversaciones where telefono = ct.telefono;
  if v_conv.id is null then
    insert into public.wa_conversaciones (telefono, nombre_perfil, cliente_id)
    values (ct.telefono, ct.nombre, c.cliente_id)
    returning id, ultimo_entrante_en, cliente_id into v_conv;
  elsif v_conv.cliente_id is null then
    update public.wa_conversaciones set cliente_id = c.cliente_id where id = v_conv.id;
  end if;

  -- Un solo enlace vigente: los anteriores sin firmar dejan de servir.
  update public.contrato_enlaces set anulado_en = now() where contrato_id = k.id and anulado_en is null and firmado_en is null;
  v_tok := encode(gen_random_bytes(16), 'hex');
  insert into public.contrato_enlaces (contrato_id, token, contacto_id, contacto_nombre, contacto_cargo, telefono, conversacion_id, creado_por)
  values (k.id, v_tok, ct.id, ct.nombre, nullif(btrim(coalesce(ct.cargo, '')), ''), ct.telefono, v_conv.id, auth.uid())
  returning id into v_id;
  select razon_social into v_cli from public.clientes where id = c.cliente_id;
  return jsonb_build_object(
    'enlace', v_id, 'token', v_tok, 'conversacion', v_conv.id, 'telefono', ct.telefono, 'contacto', ct.nombre,
    'ventana_abierta', coalesce(v_conv.ultimo_entrante_en > now() - interval '24 hours', false),
    'numero', k.numero, 'cliente', v_cli,
    'archivo', 'Contrato-' || replace(k.numero, '/', '-') || '.pdf',
    'vence', to_char((now() + interval '7 days') at time zone 'America/La_Paz', 'DD/MM/YYYY'),
    'panel', rtrim(public.contrato_config_texto('panel_url', 'https://reynales-rastreo-despacho.netlify.app'), '/'),
    'plantilla', public.contrato_config_texto('whatsapp_plantilla_contrato', 'contrato_reynales'));
end $$;

-- La función de envío (clave de servicio) registra el resultado.
create or replace function public.contrato_enlace_registrar(p_enlace uuid, p_wa_id text, p_modo text, p_usuario uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
begin
  update public.contrato_enlaces set wa_id = p_wa_id, modo = p_modo, enviado_en = now() where id = p_enlace returning * into e;
  if e.id is null then return; end if;
  insert into public.contrato_eventos (contrato_id, tipo, detalle, por)
  values (e.contrato_id, 'enviado', jsonb_build_object('contacto', e.contacto_nombre, 'telefono', e.telefono, 'modo', p_modo), p_usuario);
end $$;

-- Si el envío falló, el enlace no queda vigente.
create or replace function public.contrato_enlace_descartar(p_enlace uuid)
returns void language sql security definer
set search_path = public as $$
  update public.contrato_enlaces set anulado_en = now() where id = p_enlace and enviado_en is null
$$;

-- ── Página pública del cliente ──────────────────────────────────────────────────────────────
-- Lo que ve el cliente al abrir el enlace. Marca «abierto» la primera vez.
create or replace function public.contrato_por_enlace(p_token text, p_agente text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
  v_vencido boolean;
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null then return jsonb_build_object('estado', 'no_existe'); end if;
  select * into k from public.contratos where id = e.contrato_id;
  if k.estado = 'anulado' then return jsonb_build_object('estado', 'anulado', 'numero', k.numero); end if;
  v_vencido := e.firmado_en is null and e.vence_en < now();
  if e.abierto_en is null and e.firmado_en is null and not v_vencido and e.enviado_en is not null then
    update public.contrato_enlaces set abierto_en = now() where id = e.id;
    insert into public.contrato_eventos (contrato_id, tipo, detalle)
    values (k.id, 'abierto', jsonb_build_object('contacto', e.contacto_nombre, 'agente', left(p_agente, 200)));
  end if;
  return jsonb_build_object(
    'estado', case when e.firmado_en is not null or k.estado = 'firmado' then 'firmado'
                   when v_vencido then 'vencido'
                   when k.estado <> 'firmado_reynales' then 'no_disponible'
                   else 'para_firmar' end,
    'numero', k.numero, 'huella', k.huella, 'codigo', k.codigo,
    'titulo', k.contenido -> 'titulo', 'partes', k.contenido -> 'partes', 'clausulas', k.contenido -> 'clausulas',
    'contacto', e.contacto_nombre, 'cargo', e.contacto_cargo, 'telefono', e.telefono,
    'vence_en', e.vence_en, 'firmado_en', coalesce(e.firmado_en, k.firma_cliente_en),
    'firma_reynales', jsonb_build_object('nombre', k.firma_reynales_nombre, 'cargo', k.firma_reynales_cargo, 'en', k.firma_reynales_en));
end $$;

-- Firma del cliente desde el celular. Devuelve {estado: ok | vencido | firmado | no_disponible | no_existe}.
create or replace function public.firmar_contrato_cliente(p_token text, p_png_base64 text, p_ip text default null, p_agente text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
  v_png bytea;
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null then return jsonb_build_object('estado', 'no_existe'); end if;
  select * into k from public.contratos where id = e.contrato_id for update;
  if e.firmado_en is not null or k.estado = 'firmado' then return jsonb_build_object('estado', 'firmado'); end if;
  if k.estado <> 'firmado_reynales' or e.enviado_en is null then return jsonb_build_object('estado', 'no_disponible'); end if;
  if e.vence_en < now() then return jsonb_build_object('estado', 'vencido'); end if;
  begin
    v_png := decode(p_png_base64, 'base64');
  exception when others then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end;
  if v_png is null or octet_length(v_png) < 200 or substr(v_png, 1, 8) <> '\x89504e470d0a1a0a'::bytea then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end if;
  if octet_length(v_png) > 307200 then raise exception 'La firma es demasiado grande. Borre y firme de nuevo.'; end if;

  insert into public.contrato_firmas_cliente (contrato_id, enlace_id, modo, firma_png, nombre, cargo, telefono, ip, agente)
  values (k.id, e.id, 'celular', v_png, e.contacto_nombre, e.contacto_cargo, e.telefono, left(p_ip, 60), left(p_agente, 300));
  update public.contratos
     set estado = 'firmado', firma_cliente_en = now(), firma_cliente_nombre = e.contacto_nombre,
         firma_cliente_cargo = e.contacto_cargo, firma_cliente_modo = 'celular'
   where id = k.id;
  update public.contrato_enlaces set firmado_en = now(), abierto_en = coalesce(abierto_en, now()), copia_estado = 'pendiente'
   where id = e.id;
  insert into public.contrato_eventos (contrato_id, tipo, detalle)
  values (k.id, 'firmado_cliente', jsonb_build_object('nombre', e.contacto_nombre, 'cargo', e.contacto_cargo, 'telefono', e.telefono,
                                                       'modo', 'celular', 'ip', left(p_ip, 60), 'agente', left(p_agente, 200)));
  return jsonb_build_object('estado', 'ok');
end $$;

-- Todo lo necesario para dibujar el PDF desde el enlace (el cliente ve su contrato con las firmas).
create or replace function public.contrato_pdf_por_enlace(p_token text)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
begin
  e := public.contrato_enlace_de(p_token);
  -- WhatsApp descarga el PDF al enviar, a veces antes de que se registre el envío: se admite por 15 minutos desde su creación.
  if e.id is null or (e.enviado_en is null and e.creado_en < now() - interval '15 minutes') then return null; end if;
  -- Antes de firmar sirve mientras el enlace esté vigente; después, 90 días (copia final).
  if (e.firmado_en is null and e.vence_en < now()) or e.firmado_en < now() - interval '90 days' then return null; end if;
  select * into k from public.contratos where id = e.contrato_id;
  if k.estado = 'anulado' then return null; end if;
  return jsonb_build_object(
    'contrato', to_jsonb(k) - 'pdf_ruta' - 'pdf_sha256' - 'firma_reynales_usuario' - 'generado_por' - 'anulado_por',
    'eventos', coalesce((select jsonb_agg(jsonb_build_object('id', v.id, 'tipo', v.tipo, 'detalle', v.detalle, 'en', v.en) order by v.en)
                           from public.contrato_eventos v where v.contrato_id = k.id and v.tipo <> 'pdf'), '[]'::jsonb),
    'firma_reynales', (select encode(s.firma_png, 'base64') from public.firmantes_secretos s where s.firmante_id = k.firma_reynales_firmante
                        and k.firma_reynales_en is not null),
    'firma_cliente', (select encode(f.firma_png, 'base64') from public.contrato_firmas_cliente f where f.contrato_id = k.id));
end $$;

-- Imagen de la firma del cliente para el PDF del panel.
create or replace function public.imagen_firma_cliente(p_contrato uuid)
returns text language sql stable security definer
set search_path = public as $$
  select encode(f.firma_png, 'base64')
    from public.contrato_firmas_cliente f
    join public.contratos k on k.id = f.contrato_id
    join public.cotizaciones c on c.id = k.cotizacion_id
   where f.contrato_id = p_contrato and public.puede_ver_precio(c.cliente_id)
$$;

-- ── Ficha del panel: enlaces y fotos recibidas ──────────────────────────────────────────────
create or replace function public.contrato_enlaces_ficha(p_contrato uuid)
returns table (id uuid, contacto_nombre text, telefono text, modo text, enviado_en timestamptz, vence_en timestamptz,
               abierto_en timestamptz, firmado_en timestamptz, anulado_en timestamptz, copia_estado text, copia_error text,
               estado_mensaje text, enviado_por text)
language sql stable security definer
set search_path = public as $$
  select e.id, e.contacto_nombre, e.telefono, e.modo, e.enviado_en, e.vence_en, e.abierto_en, e.firmado_en, e.anulado_en,
         e.copia_estado, e.copia_error, m.estado, u.nombre
    from public.contrato_enlaces e
    join public.contratos k on k.id = e.contrato_id
    join public.cotizaciones c on c.id = k.cotizacion_id
    left join public.wa_mensajes m on m.wa_id = e.wa_id
    left join public.usuarios u on u.id = e.creado_por
   where e.contrato_id = p_contrato and e.enviado_en is not null and public.puede_ver_precio(c.cliente_id)
   order by e.enviado_en desc
$$;

-- Fotos (o PDF) que mandó el cliente por WhatsApp después del envío del contrato: candidatas a «firma en papel».
create or replace function public.contrato_fotos_recibidas(p_contrato uuid)
returns table (mensaje_id uuid, momento timestamptz, telefono text, media_ruta text, media_mime text, tipo text)
language sql stable security definer
set search_path = public as $$
  select m.id, m.momento, w.telefono, m.media_ruta, m.media_mime, m.tipo
    from public.contratos k
    join public.cotizaciones c on c.id = k.cotizacion_id
    join public.contrato_enlaces e on e.contrato_id = k.id and e.enviado_en is not null
    join public.wa_mensajes m on m.conversacion_id = e.conversacion_id and m.direccion = 'entrante'
                              and m.momento >= e.enviado_en and m.tipo in ('image', 'document')
    join public.wa_conversaciones w on w.id = m.conversacion_id
   where k.id = p_contrato and k.estado = 'firmado_reynales' and public.puede_ver_precio(c.cliente_id)
   order by m.momento desc
   limit 6
$$;

-- Respaldo en papel: el comercial confirma la foto. p_qr_leido = el panel leyó el QR de la foto y coincide.
create or replace function public.confirmar_foto_contrato(p_contrato uuid, p_mensaje uuid, p_qr_leido boolean)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.contratos;
  e public.contrato_enlaces;
  v_cliente uuid;
begin
  select * into k from public.contratos where id = p_contrato for update;
  if k.id is null then raise exception 'El contrato no existe.'; end if;
  select cliente_id into v_cliente from public.cotizaciones where id = k.cotizacion_id;
  if not public.puede_editar_pedidos(v_cliente) then
    raise exception 'Solo el administrador o el comercial del cliente confirman la firma.' using errcode = '42501';
  end if;
  if k.estado <> 'firmado_reynales' then raise exception 'El contrato no está esperando la firma del cliente.'; end if;
  select x.* into e
    from public.contrato_enlaces x join public.wa_mensajes m on m.conversacion_id = x.conversacion_id
   where x.contrato_id = k.id and x.enviado_en is not null and m.id = p_mensaje and m.direccion = 'entrante'
     and m.momento >= x.enviado_en
   order by x.enviado_en desc limit 1;
  if e.id is null then raise exception 'Esa foto no llegó del contacto al que se envió el contrato.'; end if;
  insert into public.contrato_firmas_cliente (contrato_id, enlace_id, modo, mensaje_id, qr_leido, nombre, cargo, telefono, confirmado_por)
  values (k.id, e.id, 'papel', p_mensaje, coalesce(p_qr_leido, false), e.contacto_nombre, e.contacto_cargo, e.telefono, auth.uid());
  update public.contratos
     set estado = 'firmado', firma_cliente_en = now(), firma_cliente_nombre = e.contacto_nombre,
         firma_cliente_cargo = e.contacto_cargo, firma_cliente_modo = 'papel'
   where id = k.id;
  update public.contrato_enlaces set firmado_en = now(), copia_estado = 'pendiente' where id = e.id;
  update public.contrato_enlaces set anulado_en = now() where contrato_id = k.id and id <> e.id and anulado_en is null and firmado_en is null;
  insert into public.contrato_eventos (contrato_id, tipo, detalle, por)
  values (k.id, 'foto_confirmada', jsonb_build_object('nombre', e.contacto_nombre, 'telefono', e.telefono, 'qr', coalesce(p_qr_leido, false)), auth.uid());
end $$;

-- ── Copia final por WhatsApp (cron → función whatsapp-enviar) ──────────────────────────────
create or replace function public.contrato_copias_pendientes()
returns table (enlace_id uuid, contrato_id uuid, conversacion_id uuid, telefono text, token text, numero text, contacto text,
               ventana_abierta boolean, panel text, plantilla text)
language plpgsql security definer
set search_path = public as $$
begin
  return query
  with elegidos as (
    select x.id from public.contrato_enlaces x
     where (x.copia_estado = 'pendiente' and coalesce(x.copia_intento_en, '-infinity') < now() - interval '5 minutes' * x.copia_intentos)
        or (x.copia_estado = 'enviando' and x.copia_intento_en < now() - interval '10 minutes')
     order by x.firmado_en
     limit 10
     for update skip locked
  )
  update public.contrato_enlaces x
     set copia_estado = 'enviando', copia_intento_en = now(), copia_intentos = x.copia_intentos + 1
    from elegidos s, public.contratos k, public.wa_conversaciones w
   where x.id = s.id and k.id = x.contrato_id and w.id = x.conversacion_id
  returning x.id, x.contrato_id, x.conversacion_id, w.telefono, x.token, k.numero, x.contacto_nombre,
            coalesce(w.ultimo_entrante_en > now() - interval '24 hours', false),
            rtrim(public.contrato_config_texto('panel_url', 'https://reynales-rastreo-despacho.netlify.app'), '/'),
            public.contrato_config_texto('whatsapp_plantilla_contrato_copia', 'contrato_copia_reynales');
end $$;

-- Resultado del envío de la copia. Tras 3 intentos fallidos queda «fallida» y el comercial recibe una tarea.
create or replace function public.contrato_copia_resultado(p_enlace uuid, p_wa_id text, p_error text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  c public.cotizaciones;
  v_resp uuid;
begin
  select * into e from public.contrato_enlaces where id = p_enlace for update;
  if e.id is null then return; end if;
  if p_wa_id is not null then
    update public.contrato_enlaces set copia_estado = 'enviada', copia_wa_id = p_wa_id, copia_error = null where id = e.id;
    insert into public.contrato_eventos (contrato_id, tipo, detalle)
    values (e.contrato_id, 'copia_enviada', jsonb_build_object('contacto', e.contacto_nombre, 'telefono', e.telefono));
    return;
  end if;
  update public.contrato_enlaces
     set copia_estado = case when e.copia_intentos >= 3 then 'fallida' else 'pendiente' end, copia_error = left(p_error, 300)
   where id = e.id;
  if e.copia_intentos >= 3 then
    select c2.* into c from public.cotizaciones c2 join public.contratos k on k.cotizacion_id = c2.id where k.id = e.contrato_id;
    select u.id into v_resp from public.clientes cl join public.usuarios u on u.id = cl.comercial_id and u.activo where cl.id = c.cliente_id;
    v_resp := coalesce(v_resp, e.creado_por);
    if v_resp is not null then
      insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, origen)
      values ('Enviar la copia firmada del contrato',
              'No se pudo enviar sola por WhatsApp a ' || e.contacto_nombre || ': ' || coalesce(left(p_error, 200), 'error')
                || '. Descárguela de la ficha y envíela a mano.',
              now() + interval '1 day', v_resp, c.cliente_id, c.id, 'manual');
    end if;
  end if;
end $$;

-- ── Requisitos para generar el pedido: el contrato firmado aquí también cuenta ───────────────
create or replace function public.cotizacion_requisitos_pedido(p_id uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_contrato boolean;
  v_anticipo boolean;
  v_exige_anticipo boolean;
  v_bloquea boolean := coalesce((public.config_comercial('exigir_contrato_anticipo') #>> '{}')::boolean, false);
  v_pendientes text[] := '{}';
begin
  select * into c from public.cotizaciones where id = p_id;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then return null; end if;
  v_contrato := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'contrato')
             or exists (select 1 from public.contratos where cotizacion_id = p_id and estado = 'firmado');
  v_anticipo := exists (select 1 from public.documentos_comerciales where cotizacion_id = p_id and anulado_en is null and tipo = 'anticipo');
  v_exige_anticipo := c.terminos_pago in ('anticipado', 'anticipo_y_saldo');
  if not v_contrato then v_pendientes := array_append(v_pendientes, 'contrato'); end if;
  if v_exige_anticipo and not v_anticipo then v_pendientes := array_append(v_pendientes, 'anticipo'); end if;
  return jsonb_build_object(
    'hay_contrato', v_contrato,
    'anticipo_exigido', v_exige_anticipo,
    'anticipo_pct', c.anticipo_pct,
    'hay_anticipo', v_anticipo,
    'modo', case when v_bloquea then 'bloqueo' else 'aviso' end,
    'pendientes', to_jsonb(v_pendientes));
end $$;

-- ── Verificación pública: también quién firmó por el comprador ───────────────────────────────
create or replace function public.verificar_contrato(p_codigo text)
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
           'numero', k.numero, 'generado_en', k.generado_en, 'huella', k.huella, 'estado', k.estado,
           'vendedor', coalesce(k.contenido #>> '{partes,vendedor}', 'Industrias Reynales'),
           'comprador', coalesce(k.contenido #>> '{partes,comprador}', cl.razon_social),
           'firma_reynales', case when k.firma_reynales_en is null then null
                                  else jsonb_build_object('nombre', k.firma_reynales_nombre, 'cargo', k.firma_reynales_cargo, 'en', k.firma_reynales_en) end,
           'firma_cliente', case when k.firma_cliente_en is null then null
                                 else jsonb_build_object('nombre', k.firma_cliente_nombre, 'cargo', k.firma_cliente_cargo,
                                                         'en', k.firma_cliente_en, 'modo', k.firma_cliente_modo) end,
           'anulado_en', k.anulado_en)
    from public.contratos k
    join public.cotizaciones c on c.id = k.cotizacion_id
    left join public.clientes cl on cl.id = c.cliente_id
   where k.codigo = upper(btrim(coalesce(p_codigo, '')))
$$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.contrato_config_texto(text, text), public.contrato_enlace_de(text),
  public.contrato_enlace_preparar(uuid, uuid), public.contrato_enlace_registrar(uuid, text, text, uuid),
  public.contrato_enlace_descartar(uuid), public.contrato_por_enlace(text, text),
  public.firmar_contrato_cliente(text, text, text, text), public.contrato_pdf_por_enlace(text),
  public.imagen_firma_cliente(uuid), public.contrato_enlaces_ficha(uuid), public.contrato_fotos_recibidas(uuid),
  public.confirmar_foto_contrato(uuid, uuid, boolean), public.contrato_copias_pendientes(),
  public.contrato_copia_resultado(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.contrato_enlace_preparar(uuid, uuid), public.imagen_firma_cliente(uuid),
  public.contrato_enlaces_ficha(uuid), public.contrato_fotos_recibidas(uuid), public.confirmar_foto_contrato(uuid, uuid, boolean)
  to authenticated;
grant execute on function public.contrato_por_enlace(text, text), public.firmar_contrato_cliente(text, text, text, text),
  public.contrato_pdf_por_enlace(text)
  to anon, authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.contrato_enlace_registrar(uuid, text, text, uuid), public.contrato_enlace_descartar(uuid),
      public.contrato_copias_pendientes(), public.contrato_copia_resultado(uuid, text, text) to service_role;
  end if;
end
$roles$;

-- ── Cron: copia final ───────────────────────────────────────────────────────────────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-contrato-copia-1-min';
    perform cron.schedule(
      'wa-contrato-copia-1-min',
      '* * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "contrato_copias"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.contrato_enlaces where copia_estado in ('pendiente', 'enviando'));
      $job$
    );
  end if;
end
$cron$;
