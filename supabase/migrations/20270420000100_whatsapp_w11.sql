-- W1.1 · WhatsApp comercial: corrección del historial y descarga de adjuntos.
--
-- Revisión de W2 con especialistas (https://claude.ai/artifact/HjviYDNmHQV3SdPQyGg8cJ), decisión 1
-- aprobada por Ronald el 2026-12-04. Lo que corrige:
--   1. Historial mal importado: al sincronizar, 360dialog mandó los adjuntos recientes como
--      «messages» y «message_echoes» dentro del campo «history». W1 los tomó como mensajes en
--      vivo: 41 conversaciones viejas quedaron «pendientes» y se midieron 3 tiempos falsos.
--      Ahora todo lo que llega en el campo «history» es historial, y la dirección sale de
--      history_context.from_me. La limpieza de abajo corrige lo ya guardado (con respaldo).
--   2. Ediciones y mensajes borrados: se aplican al mensaje original (editado_en, borrado_en,
--      texto_original). La fila de la edición se conserva; no abre espera ni cuenta como respuesta.
--   3. BSUID (identificador de usuario de Meta, p. ej. «BO.1234…»): columna bsuid; el teléfono
--      pasa a ser opcional (debe haber uno de los dos).
--   4. Un mensaje con error ya no hace fallar el aviso completo: se salta solo ese mensaje y
--      queda copiado en wa_eventos con el error. Momento no numérico → hora de llegada.
--   5. Conversaciones solo de historial quedan «archivadas»: el comercial ya no las ve como
--      «sin asignar» (sí las ve si son de su cliente). Un mensaje nuevo las desarchiva.
--   6. Adjuntos: cola de descarga (media_estado) y almacenamiento privado «whatsapp». La función
--      de Supabase «whatsapp-media» los baja con la clave D360_API_KEY cada 5 minutos (pg_cron).
--      Meta guarda los archivos solo 7 días: lo más antiguo queda «no_disponible».
-- Reversión: supabase/revertir/20270420000100_whatsapp_w11.sql

-- ── Respaldo de lo que la limpieza cambia (lo usa la reversión) ──────────────────────────────
create table public.wa_w11_respaldo_origen (
  mensaje_id uuid primary key,
  origen     text not null
);
create table public.wa_w11_respaldo_conversaciones (
  conversacion_id uuid primary key,
  pendiente_desde timestamptz,
  no_leidos       integer not null
);
create table public.wa_w11_respaldo_tiempos (like public.wa_tiempos);
comment on table public.wa_w11_respaldo_origen is 'W1.1: origen anterior de los mensajes del historial que W1 guardó como en vivo (para revertir).';
comment on table public.wa_w11_respaldo_conversaciones is 'W1.1: espera y no leídos antes de la limpieza (para revertir).';
comment on table public.wa_w11_respaldo_tiempos is 'W1.1: tiempos de respuesta falsos (medidos sobre el historial) retirados por la limpieza.';
alter table public.wa_w11_respaldo_origen enable row level security;
alter table public.wa_w11_respaldo_conversaciones enable row level security;
alter table public.wa_w11_respaldo_tiempos enable row level security;
revoke all on public.wa_w11_respaldo_origen, public.wa_w11_respaldo_conversaciones, public.wa_w11_respaldo_tiempos from anon, authenticated;

-- ── Columnas nuevas ─────────────────────────────────────────────────────────────────────────
alter table public.wa_conversaciones
  add column bsuid     text check (bsuid is null or (length(bsuid) between 3 and 64)),
  add column archivada boolean not null default false;
alter table public.wa_conversaciones alter column telefono drop not null;
alter table public.wa_conversaciones add constraint wa_conversaciones_bsuid_key unique (bsuid);
alter table public.wa_conversaciones add constraint wa_conversaciones_identidad
  check (telefono is not null or bsuid is not null);
comment on column public.wa_conversaciones.bsuid is 'Identificador de usuario de Meta (BSUID, p. ej. BO.1234…). Puede llegar sin teléfono.';
comment on column public.wa_conversaciones.archivada is 'Solo historial importado (sin mensajes en vivo): no aparece como «sin asignar».';

alter table public.wa_mensajes
  add column edita_a          text,
  add column editado_en       timestamptz,
  add column borrado_en       timestamptz,
  add column texto_original   text,
  add column media_estado     text check (media_estado in ('pendiente', 'descargando', 'descargado', 'fallido', 'no_disponible')),
  add column media_ruta       text,
  add column media_bytes      bigint,
  add column media_intentos   integer not null default 0,
  add column media_intento_en timestamptz,
  add column media_error      text;
comment on column public.wa_mensajes.edita_a is 'En una edición o borrado: wa_id del mensaje original.';
comment on column public.wa_mensajes.texto_original is 'Texto antes de la primera edición.';
comment on column public.wa_mensajes.media_ruta is 'Ruta del adjunto en el almacenamiento privado «whatsapp» (<conversación>/<mensaje>.<ext>).';
create index wa_mensajes_media_cola on public.wa_mensajes (momento) where media_estado in ('pendiente', 'descargando', 'fallido');
create index wa_mensajes_media_ruta on public.wa_mensajes (media_ruta) where media_ruta is not null;
create index wa_mensajes_edita_a on public.wa_mensajes (edita_a) where edita_a is not null;

-- ── Guardar un mensaje ──────────────────────────────────────────────────────────────────────
drop function public.wa_guardar_mensaje(jsonb, text, text, text, text);

create or replace function public.wa_guardar_mensaje(
  p_mensaje jsonb, p_direccion text, p_origen text, p_telefono text,
  p_nombre text default null, p_bsuid text default null)
returns boolean language plpgsql security definer
set search_path = public as $$
declare
  v_tel text := nullif(public.solo_digitos(p_telefono), '');
  v_bsuid text := nullif(btrim(p_bsuid), '');
  v_tipo text := coalesce(nullif(p_mensaje ->> 'type', ''), 'desconocido');
  v_ts text := p_mensaje ->> 'timestamp';
  v_momento timestamptz;
  v_media jsonb;
  v_texto text;
  v_objetivo text;
  v_cliente uuid;
  v_comercial uuid;
  v_conv uuid;
  v_msg uuid;
  v_pendiente timestamptz;
  v_otro uuid;
  v_ed record;
begin
  if v_tel is not null and v_tel !~ '^[0-9]{8,15}$' then v_tel := null; end if;
  if (v_tel is null and v_bsuid is null) or coalesce(p_mensaje ->> 'id', '') = '' then return false; end if;
  -- Segundos desde 1970; si viene otra cosa (avisos de prueba), la hora de llegada.
  v_momento := case when v_ts ~ '^[0-9]{9,11}$' then to_timestamp(v_ts::bigint) else now() end;

  v_media := case when v_tipo in ('image', 'document', 'audio', 'video', 'sticker') then p_mensaje -> v_tipo end;
  v_objetivo := case v_tipo when 'edit' then p_mensaje -> 'edit' ->> 'original_message_id'
                            when 'revoke' then p_mensaje -> 'revoke' ->> 'original_message_id' end;
  v_texto := case v_tipo
    when 'text' then p_mensaje -> 'text' ->> 'body'
    when 'button' then p_mensaje -> 'button' ->> 'text'
    when 'interactive' then coalesce(p_mensaje -> 'interactive' -> 'button_reply' ->> 'title',
                                     p_mensaje -> 'interactive' -> 'list_reply' ->> 'title')
    when 'reaction' then p_mensaje -> 'reaction' ->> 'emoji'
    when 'location' then nullif(concat_ws(', ', p_mensaje -> 'location' ->> 'name', p_mensaje -> 'location' ->> 'address',
                                          p_mensaje -> 'location' ->> 'latitude', p_mensaje -> 'location' ->> 'longitude'), '')
    when 'edit' then coalesce(p_mensaje -> 'edit' -> 'message' -> 'text' ->> 'body',
                              p_mensaje -> 'edit' -> 'message' -> (p_mensaje -> 'edit' -> 'message' ->> 'type') ->> 'caption')
    when 'contacts' then (select string_agg(c -> 'name' ->> 'formatted_name', ', ')
                            from jsonb_array_elements(coalesce(p_mensaje -> 'contacts', '[]'::jsonb)) c)
    else v_media ->> 'caption'
  end;

  -- Conversación: por teléfono; si no llegó teléfono (solo BSUID), por BSUID.
  if v_tel is not null then
    select id into v_conv from public.wa_conversaciones where telefono = v_tel;
    if v_conv is null and v_bsuid is not null then
      -- Antes llegó solo con BSUID: se completa el teléfono.
      select id into v_conv from public.wa_conversaciones where bsuid = v_bsuid and telefono is null for update;
      if v_conv is not null then
        update public.wa_conversaciones set telefono = v_tel where id = v_conv;
      end if;
    end if;
  else
    select id into v_conv from public.wa_conversaciones where bsuid = v_bsuid;
  end if;

  if v_conv is null then
    -- Cliente con ese WhatsApp (número completo, o guardado sin código de país).
    if v_tel is not null then
      select c.id, c.comercial_id into v_cliente, v_comercial
        from public.clientes c
       where length(public.solo_digitos(c.whatsapp)) >= 8
         and (public.solo_digitos(c.whatsapp) = v_tel or v_tel like '%' || public.solo_digitos(c.whatsapp))
       order by (public.solo_digitos(c.whatsapp) = v_tel) desc, c.razon_social
       limit 1;
      insert into public.wa_conversaciones as w (telefono, bsuid, nombre_perfil, cliente_id, asignado_a, archivada)
      values (v_tel, v_bsuid, left(nullif(btrim(p_nombre), ''), 120), v_cliente, v_comercial, p_origen = 'historial')
      on conflict (telefono) do update set nombre_perfil = coalesce(excluded.nombre_perfil, w.nombre_perfil)
      returning id into v_conv;
    else
      insert into public.wa_conversaciones as w (bsuid, nombre_perfil, archivada)
      values (v_bsuid, left(nullif(btrim(p_nombre), ''), 120), p_origen = 'historial')
      on conflict (bsuid) do update set nombre_perfil = coalesce(excluded.nombre_perfil, w.nombre_perfil)
      returning id into v_conv;
    end if;
  else
    update public.wa_conversaciones
       set nombre_perfil = coalesce(left(nullif(btrim(p_nombre), ''), 120), nombre_perfil)
     where id = v_conv and p_nombre is not null;
  end if;

  -- Completa el BSUID si aún no lo tiene (y nadie más lo usa).
  if v_bsuid is not null then
    select id into v_otro from public.wa_conversaciones where bsuid = v_bsuid;
    if v_otro is null then
      update public.wa_conversaciones set bsuid = v_bsuid where id = v_conv and bsuid is null;
    end if;
  end if;

  insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, media_id, media_mime,
                                  nombre_archivo, responde_a, estado, momento, edita_a, media_estado)
  values (v_conv, p_mensaje ->> 'id', p_direccion, p_origen, v_tipo, v_texto, v_media ->> 'id', v_media ->> 'mime_type',
          v_media ->> 'filename', p_mensaje -> 'context' ->> 'id',
          case when p_direccion = 'saliente' then 'enviado' end, v_momento, v_objetivo,
          case when v_media ->> 'id' is not null then 'pendiente' end)
  on conflict (wa_id) do nothing
  returning id into v_msg;
  if v_msg is null then return false; end if;  -- repetido: el proveedor reintentó

  -- Ediciones y borrados: se aplican al original (llegue antes o después que la edición).
  if v_objetivo is not null then
    if v_tipo = 'edit' then
      update public.wa_mensajes
         set texto_original = coalesce(texto_original, texto), texto = v_texto, editado_en = v_momento
       where wa_id = v_objetivo and (editado_en is null or editado_en <= v_momento);
    else
      update public.wa_mensajes set borrado_en = v_momento where wa_id = v_objetivo and borrado_en is null;
    end if;
    return true;  -- no abre espera ni cuenta como respuesta
  end if;
  for v_ed in
    select tipo, texto, momento from public.wa_mensajes
     where edita_a = p_mensaje ->> 'id' order by momento
  loop
    if v_ed.tipo = 'edit' then
      update public.wa_mensajes set texto_original = coalesce(texto_original, texto), texto = v_ed.texto, editado_en = v_ed.momento
       where id = v_msg;
    else
      update public.wa_mensajes set borrado_en = v_ed.momento where id = v_msg;
    end if;
  end loop;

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
           archivada = false,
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
           archivada = false,
           actualizado_en = now()
     where id = v_conv;
  end if;
  return true;
end $$;

-- Guarda un mensaje sin arrastrar al resto del aviso si falla: el error queda en wa_eventos.
create or replace function public.wa_guardar_seguro(
  p_mensaje jsonb, p_direccion text, p_origen text, p_telefono text, p_nombre text, p_bsuid text, p_campo text)
returns integer language plpgsql security definer
set search_path = public as $$
begin
  if public.wa_guardar_mensaje(p_mensaje, p_direccion, p_origen, p_telefono, p_nombre, p_bsuid) then return 1; end if;
  return 0;
exception when others then
  insert into public.wa_eventos (cuerpo, error)
  values (jsonb_build_object('mensaje_con_error', p_mensaje, 'campo', p_campo), left(sqlerrm, 500));
  return 0;
end $$;

-- ── Recibir el aviso del proveedor ──────────────────────────────────────────────────────────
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
  v_campo text;
  v_es_historial boolean;
  v_negocio text;
  v_nombre text;
  v_estado text;
  v_dir text;
  v_n integer := 0;
begin
  insert into public.wa_eventos (cuerpo) values (p_cuerpo);

  for v_entrada in select * from jsonb_array_elements(coalesce(p_cuerpo -> 'entry', '[]'::jsonb)) loop
    for v_cambio in select * from jsonb_array_elements(coalesce(v_entrada -> 'changes', '[]'::jsonb)) loop
      v_valor := coalesce(v_cambio -> 'value', '{}'::jsonb);
      v_campo := coalesce(v_cambio ->> 'field', '');
      -- Todo lo que llega en el campo «history» es historial, aunque venga como messages o echoes.
      v_es_historial := v_campo = 'history';
      v_negocio := public.solo_digitos(v_valor -> 'metadata' ->> 'display_phone_number');

      -- Mensajes del cliente.
      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'messages', '[]'::jsonb)) loop
        select c -> 'profile' ->> 'name' into v_nombre
          from jsonb_array_elements(coalesce(v_valor -> 'contacts', '[]'::jsonb)) c
         where (c ->> 'wa_id' is not null and c ->> 'wa_id' = v_m ->> 'from')
            or (c ->> 'user_id' is not null and c ->> 'user_id' = v_m ->> 'from_user_id')
         limit 1;
        v_n := v_n + public.wa_guardar_seguro(v_m, 'entrante', case when v_es_historial then 'historial' else 'cliente' end,
                                              v_m ->> 'from', v_nombre, v_m ->> 'from_user_id', v_campo);
      end loop;

      -- Respuestas enviadas desde el celular comercial (coexistencia).
      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'message_echoes', '[]'::jsonb)) loop
        v_n := v_n + public.wa_guardar_seguro(v_m, 'saliente', case when v_es_historial then 'historial' else 'celular' end,
                                              v_m ->> 'to', null, v_m ->> 'to_user_id', v_campo);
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

      -- Historial importado al activar la coexistencia (hilos por contacto).
      for v_hist in select * from jsonb_array_elements(coalesce(v_valor -> 'history', '[]'::jsonb)) loop
        for v_hilo in select * from jsonb_array_elements(coalesce(v_hist -> 'threads', '[]'::jsonb)) loop
          for v_m in select * from jsonb_array_elements(coalesce(v_hilo -> 'messages', '[]'::jsonb)) loop
            v_dir := case
              when v_m -> 'history_context' ? 'from_me' then
                case when (v_m -> 'history_context' ->> 'from_me')::boolean then 'saliente' else 'entrante' end
              when v_negocio <> '' and public.solo_digitos(v_m ->> 'from') = v_negocio then 'saliente'
              else 'entrante' end;
            v_n := v_n + public.wa_guardar_seguro(
              v_m, v_dir, 'historial',
              coalesce(v_hilo ->> 'id', v_hilo -> 'context' ->> 'wa_id', v_m ->> 'to', v_m ->> 'from'),
              null,
              coalesce(v_hilo -> 'context' ->> 'user_id',
                       case when v_dir = 'entrante' then v_m ->> 'from_user_id' else v_m ->> 'to_user_id' end),
              v_campo);
          end loop;
        end loop;
      end loop;
    end loop;
  end loop;
  return v_n;
end $$;

-- ── Quién ve qué: lo solo de historial no aparece como «sin asignar» ────────────────────────
create or replace function public.wa_puede_ver(p_conversacion uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('gerencia')
      or (public.es_comercial() and exists (
            select 1 from public.wa_conversaciones w
              left join public.clientes c on c.id = w.cliente_id
             where w.id = p_conversacion
               and (w.asignado_a = auth.uid()
                    or (w.asignado_a is null and not w.archivada)
                    or c.comercial_id = auth.uid())))
$$;

-- ── Cola de descarga de adjuntos (la usa la función «whatsapp-media») ───────────────────────
-- Toma hasta p_limite adjuntos y los marca «descargando». Lo de más de 7 días ya no existe en Meta.
create or replace function public.wa_media_pendientes(p_limite integer default 30)
returns table (id uuid, conversacion_id uuid, media_id text, media_mime text, nombre_archivo text, tipo text)
language plpgsql security definer
set search_path = public as $$
begin
  update public.wa_mensajes m
     set media_estado = 'no_disponible', media_error = 'Más de 7 días: Meta ya no guarda el archivo.'
   where m.media_estado in ('pendiente', 'fallido', 'descargando')
     and m.media_id is not null
     and m.momento < now() - interval '7 days';

  return query
  with elegidos as (
    select m.id from public.wa_mensajes m
     where m.media_id is not null
       and (m.media_estado = 'pendiente'
            or (m.media_estado = 'fallido' and m.media_intentos < 5 and m.media_intento_en < now() - interval '15 minutes')
            or (m.media_estado = 'descargando' and m.media_intento_en < now() - interval '10 minutes'))
     order by m.momento   -- lo más antiguo primero: es lo que vence antes
     limit greatest(1, least(coalesce(p_limite, 30), 100))
     for update skip locked
  )
  update public.wa_mensajes m
     set media_estado = 'descargando', media_intentos = m.media_intentos + 1, media_intento_en = now()
    from elegidos e
   where m.id = e.id
  returning m.id, m.conversacion_id, m.media_id, m.media_mime, m.nombre_archivo, m.tipo;
end $$;

create or replace function public.wa_media_resultado(
  p_id uuid, p_estado text, p_ruta text default null, p_bytes bigint default null, p_error text default null)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if p_estado not in ('descargado', 'fallido', 'no_disponible') then
    raise exception 'Estado de adjunto no válido: %', p_estado;
  end if;
  if p_estado = 'descargado' and coalesce(p_ruta, '') = '' then
    raise exception 'Falta la ruta del adjunto descargado.';
  end if;
  update public.wa_mensajes
     set media_estado = p_estado,
         media_ruta = case when p_estado = 'descargado' then p_ruta else media_ruta end,
         media_bytes = case when p_estado = 'descargado' then p_bytes else media_bytes end,
         media_error = case when p_estado = 'descargado' then null else left(p_error, 300) end
   where id = p_id;
end $$;

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
revoke all on function public.wa_guardar_mensaje(jsonb, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.wa_guardar_seguro(jsonb, text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function public.wa_registrar_evento(jsonb) from public, anon, authenticated;
revoke all on function public.wa_media_pendientes(integer) from public, anon, authenticated;
revoke all on function public.wa_media_resultado(uuid, text, text, bigint, text) from public, anon, authenticated;
revoke all on function public.wa_puede_ver(uuid) from public, anon;
grant execute on function public.wa_puede_ver(uuid) to authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_guardar_mensaje(jsonb, text, text, text, text, text) to service_role;
    grant execute on function public.wa_guardar_seguro(jsonb, text, text, text, text, text, text) to service_role;
    grant execute on function public.wa_registrar_evento(jsonb) to service_role;
    grant execute on function public.wa_media_pendientes(integer) to service_role;
    grant execute on function public.wa_media_resultado(uuid, text, text, bigint, text) to service_role;
  end if;
end
$roles$;

-- ── Almacenamiento privado «whatsapp»: <conversación>/<mensaje>.<ext> ──────────────────────
-- Solo lo escribe la función (clave de servicio). Lee quien puede ver la conversación.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('whatsapp', 'whatsapp', false, 52428800, null)
on conflict (id) do nothing;
create policy whatsapp_adjunto_leer on storage.objects for select to authenticated
  using (bucket_id = 'whatsapp'
         and exists (select 1 from public.wa_mensajes m
                      where m.media_ruta = storage.objects.name
                        and public.wa_puede_ver(m.conversacion_id)));

-- ── Limpieza de lo ya guardado (con respaldo) ───────────────────────────────────────────────
-- a) Mensajes que llegaron dentro del campo «history» pero se guardaron como en vivo.
create temporary table _w11_historial as
select distinct x ->> 'id' as wa_id
  from public.wa_eventos e,
       jsonb_array_elements(coalesce(e.cuerpo -> 'entry', '[]'::jsonb)) en,
       jsonb_array_elements(coalesce(en -> 'changes', '[]'::jsonb)) c,
       jsonb_array_elements(coalesce(c -> 'value' -> 'messages', '[]'::jsonb)
                            || coalesce(c -> 'value' -> 'message_echoes', '[]'::jsonb)) x
 where c ->> 'field' = 'history' and x ->> 'id' is not null;

insert into public.wa_w11_respaldo_origen (mensaje_id, origen)
select m.id, m.origen from public.wa_mensajes m join _w11_historial h on h.wa_id = m.wa_id
 where m.origen <> 'historial';
update public.wa_mensajes m set origen = 'historial'
  from _w11_historial h where h.wa_id = m.wa_id and m.origen <> 'historial';

-- b) Ediciones del historial: se guardaron sin texto ni mensaje original.
create temporary table _w11_ediciones as
select distinct on (x ->> 'id')
       x ->> 'id' as wa_id,
       x -> 'edit' ->> 'original_message_id' as original,
       x -> 'edit' -> 'message' -> 'text' ->> 'body' as texto
  from public.wa_eventos e,
       jsonb_array_elements(coalesce(e.cuerpo -> 'entry', '[]'::jsonb)) en,
       jsonb_array_elements(coalesce(en -> 'changes', '[]'::jsonb)) c,
       jsonb_array_elements(coalesce(c -> 'value' -> 'history', '[]'::jsonb)) h,
       jsonb_array_elements(coalesce(h -> 'threads', '[]'::jsonb)) th,
       jsonb_array_elements(coalesce(th -> 'messages', '[]'::jsonb)) x
 where x ->> 'type' = 'edit' and x -> 'edit' ->> 'original_message_id' is not null;
update public.wa_mensajes m set edita_a = e.original, texto = e.texto
  from _w11_ediciones e where m.wa_id = e.wa_id and m.tipo = 'edit' and m.edita_a is null;
update public.wa_mensajes o
   set texto_original = o.texto, texto = u.texto, editado_en = u.momento
  from (select distinct on (edita_a) edita_a, texto, momento from public.wa_mensajes
         where tipo = 'edit' and edita_a is not null order by edita_a, momento desc) u
 where o.wa_id = u.edita_a and o.editado_en is null;

-- c) BSUID de cada número (hilos del historial y mensajes en vivo), solo si es único.
with pares as (
  select distinct th ->> 'id' as tel, th -> 'context' ->> 'user_id' as bsuid
    from public.wa_eventos e,
         jsonb_array_elements(coalesce(e.cuerpo -> 'entry', '[]'::jsonb)) en,
         jsonb_array_elements(coalesce(en -> 'changes', '[]'::jsonb)) c,
         jsonb_array_elements(coalesce(c -> 'value' -> 'history', '[]'::jsonb)) h,
         jsonb_array_elements(coalesce(h -> 'threads', '[]'::jsonb)) th
  union
  select distinct x ->> 'from', x ->> 'from_user_id'
    from public.wa_eventos e,
         jsonb_array_elements(coalesce(e.cuerpo -> 'entry', '[]'::jsonb)) en,
         jsonb_array_elements(coalesce(en -> 'changes', '[]'::jsonb)) c,
         jsonb_array_elements(coalesce(c -> 'value' -> 'messages', '[]'::jsonb)) x
  union
  select distinct x ->> 'to', x ->> 'to_user_id'
    from public.wa_eventos e,
         jsonb_array_elements(coalesce(e.cuerpo -> 'entry', '[]'::jsonb)) en,
         jsonb_array_elements(coalesce(en -> 'changes', '[]'::jsonb)) c,
         jsonb_array_elements(coalesce(c -> 'value' -> 'message_echoes', '[]'::jsonb)) x
), limpios as (
  select public.solo_digitos(tel) as tel, btrim(bsuid) as bsuid from pares
   where bsuid is not null and length(btrim(bsuid)) between 3 and 64 and public.solo_digitos(tel) ~ '^[0-9]{8,15}$'
), unicos as (
  select tel, min(bsuid) as bsuid from limpios group by tel having count(distinct bsuid) = 1
)
update public.wa_conversaciones w set bsuid = u.bsuid
  from unicos u
 where w.telefono = u.tel and w.bsuid is null
   and u.bsuid in (select bsuid from unicos group by bsuid having count(*) = 1)
   and not exists (select 1 from public.wa_conversaciones o where o.bsuid = u.bsuid);

-- d) Espera, no leídos y archivo recalculados solo con mensajes en vivo.
insert into public.wa_w11_respaldo_conversaciones (conversacion_id, pendiente_desde, no_leidos)
select id, pendiente_desde, no_leidos from public.wa_conversaciones;

with vivos as (
  select conversacion_id, direccion, tipo, momento from public.wa_mensajes
   where origen in ('cliente', 'celular', 'panel') and tipo not in ('edit', 'revoke')
), ultima_salida as (
  select conversacion_id, max(momento) as en from vivos where direccion = 'saliente' group by 1
), calculo as (
  select w.id,
         (select min(v.momento) from vivos v
           where v.conversacion_id = w.id and v.direccion = 'entrante' and v.tipo <> 'reaction'
             and v.momento > coalesce(s.en, '-infinity'::timestamptz)) as pendiente,
         (select count(*) from vivos v
           where v.conversacion_id = w.id and v.direccion = 'entrante'
             and v.momento > coalesce(s.en, '-infinity'::timestamptz))::int as no_leidos,
         not exists (select 1 from vivos v where v.conversacion_id = w.id) as archivada
    from public.wa_conversaciones w
    left join ultima_salida s on s.conversacion_id = w.id
)
update public.wa_conversaciones w
   set pendiente_desde = c.pendiente, no_leidos = c.no_leidos, archivada = c.archivada
  from calculo c where c.id = w.id;

-- Las 3 conversaciones de los avisos de prueba de 360dialog (números ficticios de EE. UU.)
-- quedan archivadas y sin espera; borrarlas es una decisión aparte.
update public.wa_conversaciones
   set archivada = true, pendiente_desde = null, no_leidos = 0
 where telefono in ('16315555555', '16315551234', '16505551234');

-- e) Tiempos medidos sobre el historial: pasan al respaldo.
insert into public.wa_w11_respaldo_tiempos
select t.* from public.wa_tiempos t
 where not exists (select 1 from public.wa_mensajes m
                    where m.conversacion_id = t.conversacion_id and m.direccion = 'entrante'
                      and m.origen = 'cliente' and m.momento = t.entrante_en)
    or not exists (select 1 from public.wa_mensajes m
                    where m.conversacion_id = t.conversacion_id and m.direccion = 'saliente'
                      and m.origen in ('celular', 'panel') and m.momento = t.respondido_en)
    or exists (select 1 from public.wa_conversaciones w
                where w.id = t.conversacion_id and w.telefono in ('16315555555', '16315551234', '16505551234'));
delete from public.wa_tiempos t using public.wa_w11_respaldo_tiempos r where r.id = t.id;

drop table _w11_historial;
drop table _w11_ediciones;

-- f) Adjuntos guardados hasta hoy: a la cola de descarga.
update public.wa_mensajes set media_estado = 'pendiente'
 where media_id is not null and media_estado is null;

-- ── Descarga programada cada 5 minutos (solo donde existen pg_cron y pg_net: Supabase) ──────
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-adjuntos-5-min';
    perform cron.schedule(
      'wa-adjuntos-5-min',
      '*/5 * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/whatsapp-media',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        )
        where exists (select 1 from public.wa_mensajes
                       where media_estado in ('pendiente', 'fallido', 'descargando'));
      $job$
    );
  end if;
end
$cron$;
