-- Reversión de 20270410000100_mercado_analisis.sql
-- Apaga el análisis semanal y borra los borradores de la IA. Los datos de la SUNAT (M1) quedan intactos.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'mercado-analisis';
  end if;
end
$cron$;

drop function if exists public.mercado_revisar_analisis(uuid, text);
drop function if exists public.mercado_guardar_analisis(jsonb);
drop table if exists public.mercado_analisis;
drop function if exists public.mercado_resumen(integer);
drop function if exists public.mercado_toneladas(numeric, text);
alter table public.mercado_subpartidas drop column if exists producto_id;
delete from public.configuracion where clave in ('mercado_marcas_propias', 'mercado_umbral_aviso', 'mercado_ventana_semanas');
