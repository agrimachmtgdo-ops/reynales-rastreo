-- Reversión de 20280318000100_iot_datos_confiables: vuelven iot_recibir_lote (versión de paradas del turno),
-- iot_centro_control (versión E1) y el search_path anterior; se quita iot_resumir_minutos_equipo.
-- Los datos guardados no cambian.
create or replace function public.iot_recibir_lote(p_codigo text, p_clave text, p_lote jsonb)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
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
begin
  select * into d from public.iot_devices where codigo = upper(btrim(coalesce(p_codigo, '')));
  if d.id is null or encode(digest(convert_to(coalesce(p_clave, ''), 'UTF8'), 'sha256'), 'hex') <> d.clave_hash then
    return jsonb_build_object('error', 'clave', 'mensaje', 'Dispositivo o clave no válidos.');
  end if;
  if not d.activo then
    return jsonb_build_object('error', 'inactivo', 'mensaje', 'El dispositivo está desactivado.');
  end if;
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
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Falta message_id.');
      continue;
    end if;
    begin
      v_cap := (m ->> 'captured_at')::timestamptz;
    exception when others then v_cap := null;
    end;
    -- El DS3231 da la hora; se rechaza lo que viene del futuro o de antes del respaldo de 7 días.
    if v_cap is null or v_cap > now() + interval '5 minutes' or v_cap < now() - interval '7 days' then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Hora de captura ausente o fuera de plazo.');
      continue;
    end if;
    v_state := upper(coalesce(m ->> 'state', ''));
    if v_state not in ('RUNNING', 'STOPPED', 'FAULT', 'UNKNOWN') then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Estado no válido.');
      continue;
    end if;

    -- Variables: ruta en el mensaje, rango físico y columna.
    v_q := case when jsonb_typeof(m -> 'quality') = 'object' then m -> 'quality' else '{}'::jsonb end;
    v_vals := '{}'::jsonb;
    for v_campo in
      select * from (values
        ('run_seconds_total',  m -> 'run_seconds_total',          0::numeric, 2000000000::numeric),
        ('motor_current_a',    m #> '{motor,current_a}',          0, 2000),
        ('motor_voltage_v',    m #> '{motor,voltage_v}',          0, 1000),
        ('motor_power_kw',     m #> '{motor,power_kw}',           0, 1000),
        ('motor_pf',           m #> '{motor,pf}',                -1, 1),
        ('motor_energy_kwh',   m #> '{motor,energy_kwh}',         0, 1000000000),
        ('extruder_temp_c',    m #> '{extruder,temp_c}',        -20, 400),
        ('feeder_hz',          m #> '{feeder,hz}',                0, 120),
        ('feeder_setpoint_hz', m #> '{feeder,setpoint_hz}',       0, 120)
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

  -- Resumen por minuto de lo recién llegado (y limpieza de lo de más de 7 días), en el mismo paso.
  perform public.iot_resumir_minutos(1);

  return jsonb_build_object('aceptados', to_jsonb(v_aceptados), 'repetidos', to_jsonb(v_repetidos), 'rechazados', v_rechazados);
end $$;
revoke execute on function public.iot_recibir_lote(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.iot_recibir_lote(text, text, jsonb) to service_role;

create or replace function public.iot_centro_control()
returns jsonb language sql stable
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', q.id, 'nombre', q.nombre, 'potencia_kw', q.potencia_kw, 'capacidad_kg_h', q.capacidad_kg_h,
           'dispositivo', d.codigo, 'firmware', d.firmware, 'ultimo_contacto', d.ultimo_contacto,
           'captured_at', s.captured_at, 'received_at', s.received_at, 'state', s.state, 'estado_desde', s.estado_desde,
           'edad_s', case when s.received_at is not null then floor(extract(epoch from now() - greatest(s.received_at, s.captured_at))) end,
           'horas_total', round(s.run_seconds_total / 3600.0, 2),
           'horas_hoy', (select round(case when max(mi.horometro_s_max) is not null
                                           then (max(mi.horometro_s_max) - min(mi.horometro_s_min)) / 3600.0
                                           else sum(mi.muestras_marcha) * 5 / 3600.0 end, 2)
                           from public.iot_telemetry_minute mi
                          where mi.equipo_id = q.id
                            and mi.minuto >= (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')),
           'corriente_a', s.motor_current_a, 'tension_v', s.motor_voltage_v, 'potencia_actual_kw', s.motor_power_kw,
           'fp', s.motor_pf, 'temperatura_c', s.extruder_temp_c, 'variador_hz', s.feeder_hz
         ) order by q.nombre), '[]'::jsonb)
    from public.iot_devices d
    join public.equipos_planta q on q.id = d.equipo_id
    left join public.iot_latest_state s on s.equipo_id = q.id
   where d.activo
$$;
revoke execute on function public.iot_centro_control() from public, anon;
grant execute on function public.iot_centro_control() to authenticated;

drop function if exists public.iot_resumir_minutos_equipo(uuid, timestamptz, timestamptz);

alter function public.iot_resumir_minutos(integer) set search_path = public;
alter function public.iot_alta_dispositivo(uuid, text) set search_path = public, extensions;
alter function public.iot_activar_dispositivo(uuid, boolean) set search_path = public;
alter function public.iot_turno_de_parada(uuid, timestamptz) set search_path = public;
alter function public.iot_parada_a_turno(uuid) set search_path = public;
alter function public.iot_detectar_paradas(uuid, timestamptz) set search_path = public;
alter function public.iot_asignar_motivo_parada(uuid, uuid, text) set search_path = public;
