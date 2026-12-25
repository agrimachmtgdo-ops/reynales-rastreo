-- Fase 0 · parte C · La base nueva después de supabase/nueva-base/preparar.sql (lo corre 415_base_nueva.sh).
-- Nada de soya activo, módulos de una planta, ninguna tarea con la dirección de la base actual y, al guardar la
-- dirección de la base nueva, las tareas llaman a ESA dirección.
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

-- 1 · Nada de soya activo (desactivado, no borrado).
select pg_temp.verificar((select count(*) from public.lineas_planta where activo) = 0
  and (select count(*) from public.etapas_planta where activo) = 0
  and (select count(*) from public.equipos_planta where activo) = 0
  and (select count(*) from public.turnos_plantilla where activo) = 0
  and (select count(*) from public.silos where activo) = 0
  and (select count(*) from public.productos where activo) = 0,
  'líneas, etapas, equipos, turnos, silos y productos sembrados: ninguno activo');
select pg_temp.verificar((select count(*) from public.lineas_planta) = 2 and (select count(*) from public.etapas_planta) = 14
  and (select count(*) from public.turnos_plantilla) = 3 and exists (select 1 from public.silos where codigo = 'HIS-01')
  and exists (select 1 from public.productos where codigo = 'SOYA-MP'),
  'no se borró nada: las filas siguen, desactivadas');
select pg_temp.verificar((select count(*) from public.tipos_proveedor where activo and nombre ~* 'soya') = 0,
  'el tipo de proveedor «Productor de soya» queda desactivado');
select pg_temp.verificar(not exists (select 1 from public.productos where activo and (nombre ~* 'soya|harina' or codigo ~* 'soya'))
  and not exists (select 1 from public.lineas_planta where activo and nombre ~* 'soya|harina'),
  'nada con «soya» o «harina» activo');

-- Datos de la empresa: vacíos para llenarlos desde la pantalla (todas las columnas que admiten vacío).
do $empresa$
declare
  c record;
  v_n integer;
begin
  if to_regclass('public.empresa') is null then return; end if;
  for c in select column_name from information_schema.columns
            where table_schema = 'public' and table_name = 'empresa' and is_nullable = 'YES'
              and column_name not in ('id', 'tipo') and data_type not like 'timestamp%' and data_type not in ('date', 'uuid', 'boolean')
  loop
    execute format('select count(*) from public.empresa where %I is not null', c.column_name) into v_n;
    if v_n > 0 then raise exception 'FALLÓ: preparar.sql dejó datos en public.empresa.%', c.column_name; end if;
  end loop;
  raise notice 'ok - los datos de la empresa quedan vacíos para llenarlos desde la pantalla';
end
$empresa$;

-- 2 · Módulos de una planta.
-- Fase 1 · A: el acopio viene apagado en toda base (20271201000100); en la Planta Monteagudo se prende a mano con
-- select public.cambiar_modulo('acopio', true);
-- GD-01: la gestión documental también viene apagada en toda base (20280601000100).
select pg_temp.verificar((select string_agg(modulo, ',' order by modulo) from public.configuracion_modulos where not activo)
  = 'acopio,gestion_documental,inteligencia_mercado,whatsapp', 'inteligencia de mercado, WhatsApp, acopio y gestión documental apagados');
select pg_temp.verificar((select bool_and(activo) from public.configuracion_modulos where modulo in ('despacho', 'planta', 'alarmas')),
  'despacho, planta y alarmas siguen activos');
select pg_temp.verificar((select count(*) from cron.job where jobname ~ '^(wa-|mercado-)') = 0,
  'no corre ninguna tarea de la SUNAT, de la IA ni de WhatsApp');

-- 3 · Ninguna tarea con la dirección de la base actual.
select pg_temp.verificar((select count(*) from cron.job where command like '%senprobwnznwtmhqcnry%' or command ~ 'https?://') = 0,
  'ninguna tarea de pg_cron tiene la dirección de la base actual (ni ninguna escrita)');
select pg_temp.verificar((select count(*) from public.tareas_programadas where comando like '%senprobwnznwtmhqcnry%') = 0,
  'tampoco la lista de tareas');
select pg_temp.verificar(exists (select 1 from public.configuracion where clave = 'nueva_base_preparada'),
  'queda anotado que la base se preparó (no se puede correr dos veces)');

-- 4 · Con la dirección de la base nueva, las tareas de los módulos activos se programan y la usan.
select count(*) from public.guardar_url_proyecto('https://nuevaejemplo01234567.supabase.co') \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where position('public.url_proyecto()' in command) > 0) = 4,
  'con la dirección se programan las 4 tareas de módulos activos que llaman funciones del servidor');
truncate net.llamadas;
\o /dev/null
select command from cron.job where jobname in ('tipo-cambio-bcb', 'retencion-fotos-mensual') order by jobname \gexec
\o
select pg_temp.verificar((select array_agg(url order by url) from net.llamadas)
  = array['https://nuevaejemplo01234567.supabase.co/functions/v1/retencion-fotos', 'https://nuevaejemplo01234567.supabase.co/functions/v1/tipo-cambio-bcb'],
  'al correr, las tareas llaman a la base nueva');

-- 5 · El administrador prende WhatsApp desde el panel y sus tareas aparecen; lo apaga y se van.
insert into auth.users (email) values ('admin414@planta.test') returning id as adm \gset
insert into auth.users (email) values ('prod414@planta.test') returning id as prod \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'prod';
set role authenticated;
select pg_temp.como(:'prod');
select pg_temp.verificar(pg_temp.error_de($$select public.cambiar_modulo('whatsapp', true)$$) like '42501%',
  'producción no prende módulos');
select pg_temp.como(:'adm');
select public.cambiar_modulo('whatsapp', true) \g /dev/null
reset role;
select pg_temp.verificar((select count(*) from cron.job where jobname like 'wa-%') = 8, 'WhatsApp prendido: sus 8 tareas se programan');
set role authenticated;
select public.cambiar_modulo('whatsapp', false) \g /dev/null
reset role;
select set_config('request.jwt.claims', '', false) \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where jobname like 'wa-%') = 0, 'WhatsApp apagado otra vez: sus tareas se quitan');

-- 6 · preparar.sql no se corre dos veces (y la segunda vez no cambia nada).
\set preparar `cat nueva-base/preparar.sql`
select pg_temp.error_de(:'preparar') as error \gset
select pg_temp.verificar(:'error' like 'P0001 Esta base ya se preparó el %. No se cambió nada.',
  'preparar.sql por segunda vez: se niega con un mensaje claro');
