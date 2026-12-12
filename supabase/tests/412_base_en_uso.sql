-- Fase 0 · parte C · La base actual (en uso) con pg_cron, pg_net y Vault simulados (lo corre 415_base_nueva.sh).
-- prueba.antes tiene las tareas de pg_cron como estaban antes de la migración 20271002000100.
-- Comprueba que el resultado es idéntico: mismas tareas, mismo horario y mismo comando; solo la dirección escrita
-- pasa a public.url_proyecto(), que devuelve esa misma dirección.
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
  return sqlerrm;
end $$;
-- El comando con la dirección escrita otra vez (lo que tenía antes).
create function pg_temp.con_direccion(comando text) returns text language sql as $$
  select regexp_replace(comando, 'public\.url_proyecto\(\) \|\| ''', '''' || public.url_proyecto(), 'g')
$$;

select substring(command from 'https://[a-z0-9]+\.supabase\.co') as url_antes
  from prueba.antes where command ~ 'supabase\.co' limit 1 \gset

select pg_temp.verificar(public.url_proyecto() = :'url_antes',
  'la migración guardó en Vault la dirección que ya usaban las tareas (sin escribirla en la migración)');
select pg_temp.verificar((select count(*) from cron.job where command ~ 'supabase\.co') = 0,
  'ninguna tarea de pg_cron tiene la dirección escrita');
select pg_temp.verificar((select count(*) from cron.job where position('public.url_proyecto()' in command) > 0) = 12,
  'las 12 tareas que llaman funciones del servidor usan url_proyecto() (la carga inicial de la SUNAT ya no existía; el barrido de crudos de C0 sí)');
select pg_temp.verificar((select encendida from public.tareas_programadas where nombre = 'mercado-sunat-crudos'),
  'el barrido de crudos de C0, que sigue en pg_cron, queda encendido en la lista');
select pg_temp.verificar(
  (select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule
       or a.command <> pg_temp.con_direccion(j.command)) = 0,
  'resultado idéntico: las mismas tareas, con el mismo horario y el mismo comando');
select pg_temp.verificar((select not encendida from public.tareas_programadas where nombre = 'mercado-sunat-inicial')
  and not exists (select 1 from cron.job where jobname = 'mercado-sunat-inicial'),
  'la carga inicial de la SUNAT, que ya no existía, queda detenida y no se crea');
select pg_temp.verificar((select bool_and(t.horario = j.schedule and t.comando = j.command)
                            from public.tareas_programadas t join cron.job j on j.jobname = t.nombre),
  'la lista y pg_cron coinciden');

-- Volver a programar no cambia nada (ni los números de las tareas).
create temp table jobs_1 as select jobid, jobname, schedule, command from cron.job;
select pg_temp.verificar((select count(*) = 21 from public.programar_tareas()), 'programar_tareas() informa las 21 tareas');
select pg_temp.verificar((select count(*) from jobs_1 a full join cron.job j using (jobid)
                           where a.jobid is null or j.jobid is null or a.command <> j.command or a.schedule <> j.schedule) = 0,
  'volver a programar no cambia ninguna tarea');

-- Las tareas, al correr, llaman a la misma dirección de antes.
truncate net.llamadas;
\o /dev/null
select command from cron.job where jobname in ('tipo-cambio-bcb', 'mercado-sunat', 'retencion-fotos-mensual') order by jobname \gexec
\o
select pg_temp.verificar((select array_agg(url order by url) from net.llamadas) = array[
    :'url_antes' || '/functions/v1/mercado-sunat', :'url_antes' || '/functions/v1/retencion-fotos',
    :'url_antes' || '/functions/v1/tipo-cambio-bcb'],
  'al correr, las tareas llaman a la misma dirección y función que antes');
select pg_temp.verificar((select bool_and(headers ? 'x-clave-tarea' and length(headers ->> 'x-clave-tarea') >= 32) from net.llamadas),
  'y siguen enviando la clave de las tareas');

-- Apagar y prender un módulo quita y devuelve sus tareas, iguales.
select public.cambiar_modulo('whatsapp', false) \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where jobname like 'wa-%') = 0, 'WhatsApp apagado: sus 8 tareas salen de pg_cron');
select pg_temp.verificar((select count(*) from cron.job) = 11, 'las otras 11 siguen (con el barrido de crudos de C0)');
select public.cambiar_modulo('whatsapp', true) \g /dev/null
select pg_temp.verificar(
  (select count(*) from prueba.antes a full join cron.job j on j.jobname = a.jobname
    where a.jobname is null or j.jobname is null or a.schedule <> j.schedule
       or a.command <> pg_temp.con_direccion(j.command)) = 0,
  'WhatsApp prendido otra vez: sus tareas vuelven iguales');

-- La carga inicial de la SUNAT: se enciende, corre y al terminar se detiene sola (y no vuelve).
update public.tareas_programadas set encendida = true where nombre = 'mercado-sunat-inicial';
select count(*) from public.programar_tareas() \g /dev/null
select pg_temp.verificar(exists (select 1 from cron.job where jobname = 'mercado-sunat-inicial'), 'encendida, la carga inicial se programa');
select public.mercado_terminar_carga_inicial() \g /dev/null
select count(*) from public.programar_tareas() \g /dev/null
select pg_temp.verificar(not exists (select 1 from cron.job where jobname = 'mercado-sunat-inicial'),
  'al terminar se detiene y programar_tareas() no la vuelve a crear');

-- Cambiar la dirección: solo desde el SQL Editor y bien escrita.
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_url_proyecto('https://otraprueba0123456789.supabase.co/functions')$$) like 'Escriba la dirección%',
  'guardar_url_proyecto(): dirección con ruta, error claro');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_url_proyecto('https://otra-prueba.supabase.co')$$) like 'Escriba la dirección%'
  and public.url_proyecto() = :'url_antes', 'guardar_url_proyecto(): una dirección que no es de un proyecto no cambia el secreto');
select count(*) from public.guardar_url_proyecto('https://otraprueba0123456789.supabase.co/') \g /dev/null
select pg_temp.verificar(public.url_proyecto() = 'https://otraprueba0123456789.supabase.co'
  and (select count(*) from vault.secrets where name = 'url_proyecto') = 1, 'guardar_url_proyecto() cambia el secreto sin duplicarlo');
select count(*) from public.guardar_url_proyecto(:'url_antes') \g /dev/null
select pg_temp.verificar(public.url_proyecto() = :'url_antes', 'y se deja como estaba');

-- Una tarea pausada a mano en pg_cron (cron.alter_job(..., active := false)) no se reactiva ni se quita sin aviso.
select jobid as pausada_id from cron.job where jobname = 'wa-alertas-1-min' \gset
select cron.alter_job(:pausada_id, active := false) \g /dev/null
select pg_temp.verificar((select estado from public.programar_tareas() where tarea = 'wa-alertas-1-min') = 'pausada',
  'programar_tareas() informa la tarea pausada como «pausada»');
select pg_temp.verificar((select not active from cron.job where jobid = :pausada_id), 'y sigue pausada');
select public.cambiar_modulo('whatsapp', false) \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where jobname like 'wa-%') = 1
  and (select not active from cron.job where jobid = :pausada_id),
  'WhatsApp apagado: salen sus otras 7 tareas; la pausada se deja como está (no se borra)');
select public.cambiar_modulo('whatsapp', true) \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where jobname like 'wa-%') = 8
  and (select not active from cron.job where jobid = :pausada_id),
  'WhatsApp prendido otra vez: vuelven las 7 y la pausada sigue pausada (no se reactiva)');
-- Si su comando cambia en la lista, se actualiza con cron.alter_job y sigue pausada.
update public.tareas_programadas set horario = '*/2 * * * *' where nombre = 'wa-alertas-1-min';
select estado as estado_pausada from public.programar_tareas() where tarea = 'wa-alertas-1-min' \gset
select pg_temp.verificar(:'estado_pausada' = 'pausada'
  and (select schedule = '*/2 * * * *' and not active from cron.job where jobid = :pausada_id),
  'con otro horario en la lista: se actualiza, mismo número de tarea, y sigue pausada');
update public.tareas_programadas set horario = '* * * * *' where nombre = 'wa-alertas-1-min';
select cron.alter_job(:pausada_id, active := true) \g /dev/null
select estado as estado_reactivada from public.programar_tareas() where tarea = 'wa-alertas-1-min' \gset
select pg_temp.verificar(:'estado_reactivada' = 'programada'
  and (select schedule = '* * * * *' and active from cron.job where jobid = :pausada_id),
  'reactivada a mano: programar_tareas() la deja programada con su horario');
