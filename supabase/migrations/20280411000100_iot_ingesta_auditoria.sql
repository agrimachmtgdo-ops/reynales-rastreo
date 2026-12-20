-- INDREY IoT · auditoría del 20-dic-2026 (aprobada por Ronald): la función iot-ingesta y la base.
--  1. Solo se aceptan muestras de hasta 48 h atrás (antes 7 días).
--  2. Las paradas que terminaron en un turno ya cerrado no se crean, cambian ni borran con datos atrasados.
--  3. Como máximo 30 lotes por minuto y dispositivo (rechazo pasajero: el ESP32 reintenta).
-- Reversión: supabase/revertir/20280411000100_iot_ingesta_auditoria.sql

-- 1. Contador de lotes por minuto (solo lo usa iot_recibir_lote; la app no lo lee).
alter table public.iot_devices add column if not exists lotes_desde timestamptz;
alter table public.iot_devices add column if not exists lotes_minuto integer not null default 0;

-- 2. ¿La parada terminó mientras estaba abierto un turno de la línea que ya se cerró?
create or replace function public.iot_parada_congelada(p_linea uuid, p_fin timestamptz)
returns boolean language sql stable security definer
set search_path = public, pg_temp as $$
  select p_fin is not null and p_linea is not null and exists (
    select 1 from public.turnos_planta t
     where t.linea_id = p_linea and t.cerrado_en is not null and t.abierto_en is not null
       and t.abierto_en <= p_fin and t.cerrado_en >= p_fin)
$$;
revoke execute on function public.iot_parada_congelada(uuid, timestamptz) from public, anon, authenticated;

-- 3. Recepción del lote (igual que 20280318000100, con el plazo de 48 h y el límite por minuto).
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
  v_lotes integer;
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
  -- Auditoría 20-dic: como máximo 30 lotes por minuto y dispositivo (el ESP32 manda 4; al vaciar su respaldo, más).
  -- El rechazo es pasajero: el ESP32 conserva las muestras y reintenta.
  update public.iot_devices
     set lotes_desde = case when lotes_desde is null or lotes_desde <= now() - interval '1 minute' then now() else lotes_desde end,
         lotes_minuto = case when lotes_desde is null or lotes_desde <= now() - interval '1 minute' then 1 else lotes_minuto + 1 end
   where id = d.id
  returning lotes_minuto into v_lotes;
  if v_lotes > 30 then
    return jsonb_build_object('error', 'frecuencia', 'mensaje', 'Demasiados lotes en un minuto: reintente en unos segundos.');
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
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'motivo', 'Falta message_id.', 'definitivo', true);
      continue;
    end if;
    begin
      v_cap := (m ->> 'captured_at')::timestamptz;
    exception when others then v_cap := null;
    end;
    -- El DS3231 da la hora. Ausente o de hace más de 48 h: rechazo definitivo (el ESP32 la descarta). Auditoría 20-dic:
    -- antes eran 7 días; el respaldo del ESP32 guarda unas 2 h y un plazo largo deja rehacer datos de turnos cerrados.
    -- Más de 5 min adelantada: rechazo pasajero (el ESP32 ajusta su reloj con server_time y la reintenta).
    if v_cap is null or v_cap < now() - interval '48 hours' then
      v_rechazados := v_rechazados || jsonb_build_object('message_id', v_id, 'definitivo', true,
        'motivo', case when v_cap is null then 'Hora de captura ausente.' else 'Hora de captura de hace más de 48 h.' end);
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

-- 4. Paradas (igual que 20280321000100, sin tocar las de turnos cerrados).
create or replace function public.iot_detectar_paradas(p_device uuid, p_desde timestamptz)
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  v_equipo uuid;
  v_desde timestamptz;
  r record;
  v_id uuid;
  v_vistos uuid[] := '{}';
  v_linea uuid;
begin
  select equipo_id into v_equipo from public.iot_devices where id = p_device;
  select linea_id into v_linea from public.equipos_planta where id = v_equipo;
  if v_equipo is null or p_desde is null then return 0; end if;

  v_desde := least(p_desde, coalesce((select min(inicio) from public.iot_paradas
                                       where device_id = p_device and (fin is null or fin >= p_desde)), p_desde));
  v_desde := coalesce((select max(captured_at) from public.iot_telemetry_raw
                        where device_id = p_device and captured_at < v_desde and state = 'RUNNING'),
                      (select min(captured_at) from public.iot_telemetry_raw where device_id = p_device));
  if v_desde is null then return 0; end if;

  for r in
    with m as (
      select captured_at, state <> 'RUNNING' as parada, state = 'FAULT' as falla,
             count(*) filter (where state = 'RUNNING') over (order by captured_at, id) as grupo
        from public.iot_telemetry_raw
       where device_id = p_device and captured_at >= v_desde
    ), islas as (
      select grupo, min(captured_at) as inicio, bool_or(falla) as falla from m where parada group by grupo
    )
    select i.inicio, (select min(captured_at) from m where not parada and m.grupo = i.grupo + 1) as fin, i.falla
      from islas i
  loop
    continue when r.fin is not null and r.fin - r.inicio < interval '1 minute';
    -- Auditoría 20-dic: una parada que terminó en un turno ya cerrado no se crea ni se cambia con datos atrasados.
    continue when public.iot_parada_congelada(v_linea, r.fin);
    v_id := null;
    -- La misma parada, aunque un lote atrasado le cambie el inicio: la que se cruza.
    update public.iot_paradas set inicio = r.inicio, fin = r.fin, con_falla = r.falla
     where id = (select id from public.iot_paradas
                  where device_id = p_device and not (id = any (v_vistos))
                    and not public.iot_parada_congelada(v_linea, fin)
                    and inicio < coalesce(r.fin, 'infinity') and coalesce(fin, 'infinity') > r.inicio
                  order by inicio limit 1)
    returning id into v_id;
    if v_id is null then
      insert into public.iot_paradas (device_id, equipo_id, inicio, fin, con_falla)
      values (p_device, v_equipo, r.inicio, r.fin, r.falla)
      on conflict (device_id, inicio) do update set fin = excluded.fin, con_falla = excluded.con_falla
        where not public.iot_parada_congelada(v_linea, public.iot_paradas.fin)
      returning id into v_id;
    end if;
    if v_id is not null then v_vistos := v_vistos || v_id; end if;
  end loop;

  delete from public.iot_paradas where device_id = p_device and inicio >= v_desde and not (id = any (v_vistos))
     and not public.iot_parada_congelada(v_linea, fin);
  return coalesce(array_length(v_vistos, 1), 0);
end $$;
revoke execute on function public.iot_detectar_paradas(uuid, timestamptz) from public, anon, authenticated;
