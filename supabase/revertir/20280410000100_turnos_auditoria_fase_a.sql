-- Reversión de 20280410000100_turnos_auditoria_fase_a.sql: el asiento vuelve a suponer el horario cuando faltan horas,
-- las horas y la marcha de un turno cerrado se cambian sin corrección, y se quitan el cierre con horas y las horas del
-- sensor. Las filas «horas» y «marcha» del historial se borran (la regla de la tabla no las admite sin esta migración).
drop function if exists public.cerrar_turno_con_horas(uuid, uuid, text, text, jsonb, uuid, jsonb, boolean, time, jsonb);
drop function if exists public.marcha_sensor_turno(uuid);
do $$
begin
  if to_regprocedure('public.asentar_estimado_turno_base(uuid, boolean)') is not null then
    drop function public.asentar_estimado_turno(uuid, boolean);
    alter function public.asentar_estimado_turno_base(uuid, boolean) rename to asentar_estimado_turno;
  end if;
end $$;
revoke all on function public.asentar_estimado_turno(uuid, boolean) from public, anon, authenticated;
drop function if exists public.faltan_horas_turno(uuid);

create or replace function public.asentar_estimado(p_turno uuid)
returns jsonb language plpgsql security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador asientan el estimado.' using errcode = '42501';
  end if;
  return public.asentar_estimado_turno(p_turno);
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
  v_dur numeric;
  v_n integer := 0;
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
  v_dur := (public.duracion_turno_interna(t.id) ->> 'horas')::numeric;
  for e in select id, nombre from public.equipos_planta
            where linea_id = t.linea_id and activo and coalesce(capacidad_kg_h, 0) > 0 order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_horas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    if x is null then continue; end if;
    v_txt := nullif(btrim(replace(coalesce(x ->> 'horas', ''), ',', '.')), '');
    if v_txt is null then
      delete from public.horas_efectivas_turno where turno_id = t.id and equipo_id = e.id;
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
  end loop;
  -- Turno ya cerrado: el estimado del silo y la materia prima se vuelven a asentar con las horas nuevas.
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'anotadas', v_n);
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
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'marcha_desde', v_desde);
end $function$;
revoke execute on function public.fijar_marcha_turno(uuid, time) from public, anon;
grant execute on function public.fijar_marcha_turno(uuid, time) to authenticated;

drop function if exists public.turno_editable_datos(public.turnos_planta);
delete from public.turnos_historial where accion in ('horas', 'marcha');
alter table public.turnos_historial drop constraint turnos_historial_accion_check;
alter table public.turnos_historial add constraint turnos_historial_accion_check
  check (accion in ('aprobado', 'aprobado_con_motivo', 'corregir', 'terminar_correccion', 'devuelto'));
