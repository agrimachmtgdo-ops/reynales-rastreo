-- WhatsApp A1b: el análisis espera los adjuntos, recibe la foto para leerla y guarda lo leído y las transcripciones.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.media(tel text, id text, tipo text, mime text, momento timestamptz)
returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', tipo, 'timestamp', extract(epoch from momento)::bigint::text,
                       tipo, jsonb_build_object('id', 'media-' || id, 'mime_type', mime)),
    'entrante', 'cliente', tel, 'Prueba A1b') is not null
$$;
update public.configuracion set valor = valor || '{"activo": true, "limite_usd": 500}'::jsonb where clave = 'whatsapp_analisis';

-- Foto recién llegada: todavía no se bajó, la ráfaga espera.
select pg_temp.media('59170000201', 'a1b.f1', 'image', 'image/jpeg', now() - interval '2 minutes');
select pg_temp.media('59170000201', 'a1b.a1', 'audio', 'audio/ogg; codecs=opus', now() - interval '90 seconds');
create temp table _m as select id, tipo from public.wa_mensajes where wa_id in ('a1b.f1', 'a1b.a1');
select pg_temp.verificar((select count(*) from public.wa_mensajes where id in (select id from _m) and media_estado = 'pendiente') = 2, 'los adjuntos quedan en la cola de descarga');
select pg_temp.verificar(not exists (select 1 from public.wa_analisis_candidatas() c join public.wa_conversaciones w on w.id = c.conversacion_id
                                      where w.telefono = '59170000201'), 'con adjuntos sin bajar, el análisis espera');
update public.wa_mensajes set media_estado = 'descargado', media_ruta = conversacion_id || '/' || id || '.jpg', media_bytes = 120000 where id in (select id from _m);
select public.wa_mensaje_transcripcion((select id from _m where tipo = 'audio'), 'Necesito 3 camiones de harina para Puno el lunes', null);
select pg_temp.verificar((select transcripcion like 'Necesito 3 camiones%' from public.wa_mensajes where id = (select id from _m where tipo = 'audio')), 'se guarda la transcripción del audio');

create temp table _t as
  select e from jsonb_array_elements(public.wa_analisis_tomar(10)) e where e -> 'contacto' ->> 'prefijo_telefono' = '591 (Bolivia)'
     and exists (select 1 from jsonb_array_elements(e -> 'mensajes') x where x ->> 'id' = (select id::text from _m where tipo = 'image'));
select pg_temp.verificar((select count(*) from _t) = 1, 'bajados los adjuntos, se analiza');
select pg_temp.verificar((select x -> 'adjunto' ->> 'mime' = 'image/jpeg' and x ->> 'ref' is not null
                            from _t, jsonb_array_elements(e -> 'mensajes') x where x ->> 'id' = (select id::text from _m where tipo = 'image')),
                         'la foto va para que la IA la vea, con su referencia');
select pg_temp.verificar((select x ->> 'transcripcion' like 'Necesito 3 camiones%'
                            from _t, jsonb_array_elements(e -> 'mensajes') x where x ->> 'id' = (select id::text from _m where tipo = 'audio')),
                         'el audio va con su transcripción');
select public.wa_analisis_guardar((select (e ->> 'analisis_id')::uuid from _t), jsonb_build_object(
  'resumen', 'Pide 3 camiones de harina para Puno el lunes y envía foto de su depósito.', 'intencion', 'pedido', 'requiere_respuesta', true,
  'confianza', 0.9, 'tokens_entrada', 3000, 'tokens_salida', 200,
  'adjuntos', jsonb_build_array(jsonb_build_object('id', (select id from _m where tipo = 'image'), 'lectura', 'Foto de un depósito con sacos de 50 kg apilados.'))
)) \g /dev/null
select pg_temp.verificar((select media_lectura like 'Foto de un depósito%' from public.wa_mensajes where id = (select id from _m where tipo = 'image')),
                         'lo que la IA leyó de la foto queda en el mensaje');

-- Si llega otro mensaje, la foto ya leída va como texto (no se vuelve a mandar).
insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, momento)
select conversacion_id, 'a1b.t2', 'entrante', 'cliente', 'text', '¿Me confirma?', now() - interval '30 seconds' from public.wa_mensajes where id = (select id from _m where tipo = 'image');
update public.wa_conversaciones set ultimo_entrante_en = now() - interval '30 seconds' where telefono = '59170000201';
create temp table _t2 as
  select e from jsonb_array_elements(public.wa_analisis_tomar(10)) e
   where exists (select 1 from jsonb_array_elements(e -> 'mensajes') x where x ->> 'id' = (select id::text from _m where tipo = 'image'));
select pg_temp.verificar((select x ->> 'contenido_leido' like 'Foto de un depósito%' and x -> 'adjunto' is null
                            from _t2, jsonb_array_elements(e -> 'mensajes') x where x ->> 'id' = (select id::text from _m where tipo = 'image')),
                         'la foto ya leída va como texto y no se manda de nuevo');

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_mensaje_transcripcion(uuid, text, text)', 'execute'), 'el panel no escribe transcripciones');
