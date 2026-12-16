-- INDREY IoT · Paradas del turno desde el ESP32 (revisión del Centro de control; Ronald, 16-dic: «Aprobado, los 3 cambios»).
-- Ronald detectó que las paradas de las extrusoras no se veían ni llegaban al turno. Aquí:
--  1. iot_paradas: cada parada que marca el ESP32 (de marcha a parada y vuelta a marcha), de 1 minuto o más.
--     Se arma sola con cada lote; un lote atrasado del respaldo del ESP32 la corrige.
--  2. El jefe de turno pone el motivo (motivos de parada del ERP) con iot_asignar_motivo_parada.
--  3. Con motivo y terminada, la parada pasa al turno de su línea como un evento «parada» con su hora de inicio y de
--     fin, el equipo y el tipo habitual del motivo. Si ya hay una parada anotada a mano que se cruza, no se duplica:
--     se enlaza con esa. Si el turno no la admite (no hay turno abierto, ya se aprobó, pasó el plazo), queda en la
--     lista con la razón, y el jefe la ve.
--  4. Índice (device_id, captured_at desc) en las muestras crudas, para buscar rápido por dispositivo.
-- La regla «10 minutos o más» sigue solo para lo que se anota a mano. Solo lectura del motor: nada aquí manda órdenes.
-- Reversión: supabase/revertir/20280317000100_iot_paradas.sql

-- 1. Tabla -----------------------------------------------------------------------------------------------------------
create table if not exists public.iot_paradas (
  id              uuid primary key default gen_random_uuid(),
  device_id       uuid not null references public.iot_devices (id) on delete cascade,
  equipo_id       uuid not null references public.equipos_planta (id) on delete cascade,
  inicio          timestamptz not null,
  fin             timestamptz,
  con_falla       boolean not null default false,
  motivo_id       uuid references public.motivos_planta (id) on delete restrict,
  nota            text check (nota is null or length(btrim(nota)) between 2 and 300),
  motivo_por      uuid references public.usuarios (id) on delete set null,
  motivo_en       timestamptz,
  turno_id        uuid references public.turnos_planta (id) on delete set null,
  evento_turno_id uuid references public.eventos_turno (id) on delete set null,
  evento_propio   boolean not null default false,
  turno_aviso     text,
  creado_en       timestamptz not null default now(),
  unique (device_id, inicio),
  constraint iot_paradas_fin check (fin is null or fin > inicio),
  constraint iot_paradas_motivo check ((motivo_id is null) = (motivo_en is null))
);
create index if not exists iot_paradas_equipo_inicio on public.iot_paradas (equipo_id, inicio desc);
comment on table public.iot_paradas is
  'INDREY IoT: paradas que marca el ESP32 (1 min o más). El jefe de turno pone el motivo y la parada pasa al turno.';
comment on column public.iot_paradas.evento_propio is 'true: el evento del turno lo creó esta parada; false: se enlazó con una parada anotada a mano.';
comment on column public.iot_paradas.turno_aviso is 'Por qué la parada no pasó al turno (vacío si pasó o si aún no tiene motivo).';

alter table public.iot_paradas enable row level security;
drop policy if exists iot_paradas_leer on public.iot_paradas;
create policy iot_paradas_leer on public.iot_paradas for select to authenticated using (public.lee_planta());
revoke all on public.iot_paradas from anon;
revoke insert, update, delete on public.iot_paradas from authenticated;

create index if not exists iot_telemetry_raw_dispositivo_captura on public.iot_telemetry_raw (device_id, captured_at desc);

-- 2. Pasar una parada al turno ---------------------------------------------------------------------------------------
-- Turno de la línea del equipo que cubre la hora de inicio: desde la apertura (o la hora de inicio del turno, lo que
-- sea antes) hasta el cierre (o, si sigue abierto, ahora o la hora de fin del turno, lo que sea después).
create or replace function public.iot_turno_de_parada(p_equipo uuid, p_inicio timestamptz)
returns uuid language sql stable security definer
set search_path = public as $$
  select tp.id
    from public.turnos_planta tp
    join public.equipos_planta e on e.linea_id = tp.linea_id and e.id = p_equipo
    left join public.turnos_plantilla pl on pl.id = tp.turno_id
   where p_inicio >= least(tp.abierto_en,
                           coalesce((tp.fecha + coalesce(tp.hora_inicio, pl.hora_inicio)) at time zone 'America/La_Paz', tp.abierto_en))
     and p_inicio < coalesce(tp.cerrado_en, greatest(now(), public.fin_turno_planta(tp)))
   order by tp.abierto_en desc
   limit 1
$$;
revoke execute on function public.iot_turno_de_parada(uuid, timestamptz) from public, anon, authenticated;

-- Con motivo y terminada: crea el evento «parada» del turno (o la enlaza con una anotada a mano que se cruza).
-- No lanza errores: si el turno no la admite, deja la razón en turno_aviso.
create or replace function public.iot_parada_a_turno(p_parada uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  p public.iot_paradas;
  t public.turnos_planta;
  v_fin timestamptz;
  v_razon text;
  v_cruce uuid;
  v_tipo text;
  v_id uuid;
begin
  select * into p from public.iot_paradas where id = p_parada for update;
  if p.id is null or p.motivo_id is null or p.fin is null then return; end if;
  if p.evento_turno_id is not null then
    -- Ya está en el turno. Si allí la anularon, no se vuelve a crear sola: queda así hasta que el jefe le ponga motivo otra vez.
    if exists (select 1 from public.eventos_turno where id = p.evento_turno_id and anulado_en is not null) then
      update public.iot_paradas set turno_aviso = 'Se anuló en el turno.' where id = p.id and turno_aviso is distinct from 'Se anuló en el turno.';
    end if;
    return;
  end if;

  select * into t from public.turnos_planta where id = public.iot_turno_de_parada(p.equipo_id, p.inicio) for update;
  if t.id is null then
    update public.iot_paradas set turno_id = null, turno_aviso = 'No había turno abierto en su línea a esa hora.' where id = p.id;
    return;
  end if;

  -- Una parada que sigue después del cierre del turno se cuenta hasta el cierre.
  v_fin := case when t.cerrado_en is not null then least(p.fin, t.cerrado_en) else p.fin end;
  v_razon := public.turno_rechaza_eventos(t);
  if v_razon is null and v_fin <= p.inicio then v_razon := 'La parada empezó después del cierre del turno.'; end if;
  if v_razon is null and v_fin - p.inicio > interval '12 hours' then v_razon := 'Dura más de 12 horas: anótela a mano por partes.'; end if;
  if v_razon is not null then
    update public.iot_paradas set turno_id = t.id, turno_aviso = v_razon where id = p.id;
    return;
  end if;

  -- ¿Ya hay una parada del turno (anotada a mano o de la otra extrusora) que se cruza? Se enlaza, no se duplica.
  select e.id into v_cruce
    from public.eventos_turno e
   where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null and e.parada_inicio is not null
     and tstzrange(e.parada_inicio, coalesce(e.parada_fin, 'infinity')) && tstzrange(p.inicio, v_fin)
   order by e.parada_inicio limit 1;
  if v_cruce is not null then
    update public.iot_paradas set turno_id = t.id, evento_turno_id = v_cruce, evento_propio = false, turno_aviso = null where id = p.id;
    return;
  end if;

  select coalesce(parada_tipo, 'no_planificada') into v_tipo from public.motivos_planta where id = p.motivo_id;
  begin
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin,
      parada_tipo, registrado_por)
    values (t.id, gen_random_uuid(), 'parada', greatest(1, round(extract(epoch from v_fin - p.inicio) / 60))::integer,
      p.motivo_id, p.equipo_id, coalesce(p.nota, 'Detectada por el ESP32'), p.inicio, v_fin, coalesce(v_tipo, 'no_planificada'),
      p.motivo_por)
    returning id into v_id;
  exception when others then
    update public.iot_paradas set turno_id = t.id, turno_aviso = left('No pasó al turno: ' || sqlerrm, 300) where id = p.id;
    return;
  end;
  update public.iot_paradas set turno_id = t.id, evento_turno_id = v_id, evento_propio = true, turno_aviso = null where id = p.id;
end $$;
revoke execute on function public.iot_parada_a_turno(uuid) from public, anon, authenticated;

-- 3. Detectar las paradas de un dispositivo ---------------------------------------------------------------------------
-- Rehace las paradas desde p_desde (y desde el inicio de una parada abierta o que lo cubre), partiendo de la última
-- muestra en marcha anterior. Parada = muestras seguidas que no son RUNNING (STOPPED, FAULT o UNKNOWN); termina en la
-- primera muestra RUNNING. Se guardan las que duran 1 minuto o más y las que siguen abiertas.
-- Las paradas sin motivo que ya no aparecen (por ejemplo, ahora duran menos de 1 minuto) se borran.
create or replace function public.iot_detectar_paradas(p_device uuid, p_desde timestamptz)
returns integer language plpgsql security definer
set search_path = public as $$
declare
  v_equipo uuid;
  v_desde timestamptz;
  r record;
  v_id uuid;
  v_vistos uuid[] := '{}';
begin
  select equipo_id into v_equipo from public.iot_devices where id = p_device;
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
    v_id := null;
    -- La misma parada, aunque un lote atrasado le cambie el inicio: la que se cruza (primero la que tiene motivo).
    update public.iot_paradas set inicio = r.inicio, fin = r.fin, con_falla = r.falla
     where id = (select id from public.iot_paradas
                  where device_id = p_device and not (id = any (v_vistos))
                    and inicio < coalesce(r.fin, 'infinity') and coalesce(fin, 'infinity') > r.inicio
                  order by motivo_id is null, inicio limit 1)
    returning id into v_id;
    if v_id is null then
      insert into public.iot_paradas (device_id, equipo_id, inicio, fin, con_falla)
      values (p_device, v_equipo, r.inicio, r.fin, r.falla)
      on conflict (device_id, inicio) do update set fin = excluded.fin, con_falla = excluded.con_falla
      returning id into v_id;
    end if;
    v_vistos := v_vistos || v_id;
    perform public.iot_parada_a_turno(v_id);
  end loop;

  delete from public.iot_paradas
   where device_id = p_device and inicio >= v_desde and motivo_id is null and not (id = any (v_vistos));

  -- Paradas con motivo que no pasaron al turno (por ejemplo, el turno se abrió después): se reintenta.
  for r in select id from public.iot_paradas
            where device_id = p_device and motivo_id is not null and fin is not null and evento_turno_id is null
              and inicio > now() - interval '1 day' and not (id = any (v_vistos)) loop
    perform public.iot_parada_a_turno(r.id);
  end loop;
  return coalesce(array_length(v_vistos, 1), 0);
end $$;
revoke execute on function public.iot_detectar_paradas(uuid, timestamptz) from public, anon, authenticated;

-- 4. El jefe de turno pone (o cambia) el motivo -----------------------------------------------------------------------
-- Mientras la parada no está en el turno, el motivo se cambia libremente. Ya en el turno, se cambia como todo registro
-- del turno: se anula allí (con la firma del jefe, si está pedida) y se vuelve a poner el motivo aquí.
create or replace function public.iot_asignar_motivo_parada(p_parada uuid, p_motivo uuid, p_nota text default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  p public.iot_paradas;
  v_motivo text;
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not public.opera_planta() then
    raise exception 'Solo el jefe de turno, producción o el administrador ponen el motivo de una parada.' using errcode = '42501';
  end if;
  select * into p from public.iot_paradas where id = p_parada for update;
  if p.id is null then raise exception 'La parada ya no existe: actualice la pantalla.'; end if;
  if not exists (select 1 from public.motivos_planta where id = p_motivo and tipo = 'parada' and activo) then
    raise exception 'Elija el motivo de la parada.';
  end if;
  if v_nota is not null and length(v_nota) not between 2 and 300 then raise exception 'La nota va de 2 a 300 letras.'; end if;
  if p.fin is null and p.inicio > now() - interval '1 minute' then
    raise exception 'Espere a que la parada cumpla 1 minuto para ponerle motivo.';
  end if;
  if p.evento_turno_id is not null then
    select m.nombre into v_motivo
      from public.eventos_turno e left join public.motivos_planta m on m.id = e.motivo_id
     where e.id = p.evento_turno_id and e.anulado_en is null;
    if found then
      raise exception 'Esta parada ya está en el turno con el motivo «%». Para cambiarlo, anule ese registro en el turno y vuelva a ponerle motivo aquí.',
        coalesce(v_motivo, 'sin motivo');
    end if;
  end if;

  update public.iot_paradas set motivo_id = p_motivo, nota = v_nota, motivo_por = auth.uid(), motivo_en = now(),
         evento_turno_id = null, evento_propio = false, turno_aviso = null
   where id = p.id;
  perform public.iot_parada_a_turno(p.id);
  select * into p from public.iot_paradas where id = p.id;
  return jsonb_build_object('estado', 'ok', 'en_turno', p.evento_turno_id is not null, 'aviso', p.turno_aviso);
end $$;
revoke execute on function public.iot_asignar_motivo_parada(uuid, uuid, text) from public, anon;
grant execute on function public.iot_asignar_motivo_parada(uuid, uuid, text) to authenticated;

-- 5. Cada lote del ESP32 rehace sus paradas (misma función de E1, con la llamada a iot_detectar_paradas) ---------------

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

-- 6. Paradas de los últimos 7 días (lo que guardan las muestras crudas) ------------------------------------------------
do $bf$
declare
  d record;
begin
  for d in select id from public.iot_devices loop
    perform public.iot_detectar_paradas(d.id, now() - interval '7 days');
  end loop;
end
$bf$;
