-- W1 · Atención comercial por WhatsApp: conexión del número y medición de tiempos.
--
-- Plan aprobado por Ronald el 2026-12-03 (https://claude.ai/artifact/JLCkikgHEzc9harCe3wzkY).
-- La función de Supabase «whatsapp-webhook» recibe lo que envía el proveedor (360dialog, en
-- modo coexistencia con el número actual) y llama a wa_registrar_evento con el JSON tal cual:
--   · messages         → mensajes del cliente (entrantes)
--   · message_echoes   → lo que se responde desde el celular comercial (coexistencia)
--   · statuses         → enviado / entregado / leído / fallido
--   · history          → historial importado al activar la coexistencia (no cuenta en tiempos)
-- Desde el primer mensaje se mide el tiempo de primera respuesta en minutos de reloj y en
-- minutos de horario laboral (configuracion.whatsapp_horario, sin feriados).
-- La bandeja del panel (W2) se construye sobre estas tablas.
-- Reversión: supabase/revertir/20270217000100_whatsapp_conexion.sql

-- ── Configuración ───────────────────────────────────────────────────────────────────────────
-- Horario laboral por día ISO (1 = lunes … 7 = domingo); día sin clave = no laboral.
insert into public.configuracion (clave, valor) values
  ('whatsapp_horario', '{"1": ["08:00", "18:00"], "2": ["08:00", "18:00"], "3": ["08:00", "18:00"], "4": ["08:00", "18:00"], "5": ["08:00", "18:00"], "6": ["08:00", "12:00"]}'::jsonb),
  ('whatsapp_alerta_min', '15'::jsonb),
  ('whatsapp_escalar_min', '30'::jsonb)
on conflict (clave) do nothing;

-- ── Tablas ──────────────────────────────────────────────────────────────────────────────────
create table public.wa_conversaciones (
  id                 uuid primary key default gen_random_uuid(),
  telefono           text not null unique check (telefono ~ '^[0-9]{8,15}$'),
  nombre_perfil      text check (nombre_perfil is null or length(nombre_perfil) <= 120),
  cliente_id         uuid references public.clientes(id) on delete set null,
  asignado_a         uuid references public.usuarios(id) on delete set null,
  pendiente_desde    timestamptz,
  ultimo_entrante_en timestamptz,
  ultimo_saliente_en timestamptz,
  no_leidos          integer not null default 0 check (no_leidos >= 0),
  creado_en          timestamptz not null default now(),
  actualizado_en     timestamptz not null default now()
);
comment on table public.wa_conversaciones is 'Una fila por número de WhatsApp que escribió al número comercial (W1). pendiente_desde = primer mensaje del cliente aún sin respuesta.';
create index wa_conversaciones_pendientes on public.wa_conversaciones (pendiente_desde) where pendiente_desde is not null;
create index wa_conversaciones_cliente on public.wa_conversaciones (cliente_id);

create table public.wa_mensajes (
  id              uuid primary key default gen_random_uuid(),
  conversacion_id uuid not null references public.wa_conversaciones(id) on delete cascade,
  wa_id           text not null unique,
  direccion       text not null check (direccion in ('entrante', 'saliente')),
  origen          text not null check (origen in ('cliente', 'celular', 'panel', 'historial')),
  tipo            text not null,
  texto           text,
  media_id        text,
  media_mime      text,
  nombre_archivo  text,
  responde_a      text,
  estado          text check (estado in ('enviado', 'entregado', 'leido', 'fallido')),
  error           text,
  enviado_por     uuid references public.usuarios(id) on delete set null,
  momento         timestamptz not null,
  creado_en       timestamptz not null default now()
);
comment on table public.wa_mensajes is 'Mensajes de WhatsApp comercial. wa_id = id de Meta (evita duplicados si el proveedor reintenta). Los adjuntos se descargan en W2 (media_id).';
create index wa_mensajes_conversacion on public.wa_mensajes (conversacion_id, momento);

create table public.wa_tiempos (
  id                bigint generated always as identity primary key,
  conversacion_id   uuid not null references public.wa_conversaciones(id) on delete cascade,
  entrante_en       timestamptz not null,
  respondido_en     timestamptz not null,
  minutos_reloj     numeric(10,1) not null,
  minutos_laborales numeric(10,1) not null,
  origen            text not null check (origen in ('celular', 'panel')),
  respondio         uuid references public.usuarios(id) on delete set null,
  unique (conversacion_id, entrante_en)
);
comment on table public.wa_tiempos is 'Una fila por cada vez que el cliente esperó respuesta: desde su primer mensaje sin contestar hasta la primera respuesta.';
create index wa_tiempos_respondido on public.wa_tiempos (respondido_en);

create table public.wa_eventos (
  id          bigint generated always as identity primary key,
  recibido_en timestamptz not null default now(),
  cuerpo      jsonb not null,
  error       text
);
comment on table public.wa_eventos is 'Copia de cada aviso del proveedor, para revisar fallas. Se borra a los 30 días.';

-- ── Utilidades ──────────────────────────────────────────────────────────────────────────────
create or replace function public.solo_digitos(p text)
returns text language sql immutable as $$
  select regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g')
$$;

-- Minutos dentro del horario laboral (hora de La Paz) entre dos momentos, sin feriados.
create or replace function public.minutos_laborales(p_desde timestamptz, p_hasta timestamptz)
returns numeric language plpgsql stable
set search_path = public as $$
declare
  v_horario jsonb := coalesce((select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_dia date;
  v_tramo jsonb;
  v_ini timestamptz;
  v_fin timestamptz;
  v_total numeric := 0;
begin
  if p_desde is null or p_hasta is null or p_hasta <= p_desde then return 0; end if;
  for v_dia in
    select generate_series((p_desde at time zone 'America/La_Paz')::date,
                           least((p_hasta at time zone 'America/La_Paz')::date, (p_desde at time zone 'America/La_Paz')::date + 120),
                           interval '1 day')::date
  loop
    continue when exists (select 1 from public.feriados f where f.fecha = v_dia);
    v_tramo := v_horario -> extract(isodow from v_dia)::int::text;
    continue when v_tramo is null or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) < 2;
    v_ini := (v_dia + (v_tramo ->> 0)::time) at time zone 'America/La_Paz';
    v_fin := (v_dia + (v_tramo ->> 1)::time) at time zone 'America/La_Paz';
    v_total := v_total + greatest(0, extract(epoch from (least(v_fin, p_hasta) - greatest(v_ini, p_desde)))) / 60;
  end loop;
  return round(v_total, 1);
end $$;

-- Guarda un mensaje (entrante, eco del celular o del historial) y mueve los tiempos.
create or replace function public.wa_guardar_mensaje(
  p_mensaje jsonb, p_direccion text, p_origen text, p_telefono text, p_nombre text default null)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_tel text := public.solo_digitos(p_telefono);
  v_tipo text := coalesce(nullif(p_mensaje ->> 'type', ''), 'desconocido');
  v_momento timestamptz := coalesce(to_timestamp(nullif(p_mensaje ->> 'timestamp', '')::bigint), now());
  v_media jsonb;
  v_texto text;
  v_cliente uuid;
  v_comercial uuid;
  v_conv uuid;
  v_msg uuid;
  v_pendiente timestamptz;
begin
  if v_tel !~ '^[0-9]{8,15}$' or coalesce(p_mensaje ->> 'id', '') = '' then return false; end if;

  v_media := case when v_tipo in ('image', 'document', 'audio', 'video', 'sticker') then p_mensaje -> v_tipo end;
  v_texto := case v_tipo
    when 'text' then p_mensaje -> 'text' ->> 'body'
    when 'button' then p_mensaje -> 'button' ->> 'text'
    when 'interactive' then coalesce(p_mensaje -> 'interactive' -> 'button_reply' ->> 'title',
                                     p_mensaje -> 'interactive' -> 'list_reply' ->> 'title')
    when 'reaction' then p_mensaje -> 'reaction' ->> 'emoji'
    when 'location' then nullif(concat_ws(', ', p_mensaje -> 'location' ->> 'name', p_mensaje -> 'location' ->> 'address',
                                          p_mensaje -> 'location' ->> 'latitude', p_mensaje -> 'location' ->> 'longitude'), '')
    else v_media ->> 'caption'
  end;

  -- Cliente con ese WhatsApp (número completo, o guardado sin código de país).
  select c.id, c.comercial_id into v_cliente, v_comercial
    from public.clientes c
   where length(public.solo_digitos(c.whatsapp)) >= 8
     and (public.solo_digitos(c.whatsapp) = v_tel or v_tel like '%' || public.solo_digitos(c.whatsapp))
   order by (public.solo_digitos(c.whatsapp) = v_tel) desc, c.razon_social
   limit 1;

  insert into public.wa_conversaciones as w (telefono, nombre_perfil, cliente_id, asignado_a)
  values (v_tel, left(nullif(btrim(p_nombre), ''), 120), v_cliente, v_comercial)
  on conflict (telefono) do update
     set nombre_perfil = coalesce(excluded.nombre_perfil, w.nombre_perfil)
  returning id into v_conv;

  insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, media_id, media_mime,
                                  nombre_archivo, responde_a, estado, momento)
  values (v_conv, p_mensaje ->> 'id', p_direccion, p_origen, v_tipo, v_texto, v_media ->> 'id', v_media ->> 'mime_type',
          v_media ->> 'filename', p_mensaje -> 'context' ->> 'id',
          case when p_direccion = 'saliente' then 'enviado' end, v_momento)
  on conflict (wa_id) do nothing
  returning id into v_msg;
  if v_msg is null then return false; end if;  -- repetido: el proveedor reintentó

  select pendiente_desde into v_pendiente from public.wa_conversaciones where id = v_conv for update;

  if p_origen = 'historial' then
    update public.wa_conversaciones
       set ultimo_entrante_en = case when p_direccion = 'entrante' then greatest(ultimo_entrante_en, v_momento) else ultimo_entrante_en end,
           ultimo_saliente_en = case when p_direccion = 'saliente' then greatest(ultimo_saliente_en, v_momento) else ultimo_saliente_en end
     where id = v_conv;
  elsif p_direccion = 'entrante' then
    update public.wa_conversaciones
       set ultimo_entrante_en = greatest(ultimo_entrante_en, v_momento),
           -- Una reacción (👍) no espera respuesta.
           pendiente_desde = case when v_tipo = 'reaction' then pendiente_desde else coalesce(pendiente_desde, v_momento) end,
           no_leidos = no_leidos + 1,
           actualizado_en = now()
     where id = v_conv;
  else
    if v_pendiente is not null and v_momento >= v_pendiente then
      insert into public.wa_tiempos (conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen)
      values (v_conv, v_pendiente, v_momento,
              round(extract(epoch from (v_momento - v_pendiente)) / 60, 1),
              public.minutos_laborales(v_pendiente, v_momento),
              case when p_origen = 'panel' then 'panel' else 'celular' end)
      on conflict (conversacion_id, entrante_en) do nothing;
    end if;
    update public.wa_conversaciones
       set ultimo_saliente_en = greatest(ultimo_saliente_en, v_momento),
           pendiente_desde = case when pendiente_desde is not null and v_momento >= pendiente_desde then null else pendiente_desde end,
           no_leidos = 0,
           actualizado_en = now()
     where id = v_conv;
  end if;
  return true;
end $$;

-- Recibe el aviso del proveedor tal cual (formato del webhook de WhatsApp Cloud API).
create or replace function public.wa_registrar_evento(p_cuerpo jsonb)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_entrada jsonb;
  v_cambio jsonb;
  v_valor jsonb;
  v_m jsonb;
  v_hist jsonb;
  v_hilo jsonb;
  v_negocio text;
  v_nombre text;
  v_estado text;
  v_n integer := 0;
begin
  insert into public.wa_eventos (cuerpo) values (p_cuerpo);

  for v_entrada in select * from jsonb_array_elements(coalesce(p_cuerpo -> 'entry', '[]'::jsonb)) loop
    for v_cambio in select * from jsonb_array_elements(coalesce(v_entrada -> 'changes', '[]'::jsonb)) loop
      v_valor := coalesce(v_cambio -> 'value', '{}'::jsonb);
      v_negocio := public.solo_digitos(v_valor -> 'metadata' ->> 'display_phone_number');

      -- Mensajes del cliente.
      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'messages', '[]'::jsonb)) loop
        select c -> 'profile' ->> 'name' into v_nombre
          from jsonb_array_elements(coalesce(v_valor -> 'contacts', '[]'::jsonb)) c
         where c ->> 'wa_id' = v_m ->> 'from'
         limit 1;
        if public.wa_guardar_mensaje(v_m, 'entrante', 'cliente', v_m ->> 'from', v_nombre) then v_n := v_n + 1; end if;
      end loop;

      -- Respuestas enviadas desde el celular comercial (coexistencia).
      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'message_echoes', '[]'::jsonb)) loop
        if public.wa_guardar_mensaje(v_m, 'saliente', 'celular', v_m ->> 'to') then v_n := v_n + 1; end if;
      end loop;

      -- Estados de lo enviado (nunca retroceden: leído no vuelve a entregado).
      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'statuses', '[]'::jsonb)) loop
        v_estado := case v_m ->> 'status' when 'sent' then 'enviado' when 'delivered' then 'entregado'
                                          when 'read' then 'leido' when 'failed' then 'fallido' end;
        continue when v_estado is null;
        update public.wa_mensajes
           set estado = v_estado,
               error = coalesce(v_m -> 'errors' -> 0 ->> 'title', v_m -> 'errors' -> 0 ->> 'message', error)
         where wa_id = v_m ->> 'id'
           and (v_estado = 'fallido'
                or array_position(array['enviado', 'entregado', 'leido'], v_estado)
                   > coalesce(array_position(array['enviado', 'entregado', 'leido'], estado), 0));
      end loop;

      -- Historial importado al activar la coexistencia.
      for v_hist in select * from jsonb_array_elements(coalesce(v_valor -> 'history', '[]'::jsonb)) loop
        for v_hilo in select * from jsonb_array_elements(coalesce(v_hist -> 'threads', '[]'::jsonb)) loop
          for v_m in select * from jsonb_array_elements(coalesce(v_hilo -> 'messages', '[]'::jsonb)) loop
            if public.wa_guardar_mensaje(
                 v_m,
                 case when v_negocio <> '' and public.solo_digitos(v_m ->> 'from') = v_negocio then 'saliente' else 'entrante' end,
                 'historial',
                 coalesce(v_hilo ->> 'id', v_m ->> 'to', v_m ->> 'from')) then
              v_n := v_n + 1;
            end if;
          end loop;
        end loop;
      end loop;
    end loop;
  end loop;
  return v_n;
end $$;

-- Si el aviso no se pudo procesar, queda guardado con el error para revisarlo.
create or replace function public.wa_evento_fallido(p_cuerpo jsonb, p_error text)
returns void language sql security definer
set search_path = public as $$
  insert into public.wa_eventos (cuerpo, error) values (coalesce(p_cuerpo, '{}'::jsonb), left(coalesce(p_error, '?'), 500))
$$;

-- ── Quién ve qué ────────────────────────────────────────────────────────────────────────────
-- Administración y gerencia ven todo; un comercial ve lo asignado a él, lo sin asignar
-- (números nuevos para el responsable de turno) y lo de sus clientes.
create or replace function public.wa_puede_ver(p_conversacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
      or (public.es_comercial() and exists (
            select 1 from public.wa_conversaciones w
              left join public.clientes c on c.id = w.cliente_id
             where w.id = p_conversacion
               and (w.asignado_a = auth.uid() or w.asignado_a is null or c.comercial_id = auth.uid())))
$$;

alter table public.wa_conversaciones enable row level security;
alter table public.wa_mensajes enable row level security;
alter table public.wa_tiempos enable row level security;
alter table public.wa_eventos enable row level security;

create policy wa_conversaciones_leer on public.wa_conversaciones for select to authenticated using (public.wa_puede_ver(id));
create policy wa_mensajes_leer on public.wa_mensajes for select to authenticated using (public.wa_puede_ver(conversacion_id));
create policy wa_tiempos_leer on public.wa_tiempos for select to authenticated using (public.wa_puede_ver(conversacion_id));
-- wa_eventos: sin política (solo el servidor).

revoke all on public.wa_conversaciones, public.wa_mensajes, public.wa_tiempos, public.wa_eventos from anon;
revoke insert, update, delete, truncate on public.wa_conversaciones, public.wa_mensajes, public.wa_tiempos from authenticated;
revoke all on public.wa_eventos from authenticated;

revoke all on function public.wa_guardar_mensaje(jsonb, text, text, text, text) from public, anon, authenticated;
revoke all on function public.wa_registrar_evento(jsonb) from public, anon, authenticated;
revoke all on function public.wa_evento_fallido(jsonb, text) from public, anon, authenticated;
revoke all on function public.wa_puede_ver(uuid) from public, anon;
grant execute on function public.wa_puede_ver(uuid) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_guardar_mensaje(jsonb, text, text, text, text) to service_role;
    grant execute on function public.wa_registrar_evento(jsonb) to service_role;
    grant execute on function public.wa_evento_fallido(jsonb, text) to service_role;
  end if;
end
$roles$;

-- ── Resumen de tiempos (lo que se mira durante W1, antes de la bandeja) ───────────────────────
create or replace function public.wa_resumen_tiempos(p_desde date, p_hasta date)
returns table (respuestas integer, mediana_laboral_min numeric, p90_laboral_min numeric,
               dentro_meta_pct numeric, sin_respuesta integer, espera_mas_antigua timestamptz)
language sql stable security invoker
set search_path = public as $$
  with meta as (
    select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15) as min
  ), t as (
    select minutos_laborales from public.wa_tiempos
     where (respondido_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
  )
  select (select count(*)::int from t),
         (select round(percentile_cont(0.5) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(percentile_cont(0.9) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(100.0 * count(*) filter (where minutos_laborales <= (select min from meta)) / nullif(count(*), 0), 1) from t),
         (select count(*)::int from public.wa_conversaciones where pendiente_desde is not null),
         (select min(pendiente_desde) from public.wa_conversaciones)
$$;
revoke all on function public.wa_resumen_tiempos(date, date) from public, anon;
grant execute on function public.wa_resumen_tiempos(date, date) to authenticated;

-- ── Limpieza diaria de la copia de avisos (solo donde existe pg_cron: Supabase) ──────────────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-eventos-30-dias';
    perform cron.schedule('wa-eventos-30-dias', '15 8 * * *',
      $$delete from public.wa_eventos where recibido_en < now() - interval '30 days'$$);
  end if;
end
$cron$;
