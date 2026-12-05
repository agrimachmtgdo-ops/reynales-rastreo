-- Control de producción · T3b: mantenimiento preventivo por horas de marcha o por días.
--
-- Decisiones aprobadas por Ronald (plan T3, 2026-12-04):
--  * Cada tarea de un equipo vence «cada N horas de marcha» y/o «cada N días», lo que llegue primero.
--  * Las horas de marcha salen de los turnos de la línea del equipo (tiempo abierto menos paradas, T2c).
--  * Producción ve lo vencido y lo que vence esta semana; el turno muestra un aviso amarillo.
--    El mantenimiento vencido SOLO AVISA: no bloquea nada.
--  * Se marca como hecho (con la firma del jefe de turno) desde una parada planificada, o fuera de turno con nota;
--    el contador vuelve a cero y queda en el historial del equipo.
--
-- Reversible: revertir/20270502000100_mantenimiento_t3b.sql.

create table public.tareas_mantenimiento (
  id         uuid primary key default gen_random_uuid(),
  equipo_id  uuid not null references public.equipos_planta (id) on delete restrict,
  nombre     text not null check (length(btrim(nombre)) between 3 and 80),
  cada_horas numeric(7, 1) check (cada_horas is null or cada_horas between 1 and 20000),
  cada_dias  integer check (cada_dias is null or cada_dias between 1 and 730),
  activo     boolean not null default true,
  creado_en  timestamptz not null default now(),
  unique (equipo_id, nombre),
  constraint tareas_mantenimiento_frecuencia check (cada_horas is not null or cada_dias is not null)
);
comment on table public.tareas_mantenimiento is
  'T3b: mantenimiento preventivo de cada equipo, cada N horas de marcha y/o cada N días (lo que llegue primero).';

create table public.mantenimientos_hechos (
  id               uuid primary key default gen_random_uuid(),
  uid              uuid not null unique,
  tarea_id         uuid not null references public.tareas_mantenimiento (id) on delete restrict,
  hecho_en         timestamptz not null,
  parada_evento_id uuid references public.eventos_turno (id) on delete restrict,
  horas_marcha     numeric(8, 1),
  dias             integer,
  jefe_id          uuid references public.jefes_turno (id) on delete set null,
  registrado_por   uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en    timestamptz not null default now(),
  nota             text check (nota is null or length(nota) <= 300)
);
create index mantenimientos_hechos_tarea_idx on public.mantenimientos_hechos (tarea_id, hecho_en desc);
comment on table public.mantenimientos_hechos is
  'T3b: historial de mantenimientos hechos. Solo se agregan; el último reinicia el contador de la tarea.';

alter table public.tareas_mantenimiento enable row level security;
alter table public.mantenimientos_hechos enable row level security;
create policy tareas_mantenimiento_leer on public.tareas_mantenimiento for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
create policy mantenimientos_hechos_leer on public.mantenimientos_hechos for select to authenticated
  using (public.opera_planta() or public.ve_balance_planta());
revoke all on public.tareas_mantenimiento, public.mantenimientos_hechos from anon;
revoke insert, update, delete on public.tareas_mantenimiento, public.mantenimientos_hechos from authenticated;

-- ---------------------------------------------------------------------------
-- Minutos de marcha de una línea desde un momento: tiempo de turno abierto menos sus paradas, solo lo posterior a p_desde.
-- ---------------------------------------------------------------------------
create or replace function public.minutos_marcha_linea(p_linea uuid, p_desde timestamptz, p_hasta timestamptz default now())
returns numeric language sql stable security definer
set search_path = public as $$
  with tt as (
    select t.id, greatest(t.abierto_en, p_desde) as ini, least(coalesce(t.cerrado_en, now()), p_hasta) as fin,
           t.abierto_en >= p_desde as completo
      from public.turnos_planta t
     where t.linea_id = p_linea and coalesce(t.cerrado_en, now()) > p_desde and t.abierto_en < p_hasta
  ), par as (
    select tt.id,
           case when e.parada_inicio is null then case when tt.completo then coalesce(e.minutos, 0)::numeric else 0 end
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, tt.fin), tt.fin) - greatest(e.parada_inicio, tt.ini)) / 60) end as min
      from tt join public.eventos_turno e on e.turno_id = tt.id and e.tipo = 'parada' and e.anulado_en is null
  )
  select coalesce(sum(greatest(0, extract(epoch from tt.fin - tt.ini) / 60
                               - coalesce((select sum(min) from par where par.id = tt.id), 0))), 0)
    from tt where tt.fin > tt.ini
$$;

-- ---------------------------------------------------------------------------
-- Estado de cada tarea: horas y días desde el último, avance y cuándo vence.
-- ---------------------------------------------------------------------------
create or replace function public.estado_tarea_mantenimiento(p_tarea uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  ta public.tareas_mantenimiento;
  v_linea uuid;
  v_ultimo public.mantenimientos_hechos;
  v_base timestamptz;
  v_horas numeric;
  v_dias numeric;
  v_ritmo numeric;
  v_pct numeric;
  v_rest_h numeric;
  v_rest_d numeric;
  v_rest numeric;
  v_estado text;
  v_vence date;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  select * into ta from public.tareas_mantenimiento where id = p_tarea;
  if ta.id is null then return null; end if;
  select linea_id into v_linea from public.equipos_planta where id = ta.equipo_id;
  select * into v_ultimo from public.mantenimientos_hechos where tarea_id = ta.id order by hecho_en desc, registrado_en desc limit 1;
  v_base := coalesce(v_ultimo.hecho_en, ta.creado_en);
  v_horas := round(public.minutos_marcha_linea(v_linea, v_base) / 60, 1);
  v_dias := extract(epoch from now() - v_base) / 86400;
  -- Ritmo de marcha de las últimas 2 semanas (horas por día), para estimar cuándo vence por horas.
  v_ritmo := public.minutos_marcha_linea(v_linea, now() - interval '14 days') / 60 / 14;
  v_pct := greatest(case when ta.cada_horas is not null then v_horas / ta.cada_horas end,
                    case when ta.cada_dias is not null then v_dias / ta.cada_dias end);
  v_rest_d := case when ta.cada_dias is not null then ta.cada_dias - v_dias end;
  v_rest_h := case when ta.cada_horas is not null and v_ritmo > 0 then (ta.cada_horas - v_horas) / v_ritmo end;
  v_rest := least(coalesce(v_rest_d, v_rest_h), coalesce(v_rest_h, v_rest_d));
  v_vence := case when v_rest is not null then ((now() + make_interval(secs => greatest(v_rest, 0) * 86400)) at time zone 'America/La_Paz')::date end;
  -- «Esta semana» = vence antes de que termine la semana en curso (lunes a domingo).
  v_estado := case when v_pct >= 1 then 'vencida'
                   when v_vence is not null and v_vence <= v_hoy - extract(isodow from v_hoy)::integer + 7 then 'semana'
                   else 'al_dia' end;
  return jsonb_build_object(
    'horas', v_horas, 'dias', floor(v_dias)::integer, 'pct', round(least(v_pct, 9.99) * 100),
    'dias_restantes', case when v_rest is not null then floor(greatest(v_rest, 0))::integer end,
    'vence_por', case when v_rest_h is not null and (v_rest_d is null or v_rest_h < v_rest_d) then 'horas' else 'dias' end,
    'vence_fecha', v_vence,
    'estado', v_estado, 'desde', v_base,
    'ultimo', case when v_ultimo.id is not null then jsonb_build_object('hecho_en', v_ultimo.hecho_en, 'horas_marcha', v_ultimo.horas_marcha) end);
end $$;

create or replace function public.mantenimiento_planta()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El mantenimiento lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(x.j order by case x.j ->> 'estado' when 'vencida' then 0 when 'semana' then 1 else 2 end,
                                  (x.j ->> 'dias_restantes')::integer nulls last, x.j ->> 'equipo')
      from (
        select jsonb_build_object('id', ta.id, 'nombre', ta.nombre, 'cada_horas', ta.cada_horas, 'cada_dias', ta.cada_dias,
                                  'activo', ta.activo, 'equipo_id', e.id, 'equipo', e.nombre, 'linea_id', l.id, 'linea', l.nombre)
               || public.estado_tarea_mantenimiento(ta.id) as j
          from public.tareas_mantenimiento ta
          join public.equipos_planta e on e.id = ta.equipo_id
          join public.lineas_planta l on l.id = e.linea_id
         where ta.activo) x), '[]');
end $$;

-- Aviso del turno: tareas vencidas de los equipos de la línea.
create or replace function public.mantenimiento_vencido_linea(p_linea uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', ta.id, 'equipo', e.nombre, 'nombre', ta.nombre) order by e.nombre, ta.nombre)
      from public.tareas_mantenimiento ta
      join public.equipos_planta e on e.id = ta.equipo_id
     where ta.activo and e.linea_id = p_linea
       and public.estado_tarea_mantenimiento(ta.id) ->> 'estado' = 'vencida'), '[]');
end $$;

-- Historial de un equipo (los últimos 50).
create or replace function public.historial_mantenimiento(p_equipo uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El mantenimiento lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', h.id, 'tarea', ta.nombre, 'hecho_en', h.hecho_en, 'horas_marcha', h.horas_marcha,
                                        'dias', h.dias, 'jefe', j.nombre, 'nota', h.nota, 'en_parada', h.parada_evento_id is not null)
                     order by h.hecho_en desc)
      from (select * from public.mantenimientos_hechos
             where tarea_id in (select id from public.tareas_mantenimiento where equipo_id = p_equipo)
             order by hecho_en desc limit 50) h
      join public.tareas_mantenimiento ta on ta.id = h.tarea_id
      left join public.jefes_turno j on j.id = h.jefe_id), '[]');
end $$;

-- Paradas planificadas recientes (7 días) de la línea del equipo, para elegir dónde se hizo.
create or replace function public.paradas_planificadas_equipo(p_equipo uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el mantenimiento.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', ev.id, 'inicio', ev.parada_inicio, 'fin', ev.parada_fin,
                                        'turno', tp.nombre, 'fecha', t.fecha, 'motivo', m.nombre)
                     order by ev.parada_inicio desc)
      from public.eventos_turno ev
      join public.turnos_planta t on t.id = ev.turno_id
      join public.turnos_plantilla tp on tp.id = t.turno_id
      left join public.motivos_planta m on m.id = ev.motivo_id
     where ev.tipo = 'parada' and ev.anulado_en is null and ev.parada_tipo = 'planificada' and ev.parada_inicio is not null
       and t.linea_id = (select linea_id from public.equipos_planta where id = p_equipo)
       and ev.parada_inicio > now() - interval '7 days'), '[]');
end $$;

-- ---------------------------------------------------------------------------
-- Tareas: crear, cambiar, desactivar (producción o administrador).
-- p_datos: {equipo_id, nombre, cada_horas?, cada_dias?, activo?}
-- ---------------------------------------------------------------------------
create or replace function public.guardar_tarea_mantenimiento(p_id uuid, p_datos jsonb)
returns uuid language plpgsql security definer
set search_path = public as $$
declare
  v_equipo uuid;
  v_nombre text := btrim(coalesce(p_datos ->> 'nombre', ''));
  v_horas numeric;
  v_dias integer;
  v_activo boolean := coalesce((p_datos ->> 'activo')::boolean, true);
  v_id uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian las tareas de mantenimiento.' using errcode = '42501';
  end if;
  begin
    v_equipo := nullif(p_datos ->> 'equipo_id', '')::uuid;
    v_horas := round(nullif(p_datos ->> 'cada_horas', '')::numeric, 1);
    v_dias := nullif(p_datos ->> 'cada_dias', '')::numeric::integer;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_equipo is null or not exists (select 1 from public.equipos_planta where id = v_equipo) then
    raise exception 'Elija el equipo.';
  end if;
  if length(v_nombre) < 3 or length(v_nombre) > 80 then raise exception 'Escriba la tarea (3 a 80 letras), ej. Cambio de dados.'; end if;
  if v_horas is null and v_dias is null then raise exception 'Escriba cada cuántas horas de marcha o cada cuántos días.'; end if;
  if v_horas is not null and (v_horas < 1 or v_horas > 20000) then raise exception 'Las horas van de 1 a 20.000.'; end if;
  if v_dias is not null and (v_dias < 1 or v_dias > 730) then raise exception 'Los días van de 1 a 730.'; end if;
  if exists (select 1 from public.tareas_mantenimiento where equipo_id = v_equipo and lower(nombre) = lower(v_nombre) and id is distinct from p_id) then
    raise exception 'Ese equipo ya tiene la tarea «%».', v_nombre;
  end if;
  if p_id is null then
    insert into public.tareas_mantenimiento (equipo_id, nombre, cada_horas, cada_dias, activo)
    values (v_equipo, v_nombre, v_horas, v_dias, v_activo) returning id into v_id;
  else
    update public.tareas_mantenimiento
       set equipo_id = v_equipo, nombre = v_nombre, cada_horas = v_horas, cada_dias = v_dias, activo = v_activo
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'La tarea no existe.'; end if;
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Registrar un mantenimiento hecho (firma del jefe de turno con PIN).
-- p_datos: {uid, parada_id?, jefe_id, pin, nota?}. Sin parada planificada, la nota es obligatoria y vale «ahora».
-- ---------------------------------------------------------------------------
create or replace function public.registrar_mantenimiento(p_tarea uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  ta public.tareas_mantenimiento;
  v_linea uuid;
  v_uid uuid;
  v_parada uuid;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  ev record;
  v_hecho timestamptz := now();
  v_pin jsonb;
  v_est jsonb;
  v_id uuid;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el mantenimiento.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_parada := nullif(p_datos ->> 'parada_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito: recargue la pantalla e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del registro.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('mantenimiento:' || v_uid::text, 0));
  select id into v_id from public.mantenimientos_hechos where uid = v_uid;
  if v_id is not null then return jsonb_build_object('estado', 'repetido', 'mantenimiento_id', v_id); end if;

  select * into ta from public.tareas_mantenimiento where id = p_tarea for update;
  if ta.id is null or not ta.activo then raise exception 'La tarea no existe o está inactiva.'; end if;
  select linea_id into v_linea from public.equipos_planta where id = ta.equipo_id;
  if v_parada is not null then
    select e.id, e.parada_inicio, e.parada_fin, e.parada_tipo, e.anulado_en, t.linea_id into ev
      from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
     where e.id = v_parada and e.tipo = 'parada';
    if ev.id is null or ev.anulado_en is not null then raise exception 'La parada no existe o fue anulada.'; end if;
    if ev.parada_tipo <> 'planificada' then raise exception 'Elija una parada planificada.'; end if;
    if ev.linea_id <> v_linea then raise exception 'La parada es de otra línea.'; end if;
    v_hecho := coalesce(ev.parada_fin, ev.parada_inicio);
  elsif v_nota is null then
    raise exception 'Sin parada planificada, escriba en la nota cuándo y cómo se hizo.';
  end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  if exists (select 1 from public.mantenimientos_hechos where tarea_id = ta.id and hecho_en >= v_hecho) then
    raise exception 'Ya hay un mantenimiento de esta tarea registrado en ese momento o después.';
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma el mantenimiento.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_est := public.estado_tarea_mantenimiento(ta.id);
  insert into public.mantenimientos_hechos (uid, tarea_id, hecho_en, parada_evento_id, horas_marcha, dias, jefe_id, nota)
  values (v_uid, ta.id, v_hecho, v_parada,
          round(public.minutos_marcha_linea(v_linea, (v_est ->> 'desde')::timestamptz, v_hecho) / 60, 1),
          greatest(0, floor(extract(epoch from v_hecho - (v_est ->> 'desde')::timestamptz) / 86400))::integer,
          v_jefe, v_nota)
  returning id into v_id;
  return jsonb_build_object('estado', 'ok', 'mantenimiento_id', v_id);
end $$;

revoke execute on function public.minutos_marcha_linea(uuid, timestamptz, timestamptz), public.estado_tarea_mantenimiento(uuid)
  from public, anon, authenticated;
revoke execute on function public.mantenimiento_planta(), public.mantenimiento_vencido_linea(uuid), public.historial_mantenimiento(uuid),
  public.paradas_planificadas_equipo(uuid), public.guardar_tarea_mantenimiento(uuid, jsonb), public.registrar_mantenimiento(uuid, jsonb)
  from public, anon;
grant execute on function public.mantenimiento_planta(), public.mantenimiento_vencido_linea(uuid), public.historial_mantenimiento(uuid),
  public.paradas_planificadas_equipo(uuid), public.guardar_tarea_mantenimiento(uuid, jsonb), public.registrar_mantenimiento(uuid, jsonb)
  to authenticated;
