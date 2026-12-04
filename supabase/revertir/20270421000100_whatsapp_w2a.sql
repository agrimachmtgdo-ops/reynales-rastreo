-- Reversión de 20270421000100_whatsapp_w2a.sql (W2a WhatsApp: turnos, asignación, notas, alertas).
-- Quita turnos, ausencias, notas, historial de asignaciones, alertas, tipo de contacto y respuesta
-- útil. Las asignaciones ya hechas en wa_conversaciones se conservan. Se detiene si hay notas
-- internas, para no perder lo que escribió el equipo (respáldelas y bórrelas antes).
do $$
begin
  if exists (select 1 from public.wa_notas) then
    raise exception 'Hay notas internas guardadas; respáldelas y bórrelas antes de revertir.';
  end if;
end $$;

do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'wa-alertas-1-min';
  end if;
end
$cron$;

drop trigger if exists wa_conversacion_antes on public.wa_conversaciones;
drop trigger if exists wa_conversacion_despues on public.wa_conversaciones;
drop trigger if exists wa_tiempo_antes on public.wa_tiempos;
drop trigger if exists wa_mensaje_util on public.wa_mensajes;

drop function if exists public.wa_revisar_alertas(timestamptz);
drop function if exists public.wa_guardar_cambio_turno(date, uuid, uuid, text);
drop function if exists public.wa_guardar_turno(integer, uuid, uuid);
drop function if exists public.wa_alerta_vista(bigint);
drop function if exists public.wa_marcar_ausente(boolean);
drop function if exists public.wa_marcar_leida(uuid);
drop function if exists public.wa_agregar_nota(uuid, text);
drop function if exists public.wa_unir_cliente(uuid, uuid);
drop function if exists public.wa_poner_tipo(uuid, text);
drop function if exists public.wa_pasar(uuid, uuid);
drop function if exists public.wa_tomar(uuid);
drop function if exists public.wa_exigir(uuid);
drop function if exists public.wa_mensaje_util();
drop function if exists public.wa_tiempo_antes();
drop function if exists public.wa_conversacion_despues();
drop function if exists public.wa_conversacion_antes();

drop table if exists public.wa_alertas;
drop table if exists public.wa_asignaciones;
drop table if exists public.wa_notas;
drop table if exists public.wa_ausencias;
drop table if exists public.wa_turno_cambios;
drop table if exists public.wa_turnos;

drop function if exists public.wa_puede_configurar();
drop function if exists public.wa_puede_atender();
drop function if exists public.wa_suplente(uuid, timestamptz);
drop function if exists public.wa_responsable_actual(timestamptz);
drop function if exists public.wa_turno_de(date);
drop function if exists public.wa_ausente(uuid, timestamptz);

-- Resumen de tiempos como en W1.
drop function if exists public.wa_resumen_tiempos(date, date);
create function public.wa_resumen_tiempos(p_desde date, p_hasta date)
returns table (respuestas integer, mediana_laboral_min numeric, p90_laboral_min numeric,
               dentro_meta_pct numeric, sin_respuesta integer, espera_mas_antigua timestamptz)
language sql stable security invoker
set search_path = public as $$
  with meta as (
    select coalesce((select (valor #>> '{}')::numeric from public.configuracion where clave = 'whatsapp_alerta_min'), 15) as min
  ), t as (
    select minutos_laborales from public.wa_tiempos
     where (respondido_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
  )
  select (select count(*)::int from t),
         (select round(percentile_cont(0.5) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(percentile_cont(0.9) within group (order by minutos_laborales)::numeric, 1) from t),
         (select round(100.0 * count(*) filter (where minutos_laborales <= (select min from meta)) / nullif(count(*), 0), 1) from t),
         (select count(*)::int from public.wa_conversaciones where pendiente_desde is not null),
         (select min(pendiente_desde) from public.wa_conversaciones)
$$;
revoke all on function public.wa_resumen_tiempos(date, date) from public, anon;
grant execute on function public.wa_resumen_tiempos(date, date) to authenticated;

drop function if exists public.wa_es_util(text, text);
drop function if exists public.wa_normalizar(text);
drop function if exists public.wa_cuenta_meta(text);

alter table public.wa_tiempos drop column if exists minutos_util_laborales, drop column if exists util_en;
alter table public.wa_conversaciones drop column if exists tipo_contacto;

delete from public.configuracion
 where clave in ('whatsapp_escalar_a', 'whatsapp_escalar_respaldo', 'whatsapp_frases_espera', 'whatsapp_fuera_horario');
update public.configuracion set valor = '30'::jsonb, actualizado_en = now() where clave = 'whatsapp_escalar_min';
