-- Auditoría del módulo de turnos (19-dic-2026) · Fase A, aprobada por Ronald (20-dic): datos reales.
--   1. Sin horas anotadas no entra producción al stock: con el interruptor «Cierre con horas y aditivos anotados»,
--      un turno de harina al que le faltan las horas de alguna extrusora no se asienta (ni al cerrar, ni al cargarse
--      tarde, ni al envasar con el turno abierto, ni con «Asentar»). Lo ya asentado no se toca: los turnos que Ronald
--      decidió dejar a 1.700 kg/h siguen como están.
--   2. Horas vacías ya no vuelven al horario: con el mismo interruptor, cada extrusora necesita sus horas.
--   3. Horas y hora de marcha de un turno cerrado se cambian solo en corrección (turno cargado tarde, devuelto al jefe
--      o corregido por el administrador), y cada cambio queda en el historial del turno con el valor anterior.
--   4. Cerrar con horas: cerrar_turno_con_horas verifica el PIN y que el turno siga abierto ANTES de guardar las horas y la
--      marcha, y todo va en una sola operación: si el cierre falla, no queda nada guardado.
--   5. Horas del sensor (ESP32) por turno, para compararlas con las anotadas en la ficha.
-- Reversión: supabase/revertir/20280410000100_turnos_auditoria_fase_a.sql

-- 1. Asiento solo con horas ------------------------------------------------------------------------------------------
-- Extrusoras de la línea sin horas anotadas en el turno (null = no falta ninguna o el interruptor está apagado).
create or replace function public.faltan_horas_turno(p_turno uuid)
returns text language sql stable security definer set search_path = public as $$
  select string_agg(q.nombre, ', ' order by q.nombre)
    from public.turnos_planta t
    join public.equipos_planta q on q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
   where t.id = p_turno
     and public.cierre_con_datos_reales(t.linea_id)
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id)
$$;
revoke all on function public.faltan_horas_turno(uuid) from public, anon, authenticated;

-- El asiento completo queda como asentar_estimado_turno_base; el nombre de siempre pasa a ser la puerta con el control.
do $$
begin
  if to_regprocedure('public.asentar_estimado_turno_base(uuid, boolean)') is null then
    alter function public.asentar_estimado_turno(uuid, boolean) rename to asentar_estimado_turno_base;
  end if;
end $$;
revoke all on function public.asentar_estimado_turno_base(uuid, boolean) from public, anon, authenticated;

create or replace function public.asentar_estimado_turno(p_turno uuid, p_parcial boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_falta text := public.faltan_horas_turno(p_turno);
begin
  -- Auditoría de turnos · Fase A: sin las horas de cada extrusora no se supone producción. Lo ya asentado queda igual.
  if v_falta is not null then
    return jsonb_build_object('aplica', false, 'faltan_horas', true, 'equipos', v_falta);
  end if;
  return public.asentar_estimado_turno_base(p_turno, p_parcial);
end $$;
revoke all on function public.asentar_estimado_turno(uuid, boolean) from public, anon, authenticated;

-- «Asentar» a pedido: tampoco sobre un turno aprobado.
create or replace function public.asentar_estimado(p_turno uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador asientan el estimado.' using errcode = '42501';
  end if;
  if exists (select 1 from public.turnos_planta where id = p_turno and estado = 'aprobado') then
    raise exception 'El turno ya está aprobado: su producción no se vuelve a asentar.';
  end if;
  return public.asentar_estimado_turno(p_turno);
end $$;

-- 2 y 3. Horas efectivas y hora de marcha ------------------------------------------------------------------------------
alter table public.turnos_historial drop constraint turnos_historial_accion_check;
alter table public.turnos_historial add constraint turnos_historial_accion_check
  check (accion in ('aprobado', 'aprobado_con_motivo', 'corregir', 'terminar_correccion', 'devuelto', 'horas', 'marcha'));

-- ¿Se pueden cambiar los datos del turno? Abierto, o cerrado y en corrección (cargado tarde, devuelto o corregido).
create or replace function public.turno_editable_datos(t public.turnos_planta)
returns boolean language sql stable set search_path = public as $$
  select t.estado = 'abierto' or (t.estado = 'cerrado' and coalesce(t.correccion_hasta > now(), false))
$$;
revoke all on function public.turno_editable_datos(public.turnos_planta) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fijar_horas_efectivas_turno(p_turno uuid, p_horas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  e record;
  x jsonb;
  v_txt text;
  v_h numeric;
  v_antes numeric;
  v_dur numeric;
  v_n integer := 0;
  v_cambios integer := 0;
  v_exige boolean;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan las horas del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    raise exception 'Las horas efectivas son solo para líneas con producción estimada.';
  end if;
  -- Fase A: un turno cerrado solo cambia horas en corrección (cargado tarde, devuelto al jefe o corregido).
  if not public.turno_editable_datos(t) then
    raise exception 'El turno ya está cerrado: las horas se cambian solo en corrección. Producción o gerencia lo devuelve al jefe con una observación (Devolver).';
  end if;
  v_exige := public.cierre_con_datos_reales(t.linea_id);
  v_dur := (public.duracion_turno_interna(t.id) ->> 'horas')::numeric;
  for e in select id, nombre from public.equipos_planta
            where linea_id = t.linea_id and activo and coalesce(capacidad_kg_h, 0) > 0 order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_horas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    if x is null then continue; end if;
    select horas into v_antes from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
    v_txt := nullif(btrim(replace(coalesce(x ->> 'horas', ''), ',', '.')), '');
    if v_txt is null then
      -- Fase A: con el plan de datos reales, el sistema no supone horas.
      if v_exige then
        raise exception 'Escriba las horas de %: el sistema ya no supone el horario.', e.nombre;
      end if;
      delete from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
      if v_antes is not null and t.estado <> 'abierto' then
        insert into public.turnos_historial (turno_id, accion, motivo)
        values (t.id, 'horas', left(format('%s: %s h → sin anotar', e.nombre, replace(trim_scale(v_antes)::text, '.', ',')), 300));
        v_cambios := v_cambios + 1;
      end if;
      continue;
    end if;
    begin
      v_h := round(v_txt::numeric, 2);
    exception when data_exception then
      raise exception 'Las horas de % están mal escritas (solo números, con coma decimal).', e.nombre;
    end;
    if v_h < 0 then raise exception 'Las horas de % no pueden ser negativas.', e.nombre; end if;
    if v_h > least(24, coalesce(v_dur, 24) + 0.5) then
      raise exception 'Las horas de % (%) pasan la duración del turno (% h).', e.nombre,
        replace(v_h::text, '.', ','), replace(round(coalesce(v_dur, 24), 2)::text, '.', ',');
    end if;
    insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen)
    values (t.id, e.id, v_h, 'manual')
    on conflict (turno_id, equipo_id) do update
      set horas = excluded.horas, origen = 'manual', registrado_en = now(), registrado_por = auth.uid();
    v_n := v_n + 1;
    -- Fase A: en un turno cerrado, cada cambio queda en el historial con el valor anterior.
    if t.estado <> 'abierto' and v_antes is distinct from v_h then
      insert into public.turnos_historial (turno_id, accion, motivo)
      values (t.id, 'horas', left(format('%s: %s → %s h', e.nombre,
        coalesce(replace(trim_scale(v_antes)::text, '.', ',') || ' h', 'sin anotar'), replace(trim_scale(v_h)::text, '.', ',')), 300));
      v_cambios := v_cambios + 1;
    end if;
  end loop;
  -- Turno ya cerrado: el estimado del silo y la materia prima se vuelven a asentar con las horas nuevas.
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'anotadas', v_n, 'cambios', v_cambios);
end $function$;
revoke execute on function public.fijar_horas_efectivas_turno(uuid, jsonb) from public, anon;
grant execute on function public.fijar_horas_efectivas_turno(uuid, jsonb) to authenticated;

CREATE OR REPLACE FUNCTION public.fijar_marcha_turno(p_turno uuid, p_hora time)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_ini timestamptz;
  v_tope timestamptz;
  v_desde timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan la marcha del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    raise exception 'La hora de marcha es solo para líneas con producción estimada.';
  end if;
  -- Fase A: un turno cerrado solo cambia la marcha en corrección.
  if not public.turno_editable_datos(t) then
    raise exception 'El turno ya está cerrado: la hora de marcha se cambia solo en corrección. Producción o gerencia lo devuelve al jefe con una observación (Devolver).';
  end if;
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id))) at time zone 'America/La_Paz';
  v_tope := case when t.estado = 'abierto' or t.cerrado_en is null then now() else t.cerrado_en end;
  if p_hora is null then
    v_desde := null;
  else
    v_desde := (t.fecha + p_hora) at time zone 'America/La_Paz';
    if v_desde < v_ini - interval '1 hour' then v_desde := v_desde + interval '1 day'; end if;
    if v_desde > v_tope + interval '1 minute' then
      raise exception 'La hora de marcha (%) es después de %.', to_char(p_hora, 'HH24:MI'),
        case when t.estado = 'abierto' then 'ahora' else 'el cierre del turno' end;
    end if;
    -- La misma hora que la apertura: no hace falta anotarla.
    if date_trunc('minute', v_desde) = date_trunc('minute', t.abierto_en) then v_desde := null; end if;
  end if;
  update public.turnos_planta set marcha_desde = v_desde where id = t.id;
  if t.estado <> 'abierto' then
    if t.marcha_desde is distinct from v_desde then
      insert into public.turnos_historial (turno_id, accion, motivo)
      values (t.id, 'marcha', format('Marcha desde %s → %s',
        coalesce(to_char(t.marcha_desde at time zone 'America/La_Paz', 'DD/MM HH24:MI'), 'la apertura'),
        coalesce(to_char(v_desde at time zone 'America/La_Paz', 'DD/MM HH24:MI'), 'la apertura')));
    end if;
    perform public.asentar_estimado_turno(t.id);
  end if;
  return jsonb_build_object('estado', 'ok', 'marcha_desde', v_desde);
end $function$;
revoke execute on function public.fijar_marcha_turno(uuid, time) from public, anon;
grant execute on function public.fijar_marcha_turno(uuid, time) to authenticated;

-- 4. Cerrar con horas: PIN y turno abierto primero, y todo en una sola operación -----------------------------------------
create or replace function public.cerrar_turno_con_horas(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                                         p_uid uuid default null, p_en_proceso jsonb default null,
                                                         p_fijar_marcha boolean default false, p_marcha time default null,
                                                         p_horas jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_pin jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- El mismo envío llegó dos veces: lo contesta cerrar_turno sin guardar nada.
  if p_uid is not null and t.cierre_uid = p_uid then
    return public.cerrar_turno(p_turno, p_jefe, p_pin, p_novedades, p_lecturas, p_uid, p_en_proceso);
  end if;
  -- Un cierre que llega tarde (cola de otro equipo) no reescribe las horas de un turno ya cerrado.
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if p_jefe is null then raise exception 'Elija el jefe de turno que cierra.'; end if;
  -- Con un PIN incorrecto no se guarda nada.
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;
  if coalesce(p_fijar_marcha, false) then
    perform public.fijar_marcha_turno(p_turno, p_marcha);
  end if;
  if p_horas is not null and jsonb_array_length(p_horas) > 0 then
    perform public.fijar_horas_efectivas_turno(p_turno, p_horas);
  end if;
  -- Si cerrar_turno no cierra (faltan datos, controles), la excepción deshace también las horas y la marcha.
  return public.cerrar_turno(p_turno, p_jefe, p_pin, p_novedades, p_lecturas, p_uid, p_en_proceso);
end $$;
revoke execute on function public.cerrar_turno_con_horas(uuid, uuid, text, text, jsonb, uuid, jsonb, boolean, time, jsonb) from public, anon;
grant execute on function public.cerrar_turno_con_horas(uuid, uuid, text, text, jsonb, uuid, jsonb, boolean, time, jsonb) to authenticated;

-- 5. Horas del sensor (ESP32) en el horario del turno --------------------------------------------------------------------
-- [{equipo_id, marcha_h, con_senal_h, turno_h}] por cada equipo de la línea que tiene dispositivo.
create or replace function public.marcha_sensor_turno(p_turno uuid)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', d.equipo_id,
           'marcha_h', round(coalesce(m.marcha_s, 0) / 3600.0, 2),
           'con_senal_h', round(coalesce(m.cobertura, 0) / 60.0, 2),
           'turno_h', round(extract(epoch from (v.fin - v.inicio)) / 3600.0, 2)) order by d.codigo), '[]'::jsonb)
    from public.turnos_planta t
    cross join lateral public.ventana_turno(t.id) v
    join public.equipos_planta q on q.linea_id = t.linea_id
    join public.iot_devices d on d.equipo_id = q.id and d.activo
    left join lateral (select sum(x.marcha_s) as marcha_s, sum(x.cobertura) as cobertura
                         from public.iot_telemetry_minute x
                        where x.equipo_id = d.equipo_id and x.minuto >= v.inicio and x.minuto < v.fin) m on true
   where t.id = p_turno and public.lee_planta()
$$;
revoke execute on function public.marcha_sensor_turno(uuid) from public, anon;
grant execute on function public.marcha_sensor_turno(uuid) to authenticated;
