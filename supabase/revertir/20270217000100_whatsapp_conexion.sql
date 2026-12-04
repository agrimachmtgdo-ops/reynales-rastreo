-- Reversión de 20270217000100_whatsapp_conexion.sql (W1 WhatsApp comercial).
-- Se detiene si ya hay conversaciones guardadas: borrar esos datos es una decisión aparte.
do $$
begin
  if exists (select 1 from public.wa_conversaciones) then
    raise exception 'Hay conversaciones de WhatsApp guardadas; respáldelas y bórrelas antes de revertir.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-eventos-30-dias';
  end if;
end
$cron$;

drop function if exists public.wa_resumen_tiempos(date, date);
drop function if exists public.wa_registrar_evento(jsonb);
drop function if exists public.wa_evento_fallido(jsonb, text);
drop function if exists public.wa_guardar_mensaje(jsonb, text, text, text, text);
drop table if exists public.wa_tiempos;
drop table if exists public.wa_mensajes;
drop table if exists public.wa_eventos;
drop table if exists public.wa_conversaciones;
drop function if exists public.wa_puede_ver(uuid);
drop function if exists public.minutos_laborales(timestamptz, timestamptz);
drop function if exists public.solo_digitos(text);
delete from public.configuracion where clave in ('whatsapp_horario', 'whatsapp_alerta_min', 'whatsapp_escalar_min');
