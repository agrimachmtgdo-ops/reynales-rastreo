-- WhatsApp · Entrega 2 «limpieza»: horario único, reintentos del análisis con candado, sin espera para
-- contactos no comerciales y gasto real de la IA (modelo que respondió + audios).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.mensaje(tel text, ref text, hace interval, tipo text default 'text') returns uuid language plpgsql as $$
declare v uuid;
begin
  perform public.wa_guardar_mensaje(
    case when tipo = 'audio'
         then jsonb_build_object('id', ref, 'type', 'audio', 'timestamp', extract(epoch from now() - hace)::bigint::text,
                                 'audio', jsonb_build_object('id', 'media.' || ref, 'mime_type', 'audio/ogg'))
         else jsonb_build_object('id', ref, 'type', 'text', 'timestamp', extract(epoch from now() - hace)::bigint::text,
                                 'text', jsonb_build_object('body', 'Mensaje ' || ref)) end,
    'entrante', 'cliente', tel, 'Prueba 269 ' || tel);
  select w.id into v from public.wa_conversaciones w where w.telefono = tel;
  return v;
end $$;
create function pg_temp.tomado(conv uuid) returns jsonb language plpgsql as $$
declare
  v jsonb := public.wa_analisis_tomar(20);
  r jsonb;
begin
  select e into r from jsonb_array_elements(v) e
   where (e ->> 'analisis_id')::uuid in (select id from public.wa_analisis where conversacion_id = conv);
  -- Lo que se tomó de otras conversaciones no se analiza en esta prueba.
  update public.wa_analisis set estado = 'hecho'
   where estado = 'pendiente' and id in (select (e ->> 'analisis_id')::uuid from jsonb_array_elements(v) e) and conversacion_id <> conv;
  return r;
end $$;

insert into auth.users (email, raw_user_meta_data) values ('adm269@reynales.test', '{"nombre": "Admin 269"}') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_analisis', 'whatsapp_fuera_horario');
update public.configuracion set valor = valor || '{"activo": true, "limite_usd": 500, "activado_en": null}'::jsonb
 where clave = 'whatsapp_analisis';

-- ── 1. Horario único ───────────────────────────────────────────────────────────
update public.configuracion set valor = '{"1": [["08:00","12:00"],["14:00","18:00"]], "2": [["08:00","12:00"],["14:00","18:00"]],
  "3": [["08:00","12:00"],["14:00","18:00"]], "4": [["08:00","12:00"],["14:00","18:00"]],
  "5": [["08:00","12:00"],["14:00","18:00"]], "6": [["08:00","12:00"]]}'::jsonb where clave = 'whatsapp_horario';
select pg_temp.verificar(public.wa_horario_texto(null) = 'de lunes a viernes de 8:00 a 12:00 y de 14:00 a 18:00, y sábados de 8:00 a 12:00',
                         'el horario se lee en una frase');
select pg_temp.verificar(public.wa_fuera_horario_texto(null) = 'Gracias por escribir a Industrias Reynales. Atendemos de lunes a viernes de 8:00 a 12:00 y de 14:00 a 18:00, y sábados de 8:00 a 12:00 (hora de Bolivia; una hora menos en Perú). Le responderemos apenas abramos.',
                         'el mensaje fuera de horario se arma con el horario');
select pg_temp.verificar(public.wa_horario_texto('{"6": [["09:00","13:00"]], "7": [["09:00","13:00"]]}') = 'sábados y domingos de 9:00 a 13:00'
                         and public.wa_horario_texto('{"1": [["08:00","16:00"]], "3": [["08:00","16:00"]]}') = 'lunes de 8:00 a 16:00, y miércoles de 8:00 a 16:00'
                         and public.wa_horario_texto('{}') is null,
                         'agrupa solo días seguidos con el mismo horario');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \g /dev/null
select public.wa_guardar_reglas('{"1": [["07:30","16:00"]], "2": [["07:30","16:00"]]}'::jsonb, 15, 60, null, 'texto escrito a mano', false);
select pg_temp.verificar((select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario')
                         like '%Atendemos lunes y martes de 7:30 a 16:00 (hora de Bolivia%',
                         'al guardar el horario, el mensaje automático cambia solo (el texto a mano se ignora)');
select set_config('request.jwt.claims', '{}', false) \g /dev/null

-- ── 2. Reintentos ──────────────────────────────────────────────────────────────
select pg_temp.mensaje('59170269001', 'e2.a1', interval '3 minutes') as c1 \gset
select pg_temp.mensaje('59170269001', 'e2.a2', interval '2 minutes') \g /dev/null
select pg_temp.verificar(position('pg_try_advisory_xact_lock' in pg_get_functiondef('public.wa_analisis_tomar(integer)'::regprocedure)) > 0,
                         'una sola toma de mensajes a la vez (candado)');
select (pg_temp.tomado(:'c1') ->> 'analisis_id') as an1 \gset
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo', 1000000, 0, 'claude-sonnet-5-5');
select pg_temp.verificar((select costo_usd = 2 from public.wa_analisis where id = :'an1'), 'el error cobra al precio del modelo que respondió');
select pg_temp.tomado(:'c1') is not null as t2 \gset
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo');
select pg_temp.tomado(:'c1') is not null as t3 \gset
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo');
select pg_temp.verificar(:'t2'::boolean and :'t3'::boolean and (select intentos = 3 and estado = 'error' from public.wa_analisis where id = :'an1'),
                         'se reintenta solo hasta 3 veces');
select pg_temp.verificar(pg_temp.tomado(:'c1') is null, 'tras 3 fallos no se reintenta solo (no gasta sin fin)');
select pg_temp.verificar(not exists (select 1 from public.wa_analisis_candidatas() where conversacion_id = :'c1'),
                         'pero tampoco cuenta como analizado: queda «sin analizar»');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \g /dev/null
select pg_temp.verificar((select mensajes = 2 from public.wa_analisis_fallidos() where conversacion_id = :'c1'),
                         'la bandeja ve la conversación con 2 mensajes sin analizar');
select pg_temp.verificar((public.wa_analisis_estado() ->> 'sin_analizar')::int >= 1, 'Reglas cuenta lo que quedó sin analizar');
select public.wa_analisis_reintentar(:'c1');
select set_config('request.jwt.claims', '{}', false) \g /dev/null
select pg_temp.tomado(:'c1') as t4 \gset
select pg_temp.verificar((select count(*) = 2 from jsonb_array_elements(:'t4'::jsonb -> 'mensajes') m where (m ->> 'nuevo')::boolean),
                         '«Reintentar» vuelve a tomar los mensajes como nuevos');
select pg_temp.verificar(:'t4'::jsonb ->> 'horario_atencion' = 'lunes y martes de 7:30 a 16:00', 'la IA recibe el mismo horario de Reglas');
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo');
select pg_temp.tomado(:'c1') is not null \g /dev/null
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo');
select pg_temp.tomado(:'c1') is not null \g /dev/null
select public.wa_analisis_error(:'an1', 'Prueba: sin saldo');
select pg_temp.verificar(pg_temp.tomado(:'c1') is null, 'vuelve a fallar 3 veces y se detiene');
-- El contacto escribe de nuevo: entran los 3 mensajes como nuevos.
select pg_temp.mensaje('59170269001', 'e2.a3', interval '1 minute') \g /dev/null
select pg_temp.tomado(:'c1') as t5 \gset
select pg_temp.verificar((select count(*) = 3 from jsonb_array_elements(:'t5'::jsonb -> 'mensajes') m where (m ->> 'nuevo')::boolean),
                         'si el contacto vuelve a escribir, los mensajes sin analizar van como nuevos');
select (:'t5'::jsonb ->> 'analisis_id') as an2 \gset
select public.wa_analisis_guardar(:'an2', '{"resumen": "Pide precio", "intencion": "cotizar", "requiere_respuesta": true,
  "confianza": 0.9, "tokens_entrada": 1000000, "tokens_salida": 0, "modelo": "claude-haiku-5-5"}'::jsonb) \g /dev/null
select pg_temp.verificar((select costo_usd = 0.1 from public.wa_analisis where id = :'an2'), 'el análisis cobra al precio del modelo que respondió');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.wa_analisis_fallidos() where conversacion_id = :'c1'),
                         'con el análisis hecho ya no figura sin analizar');
select set_config('request.jwt.claims', '{}', false) \g /dev/null

-- ── 3. Contactos no comerciales ────────────────────────────────────────────────
select pg_temp.mensaje('59170269002', 'e2.b1', interval '40 minutes') as c2 \gset
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where id = :'c2'), 'un número nuevo espera respuesta');
update public.wa_conversaciones set tipo_contacto = 'proveedor' where id = :'c2';
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = :'c2')
                         and exists (select 1 from public.wa_sin_respuesta where conversacion_id = :'c2' and motivo = 'no_comercial'),
                         'al marcarlo proveedor su espera se cierra y queda anotado');
select pg_temp.mensaje('59170269002', 'e2.b2', interval '1 minute') \g /dev/null
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = :'c2'), 'un mensaje nuevo del proveedor no abre espera');
update public.wa_conversaciones set tipo_contacto = 'prospecto' where id = :'c2';
select pg_temp.mensaje('59170269002', 'e2.b3', interval '30 seconds') \g /dev/null
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where id = :'c2'), 'si vuelve a ser prospecto, espera como siempre');

-- ── 4. Gasto real ──────────────────────────────────────────────────────────────
select pg_temp.verificar(public.wa_ia_costo('claude-opus-5-5', 1000000, 1000000) = 24
                         and public.wa_ia_costo('claude-sonnet-5-5-20261201', 1000000, 0) = 2
                         and public.wa_ia_costo('modelo-desconocido', 1000000, 0) = 4,
                         'precio por modelo (con respaldo al de la configuración)');
select pg_temp.mensaje('59170269003', 'e2.c1', interval '1 minute', 'audio') as c3 \gset
select id as audio from public.wa_mensajes where wa_id = 'e2.c1' \gset
select public.wa_audios_gasto_mes() as audios_antes \gset
select public.wa_analisis_gasto_mes() as total_antes \gset
select public.wa_mensaje_transcripcion(:'audio', 'Necesito dos camiones', null, 0.0123, 'gpt-transcribe');
select pg_temp.verificar(public.wa_audios_gasto_mes() = :'audios_antes'::numeric + 0.0123
                         and public.wa_analisis_gasto_mes() = :'total_antes'::numeric + 0.0123,
                         'el gasto del mes suma los audios');
select public.wa_mensaje_transcripcion(:'audio', null, 'OpenAI 500: caído');
select pg_temp.verificar((select transcripcion = 'Necesito dos camiones' and transcripcion_costo_usd = 0.0123 and transcripcion_modelo = 'gpt-transcribe'
                            from public.wa_mensajes where id = :'audio'), 'un error posterior no borra la transcripción ni el costo');

-- ── Permisos ───────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_analisis_reintentar(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_analisis_fallidos()', 'execute')
                         and has_function_privilege('authenticated', 'public.wa_analisis_reintentar(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_mensaje_transcripcion(uuid, text, text, numeric, text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_analisis_error(uuid, text, integer, integer, text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_fuera_horario_sincronizar()', 'execute'),
                         'permisos: el panel solo reintenta y lee');

-- ── Limpieza ───────────────────────────────────────────────────────────────────
delete from public.wa_notas where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_sin_respuesta where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_alertas where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_analisis where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_mensajes where conversacion_id in (:'c1', :'c2', :'c3');
delete from public.wa_conversaciones where id in (:'c1', :'c2', :'c3');
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id = :'adm';
