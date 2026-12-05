-- Reversión de 20270420000100_whatsapp_w11.sql (W1.1 WhatsApp: historial y adjuntos).
-- Devuelve el origen, la espera y los tiempos que la limpieza cambió (desde el respaldo) y las
-- funciones de W1. Se detiene si hay conversaciones solo con BSUID (W1 exige teléfono).
-- Los archivos ya descargados quedan en el almacenamiento «whatsapp» (se borran a mano).
do $$
begin
  if exists (select 1 from public.wa_conversaciones where telefono is null) then
    raise exception 'Hay conversaciones sin teléfono (solo BSUID); respáldelas y bórrelas antes de revertir.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-adjuntos-5-min';
  end if;
end
$cron$;

-- Datos: origen, espera, no leídos y tiempos como estaban.
update public.wa_mensajes m set origen = r.origen
  from public.wa_w11_respaldo_origen r where r.mensaje_id = m.id;
update public.wa_conversaciones w set pendiente_desde = r.pendiente_desde, no_leidos = r.no_leidos
  from public.wa_w11_respaldo_conversaciones r where r.conversacion_id = w.id;
insert into public.wa_tiempos (id, conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen, respondio)
overriding system value
select id, conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen, respondio
  from public.wa_w11_respaldo_tiempos
on conflict do nothing;
-- Textos: el original vuelve; las filas de edición quedan sin texto (como en W1).
update public.wa_mensajes set texto = texto_original where texto_original is not null;
update public.wa_mensajes set texto = null where tipo in ('edit', 'revoke');

drop policy if exists whatsapp_adjunto_leer on storage.objects;
delete from storage.buckets b
 where b.id = 'whatsapp' and not exists (select 1 from storage.objects o where o.bucket_id = b.id);

drop function if exists public.wa_media_resultado(uuid, text, text, bigint, text);
drop function if exists public.wa_media_pendientes(integer);
drop function if exists public.wa_guardar_seguro(jsonb, text, text, text, text, text, text);
drop function if exists public.wa_guardar_mensaje(jsonb, text, text, text, text, text);

drop index if exists public.wa_mensajes_media_cola;
drop index if exists public.wa_mensajes_media_ruta;
drop index if exists public.wa_mensajes_edita_a;
alter table public.wa_mensajes
  drop column edita_a, drop column editado_en, drop column borrado_en, drop column texto_original,
  drop column media_estado, drop column media_ruta, drop column media_bytes, drop column media_intentos,
  drop column media_intento_en, drop column media_error;
alter table public.wa_conversaciones drop constraint wa_conversaciones_identidad;
alter table public.wa_conversaciones drop constraint wa_conversaciones_bsuid_key;
alter table public.wa_conversaciones drop column bsuid, drop column archivada;
alter table public.wa_conversaciones alter column telefono set not null;

drop table public.wa_w11_respaldo_origen;
drop table public.wa_w11_respaldo_conversaciones;
drop table public.wa_w11_respaldo_tiempos;

-- ── Funciones de W1 (copia de 20270217000100_whatsapp_conexion.sql) ─────────────────────────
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
  if v_msg is null then return false; end if;

  select pendiente_desde into v_pendiente from public.wa_conversaciones where id = v_conv for update;

  if p_origen = 'historial' then
    update public.wa_conversaciones
       set ultimo_entrante_en = case when p_direccion = 'entrante' then greatest(ultimo_entrante_en, v_momento) else ultimo_entrante_en end,
           ultimo_saliente_en = case when p_direccion = 'saliente' then greatest(ultimo_saliente_en, v_momento) else ultimo_saliente_en end
     where id = v_conv;
  elsif p_direccion = 'entrante' then
    update public.wa_conversaciones
       set ultimo_entrante_en = greatest(ultimo_entrante_en, v_momento),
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

      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'messages', '[]'::jsonb)) loop
        select c -> 'profile' ->> 'name' into v_nombre
          from jsonb_array_elements(coalesce(v_valor -> 'contacts', '[]'::jsonb)) c
         where c ->> 'wa_id' = v_m ->> 'from'
         limit 1;
        if public.wa_guardar_mensaje(v_m, 'entrante', 'cliente', v_m ->> 'from', v_nombre) then v_n := v_n + 1; end if;
      end loop;

      for v_m in select * from jsonb_array_elements(coalesce(v_valor -> 'message_echoes', '[]'::jsonb)) loop
        if public.wa_guardar_mensaje(v_m, 'saliente', 'celular', v_m ->> 'to') then v_n := v_n + 1; end if;
      end loop;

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

revoke all on function public.wa_guardar_mensaje(jsonb, text, text, text, text) from public, anon, authenticated;
revoke all on function public.wa_registrar_evento(jsonb) from public, anon, authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_guardar_mensaje(jsonb, text, text, text, text) to service_role;
    grant execute on function public.wa_registrar_evento(jsonb) to service_role;
  end if;
end
$roles$;
