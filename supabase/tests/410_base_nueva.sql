-- Fase 0 · parte C · Base nueva sin rastros de la actual: módulos, lista de tareas y permisos
-- (en la base de pruebas de siempre, que no tiene pg_cron ni Vault; con ellos lo prueba 415_base_nueva.sh).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('admin410@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com410@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

-- 1 · Módulos y lista de tareas tal como quedan en la base actual.
select pg_temp.verificar((select count(*) = 7 and bool_and(activo) from public.configuracion_modulos),
  'siete módulos, todos activos en la base actual');
select pg_temp.verificar((select array_agg(modulo order by modulo) from public.configuracion_modulos)
  = '{acopio,alarmas,comercial,despacho,inteligencia_mercado,planta,whatsapp}'::text[],
  'los módulos son despacho, planta, acopio, comercial, whatsapp, inteligencia_mercado y alarmas');
select pg_temp.verificar((select count(*) from public.tareas_programadas) = 20, 'la lista tiene las 20 tareas de pg_cron');
select pg_temp.verificar((select count(*) from public.tareas_programadas where comando ~ 'supabase\.co') = 0,
  'ninguna tarea de la lista tiene una dirección escrita');
select pg_temp.verificar((select count(*) from public.tareas_programadas where position('public.url_proyecto()' in comando) > 0) = 12,
  'las 12 tareas que llaman funciones del servidor usan url_proyecto()');
select pg_temp.verificar((select bool_and(encendida) from public.tareas_programadas),
  'sin pg_cron (pruebas locales) todas quedan encendidas en la lista');
select pg_temp.verificar((select count(*) from public.tareas_programadas t
                           where t.modulo is not null
                             and not exists (select 1 from public.configuracion_modulos m where m.modulo = t.modulo)) = 0,
  'cada tarea con módulo apunta a un módulo existente');
select pg_temp.verificar((select string_agg(nombre, ',' order by nombre) from public.tareas_programadas where modulo = 'inteligencia_mercado')
  = 'mercado-analisis,mercado-sunat,mercado-sunat-inicial', 'la SUNAT y el análisis con IA son del módulo inteligencia_mercado');
select pg_temp.verificar((select count(*) from public.tareas_programadas where modulo = 'whatsapp') = 8,
  'las 8 tareas de WhatsApp son del módulo whatsapp');

-- 2 · Dirección de la base y programación sin pg_cron.
select pg_temp.verificar(public.url_proyecto() is null, 'sin Vault, url_proyecto() es null');
select pg_temp.verificar((select count(*) = 20 and bool_and(estado = 'sin_pg_cron') from public.programar_tareas()),
  'sin pg_cron, programar_tareas() informa cada tarea como sin_pg_cron y no falla');
select pg_temp.verificar(public.tarea_sin_direccion($c$select net.http_post(url := 'https://abc123.supabase.co/functions/v1/x-y', body := '{}'::jsonb)$c$)
  = $c$select net.http_post(url := public.url_proyecto() || '/functions/v1/x-y', body := '{}'::jsonb)$c$,
  'tarea_sin_direccion() cambia la dirección escrita por url_proyecto()');
select pg_temp.verificar(public.tarea_sin_direccion('select public.revisar_sin_contacto()') = 'select public.revisar_sin_contacto()',
  'tarea_sin_direccion() no toca un comando sin dirección');
-- Solo https://<20 letras y números>.supabase.co (se aceptan mayúsculas, espacios y una barra al final).
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_url_proyecto(%L)', u)) like '22023 Escriba la dirección de la base así%',
  'guardar_url_proyecto(): se rechaza «' || coalesce(u, 'null') || '» con un error claro')
  from unnest(array[
    'http://abcdefghij0123456789.supabase.co',           -- http
    'https://abcdefghij0123456789.supabase.co/rest',      -- con ruta
    'https://abcdefghij0123456789.supabase.co/functions/v1',
    'https://nueva.supabase.co',                          -- referencia corta
    'https://abcdefghij0123456789x.supabase.co',          -- referencia de 21
    'https://abcdefghij-123456789.supabase.co',           -- con guion
    'https://abcdefghij0123456789.supabase.co.otro.com',  -- otro dominio
    'https://abcdefghij0123456789.mi-dominio.com',
    'https://abcdefghij0123456789.supabase.co:8443',
    '', null]) u;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_url_proyecto(' HTTPS://ABCDEFGHIJ0123456789.supabase.co/ ')$$) like '%no tiene Vault%',
  'guardar_url_proyecto(): una dirección bien escrita pasa la revisión (aquí falla solo por no tener Vault)');

-- ¿Base en uso? Con datos de trabajo (la base de pruebas ya tiene misiones), no con usuarios.
select pg_temp.verificar(public.base_con_datos_de_trabajo() is not null, 'base_con_datos_de_trabajo(): la base de pruebas tiene datos de trabajo');

-- 3 · Permisos: nada para anon; el administrador cambia módulos; nadie escribe directo.
select pg_temp.verificar(not has_function_privilege('anon', p.oid, 'execute'), 'anon no ejecuta ' || p.oid::regprocedure::text)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('url_proyecto', 'guardar_url_proyecto', 'programar_tareas', 'cambiar_modulo', 'modulo_activo',
                     'tarea_sin_direccion', 'mercado_terminar_carga_inicial', 'base_con_datos_de_trabajo');
select pg_temp.verificar(not has_function_privilege('authenticated', p.oid, 'execute'), 'una sesión no ejecuta ' || p.oid::regprocedure::text)
  from pg_proc p
 where p.pronamespace = 'public'::regnamespace
   and p.proname in ('url_proyecto', 'guardar_url_proyecto', 'programar_tareas', 'tarea_sin_direccion', 'mercado_terminar_carga_inicial',
                     'base_con_datos_de_trabajo');
select pg_temp.verificar((select bool_and(prosecdef and exists (select 1 from unnest(proconfig) c where c like 'search_path=%'))
                            from pg_proc where pronamespace = 'public'::regnamespace
                             and proname in ('url_proyecto', 'guardar_url_proyecto', 'programar_tareas', 'cambiar_modulo', 'modulo_activo')),
  'las funciones SECURITY DEFINER nuevas fijan search_path');
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class
                           where oid in ('public.configuracion_modulos'::regclass, 'public.tareas_programadas'::regclass)),
  'las dos tablas nuevas tienen seguridad por filas');

set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.configuracion_modulos') like '42501%', 'anon no lee los módulos');
reset role;

set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.configuracion_modulos) = 7, 'el personal lee los módulos (para el menú)');
select pg_temp.verificar((select count(*) from public.tareas_programadas) = 0, 'quien no es administrador no ve la lista de tareas');
select pg_temp.verificar(public.modulo_activo('whatsapp') and public.modulo_activo('no_existe'), 'modulo_activo(): activo y desconocido = activo');
select pg_temp.verificar(pg_temp.error_de($$select public.cambiar_modulo('whatsapp', false)$$) = '42501 Solo el administrador prende o apaga módulos.',
  'quien no es administrador no apaga módulos');
select pg_temp.verificar(pg_temp.error_de($$update public.configuracion_modulos set activo = false$$) like '42501%',
  'nadie cambia los módulos directo en la tabla');
select pg_temp.verificar(pg_temp.error_de($$select * from public.programar_tareas()$$) like '42501%',
  'una sesión no llama a programar_tareas()');

select pg_temp.como(:'adm');
select pg_temp.verificar((select count(*) from public.tareas_programadas) = 20, 'el administrador ve la lista de tareas');
select pg_temp.verificar(pg_temp.error_de($$select public.cambiar_modulo('no_existe', false)$$) = 'P0001 El módulo «no_existe» no existe.',
  'módulo desconocido: error claro');
select pg_temp.verificar(pg_temp.error_de($$select public.cambiar_modulo('whatsapp', null)$$) like '%Indique si el módulo%',
  'sin decir activo o apagado: error claro');
select (public.cambiar_modulo('whatsapp', false)) as r \gset
select pg_temp.verificar((:'r')::jsonb ->> 'activo' = 'false' and jsonb_array_length((:'r')::jsonb -> 'tareas') = 20
  and (select count(*) from jsonb_array_elements((:'r')::jsonb -> 'tareas') e where e ->> 'estado' = 'sin_pg_cron') = 20,
  'el administrador apaga WhatsApp y recibe el estado de las tareas');
select pg_temp.verificar(not public.modulo_activo('whatsapp')
  and (select actualizado_por = :'adm' from public.configuracion_modulos where modulo = 'whatsapp'),
  'el módulo queda apagado y registra quién lo cambió');
select public.cambiar_modulo('whatsapp', true) \g /dev/null
select pg_temp.verificar(public.modulo_activo('whatsapp'), 'y lo vuelve a prender');
reset role;
select set_config('request.jwt.claims', '', false) \g /dev/null

-- 4 · La carga inicial de la SUNAT, al terminar, queda detenida en la lista.
select public.mercado_terminar_carga_inicial() \g /dev/null
select pg_temp.verificar((select not encendida from public.tareas_programadas where nombre = 'mercado-sunat-inicial'),
  'mercado_terminar_carga_inicial() detiene la carga inicial en la lista');
update public.tareas_programadas set encendida = true where nombre = 'mercado-sunat-inicial';
insert into public.tareas_programadas (nombre, modulo, horario, comando, descripcion)
values ('mercado-sunat-crudos', 'inteligencia_mercado', '5-55/10 * * * *', 'select 1', 'Prueba 410: barrido de crudos.');
select public.mercado_crudo_terminar_barrido() \g /dev/null
select pg_temp.verificar((select not encendida from public.tareas_programadas where nombre = 'mercado-sunat-crudos'),
  'mercado_crudo_terminar_barrido() detiene el barrido de crudos en la lista');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.mercado_crudo_terminar_barrido()', 'execute'),
  'una sesión no ejecuta mercado_crudo_terminar_barrido()');
delete from public.tareas_programadas where nombre = 'mercado-sunat-crudos';
