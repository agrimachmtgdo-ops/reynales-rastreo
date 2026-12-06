-- Corrección 1 · enviar a la persona correcta (fallas 1, 2 y 6 de la prueba del 6-dic; diseño
-- «Corrección 1 - enviar a la persona correcta», aprobado y ajustado por Ronald el 2026-12-06).
--
-- * La cotización guarda quién la pidió (contacto_id) y de qué chat salió (conversacion_id).
--   - «Cotizar con estos datos» lo llena con cotizacion_desde_chat (y deja a quien escribió como contacto).
--   - En las demás, se toma del nombre escrito en «Contacto» solo si coincide con UN contacto del cliente.
-- * cotizacion_contactos_whatsapp dice quién pidió la cotización (pidio) y quién aceptó la proforma (acepto),
--   para marcarlo en el envío de la proforma y del contrato. La principal ya no se marca sola.
-- * Unir una conversación a un cliente deja el número como contacto (con el nombre del perfil, editable).
--   Un número es contacto de UN solo cliente (decisión de Ronald, 2026-12-06): si ya es de otro, solo se avisa de cuál.
-- * Teléfonos de contactos: 8 dígitos → +591; 9 dígitos que empiezan en 9 → error (pide +51); sin código no se guarda.
-- * El WhatsApp y la persona de contacto sueltos del cliente muestran el contacto principal (se copian solos).
--
-- Los números ya guardados sin código se corrigen aparte, una sola vez: 20270607000200_telefonos_contactos.
-- No borra datos. Reversión: supabase/revertir/20270607000100_envio_persona_correcta.sql
set search_path = public, extensions;

-- ── Teléfono de un contacto ─────────────────────────────────────────────────────────────────
-- Devuelve el número solo con dígitos y con código de país, o un error que se muestra tal cual.
create or replace function public.contacto_telefono(p text)
returns text language plpgsql immutable
set search_path = public as $$
declare
  t text := regexp_replace(coalesce(p, ''), '[^0-9+]', '', 'g');
  d text := regexp_replace(coalesce(p, ''), '\D', '', 'g');
  v text;
begin
  if d = '' then return null; end if;
  if left(t, 1) = '+' or left(d, 2) = '00' then
    v := public.normalizar_telefono('+' || regexp_replace(d, '^00', ''));
    if v is null then raise exception 'Teléfono no válido: revise el código de país y los dígitos.' using hint = 'telefono'; end if;
    return substr(v, 2);
  end if;
  if length(d) = 8 then
    v := public.normalizar_telefono('+591' || d);
    if v is null then raise exception 'No parece un número de Bolivia: escríbalo con su código de país (ej. +591 71234567).' using hint = 'telefono'; end if;
    return substr(v, 2);
  end if;
  if length(d) = 9 and left(d, 1) = '9' then
    raise exception 'Parece de Perú: escríbalo con +51 (ej. +51 955 120 044). No se guarda sin código.' using hint = 'telefono';
  end if;
  v := public.normalizar_telefono('+' || d);
  if v is null or length(d) < 10 then
    raise exception 'Escriba el número con su código de país (ej. +591 71234567 o +51 955 120 044).' using hint = 'telefono';
  end if;
  return substr(v, 2);
end $$;

-- Clientes que tienen este número como contacto (completo o guardado sin código). Hoy, a lo más uno.
create or replace function public.wa_clientes_del_numero(p_telefono text)
returns setof uuid language sql stable security definer
set search_path = public as $$
  select distinct k.cliente_id from public.clientes_contactos k
   where p_telefono is not null and (k.telefono = p_telefono or public.wa_mismo_numero(k.telefono, p_telefono))
$$;

-- Guardar un contacto: el teléfono se guarda con código de país; un número es contacto de un solo cliente.
create or replace function public.cliente_contacto_guardar(
  p_cliente uuid, p_id uuid, p_nombre text, p_cargo text, p_telefono text, p_correo text, p_principal boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_tel text := public.contacto_telefono(p_telefono);
  v_otro text;
begin
  if not exists (select 1 from public.clientes where id = p_cliente) then raise exception 'Cliente no encontrado.'; end if;
  if not public.cliente_contacto_puede(p_cliente) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  if nullif(btrim(p_nombre), '') is null then raise exception 'Anote el nombre del contacto.'; end if;
  if v_tel is null and nullif(btrim(p_correo), '') is null then raise exception 'Anote un teléfono o un correo.'; end if;
  if v_tel is not null then
    if exists (select 1 from public.clientes_contactos k where k.cliente_id = p_cliente and k.id is distinct from p_id
                 and (k.telefono = v_tel or public.wa_mismo_numero(k.telefono, v_tel))) then
      raise exception 'Ese número ya es contacto de este cliente.' using hint = 'telefono';
    end if;
    select string_agg(distinct c.razon_social, ', ') into v_otro
      from public.clientes_contactos k join public.clientes c on c.id = k.cliente_id
     where k.cliente_id <> p_cliente and (k.telefono = v_tel or public.wa_mismo_numero(k.telefono, v_tel));
    if v_otro is not null then
      raise exception 'Ese número ya es contacto de %.', v_otro using hint = 'otro_cliente';
    end if;
  end if;
  if coalesce(p_principal, false)
     or not exists (select 1 from public.clientes_contactos where cliente_id = p_cliente and principal and id is distinct from p_id) then
    update public.clientes_contactos set principal = false where cliente_id = p_cliente and principal and id is distinct from p_id;
    p_principal := true;
  end if;
  if p_id is null then
    insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, correo, principal, creado_por)
    values (p_cliente, btrim(p_nombre), nullif(btrim(p_cargo), ''), v_tel, nullif(btrim(p_correo), ''), p_principal, auth.uid())
    returning id into v_id;
  else
    update public.clientes_contactos
       set nombre = btrim(p_nombre), cargo = nullif(btrim(p_cargo), ''), telefono = v_tel, correo = nullif(btrim(p_correo), ''),
           principal = p_principal
     where id = p_id and cliente_id = p_cliente;
    if not found then raise exception 'Contacto no encontrado.'; end if;
  end if;
  perform public.wa_unir_por_contacto(v_id);
  return v_id;
end $$;

-- ── Unir una conversación a un cliente: el número queda como contacto ───────────────────────
create or replace function public.wa_unir_cliente(p_conversacion uuid, p_cliente uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_comercial uuid;
  w public.wa_conversaciones;
begin
  perform public.wa_exigir(p_conversacion);
  if p_cliente is not null then
    select comercial_id into v_comercial from public.clientes where id = p_cliente;
    if not found then raise exception 'Cliente no encontrado.'; end if;
  end if;
  perform set_config('wa.motivo', 'cliente', true);
  update public.wa_conversaciones
     set cliente_id = p_cliente,
         tipo_contacto = case when p_cliente is not null then 'cliente'
                              when tipo_contacto = 'cliente' then null else tipo_contacto end,
         asignado_a = coalesce(asignado_a, v_comercial),
         actualizado_en = now()
   where id = p_conversacion
  returning * into w;
  perform set_config('wa.motivo', '', true);
  -- Corrección 1: el número pasa a ser contacto del cliente, salvo que ya sea contacto de otro (la pantalla avisa de cuál).
  if p_cliente is not null and w.telefono is not null and public.cliente_contacto_puede(p_cliente)
     and not exists (select 1 from public.wa_clientes_del_numero(w.telefono)) then
    insert into public.clientes_contactos (cliente_id, nombre, telefono, principal, origen, creado_por)
    values (p_cliente, left(coalesce(nullif(btrim(w.nombre_perfil), ''), 'Contacto de WhatsApp'), 80), w.telefono,
            not exists (select 1 from public.clientes_contactos where cliente_id = p_cliente and principal), 'whatsapp', auth.uid());
  end if;
end $$;

-- Estado del número de una conversación frente a los contactos: el contacto en su cliente y los otros clientes.
create or replace function public.wa_contacto_conversacion(p_conversacion uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
  k public.clientes_contactos;
begin
  perform public.wa_exigir(p_conversacion);
  select * into w from public.wa_conversaciones where id = p_conversacion;
  if w.telefono is null then return null; end if;
  if w.cliente_id is not null then
    select * into k from public.clientes_contactos
     where cliente_id = w.cliente_id and (telefono = w.telefono or public.wa_mismo_numero(telefono, w.telefono))
     order by (telefono = w.telefono) desc limit 1;
  end if;
  return jsonb_build_object(
    'telefono', w.telefono,
    'nombre_perfil', w.nombre_perfil,
    'contacto_id', k.id,
    'contacto_nombre', k.nombre,
    'puede', w.cliente_id is not null and public.cliente_contacto_puede(w.cliente_id),
    'otros', coalesce((select jsonb_agg(c.razon_social order by c.razon_social)
                         from public.clientes c
                        where c.id in (select public.wa_clientes_del_numero(w.telefono))
                          and c.id is distinct from w.cliente_id), '[]'::jsonb));
end $$;

-- Guarda (o corrige el nombre de) el número de la conversación como contacto de su cliente.
-- Si el número ya es contacto de otro cliente, no se agrega (un número, un cliente).
create or replace function public.wa_contacto_agregar(p_conversacion uuid, p_nombre text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
  k public.clientes_contactos;
  v_otro text;
  v_id uuid;
begin
  perform public.wa_exigir(p_conversacion);
  select * into w from public.wa_conversaciones where id = p_conversacion;
  if w.cliente_id is null then raise exception 'Primero una la conversación a un cliente.'; end if;
  if w.telefono is null then raise exception 'La conversación no tiene número.'; end if;
  if not public.cliente_contacto_puede(w.cliente_id) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  if nullif(btrim(p_nombre), '') is null then raise exception 'Anote el nombre del contacto.'; end if;
  select * into k from public.clientes_contactos
   where cliente_id = w.cliente_id and (telefono = w.telefono or public.wa_mismo_numero(telefono, w.telefono))
   order by (telefono = w.telefono) desc limit 1;
  if k.id is not null then
    update public.clientes_contactos set nombre = left(btrim(p_nombre), 80) where id = k.id;
    return k.id;
  end if;
  select string_agg(distinct c.razon_social, ', ') into v_otro
    from public.clientes c where c.id in (select public.wa_clientes_del_numero(w.telefono));
  if v_otro is not null then
    raise exception 'Ese número ya es contacto de %: un número solo puede ser contacto de un cliente.', v_otro using hint = 'otro_cliente';
  end if;
  insert into public.clientes_contactos (cliente_id, nombre, telefono, principal, origen, creado_por)
  values (w.cliente_id, left(btrim(p_nombre), 80), w.telefono,
          not exists (select 1 from public.clientes_contactos where cliente_id = w.cliente_id and principal), 'whatsapp', auth.uid())
  returning id into v_id;
  return v_id;
end $$;

-- ── Quién pidió la cotización ───────────────────────────────────────────────────────────────
alter table public.cotizaciones
  add column contacto_id uuid references public.clientes_contactos (id) on delete set null,
  add column conversacion_id uuid references public.wa_conversaciones (id) on delete set null;
comment on column public.cotizaciones.contacto_id is 'Corrección 1: contacto del cliente que pidió la cotización (se marca al enviar la proforma).';
comment on column public.cotizaciones.conversacion_id is 'Corrección 1: conversación de WhatsApp de la que salió la cotización («Cotizar con estos datos»).';

-- El único contacto del cliente cuyo nombre coincide con lo escrito («Saray» → «Saray Yesenia»). Si hay dos, ninguno.
create or replace function public.cotizacion_contacto_por_nombre(p_cliente uuid, p_nombre text)
returns uuid language sql stable
set search_path = public as $$
  select case when count(*) = 1 then min(k.id::text)::uuid end
    from public.clientes_contactos k
   where k.cliente_id = p_cliente and nullif(btrim(p_nombre), '') is not null
     and (lower(k.nombre) = lower(btrim(p_nombre)) or lower(k.nombre) like lower(btrim(p_nombre)) || ' %')
$$;

create or replace function public.cotizacion_contacto_inferir()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  -- Otro cliente: el contacto anterior ya no sirve.
  if new.contacto_id is not null and not exists (
       select 1 from public.clientes_contactos where id = new.contacto_id and cliente_id = new.cliente_id) then
    new.contacto_id := null;
  end if;
  -- Nueva versión: el mismo que pidió la anterior.
  if new.contacto_id is null and new.anterior_id is not null then
    select a.contacto_id, coalesce(new.conversacion_id, a.conversacion_id) into new.contacto_id, new.conversacion_id
      from public.cotizaciones a where a.id = new.anterior_id and a.cliente_id = new.cliente_id;
  end if;
  -- Cambió el nombre escrito: se busca de nuevo (si no es el mismo contacto).
  if tg_op = 'UPDATE' and new.contacto is distinct from old.contacto and new.contacto_id is not distinct from old.contacto_id
     and new.contacto_id is not null
     and not exists (select 1 from public.clientes_contactos k where k.id = new.contacto_id
                       and (lower(k.nombre) = lower(btrim(new.contacto)) or lower(k.nombre) like lower(btrim(new.contacto)) || ' %')) then
    new.contacto_id := null;
  end if;
  if new.contacto_id is null then
    new.contacto_id := public.cotizacion_contacto_por_nombre(new.cliente_id, new.contacto);
  end if;
  return new;
end $$;
create trigger cotizacion_contacto_inferir before insert or update of contacto, cliente_id, contacto_id on public.cotizaciones
  for each row execute function public.cotizacion_contacto_inferir();

-- Cotizaciones que ya existen: por el nombre escrito, solo si coincide con un único contacto.
update public.cotizaciones c set contacto_id = public.cotizacion_contacto_por_nombre(c.cliente_id, c.contacto)
 where c.contacto_id is null and public.cotizacion_contacto_por_nombre(c.cliente_id, c.contacto) is not null;

-- «Cotizar con estos datos»: la cotización recuerda el chat y quién escribió (y lo deja como contacto del cliente).
create or replace function public.cotizacion_desde_chat(p_cotizacion uuid, p_conversacion uuid)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  c public.cotizaciones;
  w public.wa_conversaciones;
  v_contacto uuid;
begin
  select * into c from public.cotizaciones where id = p_cotizacion;
  if c.id is null or not public.puede_ver_precio(c.cliente_id) then
    raise exception 'La cotización no existe o no tiene permiso para verla.' using errcode = '42501';
  end if;
  perform public.wa_exigir(p_conversacion);
  select * into w from public.wa_conversaciones where id = p_conversacion;
  if w.cliente_id is distinct from c.cliente_id or w.telefono is null then return null; end if;
  select id into v_contacto from public.clientes_contactos
   where cliente_id = c.cliente_id and (telefono = w.telefono or public.wa_mismo_numero(telefono, w.telefono))
   order by (telefono = w.telefono) desc limit 1;
  if v_contacto is null and public.cliente_contacto_puede(c.cliente_id)
     and not exists (select 1 from public.wa_clientes_del_numero(w.telefono)) then
    insert into public.clientes_contactos (cliente_id, nombre, telefono, principal, origen, creado_por)
    values (c.cliente_id, left(coalesce(nullif(btrim(w.nombre_perfil), ''), nullif(btrim(c.contacto), ''), 'Contacto de WhatsApp'), 80), w.telefono,
            not exists (select 1 from public.clientes_contactos where cliente_id = c.cliente_id and principal), 'whatsapp', auth.uid())
    returning id into v_contacto;
  end if;
  update public.cotizaciones set conversacion_id = p_conversacion, contacto_id = coalesce(v_contacto, contacto_id)
   where id = p_cotizacion;
  return v_contacto;
end $$;

-- ── Contactos para enviar la proforma o el contrato ─────────────────────────────────────────
-- pidio: pidió esta cotización (se marca en la proforma). acepto: aceptó la proforma por WhatsApp (se marca en el contrato).
drop function if exists public.cotizacion_contactos_whatsapp(uuid);
create function public.cotizacion_contactos_whatsapp(p_cotizacion uuid)
returns table (contacto_id uuid, nombre text, cargo text, telefono text, principal boolean,
               conversacion_id uuid, ultimo_entrante_en timestamptz, ventana_abierta boolean, pidio boolean, acepto boolean)
language sql stable security definer
set search_path = public as $$
  select k.id, k.nombre, k.cargo, k.telefono, k.principal, w.id, w.ultimo_entrante_en,
         coalesce(w.ultimo_entrante_en > now() - interval '24 hours', false),
         k.id = c.contacto_id,
         k.id is not distinct from (select e.contacto_id from public.cotizacion_envios_wa e
                                     where e.cotizacion_id = c.id and e.respuesta = 'acepto'
                                     order by e.respondido_en desc limit 1)
    from public.cotizaciones c
    join public.clientes_contactos k on k.cliente_id = c.cliente_id and k.telefono is not null
    left join lateral (select x.id, x.ultimo_entrante_en from public.wa_conversaciones x
                        where x.telefono = k.telefono or public.wa_mismo_numero(k.telefono, x.telefono)
                        order by (x.telefono = k.telefono) desc, x.ultimo_entrante_en desc nulls last limit 1) w on true
   where c.id = p_cotizacion and public.puede_ver_precio(c.cliente_id)
   order by k.principal desc, k.nombre
$$;

-- ── El WhatsApp suelto del cliente muestra el contacto principal ────────────────────────────
create or replace function public.cliente_desde_principal()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid := coalesce(new.cliente_id, old.cliente_id);
  k public.clientes_contactos;
begin
  select * into k from public.clientes_contactos where cliente_id = v_cliente and principal;
  if k.id is not null then
    update public.clientes
       set contacto = k.nombre,
           whatsapp = case when k.telefono is not null and length(k.telefono) >= 10 then '+' || k.telefono else whatsapp end
     where id = v_cliente
       and (contacto is distinct from k.nombre
            or (k.telefono is not null and length(k.telefono) >= 10 and whatsapp is distinct from '+' || k.telefono));
  end if;
  return null;
end $$;
create trigger clientes_contactos_principal after insert or update of nombre, telefono, principal or delete on public.clientes_contactos
  for each row execute function public.cliente_desde_principal();

-- Cliente nuevo con WhatsApp o contacto escrito: pasa a ser su contacto principal.
create or replace function public.cliente_contacto_inicial()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_tel text := nullif(public.solo_digitos(new.whatsapp), '');
begin
  if (v_tel is not null or nullif(btrim(new.contacto), '') is not null)
     and not exists (select 1 from public.clientes_contactos where cliente_id = new.id) then
    insert into public.clientes_contactos (cliente_id, nombre, telefono, correo, principal, origen, creado_por)
    values (new.id, left(coalesce(nullif(btrim(new.contacto), ''), 'Contacto principal'), 80),
            case when length(v_tel) between 10 and 20 then v_tel end,
            case when new.correo like '%_@_%' and length(new.correo) <= 120 then btrim(new.correo) end,
            true, 'catalogo', auth.uid());
  end if;
  return null;
end $$;
create trigger clientes_contacto_inicial after insert on public.clientes
  for each row execute function public.cliente_contacto_inicial();

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.contacto_telefono(text), public.wa_clientes_del_numero(text),
  public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean),
  public.wa_contacto_conversacion(uuid), public.wa_contacto_agregar(uuid, text),
  public.cotizacion_contacto_por_nombre(uuid, text), public.cotizacion_desde_chat(uuid, uuid),
  public.cotizacion_contactos_whatsapp(uuid), public.cotizacion_contacto_inferir(),
  public.cliente_desde_principal(), public.cliente_contacto_inicial() from public, anon;
revoke all on function public.wa_clientes_del_numero(text), public.cotizacion_contacto_inferir(),
  public.cliente_desde_principal(), public.cliente_contacto_inicial() from authenticated;
grant execute on function public.contacto_telefono(text),
  public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean),
  public.wa_contacto_conversacion(uuid), public.wa_contacto_agregar(uuid, text),
  public.cotizacion_contacto_por_nombre(uuid, text), public.cotizacion_desde_chat(uuid, uuid),
  public.cotizacion_contactos_whatsapp(uuid) to authenticated;
