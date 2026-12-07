-- WhatsApp A3 (reducido): resumen de la mañana y aviso 7:30.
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

-- Volumen dicho en texto → toneladas.
select pg_temp.verificar(public.wa_volumen_t('3 camiones') = 87 and public.wa_volumen_t('60 t') = 60 and public.wa_volumen_t('30 qq') = 1.38
                         and public.wa_volumen_t('2,5 toneladas') = 2.5 and public.wa_volumen_t('algunos') is null, 'volumen en toneladas');

insert into auth.users (email, raw_user_meta_data) values ('ger246@reynales.test', '{"nombre": "Gerente 246"}') returning id as ger \gset
insert into auth.users (email, raw_user_meta_data) values ('com246@reynales.test', '{"nombre": "Comercial 246"}') returning id as com \gset
insert into auth.users (email, raw_user_meta_data) values ('otr246@reynales.test', '{"nombre": "Otra 246"}') returning id as otr \gset
insert into auth.users (email, raw_user_meta_data) values ('log246@reynales.test', '{"nombre": "Logística 246"}') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otr');
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
create temp table horario_antes as select valor from public.configuracion where clave = 'whatsapp_horario';
create temp table push_antes as select id from public.alarma_push;
update public.configuracion set valor = (select jsonb_object_agg(d::text, '[["08:00","18:00"]]'::jsonb) from generate_series(1, 7) d)
 where clave = 'whatsapp_horario';
-- Aislar la prueba: los análisis que dejaron otras pruebas se corren 60 días atrás (según la hora en que corre
-- la suite, alguno caía dentro del periodo de la noche y cambiaba las cifras). Se devuelven al final.
create temp table analisis_antes as select id, hasta_momento from public.wa_analisis;
update public.wa_analisis set hasta_momento = hasta_momento - interval '60 days' where id in (select id from analisis_antes);
select desde, hasta from public.wa_resumen_periodo((now() at time zone 'America/La_Paz')::date) \gset
select pg_temp.verificar(:'desde'::timestamptz < :'hasta'::timestamptz
                         and (:'desde'::timestamptz at time zone 'America/La_Paz')::time = '18:00', 'periodo: desde el último cierre de un día anterior');

-- Conversaciones de la noche, cada una con su análisis.
create function pg_temp.conv(tel text, nombre text, prioridad text, intencion text, datos jsonb, asignada uuid, pendiente boolean,
                             minuto integer default 5) returns uuid language plpgsql as $$
declare v uuid;
begin
  perform public.wa_guardar_mensaje(
    jsonb_build_object('id', 'a3.' || tel, 'type', 'text', 'timestamp', extract(epoch from now() - interval '1 day')::bigint::text,
                       'text', jsonb_build_object('body', 'Hola')),
    'entrante', 'cliente', tel, nombre);
  select id into v from public.wa_conversaciones where telefono = tel;
  update public.wa_conversaciones set asignado_a = asignada, pendiente_desde = case when pendiente then now() - interval '1 hour' end where id = v;
  insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, resumen, prioridad, intencion, requiere_respuesta, datos, costo_usd)
  values (v, current_setting('a3.desde')::timestamptz, current_setting('a3.desde')::timestamptz + make_interval(mins => minuto), 'hecho',
          'Resumen ' || nombre, prioridad, intencion, prioridad <> 'no_requiere', datos, 0.02);
  return v;
end $$;
select set_config('a3.desde', :'desde', false) \g /dev/null
select pg_temp.conv('59170246001', 'Juana', 'urgente', 'reclamo', '{}', :'com', true) as c1 \gset
select pg_temp.conv('51944246002', 'Juliaca', 'normal', 'cotizar', '{"producto": "harina integral", "volumen": "3 camiones", "destino": "Puno"}', null, true) as c2 \gset
select pg_temp.conv('59170246003', 'Completo', 'normal', 'cotizar', '{"producto": "harina", "volumen": "60 t", "destino": "Desaguadero", "presentacion": "granel"}', :'com', true, 9) as c3 \gset
select pg_temp.conv('59170246004', 'Cecilia', 'normal', 'consulta_envio', '{}', :'otr', true) as c4 \gset
select pg_temp.conv('59170246005', 'Gracias', 'no_requiere', 'cierre', '{}', null, false) as c5 \gset
-- Fuera del periodo (antes del cierre): no cuenta.
select pg_temp.conv('59170246006', 'Viejo', 'urgente', 'reclamo', '{}', null, true, -120) as c6 \gset

set role authenticated;
select pg_temp.como(:'ger');
select public.wa_resumen_manana() as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'conversaciones')::int = 5 and (:'r'::jsonb ->> 'urgentes')::int = 1
                         and (:'r'::jsonb ->> 'cotizar')::int = 2 and (:'r'::jsonb ->> 'envio_pago')::int = 1
                         and (:'r'::jsonb ->> 'no_requiere')::int = 1, 'gerencia: cifras de la noche (lo de antes del cierre no cuenta)');
select pg_temp.verificar((:'r'::jsonb ->> 'cotizar_toneladas')::numeric = 147 and (:'r'::jsonb ->> 'cotizar_completos')::int = 1,
                         'cotizar: toneladas pedidas y cuántas con datos completos');
select pg_temp.verificar((select array_agg(x ->> 'nombre' order by ord) from jsonb_array_elements(:'r'::jsonb -> 'lista') with ordinality t(x, ord))
                           = array['Juana', 'Completo', 'Juliaca', 'Cecilia'],
                         'orden sugerido: urgente → cotizar completo → cotizar con faltantes → envío (sin los que no requieren)');
select pg_temp.verificar((select x -> 'faltan' = '["presentación"]'::jsonb from jsonb_array_elements(:'r'::jsonb -> 'lista') x where x ->> 'nombre' = 'Juliaca'),
                         'dice qué falta para cotizar');
select pg_temp.verificar((:'r'::jsonb ->> 'costo_periodo')::numeric = 0.10, 'costo del análisis del periodo');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'reparto') = 3, 'reparto de lo pendiente por persona');
-- Comercial: lo suyo y lo sin asignar.
select pg_temp.como(:'com');
select public.wa_resumen_manana() as rc \gset
select pg_temp.verificar((:'rc'::jsonb ->> 'conversaciones')::int = 4 and (:'rc'::jsonb ->> 'envio_pago')::int = 0, 'comercial no ve las conversaciones de otra');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de('select public.wa_resumen_manana()') like 'Solo%', 'logística no ve el resumen');
reset role;

-- Aviso 7:30: solo a gerencia, una vez por día, nunca en domingo.
insert into public.alarma_suscripciones (usuario_id, endpoint, p256dh, auth, activa)
values (:'ger', 'https://push.ejemplo/g246', repeat('p', 40), repeat('a', 16), true),
       (:'com', 'https://push.ejemplo/c246', repeat('p', 40), repeat('a', 16), true);
delete from public.alarmas where tipo = 'whatsapp_resumen' and ref_id = ((now() at time zone 'America/La_Paz')::date)::text;
select extract(isodow from (now() at time zone 'America/La_Paz')::date) = 7 as domingo \gset
select case when :'domingo'::boolean then public.wa_resumen_avisar() else 0 end as n_auto \gset
select public.wa_resumen_avisar(true) as n \gset
select pg_temp.verificar((not :'domingo'::boolean or :'n_auto'::int = 0) and :'n'::int >= 1 and not exists (select 1 from public.alarma_push p join public.alarma_suscripciones s on s.id = p.suscripcion_id
                                                                   join public.alarmas a on a.id = p.alarma_id and a.tipo = 'whatsapp_resumen'
                                                                  where s.usuario_id = :'com'),
                         'aviso del resumen a gerencia, no a comercial (domingo no se envía)');
select pg_temp.verificar((select titulo = 'Resumen WhatsApp: 1 urgente sin responder, 2 quieren cotizar (~147 t)'
                                                   and enlace = '/comercial/whatsapp/resumen' and estado = 'resuelta'
                                                  from public.alarmas where tipo = 'whatsapp_resumen' and ref_id = ((now() at time zone 'America/La_Paz')::date)::text),
                         'texto del aviso y enlace al resumen; no queda abierto en Pendientes');
select pg_temp.verificar(public.wa_resumen_avisar(true) = 0, 'un solo aviso por mañana');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_resumen_avisar(boolean)', 'execute')
                         and not has_function_privilege('anon', 'public.wa_resumen_manana(date)', 'execute'), 'permisos');

-- Limpieza.
delete from public.alarma_push where id not in (select id from push_antes);
delete from public.alarmas where tipo = 'whatsapp_resumen';
delete from public.alarma_suscripciones where endpoint like 'https://push.ejemplo/%246';
delete from public.wa_analisis where conversacion_id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.wa_mensajes where conversacion_id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
delete from public.wa_conversaciones where id in (:'c1', :'c2', :'c3', :'c4', :'c5', :'c6');
update public.configuracion set valor = (select valor from horario_antes) where clave = 'whatsapp_horario';
update public.wa_analisis w set hasta_momento = a.hasta_momento from analisis_antes a where a.id = w.id;
update public.usuarios set activo = false where id in (:'ger', :'com', :'otr', :'log');
