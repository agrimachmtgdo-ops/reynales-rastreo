-- Fase 0.4 · Tareas programadas con clave (auditoría 2026-11-30).
-- Las funciones «retencion-fotos» y «calcular-ruta» (modo renovar) no piden sesión: cualquiera
-- que conociera su dirección podía dispararlas (la renovación gasta cuota de Google).
-- Ahora el trabajo de pg_cron envía una clave aleatoria guardada en Vault (nunca en el
-- repositorio) y las funciones la comprueban con clave_tarea_valida() antes de trabajar.
-- Reversión: supabase/revertir/20270115000100_tareas_con_clave.sql

-- La clave se genera dentro de la base, solo donde existe Vault (Supabase).
do $vault$
begin
  -- SQL dinámico: así el bloque también corre donde no existe Vault (pruebas locales).
  if exists (select 1 from pg_namespace where nspname = 'vault') then
    execute $q$
      select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'tareas_clave',
                                 'Clave que envían los trabajos de pg_cron a las funciones de Supabase.')
       where not exists (select 1 from vault.secrets where name = 'tareas_clave')
    $q$;
  end if;
end
$vault$;

-- ¿La clave recibida es la de Vault? Solo la llama la función de Supabase con la clave de servicio.
create or replace function public.clave_tarea_valida(p_clave text)
returns boolean language plpgsql stable security definer
set search_path = public as $$
declare
  v_clave text;
begin
  if p_clave is null or length(p_clave) < 32 then return false; end if;
  if not exists (select 1 from pg_namespace where nspname = 'vault') then return false; end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = ''tareas_clave'' limit 1' into v_clave;
  return v_clave is not null and v_clave = p_clave;
end $$;
revoke all on function public.clave_tarea_valida(text) from public, anon, authenticated;
grant execute on function public.clave_tarea_valida(text) to service_role;

-- Los dos trabajos programados envían la clave en la cabecera x-clave-tarea
-- (se lee de Vault cada vez que corren; no queda escrita en cron.job).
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
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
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
          headers := jsonb_build_object('Content-Type', 'application/json', 'x-clave-tarea',
                       (select decrypted_secret from vault.decrypted_secrets where name = 'tareas_clave')),
          body := '{}'::jsonb,
          timeout_milliseconds := 120000
        );
      $job$
    );
  end if;
end
$cron$;
