-- Atención comercial (encargo v3.1) · A2: la solicitud comercial (una por consulta, no por conversación).
-- Pruebas de aceptación: 03, 05, 06, 08, 09 y 12 de la Propuesta 3.0; 17, 23 y 24 del Informe Comercial v3.1;
-- y el archivo y el cambio de tipo con una solicitud abierta (prueba 01, segunda parte).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', case when usuario is null then '{}'
                    else json_build_object('sub', usuario, 'role', 'authenticated')::text end, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ': ' || sqlerrm;
end $$;
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz default now()) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    dir, origen, tel, case when dir = 'entrante' then 'Prueba 426' end)
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$ select id from public.wa_conversaciones where telefono = tel $$;
-- Un análisis de la IA sobre la ráfaga de la conversación (lo que haría wa-analizar).
create function pg_temp.analisis(c uuid, desde timestamptz) returns uuid language sql as $$
  insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado) values (c, desde, now(), 'pendiente') returning id
$$;
create function pg_temp.guardar(a uuid, intencion text, datos jsonb default '{}') returns void language sql as $$
  select public.wa_analisis_guardar(a, jsonb_build_object('resumen', 'Prueba 426', 'intencion', intencion, 'requiere_respuesta', true,
                                                          'confianza', 0.9, 'datos', datos, 'pais', 'Perú'))
$$;
create function pg_temp.sol(c uuid, intencion text default 'precio') returns uuid language sql as $$
  select id from public.wa_solicitudes where conversacion_id = c and intencion = $2 order by creado_en desc limit 1
$$;

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_solicitudes_activo', 'whatsapp_plazo_precio_min');
select pg_temp.como(null);
-- Horario de 24 h: las pruebas no dependen de la hora en que corren. Plazo de precio de 2 h (valor inicial).
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';
update public.configuracion set valor = '120' where clave = 'whatsapp_plazo_precio_min';
update public.configuracion set valor = 'true' where clave = 'whatsapp_solicitudes_activo';

insert into auth.users (email, raw_user_meta_data) values ('isa426@reynales.test', '{"nombre": "Isabel 426"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ros426@reynales.test', '{"nombre": "Rosalía 426"}') returning id as ros \gset
insert into auth.users (email, raw_user_meta_data) values ('adm426@reynales.test', '{"nombre": "Admin 426"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log426@reynales.test', '{"nombre": "Logística 426"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'isa', :'ros');
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- ── 03 · Mismo chat con descarga y precio ───────────────────────────────────────────────────
-- El plazo de precio corre en horario laboral (wa_sumar_minutos_laborales). Para que la prueba no dependa de la hora
-- en que corre, el mensaje se pone hace 3 horas si sus 2 h laborales ya vencieron hace más de 2 horas; si no (de noche
-- o en fin de semana), 2 h antes del fin del último tramo laboral que termina más de 2 horas antes de ahora.
select case when public.wa_sumar_minutos_laborales(now() - interval '3 hours', 120) <= now() - interval '2 hours 1 minute'
            then now() - interval '3 hours'
            else (select max(x.fin) - interval '120 minutes'
                    from public.wa_tramos_horario(((now() at time zone 'America/La_Paz')::date - 10), (now() at time zone 'America/La_Paz')::date) x
                   where x.fin - x.ini >= interval '120 minutes' and x.fin <= now() - interval '2 hours 1 minute') end as t03 \gset
select pg_temp.msg('59170426003', '426.03a', 'entrante', 'cliente',
                   'Buenas, ¿a qué hora pueden descargar el camión? Y pásenme precio de 30 t de harina integral', :'t03'::timestamptz);
select pg_temp.conv('59170426003') as c03 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c03';
select pg_temp.analisis(:'c03', :'t03'::timestamptz) as an03 \gset
select pg_temp.guardar(:'an03', 'cotizar', '{"producto": "harina integral", "volumen": "30 t"}');
select pg_temp.sol(:'c03') as s03 \gset
select pg_temp.verificar((select responsable_id = :'isa' and estado = 'abierta' and origen = 'ia'
                                 and abierta_en = (select momento from public.wa_mensajes where wa_id = '426.03a')
                                 and vence_precio = public.wa_sumar_minutos_laborales(abierta_en, 120) and tarea_id is not null
                            from public.wa_solicitudes where id = :'s03'),
                         '03 · el análisis abre la solicitud de precio desde el mensaje del cliente, con su plazo y su tarea');
select pg_temp.msg('59170426003', '426.03b', 'saliente', 'celular', 'La descarga es mañana a las 8:00 en su almacén de El Alto, sin costo.', now() - interval '2 hours');
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = :'c03')
                         and (select estado = 'abierta' and atencion_util_en is not null from public.wa_solicitudes where id = :'s03'),
                         '03 · responder sobre la descarga cierra la espera, pero la solicitud de precio sigue abierta');
select public.wa_revisar_alertas() \g /dev/null
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where solicitud_id = :'s03' and nivel = 'precio' and resuelta_en is null
                             and destinatario = :'isa'),
                         '03 · al vencer las 2 h hay una sola alerta de nivel precio, para la responsable');
select pg_temp.verificar(exists (select 1 from public.wa_alertas where solicitud_id = :'s03' and nivel = 'precio' and resuelta_en is null),
                         '03 · el resolvedor automático no cierra la alerta de precio aunque la conversación ya no espera');

-- ── 05 · Falla la IA o audio ambiguo ────────────────────────────────────────────────────────
select pg_temp.msg('59170426005', '426.05a', 'entrante', 'cliente', '[audio poco claro]', now() - interval '16 minutes');
select pg_temp.conv('59170426005') as c05 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c05';
select pg_temp.como(:'isa');
select pg_temp.verificar(exists (select 1 from public.wa_mi_turno() where conversacion_id = :'c05' and tipo = 'por_revisar'),
                         '05 · sin análisis, la conversación con espera aparece en «Mi turno» como «por revisar»');
select pg_temp.como(null);
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c05' and nivel = 'aviso' and resuelta_en is null),
                         '05 · y recibe el aviso de los 15 min');
select pg_temp.analisis(:'c05', now() - interval '16 minutes') as an05 \gset
select pg_temp.guardar(:'an05', 'cotizar', '{"producto": "harina"}');
select pg_temp.verificar((select not (datos ? 'volumen') and datos ->> 'producto' = 'harina' from public.wa_solicitudes where id = pg_temp.sol(:'c05')),
                         '05 · un análisis sin cantidad no inventa el volumen');
select pg_temp.como(:'isa');
select pg_temp.verificar(not exists (select 1 from public.wa_mi_turno() where conversacion_id = :'c05' and tipo = 'por_revisar')
                         and exists (select 1 from public.wa_mi_turno() where conversacion_id = :'c05' and tipo = 'solicitud'),
                         '05 · con la solicitud creada deja de estar «por revisar»');
select pg_temp.como(null);

-- ── 17 · IA caída todo el turno ─────────────────────────────────────────────────────────────
select pg_temp.msg('59170426017', '426.17a', 'entrante', 'cliente', 'Necesito precio de aceite crudo CPT Desaguadero', now() - interval '16 minutes');
select pg_temp.msg('59170426017', '426.17b', 'entrante', 'cliente', '¿Me confirman hoy?', now() - interval '14 minutes');
select pg_temp.conv('59170426017') as c17 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c17';
select pg_temp.verificar((select count(*) = 2 from public.wa_mensajes where conversacion_id = :'c17')
                         and not exists (select 1 from public.wa_analisis where conversacion_id = :'c17' and estado = 'hecho'),
                         '17 · sin análisis, los mensajes se guardan igual');
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(exists (select 1 from public.wa_alertas where conversacion_id = :'c17' and nivel = 'aviso' and resuelta_en is null),
                         '17 · el aviso de los 15 min sale a tiempo sin la IA (los de 20 y 30 min, en 427)');
select pg_temp.como(:'isa');
select pg_temp.verificar(exists (select 1 from public.wa_mi_turno() where conversacion_id = :'c17' and tipo = 'por_revisar'),
                         '17 · la conversación aparece en «Mi turno» como «por revisar»');
select public.wa_solicitud_nueva(:'c17', 'precio', 'La IA no respondió') as s17 \gset
select pg_temp.como(null);
select pg_temp.verificar((select abierta_en = (select momento from public.wa_mensajes where wa_id = '426.17a') and origen = 'manual'
                            from public.wa_solicitudes where id = :'s17'),
                         '17 · la solicitud creada a mano conserva abierta_en = hora del mensaje');
select pg_temp.analisis(:'c17', now() - interval '16 minutes') as an17 \gset
select pg_temp.guardar(:'an17', 'cotizar', '{"producto": "aceite crudo"}');
select pg_temp.verificar((select count(*) = 1 from public.wa_solicitudes where conversacion_id = :'c17'),
                         '17 · cuando la IA vuelve y analiza lo mismo, no se crea una segunda solicitud');
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_nueva(%L, %L)', :'c17', 'precio')) like '%Ya hay una solicitud de precio abierta%',
                         'a mano tampoco se duplica: avisa que ya hay una abierta');
select pg_temp.como(null);

-- ── 06 · Evento repetido o cliente que insiste ──────────────────────────────────────────────
select pg_temp.msg('59170426006', '426.06a', 'entrante', 'cliente', 'Hola, quiero cotizar 2 camiones de afrecho para Puno', now() - interval '10 minutes');
select pg_temp.conv('59170426006') as c06 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c06';
select pg_temp.analisis(:'c06', now() - interval '10 minutes') as an06 \gset
select pg_temp.guardar(:'an06', 'cotizar', '{"producto": "afrecho", "volumen": "2 camiones", "destino": "Puno"}');
select pg_temp.guardar(:'an06', 'cotizar', '{"producto": "afrecho", "volumen": "2 camiones", "destino": "Puno"}');
select pg_temp.verificar((select count(*) = 1 from public.wa_solicitudes where conversacion_id = :'c06')
                         and (select count(*) = 1 from public.tareas_comerciales where conversacion_id = :'c06' and tipo = 'enviar_precio')
                         and (select count(*) = 1 from public.prospectos where conversacion_id = :'c06'),
                         '06 · el mismo análisis dos veces deja una sola solicitud, una sola tarea y un solo prospecto');
select pg_temp.sol(:'c06') as s06 \gset
select pg_temp.msg('59170426006', '426.06b', 'entrante', 'cliente', '¿Hola? ¿Me pasan el precio?', now() - interval '5 minutes');
select pg_temp.verificar((select insistencias = 1 from public.wa_solicitudes where id = :'s06'),
                         '06 · un nuevo mensaje del cliente suma una insistencia');

-- ── 08 · Dos personas toman el mismo caso ───────────────────────────────────────────────────
select version as v06, abierta_en as ab06 from public.wa_solicitudes where id = :'s06' \gset
select pg_temp.como(:'adm');
select public.wa_solicitud_pasar(:'s06', :'ros', :v06);
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_pasar(%L, %L, %s)', :'s06', :'isa', :v06)) like '40001: Otra persona cambió%',
                         '08 · pasar con una versión vieja falla (otra persona ya la cambió)');
select pg_temp.como(null);
select pg_temp.verificar((select responsable_id = :'ros' and abierta_en = :'ab06'::timestamptz from public.wa_solicitudes where id = :'s06')
                         and (select asignado_a = :'ros' from public.wa_conversaciones where id = :'c06')
                         and (select t.responsable_id = :'ros' from public.tareas_comerciales t join public.wa_solicitudes s on s.tarea_id = t.id where s.id = :'s06'),
                         '08 · queda una sola responsable (solicitud, conversación y tarea) y abierta_en no cambia');
select pg_temp.verificar((select array_agg(accion order by id) = '{creada,pasada}' from public.wa_solicitudes_historial where solicitud_id = :'s06'),
                         '08 · el historial conserva quién la creó y a quién pasó');

-- ── 09 · Pedir un dato ──────────────────────────────────────────────────────────────────────
select pg_temp.msg('59170426009', '426.09a', 'entrante', 'cliente', 'Precio de harina por favor', now() - interval '30 minutes');
select pg_temp.conv('59170426009') as c09 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c09';
select pg_temp.analisis(:'c09', now() - interval '30 minutes') as an09 \gset
select pg_temp.guardar(:'an09', 'cotizar', '{"producto": "harina"}');
select pg_temp.sol(:'c09') as s09 \gset
select pg_temp.como(:'isa');
select public.wa_solicitud_pedir_dato(:'s09', '¿Cuántas toneladas y con qué Incoterm?');
select pg_temp.como(null);
select pg_temp.verificar((select estado = 'esperando_dato' and pausada_desde is not null and saldo_precio_min between 88 and 91
                                 and atencion_util_en is not null from public.wa_solicitudes where id = :'s09'),
                         '09 · pedir un dato pausa el plazo de precio y guarda el saldo (unos 90 min)');
select saldo_precio_min as saldo09 from public.wa_solicitudes where id = :'s09' \gset
select pg_temp.msg('59170426009', '426.09b', 'entrante', 'cliente', '25 toneladas, CPT Desaguadero', now());
select pg_temp.verificar((select estado = 'abierta' and pausada_desde is null and saldo_precio_min is null
                                 -- (el mensaje guarda segundos enteros; se cuenta desde el más tarde entre el mensaje y la pausa)
                                 and abs(extract(epoch from vence_precio - public.wa_sumar_minutos_laborales(
                                       (select momento from public.wa_mensajes where wa_id = '426.09b'), ceil(:saldo09)::int))) < 2
                            from public.wa_solicitudes where id = :'s09'),
                         '09 · cuando el cliente responde, se reanuda con el saldo');
select pg_temp.verificar(exists (select 1 from public.wa_solicitudes_historial where solicitud_id = :'s09' and accion = 'reanudada'),
                         '09 · la reanudación queda en el historial');
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L)', :'s09', 'esperando_dato')) like '%Elija cómo se cierra%',
                         '09 · no hay otra forma de pausar: cerrar no acepta «esperando dato»');
select pg_temp.como(null);
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.wa_solicitudes', 'update')
                         and not has_table_privilege('authenticated', 'public.wa_solicitudes', 'insert'),
                         '09 · el panel no escribe la tabla directo (solo por las funciones)');

-- ── 12 · Cotización enviada · 23 · Falla del proveedor después de aceptar ───────────────────
select id as cot from public.cotizaciones order by creado_en limit 1 \gset
select pg_temp.msg('59170426012', '426.12a', 'entrante', 'cliente', 'Mándenme la proforma de 30 t de harina', now() - interval '20 minutes');
select pg_temp.conv('59170426012') as c12 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c12';
select pg_temp.analisis(:'c12', now() - interval '20 minutes') as an12 \gset
select pg_temp.guardar(:'an12', 'cotizar', '{"producto": "harina", "volumen": "30 t"}');
select pg_temp.sol(:'c12') as s12 \gset
select tarea_id as t12 from public.wa_solicitudes where id = :'s12' \gset
select pg_temp.msg('59170426012', 'wamid.426P', 'saliente', 'panel', 'Proforma (PDF)', now() - interval '2 minutes');
update public.wa_mensajes set estado = 'enviado' where wa_id = 'wamid.426P';
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_nombre, telefono, conversacion_id, modo, wa_id, enviado_por)
values (:'cot', 'Prueba 426', '59170426012', :'c12', 'interactivo', 'wamid.426P', :'isa');
select pg_temp.verificar((select estado = 'precio_enviado' and cotizacion_id = :'cot' and precio_enviado_en is not null from public.wa_solicitudes where id = :'s12')
                         and (select estado = 'hecha' and cerrada_sola from public.tareas_comerciales where id = :'t12'),
                         '12 · el alta en cotizacion_envios_wa deja la solicitud en precio enviado y cierra la tarea');
update public.wa_mensajes set estado = 'entregado' where wa_id = 'wamid.426P';
select pg_temp.verificar((select estado = 'precio_enviado' from public.wa_solicitudes where id = :'s12'),
                         'entregado no cambia nada');
update public.wa_mensajes set estado = 'fallido', error = '131026 · Mensaje no entregable' where wa_id = 'wamid.426P';
select pg_temp.verificar((select estado = 'abierta' and precio_enviado_en is null from public.wa_solicitudes where id = :'s12'),
                         '12 · 23 · si el mensaje pasa a fallido (aunque figuró como enviado y entregado), la solicitud vuelve a abierta');
select pg_temp.verificar(exists (select 1 from public.wa_solicitudes_historial where solicitud_id = :'s12' and accion = 'reabierta'
                                    and detalle like '%131026 · Mensaje no entregable%'),
                         '23 · el historial guarda el texto del error del proveedor');
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cotizacion_id = :'cot' and tipo = 'reenviar_proforma' and estado = 'pendiente'),
                         '23 · se crea una sola tarea «Reenviar la proforma»');
update public.wa_mensajes set estado = 'enviado', error = null where wa_id = 'wamid.426P';
update public.wa_mensajes set estado = 'fallido', error = '131026 · Otra vez' where wa_id = 'wamid.426P';
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cotizacion_id = :'cot' and tipo = 'reenviar_proforma' and estado = 'pendiente')
                         and (select count(*) = 1 from public.wa_solicitudes where conversacion_id = :'c12' and estado = 'abierta'),
                         '23 · un segundo fallido no crea otra tarea ni otra solicitud');

-- Precio enviado desde el panel: resuelve la alerta de precio de la 03.
select pg_temp.como(:'isa');
select public.wa_solicitud_precio_enviado(:'s03', null, 'Precio por teléfono');
select pg_temp.como(null);
select pg_temp.verificar((select estado = 'precio_enviado' from public.wa_solicitudes where id = :'s03')
                         and not exists (select 1 from public.wa_alertas where solicitud_id = :'s03' and resuelta_en is null)
                         and (select t.estado = 'hecha' and t.cerrada_sola from public.tareas_comerciales t join public.wa_solicitudes s on s.tarea_id = t.id where s.id = :'s03'),
                         '03 · al marcar el precio enviado se resuelve la alerta de precio y se cierra la tarea');

-- ── 24 · Cerrar sin motivo · 01 · Archivo con solicitud abierta ─────────────────────────────
select pg_temp.msg('59170426024', '426.24a', 'entrante', 'cliente', '¿Qué presentaciones tienen de aceite?', now() - interval '8 minutes');
select pg_temp.conv('59170426024') as c24 \gset
update public.wa_conversaciones set asignado_a = :'isa' where id = :'c24';
select pg_temp.analisis(:'c24', now() - interval '8 minutes') as an24 \gset
select pg_temp.guardar(:'an24', 'informacion');
select pg_temp.sol(:'c24', 'informacion') as s24 \gset
select pg_temp.msg('59170426024', '426.24b', 'saliente', 'celular', 'Tenemos bidones de 5 L y de 20 L, le envío la ficha técnica.', now() - interval '6 minutes');
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L)', :'s24', 'perdida')) like '%motivo de la pérdida%'
                         and pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, %L)', :'s24', 'perdida', 'otro')) like '%Escriba el motivo%'
                         and pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, %L)', :'s24', 'perdida', 'caro')) like '%motivo de la pérdida%',
                         '24 · perdida sin motivo de la lista (o «otro» sin texto) se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, %L)', :'s24', 'postergada', 'Compra en enero')) like '%fecha futura%'
                         and pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, null, null, %L)', :'s24', 'postergada',
                                                     (now() at time zone 'America/La_Paz')::date + 10)) like '%motivo para postergarla%'
                         and pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, %L, null, %L)', :'s24', 'postergada', 'x',
                                                     (now() at time zone 'America/La_Paz')::date)) like '%fecha futura%',
                         '24 · postergada sin fecha futura o sin motivo se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_cerrar(%L, %L, null, %L)', :'s24', 'descartada', '   ')) like '%por qué se descarta%',
                         '24 · descartada sin texto se rechaza');
select pg_temp.verificar((select estado = 'abierta' and cerrada_en is null from public.wa_solicitudes where id = :'s24')
                         and exists (select 1 from public.wa_mi_turno() where solicitud_id = :'s24'),
                         '24 · la solicitud queda abierta y visible en «Mi turno»');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_archivar(%L)', :'c24')) like '%solicitud abierta%',
                         '01 · 24 · wa_archivar rechaza una conversación con una solicitud abierta');
select public.wa_solicitud_cerrar(:'s24', 'perdida', 'otro_proveedor', 'Compró a otro molino');
select pg_temp.verificar((select estado = 'perdida' and motivo_cierre = 'otro_proveedor' and cerrada_por = :'isa' from public.wa_solicitudes where id = :'s24'),
                         '24 · con motivo de la lista sí se cierra, con quién y cuándo');
select public.wa_archivar(:'c24');
select pg_temp.verificar((select archivada from public.wa_conversaciones where id = :'c24'), 'cerrada la solicitud, ya se puede archivar');
select pg_temp.como(null);
-- Dos conversaciones sin movimiento hace 7 meses: la 03 (solicitud cerrada) y la 09 (solicitud abierta).
update public.wa_mensajes set momento = now() - interval '7 months' where conversacion_id in (:'c03', :'c09');
update public.wa_conversaciones set pendiente_desde = null, ultimo_entrante_en = now() - interval '7 months',
       ultimo_saliente_en = now() - interval '7 months', creado_en = now() - interval '7 months'
 where id in (:'c03', :'c09');
select pg_temp.como(:'adm');
select pg_temp.verificar(exists (select 1 from public.wa_inactivas() i where i = :'c03')
                         and not exists (select 1 from public.wa_inactivas() i where i = :'c09'),
                         'el archivo en bloque toma la inactiva con la solicitud cerrada, nunca la que tiene una abierta');
select pg_temp.como(null);

-- ── Cambio de tipo a no comercial ───────────────────────────────────────────────────────────
update public.wa_conversaciones set tipo_contacto = 'proveedor' where id = :'c06';
select pg_temp.verificar((select estado = 'descartada' and motivo_cierre = 'no comercial' from public.wa_solicitudes where id = :'s06'),
                         'al marcar la conversación como proveedor, su solicitud abierta se descarta («no comercial»)');

-- ── Interruptor whatsapp_solicitudes_activo ─────────────────────────────────────────────────
update public.configuracion set valor = 'false' where clave = 'whatsapp_solicitudes_activo';
select pg_temp.msg('59170426030', '426.30a', 'entrante', 'cliente', 'Precio de soya', now() - interval '3 minutes');
select pg_temp.analisis(pg_temp.conv('59170426030'), now() - interval '3 minutes') as an30 \gset
select pg_temp.guardar(:'an30', 'cotizar');
select pg_temp.verificar(not exists (select 1 from public.wa_solicitudes where conversacion_id = pg_temp.conv('59170426030')),
                         'Interruptores · con whatsapp_solicitudes_activo en falso, el análisis no abre solicitudes');
update public.configuracion set valor = 'true' where clave = 'whatsapp_solicitudes_activo';

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_solicitud_pedir_dato(%L, %L)', :'s09', 'x')) like '42501:%'
                         and pg_temp.error_de('select * from public.wa_mi_turno()') like '42501:%',
                         'logística no atiende solicitudes (42501)');
select pg_temp.como(null);
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_solicitud_cerrar(uuid, text, text, text, date)', 'execute')
                         and has_function_privilege('authenticated', 'public.wa_solicitud_cerrar(uuid, text, text, text, date)', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_solicitud_crear(uuid, text, timestamptz, uuid, jsonb, text, text, uuid, uuid, text)', 'execute'),
                         'funciones del panel solo con sesión; crear es interna');

-- ── Limpieza ────────────────────────────────────────────────────────────────────────────────
create temp table convs as select id from public.wa_conversaciones where telefono like '5917042600_' or telefono like '5917042601_'
                                                                       or telefono like '5917042602_' or telefono = '59170426030';
delete from public.wa_alertas where conversacion_id in (select id from convs);
delete from public.tareas_comerciales where conversacion_id in (select id from convs) or (cotizacion_id = :'cot' and tipo = 'reenviar_proforma');
delete from public.prospectos where conversacion_id in (select id from convs);
delete from public.wa_conversaciones where id in (select id from convs);
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id in (:'isa', :'ros', :'adm', :'log');
