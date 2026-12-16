-- INDREY IoT · datos confiables (cambio 2 de la revisión del Centro de control, aprobado por Ronald el 16-dic-2026:
-- «Aprobado, los 3 cambios»). Solo cambia cómo se reciben y se cuentan los datos del ESP32; nada manda órdenes al motor.
--  1. iot_resumir_minutos_equipo: resume solo los minutos que tocó el lote, y solo de su equipo. Antes cada lote
--     rehacía los minutos de todos los equipos y dos envíos simultáneos podían dejar un minuto con menos muestras.
--  2. iot_recibir_lote:
--     · un lote a la vez por dispositivo (bloqueo dentro de la transacción);
--     · rechazos con «definitivo»: hora ausente, de hace más de 7 días, estado no válido o sin message_id → el ESP32 la
--       descarta; hora adelantada más de 5 min → pasajero, el ESP32 ajusta su reloj y la reintenta (la función
--       iot-ingesta devuelve server_time en cada respuesta);
--     · acepta los campos de E2 y E3 con el nombre del encargo del firmware (motor_current_a, extruder_temp_c…) y
--       también con el anidado anterior (motor.current_a, extruder.temp_c…);
--     · borra solo las muestras de más de 7 días de su propio dispositivo.
--  3. iot_centro_control: horas de marcha de hoy = suma de los avances del horómetro (un reinicio del ESP32 no
--     resta ni suma de más), y la edad del dato se mide con la hora de llegada al ERP, no con el reloj del ESP32.
--  4. Las funciones con permisos del dueño fijan pg_temp al final de su search_path.

-- 1. Resumen por minuto de un equipo ----------------------------------------------------------------------------------
create or replace function public.iot_resumir_minutos_equipo(p_equipo uuid, p_desde timestamptz, p_hasta timestamptz)
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  n integer;
begin
  if p_equipo is null or p_desde is null then return 0; end if;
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
     where r.equipo_id = p_equipo
       and r.captured_at >= date_trunc('minute', p_desde)
       and r.captured_at < date_trunc('minute', coalesce(p_hasta, p_desde)) + interval '1 minute'
     group by 1
  )
  insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura,
    horometro_s_min, horometro_s_max, corriente_prom, corriente_min, corriente_max, potencia_prom, potencia_min, potencia_max,
    temperatura_prom, temperatura_min, temperatura_max, hz_prom)
  select p_equipo, minuto, muestras, marcha, falla, least(1, round(muestras / 12.0, 3)), h_min, h_max,
         round(c_prom, 2), c_min, c_max, round(p_prom, 2), p_min, p_max, round(t_prom, 1), t_min, t_max, round(hz, 2)
    from res
  on conflict (equipo_id, minuto) do update set
    muestras = excluded.muestras, muestras_marcha = excluded.muestras_marcha, muestras_falla = excluded.muestras_falla,
    cobertura = excluded.cobertura, horometro_s_min = excluded.horometro_s_min, horometro_s_max = excluded.horometro_s_max,
    corriente_prom = excluded.corriente_prom, corriente_min = excluded.corriente_min, corriente_max = excluded.corriente_max,
    potencia_prom = excluded.potencia_prom, potencia_min = excluded.potencia_min, potencia_max = excluded.potencia_max,
    temperatura_prom = excluded.temperatura_prom, temperatura_min = excluded.temperatura_min,
    temperatura_max = excluded.temperatura_max, hz_prom = excluded.hz_prom;
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.iot_resumir_minutos_equipo(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- 2. Recepción de un lote (misma función, con los cambios de arriba) --------------------------------------------------
create or replace function public.iot_recibir_lote(p_codigo text, p_clave text, p_lote jsonb)
returns jsonb language plpgsql security definer
set search_path = public, extensions, pg_temp as $$
declare
  d public.iot_devices;
  m jsonb;
  v_id text;
  v_cap timestamptz;
  v_state text;
  v_q jsonb;
  v_num numeric;
  v_campo record;
  v_vals jsonb;
  v_aceptados text[] := '{}';
  v_repetidos text[] := '{}';
  v_rechazados jsonb := '[]'::jsonb;
  v_ult record;
  v_firmware text;
  v_desde timestamptz;
  v_primera timestamptz;
  v_ultima timestamptz;
begin
  select * into d from public.iot_devices where codigo = upper(btrim(coalesce(p_codigo, '')));
  if d.id is null or encode(digest(convert_to(coalesce(p_clave, ''), 'UTF8'), 'sha256'), 'hex') <> d.clave_hash then
    return jsonb_build_object('error', 'clave', 'mensaje', 'Dispositivo o clave no válidos.');
  end if;
  if not d.activo then
    return jsonb_build_object('error', 'inactivo', 'mensaje', 'El dispositivo está desactivado.');
  end if;
  -- Un lote a la vez por dispositivo: dos envíos simultáneos no se pisan el resumen del minuto ni las paradas.
  perform pg_advisory_xact_lock(hashtextextended('iot_recibir_lote:' || d.id::text, 0));
  if jsonb_typeof(p_lote) <> 'object' or coalesce(p_lote ->> 'schema_version', '') <> '1' then
    return jsonb_build_object('error', 'formato', 'mensaje', 'Se espera schema_version 1.');
  end if;
  if jsonb_typeof(p_lote -> 'samples') <> 'array' or jsonb_array_length(p_lote -> 'samples') not between 1 and 50 then
    return jsonb_build_object('error', 'formato', 'mensaje', 'El lote debe traer de 1 a 50 muestras en samples.');
  end if;
  v_firmware := left(nullif(btrim(p_lote ->> 'firmware'), ''), 30);

  for m in select value from jsonb_array_elements(p_lote -> 'samples') loop
    v_id := nullif(btrim(m ->> 'message_id'), '');
    if v_id is null or length(v_id) > 64 then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Falta message_id.', 'definitivo', true);
      continue;
    end if;
    begin
      v_cap := (m ->> 'captured_at')::timestamptz;
    exception when others then v_cap := null;
    end;
    -- El DS3231 da la hora. Ausente o de hace más de 7 días: rechazo definitivo (el ESP32 la descarta).
    -- Más de 5 min adelantada: rechazo pasajero (el ESP32 ajusta su reloj con server_time y la reintenta).
    if v_cap is null or v_cap < now() - interval '7 days' then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'definitivo', true,
        'motivo', case when v_cap is null then 'Hora de captura ausente.' else 'Hora de captura de hace más de 7 días.' end);
      continue;
    end if;
    if v_cap > now() + interval '5 minutes' then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'definitivo', false,
        'motivo', 'Hora de captura adelantada: ajuste el reloj del equipo.');
      continue;
    end if;
    v_state := upper(coalesce(m ->> 'state', ''));
    if v_state not in ('RUNNING', 'STOPPED', 'FAULT', 'UNKNOWN') then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Estado no válido.', 'definitivo', true);
      continue;
    end if;

    -- Variables: ruta en el mensaje, rango físico y columna.
    v_q := case when jsonb_typeof(m -> 'quality') = 'object' then m -> 'quality' else '{}'::jsonb end;
    v_vals := '{}'::jsonb;
    for v_campo in
      select * from (values
        ('run_seconds_total',  m -> 'run_seconds_total',          0::numeric, 2000000000::numeric),
        ('motor_current_a',    coalesce(m -> 'motor_current_a', m #> '{motor,current_a}'),          0, 2000),
        ('motor_voltage_v',    coalesce(m -> 'motor_voltage_v', m #> '{motor,voltage_v}'),          0, 1000),
        ('motor_power_kw',     coalesce(m -> 'motor_power_kw', m #> '{motor,power_kw}'),           0, 1000),
        ('motor_pf',           coalesce(m -> 'motor_pf', m #> '{motor,pf}'),                -1, 1),
        ('motor_energy_kwh',   coalesce(m -> 'motor_energy_kwh', m #> '{motor,energy_kwh}'),         0, 1000000000),
        ('extruder_temp_c',    coalesce(m -> 'extruder_temp_c', m #> '{extruder,temp_c}'),        -20, 400),
        ('feeder_hz',          coalesce(m -> 'feeder_hz', m #> '{feeder,hz}'),                0, 120),
        ('feeder_setpoint_hz', coalesce(m -> 'feeder_setpoint_hz', m #> '{feeder,setpoint_hz}'),       0, 120)
      ) as t(col, valor, minimo, maximo)
    loop
      if v_campo.valor is null or jsonb_typeof(v_campo.valor) = 'null' then continue; end if;
      v_num := public.iot_numero(v_campo.valor, v_campo.minimo, v_campo.maximo);
      if v_num is null then
        v_q := v_q || jsonb_build_object(v_campo.col, 'fuera_de_rango');
      else
        v_vals := v_vals || jsonb_build_object(v_campo.col, v_num);
      end if;
    end loop;

    insert into public.iot_telemetry_raw (device_id, equipo_id, message_id, sequence, captured_at, state, run_seconds_total,
      motor_current_a, motor_voltage_v, motor_power_kw, motor_pf, motor_energy_kwh, extruder_temp_c, feeder_hz, feeder_setpoint_hz,
      quality, payload)
    values (d.id, d.equipo_id, v_id, public.iot_numero(m -> 'sequence', 0, 9e18)::bigint, v_cap, v_state,
      (v_vals ->> 'run_seconds_total')::bigint, (v_vals ->> 'motor_current_a')::numeric, (v_vals ->> 'motor_voltage_v')::numeric,
      (v_vals ->> 'motor_power_kw')::numeric, (v_vals ->> 'motor_pf')::numeric, (v_vals ->> 'motor_energy_kwh')::numeric,
      (v_vals ->> 'extruder_temp_c')::numeric, (v_vals ->> 'feeder_hz')::numeric, (v_vals ->> 'feeder_setpoint_hz')::numeric,
      v_q, m)
    on conflict (device_id, message_id) do nothing;
    if found then
      v_aceptados := v_aceptados || v_id;
      v_primera := least(v_primera, v_cap);
      v_ultima := greatest(v_ultima, v_cap);
    else
      v_repetidos := v_repetidos || v_id;
    end if;
  end loop;

  -- Último estado: la muestra más nueva de este dispositivo (un lote atrasado no pisa una lectura más nueva).
  select * into v_ult from public.iot_telemetry_raw r where r.device_id = d.id order by r.captured_at desc, r.id desc limit 1;
  if v_ult.id is not null then
    -- Desde cuándo está en este estado: la primera muestra después de la última con otro estado.
    v_desde := coalesce((select min(r.captured_at) from public.iot_telemetry_raw r
                          where r.device_id = d.id
                            and r.captured_at > coalesce((select max(o.captured_at) from public.iot_telemetry_raw o
                                                           where o.device_id = d.id and o.state <> v_ult.state), '-infinity')),
                        v_ult.captured_at);
    insert into public.iot_latest_state as s (equipo_id, device_id, captured_at, received_at, state, estado_desde, run_seconds_total,
      motor_current_a, motor_voltage_v, motor_power_kw, motor_pf, extruder_temp_c, feeder_hz, quality)
    values (d.equipo_id, d.id, v_ult.captured_at, now(), v_ult.state, v_desde, v_ult.run_seconds_total,
      v_ult.motor_current_a, v_ult.motor_voltage_v, v_ult.motor_power_kw, v_ult.motor_pf, v_ult.extruder_temp_c, v_ult.feeder_hz, v_ult.quality)
    on conflict (equipo_id) do update set
      device_id = excluded.device_id,
      captured_at = excluded.captured_at,
      received_at = excluded.received_at,
      -- «Detenida desde»: cambia solo cuando cambia el estado; si no, se mantiene.
      estado_desde = case when s.state = excluded.state and s.device_id = excluded.device_id then s.estado_desde
                          else v_desde end,
      state = excluded.state,
      run_seconds_total = excluded.run_seconds_total,
      motor_current_a = excluded.motor_current_a,
      motor_voltage_v = excluded.motor_voltage_v,
      motor_power_kw = excluded.motor_power_kw,
      motor_pf = excluded.motor_pf,
      extruder_temp_c = excluded.extruder_temp_c,
      feeder_hz = excluded.feeder_hz,
      quality = excluded.quality
    where excluded.captured_at >= s.captured_at;
  end if;

  update public.iot_devices set ultimo_contacto = now(), firmware = coalesce(v_firmware, firmware) where id = d.id;

  -- Paradas: rehace las de este dispositivo desde la muestra más antigua recién aceptada. Un error aquí no
  -- impide guardar el lote (las paradas se recalculan con el lote siguiente).
  if v_primera is not null then
    begin
      perform public.iot_detectar_paradas(d.id, v_primera);
    exception when others then
      raise warning 'iot_detectar_paradas: %', sqlerrm;
    end;
  end if;

  -- Resumen de los minutos que tocó este lote, solo de este equipo, y limpieza de sus muestras de más de 7 días.
  if v_primera is not null then
    perform public.iot_resumir_minutos_equipo(d.equipo_id, v_primera, v_ultima);
  end if;
  delete from public.iot_telemetry_raw where device_id = d.id and received_at < now() - interval '7 days';

  return jsonb_build_object('aceptados', to_jsonb(v_aceptados), 'repetidos', to_jsonb(v_repetidos), 'rechazados', v_rechazados);
end $$;
revoke execute on function public.iot_recibir_lote(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.iot_recibir_lote(text, text, jsonb) to service_role;

-- 3. Lo que muestra el Centro de control -----------------------------------------------------------------------------
-- Corre con los permisos de quien llama (RLS): sin permiso de planta no devuelve nada.
create or replace function public.iot_centro_control()
returns jsonb language sql stable
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', q.id, 'nombre', q.nombre, 'potencia_kw', q.potencia_kw, 'capacidad_kg_h', q.capacidad_kg_h,
           'dispositivo', d.codigo, 'firmware', d.firmware, 'ultimo_contacto', d.ultimo_contacto,
           'captured_at', s.captured_at, 'received_at', s.received_at, 'state', s.state, 'estado_desde', s.estado_desde,
           'edad_s', case when s.received_at is not null then floor(extract(epoch from now() - s.received_at)) end,
           'horas_total', round(s.run_seconds_total / 3600.0, 2),
           'marcha_hoy_s', h.marcha_s,
           'horas_hoy', coalesce(round(h.marcha_s / 3600.0, 2),
                          (select round(sum(mi.muestras_marcha) * 5 / 3600.0, 2)
                             from public.iot_telemetry_minute mi
                            where mi.equipo_id = q.id
                              and mi.minuto >= (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz'))),
           'corriente_a', s.motor_current_a, 'tension_v', s.motor_voltage_v, 'potencia_actual_kw', s.motor_power_kw,
           'fp', s.motor_pf, 'temperatura_c', s.extruder_temp_c, 'variador_hz', s.feeder_hz
         ) order by q.nombre), '[]'::jsonb)
    from public.iot_devices d
    join public.equipos_planta q on q.id = d.equipo_id
    left join public.iot_latest_state s on s.equipo_id = q.id
    -- Marcha de hoy: suma de los avances del horómetro entre muestras seguidas. Un retroceso (el ESP32 se reinició o
    -- se recargó) no resta, y ningún avance puede ser mayor que el tiempo entre las dos muestras (+10 s de margen).
    left join lateral (
      select sum(least(greatest(x.dh, 0), greatest(x.dt, 0) + 10))::bigint as marcha_s
        from (select r.run_seconds_total - lag(r.run_seconds_total) over w as dh,
                     extract(epoch from r.captured_at - lag(r.captured_at) over w) as dt
                from public.iot_telemetry_raw r
               where r.equipo_id = q.id and r.run_seconds_total is not null
                 and r.captured_at >= (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')
              window w as (order by r.captured_at, r.id)) x
       where x.dh is not null
    ) h on true
   where d.activo
$$;
revoke execute on function public.iot_centro_control() from public, anon;
grant execute on function public.iot_centro_control() to authenticated;

-- 4. pg_temp al final del search_path de las funciones con permisos del dueño ----------------------------------------
alter function public.iot_resumir_minutos(integer) set search_path = public, pg_temp;
alter function public.iot_alta_dispositivo(uuid, text) set search_path = public, extensions, pg_temp;
alter function public.iot_activar_dispositivo(uuid, boolean) set search_path = public, pg_temp;
alter function public.iot_turno_de_parada(uuid, timestamptz) set search_path = public, pg_temp;
alter function public.iot_parada_a_turno(uuid) set search_path = public, pg_temp;
alter function public.iot_detectar_paradas(uuid, timestamptz) set search_path = public, pg_temp;
alter function public.iot_asignar_motivo_parada(uuid, uuid, text) set search_path = public, pg_temp;
