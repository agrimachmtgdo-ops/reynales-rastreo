-- Reversión del centro de alarmas E3 (vuelve a E2): quita avisos al celular, silencio y reporte.
-- Se pierden las suscripciones (habrá que volver a «Activar avisos») y el registro de avisos enviados.
set search_path = public, extensions;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'alarmas-push-1-min';
  end if;
end
$cron$;

drop function if exists public.alarmas_avisos_resumen(date, date);
drop function if exists public.alarmas_tiempos_detalle(date, date);
drop function if exists public.alarmas_push_resultado(bigint, boolean, integer, text);
drop function if exists public.alarmas_push_pendientes(integer);
drop function if exists public.alarmas_encolar_push();
drop function if exists public.alarmas_suena_a(uuid);
drop function if exists public.alarmas_vapid_publica();
drop function if exists public.alarmas_desuscribir(text);
drop function if exists public.alarmas_suscribir(text, text, text, text);
drop function if exists public.fijar_alarmas_meta(integer);
drop function if exists public.fijar_alarmas_silencio(text, text);
drop table if exists public.alarma_push;
drop table if exists public.alarma_suscripciones;
delete from public.configuracion where clave in ('alarmas_silencio', 'alarmas_meta_a_tiempo', 'alarmas_vapid_publica');

-- Campana como en E2 (sin «silencio»).
create or replace function public.alarmas_campana()
returns jsonb language sql stable security definer
set search_path = public as $$
  select jsonb_build_object(
    'suena', u.perfiles && array['gerencia'] and not public.alarmas_fuera_oficina()
             or u.perfiles && array['administrador'] and (public.alarmas_fuera_oficina() or not exists (
                  select 1 from public.usuarios g where g.activo and g.perfiles && array['gerencia'])),
    'fuera_oficina', public.alarmas_fuera_oficina(),
    'resumen', (select r.fecha from public.alarma_resumenes r
                 where r.fecha = (now() at time zone 'America/La_Paz')::date))
    from public.usuarios u
   where u.id = auth.uid() and u.activo and u.perfiles && array['gerencia', 'administrador']
$$;

drop function if exists public.alarmas_en_silencio(timestamptz);
