-- E3 · Identidad al firmar (revisión del módulo de cotización del 12-dic-2026).
-- En /f/<enlace>, antes de firmar, el cliente:
--  1. pide un código de 6 dígitos, que llega por WhatsApp al mismo número del enlace (vence a los 10 minutos;
--     3 intentos por código; un código nuevo cada 60 segundos como mínimo y hasta 5 por enlace);
--  2. escribe el código, su nombre completo y su n.º de documento;
--  3. marca «Declaro que tengo facultad para obligar a <empresa>».
-- Todo queda en contrato_firmas_cliente y en la hoja de constancia (evento «firmado_cliente»).
-- El código se guarda solo cifrado (bcrypt) y no queda escrito en la conversación del panel: nadie de Reynales lo ve.
-- La firma en papel con foto (respaldo) no cambia.
-- Reversión: supabase/revertir/20270818000100_firma_identidad.sql
set search_path = public, extensions;

alter table public.contrato_enlaces
  add column if not exists codigo_hash          text,
  add column if not exists codigo_creado_en     timestamptz,
  add column if not exists codigo_vence_en      timestamptz,
  add column if not exists codigo_intentos      integer not null default 0,
  add column if not exists codigos_enviados     integer not null default 0,
  add column if not exists codigo_wa_id         text,
  add column if not exists codigo_error         text,
  add column if not exists codigo_verificado_en timestamptz;
comment on column public.contrato_enlaces.codigo_hash is 'E3: código de 6 dígitos para firmar, cifrado con bcrypt (nunca en claro).';

alter table public.contrato_firmas_cliente
  add column if not exists nombre_escrito       text,
  add column if not exists documento            text,
  add column if not exists declara_facultad     boolean,
  add column if not exists codigo_verificado_en timestamptz;
comment on column public.contrato_firmas_cliente.nombre_escrito is 'E3: nombre completo escrito por quien firma en el celular.';
comment on column public.contrato_firmas_cliente.documento is 'E3: n.º de documento escrito por quien firma.';
comment on column public.contrato_firmas_cliente.declara_facultad is 'E3: marcó «Declaro que tengo facultad para obligar a la empresa».';

insert into public.configuracion (clave, valor)
values ('whatsapp_plantilla_codigo_firma', '"codigo_firma_reynales"')
on conflict (clave) do nothing;

-- ── 1. Código: lo genera la función de envío (clave de servicio) a pedido de la página del enlace ─────
create or replace function public.contrato_codigo_generar(p_token text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
  v_cod text;
  v_conv record;
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null then return jsonb_build_object('estado', 'no_existe'); end if;
  select * into k from public.contratos where id = e.contrato_id;
  if e.firmado_en is not null or k.estado = 'firmado' then return jsonb_build_object('estado', 'firmado'); end if;
  if k.estado <> 'firmado_reynales' or e.enviado_en is null then return jsonb_build_object('estado', 'no_disponible'); end if;
  if e.vence_en < now() then return jsonb_build_object('estado', 'vencido'); end if;
  if e.codigo_creado_en > now() - interval '60 seconds' then return jsonb_build_object('estado', 'espere'); end if;
  if e.codigos_enviados >= 5 then return jsonb_build_object('estado', 'limite'); end if;

  v_cod := lpad(((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint) % 1000000)::text, 6, '0');
  update public.contrato_enlaces
     set codigo_hash = crypt(v_cod, gen_salt('bf', 8)), codigo_creado_en = now(), codigo_vence_en = now() + interval '10 minutes',
         codigo_intentos = 0, codigos_enviados = codigos_enviados + 1, codigo_wa_id = null, codigo_error = null,
         codigo_verificado_en = null
   where id = e.id;
  select id, ultimo_entrante_en into v_conv from public.wa_conversaciones where id = e.conversacion_id;
  return jsonb_build_object(
    'estado', 'ok', 'enlace', e.id, 'codigo', v_cod, 'telefono', e.telefono, 'conversacion', e.conversacion_id,
    'numero', k.numero, 'ventana_abierta', coalesce(v_conv.ultimo_entrante_en > now() - interval '24 hours', false),
    'plantilla', public.contrato_config_texto('whatsapp_plantilla_codigo_firma', 'codigo_firma_reynales'));
end $$;

-- Resultado del envío del código (clave de servicio). Si falló, el código no sirve y se puede pedir otro enseguida.
create or replace function public.contrato_codigo_resultado(p_enlace uuid, p_wa_id text, p_error text)
returns void language sql security definer
set search_path = public as $$
  update public.contrato_enlaces
     set codigo_wa_id = p_wa_id, codigo_error = left(p_error, 300),
         codigo_hash = case when p_wa_id is null then null else codigo_hash end,
         codigo_creado_en = case when p_wa_id is null then null else codigo_creado_en end,
         codigos_enviados = case when p_wa_id is null then greatest(codigos_enviados - 1, 0) else codigos_enviados end
   where id = p_enlace
$$;

-- ── 2. El cliente escribe el código (página pública, sin sesión) ─────────────────────────────────────
create or replace function public.contrato_codigo_verificar(p_token text, p_codigo text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  e public.contrato_enlaces;
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null or e.firmado_en is not null then return jsonb_build_object('estado', 'no_existe'); end if;
  if e.codigo_hash is null then return jsonb_build_object('estado', 'sin_codigo'); end if;
  if e.codigo_intentos >= 3 then return jsonb_build_object('estado', 'bloqueado'); end if;
  if e.codigo_vence_en < now() then return jsonb_build_object('estado', 'vencido'); end if;
  if p_codigo is null or btrim(p_codigo) !~ '^[0-9]{6}$' or crypt(btrim(p_codigo), e.codigo_hash) <> e.codigo_hash then
    update public.contrato_enlaces set codigo_intentos = codigo_intentos + 1 where id = e.id;
    return jsonb_build_object('estado', case when e.codigo_intentos + 1 >= 3 then 'bloqueado' else 'incorrecto' end,
                              'quedan', greatest(3 - (e.codigo_intentos + 1), 0));
  end if;
  update public.contrato_enlaces set codigo_verificado_en = now() where id = e.id;
  return jsonb_build_object('estado', 'ok');
end $$;

-- ── 3. Firma en el celular: exige código verificado, nombre, documento y declaración ─────────────────
drop function if exists public.firmar_contrato_cliente(text, text, text, text);
create or replace function public.firmar_contrato_cliente(
  p_token text, p_png_base64 text, p_ip text default null, p_agente text default null,
  p_nombre text default null, p_documento text default null, p_declara boolean default false)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  e public.contrato_enlaces;
  k public.contratos;
  v_png bytea;
  v_nombre text := regexp_replace(btrim(coalesce(p_nombre, '')), '\s+', ' ', 'g');
  v_doc text := upper(regexp_replace(btrim(coalesce(p_documento, '')), '\s+', '', 'g'));
begin
  e := public.contrato_enlace_de(p_token);
  if e.id is null then return jsonb_build_object('estado', 'no_existe'); end if;
  select * into k from public.contratos where id = e.contrato_id for update;
  if e.firmado_en is not null or k.estado = 'firmado' then return jsonb_build_object('estado', 'firmado'); end if;
  if k.estado <> 'firmado_reynales' or e.enviado_en is null then return jsonb_build_object('estado', 'no_disponible'); end if;
  if e.vence_en < now() then return jsonb_build_object('estado', 'vencido'); end if;
  -- E3 · Identidad: código confirmado (del último código enviado, hace menos de 30 minutos).
  if e.codigo_verificado_en is null or e.codigo_verificado_en < e.codigo_creado_en
     or e.codigo_verificado_en < now() - interval '30 minutes' then
    return jsonb_build_object('estado', 'falta_codigo');
  end if;
  if length(v_nombre) < 5 or length(v_nombre) > 120 or v_nombre !~ '\S+\s+\S+' then
    raise exception 'Escriba su nombre completo (nombre y apellido).';
  end if;
  if v_doc !~ '^[0-9A-Z][0-9A-Z.\-]{3,29}$' then raise exception 'Escriba su número de documento.'; end if;
  if not coalesce(p_declara, false) then raise exception 'Marque la declaración de facultad para firmar por la empresa.'; end if;
  begin
    v_png := decode(p_png_base64, 'base64');
  exception when others then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end;
  if v_png is null or octet_length(v_png) < 200 or substr(v_png, 1, 8) <> '\x89504e470d0a1a0a'::bytea then
    raise exception 'La firma no es válida. Vuelva a firmar.';
  end if;
  if octet_length(v_png) > 307200 then raise exception 'La firma es demasiado grande. Borre y firme de nuevo.'; end if;

  insert into public.contrato_firmas_cliente (contrato_id, enlace_id, modo, firma_png, nombre, cargo, telefono, ip, agente,
                                              nombre_escrito, documento, declara_facultad, codigo_verificado_en)
  values (k.id, e.id, 'celular', v_png, e.contacto_nombre, e.contacto_cargo, e.telefono, left(p_ip, 60), left(p_agente, 300),
          v_nombre, v_doc, true, e.codigo_verificado_en);
  update public.contratos
     set estado = 'firmado', firma_cliente_en = now(), firma_cliente_nombre = v_nombre,
         firma_cliente_cargo = e.contacto_cargo, firma_cliente_modo = 'celular'
   where id = k.id;
  update public.contrato_enlaces set firmado_en = now(), abierto_en = coalesce(abierto_en, now()), copia_estado = 'pendiente',
         codigo_hash = null
   where id = e.id;
  insert into public.contrato_eventos (contrato_id, tipo, detalle)
  values (k.id, 'firmado_cliente', jsonb_build_object('nombre', v_nombre, 'contacto', e.contacto_nombre, 'cargo', e.contacto_cargo,
                                                       'documento', v_doc, 'declara_facultad', true, 'empresa', k.contenido -> 'partes' ->> 'comprador',
                                                       'codigo_verificado', e.codigo_verificado_en, 'telefono', e.telefono,
                                                       'modo', 'celular', 'ip', left(p_ip, 60), 'agente', left(p_agente, 200)));
  return jsonb_build_object('estado', 'ok');
end $$;

revoke all on function public.contrato_codigo_generar(text), public.contrato_codigo_resultado(uuid, text, text),
  public.contrato_codigo_verificar(text, text),
  public.firmar_contrato_cliente(text, text, text, text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.contrato_codigo_generar(text), public.contrato_codigo_resultado(uuid, text, text) to service_role;
grant execute on function public.contrato_codigo_verificar(text, text),
  public.firmar_contrato_cliente(text, text, text, text, text, text, boolean) to anon, authenticated, service_role;
