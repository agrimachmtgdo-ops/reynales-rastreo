-- W2a · WhatsApp comercial: reglas de atención en la base de datos (sin pantallas).
--
-- Plan de entregas W2 aprobado por Ronald el 2026-12-04 (https://claude.ai/artifact/UHGbDg9R4Lgou3UThHF7RL),
-- con las decisiones de la revisión (https://claude.ai/artifact/HjviYDNmHQV3SdPQyGg8cJ):
--   1. Turnos: Isabel y Rosalia se alternan por día (responsable y respaldo). Cambio de un día
--      (wa_turno_cambios) y botón «Ausente» (wa_ausencias): lo nuevo y las alertas pasan al respaldo.
--   2. Asignación automática: el número de un cliente va a su comercial (ya lo hacía W1); un número
--      nuevo, o una conversación archivada que vuelve a escribir, va a quien está de turno.
--   3. Tipo de contacto: cliente, prospecto, proveedor, interno, otro. Sin clasificar cuenta como
--      comercial. Proveedor, interno y otro no cuentan para la meta ni generan alertas.
--   4. Notas internas (wa_notas): nunca se envían al cliente. Historial de asignaciones.
--   5. Alertas (cada minuto, solo en horario laboral): a los 15 min a quien atiende; a los 45 min
--      escala a Rosalia, o a Ronald si la conversación es de ella, si ella está de turno o ausente.
--   6. Respuesta útil: la primera respuesta que no sea el mensaje fuera de horario ni una frase de
--      espera corta («un momento», «ya le aviso»…). Lista editable en configuracion.
-- Las respuestas del celular siguen contando igual. No borra ni cambia mensajes.
-- Reversión: supabase/revertir/20270421000100_whatsapp_w2a.sql

-- ── Configuración ───────────────────────────────────────────────────────────────────────────
update public.configuracion set valor = '45'::jsonb, actualizado_en = now() where clave = 'whatsapp_escalar_min';
insert into public.configuracion (clave, valor) values
  ('whatsapp_escalar_a', coalesce((select to_jsonb(id::text) from public.usuarios where nombre = 'Rosalia Martinez' limit 1), 'null'::jsonb)),
  ('whatsapp_escalar_respaldo', coalesce((select to_jsonb(id::text) from public.usuarios
                                            where nombre = 'Ronald' and 'administrador' = any(perfiles) limit 1), 'null'::jsonb)),
  ('whatsapp_frases_espera', '["un momento", "un momentito", "un ratito", "ya le aviso", "ya le respondo", "ya le confirmo",
     "ya le consulto", "le consulto", "dejeme consultar", "enseguida", "en breve", "por favor", "ok", "okey", "listo",
     "gracias", "muchas gracias", "hola", "buen dia", "buenos dias", "buenas tardes", "buenas noches", "buenas"]'::jsonb),
  ('whatsapp_fuera_horario', to_jsonb('Gracias por escribir a Industrias Reynales. Atendemos de lunes a viernes de 8:00 a 18:00 y sábados de 8:00 a 12:00 (hora de Bolivia; 7:00 a 17:00 y 7:00 a 11:00 hora de Perú). Le responderemos a primera hora.'::text))
on conflict (clave) do nothing;

-- ── Tablas ──────────────────────────────────────────────────────────────────────────────────
create table public.wa_turnos (
  dia         smallint primary key check (dia between 1 and 7),  -- ISO: 1 = lunes … 7 = domingo
  responsable uuid references public.usuarios(id) on delete set null,
  respaldo    uuid references public.usuarios(id) on delete set null,
  actualizado_en timestamptz not null default now(),
  check (respaldo is null or respaldo is distinct from responsable)
);
comment on table public.wa_turnos is 'Responsable de turno y respaldo de WhatsApp comercial por día de la semana (W2a).';

create table public.wa_turno_cambios (
  fecha       date primary key,
  responsable uuid not null references public.usuarios(id) on delete cascade,
  respaldo    uuid references public.usuarios(id) on delete set null,
  motivo      text check (motivo is null or length(motivo) <= 200),
  creado_por  uuid references public.usuarios(id) on delete set null,
  creado_en   timestamptz not null default now(),
  check (respaldo is null or respaldo <> responsable)
);
comment on table public.wa_turno_cambios is 'Cambio de turno por un día: reemplaza a wa_turnos solo en esa fecha (W2a).';

create table public.wa_ausencias (
  id         uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references public.usuarios(id) on delete cascade,
  desde      timestamptz not null default now(),
  hasta      timestamptz,
  creado_por uuid references public.usuarios(id) on delete set null,
  check (hasta is null or hasta >= desde)
);
create unique index wa_ausencias_abierta on public.wa_ausencias (usuario_id) where hasta is null;
comment on table public.wa_ausencias is 'Botón «Ausente»: mientras está abierta, lo nuevo y las alertas van al respaldo (W2a).';

create table public.wa_notas (
  id              uuid primary key default gen_random_uuid(),
  conversacion_id uuid not null references public.wa_conversaciones(id) on delete cascade,
  autor           uuid references public.usuarios(id) on delete set null,
  texto           text not null check (length(btrim(texto)) between 1 and 2000),
  creado_en       timestamptz not null default now()
);
create index wa_notas_conversacion on public.wa_notas (conversacion_id, creado_en);
comment on table public.wa_notas is 'Notas internas del equipo. Nunca se envían al cliente (W2a).';

create table public.wa_asignaciones (
  id              bigint generated always as identity primary key,
  conversacion_id uuid not null references public.wa_conversaciones(id) on delete cascade,
  de              uuid references public.usuarios(id) on delete set null,
  a               uuid references public.usuarios(id) on delete set null,
  motivo          text not null check (motivo in ('automatica', 'cliente', 'tomar', 'pasar')),
  por             uuid references public.usuarios(id) on delete set null,
  momento         timestamptz not null default now()
);
create index wa_asignaciones_conversacion on public.wa_asignaciones (conversacion_id, momento);
comment on table public.wa_asignaciones is 'Quién tuvo cada conversación y desde cuándo (W2a).';

create table public.wa_alertas (
  id              bigint generated always as identity primary key,
  conversacion_id uuid not null references public.wa_conversaciones(id) on delete cascade,
  nivel           text not null check (nivel in ('aviso', 'escalada')),
  pendiente_desde timestamptz not null,
  destinatario    uuid not null references public.usuarios(id) on delete cascade,
  creado_en       timestamptz not null default now(),
  visto_en        timestamptz,
  resuelta_en     timestamptz,
  unique (conversacion_id, pendiente_desde, nivel)
);
create index wa_alertas_abiertas on public.wa_alertas (destinatario) where resuelta_en is null;
comment on table public.wa_alertas is 'Avisos por tiempo sin responder: aviso a quien atiende y escalada (W2a). Se resuelven solas al responder.';

alter table public.wa_conversaciones
  add column tipo_contacto text check (tipo_contacto in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro'));
comment on column public.wa_conversaciones.tipo_contacto is 'Sin clasificar (null), cliente y prospecto cuentan para la meta; proveedor, interno y otro no.';
update public.wa_conversaciones set tipo_contacto = 'cliente' where cliente_id is not null and tipo_contacto is null;

alter table public.wa_tiempos
  add column util_en timestamptz,
  add column minutos_util_laborales numeric(10,1);
comment on column public.wa_tiempos.util_en is 'Primera respuesta útil (no fuera de horario ni frase de espera) desde que el cliente escribió.';

-- ── Reglas ──────────────────────────────────────────────────────────────────────────────────
create or replace function public.wa_cuenta_meta(p_tipo text)
returns boolean language sql immutable as $$
  select p_tipo is null or p_tipo in ('cliente', 'prospecto')
$$;

create or replace function public.wa_ausente(p_usuario uuid, p_momento timestamptz default now())
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.wa_ausencias
                  where usuario_id = p_usuario and desde <= p_momento and (hasta is null or hasta > p_momento))
$$;

-- Responsable y respaldo de un día (el cambio del día manda sobre el turno semanal).
create or replace function public.wa_turno_de(p_fecha date)
returns table (responsable uuid, respaldo uuid) language sql stable security definer
set search_path = public as $$
  select c.responsable, c.respaldo from public.wa_turno_cambios c where c.fecha = p_fecha
  union all
  select t.responsable, t.respaldo from public.wa_turnos t
   where t.dia = extract(isodow from p_fecha)::int
     and not exists (select 1 from public.wa_turno_cambios c where c.fecha = p_fecha)
  limit 1
$$;

-- Quién recibe lo nuevo ahora: el responsable del día, o su respaldo si está ausente.
create or replace function public.wa_responsable_actual(p_momento timestamptz default now())
returns uuid language plpgsql stable security definer
set search_path = public as $$
declare
  v_resp uuid;
  v_resp2 uuid;
begin
  select responsable, respaldo into v_resp, v_resp2 from public.wa_turno_de((p_momento at time zone 'America/La_Paz')::date);
  if v_resp is not null and public.wa_ausente(v_resp, p_momento)
     and v_resp2 is not null and not public.wa_ausente(v_resp2, p_momento) then
    return v_resp2;
  end if;
  return v_resp;
end $$;

-- Si la persona está ausente, quién la reemplaza (su pareja de turno de ese día, o el responsable).
create or replace function public.wa_suplente(p_usuario uuid, p_momento timestamptz default now())
returns uuid language plpgsql stable security definer
set search_path = public as $$
declare
  v_resp uuid;
  v_resp2 uuid;
  v_otro uuid;
begin
  if p_usuario is null or not public.wa_ausente(p_usuario, p_momento) then return p_usuario; end if;
  select responsable, respaldo into v_resp, v_resp2 from public.wa_turno_de((p_momento at time zone 'America/La_Paz')::date);
  v_otro := case when p_usuario = v_resp then v_resp2 when p_usuario = v_resp2 then v_resp
                 else public.wa_responsable_actual(p_momento) end;
  if v_otro is null or v_otro = p_usuario or public.wa_ausente(v_otro, p_momento) then return p_usuario; end if;
  return v_otro;
end $$;

-- Respuesta útil: con adjunto, o con texto que no sea el mensaje fuera de horario ni solo frases de espera.
create or replace function public.wa_normalizar(p text)
returns text language sql immutable as $$
  select btrim(regexp_replace(
           translate(lower(coalesce(p, '')), 'áéíóúüñ', 'aeiouun'),
           '[^a-z0-9]+', ' ', 'g'))
$$;

create or replace function public.wa_es_util(p_tipo text, p_texto text)
returns boolean language plpgsql stable
set search_path = public as $$
declare
  v text := ' ' || public.wa_normalizar(p_texto) || ' ';
  v_frase text;
begin
  if p_tipo in ('image', 'document', 'video', 'audio', 'location', 'contacts', 'template', 'interactive') then return true; end if;
  if p_tipo in ('reaction', 'edit', 'revoke', 'sticker') then return false; end if;
  if btrim(v) = '' then return false; end if;
  if btrim(v) = public.wa_normalizar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario')) then
    return false;
  end if;
  for v_frase in
    select public.wa_normalizar(f) from jsonb_array_elements_text(
      coalesce((select valor from public.configuracion where clave = 'whatsapp_frases_espera'), '[]'::jsonb)) f
     order by length(f) desc
  loop
    continue when v_frase = '';
    v := replace(v, ' ' || v_frase || ' ', ' ');
  end loop;
  return length(btrim(v)) >= 12;
end $$;

-- ── Asignación automática y su historial ────────────────────────────────────────────────────
create or replace function public.wa_conversacion_antes()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.tipo_contacto is null and new.cliente_id is not null then new.tipo_contacto := 'cliente'; end if;
  if new.asignado_a is null and not new.archivada
     and (tg_op = 'INSERT' or old.archivada or (old.pendiente_desde is null and new.pendiente_desde is not null)) then
    new.asignado_a := public.wa_responsable_actual(now());
  end if;
  return new;
end $$;
create trigger wa_conversacion_antes before insert or update on public.wa_conversaciones
  for each row execute function public.wa_conversacion_antes();

create or replace function public.wa_conversacion_despues()
returns trigger language plpgsql security definer
set search_path = public as $$
declare
  v_motivo text := nullif(current_setting('wa.motivo', true), '');
begin
  if new.asignado_a is distinct from (case when tg_op = 'INSERT' then null else old.asignado_a end) then
    insert into public.wa_asignaciones (conversacion_id, de, a, motivo, por)
    values (new.id, case when tg_op = 'UPDATE' then old.asignado_a end, new.asignado_a,
            coalesce(v_motivo, case when new.cliente_id is not null then 'cliente' else 'automatica' end), auth.uid());
  end if;
  return null;
end $$;
create trigger wa_conversacion_despues after insert or update of asignado_a on public.wa_conversaciones
  for each row execute function public.wa_conversacion_despues();

-- ── Respuesta útil en los tiempos ───────────────────────────────────────────────────────────
-- Al medir una espera, se busca la primera respuesta útil desde que el cliente escribió.
create or replace function public.wa_tiempo_antes()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.util_en is null then
    select min(m.momento) into new.util_en from public.wa_mensajes m
     where m.conversacion_id = new.conversacion_id and m.direccion = 'saliente'
       and m.origen in ('celular', 'panel') and m.momento >= new.entrante_en
       and public.wa_es_util(m.tipo, m.texto);
  end if;
  if new.util_en is not null then
    new.minutos_util_laborales := public.minutos_laborales(new.entrante_en, new.util_en);
  end if;
  return new;
end $$;
create trigger wa_tiempo_antes before insert on public.wa_tiempos
  for each row execute function public.wa_tiempo_antes();

-- Una respuesta útil posterior completa las esperas que solo tenían respuestas de espera.
create or replace function public.wa_mensaje_util()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.direccion = 'saliente' and new.origen in ('celular', 'panel') and public.wa_es_util(new.tipo, new.texto) then
    update public.wa_tiempos
       set util_en = new.momento,
           minutos_util_laborales = public.minutos_laborales(entrante_en, new.momento)
     where conversacion_id = new.conversacion_id and util_en is null and entrante_en <= new.momento;
  end if;
  return null;
end $$;
create trigger wa_mensaje_util after insert on public.wa_mensajes
  for each row execute function public.wa_mensaje_util();

-- Tiempos ya medidos.
update public.wa_tiempos t
   set util_en = (select min(m.momento) from public.wa_mensajes m
                   where m.conversacion_id = t.conversacion_id and m.direccion = 'saliente'
                     and m.origen in ('celular', 'panel') and m.momento >= t.entrante_en
                     and public.wa_es_util(m.tipo, m.texto))
 where t.util_en is null;
update public.wa_tiempos set minutos_util_laborales = public.minutos_laborales(entrante_en, util_en)
 where util_en is not null and minutos_util_laborales is null;

-- ── Alertas (pg_cron, cada minuto) ──────────────────────────────────────────────────────────
create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
  v_escalar numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_escalar_min'), 45);
  v_esc uuid := (select nullif(valor #>> '{}', '')::uuid from public.configuracion where clave = 'whatsapp_escalar_a');
  v_esc2 uuid := (select nullif(valor #>> '{}', '')::uuid from public.configuracion where clave = 'whatsapp_escalar_respaldo');
  v_turno uuid := public.wa_responsable_actual(p_ahora);
  v_c record;
  v_min numeric;
  v_dest uuid;
  v_n integer := 0;
  v_filas integer;
begin
  -- Lo ya respondido (o reclasificado) se resuelve solo.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto));

  for v_c in
    select id, asignado_a, pendiente_desde from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
  loop
    v_min := public.minutos_laborales(v_c.pendiente_desde, p_ahora);
    continue when v_min < v_aviso;

    v_dest := public.wa_suplente(coalesce(v_c.asignado_a, v_turno), p_ahora);
    if v_dest is not null then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (v_c.id, 'aviso', v_c.pendiente_desde, v_dest) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;

    continue when v_min < v_escalar;
    v_dest := case when v_esc is null or v_c.asignado_a = v_esc or v_turno = v_esc or public.wa_ausente(v_esc, p_ahora)
                   then coalesce(v_esc2, v_esc) else v_esc end;
    if v_dest is not null then
      insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
      values (v_c.id, 'escalada', v_c.pendiente_desde, v_dest) on conflict do nothing;
      get diagnostics v_filas = row_count;
      v_n := v_n + v_filas;
    end if;
  end loop;
  return v_n;
end $$;

-- ── Acciones del panel (las usa la bandeja en W2b) ──────────────────────────────────────────
create or replace function public.wa_puede_atender()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia') or public.es_comercial()
$$;

create or replace function public.wa_puede_configurar()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
$$;

create or replace function public.wa_exigir(p_conversacion uuid)
returns void language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.wa_puede_atender() or not public.wa_puede_ver(p_conversacion) then
    raise exception 'No tiene acceso a esta conversación.' using errcode = '42501';
  end if;
end $$;

create or replace function public.wa_tomar(p_conversacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  perform set_config('wa.motivo', 'tomar', true);
  update public.wa_conversaciones set asignado_a = auth.uid(), actualizado_en = now()
   where id = p_conversacion and asignado_a is distinct from auth.uid();
  perform set_config('wa.motivo', '', true);
end $$;

create or replace function public.wa_pasar(p_conversacion uuid, p_usuario uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if not exists (select 1 from public.usuarios where id = p_usuario and activo
                   and perfiles && array['comercial', 'gerencia', 'administrador']) then
    raise exception 'Solo se puede pasar a alguien de comercial, gerencia o administración.';
  end if;
  perform set_config('wa.motivo', 'pasar', true);
  update public.wa_conversaciones set asignado_a = p_usuario, actualizado_en = now()
   where id = p_conversacion and asignado_a is distinct from p_usuario;
  perform set_config('wa.motivo', '', true);
end $$;

create or replace function public.wa_poner_tipo(p_conversacion uuid, p_tipo text)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  if p_tipo is not null and p_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then
    raise exception 'Tipo de contacto no válido.';
  end if;
  update public.wa_conversaciones set tipo_contacto = p_tipo, actualizado_en = now() where id = p_conversacion;
end $$;

create or replace function public.wa_unir_cliente(p_conversacion uuid, p_cliente uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_comercial uuid;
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
   where id = p_conversacion;
  perform set_config('wa.motivo', '', true);
end $$;

create or replace function public.wa_agregar_nota(p_conversacion uuid, p_texto text)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_id uuid;
begin
  perform public.wa_exigir(p_conversacion);
  insert into public.wa_notas (conversacion_id, autor, texto) values (p_conversacion, auth.uid(), btrim(p_texto))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.wa_marcar_leida(p_conversacion uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  perform public.wa_exigir(p_conversacion);
  update public.wa_conversaciones set no_leidos = 0 where id = p_conversacion and no_leidos <> 0;
end $$;

create or replace function public.wa_marcar_ausente(p_ausente boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.wa_puede_atender() then raise exception 'Sin permiso.' using errcode = '42501'; end if;
  if p_ausente then
    insert into public.wa_ausencias (usuario_id, creado_por) values (auth.uid(), auth.uid())
    on conflict (usuario_id) where hasta is null do nothing;
  else
    update public.wa_ausencias set hasta = now() where usuario_id = auth.uid() and hasta is null;
  end if;
end $$;

create or replace function public.wa_alerta_vista(p_alerta bigint)
returns void language plpgsql security definer
set search_path = public as $$
begin
  update public.wa_alertas set visto_en = coalesce(visto_en, now())
   where id = p_alerta and destinatario = auth.uid();
end $$;

-- Configuración de turnos (administración y gerencia; la pantalla llega en W2d).
create or replace function public.wa_guardar_turno(p_dia integer, p_responsable uuid, p_respaldo uuid)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  insert into public.wa_turnos (dia, responsable, respaldo) values (p_dia, p_responsable, p_respaldo)
  on conflict (dia) do update set responsable = excluded.responsable, respaldo = excluded.respaldo, actualizado_en = now();
end $$;

create or replace function public.wa_guardar_cambio_turno(p_fecha date, p_responsable uuid, p_respaldo uuid, p_motivo text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.wa_puede_configurar() then raise exception 'Solo administración y gerencia.' using errcode = '42501'; end if;
  if p_responsable is null then
    delete from public.wa_turno_cambios where fecha = p_fecha;
    return;
  end if;
  insert into public.wa_turno_cambios (fecha, responsable, respaldo, motivo, creado_por)
  values (p_fecha, p_responsable, p_respaldo, nullif(btrim(p_motivo), ''), auth.uid())
  on conflict (fecha) do update set responsable = excluded.responsable, respaldo = excluded.respaldo,
                                    motivo = excluded.motivo, creado_por = excluded.creado_por, creado_en = now();
end $$;

-- ── Turnos iniciales (diseño aprobado): Isabel lun/mié/vie, Rosalia mar/jue/sáb ─────────────
insert into public.wa_turnos (dia, responsable, respaldo)
select d, case when d in (1, 3, 5) then i.id else r.id end, case when d in (1, 3, 5) then r.id else i.id end
  from generate_series(1, 6) d,
       (select id from public.usuarios where nombre = 'Isabel Paredes' limit 1) i,
       (select id from public.usuarios where nombre = 'Rosalia Martinez' limit 1) r
on conflict (dia) do nothing;

-- ── Resumen de tiempos: solo contactos comerciales, con respuesta útil ──────────────────────
drop function if exists public.wa_resumen_tiempos(date, date);
create function public.wa_resumen_tiempos(p_desde date, p_hasta date)
returns table (respuestas integer, mediana_laboral_min numeric, p90_laboral_min numeric,
               dentro_meta_pct numeric, sin_respuesta integer, espera_mas_antigua timestamptz,
               util_pct numeric, mediana_util_laboral_min numeric)
language sql stable security invoker
set search_path = public as $$
  with meta as (
    select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15) as min
  ), t as (
    select t.minutos_laborales, t.util_en, t.minutos_util_laborales
      from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id
     where (t.respondido_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
       and public.wa_cuenta_meta(w.tipo_contacto)
  ), p as (
    select pendiente_desde from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
  )
  select (select count(*)::int from t),
         (select round(percentile_cont(0.5) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(percentile_cont(0.9) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(100.0 * count(*) filter (where minutos_laborales <= (select min from meta)) / nullif(count(*), 0), 1) from t),
         (select count(*)::int from p),
         (select min(pendiente_desde) from p),
         (select round(100.0 * count(util_en) / nullif(count(*), 0), 1) from t),
         (select round(percentile_cont(0.5) within group (order by minutos_util_laborales)::numeric, 1) from t where util_en is not null)
$$;

-- ── Seguridad ───────────────────────────────────────────────────────────────────────────────
alter table public.wa_turnos enable row level security;
alter table public.wa_turno_cambios enable row level security;
alter table public.wa_ausencias enable row level security;
alter table public.wa_notas enable row level security;
alter table public.wa_asignaciones enable row level security;
alter table public.wa_alertas enable row level security;

create policy wa_turnos_leer on public.wa_turnos for select to authenticated using (public.wa_puede_atender());
create policy wa_turno_cambios_leer on public.wa_turno_cambios for select to authenticated using (public.wa_puede_atender());
create policy wa_ausencias_leer on public.wa_ausencias for select to authenticated using (public.wa_puede_atender());
create policy wa_notas_leer on public.wa_notas for select to authenticated using (public.wa_puede_ver(conversacion_id));
create policy wa_asignaciones_leer on public.wa_asignaciones for select to authenticated using (public.wa_puede_ver(conversacion_id));
create policy wa_alertas_leer on public.wa_alertas for select to authenticated
  using (destinatario = auth.uid() or public.wa_puede_configurar());

revoke all on public.wa_turnos, public.wa_turno_cambios, public.wa_ausencias, public.wa_notas,
              public.wa_asignaciones, public.wa_alertas from anon;
revoke insert, update, delete, truncate on public.wa_turnos, public.wa_turno_cambios, public.wa_ausencias,
              public.wa_notas, public.wa_asignaciones, public.wa_alertas from authenticated;
grant select on public.wa_turnos, public.wa_turno_cambios, public.wa_ausencias, public.wa_notas,
              public.wa_asignaciones, public.wa_alertas to authenticated;

revoke all on function public.wa_revisar_alertas(timestamptz) from public, anon, authenticated;
revoke all on function public.wa_conversacion_antes() from public, anon, authenticated;
revoke all on function public.wa_conversacion_despues() from public, anon, authenticated;
revoke all on function public.wa_tiempo_antes() from public, anon, authenticated;
revoke all on function public.wa_mensaje_util() from public, anon, authenticated;
revoke all on function public.wa_exigir(uuid) from public, anon;
revoke all on function public.wa_ausente(uuid, timestamptz) from public, anon;
revoke all on function public.wa_turno_de(date) from public, anon;
revoke all on function public.wa_responsable_actual(timestamptz) from public, anon;
revoke all on function public.wa_suplente(uuid, timestamptz) from public, anon;
revoke all on function public.wa_puede_atender() from public, anon;
revoke all on function public.wa_puede_configurar() from public, anon;
revoke all on function public.wa_tomar(uuid) from public, anon;
revoke all on function public.wa_pasar(uuid, uuid) from public, anon;
revoke all on function public.wa_poner_tipo(uuid, text) from public, anon;
revoke all on function public.wa_unir_cliente(uuid, uuid) from public, anon;
revoke all on function public.wa_agregar_nota(uuid, text) from public, anon;
revoke all on function public.wa_marcar_leida(uuid) from public, anon;
revoke all on function public.wa_marcar_ausente(boolean) from public, anon;
revoke all on function public.wa_alerta_vista(bigint) from public, anon;
revoke all on function public.wa_guardar_turno(integer, uuid, uuid) from public, anon;
revoke all on function public.wa_guardar_cambio_turno(date, uuid, uuid, text) from public, anon;
revoke all on function public.wa_resumen_tiempos(date, date) from public, anon;
grant execute on function public.wa_exigir(uuid), public.wa_ausente(uuid, timestamptz), public.wa_turno_de(date),
  public.wa_responsable_actual(timestamptz), public.wa_suplente(uuid, timestamptz), public.wa_puede_atender(),
  public.wa_puede_configurar(), public.wa_tomar(uuid), public.wa_pasar(uuid, uuid), public.wa_poner_tipo(uuid, text),
  public.wa_unir_cliente(uuid, uuid), public.wa_agregar_nota(uuid, text), public.wa_marcar_leida(uuid),
  public.wa_marcar_ausente(boolean), public.wa_alerta_vista(bigint), public.wa_guardar_turno(integer, uuid, uuid),
  public.wa_guardar_cambio_turno(date, uuid, uuid, text), public.wa_resumen_tiempos(date, date)
  to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_revisar_alertas(timestamptz) to service_role;
  end if;
end
$roles$;

-- ── Tarea cada minuto (solo donde existe pg_cron: Supabase) ─────────────────────────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-alertas-1-min';
    perform cron.schedule('wa-alertas-1-min', '* * * * *', $$select public.wa_revisar_alertas()$$);
  end if;
end
$cron$;
