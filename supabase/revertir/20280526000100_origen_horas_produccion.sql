-- Vuelve atrás la migración 20280526000100. No borra información: con motivos o rechazos ya registrados se detiene.
do $$ begin
  if exists (select 1 from public.cierres_rechazados_turno) or exists (select 1 from public.horas_efectivas_turno where motivo_sin_reloj is not null) then
    raise exception 'Hay motivos o cierres rechazados registrados: guarde una copia antes de revertir.';
  end if;
end $$;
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
  d jsonb;
  v_arr timestamptz;
  v_par timestamptz;
  v_det numeric;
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
  d := public.duracion_turno_interna(t.id);
  v_dur := (d ->> 'horas')::numeric;
  for e in select id, nombre from public.equipos_planta
            where linea_id = t.linea_id and activo and coalesce(capacidad_kg_h, 0) > 0 order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_horas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    if x is null then continue; end if;
    select horas into v_antes from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
    v_arr := public.hora_en_turno(d, x ->> 'arranque', 'arranque de ' || e.nombre);
    v_par := public.hora_en_turno(d, x ->> 'parada', 'parada de ' || e.nombre);
    if (v_arr is null) <> (v_par is null) then
      raise exception 'Escriba la hora de arranque y la de parada de %.', e.nombre;
    end if;
    if v_par <= v_arr then
      raise exception 'La hora de parada de % debe ser posterior a la de arranque.', e.nombre;
    end if;
    v_det := null;
    if v_arr is not null then
      select coalesce(sum(case when ev.parada_inicio is null then coalesce(ev.minutos, 0)
                               else greatest(0, extract(epoch from least(coalesce(ev.parada_fin, v_par), v_par) - greatest(ev.parada_inicio, v_arr)) / 60) end), 0)
        into v_det from public.eventos_turno ev
       where ev.turno_id = t.id and ev.tipo = 'parada' and ev.anulado_en is null and (ev.equipo_id = e.id or ev.equipo_id is null);
    end if;
    v_txt := nullif(btrim(replace(coalesce(x ->> 'horas', ''), ',', '.')), '');
    if v_txt is null and v_arr is not null then
      v_txt := round(greatest(0, extract(epoch from v_par - v_arr) / 3600 - v_det / 60)::numeric, 2)::text;
    end if;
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
    if v_arr is not null and v_h > round((extract(epoch from v_par - v_arr) / 3600)::numeric, 2) then
      raise exception 'Las horas de % (%) pasan el tiempo entre su arranque y su parada.', e.nombre, replace(v_h::text, '.', ',');
    end if;
    insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen, arranque, parada)
    values (t.id, e.id, v_h, 'manual', v_arr, v_par)
    on conflict (turno_id, equipo_id) do update
      set horas = excluded.horas, origen = 'manual',
          -- Si solo se corrigen las horas, el arranque y la parada anotados se conservan mientras sean compatibles.
          arranque = case when excluded.arranque is not null then excluded.arranque
                          when excluded.horas <= extract(epoch from horas_efectivas_turno.parada - horas_efectivas_turno.arranque) / 3600 then horas_efectivas_turno.arranque end,
          parada = case when excluded.arranque is not null then excluded.parada
                        when excluded.horas <= extract(epoch from horas_efectivas_turno.parada - horas_efectivas_turno.arranque) / 3600 then horas_efectivas_turno.parada end, registrado_en = now(), registrado_por = auth.uid();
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
CREATE OR REPLACE FUNCTION public.turnos_planta_aprobar_con_datos()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if new.estado = 'aprobado' and old.estado is distinct from 'aprobado' then
    perform public.exigir_datos_reales_turno(new.id, 'aprobar el turno');
    perform public.exigir_controles_turno(new.id, 'aprobar el turno');
  end if;
  return new;
end $function$;
drop function public.anotar_cierre_rechazado(uuid, uuid, text, text, jsonb), public.turno_origen_produccion(uuid), public.produccion_calculada_comprobada(),
  public.controles_fisicos_silo(uuid), public.horas_estimadas_turno(uuid), public.categoria_horas(text, timestamptz, boolean);
drop table public.cierres_rechazados_turno;
alter table public.horas_efectivas_turno drop column motivo_sin_reloj;
delete from public.controles_produccion_historial where clave = 'exigir_arranque_parada';
delete from public.controles_produccion where clave = 'exigir_arranque_parada';
