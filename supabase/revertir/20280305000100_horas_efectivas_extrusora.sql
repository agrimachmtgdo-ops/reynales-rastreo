-- Reversión de 20280305000100_horas_efectivas_extrusora: vuelve horas_equipos_turno a contar horómetro u horario,
-- quita fijar_horas_efectivas_turno y la tabla de horas efectivas (lo anotado se pierde; respáldelo antes).
drop function if exists public.fijar_horas_efectivas_turno(uuid, jsonb);
CREATE OR REPLACE FUNCTION public.horas_equipos_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  d jsonb;
  v_ini timestamptz;
  v_ini_horario timestamptz;
  v_fin timestamptz;
  v_turno_h numeric;
  v_eq jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- Una sola duración (obs. 19, 31, 40): desde la apertura (o la marcha anotada) hasta el cierre.
  d := public.duracion_turno_interna(t.id);
  v_ini := (d ->> 'desde')::timestamptz;
  v_fin := (d ->> 'hasta')::timestamptz;
  v_ini_horario := (d ->> 'inicio_horario')::timestamptz;
  v_turno_h := (d ->> 'horas')::numeric;

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), eq as (
    select q.id, q.nombre, q.capacidad_kg_h as cap, q.potencia_kw, q.horometro, h.apertura, h.cierre,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
      left join public.lecturas_horometro_turno h on h.turno_id = t.id and h.equipo_id = q.id
     where q.linea_id = t.linea_id and q.activo
  ), calc as (
    select eq.*, round(greatest(0, v_turno_h - eq.paradas_min / 60.0), 2) as horario_h,
           case when eq.cierre is not null then round(eq.cierre - eq.apertura, 2) end as horometro_h
      from eq
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'nombre', c.nombre, 'capacidad_kg_h', c.cap, 'potencia_kw', c.potencia_kw, 'horometro', c.horometro,
           'turno_h', v_turno_h, 'paradas_min', c.paradas_min, 'horario_h', c.horario_h,
           'horometro_apertura', c.apertura, 'horometro_cierre', c.cierre, 'horometro_h', c.horometro_h,
           'fuente', case when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;

revoke execute on function public.horas_equipos_turno(uuid) from public, anon, authenticated;
drop table if exists public.horas_efectivas_turno;
