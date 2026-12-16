-- Producción · horas efectivas de cada extrusora anotadas en el turno (Ronald, 16-dic).
-- Mientras no funcione el horómetro automático, el turno permite anotar a mano las horas que trabajó cada extrusora,
-- y la producción estimada sale de esas horas en lugar de suponerlas con el horario menos las paradas.
--  1. Tabla horas_efectivas_turno: una fila por turno y extrusora; origen 'manual' hoy, 'horometro' para la automatización.
--  2. horas_equipos_turno: si hay horas efectivas, mandan; si no, el horómetro leído al cerrar; si no, el horario.
--  3. fijar_horas_efectivas_turno: anota o borra las horas; en un turno ya cerrado vuelve a asentar el estimado.
-- Los turnos ya registrados no cambian mientras nadie anote horas en ellos.

-- 1. Tabla ---------------------------------------------------------------------------------------------------------
create table if not exists public.horas_efectivas_turno (
  turno_id uuid not null references public.turnos_planta(id) on delete cascade,
  equipo_id uuid not null references public.equipos_planta(id),
  horas numeric not null check (horas >= 0 and horas <= 24),
  origen text not null default 'manual' check (origen in ('manual', 'horometro')),
  registrado_en timestamptz not null default now(),
  registrado_por uuid default auth.uid(),
  primary key (turno_id, equipo_id)
);
alter table public.horas_efectivas_turno enable row level security;
drop policy if exists horas_efectivas_turno_leer on public.horas_efectivas_turno;
create policy horas_efectivas_turno_leer on public.horas_efectivas_turno for select to authenticated using (public.lee_planta());
revoke all on public.horas_efectivas_turno from anon;
revoke insert, update, delete on public.horas_efectivas_turno from authenticated;

-- 2. Horas de cada equipo del turno --------------------------------------------------------------------------------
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
    select q.id, q.nombre, q.capacidad_kg_h as cap, q.potencia_kw, q.horometro, h.apertura, h.cierre, m.horas as efectivas_h, m.origen as efectivas_origen,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
      left join public.lecturas_horometro_turno h on h.turno_id = t.id and h.equipo_id = q.id
      left join public.horas_efectivas_turno m on m.turno_id = t.id and m.equipo_id = q.id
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
           'horas_efectivas', c.efectivas_h,
           -- Horas efectivas anotadas en el turno (a mano o, más adelante, por el horómetro automático) mandan.
           'fuente', case when c.efectivas_h is not null then case when c.efectivas_origen = 'horometro' then 'horometro' else 'manual' end
                          when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.efectivas_h is not null then c.efectivas_h
                            when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;

revoke execute on function public.horas_equipos_turno(uuid) from public, anon, authenticated;

-- 3. Anotar las horas efectivas -------------------------------------------------------------------------------------
-- p_horas: [{"equipo_id": "...", "horas": 11.5}]; horas vacías o null borran lo anotado (vuelve al horario).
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
