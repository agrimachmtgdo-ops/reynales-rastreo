-- Reversión de 20280321000100_iot_paradas_solo_lectura: vuelve a poner en iot_paradas las columnas del motivo y del paso
-- al turno (vacías), las funciones iot_turno_de_parada, iot_parada_a_turno e iot_asignar_motivo_parada, e
-- iot_detectar_paradas como estaba (copia de 20280317000100 con search_path public, pg_temp de 20280318000100).
alter table public.iot_paradas
  add column if not exists motivo_id       uuid references public.motivos_planta (id) on delete restrict,
  add column if not exists nota            text check (nota is null or length(btrim(nota)) between 2 and 300),
  add column if not exists motivo_por      uuid references public.usuarios (id) on delete set null,
  add column if not exists motivo_en       timestamptz,
  add column if not exists turno_id        uuid references public.turnos_planta (id) on delete set null,
  add column if not exists evento_turno_id uuid references public.eventos_turno (id) on delete set null,
  add column if not exists evento_propio   boolean not null default false,
  add column if not exists turno_aviso     text;
alter table public.iot_paradas drop constraint if exists iot_paradas_motivo;
alter table public.iot_paradas add constraint iot_paradas_motivo check ((motivo_id is null) = (motivo_en is null));
comment on table public.iot_paradas is
  'INDREY IoT: paradas que marca el ESP32 (1 min o más). El jefe de turno pone el motivo y la parada pasa al turno.';
comment on column public.iot_paradas.evento_propio is 'true: el evento del turno lo creó esta parada; false: se enlazó con una parada anotada a mano.';
comment on column public.iot_paradas.turno_aviso is 'Por qué la parada no pasó al turno (vacío si pasó o si aún no tiene motivo).';

-- 2. Pasar una parada al turno ---------------------------------------------------------------------------------------
-- Turno de la línea del equipo que cubre la hora de inicio: desde la apertura (o la hora de inicio del turno, lo que
-- sea antes) hasta el cierre (o, si sigue abierto, ahora o la hora de fin del turno, lo que sea después).
create or replace function public.iot_turno_de_parada(p_equipo uuid, p_inicio timestamptz)
returns uuid language sql stable security definer
set search_path = public, pg_temp as $$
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
set search_path = public, pg_temp as $$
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
set search_path = public, pg_temp as $$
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

