-- Reversión de 20270520000100_centro_alarmas.sql (Centro de alarmas E1).
-- Borra solo lo que creó esa migración: la tarea de pg_cron, funciones y tablas de alarmas.
-- No toca las tablas de origen (cotizaciones, precios, estiba, recepciones, misiones, WhatsApp).
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-1-min';
  end if;
end
$cron$;

drop function if exists public.alarma_resolver(uuid, text);
drop function if exists public.alarma_posponer(uuid, integer);
drop function if exists public.alarma_tomar(uuid);
drop function if exists public.alarmas_refrescar();
drop function if exists public.alarmas_sincronizar();
drop function if exists public.alarmas_fuentes();
drop table if exists public.alarma_eventos;
drop table if exists public.alarmas;
drop function if exists public.ve_alarma(text);
drop table if exists public.alarma_tipos;
