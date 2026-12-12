-- Revierte 20271005000100_mercado_sunat_horario: «mercado-sunat» vuelve al martes 12, 16 y 22 UTC (08:00, 12:00 y
-- 18:00 de La Paz) y se quita el rezago del miércoles («mercado-sunat-rezago»), de la lista y de pg_cron.

update public.tareas_programadas
   set horario = '0 12,16,22 * * 2',
       descripcion = 'Lee las importaciones publicadas por la SUNAT (martes).',
       actualizado_en = now()
 where nombre = 'mercado-sunat';

delete from public.tareas_programadas where nombre = 'mercado-sunat-rezago';
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-sunat-rezago';
  end if;
  perform public.programar_tareas();
end $$;
