-- Reversión de 20280830000100_iot_horas_kwh_turno: el turno vuelve a tomar solo las horas anotadas y la energía
-- estimada (potencia × horas); el resumen por minuto deja de guardar el contador de energía.
-- Las horas que el ESP32 haya asentado quedan como anotadas a mano (origen «manual»), con su valor. Antes se copian a
-- «respaldos» las horas medidas, sus kWh y el contador de energía por minuto.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
-- Copia íntegra en «respaldos» antes de quitar algo: una tabla nueva por reversión (fecha y hora), sin acceso para los usuarios, comparada fila por fila.
create schema if not exists respaldos;
revoke all on schema respaldos from public, anon, authenticated;
create or replace function pg_temp.respaldar(p_tabla text, p_filtro text default 'true', p_columnas text default '*') returns void language plpgsql as $r$
declare v_copia text := left(p_tabla, 42) || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISSUS'); v_n bigint; v_h numeric; v_n2 bigint; v_h2 numeric;
begin
  execute format('lock table public.%I in access exclusive mode', p_tabla);
  execute format('create table respaldos.%I as select %s from public.%I where %s', v_copia, p_columnas, p_tabla, p_filtro);
  execute format('alter table respaldos.%I enable row level security', v_copia);
  execute format('revoke all on respaldos.%I from public, anon, authenticated', v_copia);
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from (select %s from public.%I where %s) t', p_columnas, p_tabla, p_filtro) into v_n, v_h;
  execute format('select count(*), coalesce(sum(hashtextextended(t::text, 0)), 0) from respaldos.%I t', v_copia) into v_n2, v_h2;
  if v_n <> v_n2 or v_h <> v_h2 then raise exception 'La copia de % no coincide con el original: no se cambió nada.', p_tabla; end if;
  execute format('comment on table respaldos.%I is %L', v_copia, format('Reversión 20280830000100 · copia de public.%s · %s filas · condición: %s · %s', p_tabla, v_n, p_filtro, to_char(clock_timestamp() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')));
end $r$;
do $$ begin
  perform pg_temp.respaldar('horas_efectivas_turno', 'kwh is not null or origen = ''horometro''', 'turno_id, equipo_id, horas, origen, arranque, parada, kwh');
  perform pg_temp.respaldar('iot_telemetry_minute', 'energia_kwh_min is not null or energia_kwh_max is not null', 'equipo_id, minuto, energia_kwh_min, energia_kwh_max');
end $$;
drop trigger if exists horas_efectivas_turno_iot on public.horas_efectivas_turno;
drop function if exists public.iot_horas_efectivas_medidas();
drop function if exists public.iot_medicion_turno(uuid);
drop function if exists public.iot_medicion_turno_interna(uuid);
update public.horas_efectivas_turno set origen = 'manual', kwh = null where origen = 'horometro' or kwh is not null;
alter table public.horas_efectivas_turno drop constraint if exists horas_efectivas_turno_kwh_medido, drop column if exists kwh;

create or replace function public.energia_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  h jsonb;
  v_factor numeric;
  v_eq jsonb;
  v_kwh numeric;
  v_sin integer;
  v_medidor numeric;
begin
  h := public.horas_equipos_turno(p_turno);
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  select coalesce(jsonb_agg(x || jsonb_build_object('kwh', case when x ->> 'fuente' <> 'desconocido' then round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1) end)
                            order by x ->> 'nombre'), '[]'),
         sum(round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1)) filter (where x ->> 'fuente' <> 'desconocido')
    into v_eq, v_kwh
    from jsonb_array_elements(h -> 'equipos') x
   where x ->> 'potencia_kw' is not null;
  select count(*) into v_sin from jsonb_array_elements(h -> 'equipos') x where x ->> 'potencia_kw' is null;
  select sum(c.lectura - a.lectura) into v_medidor
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = p_turno and a.momento = 'apertura';
  return jsonb_build_object('turno_h', h -> 'turno_h', 'factor_carga', v_factor, 'equipos', v_eq,
                            'kwh', round(v_kwh, 1), 'horas_desconocidas', public.turno_sin_horas_historicas(p_turno), 'equipos_sin_potencia', v_sin, 'kwh_medidor', v_medidor);
end $function$;

create or replace function public.iot_resumir_minutos_equipo(p_equipo uuid, p_desde timestamptz, p_hasta timestamptz)
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  n integer;
  v_ini timestamptz;
  v_fin timestamptz;
  v_sig timestamptz;
begin
  if p_equipo is null or p_desde is null then return 0; end if;
  v_ini := date_trunc('minute', p_desde);
  v_fin := date_trunc('minute', coalesce(p_hasta, p_desde)) + interval '1 minute';
  -- La muestra siguiente al lote cambia su avance (se calcula contra la anterior): su minuto también se rehace.
  select r.captured_at into v_sig from public.iot_telemetry_raw r
   where r.equipo_id = p_equipo and r.captured_at >= v_fin order by r.captured_at, r.id limit 1;
  if v_sig is not null then v_fin := date_trunc('minute', v_sig) + interval '1 minute'; end if;
  with res as (
    select date_trunc('minute', r.captured_at) as minuto,
           count(*)::int as muestras,
           count(*) filter (where r.state = 'RUNNING')::int as marcha,
           count(*) filter (where r.state = 'FAULT')::int as falla,
           min(r.run_seconds_total) as h_min, max(r.run_seconds_total) as h_max,
           avg(r.motor_current_a) as c_prom, min(r.motor_current_a) as c_min, max(r.motor_current_a) as c_max,
           avg(r.motor_power_kw) as p_prom, min(r.motor_power_kw) as p_min, max(r.motor_power_kw) as p_max,
           avg(r.extruder_temp_c) as t_prom, min(r.extruder_temp_c) as t_min, max(r.extruder_temp_c) as t_max,
           avg(r.feeder_hz) as hz
      from public.iot_telemetry_raw r
     where r.equipo_id = p_equipo and r.captured_at >= v_ini and r.captured_at < v_fin
     group by 1
  ), muestras as (
    -- La última muestra antes del tramo (para el avance de la primera) y las del tramo.
    (select r.id, r.captured_at, r.run_seconds_total from public.iot_telemetry_raw r
      where r.equipo_id = p_equipo and r.run_seconds_total is not null and r.captured_at < v_ini
      order by r.captured_at desc, r.id desc limit 1)
    union all
    select r.id, r.captured_at, r.run_seconds_total from public.iot_telemetry_raw r
     where r.equipo_id = p_equipo and r.run_seconds_total is not null and r.captured_at >= v_ini and r.captured_at < v_fin
  ), avances as (
    select date_trunc('minute', x.captured_at) as minuto,
           sum(least(greatest(x.dh, 0), greatest(x.dt, 0) + 10))::int as s
      from (select m.captured_at, m.run_seconds_total - lag(m.run_seconds_total) over w as dh,
                   extract(epoch from m.captured_at - lag(m.captured_at) over w) as dt
              from muestras m window w as (order by m.captured_at, m.id)) x
     where x.dh is not null and x.captured_at >= v_ini
     group by 1
  )
  insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura,
    horometro_s_min, horometro_s_max, corriente_prom, corriente_min, corriente_max, potencia_prom, potencia_min, potencia_max,
    temperatura_prom, temperatura_min, temperatura_max, hz_prom, marcha_s)
  select p_equipo, res.minuto, muestras, marcha, falla, least(1, round(muestras / 12.0, 3)), h_min, h_max,
         round(c_prom, 2), c_min, c_max, round(p_prom, 2), p_min, p_max, round(t_prom, 1), t_min, t_max, round(hz, 2),
         coalesce(a.s, 0)
    from res left join avances a on a.minuto = res.minuto
  on conflict (equipo_id, minuto) do update set
    muestras = excluded.muestras, muestras_marcha = excluded.muestras_marcha, muestras_falla = excluded.muestras_falla,
    cobertura = excluded.cobertura, horometro_s_min = excluded.horometro_s_min, horometro_s_max = excluded.horometro_s_max,
    corriente_prom = excluded.corriente_prom, corriente_min = excluded.corriente_min, corriente_max = excluded.corriente_max,
    potencia_prom = excluded.potencia_prom, potencia_min = excluded.potencia_min, potencia_max = excluded.potencia_max,
    temperatura_prom = excluded.temperatura_prom, temperatura_min = excluded.temperatura_min,
    temperatura_max = excluded.temperatura_max, hz_prom = excluded.hz_prom, marcha_s = excluded.marcha_s;
  get diagnostics n = row_count;
  return n;
end $$;

alter table public.iot_telemetry_minute drop column if exists energia_kwh_min, drop column if exists energia_kwh_max;
commit;
