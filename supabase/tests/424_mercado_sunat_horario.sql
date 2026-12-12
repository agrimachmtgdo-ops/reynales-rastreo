-- Crudos de la SUNAT · horario de la lectura semanal (20271005000100_mercado_sunat_horario.sql).
-- Corre en la base de pruebas de siempre (sin pg_cron) y en la base «en uso» de 415_base_nueva.sh (pg_cron simulado).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
select exists (select 1 from pg_extension where extname = 'pg_cron') as hay_cron \gset

-- 1 · La lista: martes cada 2 horas y un rezago el miércoles, con el mismo comando y el mismo módulo.
select pg_temp.verificar((select horario from public.tareas_programadas where nombre = 'mercado-sunat') = '0 12-22/2 * * 2',
  'la lectura semanal corre el martes cada 2 horas de 12 a 22 UTC');
select pg_temp.verificar((select horario from public.tareas_programadas where nombre = 'mercado-sunat-rezago') = '0 12,18 * * 3',
  'el rezago corre el miércoles a las 12 y 18 UTC');
select pg_temp.verificar((select r.comando = s.comando and r.modulo = s.modulo and r.modulo = 'inteligencia_mercado'
                            and r.encendida = s.encendida
                            from public.tareas_programadas r, public.tareas_programadas s
                           where r.nombre = 'mercado-sunat-rezago' and s.nombre = 'mercado-sunat'),
  'el rezago tiene el mismo comando, el mismo módulo y el mismo estado que la lectura semanal');
select pg_temp.verificar((select position('public.url_proyecto()' in comando) > 0 and comando !~ 'supabase\.co'
                            from public.tareas_programadas where nombre = 'mercado-sunat-rezago'),
  'el rezago no trae la dirección escrita de la base');
select pg_temp.verificar((select string_agg(nombre, ',' order by nombre) from public.tareas_programadas where modulo = 'inteligencia_mercado')
  = 'mercado-analisis,mercado-sunat,mercado-sunat-crudos,mercado-sunat-inicial,mercado-sunat-rezago',
  'el módulo inteligencia_mercado suma el rezago');

-- 2 · Se puede aplicar otra vez: no cambia nada.
create temp table lista_1 as select nombre, modulo, horario, comando, encendida, descripcion, actualizado_en from public.tareas_programadas;
create temp table jobs_1 (jobid bigint, jobname text, schedule text, command text);
\if :hay_cron
insert into jobs_1 select jobid, jobname, schedule, command from cron.job;
\endif
\ir ../migrations/20271005000100_mercado_sunat_horario.sql
select pg_temp.verificar((select count(*) from lista_1 a full join public.tareas_programadas t using (nombre)
                           where a.nombre is null or t.nombre is null
                              or (a.modulo, a.horario, a.comando, a.encendida, a.descripcion, a.actualizado_en)
                                 is distinct from (t.modulo, t.horario, t.comando, t.encendida, t.descripcion, t.actualizado_en)) = 0,
  'aplicarla otra vez no cambia la lista');

\if :hay_cron
select pg_temp.verificar((select count(*) from jobs_1 a full join cron.job j using (jobid)
                           where a.jobid is null or j.jobid is null or a.command <> j.command or a.schedule <> j.schedule) = 0,
  'aplicarla otra vez no cambia pg_cron (ni los números de las tareas)');
-- 3 · pg_cron igual a la lista.
select pg_temp.verificar((select schedule from cron.job where jobname = 'mercado-sunat') = '0 12-22/2 * * 2',
  'pg_cron: la lectura semanal con el horario nuevo');
select pg_temp.verificar((select r.schedule = '0 12,18 * * 3' and r.command = s.command and r.active
                            from cron.job r, cron.job s where r.jobname = 'mercado-sunat-rezago' and s.jobname = 'mercado-sunat'),
  'pg_cron: el rezago programado con el mismo comando');
-- 4 · cambiar_modulo apaga y prende las dos.
select public.cambiar_modulo('inteligencia_mercado', false) \g /dev/null
select pg_temp.verificar(not exists (select 1 from cron.job where jobname in ('mercado-sunat', 'mercado-sunat-rezago')),
  'apagar inteligencia_mercado quita la lectura semanal y el rezago');
select public.cambiar_modulo('inteligencia_mercado', true) \g /dev/null
select pg_temp.verificar((select count(*) from cron.job where jobname in ('mercado-sunat', 'mercado-sunat-rezago')) = 2,
  'prenderlo vuelve a programar las dos');
\endif
