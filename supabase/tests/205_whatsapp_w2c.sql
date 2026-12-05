-- W2c WhatsApp: modo de envío, registro de lo enviado desde el panel y mensaje fuera de horario.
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
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset

-- Modo prueba: solo administración envía.
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(not public.wa_puede_enviar(), 'en prueba, comercial no envía');
do $$ begin
  perform public.wa_configurar_envio('activo', null);
  raise exception 'FALLÓ: comercial cambió el modo';
exception when insufficient_privilege then raise notice 'ok - comercial no cambia el modo';
end $$;
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar(public.wa_puede_enviar(), 'en prueba, administración envía');
select pg_temp.verificar((public.wa_estado_bandeja() ->> 'envio_modo') = 'prueba', 'el estado muestra el modo');
select public.wa_configurar_envio('activo', null) \g /dev/null
reset role;
select pg_temp.como(:'isa');
set role authenticated;
select pg_temp.verificar(public.wa_puede_enviar(), 'activo: comercial envía');
reset role;

-- Respuesta desde el panel: cierra la espera y mide el tiempo con origen «panel».
create temp table _c as
  select id from public.wa_conversaciones where telefono is not null and not archivada order by creado_en limit 1;
update public.wa_conversaciones set pendiente_desde = now() - interval '10 minutes' where id = (select id from _c);
select public.wa_registrar_envio((select id from _c), 'wamid.W2C1', 'text', 'Buenos días, el precio es 480 Bs por quintal', :'ron') \g /dev/null
select pg_temp.verificar((select pendiente_desde is null from public.wa_conversaciones where id = (select id from _c)), 'la respuesta cierra la espera');
select pg_temp.verificar((select origen = 'panel' and enviado_por = :'ron' and direccion = 'saliente' and estado = 'enviado'
                            from public.wa_mensajes where wa_id = 'wamid.W2C1'), 'queda como enviada desde el panel por quien respondió');
select pg_temp.verificar(exists (select 1 from public.wa_tiempos where conversacion_id = (select id from _c) and origen = 'panel'),
                         'el tiempo de respuesta se mide');

-- Mensaje automático: no toca la espera ni los tiempos.
update public.wa_conversaciones set pendiente_desde = now() - interval '2 minutes' where id = (select id from _c);
create temp table _t as select count(*) n from public.wa_tiempos where conversacion_id = (select id from _c);
select public.wa_registrar_envio((select id from _c), 'wamid.W2C2', 'text',
  (select valor #>> '{}' from public.configuracion where clave = 'whatsapp_fuera_horario'), null, null, true) \g /dev/null
select pg_temp.verificar((select pendiente_desde is not null and fuera_horario_en is not null from public.wa_conversaciones where id = (select id from _c)),
                         'el mensaje automático no cierra la espera');
select pg_temp.verificar((select count(*) from public.wa_tiempos where conversacion_id = (select id from _c)) = (select n from _t),
                         'ni cuenta como respuesta');

-- Plantilla: queda el nombre.
select public.wa_registrar_envio((select id from _c), 'wamid.W2C3', 'template', 'Hola, le escribimos de Industrias Reynales', :'ron', 'seguimiento_cotizacion') \g /dev/null
select pg_temp.verificar((select tipo = 'template' and plantilla = 'seguimiento_cotizacion' from public.wa_mensajes where wa_id = 'wamid.W2C3'),
                         'el envío con plantilla guarda su nombre');

-- Fuera de horario apagado: nadie en la lista; recién enviado: tampoco.
select pg_temp.verificar(not exists (select 1 from public.wa_fuera_horario_pendientes()), 'apagado: no se envía');
update public.configuracion set valor = 'true'::jsonb where clave = 'whatsapp_fuera_horario_activo';
select pg_temp.verificar(not exists (select 1 from public.wa_fuera_horario_pendientes() where conversacion_id = (select id from _c)),
                         'no se repite antes de 12 h');
update public.configuracion set valor = 'false'::jsonb where clave = 'whatsapp_fuera_horario_activo';

-- Permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean)', 'execute'),
                         'el panel no registra envíos por su cuenta');
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_puede_enviar()', 'execute'), 'anon sin acceso');
update public.configuracion set valor = to_jsonb('prueba'::text) where clave = 'whatsapp_envio_modo';
update public.wa_mensajes set plantilla = null where wa_id = 'wamid.W2C3';
drop table _c, _t;
