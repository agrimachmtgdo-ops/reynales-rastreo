-- W1.1 WhatsApp: limpieza del historial, ediciones, BSUID, errores por mensaje, archivo y adjuntos.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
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
create function pg_temp.texto(id text, de text, cuando text, cuerpo text, uid text default null) returns jsonb language sql as $$
  select jsonb_strip_nulls(jsonb_build_object('id', id, 'from', de, 'from_user_id', uid, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', cuerpo)))
$$;
create function pg_temp.vivo(m jsonb) returns jsonb language sql as $$
  select pg_temp.cambio('messages', jsonb_build_object('messages', jsonb_build_array(m)))
$$;
create function pg_temp.eco(id text, para text, cuando text, cuerpo text) returns jsonb language sql as $$
  select pg_temp.cambio('smb_message_echoes', jsonb_build_object('message_echoes', jsonb_build_array(
    jsonb_build_object('id', id, 'from', '59163365043', 'to', para, 'timestamp', pg_temp.ts(cuando), 'type', 'text', 'text', jsonb_build_object('body', cuerpo)))))
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('com200@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('ger200@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
delete from public.feriados where fecha between '2027-01-04' and '2027-01-06';

-- ── Limpieza de lo guardado por W1 ──────────────────────────────────────────────────────────
select pg_temp.verificar((select count(*) = 3 from public.wa_mensajes where wa_id in ('wamid.V4', 'wamid.V5', 'wamid.V8') and origen = 'historial'), 'adjuntos del campo history pasan a historial');
select pg_temp.verificar((select count(*) = 3 from public.wa_w11_respaldo_origen), 'origen anterior respaldado');
select pg_temp.verificar((select pendiente_desde is null and no_leidos = 0 and archivada from public.wa_conversaciones where telefono = '59174444444'), 'la espera falsa se quita y la conversación queda archivada');
select pg_temp.verificar((select count(*) = 0 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono = '59172222222'), 'el tiempo falso se retira');
select pg_temp.verificar((select count(*) = 1 from public.wa_w11_respaldo_tiempos), 'el tiempo falso queda en el respaldo');
select pg_temp.verificar((select pendiente_desde = '2026-12-04 17:00 America/La_Paz'::timestamptz and no_leidos = 1 and not archivada
                            from public.wa_conversaciones where telefono = '59173333333'), 'el cliente en vivo sigue pendiente');
select pg_temp.verificar((select archivada and pendiente_desde is null from public.wa_conversaciones where telefono = '16315551234'), 'el aviso de prueba de 360dialog queda archivado');
select pg_temp.verificar((select texto = 'Precio 485' and texto_original = 'Precio 480' and editado_en is not null from public.wa_mensajes where wa_id = 'wamid.V2'), 'edición del historial aplicada al original');
select pg_temp.verificar((select edita_a = 'wamid.V2' and texto = 'Precio 485' from public.wa_mensajes where wa_id = 'wamid.V3'), 'la fila de la edición apunta al original');
select pg_temp.verificar((select bsuid from public.wa_conversaciones where telefono = '59171111111') = 'BO.1111', 'BSUID del hilo del historial');
select pg_temp.verificar((select bsuid from public.wa_conversaciones where telefono = '59172222222') = 'BO.2222', 'BSUID de los adjuntos');
select pg_temp.verificar((select bsuid from public.wa_conversaciones where telefono = '59173333333') = 'BO.3333', 'BSUID del mensaje en vivo');
select pg_temp.verificar((select count(*) = 3 from public.wa_mensajes where media_estado = 'pendiente'), 'adjuntos guardados en la cola de descarga');

-- ── Lo nuevo que llega en «history» ya no cuenta como en vivo ───────────────────────────────
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('messages', jsonb_build_array(
  jsonb_build_object('id', 'wamid.N1', 'from', '59175555555', 'timestamp', pg_temp.ts('2026-12-03 08:00'), 'type', 'image', 'image', jsonb_build_object('id', 'MEDIAN1', 'mime_type', 'image/png')))))) = 1, 'adjunto en history registrado');
select pg_temp.verificar((select origen = 'historial' and media_estado = 'pendiente' from public.wa_mensajes where wa_id = 'wamid.N1'), 'queda como historial y en la cola');
select pg_temp.verificar((select pendiente_desde is null and archivada from public.wa_conversaciones where telefono = '59175555555'), 'sin espera y archivada');
select public.wa_registrar_evento(pg_temp.cambio('history', jsonb_build_object('history', jsonb_build_array(jsonb_build_object('threads', jsonb_build_array(
  jsonb_build_object('id', '59176666666', 'messages', jsonb_build_array(
    jsonb_build_object('id', 'wamid.N2', 'from', '59176666666', 'timestamp', pg_temp.ts('2026-11-01 10:00'), 'type', 'text', 'text', jsonb_build_object('body', 'Mío'), 'history_context', jsonb_build_object('from_me', true)))))))))) \g /dev/null
select pg_temp.verificar((select direccion = 'saliente' from public.wa_mensajes where wa_id = 'wamid.N2'), 'from_me decide la dirección');

-- ── Un mensaje con error no tumba el aviso ──────────────────────────────────────────────────
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.cambio('messages', jsonb_build_object('messages', jsonb_build_array(
  pg_temp.texto('wamid.E1', '59177777777', '2027-01-04 09:00', 'malo', repeat('X', 80)),
  pg_temp.texto('wamid.E2', '59177777778', '2027-01-04 09:00', 'bueno'))))) = 1, 'el mensaje bueno entra aunque el otro falle');
select pg_temp.verificar((select count(*) = 1 from public.wa_eventos where error is not null and cuerpo -> 'mensaje_con_error' ->> 'id' = 'wamid.E1'), 'el mensaje con error queda copiado');
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.vivo(jsonb_build_object('id', 'wamid.E3', 'from', '59177777779', 'timestamp', 'TIMESTAMP', 'type', 'text', 'text', jsonb_build_object('body', 'prueba')))) = 1, 'momento no numérico: se usa la hora de llegada');

-- ── BSUID sin teléfono ──────────────────────────────────────────────────────────────────────
select pg_temp.verificar(public.wa_registrar_evento(pg_temp.vivo(jsonb_build_object('id', 'wamid.B1', 'from_user_id', 'PE.9999', 'timestamp', pg_temp.ts('2027-01-04 10:00'), 'type', 'text', 'text', jsonb_build_object('body', 'sin número')))) = 1, 'mensaje solo con BSUID');
select id as solo_bsuid from public.wa_conversaciones where bsuid = 'PE.9999' \gset
select pg_temp.verificar((select telefono is null and pendiente_desde is not null from public.wa_conversaciones where id = :'solo_bsuid'), 'conversación sin teléfono, pendiente');
select public.wa_registrar_evento(pg_temp.vivo(pg_temp.texto('wamid.B2', '51999888777', '2027-01-04 10:01', 'ya con número', 'PE.9999'))) \g /dev/null
select pg_temp.verificar((select telefono = '51999888777' from public.wa_conversaciones where id = :'solo_bsuid'), 'se completa el teléfono en la misma conversación');
select pg_temp.verificar((select count(*) = 1 from public.wa_conversaciones where bsuid = 'PE.9999' or telefono = '51999888777'), 'sin duplicar la conversación');

-- ── Ediciones y borrados en vivo ────────────────────────────────────────────────────────────
select public.wa_registrar_evento(pg_temp.vivo(pg_temp.texto('wamid.D1', '59178888888', '2027-01-04 09:00', 'Quiero 30 t'))) \g /dev/null
select public.wa_registrar_evento(pg_temp.eco('wamid.D2', '59178888888', '2027-01-04 09:10', 'Le cotizo')) \g /dev/null
select public.wa_registrar_evento(pg_temp.vivo(jsonb_build_object('id', 'wamid.D3', 'from', '59178888888', 'timestamp', pg_temp.ts('2027-01-04 09:20'), 'type', 'edit',
  'edit', jsonb_build_object('original_message_id', 'wamid.D1', 'message', jsonb_build_object('type', 'text', 'text', jsonb_build_object('body', 'Quiero 60 t')))))) \g /dev/null
select pg_temp.verificar((select texto = 'Quiero 60 t' and texto_original = 'Quiero 30 t' from public.wa_mensajes where wa_id = 'wamid.D1'), 'la edición cambia el original y guarda el texto anterior');
select pg_temp.verificar((select pendiente_desde is null and no_leidos = 0 from public.wa_conversaciones where telefono = '59178888888'), 'una edición no abre espera');
select public.wa_registrar_evento(pg_temp.vivo(jsonb_build_object('id', 'wamid.D4', 'from', '59178888888', 'timestamp', pg_temp.ts('2027-01-04 09:25'), 'type', 'revoke',
  'revoke', jsonb_build_object('original_message_id', 'wamid.D1')))) \g /dev/null
select pg_temp.verificar((select borrado_en = '2027-01-04 09:25 America/La_Paz'::timestamptz from public.wa_mensajes where wa_id = 'wamid.D1'), 'el borrado se marca en el original');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59178888888'), 'un borrado no abre espera');

-- ── 23:30 en La Paz (04:30 UTC del día siguiente) ───────────────────────────────────────────
select public.wa_registrar_evento(pg_temp.vivo(pg_temp.texto('wamid.T1', '59179999999', '2027-01-04 23:30', 'De noche'))) \g /dev/null
select pg_temp.verificar((select momento = '2027-01-05 03:30+00'::timestamptz from public.wa_mensajes where wa_id = 'wamid.T1'), 'momento guardado con la hora de La Paz');
select public.wa_registrar_evento(pg_temp.eco('wamid.T2', '59179999999', '2027-01-05 08:10', 'Buen día')) \g /dev/null
select pg_temp.verificar((select minutos_laborales = 10 and minutos_reloj = 520 from public.wa_tiempos t join public.wa_conversaciones w on w.id = t.conversacion_id where w.telefono = '59179999999'),
  '23:30 lunes → 8:10 martes = 10 min laborales, 520 de reloj');

-- ── Archivo: un mensaje nuevo desarchiva ────────────────────────────────────────────────────
select public.wa_registrar_evento(pg_temp.vivo(pg_temp.texto('wamid.A1', '59174444444', '2027-01-04 11:00', 'Hola de nuevo'))) \g /dev/null
select pg_temp.verificar((select not archivada and pendiente_desde is not null from public.wa_conversaciones where telefono = '59174444444'), 'mensaje en vivo desarchiva y queda pendiente');

-- ── Quién ve qué ────────────────────────────────────────────────────────────────────────────
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) = 0 from public.wa_conversaciones where telefono in ('59171111111', '59175555555', '16315551234')), 'el comercial no ve lo archivado sin asignar');
select pg_temp.verificar((select count(*) = 1 from public.wa_conversaciones where telefono = '59174444444'), 'el comercial ve lo desarchivado sin asignar');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) = 3 from public.wa_conversaciones where telefono in ('59171111111', '59175555555', '16315551234')), 'gerencia ve también lo archivado');
reset role;

-- ── Cola de adjuntos ────────────────────────────────────────────────────────────────────────
update public.wa_mensajes set momento = now() - interval '1 day' where wa_id in ('wamid.V4', 'wamid.V5', 'wamid.N1');
update public.wa_mensajes set momento = now() - interval '8 days' where wa_id = 'wamid.V8';
create temporary table _cola as select * from public.wa_media_pendientes(2);
select pg_temp.verificar((select count(*) = 2 from _cola), 'toma solo el límite pedido');
select pg_temp.verificar((select media_estado = 'no_disponible' from public.wa_mensajes where wa_id = 'wamid.V8'), 'más de 7 días: no disponible');
select pg_temp.verificar((select count(*) = 2 from public.wa_mensajes where media_estado = 'descargando' and media_intentos = 1), 'quedan marcados descargando');
select pg_temp.verificar((select count(*) = 1 from public.wa_media_pendientes(10)), 'la segunda vuelta no repite lo tomado');
select id as m1, conversacion_id as c1 from _cola order by id limit 1 \gset
select id as m2 from _cola order by id desc limit 1 \gset
select public.wa_media_resultado(:'m1', 'descargado', :'c1' || '/' || :'m1' || '.jpg', 1234) \g /dev/null
select public.wa_media_resultado(:'m2', 'fallido', null, null, 'Red') \g /dev/null
select pg_temp.verificar((select media_estado = 'descargado' and media_bytes = 1234 and media_error is null from public.wa_mensajes where id = :'m1'), 'descargado con ruta');
select pg_temp.verificar((select media_estado = 'fallido' and media_error = 'Red' from public.wa_mensajes where id = :'m2'), 'fallido con el motivo');
select pg_temp.verificar((select count(*) = 0 from public.wa_media_pendientes(10)), 'un fallido espera 15 minutos');
update public.wa_mensajes set media_intento_en = now() - interval '20 minutes' where id = :'m2';
select pg_temp.verificar((select count(*) = 1 from public.wa_media_pendientes(10) where id = :'m2'), 'luego se reintenta');
select pg_temp.verificar((select count(*) = 0 from public.wa_media_pendientes(10)), 'nada más en la cola');

-- Almacenamiento: lee el archivo solo quien ve la conversación.
insert into storage.objects (bucket_id, name, owner) values ('whatsapp', :'c1' || '/' || :'m1' || '.jpg', null);
update public.wa_conversaciones set asignado_a = null, archivada = true, cliente_id = null where id = :'c1';
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) = 0 from storage.objects where bucket_id = 'whatsapp'), 'el comercial no lee adjuntos de lo archivado');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) = 1 from storage.objects where bucket_id = 'whatsapp'), 'gerencia lee el adjunto');
reset role;
set role anon;
select pg_temp.verificar((select count(*) = 0 from storage.objects where bucket_id = 'whatsapp'), 'anon no lee adjuntos');
reset role;
delete from storage.objects where bucket_id = 'whatsapp';

-- Permisos: el panel no puede tomar la cola ni marcar resultados.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_media_pendientes(integer)', 'execute'), 'el panel no toma la cola');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_media_resultado(uuid, text, text, bigint, text)', 'execute'), 'el panel no marca adjuntos');
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_guardar_seguro(jsonb, text, text, text, text, text, text)', 'execute'), 'anon no guarda mensajes');

-- Para la reversión: quitar lo que no existía en W1 (conversación solo con BSUID).
delete from public.wa_conversaciones where telefono is null;
