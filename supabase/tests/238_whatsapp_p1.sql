-- WhatsApp P1: cierres del cliente, «No requiere respuesta», sin clasificar no escala, asignación y escalada real.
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
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz, tipo text default 'text')
returns void language sql as $$
  select public.wa_guardar_mensaje(
    case when tipo = 'text' then jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                                                    'text', jsonb_build_object('body', texto))
         else jsonb_build_object('id', id, 'type', tipo, 'timestamp', extract(epoch from momento)::bigint::text,
                                 tipo, jsonb_build_object('id', 'media-' || id, 'mime_type', 'image/jpeg')) end,
    dir, origen, tel, 'Prueba P1') is not null
$$;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset

-- 1.1 Qué es un cierre corto.
select pg_temp.verificar(public.wa_es_cierre('text', 'Ya srta hisabel'), '«Ya srta hisabel» es cierre');
select pg_temp.verificar(public.wa_es_cierre('text', 'Muchas gracias'), '«Muchas gracias» es cierre');
select pg_temp.verificar(public.wa_es_cierre('text', 'A usted'), '«A usted» es cierre');
select pg_temp.verificar(public.wa_es_cierre('text', 'Sisi'), '«Sisi» es cierre');
select pg_temp.verificar(public.wa_es_cierre('text', '👍🙏'), 'solo emoji es cierre');
select pg_temp.verificar(public.wa_es_cierre('sticker', null), 'un sticker es cierre');
select pg_temp.verificar(not public.wa_es_cierre('text', 'Gracias, ¿y el precio a Puno?'), 'con pregunta no es cierre');
select pg_temp.verificar(not public.wa_es_cierre('text', 'ok pero necesito 3 camiones el lunes'), 'más de 4 palabras no es cierre');
select pg_temp.verificar(not public.wa_es_cierre('text', 'Don Wilber Martinez'), 'un nombre no es cierre');
select pg_temp.verificar(not public.wa_es_cierre('image', null), 'una foto no es cierre');

-- El cierre corto después de nuestra respuesta no abre espera; una consulta nueva sí.
select pg_temp.msg('59170000001', 'p1.a1', 'entrante', 'cliente', 'Hola, quiero precio', now() - interval '20 minutes');
select pg_temp.msg('59170000001', 'p1.a2', 'saliente', 'celular', 'Buenos días, el precio es 480 Bs por quintal', now() - interval '10 minutes');
select pg_temp.msg('59170000001', 'p1.a3', 'entrante', 'cliente', 'Muchas gracias', now() - interval '9 minutes');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where telefono = '59170000001'),
                         'el «Muchas gracias» no abre espera');
select pg_temp.msg('59170000001', 'p1.a4', 'entrante', 'cliente', '¿Y puesto en Puno?', now() - interval '8 minutes');
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170000001'),
                         'una pregunta nueva sí abre espera');
-- Cierre que llega más de 60 min después de nuestra respuesta: abre espera (puede ser otra conversación).
select pg_temp.msg('59170000002', 'p1.b1', 'entrante', 'cliente', 'Hola', now() - interval '3 hours');
select pg_temp.msg('59170000002', 'p1.b2', 'saliente', 'celular', 'Buenas tardes, ¿en qué le ayudamos?', now() - interval '170 minutes');
select pg_temp.msg('59170000002', 'p1.b3', 'entrante', 'cliente', 'ok', now() - interval '5 minutes');
select pg_temp.verificar((select pendiente_desde is not null from public.wa_conversaciones where telefono = '59170000002'),
                         'un «ok» mucho después sí abre espera');

-- 1.2 «No requiere respuesta».
create temp table _c as select id from public.wa_conversaciones where telefono = '59170000002';
grant select on _c to authenticated;
update public.wa_conversaciones set tipo_contacto = 'cliente', asignado_a = :'isa' where id = (select id from _c);
insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
select id, 'aviso', pendiente_desde, :'isa' from public.wa_conversaciones where id = (select id from _c);
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.wa_no_requiere_respuesta((select id from _c), 'otro', null);
  raise exception 'FALLÓ: «otro» sin texto';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - «Otro motivo» pide texto';
end $$;
select public.wa_no_requiere_respuesta((select id from _c), 'cerro', null) \g /dev/null
reset role;
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = (select id from _c)), 'quita la espera');
select pg_temp.verificar((select motivo = 'cerro' and usuario = :'isa' from public.wa_sin_respuesta where conversacion_id = (select id from _c)),
                         'queda quién y por qué');
select pg_temp.verificar(exists (select 1 from public.wa_notas where conversacion_id = (select id from _c) and texto like 'No requiere respuesta: el cliente cerró%'),
                         'y una nota interna en la conversación');
select pg_temp.verificar(not exists (select 1 from public.wa_alertas where conversacion_id = (select id from _c) and resuelta_en is null),
                         'las alertas se cierran');
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  perform public.wa_no_requiere_respuesta((select id from _c), 'cerro', null);
  raise exception 'FALLÓ: dos veces';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - si ya no espera, avisa';
end $$;
reset role;
set role anon;
do $$ begin
  perform public.wa_no_requiere_respuesta((select id from public.wa_conversaciones limit 1), 'cerro', null);
  raise exception 'FALLÓ: anon marcó';
exception when insufficient_privilege then raise notice 'ok - anon no puede';
end $$;
reset role;

-- 1.3 y 1.6 Alertas (lunes 15:00 en La Paz; la espera empezó a las 13:00).
create temp table _hora as select timestamptz '2026-12-07 15:00-04' as ahora, timestamptz '2026-12-07 13:00-04' as desde;
delete from public.feriados where fecha = date '2026-12-07';
select pg_temp.msg('59170000003', 'p1.c1', 'entrante', 'cliente', 'Necesito cotización', (select desde from _hora));
select pg_temp.msg('59170000004', 'p1.d1', 'entrante', 'cliente', 'Consulta de precio', (select desde from _hora));
update public.wa_conversaciones set asignado_a = null, tipo_contacto = null where telefono = '59170000003';
update public.wa_conversaciones set asignado_a = null, tipo_contacto = 'cliente' where telefono = '59170000004';
select public.wa_revisar_alertas((select ahora from _hora)) \g /dev/null
select pg_temp.verificar((select asignado_a is not null from public.wa_conversaciones where telefono = '59170000003'),
                         'la pendiente sin responsable se asigna a quien está de turno');
select pg_temp.verificar(exists (select 1 from public.wa_alertas a join public.wa_conversaciones w on w.id = a.conversacion_id
                                   where w.telefono = '59170000003' and a.nivel = 'aviso'), 'sin clasificar recibe aviso');
select pg_temp.verificar(not exists (select 1 from public.wa_alertas a join public.wa_conversaciones w on w.id = a.conversacion_id
                                       where w.telefono = '59170000003' and a.nivel = 'escalada'), 'sin clasificar no escala');
select pg_temp.verificar(exists (select 1 from public.wa_alertas a join public.wa_conversaciones w on w.id = a.conversacion_id
                                   where w.telefono = '59170000004' and a.nivel = 'escalada'), 'un cliente sí escala');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) f join public.wa_conversaciones w on w.id::text = f.ref_id
                                       where f.tipo = 'whatsapp_escalada' and w.telefono = '59170000003'),
                         'el centro de alarmas no sube lo sin clasificar');

-- 1.5 La bandeja recibe a quién se escaló de verdad.
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select e.escalada_a is not null and e.escalada_en is not null from public.wa_esperas() e
                            join public.wa_conversaciones w on w.id = e.conversacion_id where w.telefono = '59170000004'),
                         'wa_esperas trae la escalada real');
select pg_temp.verificar((select e.escalada_a is null from public.wa_esperas() e
                            join public.wa_conversaciones w on w.id = e.conversacion_id where w.telefono = '59170000003'),
                         'sin escalada, sin nombre');
reset role;

-- 1.7 Respuesta automática (proforma aceptada): cierra la espera, pero no cuenta en los tiempos.
create temp table _d as select id from public.wa_conversaciones where telefono = '59170000004';
create temp table _n as select count(*) n from public.wa_tiempos where conversacion_id = (select id from _d);
select public.wa_registrar_envio((select id from _d), 'wamid.P1AUTO', 'text', 'Gracias, recibimos su aceptación de la proforma N.º 1/26.', null, null, true) \g /dev/null
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = (select id from _d)), 'la respuesta automática cierra la espera');
select pg_temp.verificar((select count(*) from public.wa_tiempos where conversacion_id = (select id from _d)) = (select n from _n),
                         'y no entra en los tiempos');
select pg_temp.verificar((select fuera_horario_en is null from public.wa_conversaciones where id = (select id from _d)),
                         'y no se confunde con el mensaje fuera de horario');

-- Próxima apertura: fecha futura o nula (abierto).
select pg_temp.verificar(public.wa_proxima_apertura() is null or public.wa_proxima_apertura() > now(), 'próxima apertura coherente');
