-- WhatsApp «Avisos confiables» (entrega 1): quién recibe fuera de horario, escalada única con suplente del día,
-- urgente ampliado, vigilancia del gasto y de los fallos de la IA, tareas del Centro de alarmas sin choque.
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
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

create function pg_temp.conversacion(tel text, prioridad text, asignada uuid, tipo text, texto text, espera interval)
returns uuid language plpgsql as $$
declare v uuid;
begin
  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', 'e1.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - espera)::bigint::text,
                       'text', jsonb_build_object('body', texto)),
    'entrante', 'cliente', tel, 'Prueba E1 ' || tel);
  select id into v from public.wa_conversaciones where telefono = tel;
  update public.wa_conversaciones set asignado_a = asignada, tipo_contacto = tipo, pendiente_desde = now() - espera where id = v;
  if prioridad is not null then
    insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, resumen, prioridad, motivo_prioridad, requiere_respuesta)
    values (v, now() - espera, now() - espera + interval '10 seconds', 'hecho', 'Prueba E1.', prioridad,
            case when prioridad = 'urgente' then 'Reclamo' end, true);
  end if;
  return v;
end $$;
create function pg_temp.avisos(p_usuario uuid, p_tipo text default 'whatsapp_urgente', p_nivel text default null) returns bigint language sql as $$
  select count(*) from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
    join public.alarmas a on a.id = p.alarma_id and a.tipo = p_tipo
   where s.usuario_id = p_usuario and (p_nivel is null or p.nivel = p_nivel)
$$;

insert into auth.users (email, raw_user_meta_data) values ('ron247@reynales.test', '{"nombre": "Admin 247"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('ger247@reynales.test', '{"nombre": "Gerente 247"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('isa247@reynales.test', '{"nombre": "Isabel 247"}') returning id as isa \gset
insert into auth.users (email, raw_user_meta_data) values ('ros247@reynales.test', '{"nombre": "Rosalia 247"}') returning id as ros \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'isa', :'ros');

create temp table conf_antes as select clave, valor from public.configuracion
 where clave in ('whatsapp_horario', 'whatsapp_escalar_a', 'whatsapp_escalar_min', 'whatsapp_avisos', 'whatsapp_analisis');
create temp table push_antes as select id from public.alarma_push;
create temp table urgentes_antes as select id from public.wa_analisis where prioridad = 'urgente' and correccion is null;
update public.wa_analisis set correccion = '{"prioridad": "normal"}' where id in (select id from urgentes_antes);
create temp table hoy as select (now() at time zone 'America/La_Paz')::date as fecha,
  (select row(responsable, respaldo)::text from public.wa_turno_cambios where fecha = (now() at time zone 'America/La_Paz')::date) as antes;
delete from public.wa_turno_cambios where fecha = (select fecha from hoy);
insert into public.wa_turno_cambios (fecha, responsable, respaldo) values ((select fecha from hoy), :'isa', :'ros');
insert into public.configuracion (clave, valor) values ('whatsapp_escalar_a', to_jsonb(:'adm'::text))
on conflict (clave) do update set valor = excluded.valor;

-- ── Configuración ──────────────────────────────────────────────────────────────
select pg_temp.verificar((public.wa_avisos_config() ->> 'escalar_min')::int = 30, 'una sola escalada: 30 min para bandeja y celular');
select pg_temp.verificar(public.wa_escalar_final() = :'adm', '«después pasa a» sale de la configuración');
select pg_temp.verificar(public.wa_suplente_del_dia(:'isa') = :'ros' and public.wa_suplente_del_dia(:'ros') = :'isa',
                         'suplente del día: la pareja de turno');

set role authenticated;
select pg_temp.como(:'isa');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_avisos_guardar(array[%L]::uuid[])', :'isa')) like 'Solo administración%',
                         'comercial no cambia quién recibe');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de('select public.wa_avisos_guardar(array[]::uuid[])') like 'Marque al menos%', 'la lista no puede quedar vacía');
select public.wa_avisos_guardar(array[:'adm']::uuid[]) \g /dev/null
select public.alarmas_suscribir('https://push.ejemplo/a247', repeat('p', 40), repeat('a', 16)) \g /dev/null
select pg_temp.como(:'ger');
select public.alarmas_suscribir('https://push.ejemplo/g247', repeat('p', 40), repeat('a', 16)) \g /dev/null
select pg_temp.como(:'isa');
select public.alarmas_suscribir('https://push.ejemplo/i247', repeat('p', 40), repeat('a', 16)) \g /dev/null
select pg_temp.como(:'ros');
select public.alarmas_suscribir('https://push.ejemplo/r247', repeat('p', 40), repeat('a', 16)) \g /dev/null
select pg_temp.como(:'adm');
select pg_temp.verificar((select (e -> 'reciben') = jsonb_build_array(:'adm') and (e -> 'personas') @> jsonb_build_array(jsonb_build_object('nombre', 'Admin 247', 'recibe', true))
                            from (select public.wa_avisos_estado() as e) x), 'Reglas muestra quién recibe');
reset role;
select pg_temp.verificar(public.wa_avisos_reciben() = array[:'adm']::uuid[], 'reciben: solo el administrador elegido');

-- ── Fuera de horario: a la lista (administrador), no a toda gerencia ────────────
update public.configuracion set valor = '{}'::jsonb where clave = 'whatsapp_horario';
select pg_temp.conversacion('59170247001', 'urgente', :'isa', 'cliente', 'Llegó mal la carga', interval '3 minutes') as c1 \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'adm') = 1 and pg_temp.avisos(:'ger') = 0 and pg_temp.avisos(:'isa') = 0,
                         'de noche el urgente suena solo a quien está en la lista (aunque sea administrador)');
update public.wa_conversaciones set pendiente_desde = null where id = :'c1';
select public.alarmas_encolar_push() \g /dev/null

-- ── En horario: suplente a los 30 min, «después pasa a» a los 60 ───────────────
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(0, 7) d)
 where clave = 'whatsapp_horario';
update public.alarma_push set creado_en = creado_en - interval '31 minutes';
select pg_temp.conversacion('59170247002', null, :'isa', 'cliente', 'Hola, consulta', interval '35 minutes') as c2 \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where conversacion_id = :'c2' and nivel = 'escalada' and destinatario = :'ros')
                         and not exists (select 1 from public.wa_alertas where conversacion_id = :'c2' and nivel = 'gerencia'),
                         'bandeja: a los 30 min pasa a la suplente del día');
update public.wa_conversaciones set pendiente_desde = pendiente_desde - interval '30 minutes' where id = :'c2';
update public.wa_alertas set pendiente_desde = pendiente_desde - interval '30 minutes' where conversacion_id = :'c2';
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.wa_alertas where conversacion_id = :'c2' and nivel = 'gerencia' and destinatario = :'adm'),
                         'bandeja: a los 60 min pasa a «después pasa a»');
select pg_temp.verificar((select destinatario = :'adm' from public.wa_escalada_actual(:'c2', (select pendiente_desde from public.wa_conversaciones where id = :'c2'))),
                         'la bandeja muestra la última escalada');
-- Si la conversación es de quien es la última escalada, no se escala a sí misma.
select pg_temp.verificar(not exists (select 1 from public.wa_escalada_destinos(:'adm', 90) where destinatario = :'adm'),
                         'nunca escala a quien ya atiende');
-- Sin clasificar: avisa pero no escala (igual que antes).
select pg_temp.conversacion('59170247003', null, :'isa', null, 'Hola', interval '40 minutes') as c3 \gset
select public.wa_revisar_alertas() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.wa_alertas where conversacion_id = :'c3' and nivel in ('escalada', 'gerencia')),
                         'sin clasificar no escala');

-- Celular: urgente en horario a quien atiende; 30 min → suplente; 60 min → «después pasa a».
select pg_temp.conversacion('59170247004', 'urgente', :'isa', 'cliente', 'Reclamo', interval '2 minutes') as c4 \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'isa', 'whatsapp_urgente', 'urgente') = 1, 'en horario suena a quien atiende');
update public.alarmas set creada_en = now() - interval '35 minutes' where tipo = 'whatsapp_urgente' and ref_id = :'c4' and estado <> 'resuelta';
update public.alarma_push set creado_en = creado_en - interval '31 minutes';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ros', 'whatsapp_urgente', 'escalada') = 1 and pg_temp.avisos(:'ger') = 0,
                         'celular: a los 30 min a la suplente (no a toda gerencia)');
update public.alarmas set creada_en = now() - interval '65 minutes' where tipo = 'whatsapp_urgente' and ref_id = :'c4' and estado <> 'resuelta';
update public.alarma_push set creado_en = creado_en - interval '31 minutes';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'adm', 'whatsapp_urgente', 'escalada') = 1, 'celular: a los 60 min a «después pasa a»');
update public.wa_conversaciones set pendiente_desde = null where id in (:'c2', :'c3', :'c4');
select public.alarmas_encolar_push() \g /dev/null
select public.wa_revisar_alertas() \g /dev/null

-- ── Urgente ampliado ───────────────────────────────────────────────────────────
insert into public.clientes (razon_social, pais) values ('Cliente 247', 'PE') returning id as cli \gset
insert into public.clientes (razon_social, pais) values ('Cliente 247 sin camión', 'PE') returning id as cli2 \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'fab', :'puno') returning id as mis \gset
select pg_temp.conversacion('59170247005', null, null, 'cliente', '¿Dónde está el chofer? No llega a la descarga', interval '2 minutes') as c5 \gset
select pg_temp.conversacion('59170247006', null, null, 'cliente', '¿Cómo va mi pedido?', interval '2 minutes') as c6 \gset
update public.wa_conversaciones set cliente_id = :'cli' where id = :'c5';
update public.wa_conversaciones set cliente_id = :'cli2' where id = :'c6';
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c5', 'consulta_envio', null) = 'Cliente con camión o envío reciente pregunta por él',
                         'cliente con camión en los últimos 15 días que pregunta por él: urgente (sin pedido cargado)');
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c6', 'consulta_envio', null) is null,
                         'sin camión ni pedido: no es urgente');
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado)
values (:'c5', now() - interval '3 minutes', now(), 'pendiente');
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c5', 'otro', null) = 'Cliente habla de chofer, camión, descarga o frontera',
                         'cliente que habla de chofer o descarga: urgente');
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c5', 'cierre', null) is null, 'pero un cierre («gracias») no');
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c6', 'otro', null) is null, 'sin esas palabras, no');
select pg_temp.verificar(public.wa_analisis_motivo_urgente(:'c6', 'reclamo', null) = 'Reclamo', 'las reglas de antes siguen');
delete from public.wa_analisis where conversacion_id = :'c5' and estado = 'pendiente';
update public.wa_conversaciones set pendiente_desde = null where id in (:'c5', :'c6');

-- ── Gasto y fallos de la IA ────────────────────────────────────────────────────
update public.configuracion set valor = valor || jsonb_build_object('activo', true, 'apagado_motivo', null,
       'limite_usd', round(public.wa_analisis_gasto_mes() + 5, 2))
 where clave = 'whatsapp_analisis';
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, costo_usd)
values (:'c6', now() - interval '1 hour', now() - interval '1 hour', 'hecho', 4.2) returning id as caro \gset
select public.alarmas_encolar_push() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_ia_gasto'
                            and ref_id = to_char(now() at time zone 'America/La_Paz', 'YYYY-MM')),
                         'al 80 % del límite: una alarma en Pendientes (una vez por mes)');
select pg_temp.verificar(pg_temp.avisos(:'adm', 'whatsapp_ia_gasto') = 1 and pg_temp.avisos(:'ger', 'whatsapp_ia_gasto') = 0,
                         'y el aviso llega al celular de quien recibe');
update public.configuracion set valor = valor || jsonb_build_object('activo', false, 'apagado_motivo', 'limite', 'apagado_en', now())
 where clave = 'whatsapp_analisis';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_ia_apagada' and estado = 'abierta' and nivel = 'urgente')
                         and pg_temp.avisos(:'adm', 'whatsapp_ia_apagada') = 1, 'apagado por el límite: alarma urgente y aviso');
select pg_temp.verificar(not (public.wa_analisis_config() ->> 'activo')::boolean, 'en el mismo mes sigue apagado');
-- Mes nuevo (apagado el mes pasado y sin gasto en este): se enciende solo.
delete from public.wa_analisis where id = :'caro';
update public.configuracion set valor = valor || jsonb_build_object('apagado_en', now() - interval '40 days') where clave = 'whatsapp_analisis';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((public.wa_analisis_config() ->> 'activo')::boolean and public.wa_analisis_config() ->> 'apagado_motivo' is null,
                         'el día 1 se vuelve a encender solo');
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_apagada' and estado <> 'resuelta'),
                         'y la alarma de apagado se cierra');
-- Si lo apagó una persona, no se enciende solo.
update public.configuracion set valor = valor || jsonb_build_object('activo', false, 'apagado_motivo', 'manual', 'apagado_en', now() - interval '40 days')
 where clave = 'whatsapp_analisis';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not (public.wa_analisis_config() ->> 'activo')::boolean, 'apagado a mano: no se enciende solo');

insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, error, creado_en)
select :'c6', now(), now(), 'error', 'Anthropic 401: clave inválida', now() + make_interval(mins => g) from generate_series(1, 2) g;
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_fallos' and estado <> 'resuelta'), '2 fallos: todavía no avisa');
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, error, creado_en)
values (:'c6', now(), now(), 'error', 'Anthropic 401: clave inválida', now() + interval '3 minutes');
select public.alarmas_encolar_push() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_ia_fallos' and estado = 'abierta' and detalle like '%clave inválida%'),
                         '3 fallos seguidos: una alarma urgente con el error');
select pg_temp.verificar(pg_temp.avisos(:'adm', 'whatsapp_ia_fallos') = 1, 'y suena en el celular de quien recibe');
insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, creado_en)
values (:'c6', now(), now(), 'hecho', now() + interval '4 minutes');
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'whatsapp_ia_fallos' and estado <> 'resuelta'),
                         'al volver a funcionar se cierra sola');

-- ── Resumen 7:30 y tareas del Centro de alarmas ────────────────────────────────
select pg_temp.verificar(pg_get_functiondef('public.wa_resumen_avisar(boolean)'::regprocedure) like '%wa_avisos_push%',
                         'el resumen de las 7:30 va a la lista «quién recibe»');
select pg_temp.verificar(public.alarmas_sincronizar_cron() >= 0 and public.alarmas_sincronizar_cron(true) >= 0,
                         'las tareas del Centro de alarmas corren por turno (sin choque)');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_ia_vigilar()', 'execute')
                         and not has_function_privilege('anon', 'public.wa_avisos_guardar(uuid[])', 'execute')
                         and has_function_privilege('authenticated', 'public.wa_avisos_guardar(uuid[])', 'execute'), 'permisos');

-- Limpieza.
delete from public.alarma_push where id not in (select id from push_antes);
delete from public.alarmas where tipo in ('whatsapp_ia_gasto', 'whatsapp_ia_apagada', 'whatsapp_ia_fallos')
   or (tipo = 'whatsapp_urgente' and ref_id in (:'c1', :'c4'));
delete from public.wa_alertas where conversacion_id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.wa_analisis where conversacion_id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.wa_mensajes where conversacion_id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.wa_conversaciones where id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.misiones where id = :'mis';
delete from public.clientes where id in (:'cli', :'cli2');
delete from public.alarma_suscripciones where endpoint like 'https://push.ejemplo/%247';
delete from public.wa_turno_cambios where fecha = (select fecha from hoy);
update public.configuracion c set valor = a.valor from conf_antes a where a.clave = c.clave;
update public.wa_analisis set correccion = null where id in (select id from urgentes_antes);
update public.usuarios set activo = false where id in (:'adm', :'ger', :'isa', :'ros');
