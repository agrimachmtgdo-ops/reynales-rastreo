-- Reversión de 20280306000100_iot_e1_telemetria (INDREY IoT · E1): quita la tarea del minuto, las funciones y las
-- cuatro tablas iot_* (lo recibido de los ESP32 se pierde; respáldelo antes) y vuelve las potencias a 130 kW.
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'iot-resumen-1-min';
  end if;
end
$cron$;
do $rt$
begin
  if exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'iot_latest_state') then
    alter publication supabase_realtime drop table public.iot_latest_state;
  end if;
end
$rt$;
drop function if exists public.iot_centro_control();
drop function if exists public.iot_activar_dispositivo(uuid, boolean);
drop function if exists public.iot_alta_dispositivo(uuid, text);
drop function if exists public.iot_resumir_minutos(integer);
drop function if exists public.iot_recibir_lote(text, text, jsonb);
drop function if exists public.iot_numero(jsonb, numeric, numeric);
drop table if exists public.iot_latest_state;
drop table if exists public.iot_telemetry_minute;
drop table if exists public.iot_telemetry_raw;
drop table if exists public.iot_devices;
update public.equipos_planta set potencia_kw = 130 where nombre = 'Extrusora - 1' and potencia_kw = 110;
update public.equipos_planta set potencia_kw = 130 where nombre = 'Extrusora - 2' and potencia_kw = 132;
