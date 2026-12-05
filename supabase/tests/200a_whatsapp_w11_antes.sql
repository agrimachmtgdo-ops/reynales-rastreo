-- W1.1 (antes de la migración): reproduce con las funciones de W1 lo que pasó al sincronizar el historial.
\set QUIET on
create function pg_temp.ts(t text) returns text language sql as $$
  select extract(epoch from (t::timestamp at time zone 'America/La_Paz'))::bigint::text
$$;
create function pg_temp.cambio(campo text, valor jsonb) returns jsonb language sql as $$
  select jsonb_build_object('object', 'whatsapp_business_account',
    'entry', jsonb_build_array(jsonb_build_object('id', 'WABA1', 'changes',
      jsonb_build_array(jsonb_build_object('field', campo,
        'value', jsonb_build_object('messaging_product', 'whatsapp',
                   'metadata', jsonb_build_object('display_phone_number', '59163365043', 'phone_number_id', '1')) || valor)))))
$$;
-- Hilo del historial con BSUID en el contexto, una edición y el mensaje original.
select public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('history', jsonb_build_array(jsonb_build_object('threads', jsonb_build_array(
  jsonb_build_object('id', '59171111111', 'context', jsonb_build_object('wa_id', '59171111111', 'user_id', 'BO.1111'), 'messages', jsonb_build_array(
    jsonb_build_object('id', 'wamid.V1', 'from', '59171111111', 'timestamp', pg_temp.ts('2026-11-20 10:00'), 'type', 'text', 'text', jsonb_build_object('body', 'Precio?'), 'history_context', jsonb_build_object('status', 'read')),
    jsonb_build_object('id', 'wamid.V2', 'from', '59163365043', 'timestamp', pg_temp.ts('2026-11-20 10:05'), 'type', 'text', 'text', jsonb_build_object('body', 'Precio 480'), 'history_context', jsonb_build_object('status', 'read', 'from_me', true)),
    jsonb_build_object('id', 'wamid.V3', 'from', '59163365043', 'timestamp', pg_temp.ts('2026-11-20 10:06'), 'type', 'edit',
      'edit', jsonb_build_object('original_message_id', 'wamid.V2', 'message', jsonb_build_object('type', 'text', 'text', jsonb_build_object('body', 'Precio 485'))),
      'history_context', jsonb_build_object('status', 'read', 'from_me', true)))))))))) \g /dev/null
-- Adjuntos recientes que llegaron como messages / message_echoes dentro de «history» (W1 los tomó como en vivo).
select public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('messages', jsonb_build_array(
  jsonb_build_object('id', 'wamid.V4', 'from', '59172222222', 'from_user_id', 'BO.2222', 'timestamp', pg_temp.ts('2026-12-03 09:00'), 'type', 'image',
                     'image', jsonb_build_object('id', 'MEDIA4', 'mime_type', 'image/jpeg')))))) \g /dev/null
select public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('message_echoes', jsonb_build_array(
  jsonb_build_object('id', 'wamid.V5', 'from', '59163365043', 'to', '59172222222', 'to_user_id', 'BO.2222', 'timestamp', pg_temp.ts('2026-12-03 09:30'), 'type', 'document',
                     'document', jsonb_build_object('id', 'MEDIA5', 'mime_type', 'application/pdf', 'filename', 'proforma.pdf')))))) \g /dev/null
select public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('messages', jsonb_build_array(
  jsonb_build_object('id', 'wamid.V8', 'from', '59174444444', 'timestamp', pg_temp.ts('2026-12-02 11:00'), 'type', 'audio',
                     'audio', jsonb_build_object('id', 'MEDIA8', 'mime_type', 'audio/ogg')))))) \g /dev/null
-- Un cliente real en vivo, después de conectar (queda pendiente: es correcto).
select public.wa_registrar_evento(pg_temp.cambio('messages', jsonb_build_object(
  'contacts', jsonb_build_array(jsonb_build_object('wa_id', '59173333333', 'user_id', 'BO.3333', 'profile', jsonb_build_object('name', 'Cliente vivo'))),
  'messages', jsonb_build_array(jsonb_build_object('id', 'wamid.V6', 'from', '59173333333', 'from_user_id', 'BO.3333', 'timestamp', pg_temp.ts('2026-12-04 17:00'), 'type', 'text', 'text', jsonb_build_object('body', 'Hola')))))) \g /dev/null
-- Aviso de prueba de 360dialog (número ficticio).
select public.wa_registrar_evento(pg_temp.cambio('messages', jsonb_build_object(
  'messages', jsonb_build_array(jsonb_build_object('id', 'wamid.V7', 'from', '16315551234', 'timestamp', pg_temp.ts('2026-12-04 16:55'), 'type', 'text', 'text', jsonb_build_object('body', 'this is a text message')))))) \g /dev/null

-- El error de W1: espera y tiempo falsos.
do $$
begin
  if (select pendiente_desde from public.wa_conversaciones where telefono = '59174444444') is null
     or not exists (select 1 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono = '59172222222') then
    raise exception 'FALLÓ: no se reprodujo el error de W1';
  end if;
end $$;
