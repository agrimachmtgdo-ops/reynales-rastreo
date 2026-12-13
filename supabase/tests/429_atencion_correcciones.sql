-- Atención comercial · correcciones a los PR 378 y 379 (20271011000100): C1 urgente atascado, C2 interruptores combinados,
-- C3 tipo de contacto del mismo análisis, C4 envío fallido, C5 alarma A5 solo a administración, C6 permiso interno.
-- Refuerzos: A11 con horario de las 8:00 (7:44 no revisa, 7:45 sí) y prueba 23 (un fallido directo no crea otra tarea).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz default now()) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    dir, origen, tel, case when dir = 'entrante' then 'Prueba 429' end)
$$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', case when usuario is null then '{}'
                    else json_build_object('sub', usuario, 'role', 'authenticated')::text end, false)
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$ select id from public.wa_conversaciones where telefono = tel $$;
create function pg_temp.analisis(c uuid, desde timestamptz) returns uuid language sql as $$
  insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado) values (c, desde, now(), 'pendiente') returning id
$$;
create function pg_temp.guardar(a uuid, intencion text, tipo text default null, confianza numeric default 0.9) returns void language sql as $$
  select public.wa_analisis_guardar(a, jsonb_build_object('resumen', 'Prueba 429', 'intencion', intencion, 'requiere_respuesta', true,
                                                          'confianza', confianza, 'tipo_sugerido', tipo, 'datos', '{}'::jsonb))
$$;
select set_config('request.jwt.claims', '{}', false) \g /dev/null

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_push_bandeja', 'whatsapp_aviso_unico', 'whatsapp_apertura_control',
                 'whatsapp_apertura_antes_min', 'whatsapp_analisis', 'whatsapp_escalar_a', 'whatsapp_solicitudes_activo');
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","24:00"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';
insert into public.configuracion (clave, valor) values ('whatsapp_solicitudes_activo', 'true')
on conflict (clave) do update set valor = 'true';

insert into auth.users (email, raw_user_meta_data) values ('isa429@reynales.test', '{"nombre": "Isabel 429"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ger429@reynales.test', '{"nombre": "Gerencia 429"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('adm429@reynales.test', '{"nombre": "Administración 429"}') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'isa';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.alarma_suscripciones (usuario_id, endpoint, p256dh, auth)
select u, 'https://push.prueba/429/' || u, repeat('p', 30), repeat('a', 16) from unnest(array[:'isa', :'ger', :'adm']::uuid[]) u;
select s.id as sisa from public.alarma_suscripciones s where s.usuario_id = :'isa' \gset

-- ── C1 · Un urgente que la bandeja ya avisó no traba los demás urgentes del mismo celular ────────────────
update public.configuracion set valor = 'true' where clave in ('whatsapp_aviso_unico', 'whatsapp_push_bandeja');
select pg_temp.msg('59170429001', '429.1a', 'entrante', 'cliente', 'Mi camión no llega, urgente', now() - interval '20 minutes');
select pg_temp.msg('59170429002', '429.2a', 'entrante', 'cliente', 'Reclamo por el último envío', now() - interval '5 minutes');
select pg_temp.conv('59170429001') as cx \gset
select pg_temp.conv('59170429002') as cy \gset
update public.wa_conversaciones set asignado_a = :'isa', tipo_contacto = 'cliente' where id in (:'cx', :'cy');
select pendiente_desde as px from public.wa_conversaciones where id = :'cx' \gset
select pendiente_desde as py from public.wa_conversaciones where id = :'cy' \gset
-- La bandeja ya avisó a Isabel por la espera de X (nivel «aviso»).
insert into public.wa_avisos_enviados (conversacion_id, espera, nivel, usuario_id)
values (:'cx', public.wa_espera_clave(:'px'), 'aviso', :'isa');
-- Después se marcan urgentes las dos (X primero).
insert into public.alarmas (tipo, ref_id, nivel, area, titulo, creada_en, datos)
values ('whatsapp_urgente', :'cx', 'urgente', 'comercial', 'Urgente X 429', now() - interval '3 minutes', jsonb_build_object('pendiente_desde', :'px')),
       ('whatsapp_urgente', :'cy', 'urgente', 'comercial', 'Urgente Y 429', now() - interval '1 minute', jsonb_build_object('pendiente_desde', :'py'));
select public.wa_urgentes_encolar() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.alarma_push p join public.alarmas a on a.id = p.alarma_id
                                  where a.tipo = 'whatsapp_urgente' and a.ref_id = :'cy' and p.suscripcion_id = :'sisa')
                         and not exists (select 1 from public.alarma_push p join public.alarmas a on a.id = p.alarma_id
                                          where a.tipo = 'whatsapp_urgente' and a.ref_id = :'cx' and p.suscripcion_id = :'sisa'),
                         'C1 · el urgente que la bandeja ya avisó no se repite y el otro urgente del mismo celular suena');

-- ── C2 · Bandeja apagada y aviso único encendido: la escalada vuelve a sonar a gerencia ───────────────
update public.configuracion set valor = 'false' where clave = 'whatsapp_push_bandeja';
insert into public.alarmas (tipo, ref_id, nivel, area, titulo)
values ('whatsapp_escalada', :'cx', 'urgente', 'comercial', 'Escalada 429') returning id as esc \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                  where p.alarma_id = :'esc' and s.usuario_id = :'ger'),
                         'C2 · con los avisos de la bandeja apagados, la escalada llega a gerencia');
-- Con la bandeja encendida, la escalada general sigue excluida (la manda la bandeja).
delete from public.alarma_push where alarma_id = :'esc';
update public.configuracion set valor = 'true' where clave = 'whatsapp_push_bandeja';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                      where p.alarma_id = :'esc' and s.usuario_id = :'ger'),
                         'C2 · con la bandeja encendida y aviso único, la escalada general no se duplica');

-- ── C5 · Número real en el cliente de prueba: solo a administración ────────────────────────────
insert into public.alarmas (tipo, ref_id, nivel, area, titulo)
values ('whatsapp_numero_real_prueba', :'cy', 'urgente', 'administracion', 'Número real 429') returning id as a5 \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                  where p.alarma_id = :'a5' and s.usuario_id = :'adm')
                         and not exists (select 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                          where p.alarma_id = :'a5' and s.usuario_id in (:'ger', :'isa')),
                         'C5 · la alarma del número real en el cliente de prueba suena solo a administración');

-- ── C3 · Si el mismo análisis la marca proveedor, no se crea la solicitud ───────────────────────
update public.configuracion set valor = coalesce(valor, '{}'::jsonb) || '{"solo_sugerir_hasta": "2000-01-01", "tipo_confianza": 0.5}'
 where clave = 'whatsapp_analisis';
insert into public.configuracion (clave, valor) select 'whatsapp_analisis', '{"solo_sugerir_hasta": "2000-01-01", "tipo_confianza": 0.5}'
 where not exists (select 1 from public.configuracion where clave = 'whatsapp_analisis');
select pg_temp.msg('59170429003', '429.3a', 'entrante', 'cliente', 'Les ofrezco bolsas de polipropileno, ¿a qué precio compran?', now() - interval '2 minutes');
select pg_temp.conv('59170429003') as c3 \gset
select pg_temp.analisis(:'c3', now() - interval '2 minutes') as an3 \gset
select pg_temp.guardar(:'an3', 'cotizar', 'proveedor', 0.95);
select pg_temp.verificar((select tipo_contacto = 'proveedor' from public.wa_conversaciones where id = :'c3')
                         and not exists (select 1 from public.wa_solicitudes where conversacion_id = :'c3'),
                         'C3 · el análisis que marca proveedor no deja una solicitud comercial');

-- ── C4 · Envío fallido: solo reabre «precio enviado», con plazo nuevo y alerta de precio nueva ─────────
select id as cot from public.cotizaciones order by creado_en limit 1 \gset
delete from public.tareas_comerciales where cotizacion_id = :'cot' and tipo = 'reenviar_proforma';
select pg_temp.msg('59170429004', '429.4a', 'entrante', 'cliente', 'Mándenme la proforma de 30 t de harina', now() - interval '30 minutes');
select pg_temp.conv('59170429004') as c4 \gset
update public.wa_conversaciones set asignado_a = :'isa', tipo_contacto = 'prospecto' where id = :'c4';
select pg_temp.analisis(:'c4', now() - interval '30 minutes') as an4 \gset
select pg_temp.guardar(:'an4', 'cotizar');
select id as s4 from public.wa_solicitudes where conversacion_id = :'c4' and intencion = 'precio' \gset
insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario, solicitud_id)
select :'c4', 'precio', abierta_en, :'isa', id from public.wa_solicitudes where id = :'s4';
select pg_temp.msg('59170429004', 'wamid.429P', 'saliente', 'panel', 'Proforma (PDF)', now() - interval '2 minutes');
update public.wa_mensajes set estado = 'enviado' where wa_id = 'wamid.429P';
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', 'Prueba 429', '59170429004', :'c4', 'interactivo', 'wamid.429P', :'isa');
update public.wa_solicitudes set motivo_cierre = 'nota vieja' where id = :'s4';
update public.wa_mensajes set estado = 'fallido', error = '131026 · Prueba 429' where wa_id = 'wamid.429P';
select pg_temp.verificar((select estado = 'abierta' and motivo_cierre is null and precio_enviado_en is null and vence_precio > now()
                            from public.wa_solicitudes where id = :'s4')
                         and not exists (select 1 from public.wa_alertas where solicitud_id = :'s4' and nivel = 'precio' and resuelta_en is null),
                         'C4 · «precio enviado» se reabre con plazo nuevo, sin motivo de cierre y con la alerta de precio anterior resuelta');
insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario, solicitud_id)
values (:'c4', 'precio', now(), :'isa', :'s4');
select pg_temp.verificar((select count(*) = 2 from public.wa_alertas where solicitud_id = :'s4' and nivel = 'precio'),
                         'C4 · la solicitud reabierta admite una alerta de precio nueva');
-- Prueba 23 (refuerzo): otro envío de la misma proforma que pasa directo a fallido no crea otra tarea.
select pg_temp.msg('59170429004', 'wamid.429Q', 'saliente', 'panel', 'Proforma (PDF) otra vez', now() - interval '1 minute');
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', 'Prueba 429', '59170429004', :'c4', 'interactivo', 'wamid.429Q', :'isa');
update public.wa_mensajes set estado = 'fallido', error = '131026 · Directo' where wa_id = 'wamid.429Q';
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cotizacion_id = :'cot' and tipo = 'reenviar_proforma' and estado = 'pendiente')
                         and (select count(*) = 1 from public.wa_solicitudes where conversacion_id = :'c4'),
                         '23 · un segundo fallido directo (sin pasar por enviado) no crea otra tarea ni otra solicitud');
-- Una perdida no se reabre.
select pg_temp.msg('59170429005', '429.5a', 'entrante', 'cliente', 'Precio de harina integral', now() - interval '30 minutes');
select pg_temp.conv('59170429005') as c5 \gset
update public.wa_conversaciones set asignado_a = :'isa', tipo_contacto = 'prospecto' where id = :'c5';
select pg_temp.analisis(:'c5', now() - interval '30 minutes') as an5 \gset
select pg_temp.guardar(:'an5', 'cotizar');
select id as s5 from public.wa_solicitudes where conversacion_id = :'c5' and intencion = 'precio' \gset
select pg_temp.msg('59170429005', 'wamid.429R', 'saliente', 'panel', 'Proforma (PDF)', now() - interval '2 minutes');
update public.wa_mensajes set estado = 'enviado' where wa_id = 'wamid.429R';
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', 'Prueba 429', '59170429005', :'c5', 'interactivo', 'wamid.429R', :'isa');
update public.wa_solicitudes set estado = 'perdida', motivo_cierre = 'precio', cerrada_en = now() where id = :'s5';
update public.wa_mensajes set estado = 'fallido', error = '131026 · Perdida' where wa_id = 'wamid.429R';
select pg_temp.verificar((select estado = 'perdida' and motivo_cierre = 'precio' from public.wa_solicitudes where id = :'s5')
                         and exists (select 1 from public.wa_solicitudes_historial where solicitud_id = :'s5' and accion = 'envio_fallido'),
                         'C4 · una solicitud perdida no se reabre por un envío fallido (queda en el historial)');

-- ── A11 (refuerzo) · Horario desde las 8:00: a las 7:44 no revisa, a las 7:45 sí ──────────────────
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["08:00","18:00"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';
update public.configuracion set valor = 'true' where clave = 'whatsapp_apertura_control';
insert into public.configuracion (clave, valor) values ('whatsapp_apertura_antes_min', '15')
on conflict (clave) do update set valor = '15';
select min(d)::date as dia from generate_series(current_date + 1, current_date + 20, interval '1 day') d
 where exists (select 1 from public.wa_tramos_horario(d::date, d::date)) \gset
delete from public.wa_controles_apertura where fecha = :'dia';
select pg_temp.verificar(public.wa_control_apertura((:'dia'::date + time '07:44') at time zone 'America/La_Paz') = 0
                         and not exists (select 1 from public.wa_controles_apertura where fecha = :'dia'),
                         'A11 · con el horario de las 8:00, a las 7:44 todavía no revisa');
select public.wa_control_apertura((:'dia'::date + time '07:45') at time zone 'America/La_Paz') \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_controles_apertura where fecha = :'dia'),
                         'A11 · a las 7:45 (15 min antes) revisa');

-- ── C6 · Permiso ───────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_solicitud_exigir(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_solicitud_exigir(uuid)', 'execute')
                         and has_function_privilege('authenticated', 'public.wa_solicitud_pasar(uuid, uuid, integer)', 'execute'),
                         'C6 · wa_solicitud_exigir es interna; las funciones del panel siguen disponibles');

-- ── C8 · Cada cifra del embudo abre una lista del mismo largo ───────────────────────────────
select pg_temp.msg('59170429801', '429.C8', 'entrante', 'cliente', 'Prueba del embudo', now() - interval '2 hours');
insert into public.wa_solicitudes (conversacion_id, intencion, datos, pais, estado, abierta_en, vence_respuesta, precio_enviado_en, fecha_postergada, motivo_cierre)
select pg_temp.conv('59170429801'), 'precio', jsonb_build_object('producto', v.prod), v.pais, v.estado, now() - interval '90 minutes',
       now() - interval '75 minutes', case when v.precio then now() - interval '60 minutes' end,
       case when v.estado = 'postergada' then current_date + 7 end, case when v.estado = 'perdida' then 'precio_alto' end
  from (values ('Harina 429', 'PE', 'pedido', true), ('Harina 429', 'PE', 'pedido', true), ('Harina 429', 'PE', 'precio_enviado', true),
               ('Harina 429', 'BO', 'precio_enviado', true), ('Harina 429', 'PE', 'perdida', false), (' ', null, 'postergada', false)) v(prod, pais, estado, precio);
select pg_temp.como(:'adm');
create temp table embudo429 as select * from public.wa_embudo_comercial(current_date - 1, current_date);
create temp table casos429 as
select v.cifra, coalesce(nullif(btrim(c.producto), ''), 'Sin producto') as prod, coalesce(nullif(btrim(c.pais), ''), 'Sin país') as pa
  from (values ('todas'), ('precio_enviado'), ('pedido'), ('perdidas'), ('postergadas'), ('abiertas')) v(cifra),
       lateral public.wa_tablero_casos(current_date - 1, current_date, null, v.cifra) c;
select pg_temp.como(null);
select pg_temp.verificar((select cotizacion_enviada = 3 from embudo429 where producto = 'Harina 429' and pais = 'PE')
                         and (select count(*) = 3 from casos429 where cifra = 'precio_enviado' and prod = 'Harina 429' and pa = 'PE'),
                         'C8 · «Precio enviado» cuenta y lista con el mismo criterio (incluye las que ya pasaron a pedido) y por país');
select pg_temp.verificar(not exists (
  select 1 from embudo429 e, (values ('todas'), ('precio_enviado'), ('pedido'), ('perdidas'), ('postergadas'), ('abiertas')) v(cifra)
   where (select count(*) from casos429 c where c.cifra = v.cifra and c.prod = e.producto and c.pa = e.pais)
         <> case v.cifra when 'todas' then e.solicitudes when 'precio_enviado' then e.cotizacion_enviada when 'pedido' then e.pedido
                         when 'perdidas' then e.perdida when 'postergadas' then e.postergada else e.abiertas end),
  'C8 · cada cifra del embudo (producto y país) tiene una lista del mismo largo');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.wa_tablero_casos(date, date, uuid, text)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_tablero_casos(date, date, uuid, text)', 'execute'),
                         'C8 · wa_tablero_casos sigue disponible para el panel y cerrada para anon');

-- ── Limpieza ────────────────────────────────────────────────────────────────────────────────
create temp table convs as select id from public.wa_conversaciones where telefono like '59170429%';
delete from public.alarmas where id in (select alarma_id from public.wa_controles_apertura where fecha = :'dia');
delete from public.wa_controles_apertura where fecha = :'dia';
delete from public.alarmas where tipo like 'whatsapp%' and (ref_id in (select id::text from convs) or datos ->> 'conversacion_id' in (select id::text from convs)
                                                            or ref_id in (select id::text from public.wa_solicitudes where conversacion_id in (select id from convs)));
delete from public.cotizacion_envios_wa where wa_id like 'wamid.429%';
delete from public.tareas_comerciales where conversacion_id in (select id from convs) or (cotizacion_id = :'cot' and tipo = 'reenviar_proforma');
delete from public.wa_alertas where conversacion_id in (select id from convs);
delete from public.wa_analisis where conversacion_id in (select id from convs);
delete from public.prospectos where conversacion_id in (select id from convs);
delete from public.wa_conversaciones where id in (select id from convs);
delete from public.alarma_suscripciones where endpoint like 'https://push.prueba/429/%';
delete from public.configuracion where clave in ('whatsapp_apertura_antes_min', 'whatsapp_solicitudes_activo', 'whatsapp_analisis')
   and clave not in (select clave from conf_antes);
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id in (:'isa', :'ger', :'adm');
