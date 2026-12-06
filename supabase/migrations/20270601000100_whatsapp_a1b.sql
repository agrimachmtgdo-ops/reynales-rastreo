-- WhatsApp A1b: el análisis 24/7 lee fotos, PDF y audios (pedido de Ronald 2026-12-05 22:40 La Paz).
--   1. wa_mensajes.media_lectura: lo que la IA leyó de una foto o un PDF (una o dos oraciones con los datos).
--      wa_mensajes.transcripcion: el texto de un audio (lo escribe la función wa-analizar con el servicio de
--      transcripción, si tiene su clave). Ambos se muestran en la conversación y se usan como contexto después.
--   2. La ráfaga espera a que bajen sus adjuntos (hasta 10 min) antes de analizarse.
--   3. La descarga de adjuntos pasa de cada 5 min a cada minuto (solo corre si hay algo por bajar).
-- Reversión: supabase/revertir/20270601000100_whatsapp_a1b.sql

alter table public.wa_mensajes
  add column if not exists media_lectura text check (media_lectura is null or length(media_lectura) <= 1000),
  add column if not exists transcripcion text check (transcripcion is null or length(transcripcion) <= 4000),
  add column if not exists transcripcion_error text;
comment on column public.wa_mensajes.media_lectura is 'A1b: lo que el análisis con IA leyó de la foto o el documento.';
comment on column public.wa_mensajes.transcripcion is 'A1b: texto del audio (servicio de transcripción).';

create or replace function public.wa_analisis_candidatas()
returns table (conversacion_id uuid, desde_momento timestamptz, hasta_momento timestamptz, hasta_mensaje uuid, mensajes integer)
language sql stable security definer
set search_path = public as $$
  with cfg as (
    select greatest(now() - interval '24 hours',
                    coalesce((public.wa_analisis_config() ->> 'activado_en')::timestamptz - interval '12 hours', now() - interval '24 hours')) as desde
  ),
  conv as (
    select c.id,
           greatest((select c2.desde from cfg c2),
                    coalesce((select max(a.hasta_momento) from public.wa_analisis a
                               where a.conversacion_id = c.id and (a.estado <> 'error' or a.intentos >= 3)), '-infinity')) as analizado
      from public.wa_conversaciones c
     where c.tipo_contacto is distinct from 'interno'
       and c.ultimo_entrante_en > (select desde from cfg)
       and c.ultimo_entrante_en <= now() - interval '20 seconds'
  )
  select v.id, r.desde_momento, r.hasta_momento, r.hasta_mensaje, r.mensajes
    from conv v
    cross join lateral (
      select min(m.momento) as desde_momento, max(m.momento) as hasta_momento, count(*)::int as mensajes,
             (array_agg(m.id order by m.momento desc))[1] as hasta_mensaje,
             count(*) filter (where m.media_estado in ('pendiente', 'descargando')
                                 or (m.media_estado = 'fallido' and m.media_intentos < 5)) as media_pendiente
        from public.wa_mensajes m
       where m.conversacion_id = v.id and m.direccion = 'entrante' and m.borrado_en is null and m.momento > v.analizado
    ) r
   where r.mensajes > 0
     and (r.media_pendiente = 0 or r.hasta_momento < now() - interval '10 minutes')
$$;

create or replace function public.wa_analisis_tomar(p_limite integer default 8)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_cfg jsonb := public.wa_analisis_config();
  v_c record;
  v_id uuid;
  v_conv public.wa_conversaciones;
  v_salida jsonb := '[]'::jsonb;
  v_cliente text;
  v_prospecto jsonb;
begin
  if not coalesce((v_cfg ->> 'activo')::boolean, false) then return '[]'::jsonb; end if;
  if public.wa_analisis_gasto_mes() >= coalesce((v_cfg ->> 'limite_usd')::numeric, 50) then
    update public.configuracion
       set valor = valor || jsonb_build_object('activo', false, 'apagado_motivo', 'limite', 'apagado_en', now())
     where clave = 'whatsapp_analisis';
    return '[]'::jsonb;
  end if;
  -- Los que quedaron colgados (la función se cortó) pasan a error para reintentar.
  update public.wa_analisis set estado = 'error', error = 'Sin respuesta de la función (se reintenta).'
   where estado = 'pendiente' and creado_en < now() - interval '5 minutes';

  for v_c in select * from public.wa_analisis_candidatas() order by hasta_momento limit greatest(1, least(coalesce(p_limite, 8), 20)) loop
    -- Un error anterior de la misma ráfaga se reintenta en la misma fila.
    update public.wa_analisis a
       set estado = 'pendiente', intentos = a.intentos + 1, error = null, creado_en = now(),
           hasta_mensaje = v_c.hasta_mensaje, hasta_momento = v_c.hasta_momento, mensajes = v_c.mensajes
     where a.conversacion_id = v_c.conversacion_id and a.estado = 'error' and a.intentos < 3
       and a.desde_momento = v_c.desde_momento
    returning a.id into v_id;
    if v_id is null then
      insert into public.wa_analisis (conversacion_id, hasta_mensaje, desde_momento, hasta_momento, mensajes, fuera_horario)
      values (v_c.conversacion_id, v_c.hasta_mensaje, v_c.desde_momento, v_c.hasta_momento, v_c.mensajes,
              not public.wa_en_horario(v_c.hasta_momento))
      returning id into v_id;
    end if;

    select * into v_conv from public.wa_conversaciones where id = v_c.conversacion_id;
    select razon_social into v_cliente from public.clientes where id = v_conv.cliente_id;
    select jsonb_build_object('empresa', p.empresa, 'estado', p.estado, 'pais', p.pais) into v_prospecto
      from public.prospectos p where p.conversacion_id = v_conv.id order by p.creado_en desc limit 1;

    v_salida := v_salida || jsonb_build_array(jsonb_build_object(
      'analisis_id', v_id,
      'ahora_la_paz', to_char(now() at time zone 'America/La_Paz', 'Dy DD/MM/YYYY HH24:MI'),
      'en_horario', public.wa_en_horario(now()),
      'contacto', jsonb_build_object(
        'nombre_perfil', v_conv.nombre_perfil,
        'prefijo_telefono', case when v_conv.telefono like '591%' then '591 (Bolivia)'
                                 when v_conv.telefono like '51%' then '51 (Perú)'
                                 when v_conv.telefono like '56%' then '56 (Chile)'
                                 when v_conv.telefono like '54%' then '54 (Argentina)'
                                 when v_conv.telefono like '55%' then '55 (Brasil)'
                                 when v_conv.telefono like '595%' then '595 (Paraguay)'
                                 else left(coalesce(v_conv.telefono, ''), 3) end,
        'tipo_registrado', v_conv.tipo_contacto,
        'cliente', v_cliente,
        'prospecto', v_prospecto,
        'pedidos_activos', public.wa_pedidos_activos(v_conv.cliente_id),
        'cotizaciones_abiertas', (select count(*) from public.cotizaciones q
                                   where v_conv.cliente_id is not null and q.cliente_id = v_conv.cliente_id
                                     and q.estado in ('pendiente_aprobacion', 'enviada'))),
      'mensajes', (
        select coalesce(jsonb_agg(x.m order by x.momento), '[]'::jsonb) from (
          select m.momento, jsonb_strip_nulls(jsonb_build_object(
                   'ref', 'm' || row_number() over (order by m.momento),
                   'id', m.id,
                   'de', case when m.direccion = 'entrante' then 'contacto' else 'reynales' end,
                   'hora', to_char(m.momento at time zone 'America/La_Paz', 'Dy DD/MM HH24:MI'),
                   'tipo', m.tipo,
                   'texto', left(coalesce(m.texto, case when m.nombre_archivo is not null then '[archivo: ' || m.nombre_archivo || ']'
                                                       else '[' || m.tipo || ']' end), 800),
                   'transcripcion', left(m.transcripcion, 2000),
                   'contenido_leido', left(m.media_lectura, 1000),
                   'nuevo', m.direccion = 'entrante' and m.momento >= v_c.desde_momento,
                   -- Adjunto para que la IA lo vea (solo los nuevos, ya descargados y aún sin leer).
                   'adjunto', case when m.direccion = 'entrante' and m.momento >= v_c.desde_momento
                                     and m.media_estado = 'descargado' and m.media_ruta is not null and m.media_lectura is null
                                     and m.tipo in ('image', 'document', 'audio', 'sticker')
                                   then jsonb_build_object('ruta', m.media_ruta, 'mime', m.media_mime, 'bytes', m.media_bytes,
                                                           'nombre', m.nombre_archivo) end)) as m
            from public.wa_mensajes m
           where m.conversacion_id = v_conv.id and m.borrado_en is null and m.momento <= v_c.hasta_momento
           order by m.momento desc limit 20) x)));
    v_id := null;
  end loop;
  return v_salida;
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
    costo_usd = a.costo_usd + round((v_tin * coalesce((v_cfg ->> 'precio_entrada')::numeric, 4)
                                    + v_tout * coalesce((v_cfg ->> 'precio_salida')::numeric, 20)) / 1000000.0, 5)
   where id = p_id;
  return jsonb_build_object('prioridad', v_prioridad, 'accion', v_accion);
end $$;

-- Transcripción de un audio (o su error). Solo la función.
create or replace function public.wa_mensaje_transcripcion(p_id uuid, p_texto text, p_error text default null)
returns void language sql security definer
set search_path = public as $$
  update public.wa_mensajes
     set transcripcion = case when nullif(btrim(coalesce(p_texto, '')), '') is not null then left(btrim(p_texto), 4000) else transcripcion end,
         transcripcion_error = case when p_error is not null then left(p_error, 300) end
   where id = p_id and tipo = 'audio'
$$;

revoke all on function public.wa_mensaje_transcripcion(uuid, text, text) from public, anon, authenticated;
do $roles$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.wa_mensaje_transcripcion(uuid, text, text) to service_role;
  end if;
end
$roles$;

-- Adjuntos cada minuto (antes cada 5), para que el análisis de la ráfaga no espere.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname in ('wa-adjuntos-5-min', 'wa-adjuntos-1-min');
    perform cron.schedule(
      'wa-adjuntos-1-min',
      '* * * * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/whatsapp-media',
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 150000
        )
        where exists (select 1 from public.wa_mensajes
                       where media_estado = 'pendiente'
                          or (media_estado = 'fallido' and media_intentos < 5 and media_intento_en < now() - interval '15 minutes')
                          or (media_estado = 'descargando' and media_intento_en < now() - interval '10 minutes'));
      $job$
    );
  end if;
end
$cron$;
