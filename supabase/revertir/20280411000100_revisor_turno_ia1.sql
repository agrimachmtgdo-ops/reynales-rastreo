-- Reversión de 20280411000100_revisor_turno_ia1: vuelve controles_cierre_turno (J3) y turnos_alarmas_fuentes (J2c) a sus
-- definiciones anteriores y quita el revisor del cierre de turno (tabla, funciones, disparador, tarea, alarma e interruptor).
-- Se pierden los motivos y las notas guardadas por el revisor.

create or replace function public.controles_cierre_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz; v_fin timestamptz; v_hasta timestamptz;
  v_tramos jsonb; v_items jsonb := '[]'::jsonb;
  v_con_equipos boolean; v_personas int; v_hh numeric;
  v_sin_motivo jsonb;
  v_min_parada int := public.config_entero('parada_sensor_min', 10);
  v_tardio_min int := public.config_entero('cierre_tardio_min', 30);
begin
  if not public.lee_planta() then
    raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  select w.inicio, w.fin into v_ini, v_fin from public.ventana_turno(t.id) w;
  v_hasta := least(coalesce(t.cerrado_en, now()), v_fin);

  -- Tramos de 2 h desde la hora de inicio (el último puede ser más corto).
  select coalesce(jsonb_agg(jsonb_build_object(
           'desde', to_char(g at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', to_char(least(g + interval '2 hours', v_fin) at time zone 'America/La_Paz', 'HH24:MI'),
           'pasado', g + interval '2 hours' <= now() or g + interval '2 hours' >= v_fin and v_fin <= now(),
           'en_curso', g <= now() and now() < least(g + interval '2 hours', v_fin),
           'bolsas', coalesce((select sum(e.unidades) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
                                  and coalesce(e.ocurrido_en, e.registrado_en) >= g
                                  and coalesce(e.ocurrido_en, e.registrado_en) < g + interval '2 hours'), 0),
           'kg', coalesce((select sum(e.kg) from public.eventos_turno e
                            where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null
                              and coalesce(e.ocurrido_en, e.registrado_en) >= g
                              and coalesce(e.ocurrido_en, e.registrado_en) < g + interval '2 hours'), 0),
           'parada_min', coalesce((select sum(extract(epoch from least(coalesce(e.parada_fin, now()), g + interval '2 hours')
                                                         - greatest(e.parada_inicio, g)) / 60)::int
                                     from public.eventos_turno e
                                    where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                                      and e.parada_inicio < g + interval '2 hours' and coalesce(e.parada_fin, now()) > g), 0)
         ) order by g), '[]'::jsonb)
    into v_tramos
    from generate_series(v_ini, v_fin - interval '1 minute', interval '2 hours') g;

  -- 1. Equipo y horas (solo si la línea tiene equipos de turno).
  v_con_equipos := exists (select 1 from public.equipos_turno where linea_id = t.linea_id and activo);
  select count(*) filter (where horas > 0), coalesce(sum(horas), 0) into v_personas, v_hh
    from public.turno_personal where turno_id = t.id;
  v_items := v_items || jsonb_build_object(
    'clave', 'equipo', 'ok', v_personas > 0 or not v_con_equipos, 'bloquea', v_con_equipos,
    'texto', case when v_personas > 0 then 'Equipo y horas anotados' else 'Falta anotar el equipo y las horas' end,
    'detalle', case when v_personas > 0 then v_personas || case when v_personas = 1 then ' persona · ' else ' personas · ' end
                                         || replace(trim(to_char(v_hh, 'FM990D0')), '.', ',') || ' HH'
                    when v_con_equipos then 'Anótelo en «Equipo y horas» para poder cerrar'
                    else 'La línea no tiene equipos de turno' end);

  -- 2. Paradas del sensor (ESP32) sin una parada registrada que las cubra.
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo', q.nombre,
           'desde', to_char(greatest(p.inicio, v_ini) at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', case when p.fin is null then 'ahora' else to_char(least(p.fin, v_hasta) at time zone 'America/La_Paz', 'HH24:MI') end)
           order by p.inicio), '[]'::jsonb)
    into v_sin_motivo
    from public.iot_paradas p
    join public.equipos_planta q on q.id = p.equipo_id and q.linea_id = t.linea_id
   where p.inicio < v_hasta and coalesce(p.fin, now()) > v_ini
     and coalesce(p.fin, now()) - greatest(p.inicio, v_ini) >= make_interval(mins => v_min_parada)
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                        and e.parada_inicio < coalesce(p.fin, now()) and coalesce(e.parada_fin, now()) > p.inicio);
  v_items := v_items || jsonb_build_object(
    'clave', 'paradas_sensor', 'ok', jsonb_array_length(v_sin_motivo) = 0, 'bloquea', true,
    'texto', case when jsonb_array_length(v_sin_motivo) = 0 then 'Paradas con motivo'
                  when jsonb_array_length(v_sin_motivo) = 1 then '1 parada del sensor sin motivo'
                  else jsonb_array_length(v_sin_motivo) || ' paradas del sensor sin motivo' end,
    'detalle', case when jsonb_array_length(v_sin_motivo) = 0 then 'Sin paradas del sensor pendientes'
                    else (select string_agg(x ->> 'equipo' || ' ' || (x ->> 'desde') || ' a ' || (x ->> 'hasta'), ' · ')
                            from jsonb_array_elements(v_sin_motivo) x) || ' · registre la parada con su motivo para poder cerrar' end,
    'paradas', v_sin_motivo);

  -- 3. J3: borrador de mermas (líneas con cierre del día, desde la fecha de J3).
  if public.linea_cierre_dia(t.linea_id, t.fecha)
     and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01') then
    v_items := v_items || jsonb_build_object(
      'clave', 'borrador_mermas', 'ok', t.borrador_mermas_en is not null, 'bloquea', true,
      'texto', case when t.borrador_mermas_en is not null then 'Borrador de mermas anotado' else 'Falta el borrador de mermas' end,
      'detalle', case when t.borrador_mermas_en is not null then
                   (select count(*) || ' motivos · ' || count(*) filter (where cantidad = 0) || ' en 0'
                      from public.mermas_borrador_turno where turno_id = t.id)
                 else 'Anote cuánto se llenó de cada merma (big bag en cuartos o bolsas) para poder cerrar' end);
  end if;

  return jsonb_build_object(
    'inicio', v_ini, 'fin', v_fin,
    'tope_sin_tardio', v_fin + make_interval(mins => v_tardio_min),
    'tardio', coalesce(t.cerrado_en, now()) > v_fin + make_interval(mins => v_tardio_min),
    'registra_envasado', coalesce(l.registro_produccion, 'pesado') <> 'estimado',
    'tramos', v_tramos,
    'items', v_items,
    'bloqueos', (select coalesce(jsonb_agg(x ->> 'texto'), '[]'::jsonb) from jsonb_array_elements(v_items) x
                  where (x ->> 'bloquea')::boolean and not (x ->> 'ok')::boolean)
  );
end $function$;


create or replace function public.turnos_alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer set search_path = public, pg_temp as $$
  select 'envasado_sin_registro', t.id::text || ':' || floor(extract(epoch from x.ultimo))::bigint::text,
         'Sin registrar envasado · ' || l.nombre,
         coalesce(p.nombre, 'Turno') || ' · último registro ' || to_char(x.ultimo at time zone 'America/La_Paz', 'HH24:MI')
           || coalesce(' · jefe ' || j.nombre, '') || '. ¿La línea está parada? Registre la parada o el envasado.',
         null::text, '/planta/' || t.id, x.ultimo + make_interval(mins => public.config_entero('envasado_sin_registro_min', 150)),
         jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
    left join public.jefes_turno j on j.id = t.jefe_apertura_id
   cross join lateral (
     select greatest(coalesce(t.marcha_desde, t.abierto_en),
                     coalesce((select max(coalesce(e.ocurrido_en, e.registrado_en)) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'envasado' and e.anulado_en is null), t.abierto_en),
                     coalesce((select max(e.parada_fin) from public.eventos_turno e
                                where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null), t.abierto_en)) as ultimo
   ) x
   where t.estado = 'abierto' and coalesce(l.registro_produccion, 'pesado') <> 'estimado'
     and t.abierto_en > now() - interval '24 hours'
     and x.ultimo < now() - make_interval(mins => public.config_entero('envasado_sin_registro_min', 150))
     and not exists (select 1 from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'parada'
                        and e.anulado_en is null and e.parada_fin is null)
     and not exists (select 1 from public.iot_paradas ip join public.equipos_planta q on q.id = ip.equipo_id
                      where q.linea_id = t.linea_id and ip.fin is null)
  union all
  -- J2c: cerrado y sin aprobar 24 h después del cierre (fuera de corrección; las líneas con cierre del día se aprueban ahí).
  select 'turno_sin_aprobar', t.id::text,
         'Turno sin aprobar · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Cerró ' || to_char(t.cerrado_en at time zone 'America/La_Paz', 'DD/MM HH24:MI')
           || case when public.turno_por_supervisor(t.id) then ' · lo registró el supervisor: lo aprueba gerencia' else '' end
           || case when t.cierre_tardio then ' · cierre tardío' else '' end,
         null::text, '/produccion/turnos/' || t.id, t.cerrado_en + interval '24 hours', jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.cerrado_en < now() - interval '24 hours' and t.cerrado_en > now() - interval '15 days'
     and not coalesce(t.correccion_hasta > now(), false)
     and t.fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j2c_desde'), date '2999-01-01')
     and not public.linea_cierre_dia(t.linea_id, t.fecha)
  union all
  -- J2c: devuelto al jefe y venció el plazo sin «Terminar corrección».
  select 'turno_devuelto_vencido', t.id::text || ':' || floor(extract(epoch from t.devuelto_en))::bigint::text,
         'Turno devuelto sin corregir · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         'Devuelto ' || to_char(t.devuelto_en at time zone 'America/La_Paz', 'DD/MM HH24:MI') || ': «' || t.observacion_devolucion || '»',
         null::text, '/produccion/turnos/' || t.id, t.correccion_hasta, jsonb_build_object('linea_id', t.linea_id)
    from public.turnos_planta t
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where t.estado = 'cerrado' and t.devuelto_en is not null and t.correccion_hasta <= now()
     and t.devuelto_en > now() - interval '15 days'
     and not exists (select 1 from public.turnos_historial h where h.turno_id = t.id and h.accion = 'terminar_correccion'
                       and h.creado_en >= t.devuelto_en)
$$;


revoke all on function public.turnos_alarmas_fuentes(boolean) from public, anon, authenticated;
revoke execute on function public.controles_cierre_turno(uuid) from public, anon;
grant execute on function public.controles_cierre_turno(uuid) to authenticated;

drop trigger if exists revision_turno_al_cerrar on public.turnos_planta;
drop function if exists public.revision_turno_al_cerrar();
drop function if exists public.revision_turno_error(uuid, text);
drop function if exists public.revision_turno_guardar(uuid, text, text, integer, integer, numeric);
drop function if exists public.revision_turno_tomar(integer);
drop function if exists public.revision_turno_hay_pendientes();
drop function if exists public.guardar_motivo_revisor(uuid, text, text);
drop function if exists public.revisor_items_turno(uuid);
drop table if exists public.revision_turno;
delete from public.alarmas where tipo = 'turno_con_diferencias';
delete from public.alarma_tipos where tipo = 'turno_con_diferencias';
update public.tareas_programadas set encendida = false where nombre = 'revisor-turno-5-min';
do $$ begin perform public.programar_tareas(); end $$;
delete from public.tareas_programadas where nombre = 'revisor-turno-5-min';
delete from public.controles_produccion where clave = 'revisor_turno';
