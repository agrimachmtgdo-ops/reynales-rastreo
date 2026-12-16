-- INDREY IoT · Entrega 1 · datos de marcha de las extrusoras al ERP (plan aprobado por Ronald, 16-dic: «Sí, empieza»).
-- El ESP32 de cada extrusora mide cada 5 s (marcha por contacto auxiliar en GPIO32, falla en GPIO33, horómetro
-- retentivo) y envía lotes cada 15 s a la función iot-ingesta. Aquí queda lo que recibe y muestra esos datos.
--  1. iot_devices: un dispositivo por equipo, con su clave guardada solo como huella SHA-256.
--  2. iot_telemetry_raw: cada muestra tal como llegó (7 días). Un message_id repetido no se guarda dos veces.
--  3. iot_telemetry_minute: resumen por minuto (prom/mín/máx); de aquí salen horas de hoy y tendencias.
--  4. iot_latest_state: última lectura por equipo, con tiempo real para la pantalla «Centro de control».
--  5. iot_recibir_lote: valida clave, tipos y rangos; guarda; actualiza el último estado. Solo service_role (la función).
--  6. iot_resumir_minutos: cada minuto (pg_cron) resume lo recibido y borra crudos de más de 7 días.
--  7. iot_alta_dispositivo / iot_activar_dispositivo: el administrador da de alta (clave mostrada una sola vez) o apaga.
--  8. iot_centro_control: lo que muestra la pantalla, por equipo con dispositivo.
--  9. Potencias reales de placa: Extrusora - 1 = 110 kW (WEG), Extrusora - 2 = 132 kW (Siemens).
-- Todas las variables admiten nulo: lo que el equipo no mide (corriente, potencia, temperatura, variador hasta E2 y E3)
-- queda vacío; nunca se rellena con cero. Solo lectura: nada aquí manda órdenes al motor ni al variador.

-- 1. Dispositivos ----------------------------------------------------------------------------------------------------
create table if not exists public.iot_devices (
  id              uuid primary key default gen_random_uuid(),
  codigo          text not null unique check (codigo ~ '^[A-Z0-9][A-Z0-9-]{1,19}$'),
  equipo_id       uuid not null references public.equipos_planta (id) on delete restrict,
  clave_hash      text not null check (clave_hash ~ '^[0-9a-f]{64}$'),
  firmware        text check (firmware is null or length(firmware) <= 30),
  activo          boolean not null default true,
  ultimo_contacto timestamptz,
  creado_en       timestamptz not null default now(),
  creado_por      uuid default auth.uid()
);
create unique index if not exists iot_devices_un_activo_por_equipo on public.iot_devices (equipo_id) where activo;
comment on table public.iot_devices is 'INDREY IoT: un ESP32 por equipo. La clave del dispositivo se guarda solo como huella SHA-256.';

-- 2. Muestras crudas -------------------------------------------------------------------------------------------------
create table if not exists public.iot_telemetry_raw (
  id                 bigint generated always as identity primary key,
  device_id          uuid not null references public.iot_devices (id) on delete cascade,
  equipo_id          uuid not null references public.equipos_planta (id) on delete cascade,
  message_id         text not null check (length(message_id) between 1 and 64),
  sequence           bigint,
  captured_at        timestamptz not null,
  received_at        timestamptz not null default now(),
  state              text not null check (state in ('RUNNING', 'STOPPED', 'FAULT', 'UNKNOWN')),
  run_seconds_total  bigint,
  motor_current_a    numeric,
  motor_voltage_v    numeric,
  motor_power_kw     numeric,
  motor_pf           numeric,
  motor_energy_kwh   numeric,
  extruder_temp_c    numeric,
  feeder_hz          numeric,
  feeder_setpoint_hz numeric,
  quality            jsonb not null default '{}'::jsonb,
  payload            jsonb not null,
  unique (device_id, message_id)
);
create index if not exists iot_telemetry_raw_equipo_captura on public.iot_telemetry_raw (equipo_id, captured_at);
create index if not exists iot_telemetry_raw_recibido on public.iot_telemetry_raw (received_at);

-- 3. Resumen por minuto ----------------------------------------------------------------------------------------------
create table if not exists public.iot_telemetry_minute (
  equipo_id         uuid not null references public.equipos_planta (id) on delete cascade,
  minuto            timestamptz not null,
  muestras          integer not null,
  muestras_marcha   integer not null,
  muestras_falla    integer not null,
  cobertura         numeric not null,
  horometro_s_min   bigint,
  horometro_s_max   bigint,
  corriente_prom    numeric, corriente_min numeric, corriente_max numeric,
  potencia_prom     numeric, potencia_min  numeric, potencia_max  numeric,
  temperatura_prom  numeric, temperatura_min numeric, temperatura_max numeric,
  hz_prom           numeric,
  primary key (equipo_id, minuto)
);

-- 4. Último estado ---------------------------------------------------------------------------------------------------
create table if not exists public.iot_latest_state (
  equipo_id          uuid primary key references public.equipos_planta (id) on delete cascade,
  device_id          uuid not null references public.iot_devices (id) on delete cascade,
  captured_at        timestamptz not null,
  received_at        timestamptz not null,
  state              text not null,
  estado_desde       timestamptz not null,
  run_seconds_total  bigint,
  motor_current_a    numeric,
  motor_voltage_v    numeric,
  motor_power_kw     numeric,
  motor_pf           numeric,
  extruder_temp_c    numeric,
  feeder_hz          numeric,
  quality            jsonb not null default '{}'::jsonb
);

-- Seguridad: lee el personal de planta; nadie escribe por la API (solo las funciones de abajo).
alter table public.iot_devices          enable row level security;
alter table public.iot_telemetry_raw    enable row level security;
alter table public.iot_telemetry_minute enable row level security;
alter table public.iot_latest_state     enable row level security;
drop policy if exists iot_devices_leer on public.iot_devices;
drop policy if exists iot_telemetry_raw_leer on public.iot_telemetry_raw;
drop policy if exists iot_telemetry_minute_leer on public.iot_telemetry_minute;
drop policy if exists iot_latest_state_leer on public.iot_latest_state;
create policy iot_devices_leer          on public.iot_devices          for select to authenticated using (public.lee_planta());
create policy iot_telemetry_raw_leer    on public.iot_telemetry_raw    for select to authenticated using (public.lee_planta());
create policy iot_telemetry_minute_leer on public.iot_telemetry_minute for select to authenticated using (public.lee_planta());
create policy iot_latest_state_leer     on public.iot_latest_state     for select to authenticated using (public.lee_planta());
revoke all on public.iot_devices, public.iot_telemetry_raw, public.iot_telemetry_minute, public.iot_latest_state from anon;
revoke insert, update, delete on public.iot_devices, public.iot_telemetry_raw, public.iot_telemetry_minute, public.iot_latest_state from authenticated;
-- La huella de la clave no se muestra ni al personal.
revoke select on public.iot_devices from authenticated;
grant select (id, codigo, equipo_id, firmware, activo, ultimo_contacto, creado_en) on public.iot_devices to authenticated;

-- 5. Recepción de un lote --------------------------------------------------------------------------------------------
-- Número dentro de un rango físico; fuera de rango o con otro tipo → nulo (y queda anotado en quality).
create or replace function public.iot_numero(p jsonb, p_min numeric, p_max numeric)
returns numeric language sql immutable set search_path = public as $$
  select case when jsonb_typeof(p) = 'number' and (p::text)::numeric between p_min and p_max then (p::text)::numeric end
$$;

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
    if found then v_aceptados := v_aceptados || v_id; else v_repetidos := v_repetidos || v_id; end if;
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

  return jsonb_build_object('aceptados', to_jsonb(v_aceptados), 'repetidos', to_jsonb(v_repetidos), 'rechazados', v_rechazados);
end $$;
revoke execute on function public.iot_recibir_lote(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.iot_recibir_lote(text, text, jsonb) to service_role;

-- 6. Resumen por minuto y limpieza -----------------------------------------------------------------------------------
-- Rehace los minutos que recibieron muestras en los últimos p_ventana minutos (un lote atrasado del respaldo del
-- ESP32 también entra) y borra los crudos de más de 7 días. Devuelve cuántos minutos rehízo.
create or replace function public.iot_resumir_minutos(p_ventana integer default 10)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  n integer;
begin
  with tocados as (
    select distinct equipo_id, date_trunc('minute', captured_at) as minuto
      from public.iot_telemetry_raw
     where received_at > now() - make_interval(mins => greatest(p_ventana, 1))
  ), res as (
    select t.equipo_id, t.minuto,
           count(*)::int as muestras,
           count(*) filter (where r.state = 'RUNNING')::int as marcha,
           count(*) filter (where r.state = 'FAULT')::int as falla,
           min(r.run_seconds_total) as h_min, max(r.run_seconds_total) as h_max,
           avg(r.motor_current_a) as c_prom, min(r.motor_current_a) as c_min, max(r.motor_current_a) as c_max,
           avg(r.motor_power_kw) as p_prom, min(r.motor_power_kw) as p_min, max(r.motor_power_kw) as p_max,
           avg(r.extruder_temp_c) as t_prom, min(r.extruder_temp_c) as t_min, max(r.extruder_temp_c) as t_max,
           avg(r.feeder_hz) as hz
      from tocados t
      join public.iot_telemetry_raw r on r.equipo_id = t.equipo_id and r.captured_at >= t.minuto and r.captured_at < t.minuto + interval '1 minute'
     group by t.equipo_id, t.minuto
  )
  insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura,
    horometro_s_min, horometro_s_max, corriente_prom, corriente_min, corriente_max, potencia_prom, potencia_min, potencia_max,
    temperatura_prom, temperatura_min, temperatura_max, hz_prom)
  select equipo_id, minuto, muestras, marcha, falla, least(1, round(muestras / 12.0, 3)), h_min, h_max,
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

  delete from public.iot_telemetry_raw where captured_at < now() - interval '7 days';
  return n;
end $$;
revoke execute on function public.iot_resumir_minutos(integer) from public, anon, authenticated;

-- 7. Alta y apagado de dispositivos ----------------------------------------------------------------------------------
-- Alta: crea el dispositivo o, si el código ya existe para ese equipo, le da una clave nueva (la anterior deja de
-- servir). Devuelve la clave UNA sola vez; en la base queda solo su huella.
create or replace function public.iot_alta_dispositivo(p_equipo uuid, p_codigo text)
returns jsonb language plpgsql security definer
set search_path = public, extensions as $$
declare
  v_cod text := upper(btrim(coalesce(p_codigo, '')));
  v_clave text := encode(gen_random_bytes(32), 'hex');
  v_hash text;
  d public.iot_devices;
begin
  if not public.es_administrador() then raise exception 'Solo el administrador da de alta dispositivos.'; end if;
  if v_cod !~ '^[A-Z0-9][A-Z0-9-]{1,19}$' then raise exception 'Código no válido (ejemplo: EXT-001).'; end if;
  if not exists (select 1 from public.equipos_planta where id = p_equipo) then raise exception 'El equipo no existe.'; end if;
  v_hash := encode(digest(convert_to(v_clave, 'UTF8'), 'sha256'), 'hex');
  select * into d from public.iot_devices where codigo = v_cod;
  if d.id is not null and d.equipo_id <> p_equipo then
    raise exception 'El código % ya está asignado a otro equipo.', v_cod;
  end if;
  if exists (select 1 from public.iot_devices where equipo_id = p_equipo and activo and codigo <> v_cod) then
    raise exception 'Ese equipo ya tiene otro dispositivo activo; desactívelo primero.';
  end if;
  if d.id is null then
    insert into public.iot_devices (codigo, equipo_id, clave_hash) values (v_cod, p_equipo, v_hash) returning * into d;
  else
    update public.iot_devices set clave_hash = v_hash, activo = true where id = d.id returning * into d;
  end if;
  return jsonb_build_object('id', d.id, 'codigo', d.codigo, 'clave', v_clave);
end $$;
revoke execute on function public.iot_alta_dispositivo(uuid, text) from public, anon;
grant execute on function public.iot_alta_dispositivo(uuid, text) to authenticated;

create or replace function public.iot_activar_dispositivo(p_id uuid, p_activo boolean)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then raise exception 'Solo el administrador activa o desactiva dispositivos.'; end if;
  if p_activo and exists (select 1 from public.iot_devices x join public.iot_devices d on d.id = p_id
                           where x.equipo_id = d.equipo_id and x.activo and x.id <> d.id) then
    raise exception 'Ese equipo ya tiene otro dispositivo activo.';
  end if;
  update public.iot_devices set activo = coalesce(p_activo, false) where id = p_id;
  if not found then raise exception 'El dispositivo no existe.'; end if;
end $$;
revoke execute on function public.iot_activar_dispositivo(uuid, boolean) from public, anon;
grant execute on function public.iot_activar_dispositivo(uuid, boolean) to authenticated;

-- 8. Lo que muestra el Centro de control -----------------------------------------------------------------------------
-- Corre con los permisos de quien llama (RLS): sin permiso de planta no devuelve nada.
-- horas_hoy: horómetro de ahora menos el primero de hoy (día de La Paz); si el horómetro no viene, minutos en marcha.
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

-- Tiempo real de la pantalla (solo donde existe la publicación: Supabase).
do $rt$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'iot_latest_state') then
    alter publication supabase_realtime add table public.iot_latest_state;
  end if;
end
$rt$;

-- Tarea cada minuto (solo donde existe pg_cron: Supabase).
do $cron$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'iot-resumen-1-min';
    perform cron.schedule('iot-resumen-1-min', '* * * * *', $$select public.iot_resumir_minutos()$$);
  end if;
end
$cron$;

-- 9. Potencias de placa (solo si siguen con el valor anterior de 130 kW) ---------------------------------------------
update public.equipos_planta set potencia_kw = 110 where nombre = 'Extrusora - 1' and potencia_kw = 130;
update public.equipos_planta set potencia_kw = 132 where nombre = 'Extrusora - 2' and potencia_kw = 130;
