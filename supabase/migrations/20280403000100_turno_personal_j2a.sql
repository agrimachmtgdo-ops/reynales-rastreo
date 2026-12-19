-- J2a (jefe de turno, 19-dic-2026): quién trabajó en cada turno y sus horas.
-- Al abrir el turno se elige el equipo (precargado: el del jefe que entra con su usuario) y se anotan solo las
-- excepciones: llegó tarde, salió antes, faltó, horas extra, reemplazo o apoyo. Todos los demás cuentan el turno
-- completo. Base de las horas-hombre por tonelada (J4).
-- Sin cambios en abrir_turno: el panel llama a fijar_personal_turno justo después de abrir (como fijar_marcha_turno).
-- Reversión: supabase/revertir/20280403000100_turno_personal_j2a.sql

alter table public.turnos_planta add column if not exists equipo_id uuid references public.equipos_turno (id) on delete set null;
comment on column public.turnos_planta.equipo_id is 'Equipo de turno que trabajó (J2a). Lo fija fijar_personal_turno.';

create table public.turno_personal (
  turno_id       uuid not null references public.turnos_planta (id) on delete cascade,
  trabajador_id  uuid not null references public.trabajadores (id) on delete restrict,
  rol            text not null check (rol in ('jefe', 'operador', 'reemplazo', 'apoyo')),
  asistencia     text not null default 'presente' check (asistencia in ('presente', 'tarde', 'salio_antes', 'falto', 'extra')),
  hora           time,
  horas          numeric(4, 2) not null check (horas >= 0 and horas <= 16),
  reemplaza_a    uuid references public.trabajadores (id) on delete set null,
  registrado_por uuid references public.usuarios (id) on delete set null default auth.uid(),
  registrado_en  timestamptz not null default now(),
  primary key (turno_id, trabajador_id),
  check ((asistencia in ('tarde', 'salio_antes')) = (hora is not null)),
  check ((asistencia = 'falto') = (horas = 0)),
  check ((rol = 'reemplazo') = (reemplaza_a is not null))
);
create index turno_personal_trabajador_idx on public.turno_personal (trabajador_id);
comment on table public.turno_personal is
  'Asistencia y horas de cada persona en un turno de planta (J2a). hora = llegada (tarde) o salida (salio_antes). '
  'Se escribe solo con fijar_personal_turno.';

alter table public.turno_personal enable row level security;
create policy turno_personal_leer on public.turno_personal for select to authenticated using (public.lee_planta());
revoke all on public.turno_personal from anon;
revoke insert, update, delete, truncate on public.turno_personal from authenticated;

-- Duración del turno en horas (cruza la medianoche si el fin es antes del inicio).
create or replace function public.duracion_turno_h(p_ini time, p_fin time)
returns numeric language sql immutable set search_path = public as $$
  select round((extract(epoch from (p_fin - p_ini)) / 3600.0
         + case when p_fin <= p_ini then 24 else 0 end)::numeric, 2)
$$;

-- Horas entre dos horas del reloj, dentro del turno (cruza la medianoche).
create or replace function public.horas_entre(p_desde time, p_hasta time)
returns numeric language sql immutable set search_path = public as $$
  select round((extract(epoch from (p_hasta - p_desde)) / 3600.0
         + case when p_hasta < p_desde then 24 else 0 end)::numeric, 2)
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Opciones para abrir el turno: equipos de la línea con sus integrantes, el equipo del usuario y el personal
-- de la línea (para reemplazos y apoyo). La tableta y el jefe (perfil planta) no leen trabajadores directo.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.personal_turno_opciones(p_linea uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_mio uuid;
  v_yo public.trabajadores;
begin
  if not public.opera_planta() then
    raise exception 'Solo la planta, producción o el administrador ven el personal del turno.' using errcode = '42501';
  end if;
  select * into v_yo from public.trabajadores where usuario_id = auth.uid() and activo;
  select e.id into v_mio from public.equipos_turno e
   where e.linea_id = p_linea and e.activo and e.jefe_id = v_yo.id limit 1;
  return jsonb_build_object(
    'mi_equipo', v_mio,
    -- El jefe que entra con su usuario: su ficha y su PIN (la firma viene elegida).
    'mi_trabajador', v_yo.id,
    'mi_jefe_pin', v_yo.jefe_turno_id,
    'equipos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id, 'nombre', e.nombre,
        'jefe', jsonb_build_object('id', j.id, 'nombre', j.nombre, 'puesto', j.puesto),
        'integrantes', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre, 'puesto', t.puesto) order by t.nombre)
                                   from public.equipos_turno_integrantes i join public.trabajadores t on t.id = i.trabajador_id
                                  where i.equipo_id = e.id and t.activo), '[]'::jsonb)
      ) order by e.nombre)
        from public.equipos_turno e join public.trabajadores j on j.id = e.jefe_id
       where e.linea_id = p_linea and e.activo), '[]'::jsonb),
    'personal', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre, 'puesto', t.puesto,
               'equipo', (select e.nombre from public.equipos_turno e
                           where e.activo and (e.jefe_id = t.id or exists (select 1 from public.equipos_turno_integrantes i where i.equipo_id = e.id and i.trabajador_id = t.id))
                           limit 1)) order by t.nombre)
        from public.trabajadores t
       where t.activo and t.area = 'planta' and (t.linea_id = p_linea or t.linea_id is null)), '[]'::jsonb)
  );
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Fija el equipo y la asistencia del turno. p_personal: [{trabajador, rol, asistencia, hora 'HH:MI', horas, reemplaza_a}]
-- Horas: presente = turno completo; tarde = desde la llegada hasta el fin; salio_antes = del inicio a la salida;
-- falto = 0; extra = las horas que se escriben (más que el turno, hasta 16).
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.fijar_personal_turno(p_turno uuid, p_equipo uuid, p_personal jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_ini time; v_fin time; v_dur numeric;
  r jsonb;
  v_trab uuid; v_rol text; v_asis text; v_hora time; v_horas numeric; v_reemp uuid;
  v_nombre text;
  v_jefes int := 0;
  v_hh numeric := 0; v_personas int := 0;
begin
  if not public.opera_planta() then
    raise exception 'Solo la planta, producción o el administrador anotan el personal del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado: el personal no se cambia.'; end if;
  if t.estado = 'cerrado' and not (coalesce(t.correccion_hasta > now(), false) or public.puede_editar_planta()) then
    raise exception 'El turno ya está cerrado: pida a producción que lo devuelva para corregir.';
  end if;
  if p_equipo is not null and not exists (select 1 from public.equipos_turno where id = p_equipo and linea_id = t.linea_id) then
    raise exception 'El equipo no es de esta línea.';
  end if;
  if jsonb_typeof(coalesce(p_personal, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_personal, '[]'::jsonb)) = 0 then
    raise exception 'Anote al menos una persona en el turno.';
  end if;
  if jsonb_array_length(p_personal) > 40 then raise exception 'Demasiadas personas en un turno (máximo 40).'; end if;

  select coalesce(t.hora_inicio, p.hora_inicio), coalesce(t.hora_fin, p.hora_fin) into v_ini, v_fin
    from public.turnos_plantilla p where p.id = t.turno_id;
  v_dur := public.duracion_turno_h(v_ini, v_fin);

  delete from public.turno_personal where turno_id = t.id;

  for r in select * from jsonb_array_elements(p_personal) loop
    v_trab := nullif(r ->> 'trabajador', '')::uuid;
    v_rol := coalesce(nullif(r ->> 'rol', ''), 'operador');
    v_asis := coalesce(nullif(r ->> 'asistencia', ''), 'presente');
    v_hora := nullif(r ->> 'hora', '')::time;
    v_reemp := nullif(r ->> 'reemplaza_a', '')::uuid;
    select nombre into v_nombre from public.trabajadores where id = v_trab and activo;
    if v_nombre is null then raise exception 'Una persona del turno no está activa en Personal.'; end if;
    if v_rol not in ('jefe', 'operador', 'reemplazo', 'apoyo') then raise exception 'Rol no válido para %.', v_nombre; end if;
    if v_asis not in ('presente', 'tarde', 'salio_antes', 'falto', 'extra') then raise exception 'Asistencia no válida para %.', v_nombre; end if;
    if v_rol = 'jefe' then v_jefes := v_jefes + 1; end if;
    if v_rol <> 'reemplazo' then v_reemp := null; end if;

    v_horas := case v_asis
      when 'presente' then v_dur
      when 'falto' then 0
      when 'tarde' then public.horas_entre(v_hora, v_fin)
      when 'salio_antes' then public.horas_entre(v_ini, v_hora)
      when 'extra' then nullif(r ->> 'horas', '')::numeric
    end;
    if v_asis in ('tarde', 'salio_antes') then
      if v_hora is null then raise exception 'Escriba la hora en que % %.', v_nombre, case v_asis when 'tarde' then 'llegó' else 'salió' end; end if;
      if v_horas <= 0 or v_horas >= v_dur then
        raise exception 'La hora de % (%) debe estar dentro del turno (% a %).', v_nombre, to_char(v_hora, 'HH24:MI'), to_char(v_ini, 'HH24:MI'), to_char(v_fin, 'HH24:MI');
      end if;
    end if;
    if v_asis = 'extra' and (v_horas is null or v_horas <= v_dur or v_horas > 16) then
      raise exception 'Horas extra de %: escriba el total de horas trabajadas, más de % y hasta 16.', v_nombre, v_dur;
    end if;
    if v_rol = 'reemplazo' then
      if v_reemp is null then raise exception 'Indique a quién reemplaza %.', v_nombre; end if;
      if not exists (select 1 from jsonb_array_elements(p_personal) x
                      where (x ->> 'trabajador') = v_reemp::text and coalesce(x ->> 'asistencia', 'presente') = 'falto') then
        raise exception '% reemplaza a alguien que no está marcado como «Faltó».', v_nombre;
      end if;
    end if;

    begin
      insert into public.turno_personal (turno_id, trabajador_id, rol, asistencia, hora, horas, reemplaza_a)
      values (t.id, v_trab, v_rol, v_asis, case when v_asis in ('tarde', 'salio_antes') then v_hora end, round(v_horas, 2), v_reemp);
    exception when unique_violation then
      raise exception '% está dos veces en el turno.', v_nombre;
    end;
    v_hh := v_hh + v_horas;
    if v_horas > 0 then v_personas := v_personas + 1; end if;
  end loop;

  if v_jefes > 1 then raise exception 'Solo un jefe por turno.'; end if;
  if v_personas = 0 then raise exception 'Nadie trabajó en el turno: marque al menos una persona presente.'; end if;

  update public.turnos_planta set equipo_id = p_equipo where id = t.id;
  return jsonb_build_object('estado', 'ok', 'personas', v_personas, 'horas_hombre', round(v_hh, 2));
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Personal de un turno, con nombres (para la ficha del turno y la aprobación).
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.personal_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.lee_planta() then
    raise exception 'Sin acceso a los turnos de planta.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'equipo', (select jsonb_build_object('id', e.id, 'nombre', e.nombre) from public.turnos_planta tp
                 join public.equipos_turno e on e.id = tp.equipo_id where tp.id = p_turno),
    'horas_hombre', (select round(coalesce(sum(horas), 0), 2) from public.turno_personal where turno_id = p_turno),
    'personas', (select count(*) from public.turno_personal where turno_id = p_turno and horas > 0),
    'filas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'trabajador', p.trabajador_id, 'nombre', w.nombre, 'puesto', w.puesto, 'rol', p.rol, 'asistencia', p.asistencia,
        'hora', to_char(p.hora, 'HH24:MI'), 'horas', p.horas, 'reemplaza_a', p.reemplaza_a,
        'reemplaza_nombre', (select nombre from public.trabajadores where id = p.reemplaza_a))
        order by case p.rol when 'jefe' then 0 when 'operador' then 1 when 'reemplazo' then 2 else 3 end, w.nombre)
        from public.turno_personal p join public.trabajadores w on w.id = p.trabajador_id
       where p.turno_id = p_turno), '[]'::jsonb)
  );
end $$;

-- Horas-hombre de un turno (para J4; uso interno y de lectura).
create or replace function public.horas_hombre_turno(p_turno uuid)
returns numeric language sql stable security definer set search_path = public as $$
  select round(coalesce(sum(horas), 0), 2) from public.turno_personal where turno_id = p_turno
$$;

revoke execute on function public.duracion_turno_h(time, time), public.horas_entre(time, time),
  public.personal_turno_opciones(uuid), public.fijar_personal_turno(uuid, uuid, jsonb),
  public.personal_turno(uuid), public.horas_hombre_turno(uuid) from public, anon;
grant execute on function public.personal_turno_opciones(uuid), public.fijar_personal_turno(uuid, uuid, jsonb),
  public.personal_turno(uuid), public.horas_hombre_turno(uuid) to authenticated;
