-- WhatsApp comercial · Paquete 1: «solo lo que de verdad espera respuesta».
--
-- Revisión con especialistas del 5-dic-2026 (https://claude.ai/artifact/8Sb2Gmc3baSdo7E8sUed9A), aprobada por
-- Ronald (paquetes 1, 2 y 3 en orden) y diseño aprobado (lienzo «WhatsApp comercial», páginas P1).
--   1.1 Un cierre corto del cliente («ya», «gracias», «ok», «sisi», 👍…) que llega hasta 60 min después de nuestra
--       respuesta no abre espera. Lista editable en configuracion 'whatsapp_frases_cierre'.
--   1.2 «No requiere respuesta»: quita la espera con un motivo, cierra las alertas y deja constancia (wa_sin_respuesta
--       y una nota interna con nombre, hora y motivo). Si el contacto vuelve a escribir, vuelve a pendientes.
--   1.3 Sin clasificar: recibe el aviso, pero no escala (ni a la persona de escalada ni al centro de alarmas).
--   1.5 wa_esperas() devuelve también a quién y cuándo se escaló de verdad (para la etiqueta de la bandeja).
--   1.6 Las pendientes sin responsable se asignan a quien está de turno (cada minuto y ahora).
--   1.7 Las respuestas automáticas (proforma aceptada, copia del contrato) cierran la espera, pero no cuentan como
--       respuesta del equipo; se borran de los tiempos las que ya se habían medido.
--   Además: wa_proxima_apertura() para el aviso «Cerrado · abre lun 8:00».
-- Reversión: supabase/revertir/20270528000100_whatsapp_p1.sql

-- ── Configuración ───────────────────────────────────────────────────────────────────────────
insert into public.configuracion (clave, valor) values
  ('whatsapp_frases_cierre', '["ya", "ya esta", "ok", "okey", "oki", "listo", "gracias", "muchas gracias", "mil gracias",
     "a usted", "a ud", "a ti", "igualmente", "de nada", "perfecto", "excelente", "entendido", "de acuerdo", "sisi",
     "si si", "ah", "ah ya", "ah ok", "aja", "claro", "vale", "bueno", "dale", "bendiciones", "saludos", "hasta luego",
     "nos vemos", "chau"]'::jsonb)
on conflict (clave) do nothing;

-- ── 1.1 ¿Es un cierre corto del cliente? ────────────────────────────────────────────────────
-- Un sticker o un mensaje sin letras ni números (solo emoji), o un texto de hasta 4 palabras, sin pregunta, que
-- contiene alguna frase de la lista («Ya srta Isabel», «Muchas gracias», «A usted»).
create or replace function public.wa_es_cierre(p_tipo text, p_texto text)
returns boolean language plpgsql stable
set search_path = public as $$
declare
  v text := ' ' || public.wa_normalizar(p_texto) || ' ';
  v_frase text;
begin
  if p_tipo = 'sticker' then return true; end if;
  if p_tipo not in ('text', 'button') then return false; end if;
  if coalesce(btrim(p_texto), '') = '' then return false; end if;
  if p_texto like '%?%' then return false; end if;
  if btrim(v) = '' then return true; end if;  -- solo emoji o signos: 👍 🙏 👌
  if array_length(regexp_split_to_array(btrim(v), ' '), 1) > 4 then return false; end if;
  for v_frase in
    select public.wa_normalizar(f) from jsonb_array_elements_text(
      coalesce((select valor from public.configuracion where clave = 'whatsapp_frases_cierre'), '[]'::jsonb)) f
  loop
    continue when v_frase = '';
    if position(' ' || v_frase || ' ' in v) > 0 then return true; end if;
  end loop;
  return false;
end $$;

-- ── Guardar mensaje: el cierre corto no abre espera (resto igual a W1.1) ────────────────────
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

-- ── 1.7 Envíos automáticos del panel ────────────────────────────────────────────────────────
-- El mensaje fuera de horario no abre ni cierra la espera (como antes). Las demás respuestas automáticas
-- (proforma aceptada, copia del contrato) cierran la espera, pero no entran en los tiempos del equipo.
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

-- Tiempos ya medidos con una respuesta automática (proforma aceptada, copia del contrato): no son del equipo.
delete from public.wa_tiempos t
 using public.wa_mensajes m
 where m.conversacion_id = t.conversacion_id and m.momento = t.respondido_en
   and m.direccion = 'saliente' and m.origen = 'panel' and m.enviado_por is null
   and (m.texto like 'Gracias, recibimos su aceptación de la proforma%' or m.texto like '📄 Contrato-%-firmado.pdf%');

-- ── 1.2 «No requiere respuesta» ─────────────────────────────────────────────────────────────
create table public.wa_sin_respuesta (
  id              uuid primary key default gen_random_uuid(),
  conversacion_id uuid not null references public.wa_conversaciones(id) on delete cascade,
  pendiente_desde timestamptz not null,
  motivo          text not null check (motivo in ('cerro', 'llamada', 'otro_numero', 'otro', 'automatico')),
  detalle         text check (detalle is null or length(detalle) <= 300),
  usuario         uuid references public.usuarios(id) on delete set null,
  creado_en       timestamptz not null default now()
);
create index wa_sin_respuesta_conversacion on public.wa_sin_respuesta (conversacion_id, creado_en desc);
comment on table public.wa_sin_respuesta is 'Esperas quitadas con «No requiere respuesta» (P1): quién, cuándo y por qué.';

create or replace function public.wa_no_requiere_respuesta(p_conversacion uuid, p_motivo text, p_detalle text default null)
returns void language plpgsql security definer
set search_path = public as $$
declare
  v_pendiente timestamptz;
  v_detalle text := nullif(btrim(coalesce(p_detalle, '')), '');
begin
  perform public.wa_exigir(p_conversacion);
  if p_motivo is null or p_motivo not in ('cerro', 'llamada', 'otro_numero', 'otro') then
    raise exception 'Elija el motivo.';
  end if;
  if p_motivo = 'otro' and v_detalle is null then raise exception 'Escriba el motivo.'; end if;
  if length(coalesce(v_detalle, '')) > 300 then raise exception 'El motivo puede tener hasta 300 caracteres.'; end if;

  select pendiente_desde into v_pendiente from public.wa_conversaciones where id = p_conversacion for update;
  if v_pendiente is null then raise exception 'Esta conversación ya no espera respuesta.'; end if;

  update public.wa_conversaciones set pendiente_desde = null, no_leidos = 0, actualizado_en = now() where id = p_conversacion;
  insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle, usuario)
  values (p_conversacion, v_pendiente, p_motivo, v_detalle, auth.uid());
  insert into public.wa_notas (conversacion_id, autor, texto)
  values (p_conversacion, auth.uid(), 'No requiere respuesta: ' ||
          case p_motivo when 'cerro' then 'el cliente cerró o solo confirmó'
                        when 'llamada' then 'se resolvió por llamada o en persona'
                        when 'otro_numero' then 'se respondió desde otro número'
                        else 'otro motivo' end
          || coalesce(' · ' || v_detalle, '') || '.');
  update public.wa_alertas set resuelta_en = now() where conversacion_id = p_conversacion and resuelta_en is null;
end $$;

-- ── 1.3 y 1.6 Alertas: sin clasificar no escala; pendientes sin responsable se asignan ──────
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
  -- P1 · 1.6: lo que espera sin responsable pasa a quien está de turno.
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada;
  end if;

  -- Lo ya respondido (o reclasificado) se resuelve solo. Una escalada de un contacto sin clasificar, también.
  update public.wa_alertas a set resuelta_en = p_ahora
   where a.resuelta_en is null
     and not exists (select 1 from public.wa_conversaciones w
                      where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                        and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto)
                        and (a.nivel = 'aviso' or w.tipo_contacto is not null));

  for v_c in
    select id, asignado_a, pendiente_desde, tipo_contacto from public.wa_conversaciones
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

    -- P1 · 1.3: sin clasificar avisa, pero no escala.
    continue when v_min < v_escalar or v_c.tipo_contacto is null;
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

-- Centro de alarmas: «WhatsApp sin respuesta» solo para contactos clasificados (resto igual a E2).
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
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
         'Recepción rechazada · ' || r.placa,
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
  -- Camión con soya en planta que no se puede aceptar sin condición.
  select 'recepcion_fuera_norma', r.id::text,
         'Recepción de soya fuera de norma · ' || r.placa,
         concat_ws(' · ', pv.nombre,
           nullif(concat_ws(', ',
             (select string_agg(replace(x, '_', ' '), ', ') from jsonb_array_elements_text(g.v -> 'sobre_maximo') x)
               || case when jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0 then ' sobre el máximo' end,
             case when r.insectos_vivos then 'insectos vivos' end,
             case when coalesce(r.olor, 'normal') <> 'normal' then 'olor ' || r.olor end), '')),
         'Camión en planta',
         '/produccion/recepciones/' || r.id, r.entrada_en, '{}'::jsonb
    from public.recepciones_planta r
    left join public.proveedores pv on pv.id = r.proveedor_id
    cross join lateral (select public.grado_recepcion(r.producto_id, public.valores_recepcion(r)) as v) g
   where r.tipo = 'soya' and r.estado = 'en_planta' and r.anulada_en is null
     and (jsonb_array_length(coalesce(g.v -> 'sobre_maximo', '[]')) > 0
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
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

-- ── 1.5 Esperas con la escalada real ────────────────────────────────────────────────────────
create or replace function public.wa_escalada_actual(p_conversacion uuid, p_pendiente timestamptz)
returns table (destinatario uuid, creado_en timestamptz)
language sql stable security definer
set search_path = public as $$
  select a.destinatario, a.creado_en from public.wa_alertas a
   where public.wa_puede_ver(p_conversacion)
     and a.conversacion_id = p_conversacion and a.pendiente_desde = p_pendiente
     and a.nivel = 'escalada' and a.resuelta_en is null
   order by a.creado_en limit 1
$$;

drop function public.wa_esperas();
create function public.wa_esperas()
returns table (conversacion_id uuid, minutos numeric, escalada_a uuid, escalada_en timestamptz)
language sql stable security invoker
set search_path = public as $$
  select w.id, public.minutos_laborales(w.pendiente_desde, now()), e.destinatario, e.creado_en
    from public.wa_conversaciones w
    left join lateral public.wa_escalada_actual(w.id, w.pendiente_desde) e on true
   where w.pendiente_desde is not null and not w.archivada
$$;

-- «Cerrado · abre lun 8:00»: la próxima apertura (nulo si ahora está abierto).
create or replace function public.wa_proxima_apertura()
returns timestamptz language plpgsql stable
set search_path = public as $$
declare
  v_horario jsonb := coalesce((select valor from public.configuracion where clave = 'whatsapp_horario'), '{}'::jsonb);
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_dia date;
  v_tramo jsonb;
  v_ini timestamptz;
  v_fin timestamptz;
begin
  for i in 0..14 loop
    v_dia := v_hoy + i;
    continue when exists (select 1 from public.feriados f where f.fecha = v_dia);
    v_tramo := v_horario -> extract(isodow from v_dia)::int::text;
    continue when v_tramo is null or jsonb_typeof(v_tramo) <> 'array' or jsonb_array_length(v_tramo) < 2;
    v_ini := (v_dia + (v_tramo ->> 0)::time) at time zone 'America/La_Paz';
    v_fin := (v_dia + (v_tramo ->> 1)::time) at time zone 'America/La_Paz';
    if now() >= v_ini and now() < v_fin then return null; end if;
    if v_ini > now() then return v_ini; end if;
  end loop;
  return null;
end $$;

-- ── Seguridad ───────────────────────────────────────────────────────────────────────────────
alter table public.wa_sin_respuesta enable row level security;
create policy wa_sin_respuesta_leer on public.wa_sin_respuesta for select to authenticated
  using (public.wa_puede_ver(conversacion_id));
revoke all on public.wa_sin_respuesta from anon;
revoke insert, update, delete, truncate on public.wa_sin_respuesta from authenticated;
grant select on public.wa_sin_respuesta to authenticated;

revoke all on function public.wa_es_cierre(text, text) from public, anon;
revoke all on function public.wa_no_requiere_respuesta(uuid, text, text) from public, anon;
revoke all on function public.wa_escalada_actual(uuid, timestamptz) from public, anon;
revoke all on function public.wa_esperas() from public, anon;
revoke all on function public.wa_proxima_apertura() from public, anon;
grant execute on function public.wa_es_cierre(text, text), public.wa_no_requiere_respuesta(uuid, text, text),
  public.wa_escalada_actual(uuid, timestamptz), public.wa_esperas(), public.wa_proxima_apertura() to authenticated;

-- ── Datos de hoy: cierres que ya abrieron espera y pendientes sin responsable ───────────────
-- Espera abierta solo por cierres cortos (todos los mensajes del cliente desde que empezó la espera lo son),
-- llegados hasta 60 min después de nuestra última respuesta anterior.
with cierres as (
  select w.id, w.pendiente_desde
    from public.wa_conversaciones w
   where w.pendiente_desde is not null and not w.archivada
     and exists (select 1 from public.wa_mensajes s
                  where s.conversacion_id = w.id and s.direccion = 'saliente' and s.origen <> 'historial'
                    and s.momento < w.pendiente_desde and s.momento >= w.pendiente_desde - interval '60 minutes')
     and not exists (select 1 from public.wa_mensajes m
                      where m.conversacion_id = w.id and m.direccion = 'entrante' and m.momento >= w.pendiente_desde
                        and m.tipo <> 'reaction' and m.edita_a is null
                        and not public.wa_es_cierre(m.tipo, m.texto))
), marcadas as (
  insert into public.wa_sin_respuesta (conversacion_id, pendiente_desde, motivo, detalle)
  select id, pendiente_desde, 'automatico', 'Cierre corto del cliente (al instalar el paquete 1)' from cierres
  returning conversacion_id
)
update public.wa_conversaciones w set pendiente_desde = null, actualizado_en = now()
  from marcadas x where w.id = x.conversacion_id;

update public.wa_alertas a set resuelta_en = now()
 where a.resuelta_en is null
   and not exists (select 1 from public.wa_conversaciones w
                    where w.id = a.conversacion_id and w.pendiente_desde = a.pendiente_desde
                      and not w.archivada and public.wa_cuenta_meta(w.tipo_contacto)
                      and (a.nivel = 'aviso' or w.tipo_contacto is not null));

do $asignar$
declare v_turno uuid := public.wa_responsable_actual(now());
begin
  if v_turno is not null then
    update public.wa_conversaciones set asignado_a = v_turno
     where pendiente_desde is not null and asignado_a is null and not archivada;
  end if;
end
$asignar$;
