-- Atención comercial (encargo v3.1) · A6 llamadas, A7 rescate, A8 tablero y embudo, A9 reglas, A10 «Mi turno»,
-- A12 seguimiento al cotizar e interruptor whatsapp_aviso_unico.
-- Pruebas de aceptación: 14, 15 y 16 de la Propuesta 3.0; A12 (prueba 25 del Informe Comercial v3.1).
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
create function pg_temp.msg(tel text, id text, dir text, origen text, texto text, momento timestamptz) returns void language sql as $$
  select public.wa_guardar_mensaje(
    jsonb_build_object('id', id, 'type', 'text', 'timestamp', extract(epoch from momento)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    dir, origen, tel, case when dir = 'entrante' then 'Prueba 428' end)
$$;
create function pg_temp.conv(tel text) returns uuid language sql as $$ select id from public.wa_conversaciones where telefono = tel $$;
select pg_temp.como(null);

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_plazo_precio_min', 'whatsapp_relevo_min', 'whatsapp_relevo_a', 'whatsapp_textos_automaticos',
                 'whatsapp_numeros_prueba', 'whatsapp_push_bandeja', 'whatsapp_atencion_util', 'whatsapp_solicitudes_activo',
                 'whatsapp_apertura_control', 'whatsapp_apertura_antes_min', 'cotizacion_seguimiento_dias', 'whatsapp_aviso_unico');
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';
insert into auth.users (email, raw_user_meta_data) values ('isa428@reynales.test', '{"nombre": "Isabel 428"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ros428@reynales.test', '{"nombre": "Rosalía 428"}') returning id as ros \gset
insert into auth.users (email, raw_user_meta_data) values ('adm428@reynales.test', '{"nombre": "Admin 428"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('log428@reynales.test', '{"nombre": "Logística 428"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'isa', :'ros');
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- ── 16 · Llamada perdida ────────────────────────────────────────────────────────────────────
select pg_temp.como(:'isa');
select public.llamada_registrar('perdida', 'Juan Quispe', '+591 70428016', null, null, null, 'Harina integral') as l16 \gset
select pg_temp.como(null);
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where tipo = 'devolver_llamada'
                            and id = (select tarea_id from public.llamadas_comerciales where id = :'l16') and estado = 'pendiente' and responsable_id = :'isa')
                         and (select numero = '59170428016' and usuario_id = :'isa' from public.llamadas_comerciales where id = :'l16'),
                         '16 · la llamada perdida crea una sola tarea «Devolver llamada», para quien la registró');
select pg_temp.verificar((select vence_en = public.llamada_vence(l.momento) and vence_en > l.momento
                            from public.tareas_comerciales t join public.llamadas_comerciales l on l.tarea_id = t.id where l.id = :'l16'),
                         '16 · vence al final del turno de hoy (o a las 9:00 del siguiente día hábil)');
select pg_temp.como(:'isa');
select public.llamada_devuelta(:'l16', 'Le pasé el precio') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select public.llamada_devuelta(%L)', :'l16')) like '%ya se devolvió%',
                         'una llamada se devuelve una sola vez');
select pg_temp.como(null);
select pg_temp.verificar((select t.estado = 'hecha' from public.tareas_comerciales t join public.llamadas_comerciales l on l.tarea_id = t.id where l.id = :'l16')
                         and (select count(*) = 1 from public.llamadas_comerciales where devuelve_a = :'l16' and tipo = 'devuelta'),
                         '16 · devolverla cierra la tarea y queda registrada');
select pg_temp.como(:'isa');
select public.llamada_registrar('recibida', 'Pedro Mamani', '59170428017', null, null, null, 'Harina', null, true) as l17 \gset
select pg_temp.como(null);
select pg_temp.verificar((select s.origen = 'llamada' and s.intencion = 'precio' and s.conversacion_id is null and s.llamada_id = :'l17'
                                 and s.responsable_id = :'isa' and s.tarea_id is not null
                            from public.wa_solicitudes s where s.id = (select solicitud_id from public.llamadas_comerciales where id = :'l17'))
                         and not exists (select 1 from public.tareas_comerciales t join public.llamadas_comerciales l on l.tarea_id = t.id where l.id = :'l17'),
                         'una llamada atendida que pide precio abre la solicitud con su plazo (y no crea «Devolver llamada»)');
select pg_temp.como(:'isa');
select pg_temp.verificar(exists (select 1 from public.wa_mi_turno() where solicitud_id = (select solicitud_id from public.llamadas_comerciales where id = :'l17')
                                    and contacto = 'Pedro Mamani'),
                         'la solicitud de la llamada aparece en «Mi turno»');
-- Misma persona por WhatsApp con una solicitud de precio abierta: la llamada suma una insistencia.
select pg_temp.como(null);
select pg_temp.msg('59170428018', '428.18a', 'entrante', 'cliente', 'Precio de harina por favor', now() - interval '5 minutes');
update public.wa_conversaciones set asignado_a = :'isa', tipo_contacto = 'prospecto' where id = pg_temp.conv('59170428018');
select public.wa_solicitud_crear(pg_temp.conv('59170428018'), 'precio', now() - interval '5 minutes', null, '{}', null, 'manual') as s18 \gset
select pg_temp.como(:'isa');
select public.llamada_registrar('recibida', null, '59170428018', null, null, null, null, null, true) as l18 \gset
select pg_temp.como(null);
select pg_temp.verificar((select insistencias = 1 from public.wa_solicitudes where id = :'s18')
                         and (select conversacion_id = pg_temp.conv('59170428018') and solicitud_id = :'s18' from public.llamadas_comerciales where id = :'l18')
                         and (select count(*) = 1 from public.wa_solicitudes where conversacion_id = pg_temp.conv('59170428018')),
                         'la llamada se une a la conversación del mismo número y cuenta como insistencia (sin otra solicitud)');
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de($$select public.llamada_registrar('perdida')$$) like '%nombre o el número%'
                         and pg_temp.error_de($$select public.llamada_registrar('perdida', 'X', '123')$$) like '%entre 6 y 15 dígitos%'
                         and pg_temp.error_de(format('select public.llamada_registrar(%L, %L, null, null, null, null, null, null, false, %L)',
                                                     'perdida', 'X', now() - interval '8 days')) like '%últimos 7 días%',
                         'la llamada pide nombre o número válido y de los últimos 7 días');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de($$select public.llamada_registrar('perdida', 'X')$$) like '42501:%',
                         'logística no registra llamadas comerciales (42501)');

-- ── 14 · Mensaje del celular sin autor ──────────────────────────────────────────────────────
select pg_temp.como(null);
select pg_temp.msg('59170428014', '428.14a', 'entrante', 'cliente', '¿Tienen harina integral?', now() - interval '30 minutes');
select pg_temp.msg('59170428014', '428.14b', 'saliente', 'celular', 'Sí, tenemos harina integral en bolsas de 50 kg.', now() - interval '20 minutes');
select pg_temp.msg('59170428014', '428.14c', 'saliente', 'celular', 'Gracias por tu mensaje. En este momento no podemos responder.', now() - interval '19 minutes');
insert into public.wa_mensajes (conversacion_id, wa_id, direccion, origen, tipo, texto, enviado_por, momento, estado)
values (pg_temp.conv('59170428014'), '428.14d', 'saliente', 'panel', 'text', 'Le envío la ficha técnica.', :'isa', now() - interval '10 minutes', 'enviado');
select pg_temp.como(:'adm');
create temp table tablero as select * from public.wa_tablero_atencion(current_date - 7, current_date);
select pg_temp.verificar((select salidas_panel = 1 and salidas_sin_autor = 0 from tablero
                           where responsable_id = :'isa' and semana = date_trunc('week', now() at time zone 'America/La_Paz')::date),
                         '14 · la salida del panel cuenta para Isabel; las del celular no suman a ninguna persona');
select pg_temp.verificar((select salidas_sin_autor >= 1 and responsable = 'Autor desconocido / sin responsable' from tablero
                           where responsable_id is null and semana = date_trunc('week', now() at time zone 'America/La_Paz')::date)
                         and not exists (select 1 from tablero where responsable_id is not null and salidas_sin_autor > 0),
                         '14 · el mensaje del celular cuenta como «autor desconocido» (y el automático no cuenta)');
select pg_temp.verificar((select llamadas_perdidas = 1 and llamadas_devueltas_dia = 1 from tablero
                           where responsable_id = :'isa' and semana = date_trunc('week', now() at time zone 'America/La_Paz')::date),
                         'el tablero cuenta la llamada perdida y su devolución en el día');
select pg_temp.verificar(exists (select 1 from public.wa_tablero_casos(current_date - 7, current_date, :'isa', 'abiertas') where id = :'s18'),
                         'cada cifra abre sus casos');
select pg_temp.verificar(exists (select 1 from public.wa_embudo_comercial(current_date - 7, current_date) where producto = 'Harina' and solicitudes >= 1),
                         'el embudo agrupa las solicitudes por producto y país');
select pg_temp.como(:'isa');
select pg_temp.verificar(not exists (select 1 from public.wa_tablero_atencion(current_date - 7, current_date) where responsable_id is distinct from :'isa'),
                         'comercial ve en el tablero solo lo suyo');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de('select * from public.wa_tablero_atencion(current_date - 7, current_date)') like '42501:%',
                         'logística no ve el tablero (42501)');

-- ── 15 · Revisión del historial (rescate) ───────────────────────────────────────────────────
select pg_temp.como(null);
select pg_temp.msg('59170428015', '428.15a', 'entrante', 'cliente', 'Buenas, ¿precio de la harina integral para Arequipa?', now() - interval '10 days');
select pg_temp.msg('59170428015', '428.15b', 'saliente', 'celular', 'Gracias por tu mensaje. En este momento no podemos responder.', now() - interval '10 days' + interval '1 minute');
update public.wa_conversaciones set pendiente_desde = null, archivada = true, tipo_contacto = 'prospecto', asignado_a = :'isa'
 where id = pg_temp.conv('59170428015');
create temp table cuentas as
select (select count(*) from public.wa_mensajes) as m, (select count(*) from public.tareas_comerciales) as t,
       (select count(*) from public.prospectos) as p, (select count(*) from public.wa_solicitudes) as s;
select pg_temp.como(:'isa');
create temp table rescate as select * from public.wa_rescate_consultas((current_date - 30));
select pg_temp.como(null);
select pg_temp.verificar((select situacion = 'sin_respuesta' and producto = 'Harina integral' and archivada from rescate
                           where conversacion_id = pg_temp.conv('59170428015')),
                         '15 · la consulta de precio archivada sin respuesta humana aparece (el automático no cuenta como respuesta)');
select pg_temp.verificar((select m = (select count(*) from public.wa_mensajes) and t = (select count(*) from public.tareas_comerciales)
                                 and p = (select count(*) from public.prospectos) and s = (select count(*) from public.wa_solicitudes) from cuentas),
                         '15 · wa_rescate_consultas no inserta mensajes, tareas, prospectos ni solicitudes');
select pg_temp.como(:'isa');
select public.wa_rescate_registrar(pg_temp.conv('59170428015'), (select fecha_consulta from rescate where conversacion_id = pg_temp.conv('59170428015')),
                                   'recuperada', 'Le escribimos de nuevo');
select pg_temp.verificar((select resultado = 'recuperada' and registrado_por = 'Isabel 428' from public.wa_rescate_consultas((current_date - 30))
                           where conversacion_id = pg_temp.conv('59170428015')),
                         'el resultado del rescate queda registrado (y no envía nada)');
select pg_temp.como(:'ros');
select pg_temp.verificar(not exists (select 1 from public.wa_rescate_consultas((current_date - 30)) where conversacion_id = pg_temp.conv('59170428015')),
                         'comercial ve en el rescate solo sus conversaciones');

-- ── A9 · Reglas de atención ─────────────────────────────────────────────────────────────────
select pg_temp.como(:'adm');
select public.wa_guardar_reglas_atencion(jsonb_build_object('plazo_precio_min', 90, 'relevo_min', 25, 'relevo_a', jsonb_build_array(:'ros', :'isa'),
  'textos_automaticos', '["Gracias por tu mensaje. En este momento no podemos responder"]'::jsonb, 'numeros_prueba', '["+591 70000001"]'::jsonb,
  'push_bandeja', false, 'aviso_unico', true, 'apertura_antes_min', 10, 'seguimiento_dias', 3));
select pg_temp.verificar((select (r ->> 'plazo_precio_min')::int = 90 and (r ->> 'relevo_min')::int = 25 and r -> 'relevo_a' = jsonb_build_array(:'ros', :'isa')
                                 and r -> 'numeros_prueba' = '["59170000001"]' and not (r ->> 'push_bandeja')::boolean
                                 and (r ->> 'apertura_antes_min')::int = 10 and (r ->> 'seguimiento_dias')::int = 3 and r ? 'apertura_ahora'
                            from public.wa_reglas_atencion() r),
                         'A9 · administración guarda las reglas nuevas y la pantalla las lee');
select pg_temp.verificar(pg_temp.error_de($$select public.wa_guardar_reglas_atencion('{"relevo_min": 10}')$$) like '%después del aviso%'
                         and pg_temp.error_de($$select public.wa_guardar_reglas_atencion('{"relevo_min": 35}')$$) like '%antes de la escalada%'
                         and pg_temp.error_de(format('select public.wa_guardar_reglas_atencion(%L)', jsonb_build_object('relevo_a', jsonb_build_array(:'log')))) like '%comercial o gerencia%'
                         and pg_temp.error_de($$select public.wa_guardar_reglas_atencion('{"textos_automaticos": ["Hola"]}')$$) like '%al menos 15 letras%'
                         and pg_temp.error_de($$select public.wa_guardar_reglas_atencion('{"plazo_precio_min": 5}')$$) like '%15 a 1.440%',
                         'A9 · valores fuera de rango se rechazan con un mensaje claro');
select public.wa_guardar_reglas_atencion('{"relevo_min": 0}');
select pg_temp.verificar((select (r ->> 'relevo_min')::int = 0 from public.wa_reglas_atencion() r), 'A9 · el relevo se puede apagar con 0');
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de($$select public.wa_guardar_reglas_atencion('{"plazo_precio_min": 60}')$$) like '42501:%'
                         and (select r ? 'plazo_precio_min' from public.wa_reglas_atencion() r),
                         'A9 · comercial lee las reglas pero no las cambia (42501)');
select pg_temp.como(:'log');
select pg_temp.verificar(public.wa_reglas_atencion() is null, 'logística no ve las reglas de atención');
select pg_temp.como(null);
select pg_temp.verificar((select count(*) = 1 and bool_and(pronargs = 6) from pg_proc where proname = 'wa_guardar_reglas' and pronamespace = 'public'::regnamespace),
                         'wa_guardar_reglas conserva su firma de seis argumentos');

-- ── A10 · «Mi turno» por persona ────────────────────────────────────────────────────────────
select pg_temp.como(:'adm');
select pg_temp.verificar(exists (select 1 from public.wa_mi_turno(:'isa') where solicitud_id = :'s18')
                         and not exists (select 1 from public.wa_mi_turno(:'isa') where responsable_id is distinct from :'isa'),
                         'A10 · administración ve el turno de una persona');
select pg_temp.como(:'ros');
select pg_temp.verificar(not exists (select 1 from public.wa_mi_turno(:'isa') where solicitud_id = :'s18'),
                         'A10 · comercial solo ve su propio turno, aunque pida el de otra persona');
select pg_temp.como(null);

-- ── A12 · Seguimiento al cotizar ────────────────────────────────────────────────────────────
update public.configuracion set valor = '2' where clave = 'cotizacion_seguimiento_dias';
select id as cot from public.cotizaciones where estado = 'borrador' and emitida_en is null and proximo_seguimiento is null and comercial_id is not null
 order by creado_en limit 1 \gset
select (((now() at time zone 'America/La_Paz')::date + 2)::timestamp at time zone 'America/La_Paz') as esperado \gset
update public.cotizaciones set emitida_en = now() where id = :'cot';
select pg_temp.verificar((select proximo_seguimiento = :'esperado'::timestamptz from public.cotizaciones where id = :'cot'),
                         'A12 · al emitir sin fecha de seguimiento, queda el inicio del 2.º día hábil');
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cotizacion_id = :'cot' and origen = 'cotizacion' and estado = 'pendiente'
                             and vence_en = :'esperado'::timestamptz),
                         'A12 · y el disparador de tareas que ya existe crea la tarea de seguimiento');
select id as cot2 from public.cotizaciones where estado = 'borrador' and emitida_en is null and proximo_seguimiento is not null order by creado_en limit 1 \gset
select proximo_seguimiento as prox2 from public.cotizaciones where id = :'cot2' \gset
update public.cotizaciones set emitida_en = now() where id = :'cot2';
select pg_temp.verificar((select proximo_seguimiento = :'prox2'::timestamptz from public.cotizaciones where id = :'cot2'),
                         'A12 · si ya tenía fecha de seguimiento, no se toca');
-- Dos envíos por WhatsApp de la misma cotización: una sola tarea pendiente.
insert into public.wa_conversaciones (telefono) values ('59170428040') on conflict (telefono) do nothing;
insert into public.cotizacion_envios_wa (cotizacion_id, contacto_nombre, telefono, conversacion_id, modo, wa_id)
select :'cot', 'Prueba 428', '59170428040', pg_temp.conv('59170428040'), 'interactivo', w from unnest(array['wamid.428A', 'wamid.428B']) w;
select pg_temp.verificar((select count(*) = 1 from public.tareas_comerciales where cotizacion_id = :'cot' and origen = 'cotizacion' and estado = 'pendiente'),
                         'A12 · dos envíos por WhatsApp de la misma cotización dejan una sola tarea pendiente');
update public.cotizaciones set emitida_en = null where id in (:'cot', :'cot2');
update public.cotizaciones set proximo_seguimiento = null where id = :'cot';
update public.configuracion set valor = '0' where clave = 'cotizacion_seguimiento_dias';
update public.cotizaciones set emitida_en = now() where id = :'cot';
select pg_temp.verificar((select proximo_seguimiento is null from public.cotizaciones where id = :'cot'),
                         'Interruptores · con cotizacion_seguimiento_dias en 0 no pone fecha');
update public.cotizaciones set emitida_en = null where id = :'cot';

-- ── Interruptor whatsapp_aviso_unico ────────────────────────────────────────────────────────
select pg_temp.msg('59170428030', '428.30a', 'entrante', 'cliente', 'Precio de afrecho', now() - interval '35 minutes');
update public.wa_conversaciones set tipo_contacto = 'prospecto', asignado_a = :'isa' where id = pg_temp.conv('59170428030');
insert into public.wa_alertas (conversacion_id, nivel, pendiente_desde, destinatario)
select id, 'aviso', pendiente_desde, :'isa' from public.wa_conversaciones where telefono = '59170428030';
update public.configuracion set valor = 'true' where clave = 'whatsapp_aviso_unico';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes_base(true) f where f.tipo = 'whatsapp_escalada' and f.ref_id = pg_temp.conv('59170428030')::text),
                         'A13 · con aviso único, la alarma de escalada sale solo cuando la bandeja escaló');
update public.configuracion set valor = 'false' where clave = 'whatsapp_aviso_unico';
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes_base(true) f where f.tipo = 'whatsapp_escalada' and f.ref_id = pg_temp.conv('59170428030')::text),
                         'Interruptores · con whatsapp_aviso_unico en falso vuelve el reloj de 30 min de antes');

-- ── Permisos ────────────────────────────────────────────────────────────────────────────────
select pg_temp.verificar(not has_function_privilege('anon', 'public.llamada_registrar(text, text, text, uuid, uuid, uuid, text, text, boolean, timestamptz)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_mi_turno(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_rescate_consultas(date)', 'execute')
                         and has_function_privilege('authenticated', 'public.wa_tablero_atencion(date, date)', 'execute')
                         and not has_function_privilege('authenticated', 'public.llamada_vence(timestamptz)', 'execute')
                         and not has_function_privilege('authenticated', 'public.cotizacion_seguimiento_por_defecto(uuid)', 'execute')
                         and not has_table_privilege('authenticated', 'public.llamadas_comerciales', 'insert')
                         and not has_table_privilege('anon', 'public.llamadas_comerciales', 'select'),
                         'llamadas, rescate, tablero y «Mi turno»: solo con sesión; ayudas internas sin acceso');

-- ── Limpieza ────────────────────────────────────────────────────────────────────────────────
create temp table convs as select id from public.wa_conversaciones where telefono like '59170428%';
delete from public.tareas_comerciales where conversacion_id in (select id from convs)
   or id in (select tarea_id from public.llamadas_comerciales where usuario_id = :'isa')
   or id in (select tarea_id from public.wa_solicitudes where responsable_id = :'isa')
   or (cotizacion_id = :'cot' and origen = 'cotizacion');
delete from public.wa_solicitudes where llamada_id in (select id from public.llamadas_comerciales where usuario_id = :'isa');
delete from public.llamadas_comerciales where usuario_id = :'isa';
delete from public.wa_alertas where conversacion_id in (select id from convs);
delete from public.prospectos where conversacion_id in (select id from convs);
delete from public.wa_conversaciones where id in (select id from convs);
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.usuarios set activo = false where id in (:'isa', :'ros', :'adm', :'log');
