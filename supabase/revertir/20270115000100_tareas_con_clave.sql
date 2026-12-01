-- Revierte 20270115000100_tareas_con_clave: los trabajos vuelven a llamar sin clave.
-- Antes de aplicar esta reversión, vuelva a publicar las funciones sin la comprobación de clave
-- (versión anterior de supabase/functions), o dejarán de trabajar.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'pg_net') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'rutas-google-30-dias';
    perform cron.schedule(
      'rutas-google-30-dias',
      '0 7 * * *',
      $job$
        select public.limpiar_rutas_google();
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/calcular-ruta',
          headers := '{"Content-Type": "application/json"}'::jsonb,
          body := '{"modo": "renovar"}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$
    );
    perform cron.unschedule(jobid) from cron.job where jobname = 'retencion-fotos-mensual';
    perform cron.schedule(
      'retencion-fotos-mensual',
      '0 8 2 * *',
      $job$
        select net.http_post(
          url := 'https://senprobwnznwtmhqcnry.supabase.co/functions/v1/retencion-fotos',
          headers := '{"Content-Type": "application/json"}'::jsonb,
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$
    );
  end if;
end
$cron$;

drop function if exists public.clave_tarea_valida(text);

do $vault$
begin
  if exists (select 1 from pg_namespace where nspname = 'vault') then
    execute $q$ delete from vault.secrets where name = 'tareas_clave' $q$;
  end if;
end
$vault$;
