-- Reversión de WhatsApp A3 (reducido): resumen de la mañana y aviso 7:30.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-resumen-730';
  end if;
end
$cron$;
drop function if exists public.wa_resumen_avisar(boolean);
drop function if exists public.wa_resumen_manana(date);
drop function if exists public.wa_resumen_periodo(date);
drop function if exists public.wa_volumen_t(text);
delete from public.alarma_push p using public.alarmas a where a.id = p.alarma_id and a.tipo = 'whatsapp_resumen';
delete from public.alarmas where tipo = 'whatsapp_resumen';
delete from public.alarma_tipos where tipo = 'whatsapp_resumen';
