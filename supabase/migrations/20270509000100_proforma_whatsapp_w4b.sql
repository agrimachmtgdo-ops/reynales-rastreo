-- W4b · Proforma por WhatsApp con «Acepto la proforma» y «Tengo una consulta».
-- • La función «whatsapp-enviar» (acción «proforma») envía el PDF fijo (W4a) a un contacto del cliente:
--   dentro de la ventana de 24 h, mensaje interactivo con el PDF y dos botones; fuera, la plantilla de utilidad
--   «proforma_reynales» (aprobada por Meta) con los mismos botones. Cada envío queda en cotizacion_envios_wa.
-- • Cuando el cliente pulsa un botón, el webhook guarda el mensaje (tipo interactive/button, responde_a = el envío)
--   y el disparador wa_proforma_respuesta decide:
--     Acepto + cotización enviada y vigente + número de un contacto del cliente → aprobada (tipo «whatsapp»),
--       respuesta automática de agradecimiento y tarea «Generar pedido» para el comercial.
--     Acepto fuera de validez (o versión reemplazada) → respuesta automática y tarea para hoy.
--     Consulta → tarea para responder; la conversación queda pendiente (cuenta el tiempo de respuesta).
--     Número que no es contacto del cliente → solo tarea de aviso al comercial; no aprueba.
-- • Las respuestas automáticas las manda el cron «wa-proforma-1-min» (acción «proforma_respuestas»).
-- Reversión: supabase/revertir/20270509000100_proforma_whatsapp_w4b.sql
set search_path = public, extensions;

-- ── Tipos nuevos ─────────────────────────────────────────────────────────────────────────────
alter table public.cotizaciones drop constraint cotizaciones_aprobacion_tipo_check;
alter table public.cotizaciones add constraint cotizaciones_aprobacion_tipo_check
  check (aprobacion_tipo in ('documento', 'telefono', 'whatsapp'));

alter table public.tareas_comerciales drop constraint tareas_comerciales_origen_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_origen_check
  check (origen in ('manual', 'cotizacion', 'whatsapp'));

insert into public.configuracion (clave, valor) values ('whatsapp_plantilla_proforma', '"proforma_reynales"')
on conflict (clave) do nothing;

-- Corrección de W4a: si el choque era otro (la misma ruta ya registrada), avisa en vez de devolver vacío.
create or replace function public.registrar_proforma_emitida(p_cotizacion uuid, p_ruta text, p_sha256 text, p_bytes integer)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  v_id uuid;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  if c.id is null then raise exception 'La cotización no existe.'; end if;
  if not public.puede_editar_pedidos(c.cliente_id) then
    raise exception 'Solo el administrador o el comercial del cliente guardan el PDF de la proforma.';
  end if;
  if c.emitida_en is null or c.numero is null or c.estado in ('borrador', 'pendiente_aprobacion') then
    raise exception 'La cotización todavía no se emitió.';
  end if;
  select id into v_id from public.documentos_comerciales
   where cotizacion_id = p_cotizacion and tipo = 'proforma_emitida' and anulado_en is null;
  if v_id is not null then return v_id; end if;
  if p_ruta is null or split_part(p_ruta, '/', 1) <> 'cotizaciones' or split_part(p_ruta, '/', 2) <> p_cotizacion::text
     or p_ruta !~* '\.pdf$' then
    raise exception 'La ruta del archivo no corresponde a esta cotización.';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'comercial' and name = p_ruta) then
    raise exception 'No se encontró el PDF subido. Vuelva a intentarlo.';
  end if;
  begin
    insert into public.documentos_comerciales (cotizacion_id, pedido_id, tipo, descripcion, ruta, sha256, bytes, mime)
    values (p_cotizacion, c.pedido_id, 'proforma_emitida',
            'Proforma N.º ' || lpad(c.numero::text, 3, '0') || '/' || lpad((c.anio % 100)::text, 2, '0')
              || case when c.version > 1 then ' v' || c.version else '' end,
            p_ruta, lower(p_sha256), p_bytes, 'application/pdf')
    returning id into v_id;
  exception when unique_violation then
    -- Otra persona la guardó al mismo tiempo: vale la primera.
    select id into v_id from public.documentos_comerciales
     where cotizacion_id = p_cotizacion and tipo = 'proforma_emitida' and anulado_en is null;
    if v_id is null then raise exception 'Ese archivo ya está registrado; vuelva a generar el PDF.'; end if;
  end;
  return v_id;
end $$;

-- ── Envíos de la proforma ────────────────────────────────────────────────────────────────────
create table public.cotizacion_envios_wa (
  id                  uuid primary key default gen_random_uuid(),
  cotizacion_id       uuid not null references public.cotizaciones (id) on delete cascade,
  documento_id        uuid references public.documentos_comerciales (id) on delete set null,
  contacto_id         uuid references public.clientes_contactos (id) on delete set null,
  contacto_nombre     text not null,
  telefono            text not null,
  conversacion_id     uuid not null references public.wa_conversaciones (id) on delete cascade,
  modo                text not null check (modo in ('interactivo', 'plantilla')),
  wa_id               text not null unique,
  enviado_por         uuid references public.usuarios (id) on delete set null,
  enviado_en          timestamptz not null default now(),
  respuesta           text check (respuesta in ('acepto', 'consulta')),
  respuesta_wa_id     text,
  respondido_en       timestamptz,
  resultado           text check (resultado in ('aprobada', 'vencida', 'no_vigente', 'ya_aprobada', 'no_contacto', 'consulta')),
  tarea_id            uuid references public.tareas_comerciales (id) on delete set null,
  auto_texto          text,
  auto_estado         text check (auto_estado in ('pendiente', 'enviando', 'enviada', 'fallida')),
  auto_intento_en     timestamptz,
  auto_wa_id          text,
  auto_error          text,
  check ((respuesta is null) = (respondido_en is null)),
  check ((auto_texto is null) = (auto_estado is null))
);
comment on table public.cotizacion_envios_wa is
  'W4b: cada envío de la proforma por WhatsApp (PDF + botones) y la respuesta del cliente. Solo escriben las funciones.';
create index cotizacion_envios_wa_cotizacion on public.cotizacion_envios_wa (cotizacion_id, enviado_en desc);
create index cotizacion_envios_wa_auto on public.cotizacion_envios_wa (auto_estado) where auto_estado in ('pendiente', 'enviando');

alter table public.cotizacion_envios_wa enable row level security;
create policy cotizacion_envios_wa_leer on public.cotizacion_envios_wa for select to authenticated
  using (exists (select 1 from public.cotizaciones c where c.id = cotizacion_id and public.puede_ver_precio(c.cliente_id)));
revoke all on public.cotizacion_envios_wa from anon;
revoke insert, update, delete, truncate on public.cotizacion_envios_wa from authenticated;

-- «USD 116.522,00» (separadores bolivianos, sin depender de la configuración regional del servidor).
create or replace function public.cifra_bo(p_monto numeric)
returns text language sql immutable
set search_path = public as $$
  select translate(to_char(round(coalesce(p_monto, 0), 2), 'FM999,999,999,990.00'), ',.', '.,')
$$;

-- Código visible: «138/26» o «138/26 v2».
create or replace function public.codigo_cotizacion(c public.cotizaciones)
returns text language sql immutable
set search_path = public as $$
  select lpad(c.numero::text, 3, '0') || '/' || lpad((c.anio % 100)::text, 2, '0')
         || case when c.version > 1 then ' v' || c.version else '' end
$$;

-- ── Contactos a los que se puede enviar (ficha de la cotización) ─────────────────────────────
create or replace function public.cotizacion_contactos_whatsapp(p_cotizacion uuid)
returns table (contacto_id uuid, nombre text, cargo text, telefono text, principal boolean,
               conversacion_id uuid, ultimo_entrante_en timestamptz, ventana_abierta boolean)
language sql stable security definer
set search_path = public as $$
  select k.id, k.nombre, k.cargo, k.telefono, k.principal, w.id, w.ultimo_entrante_en,
         coalesce(w.ultimo_entrante_en > now() - interval '24 hours', false)
    from public.cotizaciones c
    join public.clientes_contactos k on k.cliente_id = c.cliente_id and k.telefono is not null
    left join public.wa_conversaciones w on w.telefono = k.telefono
   where c.id = p_cotizacion and public.puede_ver_precio(c.cliente_id)
   order by k.principal desc, k.nombre
$$;

-- ── Preparar un envío (con la sesión de quien envía) ─────────────────────────────────────────
-- Revisa permisos y estado, busca o crea la conversación y devuelve lo que la función necesita.
create or replace function public.wa_proforma_preparar(p_cotizacion uuid, p_contacto uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  k public.clientes_contactos;
  v_doc record;
  v_conv record;
  v_total numeric;
  v_cliente text;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then
    raise exception 'La cotización no existe o no tiene permiso para ver sus precios.' using errcode = '42501';
  end if;
  if not public.wa_puede_enviar() then
    raise exception 'Enviar por WhatsApp todavía no está habilitado para usted (modo de prueba).' using errcode = '42501';
  end if;
  if c.estado <> 'enviada' then raise exception 'Solo se envía una cotización emitida que espera respuesta del cliente.'; end if;
  if c.vence_el < v_hoy then raise exception 'La cotización venció el %: cree una nueva versión antes de enviarla.', to_char(c.vence_el, 'DD/MM/YYYY'); end if;
  select id, ruta into v_doc from public.documentos_comerciales
   where cotizacion_id = p_cotizacion and tipo = 'proforma_emitida' and anulado_en is null;
  if v_doc.id is null then raise exception 'Falta el PDF de la proforma: ábralo una vez con «Descargar PDF» para generarlo.'; end if;
  select * into k from public.clientes_contactos where id = p_contacto;
  if k.id is null or k.cliente_id <> c.cliente_id then raise exception 'Elija un contacto de este cliente.'; end if;
  if k.telefono is null then raise exception 'El contacto no tiene número de WhatsApp.'; end if;

  select id, ultimo_entrante_en, cliente_id into v_conv from public.wa_conversaciones where telefono = k.telefono;
  if v_conv.id is null then
    insert into public.wa_conversaciones (telefono, nombre_perfil, cliente_id)
    values (k.telefono, k.nombre, c.cliente_id)
    returning id, ultimo_entrante_en, cliente_id into v_conv;
  elsif v_conv.cliente_id is null then
    update public.wa_conversaciones set cliente_id = c.cliente_id where id = v_conv.id;
  end if;

  select sum(public.precio_neto_linea(l.id) * l.toneladas) into v_total
    from public.cotizacion_lineas l where l.cotizacion_id = p_cotizacion;
  select razon_social into v_cliente from public.clientes where id = c.cliente_id;
  return jsonb_build_object(
    'conversacion', v_conv.id,
    'telefono', k.telefono,
    'contacto', k.nombre,
    'ventana_abierta', coalesce(v_conv.ultimo_entrante_en > now() - interval '24 hours', false),
    'documento', v_doc.id,
    'ruta', v_doc.ruta,
    'codigo', public.codigo_cotizacion(c),
    'archivo', 'Proforma-' || lpad(c.numero::text, 3, '0') || '-' || lpad((c.anio % 100)::text, 2, '0')
               || case when c.version > 1 then '-v' || c.version else '' end || '.pdf',
    'cliente', v_cliente,
    'total', case when c.moneda = 'USD' then 'USD ' else 'Bs ' end || public.cifra_bo(v_total),
    'vence', to_char(c.vence_el, 'DD/MM/YYYY'),
    'plantilla', coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_plantilla_proforma'), 'proforma_reynales'));
end $$;

-- ── Registrar el envío (la función, con la clave de servicio) ────────────────────────────────
create or replace function public.wa_proforma_registrar(
  p_cotizacion uuid, p_contacto uuid, p_conversacion uuid, p_documento uuid, p_wa_id text, p_modo text, p_usuario uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  k public.clientes_contactos;
  v_id uuid;
begin
  select * into k from public.clientes_contactos where id = p_contacto;
  insert into public.cotizacion_envios_wa (cotizacion_id, documento_id, contacto_id, contacto_nombre, telefono, conversacion_id,
                                           modo, wa_id, enviado_por)
  values (p_cotizacion, p_documento, p_contacto, coalesce(k.nombre, 'Contacto'), coalesce(k.telefono, ''), p_conversacion,
          p_modo, p_wa_id, p_usuario)
  on conflict (wa_id) do nothing
  returning id into v_id;
  insert into public.cotizacion_eventos (cotizacion_id, tipo, detalle, creado_por)
  values (p_cotizacion, 'proforma_whatsapp', jsonb_build_object('envio', v_id, 'contacto', k.nombre, 'modo', p_modo), p_usuario);
  return v_id;
end $$;

-- ── Tarea de aviso para el comercial (o para quien envió, si el cliente no tiene comercial) ───
create or replace function public.wa_proforma_tarea(e public.cotizacion_envios_wa, c public.cotizaciones, p_titulo text, p_detalle text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_resp uuid := coalesce(c.comercial_id, (select comercial_id from public.clientes where id = c.cliente_id), e.enviado_por);
  v_id uuid;
begin
  if v_resp is null then return null; end if;
  insert into public.tareas_comerciales (titulo, detalle, vence_en, responsable_id, cliente_id, cotizacion_id, conversacion_id, origen, creado_por)
  values (left(p_titulo, 120), left(p_detalle, 500), now(), v_resp, c.cliente_id, c.id, e.conversacion_id, 'whatsapp', null)
  returning id into v_id;
  return v_id;
end $$;

-- ── Respuesta del cliente a los botones (disparador sobre wa_mensajes) ───────────────────────
create or replace function public.wa_proforma_respuesta()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  e public.cotizacion_envios_wa;
  c public.cotizaciones;
  v_resp text;
  v_tel text;
  v_contacto boolean;
  v_dia date := (new.momento at time zone 'America/La_Paz')::date;
  v_cod text;
  v_resultado text;
  v_auto text;
  v_tarea uuid;
begin
  select * into e from public.cotizacion_envios_wa where wa_id = new.responde_a for update;
  if e.id is null or e.respuesta is not null then return new; end if;   -- solo vale la primera respuesta
  v_resp := case
    when new.texto ilike 'acepto%' then 'acepto'
    when new.texto ilike '%consulta%' then 'consulta' end;
  if v_resp is null then return new; end if;

  select * into c from public.cotizaciones where id = e.cotizacion_id for update;
  v_cod := public.codigo_cotizacion(c);
  select telefono into v_tel from public.wa_conversaciones where id = new.conversacion_id;
  v_contacto := exists (select 1 from public.clientes_contactos where cliente_id = c.cliente_id and telefono = v_tel);

  if not v_contacto then
    v_resultado := 'no_contacto';
    v_tarea := public.wa_proforma_tarea(e, c, 'Revisar respuesta a la proforma ' || v_cod || ' desde un número no registrado',
      'Respondió «' || new.texto || '» desde +' || coalesce(v_tel, '?') || ', que no es contacto del cliente. No se aprobó: confirme y, si corresponde, agréguelo como contacto.');
  elsif v_resp = 'consulta' then
    v_resultado := 'consulta';
    v_tarea := public.wa_proforma_tarea(e, c, 'Responder consulta sobre la proforma ' || v_cod,
      e.contacto_nombre || ' pulsó «Tengo una consulta». Respóndale por WhatsApp.');
  elsif c.estado = 'aprobada' then
    v_resultado := 'ya_aprobada';
  elsif c.estado <> 'enviada' then
    v_resultado := 'no_vigente';
    v_auto := 'Gracias por su respuesta. Esta proforma (N.º ' || v_cod || ') ya no está vigente: su comercial le enviará la versión actualizada.';
    v_tarea := public.wa_proforma_tarea(e, c, 'Enviar versión vigente de la proforma ' || v_cod,
      e.contacto_nombre || ' aceptó por WhatsApp una proforma que ya no está vigente (' || c.estado || ').');
  elsif v_dia > c.vence_el or v_dia < (c.emitida_en at time zone 'America/La_Paz')::date then
    v_resultado := 'vencida';
    v_auto := 'Gracias por su respuesta. La proforma N.º ' || v_cod || ' venció el ' || to_char(c.vence_el, 'DD/MM/YYYY')
              || ': su comercial le enviará hoy una versión actualizada.';
    v_tarea := public.wa_proforma_tarea(e, c, 'Proforma ' || v_cod || ' aceptada después de vencer',
      e.contacto_nombre || ' pulsó «Acepto» el ' || to_char(v_dia, 'DD/MM/YYYY') || ', después de la validez. Cree una nueva versión y envíela.');
  else
    v_resultado := 'aprobada';
    update public.cotizaciones
       set estado = 'aprobada', aprobada_en = new.momento, aprobada_registrada_en = now(), aprobada_registro = null,
           aprobacion_tipo = 'whatsapp',
           aprobacion_nota = left(e.contacto_nombre || ' (+' || v_tel || ') pulsó «Acepto la proforma» por WhatsApp', 300)
     where id = c.id;
    v_auto := 'Gracias, recibimos su aceptación de la proforma N.º ' || v_cod
              || '. Su comercial le escribirá para coordinar el contrato y el despacho.';
    v_tarea := public.wa_proforma_tarea(e, c, 'Proforma ' || v_cod || ' aceptada por WhatsApp: generar pedido',
      e.contacto_nombre || ' aceptó la proforma con el botón de WhatsApp. Revise los requisitos y genere el pedido.');
  end if;

  update public.cotizacion_envios_wa
     set respuesta = v_resp, respuesta_wa_id = new.wa_id, respondido_en = new.momento, resultado = v_resultado,
         tarea_id = v_tarea, auto_texto = v_auto, auto_estado = case when v_auto is not null then 'pendiente' end
   where id = e.id;
  insert into public.cotizacion_eventos (cotizacion_id, tipo, detalle, creado_por)
  values (c.id, 'respuesta_whatsapp', jsonb_build_object('envio', e.id, 'respuesta', v_resp, 'resultado', v_resultado), null);
  return new;
end $$;

create trigger wa_proforma_respuesta after insert on public.wa_mensajes
  for each row when (new.direccion = 'entrante' and new.responde_a is not null and new.tipo in ('interactive', 'button'))
  execute function public.wa_proforma_respuesta();

-- ── Respuestas automáticas pendientes (cron → función) ───────────────────────────────────────
create or replace function public.wa_proforma_respuestas_pendientes()
returns table (envio_id uuid, conversacion_id uuid, telefono text, texto text)
language plpgsql security definer
set search_path = public as $$
begin
  return query
  with elegidos as (
    select x.id from public.cotizacion_envios_wa x
     where x.auto_estado = 'pendiente'
        or (x.auto_estado = 'enviando' and x.auto_intento_en < now() - interval '10 minutes')
     order by x.respondido_en
     limit 20
     for update skip locked
  )
  update public.cotizacion_envios_wa x
     set auto_estado = 'enviando', auto_intento_en = now()
    from elegidos s, public.wa_conversaciones w
   where x.id = s.id and w.id = x.conversacion_id
  returning x.id, x.conversacion_id, w.telefono, x.auto_texto;
end $$;

create or replace function public.wa_proforma_respuesta_resultado(p_envio uuid, p_wa_id text, p_error text)
returns void language sql security definer
set search_path = public as $$
  update public.cotizacion_envios_wa
     set auto_estado = case when p_wa_id is not null then 'enviada' else 'fallida' end,
         auto_wa_id = p_wa_id, auto_error = left(p_error, 300)
   where id = p_envio
$$;

-- ── Historial para la ficha ──────────────────────────────────────────────────────────────────
create or replace function public.cotizacion_envios_whatsapp(p_cotizacion uuid)
returns table (id uuid, contacto_nombre text, telefono text, modo text, enviado_en timestamptz, enviado_por text,
               estado text, error text, respuesta text, respondido_en timestamptz, resultado text,
               auto_estado text, tarea_id uuid, conversacion_id uuid)
language sql stable security definer
set search_path = public as $$
  select e.id, e.contacto_nombre, e.telefono, e.modo, e.enviado_en, u.nombre, m.estado, m.error,
         e.respuesta, e.respondido_en, e.resultado, e.auto_estado, e.tarea_id, e.conversacion_id
    from public.cotizacion_envios_wa e
    join public.cotizaciones c on c.id = e.cotizacion_id
    left join public.usuarios u on u.id = e.enviado_por
    left join public.wa_mensajes m on m.wa_id = e.wa_id
   where e.cotizacion_id = p_cotizacion and public.puede_ver_precio(c.cliente_id)
   order by e.enviado_en desc
$$;

-- ── Permisos ─────────────────────────────────────────────────────────────────────────────────
revoke all on function public.cifra_bo(numeric), public.codigo_cotizacion(public.cotizaciones) from public, anon;
grant execute on function public.cifra_bo(numeric), public.codigo_cotizacion(public.cotizaciones) to authenticated;
revoke all on function public.cotizacion_contactos_whatsapp(uuid), public.wa_proforma_preparar(uuid, uuid),
  public.cotizacion_envios_whatsapp(uuid) from public, anon;
grant execute on function public.cotizacion_contactos_whatsapp(uuid), public.wa_proforma_preparar(uuid, uuid),
  public.cotizacion_envios_whatsapp(uuid) to authenticated;
revoke all on function public.wa_proforma_registrar(uuid, uuid, uuid, uuid, text, text, uuid),
  public.wa_proforma_tarea(public.cotizacion_envios_wa, public.cotizaciones, text, text),
  public.wa_proforma_respuesta(),
  public.wa_proforma_respuestas_pendientes(), public.wa_proforma_respuesta_resultado(uuid, text, text)
  from public, anon, authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_proforma_registrar(uuid, uuid, uuid, uuid, text, text, uuid),
      public.wa_proforma_respuestas_pendientes(), public.wa_proforma_respuesta_resultado(uuid, text, text) to service_role;
  end if;
end
$roles$;

-- ── Cron: respuestas automáticas a los botones ──────────────────────────────────────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-proforma-1-min';
    perform cron.schedule(
      'wa-proforma-1-min',
      '* * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/whatsapp-enviar',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{"accion": "proforma_respuestas"}'::jsonb,
          timeout_milliseconds := 60000
        )
        where exists (select 1 from public.cotizacion_envios_wa where auto_estado in ('pendiente', 'enviando'));
      $job$
    );
  end if;
end
$cron$;
