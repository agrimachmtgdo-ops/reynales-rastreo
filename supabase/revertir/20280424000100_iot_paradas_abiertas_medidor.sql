-- Reversión de 20280424000100_iot_paradas_abiertas_medidor: vuelven las lecturas originales del analizador (desde
-- quality.medidor_original), se rehace el resumen por minuto y iot_detectar_paradas queda como en 20280411000100.
do $$
declare r record;
begin
  for r in select equipo_id, min(captured_at) as desde, max(captured_at) as hasta
             from public.iot_telemetry_raw where quality ? 'medidor_original' group by equipo_id
  loop
    update public.iot_telemetry_raw
       set motor_current_a = (quality -> 'medidor_original' ->> 'motor_current_a')::numeric,
           motor_voltage_v = (quality -> 'medidor_original' ->> 'motor_voltage_v')::numeric,
           motor_power_kw = (quality -> 'medidor_original' ->> 'motor_power_kw')::numeric,
           motor_pf = (quality -> 'medidor_original' ->> 'motor_pf')::numeric,
           motor_energy_kwh = (quality -> 'medidor_original' ->> 'motor_energy_kwh')::numeric,
           quality = quality - 'medidor' - 'medidor_original'
     where equipo_id = r.equipo_id and quality ? 'medidor_original';
    perform public.iot_resumir_minutos_equipo(r.equipo_id, r.desde, r.hasta);
  end loop;
end $$;
drop function if exists public.iot_marcar_lecturas_sin_tension();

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
