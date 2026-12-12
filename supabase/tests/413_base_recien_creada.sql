-- Fase 0 · parte C · Una base recién creada (sin usuarios) armada desde cero con TODAS las migraciones, con pg_cron,
-- pg_net y Vault simulados (lo corre 415_base_nueva.sh antes de preparar.sql).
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

select pg_temp.verificar(not exists (select 1 from auth.users), 'la base no tiene usuarios (recién creada)');
select pg_temp.verificar(public.url_proyecto() is null and not exists (select 1 from vault.secrets where name = 'url_proyecto'),
  'no se guardó ninguna dirección: la de Yacuiba no pasa a la base nueva');
select pg_temp.verificar((select count(*) from cron.job where command ~ 'https?://') = 0,
  'ninguna tarea de pg_cron tiene una dirección escrita');
select pg_temp.verificar((select count(*) from cron.job where position('url_proyecto' in command) > 0) = 0,
  'las tareas que llaman funciones del servidor no se programan sin la dirección');
select pg_temp.verificar((select count(*) from public.programar_tareas() where estado = 'falta_url_proyecto') = 12,
  'programar_tareas() avisa: a 12 tareas les falta la dirección');
select pg_temp.verificar((select count(*) from cron.job) = 7, 'las 7 tareas que solo usan la base sí quedan programadas');
select pg_temp.verificar((select count(*) from public.tareas_programadas where comando ~ 'supabase\.co') = 0,
  'la lista de tareas tampoco tiene direcciones escritas');
