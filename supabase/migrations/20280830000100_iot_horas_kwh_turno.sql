-- INDREY IoT · paso 3 del plan (Gerencia, 30-dic-2026): las horas y los kWh que mide el ESP32 llegan al turno.
--
--   · Solo cuenta lo medido con el dispositivo puesto en servicio y validado durante TODO el turno, y con señal en al
--     menos el 95 % del turno (configuración «iot_cobertura_turno_pct»). Si falta algo, el turno sigue con las horas
--     anotadas a mano: la ausencia de dato nunca es cero y nada de un dispositivo en pruebas entra al turno.
--   · Con medición completa, las horas efectivas de esa extrusora son las del ESP32 (origen «horometro», categoría
--     «medida»), con su primer arranque y su última parada, aunque el jefe escriba otro número.
--   · El kWh del turno es la diferencia del contador de energía del analizador entre el primer y el último minuto con
--     lectura válida (tensión ≥ 300 V y contador > 0). Reemplaza la estimación potencia × horas de esa extrusora.
--   · Las paradas las sigue registrando el jefe de turno: esta migración no crea ni cambia paradas.
-- No cambia ningún turno ni hora ya registrados: hoy no hay ningún dispositivo puesto en servicio.
-- Reversión: supabase/revertir/20280830000100_iot_horas_kwh_turno.sql

-- 1 · Resumen por minuto: primera y última lectura válida del contador de energía del analizador.
alter table public.iot_telemetry_minute
  add column if not exists energia_kwh_min numeric,
  add column if not exists energia_kwh_max numeric;
comment on column public.iot_telemetry_minute.energia_kwh_min is
  'Menor lectura válida del contador de energía del analizador en el minuto (tensión ≥ 300 V y contador > 0). Null = sin lectura válida.';

create or replace function public.iot_resumir_minutos_equipo(p_equipo uuid, p_desde timestamp with time zone, p_hasta timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
           avg(r.feeder_hz) as hz,
           -- Paso 3: contador de energía del analizador, solo lecturas válidas (con tensión y distinto de cero).
           min(r.motor_energy_kwh) filter (where r.motor_energy_kwh > 0 and coalesce(r.motor_voltage_v, 0) >= 300) as e_min,
           max(r.motor_energy_kwh) filter (where r.motor_energy_kwh > 0 and coalesce(r.motor_voltage_v, 0) >= 300) as e_max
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
    temperatura_prom, temperatura_min, temperatura_max, hz_prom, marcha_s, energia_kwh_min, energia_kwh_max)
  select p_equipo, res.minuto, muestras, marcha, falla, least(1, round(muestras / 12.0, 3)), h_min, h_max,
         round(c_prom, 2), c_min, c_max, round(p_prom, 2), p_min, p_max, round(t_prom, 1), t_min, t_max, round(hz, 2),
         coalesce(a.s, 0), e_min, e_max
    from res left join avances a on a.minuto = res.minuto
  on conflict (equipo_id, minuto) do update set
    muestras = excluded.muestras, muestras_marcha = excluded.muestras_marcha, muestras_falla = excluded.muestras_falla,
    cobertura = excluded.cobertura, horometro_s_min = excluded.horometro_s_min, horometro_s_max = excluded.horometro_s_max,
    corriente_prom = excluded.corriente_prom, corriente_min = excluded.corriente_min, corriente_max = excluded.corriente_max,
    potencia_prom = excluded.potencia_prom, potencia_min = excluded.potencia_min, potencia_max = excluded.potencia_max,
    temperatura_prom = excluded.temperatura_prom, temperatura_min = excluded.temperatura_min,
    temperatura_max = excluded.temperatura_max, hz_prom = excluded.hz_prom, marcha_s = excluded.marcha_s,
    energia_kwh_min = excluded.energia_kwh_min, energia_kwh_max = excluded.energia_kwh_max;
  get diagnostics n = row_count;
  return n;
end $function$;

-- 2 · kWh medido del turno, guardado junto a las horas (las lecturas crudas se borran a los 7 días).
alter table public.horas_efectivas_turno
  add column kwh numeric(10,1) constraint horas_efectivas_turno_kwh check (kwh >= 0),
  add constraint horas_efectivas_turno_kwh_medido check (kwh is null or origen = 'horometro');
comment on column public.horas_efectivas_turno.kwh is
  'kWh del turno medidos por el analizador del ESP32 puesto en servicio. Null = no medido (se estima potencia × horas).';

-- 3 · Medición del ESP32 en un turno, por extrusora de la línea con un dispositivo en servicio durante todo el turno.
create function public.iot_medicion_turno_interna(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  t public.turnos_planta;
  d jsonb;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_min numeric;
  v_pct integer := public.config_entero('iot_cobertura_turno_pct', 95);
  r jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return '[]'::jsonb; end if;
  d := public.duracion_turno_interna(t.id);
  v_desde := date_trunc('minute', (d ->> 'desde')::timestamptz);
  v_hasta := (d ->> 'hasta')::timestamptz;
  v_min := extract(epoch from v_hasta - v_desde) / 60;
  if v_min < 1 then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', q.id, 'nombre', q.nombre, 'dispositivo', ps.codigo,
           'marcha_h', round(coalesce(m.marcha_s, 0) / 3600.0, 2),
           'senal_pct', least(100, floor(100 * coalesce(m.cob, 0) / v_min))::int,
           'arranque', m.arr,
           'parada', case when m.par is not null then least(date_trunc('minute', least(m.par + interval '1 minute', v_hasta) + interval '59 seconds'),
                                                             date_trunc('minute', v_hasta) + interval '1 minute') end,
           'kwh', case when m.e_ini is not null and m.e_fin >= m.e_ini then round(m.e_fin - m.e_ini, 1) end,
           'completa', 100 * coalesce(m.cob, 0) / v_min >= v_pct) order by q.nombre), '[]'::jsonb)
    into r
    from public.equipos_planta q
    join public.iot_puestas_servicio ps on ps.equipo_id = q.id and ps.activado_en <= v_desde and coalesce(ps.hasta, 'infinity') >= v_hasta
    left join lateral (
      select sum(x.cobertura) as cob,
             sum(least(greatest(x.marcha_s, 0), 60)) as marcha_s,
             min(x.minuto) filter (where x.marcha_s > 0) as arr,
             max(x.minuto) filter (where x.marcha_s > 0) as par,
             (array_agg(x.energia_kwh_min order by x.minuto) filter (where x.energia_kwh_min is not null))[1] as e_ini,
             (array_agg(x.energia_kwh_max order by x.minuto desc) filter (where x.energia_kwh_max is not null))[1] as e_fin
        from public.iot_telemetry_minute x
       where x.equipo_id = q.id and x.minuto >= v_desde and x.minuto < v_hasta) m on true
   where q.linea_id = t.linea_id and q.activo;
  return r;
end $$;
revoke execute on function public.iot_medicion_turno_interna(uuid) from public, anon, authenticated;

create function public.iot_medicion_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.lee_planta() then raise exception 'Sin permiso para ver el turno.' using errcode = '42501'; end if;
  return public.iot_medicion_turno_interna(p_turno);
end $$;
revoke execute on function public.iot_medicion_turno(uuid) from public, anon;
grant execute on function public.iot_medicion_turno(uuid) to authenticated;

-- 4 · Al anotar o corregir las horas de una extrusora con medición completa, mandan las del ESP32.
create function public.iot_horas_efectivas_medidas()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  m jsonb;
begin
  select x into m from jsonb_array_elements(public.iot_medicion_turno_interna(new.turno_id)) x
   where x ->> 'equipo_id' = new.equipo_id::text and (x ->> 'completa')::boolean;
  if m is null then
    -- Sin medición completa: quedan las horas anotadas y no hay kWh medido (no se supone).
    if new.origen = 'horometro' then new.origen := 'manual'; end if;
    new.kwh := null;
    return new;
  end if;
  new.horas := (m ->> 'marcha_h')::numeric;
  new.origen := 'horometro';
  new.kwh := (m ->> 'kwh')::numeric;
  new.motivo_sin_reloj := null;
  if m ->> 'arranque' is not null and (m ->> 'parada')::timestamptz > (m ->> 'arranque')::timestamptz then
    new.arranque := (m ->> 'arranque')::timestamptz;
    new.parada := (m ->> 'parada')::timestamptz;
  else
    new.arranque := null;
    new.parada := null;
  end if;
  return new;
end $$;
revoke execute on function public.iot_horas_efectivas_medidas() from public, anon, authenticated;
create trigger horas_efectivas_turno_iot before insert or update on public.horas_efectivas_turno
  for each row execute function public.iot_horas_efectivas_medidas();

-- 5 · Energía del turno: el kWh medido reemplaza la estimación potencia × horas de esa extrusora.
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
  v_medido numeric;
begin
  h := public.horas_equipos_turno(p_turno);
  v_factor := coalesce((select (valor ->> 'factor')::numeric from public.configuracion where clave = 'factor_carga_energia'), 1);
  with e as (
    select x, k.kwh as medido,
           case when x ->> 'fuente' <> 'desconocido'
                then coalesce(k.kwh, round((x ->> 'potencia_kw')::numeric * (x ->> 'marcha_h')::numeric * v_factor, 1)) end as kwh
      from jsonb_array_elements(h -> 'equipos') x
      left join public.horas_efectivas_turno k on k.turno_id = p_turno and k.equipo_id = (x ->> 'id')::uuid and k.origen = 'horometro'
     where x ->> 'potencia_kw' is not null or k.kwh is not null
  )
  select coalesce(jsonb_agg(e.x || jsonb_build_object('kwh', e.kwh, 'kwh_medido', e.medido is not null) order by e.x ->> 'nombre'), '[]'),
         sum(e.kwh), sum(e.medido)
    into v_eq, v_kwh, v_medido
    from e;
  select count(*) into v_sin from jsonb_array_elements(h -> 'equipos') x
   where x ->> 'potencia_kw' is null
     and not exists (select 1 from public.horas_efectivas_turno k where k.turno_id = p_turno and k.equipo_id = (x ->> 'id')::uuid and k.kwh is not null);
  select sum(c.lectura - a.lectura) into v_medidor
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = p_turno and a.momento = 'apertura';
  return jsonb_build_object('turno_h', h -> 'turno_h', 'factor_carga', v_factor, 'equipos', v_eq,
                            'kwh', round(v_kwh, 1), 'horas_desconocidas', public.turno_sin_horas_historicas(p_turno), 'equipos_sin_potencia', v_sin, 'kwh_medidor', v_medidor,
                            'kwh_esp32', v_medido);
end $function$;

-- 6 · Rehacer los minutos que todavía tienen lecturas crudas, para que guarden también la energía.
do $$
declare e record;
begin
  for e in select equipo_id, min(captured_at) as desde, max(captured_at) as hasta from public.iot_telemetry_raw group by equipo_id loop
    perform public.iot_resumir_minutos_equipo(e.equipo_id, e.desde, e.hasta);
  end loop;
end $$;
