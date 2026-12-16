-- Reversión de 20280305000100_horas_efectivas_extrusora: vuelve horas_equipos_turno a contar horómetro u horario,
-- quita fijar_horas_efectivas_turno y la tabla de horas efectivas (lo anotado se pierde; respáldelo antes).
-- También quita el cierre con horas y aditivos anotados (el horómetro vuelve a ser obligatorio) y el historial de
-- factores (los factores ya aplicados quedan en la línea y el producto).
drop trigger if exists factor_al_cierre_lote on public.cierres_lote_silo;
drop trigger if exists factor_cierre_anulado on public.cierres_lote_silo;
drop function if exists public.aplicar_factor(uuid, boolean, text);
drop function if exists public.factor_al_cierre_lote();
drop function if exists public.factor_cierre_anulado();
drop table if exists public.historial_factores;

CREATE OR REPLACE FUNCTION public.guardar_lecturas_turno(p_turno uuid, p_linea uuid, p_momento text, p_lecturas jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e record;
  v numeric;
  inicio numeric;
  t public.turnos_planta;
  v_a numeric;
  v_c numeric;
  v_dur numeric;
  v_tol numeric;
  v_real boolean;
  d jsonb;
  x jsonb;
begin
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and medidor_energia order by nombre loop
    begin
      v := (select (x2 ->> 'lectura')::numeric from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2
             where x2 ->> 'equipo_id' = e.id::text limit 1);
    exception when data_exception then
      raise exception 'La lectura del medidor de % está mal escrita (solo números).', e.nombre;
    end;
    continue when v is null;
    if v < 0 then
      raise exception 'La lectura de % no puede ser negativa.', e.nombre;
    end if;
    if p_momento = 'cierre' then
      select lectura into inicio from public.lecturas_energia_turno where turno_id = p_turno and equipo_id = e.id and momento = 'apertura';
      if inicio is not null and v < inicio then
        raise exception 'La lectura final de % (%) es menor que la de inicio (%).', e.nombre, v, inicio;
      end if;
    end if;
    insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura)
    values (p_turno, e.id, p_momento, v)
    on conflict (turno_id, equipo_id, momento) do update set lectura = excluded.lectura;
  end loop;

  if p_momento <> 'cierre' then return; end if;
  select * into t from public.turnos_planta where id = p_turno;
  -- Obs. 27: con el control encendido, el tope es el tiempo real del turno (apertura → ahora) + tolerancia.
  v_real := public.control_activo('horometro_dentro_turno');
  if v_real then
    d := public.duracion_turno_interna(p_turno);
    v_dur := (d ->> 'horas')::numeric;
    v_tol := coalesce(public.control_valor('horometro_dentro_turno', 30), 30) / 60.0;
  else
    v_dur := extract(epoch from public.fin_turno_planta(t)
               - (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
                 at time zone 'America/La_Paz') / 3600;
    v_tol := 0.5;
  end if;
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and horometro order by nombre loop
    select x2 into x from jsonb_array_elements(coalesce(p_lecturas, '[]')) x2 where x2 ->> 'equipo_id' = e.id::text limit 1;
    begin
      v_c := round((x ->> 'horometro')::numeric, 2);
      v_a := round((x ->> 'horometro_apertura')::numeric, 2);
    exception when data_exception then
      raise exception 'La lectura del horómetro de % está mal escrita (solo números, con coma decimal).', e.nombre;
    end;
    if v_c is null then raise exception 'Falta la lectura del horómetro de % al cerrar.', e.nombre; end if;
    if v_a is null then
      select h.cierre into v_a
        from public.lecturas_horometro_turno h join public.turnos_planta tp on tp.id = h.turno_id
       where h.equipo_id = e.id and h.turno_id <> p_turno
       order by tp.fecha desc, h.registrado_en desc limit 1;
    end if;
    if v_a is null then
      raise exception 'Escriba también la lectura del horómetro de % al abrir: es su primer turno con horómetro.', e.nombre;
    end if;
    if v_c < 0 or v_a < 0 then raise exception 'El horómetro de % no puede ser negativo.', e.nombre; end if;
    if v_c < v_a then
      raise exception 'El horómetro de % al cerrar (%) es menor que al abrir (%). Si se cambió o reinició, escriba también la lectura al abrir.',
        e.nombre, replace(v_c::text, '.', ','), replace(v_a::text, '.', ',');
    end if;
    if v_c - v_a > v_dur + v_tol then
      if v_real then
        raise exception 'El horómetro de % marca % h de marcha, pero el turno lleva % h (desde las %). Corrija la lectura al cerrar o la hora desde la que corrió la línea.',
          e.nombre, replace(round(v_c - v_a, 2)::text, '.', ','), replace(round(v_dur, 2)::text, '.', ','),
          to_char((d ->> 'desde')::timestamptz at time zone 'America/La_Paz', 'HH24:MI');
      end if;
      raise exception 'Revise el horómetro de %: marca % h de marcha y el turno dura % h.',
        e.nombre, replace(round(v_c - v_a, 1)::text, '.', ','), replace(round(v_dur, 1)::text, '.', ',');
    end if;
    insert into public.lecturas_horometro_turno (turno_id, equipo_id, apertura, cierre)
    values (p_turno, e.id, v_a, v_c)
    on conflict (turno_id, equipo_id) do update
      set apertura = excluded.apertura, cierre = excluded.cierre, registrado_en = now(), registrado_por = auth.uid();
  end loop;
end $function$;

create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                               p_uid uuid default null, p_en_proceso jsonb default null)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_pin jsonb;
  v_asiento jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- C5: el mismo envío llegó dos veces (se perdió la respuesta y la tableta reintentó).
  if p_uid is not null and t.cierre_uid = p_uid then
    return jsonb_build_object('estado', 'ok', 'turno_id', t.id, 'repetido', true);
  end if;
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if length(coalesce(p_novedades, '')) > 1000 then
    raise exception 'Las novedades van hasta 1.000 letras.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno que cierra.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lo que queda dentro de la línea pasa como «en proceso al abrir» del turno siguiente (T1b).
  if p_en_proceso is not null then
    perform public.guardar_en_proceso(t.id, 'cierre', p_en_proceso);
  end if;
  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), ''),
         cierre_uid = p_uid
   where id = t.id;
  -- E3b: harina integral (línea estimada): la producción entra al silo y la materia prima baja por receta.
  v_asiento := public.asentar_estimado_turno(t.id);
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id)
         || case when (v_asiento ->> 'aplica')::boolean then jsonb_build_object('asiento', v_asiento) else '{}'::jsonb end;
end $$;

drop function if exists public.faltantes_cierre_turno(uuid);
drop function if exists public.cierre_con_datos_reales(uuid);
alter table public.lineas_planta drop column if exists silos_aditivos;
delete from public.controles_produccion_historial where clave = 'cierre_con_datos_reales';
delete from public.controles_produccion where clave = 'cierre_con_datos_reales';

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
