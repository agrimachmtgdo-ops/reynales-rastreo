-- INDREY IoT · auditoría del 21-dic-2026 (aprobada por Ronald: «Pantalla y base»).
--  1. Una parada que estaba abierta cuando el jefe cerró el turno se cierra con su fin medido en vez de borrarse.
--  2. Lecturas del analizador CHINT con menos de 300 V entre fases (medidor sin conectar o sin tensión: llegaron 0 A,
--     ~2 V, FP 1 y 0 kWh del 20-dic 16:15 al 21-dic 06:34, hora de La Paz) quedan sin valor y marcadas en quality; los
--     valores leídos se guardan en quality.medidor_original para poder revertir. Se rehace el resumen por minuto.
-- Reversión: supabase/revertir/20280424000100_iot_paradas_abiertas_medidor.sql

-- 2. Marca de lecturas sin tensión (interna: la llama esta migración; se puede volver a usar si se repite).
create or replace function public.iot_marcar_lecturas_sin_tension()
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  r record;
  n integer := 0;
  k integer;
begin
  for r in select equipo_id, min(captured_at) as desde, max(captured_at) as hasta
             from public.iot_telemetry_raw
            where motor_voltage_v is not null and motor_voltage_v < 300
            group by equipo_id
  loop
    update public.iot_telemetry_raw
       set quality = coalesce(quality, '{}'::jsonb) || jsonb_build_object(
             'medidor', 'sin_tension',
             'medidor_original', jsonb_build_object('motor_current_a', motor_current_a, 'motor_voltage_v', motor_voltage_v,
               'motor_power_kw', motor_power_kw, 'motor_pf', motor_pf, 'motor_energy_kwh', motor_energy_kwh)),
           motor_current_a = null, motor_voltage_v = null, motor_power_kw = null, motor_pf = null, motor_energy_kwh = null
     where equipo_id = r.equipo_id and motor_voltage_v is not null and motor_voltage_v < 300;
    get diagnostics k = row_count;
    n := n + k;
    perform public.iot_resumir_minutos_equipo(r.equipo_id, r.desde, r.hasta);
  end loop;
  return n;
end $$;
revoke execute on function public.iot_marcar_lecturas_sin_tension() from public, anon, authenticated;

-- 1. Paradas (igual que 20280411000100, con la parada abierta del turno cerrado).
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
    -- Auditoría 21-dic: salvo la que quedó abierta (sin fin) al cerrar el turno: se cierra con su fin medido en vez de
    -- borrarse (antes la borraba el DELETE de abajo y el jefe veía «El ESP32 no la marcó»). Su inicio no cambia.
    if public.iot_parada_congelada(v_linea, r.fin) then
      v_id := null;
      update public.iot_paradas set fin = r.fin, con_falla = con_falla or r.falla
       where id = (select id from public.iot_paradas
                    where device_id = p_device and fin is null and not (id = any (v_vistos)) and inicio < r.fin
                    order by inicio limit 1)
      returning id into v_id;
      if v_id is not null then v_vistos := v_vistos || v_id; end if;
      continue;
    end if;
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

select public.iot_marcar_lecturas_sin_tension();
