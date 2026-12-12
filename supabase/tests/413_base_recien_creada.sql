-- Fase 0 · parte C · Una base recién creada armada desde cero con TODAS las migraciones, con pg_cron, pg_net y Vault
-- simulados (lo corre 415_base_nueva.sh antes de preparar.sql). Antes de 20271002000100 ya tenía un administrador y una
-- sesión anónima de la app del chofer, pero ningún dato de trabajo: sigue siendo una base nueva.
-- Las migraciones viejas programan tareas con la dirección de la base de Yacuiba: después de 20271002000100 no queda
-- ninguna, y no se guardó ninguna dirección (no hay forma de saber la de la base nueva).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;

select pg_temp.verificar((select count(*) from auth.users) = 2 and exists (select 1 from auth.users where is_anonymous),
  'la base tiene usuarios (un administrador y una sesión anónima del chofer)');
select pg_temp.verificar(public.base_con_datos_de_trabajo() is null, 'pero no tiene datos de trabajo (es nueva)');
select pg_temp.verificar(exists (select 1 from prueba.url_vieja where url ~ '^https://[a-z0-9]{20}\.supabase\.co$'),
  'antes de la migración, sus tareas llamaban a la dirección de Yacuiba (copiada de las migraciones viejas)');
select pg_temp.verificar(public.url_proyecto() is null and not exists (select 1 from vault.secrets where name = 'url_proyecto'),
  'no se guardó ninguna dirección: la de Yacuiba no pasa a la base nueva');
select pg_temp.verificar((select count(*) from cron.job where command ~ 'https?://') = 0
  and (select count(*) from cron.job j, prueba.url_vieja v where position(v.url in j.command) > 0) = 0,
  'ninguna tarea de pg_cron tiene una dirección escrita (tampoco la de Yacuiba)');
select pg_temp.verificar(not exists (select 1 from vault.secrets s, prueba.url_vieja v where position(v.url in s.secret) > 0),
  'ningún secreto tiene la dirección de Yacuiba');
select pg_temp.verificar((select count(*) from cron.job where position('url_proyecto' in command) > 0) = 0,
  'las tareas que llaman funciones del servidor no se programan sin la dirección');
select pg_temp.verificar((select count(*) from public.programar_tareas() where estado = 'falta_url_proyecto') = 14,
  'programar_tareas() avisa: a 14 tareas les falta la dirección (13 + el rezago de la SUNAT de 20271005000100)');
select pg_temp.verificar((select count(*) from cron.job) = 7, 'las 7 tareas que solo usan la base sí quedan programadas');
select pg_temp.verificar((select count(*) from public.tareas_programadas where comando ~ 'supabase\.co') = 0,
  'la lista de tareas tampoco tiene direcciones escritas');
