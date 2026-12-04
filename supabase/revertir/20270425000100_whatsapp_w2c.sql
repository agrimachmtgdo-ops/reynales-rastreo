-- Reversión de W2c. Los mensajes enviados desde el panel QUEDAN (son conversación real con clientes);
-- solo se quita la columna «plantilla» si ninguno la usa. Se detiene si hay envíos con plantilla.
do $$
begin
  if exists (select 1 from public.wa_mensajes where plantilla is not null) then
    raise exception 'Hay mensajes enviados con plantilla: la reversión borraría ese dato. Revise antes de revertir.';
  end if;
end $$;
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-fuera-horario-1-min';
  end if;
end
$cron$;
drop function if exists public.wa_fuera_horario_pendientes();
drop function if exists public.wa_registrar_envio(uuid, text, text, text, uuid, text, boolean);
drop function if exists public.wa_configurar_envio(text, boolean);
-- Vuelve el estado de la bandeja de W2b.
create or replace function public.wa_estado_bandeja()
returns jsonb language sql stable security definer
set search_path = public as $$
  select case when not public.wa_puede_atender() then null else jsonb_build_object(
    'responsable', t.responsable,
    'respaldo', t.respaldo,
    'atiende_ahora', public.wa_responsable_actual(),
    'escalar_a', (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_a'),
    'escalar_respaldo', (select nullif(valor #>> '{}', '') from public.configuracion where clave = 'whatsapp_escalar_respaldo'),
    'aviso_min', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15),
    'escalar_min', coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_escalar_min'), 45),
    'abierto', public.minutos_laborales(now() - interval '1 minute', now()) > 0,
    'yo_ausente', public.wa_ausente(auth.uid()),
    'puede_configurar', public.wa_puede_configurar())
  end
    from (select 1) x
    left join lateral public.wa_turno_de((now() at time zone 'America/La_Paz')::date) t on true
$$;
drop function if exists public.wa_puede_enviar();
alter table public.wa_mensajes drop column if exists plantilla;
alter table public.wa_conversaciones drop column if exists fuera_horario_en;
delete from public.configuracion where clave in ('whatsapp_envio_modo', 'whatsapp_fuera_horario_activo');
