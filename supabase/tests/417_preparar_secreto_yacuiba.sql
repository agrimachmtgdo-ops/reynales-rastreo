-- Fase 0 · parte C · preparar.sql se niega a correr si el secreto url_proyecto tiene la dirección de la base de
-- Yacuiba (SQL Editor abierto en la base equivocada, o dirección guardada por error), y no borra nada.
-- Lo corre 415_base_nueva.sh en la base recién creada, antes de preparar.sql. prueba.url_vieja tiene la dirección
-- que traían las tareas de las migraciones viejas (la de Yacuiba): así no se escribe aquí.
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
\set preparar `cat nueva-base/preparar.sql`
select url as url_vieja from prueba.url_vieja limit 1 \gset

-- La dirección de Yacuiba se reconoce también con mayúsculas, espacios o una barra al final.
select vault.create_secret(' ' || upper(:'url_vieja') || '/ ', 'url_proyecto') \g /dev/null
select count(*) as tareas_antes from cron.job \gset
select pg_temp.error_de(:'preparar') as error \gset
select pg_temp.verificar(:'error' like 'P0001 El secreto url_proyecto de esta base tiene la dirección de la base de Yacuiba. No se cambió nada.%guardar_url_proyecto%',
  'preparar.sql se niega si el secreto tiene la dirección de Yacuiba, con un mensaje claro');
select pg_temp.verificar((select count(*) from vault.secrets where name = 'url_proyecto') = 1,
  'y no borra el secreto');
-- Seis módulos prendidos: el acopio viene apagado en toda base (se prende a mano en Monteagudo).
select pg_temp.verificar((select count(*) from public.configuracion_modulos where activo) = 6
  and (select count(*) from cron.job) = :tareas_antes
  and exists (select 1 from public.productos where activo)
  and not exists (select 1 from public.configuracion where clave = 'nueva_base_preparada'),
  'ni cambia nada más (módulos, tareas, productos)');

-- Se deja la base como estaba para seguir con preparar.sql.
delete from vault.secrets where name = 'url_proyecto';
