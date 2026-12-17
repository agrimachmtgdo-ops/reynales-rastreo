-- INDREY IoT · las paradas del ESP32 solo se comparan con las del turno (Ronald, 16-dic-2026: «LAS PARADAS LO REGISTRO
-- EL JEFE DE TURNO DESDE EL MODULO TURNO AQUI SOLO SE VISUALIZA EL TIEMPO REAL DE LA PARADA SEGUN EL ARDUINO, EL TIEMPO DE
-- PARADA REPORTADO POR EL JEFE DE TURNO Y SE CALCULA LA VARIACION»; plan aprobado: «Aprobado»).
-- El jefe de turno anota las paradas solo en el módulo Turno. Aquí:
--  1. iot_detectar_paradas deja de pasar paradas al turno: solo arma las paradas que marca el ESP32 (1 minuto o más).
--  2. Se quitan iot_asignar_motivo_parada, iot_parada_a_turno e iot_turno_de_parada.
--  3. Se quitan de iot_paradas las columnas del motivo y del paso al turno (en producción estaban vacías el 16-dic-2026:
--     ninguna parada tenía motivo ni había pasado al turno).
-- La comparación con lo que anotó el jefe (por línea y cruce de horas) se arma en la pantalla, leyendo iot_paradas y las
-- paradas de eventos_turno; la base no cambia nada del turno. Solo lectura del motor.
-- Reversión: supabase/revertir/20280321000100_iot_paradas_solo_lectura.sql

-- 1. Detectar paradas sin pasarlas al turno ---------------------------------------------------------------------------
-- Rehace las paradas desde p_desde (y desde el inicio de una parada abierta o que lo cubre), partiendo de la última
-- muestra en marcha anterior. Parada = muestras seguidas que no son RUNNING (STOPPED, FAULT o UNKNOWN); termina en la
-- primera muestra RUNNING. Se guardan las que duran 1 minuto o más y las que siguen abiertas; las que ya no aparecen
-- (por ejemplo, un lote atrasado las dejó en menos de 1 minuto) se borran.
create or replace function public.iot_detectar_paradas(p_device uuid, p_desde timestamptz)
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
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
    -- La misma parada, aunque un lote atrasado le cambie el inicio: la que se cruza.
    update public.iot_paradas set inicio = r.inicio, fin = r.fin, con_falla = r.falla
     where id = (select id from public.iot_paradas
                  where device_id = p_device and not (id = any (v_vistos))
                    and inicio < coalesce(r.fin, 'infinity') and coalesce(fin, 'infinity') > r.inicio
                  order by inicio limit 1)
    returning id into v_id;
    if v_id is null then
      insert into public.iot_paradas (device_id, equipo_id, inicio, fin, con_falla)
      values (p_device, v_equipo, r.inicio, r.fin, r.falla)
      on conflict (device_id, inicio) do update set fin = excluded.fin, con_falla = excluded.con_falla
      returning id into v_id;
    end if;
    v_vistos := v_vistos || v_id;
  end loop;

  delete from public.iot_paradas where device_id = p_device and inicio >= v_desde and not (id = any (v_vistos));
  return coalesce(array_length(v_vistos, 1), 0);
end $$;
revoke execute on function public.iot_detectar_paradas(uuid, timestamptz) from public, anon, authenticated;

-- 2. Funciones del motivo y del paso al turno -------------------------------------------------------------------------
drop function if exists public.iot_asignar_motivo_parada(uuid, uuid, text);
drop function if exists public.iot_parada_a_turno(uuid);
drop function if exists public.iot_turno_de_parada(uuid, timestamptz);

-- 3. Columnas del motivo y del paso al turno ---------------------------------------------------------------------------
alter table public.iot_paradas
  drop constraint if exists iot_paradas_motivo,
  drop column if exists motivo_id,
  drop column if exists nota,
  drop column if exists motivo_por,
  drop column if exists motivo_en,
  drop column if exists turno_id,
  drop column if exists evento_turno_id,
  drop column if exists evento_propio,
  drop column if exists turno_aviso;
comment on table public.iot_paradas is
  'INDREY IoT: paradas que marca el ESP32 (1 min o más). Solo lectura: el Centro de control las compara con las paradas que anota el jefe en el módulo Turno.';
