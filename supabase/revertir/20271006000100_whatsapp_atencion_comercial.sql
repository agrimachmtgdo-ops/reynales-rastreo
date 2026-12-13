-- Reversión de 20271006000100_whatsapp_atencion_comercial.sql (WhatsApp · Atención: ninguna consulta se pierde, PR 1).
-- Deja todo como antes: las versiones anteriores de las funciones, los tiempos respaldados por A1 (y la espera de las
-- conversaciones que volvieron a la bandeja, si nadie la tocó), whatsapp_escalar_min en su valor anterior, la fuente
-- original de whatsapp_escalada, y quita las tablas, columnas, claves, tipos de alarma y disparadores nuevos.
-- Se conservan las tareas y las fechas de seguimiento ya creadas (son trabajo real): las de los tipos nuevos quedan sin
-- tipo. Se detiene si hay llamadas o resultados del rescate registrados por una persona (respáldelos y bórrelos antes).
set search_path = public, extensions;

do $$
declare v_hay boolean;
begin
  if to_regclass('public.llamadas_comerciales') is not null then
    execute 'select exists (select 1 from public.llamadas_comerciales)' into v_hay;
    if v_hay then raise exception 'Hay llamadas registradas en llamadas_comerciales: respáldelas y bórrelas antes de revertir.'; end if;
  end if;
  if to_regclass('public.wa_rescate_resultado') is not null then
    execute 'select exists (select 1 from public.wa_rescate_resultado)' into v_hay;
    if v_hay then raise exception 'Hay resultados del rescate en wa_rescate_resultado: respáldelos y bórrelos antes de revertir.'; end if;
  end if;
end $$;

-- ── Disparadores nuevos ─────────────────────────────────────────────────────────────────────
drop trigger if exists wa_solicitud_seguir on public.wa_mensajes;
drop trigger if exists wa_solicitud_envio_fallido on public.wa_mensajes;
drop trigger if exists wa_solicitud_proforma on public.cotizacion_envios_wa;
drop trigger if exists tareas_z_seguimiento_al_emitir on public.cotizaciones;
drop trigger if exists wa_solicitud_despues on public.wa_solicitudes;

-- ── Funciones como estaban ──────────────────────────────────────────────────────────────────
create or replace function public.wa_avisos_config()
returns jsonb language sql stable security definer
set search_path = public as $$
  select ('{"escalar_min": 60, "repetir_min": 30, "separacion_min": 15, "reciben": []}'::jsonb
          || coalesce((select valor from public.configuracion where clave = 'whatsapp_avisos'), '{}'::jsonb)
          || jsonb_build_object('escalar_min',
               coalesce((select (valor #>> '{}')::int from public.configuracion where clave = 'whatsapp_escalar_min'), 60)))
         - 'antes_e1' - 'antes_v3'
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

create or replace function public.wa_guardar_mensaje(
  p_mensaje jsonb, p_direccion text, p_origen text, p_telefono text, p_nombre text default null, p_bsuid text default null)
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
  v_saliente timestamptz;
  v_cierre boolean := false;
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

  select pendiente_desde, ultimo_saliente_en into v_pendiente, v_saliente
    from public.wa_conversaciones where id = v_conv for update;

  if p_origen = 'historial' then
    update public.wa_conversaciones
       set ultimo_entrante_en = case when p_direccion = 'entrante' then greatest(ultimo_entrante_en, v_momento) else ultimo_entrante_en end,
           ultimo_saliente_en = case when p_direccion = 'saliente' then greatest(ultimo_saliente_en, v_momento) else ultimo_saliente_en end
     where id = v_conv;
  elsif p_direccion = 'entrante' then
    -- P1 · 1.1: cierre corto dentro de 60 min de nuestra respuesta, sin otra espera abierta: no espera respuesta.
    v_cierre := v_pendiente is null and v_saliente is not null
                and v_saliente >= v_momento - interval '60 minutes'
                and public.wa_es_cierre(v_tipo, v_texto);
    update public.wa_conversaciones
       set ultimo_entrante_en = greatest(ultimo_entrante_en, v_momento),
           -- Una reacción (👍) o un cierre corto no esperan respuesta.
           pendiente_desde = case when v_tipo = 'reaction' or v_cierre then pendiente_desde else coalesce(pendiente_desde, v_momento) end,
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

create or replace function public.wa_registrar_envio(
  p_conversacion uuid, p_wa_id text, p_tipo text, p_texto text, p_usuario uuid,
  p_plantilla text default null, p_automatico boolean default false)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_conv record;
  v_id uuid;
  v_fuera boolean;
begin
  select id, telefono, bsuid into v_conv from public.wa_conversaciones where id = p_conversacion;
  if not found then raise exception 'Conversación no encontrada.'; end if;
  if coalesce(p_wa_id, '') = '' then raise exception 'Falta el identificador del mensaje.'; end if;

  if p_automatico then
    v_fuera := btrim(coalesce(p_texto, '')) = btrim(coalesce((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario'), ''));
    insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, estado, momento, plantilla)
    values (p_conversacion, p_wa_id, 'saliente', 'panel', p_tipo, p_texto, 'enviado', now(), p_plantilla)
    on conflict (wa_id) do nothing
    returning id into v_id;
    if v_fuera then
      update public.wa_conversaciones set fuera_horario_en = now() where id = p_conversacion;
    else
      update public.wa_conversaciones
         set ultimo_saliente_en = greatest(ultimo_saliente_en, now()),
             pendiente_desde = null,
             actualizado_en = now()
       where id = p_conversacion;
    end if;
    return v_id;
  end if;

  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', p_wa_id, 'timestamp', extract(epoch from now())::bigint::text, 'type', 'text',
                       'text', jsonb_build_object('body', p_texto)),
    'saliente', 'panel', v_conv.telefono, null, v_conv.bsuid);
  update public.wa_mensajes set enviado_por = p_usuario, tipo = p_tipo, plantilla = p_plantilla
   where wa_id = p_wa_id
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.wa_analisis_guardar(p_id uuid, p jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  a public.wa_analisis;
  c public.wa_conversaciones;
  v_intencion text := p ->> 'intencion';
  v_tipo text := nullif(p ->> 'tipo_sugerido', '');
  v_conf numeric := least(1, greatest(0, coalesce((p ->> 'confianza')::numeric, 0)));
  v_requiere boolean := coalesce((p ->> 'requiere_respuesta')::boolean, true);
  v_motivo text;
  v_prioridad text;
  v_accion text;
  v_tin integer := greatest(0, coalesce((p ->> 'tokens_entrada')::integer, 0));
  v_tout integer := greatest(0, coalesce((p ->> 'tokens_salida')::integer, 0));
  v_datos jsonb := '{}'::jsonb;
  v_k text;
begin
  select * into a from public.wa_analisis where id = p_id for update;
  if a.id is null then raise exception 'Análisis no encontrado.'; end if;
  select * into c from public.wa_conversaciones where id = a.conversacion_id for update;
  if v_intencion is null or v_intencion not in ('cotizar', 'pedido', 'consulta_envio', 'consulta_pago', 'reclamo', 'documentos',
                                                'informacion', 'cierre', 'proveedor', 'interno', 'otro') then
    v_intencion := 'otro';
  end if;
  if v_tipo is not null and v_tipo not in ('cliente', 'prospecto', 'proveedor', 'interno', 'otro') then v_tipo := null; end if;
  foreach v_k in array array['producto', 'volumen', 'destino', 'incoterm', 'presentacion'] loop
    if nullif(btrim(coalesce(p -> 'datos' ->> v_k, '')), '') is not null then
      v_datos := v_datos || jsonb_build_object(v_k, left(btrim(p -> 'datos' ->> v_k), 120));
    end if;
  end loop;

  v_motivo := public.wa_analisis_motivo_urgente(a.conversacion_id, v_intencion, v_tipo);
  v_prioridad := case when v_motivo is not null then 'urgente' when not v_requiere then 'no_requiere' else 'normal' end;
  if v_prioridad = 'no_requiere' then v_motivo := left(nullif(btrim(coalesce(p ->> 'motivo', '')), ''), 200); end if;

  -- Quita la espera solo si es un cierre con confianza alta, la espera es de esta ráfaga y no llegó nada después.
  if v_prioridad = 'no_requiere' and v_intencion = 'cierre'
     and v_conf >= coalesce((v_cfg ->> 'cerrar_confianza')::numeric, 0.85)
     and c.pendiente_desde is not null and c.pendiente_desde >= a.desde_momento - interval '1 second'
     and c.ultimo_entrante_en <= a.hasta_momento then
    update public.wa_conversaciones set pendiente_desde = null, actualizado_en = now() where id = c.id;
    insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle)
    values (c.id, c.pendiente_desde, 'analisis', left(coalesce(p ->> 'resumen', 'Cierre del contacto'), 300));
    insert into public.wa_notas (conversacion_id, autor, texto)
    values (c.id, null, 'Análisis automático: no requiere respuesta (' || left(coalesce(p ->> 'resumen', 'cierre del contacto'), 200) || '). Si no es así, corrija el análisis.');
    update public.wa_alertas set resuelta_en = now() where conversacion_id = c.id and resuelta_en is null;
    v_accion := 'cerro_espera';
  -- Tipo de contacto: después del período de solo sugerir, con confianza alta (nunca «cliente», que pide elegir cuál).
  elsif c.tipo_contacto is null and v_tipo in ('prospecto', 'proveedor', 'otro')
        and v_conf >= coalesce((v_cfg ->> 'tipo_confianza')::numeric, 0.9)
        and (now() at time zone 'America/La_Paz')::date >= coalesce((v_cfg ->> 'solo_sugerir_hasta')::date, '2027-01-02') then
    update public.wa_conversaciones set tipo_contacto = v_tipo, actualizado_en = now() where id = c.id;
    v_accion := 'puso_tipo';
  end if;

  -- Lo que la IA leyó de cada foto o documento queda en el mensaje (se muestra y no se vuelve a leer).
  update public.wa_mensajes m set media_lectura = left(btrim(x ->> 'lectura'), 1000)
    from jsonb_array_elements(case when jsonb_typeof(p -> 'adjuntos') = 'array' then p -> 'adjuntos' else '[]'::jsonb end) x
   where m.id = (x ->> 'id')::uuid and m.conversacion_id = a.conversacion_id
     and nullif(btrim(coalesce(x ->> 'lectura', '')), '') is not null;

  update public.wa_analisis set
    estado = 'hecho', error = null, analizado_en = now(),
    resumen = left(nullif(btrim(coalesce(p ->> 'resumen', '')), ''), 400),
    intencion = v_intencion, requiere_respuesta = v_requiere, prioridad = v_prioridad, motivo_prioridad = v_motivo,
    tipo_sugerido = v_tipo, confianza = round(v_conf, 2),
    pais = left(nullif(btrim(coalesce(p ->> 'pais', '')), ''), 40),
    idioma = left(nullif(btrim(coalesce(p ->> 'idioma', '')), ''), 40),
    datos = v_datos, accion = v_accion, modelo = left(p ->> 'modelo', 60),
    tokens_entrada = a.tokens_entrada + v_tin, tokens_salida = a.tokens_salida + v_tout,
    -- Entrega 2: precio del modelo que respondió de verdad (puede ser el de respaldo).
    costo_usd = a.costo_usd + public.wa_ia_costo(coalesce(nullif(p ->> 'modelo', ''), v_cfg ->> 'modelo'), v_tin, v_tout)
   where id = p_id;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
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

create or replace function public.wa_conversacion_no_comercial()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if new.pendiente_desde is not null and not public.wa_cuenta_meta(new.tipo_contacto) then
    if old.pendiente_desde is not null and new.tipo_contacto is distinct from old.tipo_contacto then
      insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle, usuario)
      values (new.id, old.pendiente_desde, 'no_comercial', 'Marcado como ' || new.tipo_contacto, auth.uid());
      update public.wa_alertas set resuelta_en = now() where conversacion_id = new.id and resuelta_en is null;
    end if;
    new.pendiente_desde := null;
  end if;
  return new;
end $$;

create or replace function public.wa_escalada_destinos(p_atiende uuid, p_min numeric, p_momento timestamptz default now())
returns table (destinatario uuid, nivel text) language plpgsql stable security definer
set search_path = public as $$
declare
  v_esc numeric := coalesce((public.wa_avisos_config() ->> 'escalar_min')::numeric, 60);
  v_enc uuid := public.wa_responsable_actual(p_momento);
  v_fin uuid := public.wa_escalar_final();
begin
  if p_min < v_esc then return; end if;
  -- La encargada de turno; si la dueña es ella (o está ausente), «Después pasa a». Nunca a quien ya atiende.
  if v_enc is not null and v_enc is distinct from p_atiende and not public.wa_ausente(v_enc, p_momento) then
    destinatario := v_enc; nivel := 'escalada'; return next;
  elsif v_fin is not null and v_fin is distinct from p_atiende then
    destinatario := v_fin; nivel := 'escalada'; return next;
  end if;
end $$;

create or replace function public.wa_revisar_alertas(p_ahora timestamptz default now())
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_aviso numeric := coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15);
  v_turno uuid := public.wa_responsable_actual(p_ahora);
  v_c record;
  v_min numeric;
  v_dest uuid;
  v_n integer := 0;
  v_filas integer;
begin
  -- P1 · 1.6: lo que espera sin responsable pasa a quien está de turno.
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada and not public.wa_es_prueba(cliente_id);
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada de un contacto sin clasificar, también.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto) and not public.wa_es_prueba(w.cliente_id)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto from public.wa_conversaciones
     where pendiente_desde is not null and not archivada and public.wa_cuenta_meta(tipo_contacto)
       and not public.wa_es_prueba(cliente_id)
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

    -- P1 · 1.3: sin clasificar avisa, pero no escala.
    continue when v_c.tipo_contacto is null;
    insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
    select v_c.id, d.nivel, v_c.pendiente_desde, d.destinatario
      from public.wa_escalada_destinos(coalesce(v_c.asignado_a, v_turno), v_min, p_ahora) d
    on conflict do nothing;
    get diagnostics v_filas = row_count;
    v_n := v_n + v_filas;
  end loop;
  return v_n;
end $$;

CREATE OR REPLACE FUNCTION public.alarmas_fuentes_base(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  -- Emergencia del chofer (activa hasta que despacho la marca atendida).
  select 'emergencia_chofer', a.id::text,
         'Emergencia marcada por el chofer · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social, coalesce(a.emergencia_motivo, 'sin motivo')),
         null::text, '/misiones/' || m.id, a.emergencia_en,
         jsonb_build_object('motivo', a.emergencia_motivo)
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.emergencia_en is not null and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión en viaje sin contacto del teléfono (mismo umbral que la alerta roja del tablero).
  select 'sin_contacto', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' ||
           case when x.min >= 120 then floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min'
                else x.min::int || ' min' end,
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto,
         jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto < now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Recepción rechazada en las últimas 24 h (se marca vista a mano).
  select 'recepcion_rechazada', r.id::text,
         'Recepción rechazada · ' || coalesce(r.placa, 'entrega en sacos'),
         concat_ws(' · ', pv.nombre, nullif(r.decision_motivo, '')),
         (select 'Autorizó ' || u.nombre from public.usuarios u where u.id = r.decision_autoriza),
         '/produccion/recepciones/' || r.id, coalesce(r.salida_en, r.entrada_en), '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
   where r.estado = 'rechazada' and r.anulada_en is null
     and coalesce(r.salida_en, r.entrada_en) > now() - interval '24 hours'
  union all
  -- Cotización que espera autorización por precio bajo el piso.
  select 'cotizacion_bajo_piso', q.id::text,
         'Cotización bajo el precio piso · ' || cl.razon_social,
         concat_ws(' · ',
           (select string_agg(distinct p.nombre, ', ') from public.cotizacion_lineas l join public.productos p on p.id = l.producto_id where l.cotizacion_id = q.id),
           q.incoterm || ' ' || coalesce(u.nombre, ''),
           replace(to_char(q.toneladas, 'FM999,990.##'), ',', '.') || ' t'),
         (select 'Pidió ' || us.nombre from public.usuarios us where us.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, q.actualizado_en, '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.ubicaciones u on u.id = q.lugar_id
   where q.estado = 'pendiente_aprobacion'
  union all
  -- Precio de lista o piso propuesto por el comercial.
  select 'precio_propuesta', pp.id::text,
         'Propuesta de precio · ' || p.nombre,
         concat_ws(' · ', pp.incoterm || ' ' || coalesce(u.nombre, ''),
           case when pp.precio_lista is not null then 'lista ' || pp.precio_lista end,
           case when pp.precio_piso is not null then 'piso ' || pp.precio_piso end,
           'desde ' || to_char(pp.vigente_desde, 'DD/MM/YYYY')),
         (select 'Propuso ' || us.nombre from public.usuarios us where us.id = pp.propuesto_por),
         '/precios', pp.propuesto_en, '{}'::jsonb
    from public.precios_propuestas pp
    join public.productos p on p.id = pp.producto_id
    left join public.ubicaciones u on u.id = pp.lugar_id
   where pp.estado = 'pendiente'
  union all
  -- Semana de estiba cerrada que nadie aprobó (una alarma por semana).
  select 'estiba_por_aprobar', le.semana::text,
         'Liquidación de estiba · semana del ' || to_char(le.semana, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' cuadrilla · ' else ' cuadrillas · ' end
           || sum(le.camiones) || ' camiones · Bs ' || replace(to_char(sum(le.total_bs), 'FM999,999,990'), ',', '.'),
         'Quien cerró no puede aprobarla',
         '/almacen/estiba', min(le.cerrada_en), '{}'::jsonb
    from public.liquidaciones_estiba le
   where le.estado = 'cerrada'
   group by le.semana
  union all
  -- Camión de materia prima en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción fuera de norma · ' || coalesce(r.placa, 'entrega en sacos'),
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v) x)
               || case when jsonb_array_length(g.v) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.sobre_maximo_recepcion(r) as v) g
   where r.tipo = 'materia_prima' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(g.v) > 0
          or r.insectos_vivos or coalesce(r.olor, 'normal') <> 'normal')
  union all
  -- WhatsApp sin respuesta: sube a los N minutos laborales (alarma_tipos.plazo_min, 30).
  select 'whatsapp_escalada', w.conversacion_id::text,
         'WhatsApp sin respuesta · ' || coalesce(cl.razon_social, cv.nombre_perfil, '+' || cv.telefono),
         'Espera desde las ' || to_char(w.pendiente_desde at time zone 'America/La_Paz', 'HH24:MI'),
         (select 'Atiende ' || us.nombre from public.usuarios us where us.id = cv.asignado_a),
         '/comercial/whatsapp?c=' || cv.id, w.pendiente_desde, '{}'::jsonb
    from (select distinct on (conversacion_id) conversacion_id, pendiente_desde from public.wa_alertas
           where resuelta_en is null order by conversacion_id, pendiente_desde) w
    join public.wa_conversaciones cv on cv.id = w.conversacion_id
    left join public.clientes cl on cl.id = cv.cliente_id
   where cv.tipo_contacto is not null  -- P1 · 1.3: sin clasificar no escala
     and public.minutos_laborales(w.pendiente_desde, now())
         >= coalesce((select t.plazo_min from public.alarma_tipos t where t.tipo = 'whatsapp_escalada'), 30)
  union all
  -- ── Resumen (E2), rápidas ──
  -- Camión sin contacto entre el aviso ámbar (2 h) y la alerta roja (4 h, que es urgente).
  select 'sin_contacto_aviso', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' sin contacto hace ' || floor(x.min / 60)::int || ' h ' || lpad((x.min % 60)::int::text, 2, '0') || ' min',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, x.contacto, jsonb_build_object('minutos', x.min::int)
    from public.asignaciones a
    cross join lateral (select greatest(a.ultima_senal, a.tel_estado_en) as contacto,
                               floor(extract(epoch from now() - greatest(a.ultima_senal, a.tel_estado_en)) / 60) as min) x
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
     and x.contacto is not null
     and x.contacto <  now() - make_interval(mins => public.config_entero('sin_contacto_aviso_min', 120))
     and x.contacto >= now() - make_interval(mins => public.config_entero('sin_contacto_alerta_min', 240))
  union all
  -- Camión fuera del corredor de su ruta aprobada.
  select 'desvio_ruta', a.id::text,
         'Camión ' || coalesce(v.placa, '') || ' fuera de su ruta',
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null, '/misiones/' || m.id, a.desvio_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.desvio_desde is not null and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Aviso de despacho que el chofer no marcó «Entendido» en 15 minutos (últimas 24 h).
  select 'aviso_sin_entendido', ac.id::text,
         'Aviso sin «Entendido» · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, '«' || left(ac.texto, 80) || '»'),
         case when ac.recibido_en is null then 'No llegó al teléfono' else 'Llegó, sin confirmar' end,
         '/misiones/' || m.id, ac.creado_en, '{}'::jsonb
    from public.avisos_chofer ac
    join public.asignaciones a on a.id = ac.asignacion_id
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
   where ac.entendido_en is null
     and ac.creado_en < now() - interval '15 minutes' and ac.creado_en > now() - interval '24 hours'
     and a.etapa not in ('entregado', 'cancelado')
  union all
  -- Camión que salió por excepción, sin inspección aprobada o sin carga cerrada (últimas 24 h).
  select 'liberado_sin_inspeccion', a.id::text,
         'Camión liberado a mano · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', m.codigo, a.liberado_motivo),
         (select 'Liberó ' || u.nombre from public.usuarios u where u.id = a.liberado_por),
         '/misiones/' || m.id, a.liberado_en, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.liberado_en > now() - interval '24 hours'
  union all
  -- ── Resumen (E2), lentas: cada 5 minutos ──
  -- Tarifa respondida en los últimos 7 días que supera el tarifario en más del % fijado.
  select 'tarifa_sobre_tarifario', s.id::text,
         'Tarifa sobre el tarifario · ' || t.razon_social,
         'Bs ' || replace(to_char(s.tarifa, 'FM999,999,990'), ',', '.') || ' por ' || replace(s.tarifa_tipo, '_', ' ')
           || ' · tarifario Bs ' || replace(to_char(r.tarifa, 'FM999,999,990'), ',', '.')
           || ' (+' || round((s.tarifa / r.tarifa - 1) * 100) || ' %)',
         null, '/programa/' || s.envio_id, coalesce(s.respondido_en, s.creado_en), '{}'::jsonb
    from public.solicitudes_camiones s
    join public.programa_envios e on e.id = s.envio_id
    join public.pedidos p on p.id = e.pedido_id
    join public.transportistas t on t.id = s.transportista_id
    cross join lateral (
      select r.tarifa from public.tarifas_ruta r
       where r.hasta_id = coalesce(s.hasta_id, p.destino_id) and r.tarifa_tipo = s.tarifa_tipo and r.moneda = s.moneda
         and (r.transportista_id = s.transportista_id or r.transportista_id is null)
         and r.vigente_desde <= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date
         and (r.vigente_hasta is null or r.vigente_hasta >= (coalesce(s.respondido_en, s.creado_en) at time zone 'America/La_Paz')::date)
       order by (r.transportista_id is null), r.vigente_desde desc limit 1) r
   where p_todas and s.tarifa is not null and s.estado in ('pedido', 'confirmado')
     and coalesce(s.respondido_en, s.creado_en) > now() - interval '7 days'
     and s.tarifa > r.tarifa * (1 + public.config_entero('tarifa_alerta_pct', 10) / 100.0)
  union all
  -- Pedido con envíos atrasados o reprogramados después de la fecha comprometida.
  select 'pedido_en_riesgo', p.id::text,
         'Pedido en riesgo · ' || cl.razon_social,
         concat_ws(' · ', p.codigo, p.producto,
           case when count(*) filter (where e.entrega_vigente < x.hoy) > 0
                then count(*) filter (where e.entrega_vigente < x.hoy)
                     || case when count(*) filter (where e.entrega_vigente < x.hoy) = 1 then ' envío atrasado' else ' envíos atrasados' end end,
           case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) > 0
                then count(*) filter (where e.entrega_vigente > e.entrega_comprometida)
                     || case when count(*) filter (where e.entrega_vigente > e.entrega_comprometida) = 1 then ' envío' else ' envíos' end
                     || ' después de la fecha comprometida' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = p.comercial_id),
         '/pedidos/' || p.id,
         (min(least(e.entrega_vigente, coalesce(e.entrega_comprometida, e.entrega_vigente))) + time '00:00') at time zone 'America/La_Paz',
         '{}'::jsonb
    from public.pedidos p
    cross join (select (now() at time zone 'America/La_Paz')::date as hoy) x
    join public.clientes cl on cl.id = p.cliente_id
    join public.programa_envios e on e.pedido_id = p.id
   where p_todas and p.estado in ('confirmado', 'en_ejecucion') and e.estado in ('pendiente', 'en_curso')
     and (e.entrega_vigente < x.hoy or e.entrega_vigente > e.entrega_comprometida)
   group by p.id, p.codigo, p.producto, p.comercial_id, cl.razon_social
  union all
  -- Cotización aprobada a la que le falta el contrato firmado o el anticipo exigido.
  select 'requisito_pedido', q.id::text,
         'Falta ' || case when not d.contrato and d.falta_anticipo then 'contrato y anticipo'
                          when not d.contrato then 'contrato firmado' else 'anticipo' end || ' · ' || cl.razon_social,
         concat_ws(' · ', 'Proforma ' || public.codigo_cotizacion(q.anio, q.numero),
           case when q.pedido_id is null then 'pedido sin generar' else 'pedido ya generado' end),
         (select 'Comercial ' || u.nombre from public.usuarios u where u.id = q.comercial_id),
         '/pedidos/cotizaciones/' || q.id, coalesce(q.aprobada_registrada_en, q.actualizado_en), '{}'::jsonb
    from public.cotizaciones q
    join public.clientes cl on cl.id = q.cliente_id
    left join public.pedidos p on p.id = q.pedido_id
    cross join lateral (select
      exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'contrato')
        or exists (select 1 from public.contratos k where k.cotizacion_id = q.id and k.estado = 'firmado') as contrato,
      q.terminos_pago in ('anticipado', 'anticipo_y_saldo')
        and not exists (select 1 from public.documentos_comerciales dc where dc.cotizacion_id = q.id and dc.anulado_en is null and dc.tipo = 'anticipo') as falta_anticipo) d
   where p_todas and q.estado = 'aprobada' and (p.id is null or p.estado not in ('cumplido', 'cancelado'))
     and (not d.contrato or d.falta_anticipo)
  union all
  -- Copia final del contrato que no se pudo enviar por WhatsApp.
  select 'contrato_copia_fallida', e.id::text,
         'Copia del contrato no enviada · ' || cl.razon_social,
         concat_ws(' · ', 'Contrato ' || k.numero, e.contacto_nombre, left(e.copia_error, 120)),
         null, '/pedidos/cotizaciones/' || k.cotizacion_id, coalesce(e.copia_intento_en, e.firmado_en), '{}'::jsonb
    from public.contrato_enlaces e
    join public.contratos k on k.id = e.contrato_id
    join public.cotizaciones q on q.id = k.cotizacion_id
    join public.clientes cl on cl.id = q.cliente_id
   where p_todas and e.copia_estado = 'fallida' and e.anulado_en is null
  union all
  -- Análisis semanal del mercado que nadie revisó (últimas 2 semanas).
  select 'mercado_por_revisar', ma.id::text,
         'Análisis de mercado por revisar · semana al ' || to_char(ma.semana_hasta, 'DD/MM'),
         left(ma.resumen, 160), null, '/precios/mercado', ma.creado_en, '{}'::jsonb
    from public.mercado_analisis ma
   where p_todas and ma.estado = 'borrador' and ma.creado_en > now() - interval '14 days'
  union all
  -- Valor del BCB con variación fuera de lo normal que espera confirmación.
  select 'tipo_cambio_revision', tr.fecha::text,
         'Tipo de cambio por confirmar · ' || to_char(tr.fecha, 'DD/MM'),
         concat_ws(' · ', 'BCB Bs ' || replace(tr.bs_por_usd::text, '.', ','),
           case when tr.variacion_pct is not null then 'variación ' || replace(tr.variacion_pct::text, '.', ',') || ' %' end),
         null, '/tipo-cambio', tr.detectado_en, '{}'::jsonb
    from public.tipos_cambio_revision tr
   where p_todas
  union all
  -- Conteo de silo fuera de tolerancia que espera la aprobación del ajuste.
  select 'ajuste_silo', cs.id::text,
         'Ajuste de silo por aprobar · ' || coalesce(si.nombre, si.codigo),
         'Diferencia ' || replace(to_char(cs.diferencia_kg, 'FM999,999,990'), ',', '.') || ' kg'
           || coalesce(' (' || replace(cs.diferencia_pct::text, '.', ',') || ' %)', ''),
         null, '/produccion/silos', cs.contado_en, '{}'::jsonb
    from public.conteos_silo cs
    join public.silos si on si.id = cs.silo_id
   where p_todas and cs.estado = 'por_aprobar'
  union all
  -- Día con turnos cerrados que producción no aprobó (últimas 2 semanas).
  select 'parte_sin_aprobar', t.fecha::text,
         'Parte diario sin aprobar · ' || to_char(t.fecha, 'DD/MM'),
         count(*) || case when count(*) = 1 then ' turno cerrado sin aprobar' else ' turnos cerrados sin aprobar' end,
         null, '/produccion/parte?fecha=' || t.fecha, ((t.fecha + 1) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.turnos_planta t
   where p_todas and t.estado = 'cerrado'
     and t.fecha < (now() at time zone 'America/La_Paz')::date
     and t.fecha >= (now() at time zone 'America/La_Paz')::date - 14
   group by t.fecha
  union all
  -- Lote terminado en análisis o retenido por más de 24 h (últimos 30 días).
  select 'lote_sin_liberar', l.id::text,
         'Lote ' || l.codigo || case when l.estado = 'retenido' then ' retenido' else ' sin liberar' end,
         pr.nombre, null, '/lotes/' || l.id, l.creado_en, '{}'::jsonb
    from public.lotes_producidos l
    join public.productos pr on pr.id = l.producto_id
   where p_todas and l.clase = 'terminado' and l.estado in ('en_analisis', 'retenido')
     and l.creado_en < now() - interval '24 hours' and l.creado_en > now() - interval '30 days'
  union all
  -- Mantenimiento preventivo vencido (por horas de marcha o por días).
  select 'mantenimiento_vencido', ta.id::text,
         'Mantenimiento vencido · ' || eq.nombre,
         ta.nombre || ' · ' || (x.e ->> 'pct') || ' % del plazo',
         null, '/produccion/mantenimiento', (x.e ->> 'desde')::timestamptz, '{}'::jsonb
    from public.tareas_mantenimiento ta
    join public.equipos_planta eq on eq.id = ta.equipo_id
    cross join lateral (select public.estado_tarea_mantenimiento(ta.id) as e) x
   where p_todas and ta.activo and x.e ->> 'estado' = 'vencida'
  union all
  -- Camiones de una semana de estiba ya cerrada que cambiaron después (posible diferencia).
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión por revisar' else ' camiones por revisar' end,
         null, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- L1 · Lotes: ajuste o corrección sobre el límite del lote, esperando a gerencia o al administrador.
  select 'ajuste_lote_por_aprobar', s.id::text,
         case s.clase when 'ajuste' then 'Ajuste de lote por aprobar · ' else 'Corrección de lote por aprobar · ' end || lp.codigo,
         concat_ws(' · ', pr.nombre,
           case when s.kg > 0 then '+' else '-' end || replace(to_char(abs(s.kg), 'FM999,999,990'), ',', '.') || ' kg',
           left(s.motivo, 120)),
         u.nombre, '/lotes/ajustes', s.solicitado_en, jsonb_build_object('lote', lp.codigo, 'kg', s.kg)
    from public.ajustes_lote_solicitudes s
    join public.lotes_producidos lp on lp.id = s.lote_id
    left join public.productos pr on pr.id = lp.producto_id
    left join public.usuarios u on u.id = s.solicitado_por
   where s.estado = 'pendiente'
$function$

;

create or replace function public.wa_urgentes_encolar()
returns integer language plpgsql security definer
set search_path = public as $$
declare
  cfg jsonb := public.wa_avisos_config();
  v_repetir integer := coalesce((cfg ->> 'repetir_min')::int, 30);
  v_sep integer := coalesce((cfg ->> 'separacion_min')::int, 15);
  v_horario boolean := public.wa_en_horario(now());
  v_reciben uuid[] := public.wa_avisos_reciben();
  v_turno uuid := public.wa_responsable_actual(now());
  v_n integer;
begin
  with destinos as (
    -- 1.er aviso: en horario a quien atiende (o al turno); fuera de horario a la lista «quién recibe».
    select a.id as alarma_id, a.creada_en, s.id as suscripcion_id, 'urgente'::text as nivel
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and case when v_horario and coalesce(c.asignado_a, v_turno) is not null
                then u.id = coalesce(c.asignado_a, v_turno)
                else u.id = any (v_reciben) end
    union all
    -- En horario: la misma escalada de la bandeja (suplente del día a los N min, «después pasa a» a los 2·N).
    select a.id, a.creada_en, s.id, 'escalada'
      from public.alarmas a
      join public.wa_conversaciones c on c.id::text = a.ref_id
      cross join lateral public.wa_escalada_destinos(coalesce(c.asignado_a, v_turno),
                                                     public.minutos_laborales(a.creada_en, now())) d
      join public.alarma_suscripciones s on s.activa and s.usuario_id = d.destinatario
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
    union all
    -- Fuera de horario: se repite una vez a la lista si sigue abierta N min después del primero.
    select a.id, a.creada_en, s.id, 'escalada'
      from public.alarmas a
      join public.alarma_suscripciones s on s.activa
      join public.usuarios u on u.id = s.usuario_id and u.activo
     where not v_horario and a.tipo = 'whatsapp_urgente' and a.estado = 'abierta'
       and u.id = any (v_reciben)
       and exists (select 1 from public.alarma_push p where p.alarma_id = a.id and p.suscripcion_id = s.id
                    and p.nivel = 'urgente' and p.creado_en <= now() - make_interval(mins => v_repetir))
  ), libres as (
    -- A lo más un aviso por celular cada N min: el más antiguo primero; los demás esperan su turno.
    select distinct on (d.suscripcion_id) d.*
      from destinos d
     where not exists (select 1 from public.alarma_push p
                        where p.alarma_id = d.alarma_id and p.suscripcion_id = d.suscripcion_id and p.nivel = d.nivel)
       and not exists (select 1 from public.alarma_push p
                         join public.alarmas x on x.id = p.alarma_id and x.tipo = 'whatsapp_urgente'
                        where p.suscripcion_id = d.suscripcion_id and p.creado_en > now() - make_interval(mins => v_sep))
     order by d.suscripcion_id, (d.nivel = 'urgente') desc, d.creada_en
  )
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select alarma_id, suscripcion_id, nivel from libres
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.alarmas_encolar_push()
returns integer language plpgsql security definer
set search_path = public as $$
declare v_n integer; v_w integer := 0;
begin
  begin
    perform public.wa_urgentes_sincronizar();
    v_w := public.wa_urgentes_encolar();
  exception when others then
    raise warning 'WhatsApp urgente: %', sqlerrm;  -- nunca frena los demás avisos
  end;
  begin
    v_w := v_w + public.wa_ia_vigilar();
  exception when others then
    raise warning 'WhatsApp IA: %', sqlerrm;
  end;
  insert into public.alarma_push (alarma_id, suscripcion_id, nivel)
  select a.id, s.id, a.nivel
    from public.alarmas a
    join public.alarma_suscripciones s on s.activa
    join public.usuarios u on u.id = s.usuario_id and u.activo and u.perfiles && array['gerencia', 'administrador']
   where a.estado = 'abierta'
     and a.tipo not in ('whatsapp_urgente', 'aviso_prueba', 'whatsapp_resumen',
                        'whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos')
     and a.nivel in ('urgente', 'decidir', 'escalada')
     and coalesce(a.escalada_en, a.creada_en) > now() - interval '30 minutes'
     and (a.nivel = 'urgente' or (not public.alarmas_en_silencio() and public.alarmas_suena_a(u.id)))
  on conflict (alarma_id, suscripcion_id, nivel) do nothing;
  get diagnostics v_n = row_count;
  return v_n + v_w;
end $$;


-- ── Datos ───────────────────────────────────────────────────────────────────────────────────
-- A1: los tiempos respaldados vuelven; las conversaciones que volvieron a esperar, si nadie respondió, como estaban.
insert into public.wa_tiempos (id, conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen, respondio,
                               util_en, minutos_util_laborales)
overriding system value
select id, conversacion_id, entrante_en, respondido_en, minutos_reloj, minutos_laborales, origen, respondio, util_en, minutos_util_laborales
  from public.wa_aut_respaldo_tiempos
on conflict do nothing;
update public.wa_conversaciones w set pendiente_desde = r.pendiente_antes
  from public.wa_aut_respaldo_conversaciones r
 where r.conversacion_id = w.id and w.pendiente_desde = r.pendiente_puesto;

-- Ronald a los 30: vuelve el valor anterior.
insert into public.configuracion (clave, valor, actualizado_en)
select 'whatsapp_escalar_min', valor -> 'antes_aten' -> 'escalar_min', now()
  from public.configuracion where clave = 'whatsapp_avisos' and valor -> 'antes_aten' ? 'escalar_min'
     and jsonb_typeof(valor -> 'antes_aten' -> 'escalar_min') <> 'null'
on conflict (clave) do update set valor = excluded.valor, actualizado_en = now();
update public.configuracion set valor = valor - 'antes_aten', actualizado_en = now() where clave = 'whatsapp_avisos';
delete from public.configuracion where clave in ('whatsapp_textos_automaticos', 'whatsapp_atencion_util', 'whatsapp_plazo_precio_min',
  'whatsapp_relevo_min', 'whatsapp_relevo_a', 'whatsapp_solicitudes_activo', 'whatsapp_push_bandeja', 'whatsapp_numeros_prueba',
  'whatsapp_apertura_control', 'whatsapp_apertura_antes_min', 'cotizacion_seguimiento_dias', 'whatsapp_aviso_unico');

-- Alertas de la bandeja: sin los niveles nuevos.
delete from public.wa_alertas where nivel in ('relevo', 'precio');
drop index if exists public.wa_alertas_precio;
drop index if exists public.wa_alertas_espera_nivel;
alter table public.wa_alertas drop column if exists solicitud_id;
alter table public.wa_alertas drop constraint if exists wa_alertas_conversacion_id_pendiente_desde_nivel_key;
alter table public.wa_alertas add constraint wa_alertas_conversacion_id_pendiente_desde_nivel_key unique (conversacion_id, pendiente_desde, nivel);
alter table public.wa_alertas drop constraint if exists wa_alertas_nivel_check;
alter table public.wa_alertas add constraint wa_alertas_nivel_check check (nivel in ('aviso', 'escalada', 'gerencia'));
comment on column public.wa_alertas.nivel is
  'aviso (al dueño, 15 min), escalada (sin dueño: a la encargada de turno, 1 h), gerencia (solo registros anteriores a la bandeja v3).';

-- Historial de asignaciones: el relevo queda como «pasar».
update public.wa_asignaciones set motivo = 'pasar' where motivo = 'relevo';
alter table public.wa_asignaciones drop constraint if exists wa_asignaciones_motivo_check;
alter table public.wa_asignaciones add constraint wa_asignaciones_motivo_check check (motivo in ('automatica', 'cliente', 'tomar', 'pasar'));
alter table public.wa_conversaciones drop column if exists relevo_de;

-- Tareas: se conservan; las de los tipos nuevos quedan sin tipo.
update public.tareas_comerciales set tipo = null where tipo in ('enviar_precio', 'devolver_llamada', 'reenviar_proforma');
alter table public.tareas_comerciales drop constraint if exists tareas_comerciales_tipo_check;
alter table public.tareas_comerciales add constraint tareas_comerciales_tipo_check check (tipo in ('generar_pedido', 'consulta', 'revisar_cancelado'));

-- Alarmas y tipos nuevos.
drop table if exists public.wa_controles_apertura;
delete from public.alarmas where tipo in ('whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido', 'whatsapp_apertura',
                                          'whatsapp_numero_real_prueba');
delete from public.alarma_tipos where tipo in ('whatsapp_aviso_responsable', 'whatsapp_relevo', 'whatsapp_precio_vencido', 'whatsapp_apertura',
                                               'whatsapp_numero_real_prueba');

-- ── Funciones nuevas ────────────────────────────────────────────────────────────────────────
drop function if exists public.wa_mi_turno(uuid);
drop function if exists public.wa_reglas_atencion();
drop function if exists public.wa_guardar_reglas_atencion(jsonb);
drop function if exists public.wa_embudo_comercial(date, date);
drop function if exists public.wa_tablero_casos(date, date, uuid, text);
drop function if exists public.wa_tablero_atencion(date, date);
drop function if exists public.wa_rescate_registrar(uuid, timestamptz, text, text);
drop function if exists public.wa_rescate_consultas(date);
drop function if exists public.llamada_devuelta(uuid, text);
drop function if exists public.llamada_registrar(text, text, text, uuid, uuid, uuid, text, text, boolean, timestamptz);
drop function if exists public.llamada_vence(timestamptz);
drop function if exists public.cotizacion_seguimiento_al_emitir();
drop function if exists public.cotizacion_seguimiento_por_defecto(uuid);
drop function if exists public.wa_control_apertura(timestamptz);
drop function if exists public.wa_apertura_faltas(date, timestamptz);
drop function if exists public.wa_bandeja_alarmas();
drop function if exists public.wa_push_usuario(uuid, uuid, text);
drop function if exists public.wa_hacer_relevo(uuid, timestamptz);
drop function if exists public.wa_relevo_candidata(uuid, timestamptz);
drop function if exists public.wa_solicitud_pasar(uuid, uuid, integer);
drop function if exists public.wa_solicitud_nueva(uuid, text, text);
drop function if exists public.wa_solicitud_cerrar(uuid, text, text, text, date);
drop function if exists public.wa_solicitud_pedir_dato(uuid, text);
drop function if exists public.wa_solicitud_precio_enviado(uuid, uuid, text);
drop function if exists public.wa_solicitud_exigir(uuid);
drop function if exists public.wa_solicitud_envio_fallido();
drop function if exists public.wa_solicitud_proforma();
drop function if exists public.wa_solicitud_seguir();
drop function if exists public.wa_solicitud_despues();
drop function if exists public.wa_solicitudes_descartar_no_comercial(uuid, text);
drop function if exists public.wa_solicitud_crear(uuid, text, timestamptz, uuid, jsonb, text, text, uuid, uuid, text);
drop function if exists public.wa_solicitud_texto(text);
drop function if exists public.wa_contacto_nombre(uuid);
drop function if exists public.wa_solicitud_historia(uuid, text, text, text, text);
drop function if exists public.wa_solicitud_abierta(uuid);
drop function if exists public.wa_es_automatico(text, text);
drop function if exists public.wa_es_auto_celular(text);
drop function if exists public.wa_sumar_minutos_laborales(timestamptz, integer);
drop function if exists public.wa_espera_clave(timestamptz);
drop function if exists public.wa_conf_usuarios(text);
drop function if exists public.wa_conf_int(text, integer);
drop function if exists public.wa_conf_bool(text, boolean);

-- ── Tablas nuevas ───────────────────────────────────────────────────────────────────────────
drop table if exists public.wa_avisos_enviados;
drop table if exists public.wa_rescate_resultado;
alter table if exists public.llamadas_comerciales drop column if exists solicitud_id;
drop table if exists public.wa_solicitudes_historial;
drop table if exists public.wa_solicitudes;
drop table if exists public.llamadas_comerciales;
drop table if exists public.wa_aut_respaldo_tiempos;
drop table if exists public.wa_aut_respaldo_conversaciones;
drop function if exists public.wa_solicitud_puede_ver(uuid, uuid);

-- Permisos de las funciones que vuelven (como estaban).
revoke all on function public.wa_avisos_config(), public.wa_escalada_destinos(uuid, numeric, timestamptz),
  public.wa_revisar_alertas(timestamptz), public.wa_urgentes_encolar(), public.alarmas_encolar_push(), public.alarmas_fuentes_base(boolean),
  public.wa_analisis_guardar(uuid, jsonb), public.wa_conversacion_no_comercial() from public, anon, authenticated;
grant execute on function public.wa_es_util(text, text) to public;
