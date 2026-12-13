-- Atención comercial (encargo v3.1) · A3, A4, A5, A11 y A13: relevo único al minuto 20, escalada a «Después pasa a»,
-- avisos solo al celular de la destinataria, un solo aviso por nivel y destinatario, y control de apertura del turno.
-- Pruebas de aceptación: 04, 13 de la Propuesta 3.0; 17 (avisos de 20 y 30 min) y 19 del Informe Comercial v3.1;
-- A11 (prueba 18 del informe), A13 (prueba 27 del informe) e interruptores.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.msg(tel text, id text, texto text, momento timestamptz) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    'entrante', 'cliente', tel, 'Prueba 427')
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$ select id from public.wa_conversaciones where telefono = tel $$;
create function pg_temp.alertas(c uuid, n text) returns bigint language sql as $$
  select count(*) from public.wa_alertas where conversacion_id = c and nivel = n
$$;
create function pg_temp.pushes(c uuid, u uuid) returns bigint language sql as $$
  select count(*) from public.alarma_push p join public.alarmas x on x.id = p.alarma_id
    join public.alarma_suscripciones s on s.id = p.suscripcion_id
   where s.usuario_id = u and (x.ref_id = c::text or x.datos ->> 'conversacion_id' = c::text)
$$;
select set_config('request.jwt.claims', '{}', false) \g /dev/null

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_relevo_a', 'whatsapp_relevo_min', 'whatsapp_escalar_a', 'whatsapp_escalar_respaldo',
                 'whatsapp_push_bandeja', 'whatsapp_aviso_unico', 'whatsapp_apertura_control', 'whatsapp_numeros_prueba');
select (now() at time zone 'America/La_Paz')::date as hoy \gset
create temp table turno_antes as select * from public.wa_turno_cambios where fecha = :'hoy';
delete from public.wa_turno_cambios where fecha = :'hoy';
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';

insert into auth.users (email, raw_user_meta_data) values ('isa427@reynales.test', '{"nombre": "Isabel 427"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ros427@reynales.test', '{"nombre": "Rosalía 427"}') returning id as ros \gset
insert into auth.users (email, raw_user_meta_data) values ('mar427@reynales.test', '{"nombre": "Sin celular 427"}') returning id as mar \gset
insert into auth.users (email, raw_user_meta_data) values ('aus427@reynales.test', '{"nombre": "Ausente 427"}') returning id as aus \gset
insert into auth.users (email, raw_user_meta_data) values ('fin427@reynales.test', '{"nombre": "Ronald 427"}') returning id as fin \gset
insert into auth.users (email, raw_user_meta_data) values ('adm427@reynales.test', '{"nombre": "Administración 427"}') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'isa', :'ros', :'mar', :'aus');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'fin';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.alarma_suscripciones (usuario_id, endpoint, p256dh, auth)
select u, 'https://push.prueba/427/' || u, repeat('p', 30), repeat('a', 16) from unnest(array[:'isa', :'ros', :'aus', :'fin', :'adm']::uuid[]) u;
insert into public.wa_ausencias (usuario_id, desde, hasta) values (:'aus', now() - interval '1 day', now() + interval '1 day');
insert into public.wa_turno_cambios (fecha, responsable, motivo) values (:'hoy', :'isa', 'Prueba 427');
update public.configuracion set valor = to_jsonb(:'fin'::text) where clave in ('whatsapp_escalar_a', 'whatsapp_escalar_respaldo');
update public.configuracion set valor = '20' where clave = 'whatsapp_relevo_min';
update public.configuracion set valor = 'true' where clave in ('whatsapp_push_bandeja', 'whatsapp_aviso_unico', 'whatsapp_apertura_control');
-- Orden del relevo: primero una sin avisos en el celular, después una ausente, después Rosalía.
update public.configuracion set valor = jsonb_build_array(:'mar', :'aus', :'ros') where clave = 'whatsapp_relevo_a';

-- ── 13 · Respaldo sin avisos en el celular o ausente ────────────────────────────────────────
select pg_temp.msg('59170427013', '427.13a', 'Buenas, necesito precio de harina para Puno', now() - interval '21 minutes');
select pg_temp.conv('59170427013') as c13 \gset
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = :'c13';
select pendiente_desde as p13 from public.wa_conversaciones where id = :'c13' \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select asignado_a = :'ros' and relevo_de = pendiente_desde and pendiente_desde = :'p13'::timestamptz
                            from public.wa_conversaciones where id = :'c13'),
                         '13 · a los 20 min se salta a la que no tiene celular y a la ausente: el relevo va a Rosalía, sin mover la hora de espera');
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c13' and nivel = 'relevo' and destinatario = :'ros' and resuelta_en is null)
                         and not exists (select 1 from public.wa_alertas where conversacion_id = :'c13' and nivel = 'aviso' and resuelta_en is null),
                         '13 · Rosalía recibe la alerta de relevo y el aviso de Isabel se resuelve');
select pg_temp.verificar((select count(*) = 1 from public.wa_asignaciones where conversacion_id = :'c13' and motivo = 'relevo' and a = :'ros'),
                         '13 · el relevo queda registrado una vez en wa_asignaciones');
select public.wa_revisar_alertas() \g /dev/null
select public.wa_revisar_alertas(now() + interval '10 minutes') \g /dev/null
select pg_temp.verificar(pg_temp.alertas(:'c13', 'relevo') = 1
                         and (select count(*) = 1 from public.wa_asignaciones where conversacion_id = :'c13' and motivo = 'relevo'),
                         '13 · un segundo ciclo no repite el relevo');
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c13' and nivel = 'escalada' and destinatario = :'fin'),
                         '17 · a los 30 min la escalada va a «Después pasa a»');

-- Sin nadie disponible para el relevo: la escalada va a «Después pasa a» ya al minuto 20.
update public.configuracion set valor = jsonb_build_array(:'mar', :'aus') where clave = 'whatsapp_relevo_a';
select pg_temp.msg('59170427014', '427.14a', 'Hola, ¿tienen aceite?', now() - interval '21 minutes');
select pg_temp.conv('59170427014') as c14 \gset
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = :'c14';
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c14' and nivel = 'escalada' and destinatario = :'fin')
                         and pg_temp.alertas(:'c14', 'relevo') = 0
                         and (select asignado_a = :'isa' from public.wa_conversaciones where id = :'c14'),
                         '13 · si no hay nadie para el relevo, la escalada va a wa_escalar_final() al minuto 20 y la dueña no cambia');
select public.wa_revisar_alertas(now() + interval '10 minutes') \g /dev/null
select pg_temp.verificar(pg_temp.alertas(:'c14', 'escalada') = 1, 'y no se duplica a los 30 min');
update public.configuracion set valor = jsonb_build_array(:'mar', :'aus', :'ros') where clave = 'whatsapp_relevo_a';

-- ── 04 · Contacto desconocido o unido al cliente de prueba ──────────────────────────────────
select pg_temp.msg('59170427004', '427.04a', 'Hola, ¿precio del afrecho?', now() - interval '21 minutes');
select pg_temp.conv('59170427004') as c04 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c04';
select public.wa_solicitud_crear(:'c04', 'precio', now() - interval '21 minutes', null, '{}', null, 'manual') \g /dev/null
select pg_temp.msg('59170427005', '427.05a', 'Hola', now() - interval '21 minutes');
select pg_temp.conv('59170427005') as c05 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c05';
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(pg_temp.alertas(:'c04', 'relevo') = 1 and (select asignado_a = :'ros' from public.wa_conversaciones where id = :'c04'),
                         '04 · el sin clasificar con una solicitud abierta recibe el relevo');
select public.wa_revisar_alertas(now() + interval '10 minutes') \g /dev/null
select pg_temp.verificar(pg_temp.alertas(:'c04', 'escalada') = 1, '04 · y la escalada');
select pg_temp.verificar(pg_temp.alertas(:'c05', 'aviso') = 1 and pg_temp.alertas(:'c05', 'relevo') = 0 and pg_temp.alertas(:'c05', 'escalada') = 0,
                         'el sin clasificar sin solicitud solo recibe el aviso (como antes)');

insert into public.clientes (razon_social, pais) values ('PRUEBA 427 WhatsApp', 'BO') returning id as cprueba \gset
insert into public.wa_conversaciones (telefono, cliente_id) values ('59170427006', :'cprueba');
select pg_temp.msg('59170427006', '427.06a', 'Buenas, soy de Molinos del Sur', now() - interval '2 minutes');
select pg_temp.msg('59170427006', '427.06b', '¿Me pasan precio?', now() - interval '1 minute');
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_numero_real_prueba' and ref_id = pg_temp.conv('59170427006')::text)
                         and (select area = 'administracion' from public.alarmas where tipo = 'whatsapp_numero_real_prueba' and ref_id = pg_temp.conv('59170427006')::text),
                         '04 · el número real en una conversación de prueba crea una sola alarma para administración');
select pg_temp.verificar((select cliente_id = :'cprueba' from public.wa_conversaciones where telefono = '59170427006'), '04 · y no se desvincula nada');
update public.configuracion set valor = '["59170427007"]' where clave = 'whatsapp_numeros_prueba';
insert into public.wa_conversaciones (telefono, cliente_id) values ('59170427007', :'cprueba');
select pg_temp.msg('59170427007', '427.07a', 'Prueba interna', now() - interval '1 minute');
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_numero_real_prueba' and ref_id = pg_temp.conv('59170427007')::text),
                         'un número de la lista de números de prueba no avisa');

-- ── A4 · A13 · Avisos al celular ────────────────────────────────────────────────────────────
select public.alarmas_sincronizar_cron() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.pushes(:'c13', :'ros') = 1 and pg_temp.pushes(:'c13', :'isa') = 0
                         and exists (select 1 from public.alarmas where tipo = 'whatsapp_relevo' and datos ->> 'conversacion_id' = :'c13'),
                         'A4 · el relevo suena solo en el celular de Rosalía, una vez');
select pg_temp.verificar(pg_temp.pushes(:'c13', :'fin') = 1
                         and (select count(*) = 1 from public.wa_avisos_enviados where conversacion_id = :'c13' and nivel = 'escalada' and usuario_id = :'fin'),
                         'A13 · la escalada suena una vez en el celular de «Después pasa a» y queda registrada');
select pg_temp.verificar(not exists (select 1 from public.alarma_push p join public.alarmas x on x.id = p.alarma_id
                                      join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                     where x.tipo = 'whatsapp_relevo' and x.datos ->> 'conversacion_id' = :'c13' and s.usuario_id = :'fin'),
                         'A4 · el relevo no va a gerencia por el encolado general');
select public.alarmas_sincronizar_cron() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select public.wa_urgentes_encolar() \g /dev/null
select pg_temp.verificar(pg_temp.pushes(:'c13', :'ros') = 1 and pg_temp.pushes(:'c13', :'fin') = 1,
                         'A13 · otra vuelta del encolado no repite ningún aviso (un solo aviso por nivel y destinatario)');
-- Precio vencido: a la responsable y a «Después pasa a».
select public.wa_solicitud_crear(:'c14', 'precio', now() - interval '3 hours', null, '{"producto": "aceite"}', null, 'manual') as s14 \gset
select public.wa_revisar_alertas() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_precio_vencido' and ref_id = :'s14')
                         and (select count(*) = 2 from public.alarma_push p join public.alarmas x on x.id = p.alarma_id
                               where x.tipo = 'whatsapp_precio_vencido' and x.ref_id = :'s14'),
                         'A4 · precio vencido: una alarma, que suena en el celular de la responsable y de «Después pasa a»');
-- A13 (prueba 27 del informe) · Espera de 30 min, marcada urgente, con la alarma de escalada activa: Ronald recibe un
-- solo aviso de nivel escalada y la administración ninguno; la fila sigue visible en el centro de alarmas.
select pg_temp.msg('59170427027', '427.27a', 'Se me cayó el camión en la frontera, necesito ayuda urgente', now() - interval '31 minutes');
select pg_temp.conv('59170427027') as c27 \gset
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = :'c27';
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, resumen, prioridad, motivo_prioridad, requiere_respuesta)
values (:'c27', now() - interval '32 minutes', now() - interval '30 minutes', 'hecho', 'Camión detenido', 'urgente', 'Problema en ruta', true);
select public.wa_revisar_alertas() \g /dev/null
select public.alarmas_sincronizar_cron() \g /dev/null
update public.alarmas set creada_en = now() - interval '31 minutes' where tipo = 'whatsapp_urgente' and ref_id = :'c27';
select public.alarmas_encolar_push() \g /dev/null
select public.alarmas_sincronizar_cron() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarma_push p join public.alarmas x on x.id = p.alarma_id
                            join public.alarma_suscripciones s on s.id = p.suscripcion_id
                           where s.usuario_id = :'fin' and p.nivel = 'escalada'
                             and (x.ref_id = :'c27' or x.datos ->> 'conversacion_id' = :'c27')),
                         'A13 · urgente y escalada a la vez: Ronald recibe un solo aviso de nivel escalada');
select pg_temp.verificar(pg_temp.pushes(:'c27', :'adm') = 0, 'A13 · la administración no recibe ninguno');
select pg_temp.verificar(exists (select 1 from public.alarmas where tipo = 'whatsapp_escalada' and ref_id = :'c27' and estado <> 'resuelta')
                         and exists (select 1 from public.alarmas where tipo = 'whatsapp_urgente' and ref_id = :'c27' and estado <> 'resuelta'),
                         'A13 · las filas siguen visibles en el centro de alarmas');

-- Interruptor whatsapp_push_bandeja: sin él, la alarma se crea pero no suena en el celular.
update public.configuracion set valor = 'false' where clave = 'whatsapp_push_bandeja';
select pg_temp.msg('59170427015', '427.15a', 'Precio de soya por favor', now() - interval '16 minutes');
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = pg_temp.conv('59170427015');
select public.wa_revisar_alertas() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.alarmas where tipo = 'whatsapp_aviso_responsable' and datos ->> 'conversacion_id' = pg_temp.conv('59170427015')::text)
                         and pg_temp.pushes(pg_temp.conv('59170427015'), :'isa') = 0,
                         'Interruptores · con whatsapp_push_bandeja en falso, el aviso queda en el centro de alarmas sin sonar');
update public.configuracion set valor = 'true' where clave = 'whatsapp_push_bandeja';
-- Al responder, las alarmas de la bandeja se cierran solas.
select public.wa_guardar_mensaje(jsonb_build_object('id', '427.13r', 'type', 'text', 'timestamp', extract(epoch from now())::bigint::text,
         'text', jsonb_build_object('body', 'El precio de la harina CPT Puno es USD 510 la tonelada.')), 'saliente', 'celular', '59170427013', null) \g /dev/null
select public.wa_revisar_alertas() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_relevo' and datos ->> 'conversacion_id' = :'c13' and estado <> 'resuelta'),
                         'A4 · la respuesta útil cierra sola la alarma del relevo');

-- ── 19 · Mensaje en el cambio de turno ──────────────────────────────────────────────────────
select pg_temp.msg('59170427019', '427.19a', 'Buenas tardes, ¿pueden cotizarme?', now() - interval '1 minute');
select pg_temp.conv('59170427019') as c19 \gset
update public.wa_conversaciones set tipo_contacto = 'prospecto' where id = :'c19';
select public.wa_revisar_alertas() \g /dev/null
select pendiente_desde as p19 from public.wa_conversaciones where id = :'c19' \gset
select pg_temp.verificar((select asignado_a = :'isa' from public.wa_conversaciones where id = :'c19'),
                         '19 · el mensaje que entra un minuto antes del cambio queda con la dueña de ese momento');
update public.wa_turno_cambios set responsable = :'ros' where fecha = :'hoy';
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select asignado_a = :'isa' and pendiente_desde = :'p19'::timestamptz from public.wa_conversaciones where id = :'c19')
                         and (select count(*) = 1 from public.wa_asignaciones where conversacion_id = :'c19'),
                         '19 · al cambiar el turno no cambia de dueña, pendiente_desde no cambia y wa_asignaciones tiene una sola fila');
select public.wa_revisar_alertas(now() + interval '21 minutes') \g /dev/null
select public.wa_revisar_alertas(now() + interval '22 minutes') \g /dev/null
select pg_temp.verificar((select asignado_a = :'ros' from public.wa_conversaciones where id = :'c19')
                         and (select count(*) = 2 and count(*) filter (where motivo = 'relevo') = 1 from public.wa_asignaciones where conversacion_id = :'c19'),
                         '19 · solo el relevo la mueve, una vez');
update public.wa_turno_cambios set responsable = :'isa' where fecha = :'hoy';

-- Interruptor del relevo: whatsapp_relevo_min = 0 lo apaga.
update public.configuracion set valor = '0' where clave = 'whatsapp_relevo_min';
select pg_temp.msg('59170427020', '427.20a', '¿Precio del maíz?', now() - interval '25 minutes');
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = pg_temp.conv('59170427020');
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(pg_temp.alertas(pg_temp.conv('59170427020'), 'relevo') = 0
                         and (select asignado_a = :'isa' from public.wa_conversaciones where telefono = '59170427020'),
                         'Interruptores · con whatsapp_relevo_min en 0 no hay relevo');
update public.configuracion set valor = '20' where clave = 'whatsapp_relevo_min';

-- ── A11 · Control de apertura del turno ─────────────────────────────────────────────────────
delete from public.wa_controles_apertura where fecha = :'hoy';
delete from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy';
update public.configuracion set valor = '[]' where clave = 'whatsapp_relevo_a';
select public.wa_control_apertura() \g /dev/null
select pg_temp.verificar((select 'Nadie disponible para el relevo' = any (faltas) and titular = :'isa' from public.wa_controles_apertura where fecha = :'hoy')
                         and exists (select 1 from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy' and estado <> 'resuelta'),
                         'A11 · sin nadie para el relevo, el control de apertura deja una alarma');
select pg_temp.verificar((select count(*) = 1 and bool_and(s.usuario_id = :'fin') from public.alarma_push p
                            join public.alarmas x on x.id = p.alarma_id join public.alarma_suscripciones s on s.id = p.suscripcion_id
                           where x.tipo = 'whatsapp_apertura' and x.ref_id = :'hoy'),
                         'A11 · la alarma suena solo en el celular de «Después pasa a»');
select pg_temp.verificar(public.wa_control_apertura() = 0
                         and (select count(*) = 1 from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy'),
                         'A11 · una sola revisión por día (no repite la alarma)');
update public.configuracion set valor = jsonb_build_array(:'ros') where clave = 'whatsapp_relevo_a';
select public.wa_control_apertura(now() + interval '6 minutes') \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy' and estado <> 'resuelta')
                         and (select cardinality(faltas) = 0 from public.wa_controles_apertura where fecha = :'hoy'),
                         'A11 · al completar el turno, la alarma se resuelve sola en la siguiente revisión');
update public.alarma_suscripciones set activa = false where usuario_id = :'isa';
select pg_temp.verificar((select 'Isabel 427 no tiene avisos en el celular' = any (faltas) from public.wa_apertura_faltas(:'hoy', now())),
                         'A11 · una titular sin avisos en el celular es una falta');
insert into public.wa_ausencias (usuario_id, desde, hasta) values (:'isa', now() - interval '1 hour', now() + interval '1 hour');
select pg_temp.verificar((select 'No hay titular: Isabel 427 está ausente' = any (faltas) from public.wa_apertura_faltas(:'hoy', now())),
                         'A11 · una titular ausente es una falta');
delete from public.wa_controles_apertura where fecha = :'hoy';
delete from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy';
insert into public.feriados (fecha, nombre) values (:'hoy', 'Feriado 427') on conflict do nothing;
select pg_temp.verificar(public.wa_control_apertura() = 0 and not exists (select 1 from public.wa_controles_apertura where fecha = :'hoy'),
                         'A11 · en domingo o feriado no revisa');
delete from public.feriados where nombre = 'Feriado 427';
update public.configuracion set valor = 'false' where clave = 'whatsapp_apertura_control';
select pg_temp.verificar(public.wa_control_apertura() = 0 and not exists (select 1 from public.wa_controles_apertura where fecha = :'hoy'),
                         'Interruptores · con whatsapp_apertura_control en falso no se revisa');

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_hacer_relevo(uuid, timestamptz)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_control_apertura(timestamptz)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_bandeja_alarmas()', 'execute')
                         and not has_function_privilege('anon', 'public.wa_revisar_alertas(timestamptz)', 'execute')
                         and not has_table_privilege('authenticated', 'public.wa_avisos_enviados', 'insert'),
                         'relevo, apertura y avisos: solo internos');

-- ── Limpieza ────────────────────────────────────────────────────────────────────────────────
create temp table convs as select id from public.wa_conversaciones where telefono like '59170427%';
delete from public.alarmas where tipo like 'whatsapp%' and (ref_id in (select id::text from convs) or datos ->> 'conversacion_id' in (select id::text from convs)
                                                            or ref_id in (select id::text from public.wa_solicitudes where conversacion_id in (select id from convs)));
delete from public.alarmas where tipo = 'whatsapp_apertura' and ref_id = :'hoy';
delete from public.wa_controles_apertura where fecha = :'hoy';
delete from public.wa_alertas where conversacion_id in (select id from convs);
delete from public.wa_analisis where conversacion_id in (select id from convs);
delete from public.tareas_comerciales where conversacion_id in (select id from convs);
delete from public.prospectos where conversacion_id in (select id from convs);
delete from public.wa_conversaciones where id in (select id from convs);
delete from public.clientes where id = :'cprueba';
delete from public.wa_ausencias where usuario_id in (:'isa', :'aus');
delete from public.alarma_suscripciones where endpoint like 'https://push.prueba/427/%';
delete from public.wa_turno_cambios where fecha = :'hoy';
insert into public.wa_turno_cambios select * from turno_antes;
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id in (:'isa', :'ros', :'mar', :'aus', :'fin', :'adm');
