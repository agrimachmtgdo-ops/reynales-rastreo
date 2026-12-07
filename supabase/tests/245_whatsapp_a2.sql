-- WhatsApp A2: alarma «WhatsApp urgente» y avisos al celular según horario.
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

-- Una conversación que espera respuesta, con su último análisis.
create function pg_temp.conversacion(tel text, prioridad text, asignada uuid, tipo text default null) returns uuid language plpgsql as $$
declare v uuid;
begin
  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', 'a2.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - interval '3 minutes')::bigint::text,
                       'text', jsonb_build_object('body', '¿Ya salió el camión?')),
    'entrante', 'cliente', tel, 'Prueba A2 ' || tel);
  select id into v from public.wa_conversaciones where telefono = tel;
  update public.wa_conversaciones set asignado_a = asignada, tipo_contacto = tipo,
         pendiente_desde = coalesce(pendiente_desde, now() - interval '3 minutes') where id = v;
  insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, resumen, prioridad, motivo_prioridad, requiere_respuesta)
  values (v, now() - interval '3 minutes', now() - interval '2 minutes', 'hecho', 'Pregunta si ya salió su camión.', prioridad,
          case when prioridad = 'urgente' then 'Cliente con pedido activo pregunta por su envío' end, true);
  return v;
end $$;
create function pg_temp.avisos(p_usuario uuid, p_nivel text default null) returns bigint language sql as $$
  select count(*) from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
    join public.alarmas a on a.id = p.alarma_id and a.tipo = 'whatsapp_urgente'
   where s.usuario_id = p_usuario and (p_nivel is null or p.nivel = p_nivel)
$$;
create function pg_temp.envejecer() returns void language sql as $$
  update public.alarma_push set creado_en = creado_en - interval '31 minutes';
$$;

insert into auth.users (email, raw_user_meta_data) values ('ger244@reynales.test', '{"nombre": "Gerente 244"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('com244@reynales.test', '{"nombre": "Comercial 244"}') returning id as com \gset
insert into auth.users (email, raw_user_meta_data) values ('log244@reynales.test', '{"nombre": "Logística 244"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
create temp table gerentes_antes as select id from public.usuarios where activo and perfiles && array['gerencia', 'administrador'] and id <> :'ger';
update public.usuarios set activo = false where id in (select id from gerentes_antes);
create temp table horario_antes as select valor from public.configuracion where clave = 'whatsapp_horario';
create temp table push_antes as select id from public.alarma_push;
-- Urgentes que dejaron otras pruebas: fuera del camino mientras dura esta.
create temp table urgentes_antes as select id from public.wa_analisis where prioridad = 'urgente' and correccion is null;
update public.wa_analisis set correccion = '{"prioridad": "normal"}' where id in (select id from urgentes_antes);
select public.wa_urgentes_sincronizar() \g /dev/null

select pg_temp.verificar((select nivel = 'urgente' and cierre = 'manual' from public.alarma_tipos where tipo = 'whatsapp_urgente'), 'tipo «WhatsApp urgente» creado');

-- Suscribirse: ahora también comercial; logística no.
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de($$select public.alarmas_suscribir('https://push.ejemplo/l244', repeat('p', 40), repeat('a', 16))$$) like '%comercial%', 'logística no activa avisos');
select pg_temp.como(:'com');
select public.alarmas_suscribir('https://push.ejemplo/c244', repeat('p', 40), repeat('a', 16)) \g /dev/null
select pg_temp.como(:'ger');
select public.alarmas_suscribir('https://push.ejemplo/g244', repeat('p', 40), repeat('a', 16)) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) = 2 from public.alarma_suscripciones where endpoint like 'https://push.ejemplo/%244' and activa), 'comercial y gerencia con avisos');

-- ── Fuera de horario: solo gerencia ────────────────────────────────────────────
update public.configuracion set valor = '{}'::jsonb where clave = 'whatsapp_horario';
select pg_temp.conversacion('59170244001', 'urgente', :'com') as c1 \gset
select pg_temp.conversacion('59170244002', 'normal', :'com') as cn \gset
select pg_temp.conversacion('59170244003', 'urgente', :'com', 'interno') as ci \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_urgente' and estado = 'abierta'
                            and ref_id in (:'c1', :'cn', :'ci')), 'solo el urgente de un cliente abre alarma (ni normal ni interno)');
select pg_temp.verificar((select titulo like 'WhatsApp · %' and enlace = '/comercial/whatsapp?c=' || :'c1' and detalle like '%pedido activo%'
                            from public.alarmas where tipo = 'whatsapp_urgente' and ref_id = :'c1'), 'con título, motivo y enlace a la conversación');
select pg_temp.verificar(pg_temp.avisos(:'ger', 'urgente') = 1 and pg_temp.avisos(:'com') = 0, 'fuera de horario el aviso va solo a gerencia');
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger') = 1, 'un solo aviso por conversación');

-- Otro urgente enseguida: espera los 15 min de separación.
select pg_temp.conversacion('59170244004', 'urgente', :'com') as c2 \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger') = 1, 'el segundo urgente espera 15 min (no satura el celular)');
select pg_temp.envejecer();
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger', 'urgente') = 2, 'pasados 15 min llega el segundo');
select pg_temp.envejecer();
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger', 'escalada') = 1, 'si sigue abierta, se repite una vez a los 30 min');
select pg_temp.envejecer();
select public.alarmas_encolar_push() \g /dev/null
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger', 'escalada') = 2 and pg_temp.avisos(:'ger') = 4, 'y nunca más de dos por conversación');

-- «No es urgente» y respuesta: la alarma se cierra sola.
update public.wa_analisis set correccion = '{"prioridad": "normal"}' where conversacion_id = :'c1';
update public.wa_conversaciones set pendiente_desde = null where id = :'c2';
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar((select count(*) = 2 from public.alarmas where tipo = 'whatsapp_urgente' and ref_id in (:'c1', :'c2')
                            and estado = 'resuelta' and resuelta_como = 'origen'), 'corregida o respondida: se cierra sola');
update public.wa_analisis set correccion = null where conversacion_id = :'c1';
select public.wa_urgentes_sincronizar() \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.alarmas where tipo = 'whatsapp_urgente' and ref_id = :'c1'),
                         'la misma espera no vuelve a abrir alarma');

-- ── En horario: a quien atiende; a los 30 min laborales, también gerencia ───────
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["00:00","23:59"]]'::jsonb) from generate_series(0, 7) d)
 where clave = 'whatsapp_horario';
select pg_temp.envejecer();
select pg_temp.conversacion('59170244005', 'urgente', :'com') as c3 \gset
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'com', 'urgente') = 1 and pg_temp.avisos(:'ger') = 4, 'en horario el aviso va a quien atiende');
update public.alarmas set creada_en = now() - interval '40 minutes' where tipo = 'whatsapp_urgente' and ref_id = :'c3';
select pg_temp.envejecer();
select public.alarmas_encolar_push() \g /dev/null
select pg_temp.verificar(pg_temp.avisos(:'ger', 'escalada') = 3, 'sin atender 30 min laborales: también a gerencia');

-- «Lo veo a las 8:00»: pospone (en horario, una hora).
set role authenticated;
select pg_temp.como(:'com');
select public.wa_urgente_posponer(:'c3') > now() as pospuesta \gset
reset role;
select pg_temp.verificar(:'pospuesta'::boolean and (select estado = 'pospuesta' from public.alarmas where tipo = 'whatsapp_urgente' and ref_id = :'c3' and estado <> 'resuelta'),
                         'quien atiende puede posponer la alarma');
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_urgente_posponer(%L)', :'c3')) is not null, 'logística no pospone');

-- Aviso de prueba.
select pg_temp.verificar(pg_temp.error_de('select public.wa_aviso_prueba()') like '%Activar avisos%', 'sin celular no hay prueba');
select pg_temp.como(:'ger');
select pg_temp.verificar(public.wa_aviso_prueba() = 1, 'la prueba sale a su celular');
select pg_temp.verificar(pg_temp.error_de('select public.wa_aviso_prueba()') like 'Ya se envió%', 'no se repite en el mismo minuto');
select pg_temp.verificar((select (e -> 'personas') @> jsonb_build_array(jsonb_build_object('nombre', 'Comercial 244', 'celulares', 1))
                            from (select public.wa_avisos_estado() as e) x), 'gerencia ve los celulares de cada persona');
select pg_temp.como(:'com');
select pg_temp.verificar((select (e ->> 'yo')::int = 1 and e -> 'personas' = 'null'::jsonb from (select public.wa_avisos_estado() as e) x),
                         'comercial solo ve lo suyo');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_aviso_prueba()', 'execute')
                         and not has_function_privilege('authenticated', 'public.wa_urgentes_encolar()', 'execute'), 'permisos');

-- Limpieza.
delete from public.alarma_push where id not in (select id from push_antes);
delete from public.alarmas where tipo in ('whatsapp_urgente', 'aviso_prueba') and (ref_id in (:'c1', :'c2', :'c3', :'cn', :'ci') or tipo = 'aviso_prueba');
delete from public.wa_analisis where conversacion_id in (:'c1', :'c2', :'c3', :'cn', :'ci');
delete from public.wa_mensajes where conversacion_id in (:'c1', :'c2', :'c3', :'cn', :'ci');
delete from public.wa_conversaciones where id in (:'c1', :'c2', :'c3', :'cn', :'ci');
delete from public.alarma_suscripciones where endpoint like 'https://push.ejemplo/%244';
update public.configuracion set valor = (select valor from horario_antes) where clave = 'whatsapp_horario';
update public.wa_analisis set correccion = null where id in (select id from urgentes_antes);
update public.usuarios set activo = true where id in (select id from gerentes_antes);
update public.usuarios set activo = false where id in (:'ger', :'com', :'log');
