-- W3b · Contactos del cliente y «Clasificar conversaciones» (plan W3 aprobado por Ronald el 2026-12-04;
-- diseño «W3 - clasificar conversaciones»).
--
-- * clientes_contactos: varias personas por cliente (nombre, cargo, teléfono, correo, una principal).
--   Se cargan solos el contacto y WhatsApp que ya tiene cada cliente en Catálogos, y los contactos del
--   prospecto cuando «Cotizar» lo une a un cliente.
-- * Unión automática: si escribe un número que es contacto de un cliente, la conversación se une sola a ese
--   cliente y va a su comercial (wa_conversaciones.unida_por_contacto_en guarda cuándo). Al agregar un
--   contacto, también se unen las conversaciones que ya existían con ese número.
-- * Clasificar: wa_clasificar (cliente, proveedor, interno, otro; «cliente» guarda el número como contacto),
--   wa_archivar (una) y wa_archivar_inactivas (las que no tienen mensajes hace más de 6 meses; solo
--   administración y gerencia, con confirmación en pantalla). Archivar no borra nada.
--
-- No borra datos. Reversión: supabase/revertir/20270503000100_whatsapp_w3b.sql
set search_path = public, extensions;

-- ── Contactos del cliente ───────────────────────────────────────────────────────────────────
create table public.clientes_contactos (
  id          uuid primary key default gen_random_uuid(),
  cliente_id  uuid not null references public.clientes (id) on delete cascade,
  nombre      text not null check (length(btrim(nombre)) between 1 and 80),
  cargo       text check (cargo is null or length(cargo) <= 60),
  telefono    text check (telefono is null or telefono ~ '^[0-9]{6,20}$'),
  correo      text check (correo is null or (length(correo) <= 120 and correo like '%_@_%')),
  principal   boolean not null default false,
  origen      text not null default 'manual' check (origen in ('manual', 'catalogo', 'prospecto', 'whatsapp')),
  creado_por  uuid references public.usuarios (id) on delete set null,
  creado_en   timestamptz not null default now()
);
create index clientes_contactos_cliente_idx on public.clientes_contactos (cliente_id);
create unique index clientes_contactos_principal on public.clientes_contactos (cliente_id) where principal;
-- Un número es contacto de un solo cliente (así la unión automática no duda).
create unique index clientes_contactos_telefono on public.clientes_contactos (telefono) where telefono is not null;
comment on table public.clientes_contactos is 'Contactos del cliente (W3b). Se escriben con cliente_contacto_guardar / cliente_contacto_quitar.';

alter table public.wa_conversaciones add column unida_por_contacto_en timestamptz;
comment on column public.wa_conversaciones.unida_por_contacto_en is 'W3b: cuándo se unió sola al cliente porque el número es contacto suyo.';

alter table public.clientes_contactos enable row level security;
create policy clientes_contactos_leer on public.clientes_contactos for select to authenticated
  using ((select public.es_personal()) and (not (select public.solo_clientes_propios()) or public.cliente_propio(cliente_id)));
revoke all on public.clientes_contactos from anon;
revoke insert, update, delete, truncate on public.clientes_contactos from authenticated;
grant select on public.clientes_contactos to authenticated;

-- Quién cambia los contactos de un cliente: administración, gerencia, logística (editan clientes) y el comercial
-- del cliente (o de un cliente sin comercial).
create or replace function public.cliente_contacto_puede(p_cliente uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia') or public.puede_editar()
      or (public.es_comercial() and public.cliente_propio(p_cliente))
$$;

-- El número del contacto coincide con el de la conversación (completo, o guardado sin código de país).
create or replace function public.wa_mismo_numero(p_contacto text, p_conversacion text)
returns boolean language sql immutable as $$
  select p_contacto is not null and p_conversacion is not null and length(p_contacto) >= 8
     and (p_contacto = p_conversacion or p_conversacion like '%' || p_contacto)
$$;

-- Une al cliente las conversaciones sin cliente que tienen el número de este contacto. Devuelve cuántas.
create or replace function public.wa_unir_por_contacto(p_contacto uuid)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  k public.clientes_contactos;
  v_comercial uuid;
  v_n integer;
begin
  select * into k from public.clientes_contactos where id = p_contacto;
  if k.id is null or k.telefono is null then return 0; end if;
  select comercial_id into v_comercial from public.clientes where id = k.cliente_id;
  perform set_config('wa.motivo', 'cliente', true);
  update public.wa_conversaciones w
     set cliente_id = k.cliente_id,
         tipo_contacto = case when w.tipo_contacto is null or w.tipo_contacto = 'prospecto' then 'cliente' else w.tipo_contacto end,
         asignado_a = coalesce(v_comercial, w.asignado_a),
         unida_por_contacto_en = now(), actualizado_en = now()
   where w.cliente_id is null and public.wa_mismo_numero(k.telefono, w.telefono);
  get diagnostics v_n = row_count;
  perform set_config('wa.motivo', '', true);
  return v_n;
end $$;

-- Número nuevo (o que cambia): si es contacto de un cliente, se une a él y va a su comercial.
-- Corre antes que wa_conversacion_antes (orden alfabético), que pone el tipo «cliente» y el turno.
create or replace function public.wa_conversacion_a_contacto()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_cliente uuid;
  v_comercial uuid;
begin
  if new.cliente_id is null and new.telefono is not null then
    select k.cliente_id, c.comercial_id into v_cliente, v_comercial
      from public.clientes_contactos k join public.clientes c on c.id = k.cliente_id
     where public.wa_mismo_numero(k.telefono, new.telefono)
     order by (k.telefono = new.telefono) desc, k.principal desc, k.creado_en
     limit 1;
    if v_cliente is not null then
      new.cliente_id := v_cliente;
      new.asignado_a := coalesce(v_comercial, new.asignado_a);
      new.unida_por_contacto_en := now();
    end if;
  end if;
  return new;
end $$;
create trigger wa_conversacion_a_contacto before insert or update of telefono on public.wa_conversaciones
  for each row execute function public.wa_conversacion_a_contacto();

create or replace function public.cliente_contacto_guardar(
  p_cliente uuid, p_id uuid, p_nombre text, p_cargo text, p_telefono text, p_correo text, p_principal boolean)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid := p_id;
  v_tel text := nullif(regexp_replace(coalesce(p_telefono, ''), '\D', '', 'g'), '');
  v_otro text;
begin
  if not exists (select 1 from public.clientes where id = p_cliente) then raise exception 'Cliente no encontrado.'; end if;
  if not public.cliente_contacto_puede(p_cliente) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  if nullif(btrim(p_nombre), '') is null then raise exception 'Anote el nombre del contacto.'; end if;
  if v_tel is null and nullif(btrim(p_correo), '') is null then raise exception 'Anote un teléfono o un correo.'; end if;
  if v_tel is not null then
    select c.razon_social into v_otro from public.clientes_contactos k join public.clientes c on c.id = k.cliente_id
     where k.telefono = v_tel and k.id is distinct from p_id;
    if v_otro is not null then raise exception 'Ese número ya es contacto de %.', v_otro; end if;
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

create or replace function public.cliente_contacto_quitar(p_id uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  k public.clientes_contactos;
begin
  select * into k from public.clientes_contactos where id = p_id;
  if k.id is null then return; end if;
  if not public.cliente_contacto_puede(k.cliente_id) then
    raise exception 'Solo administración, gerencia, logística o el comercial del cliente cambian sus contactos.' using errcode = '42501';
  end if;
  delete from public.clientes_contactos where id = p_id;
  if k.principal then
    update public.clientes_contactos set principal = true
     where id = (select id from public.clientes_contactos where cliente_id = k.cliente_id order by creado_en limit 1);
  end if;
end $$;

-- «Cotizar» une el prospecto a un cliente: sus contactos pasan al cliente (sin repetir números).
create or replace function public.prospecto_contactos_al_cliente()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  c record;
  v_id uuid;
begin
  if new.cliente_id is null or new.cliente_id is not distinct from old.cliente_id then return null; end if;
  for c in select * from public.prospectos_contactos where prospecto_id = new.id order by principal desc, creado_en loop
    continue when c.telefono is not null and exists (select 1 from public.clientes_contactos where telefono = c.telefono);
    continue when c.telefono is null and exists (select 1 from public.clientes_contactos where cliente_id = new.cliente_id and lower(nombre) = lower(c.nombre));
    insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, correo, principal, origen, creado_por)
    values (new.cliente_id, c.nombre, c.cargo, c.telefono, c.correo,
            c.principal and not exists (select 1 from public.clientes_contactos where cliente_id = new.cliente_id and principal),
            'prospecto', auth.uid())
    returning id into v_id;
    perform public.wa_unir_por_contacto(v_id);
  end loop;
  return null;
end $$;
create trigger prospectos_contactos_al_cliente after update of cliente_id on public.prospectos
  for each row execute function public.prospecto_contactos_al_cliente();

-- ── Clasificar ──────────────────────────────────────────────────────────────────────────────
-- p_tipo: cliente (con p_cliente: une la conversación y guarda el número como contacto), proveedor, interno, otro.
-- «Prospecto» se hace con prospecto_guardar (crea la ficha).
create or replace function public.wa_clasificar(p_conversacion uuid, p_tipo text, p_cliente uuid default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  w public.wa_conversaciones;
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo not in ('cliente', 'proveedor', 'interno', 'otro') then raise exception 'Elija cliente, proveedor, interno u otro.'; end if;
  if p_tipo = 'cliente' then
    if p_cliente is null then raise exception 'Elija el cliente.'; end if;
    perform public.wa_unir_cliente(p_conversacion, p_cliente);
    select * into w from public.wa_conversaciones where id = p_conversacion;
    if w.telefono is not null and public.cliente_contacto_puede(p_cliente)
       and not exists (select 1 from public.clientes_contactos k where public.wa_mismo_numero(k.telefono, w.telefono) or k.telefono = w.telefono) then
      insert into public.clientes_contactos (cliente_id, nombre, telefono, principal, origen, creado_por)
      values (p_cliente, left(coalesce(nullif(btrim(w.nombre_perfil), ''), 'Contacto de WhatsApp'), 80), w.telefono,
              not exists (select 1 from public.clientes_contactos where cliente_id = p_cliente and principal), 'whatsapp', auth.uid());
    end if;
  else
    perform public.wa_poner_tipo(p_conversacion, p_tipo);
  end if;
end $$;

create or replace function public.wa_archivar(p_conversacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if exists (select 1 from public.wa_conversaciones where id = p_conversacion and pendiente_desde is not null) then
    raise exception 'Tiene un mensaje sin responder: respóndalo antes de archivar.';
  end if;
  update public.wa_conversaciones set archivada = true, no_leidos = 0, actualizado_en = now() where id = p_conversacion;
end $$;

-- Conversaciones sin mensajes hace más de 6 meses que siguen en la bandeja (sin mensaje pendiente).
create or replace function public.wa_inactivas()
returns setof uuid language sql stable security definer
set search_path = public as $$
  select w.id from public.wa_conversaciones w
   where public.wa_puede_configurar() and not w.archivada and w.pendiente_desde is null
     and coalesce((select max(m.momento) from public.wa_mensajes m where m.conversacion_id = w.id),
                  greatest(w.ultimo_entrante_en, w.ultimo_saliente_en), w.creado_en) < now() - interval '6 months'
$$;

create or replace function public.wa_archivar_inactivas()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_n integer;
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia archivan en bloque.' using errcode = '42501'; end if;
  update public.wa_conversaciones set archivada = true, no_leidos = 0, actualizado_en = now()
   where id in (select public.wa_inactivas());
  get diagnostics v_n = row_count;
  return v_n;
end $$;

-- ── Datos que ya existen ────────────────────────────────────────────────────────────────────
-- El contacto y WhatsApp de cada cliente pasan a ser su contacto principal.
insert into public.clientes_contactos (cliente_id, nombre, telefono, correo, principal, origen)
select c.id, left(coalesce(nullif(btrim(c.contacto), ''), 'Contacto principal'), 80),
       case when length(public.solo_digitos(c.whatsapp)) between 6 and 20 then public.solo_digitos(c.whatsapp) end,
       case when c.correo like '%_@_%' and length(c.correo) <= 120 then btrim(c.correo) end,
       true, 'catalogo'
  from public.clientes c
 where nullif(btrim(c.contacto), '') is not null or length(public.solo_digitos(c.whatsapp)) >= 6
    or c.correo like '%_@_%'
on conflict do nothing;
-- Los contactos de prospectos que ya se cotizaron.
insert into public.clientes_contactos (cliente_id, nombre, cargo, telefono, correo, principal, origen)
select p.cliente_id, k.nombre, k.cargo, k.telefono, k.correo, false, 'prospecto'
  from public.prospectos p join public.prospectos_contactos k on k.prospecto_id = p.id
 where p.cliente_id is not null
on conflict do nothing;
-- Y las conversaciones con esos números se unen a su cliente.
do $$ begin perform public.wa_unir_por_contacto(id) from public.clientes_contactos where telefono is not null; end $$;

-- ── Permisos de las funciones ───────────────────────────────────────────────────────────────
revoke all on function public.cliente_contacto_puede(uuid), public.wa_mismo_numero(text, text), public.wa_unir_por_contacto(uuid),
  public.wa_conversacion_a_contacto(), public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean),
  public.cliente_contacto_quitar(uuid), public.prospecto_contactos_al_cliente(), public.wa_clasificar(uuid, text, uuid),
  public.wa_archivar(uuid), public.wa_inactivas(), public.wa_archivar_inactivas() from public, anon;
grant execute on function public.cliente_contacto_puede(uuid), public.wa_mismo_numero(text, text),
  public.cliente_contacto_guardar(uuid, uuid, text, text, text, text, boolean), public.cliente_contacto_quitar(uuid),
  public.wa_clasificar(uuid, text, uuid), public.wa_archivar(uuid), public.wa_inactivas(), public.wa_archivar_inactivas()
  to authenticated;
