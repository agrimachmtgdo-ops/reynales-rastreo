-- Instrumentación industrial: dispositivos en pruebas y en servicio (orden de Gerencia del 23-dic-2026).
--
-- Los horómetros automáticos de las extrusoras todavía están en pruebas y no están instalados. Desde aquí:
--   · cada dispositivo tiene un estado: en pruebas, instalado por validar, operativo y validado, fuera de servicio
--     o mantenimiento. Todos los existentes y los nuevos empiezan «en pruebas»;
--   · solo es medición oficial lo medido dentro de una puesta en servicio validada, y nunca lo anterior a ella;
--   · lo de un dispositivo en pruebas se sigue recibiendo y se conserva completo, pero no entra en turnos, controles
--     de cierre, horas, mantenimiento ni avisos al personal;
--   · la operación manual registra por máquina el arranque, la parada y el tiempo efectivo.
-- No cambia ninguna lectura, parada, turno ni hora ya registrada. La recepción de datos (iot_recibir_lote) no cambia.

alter table public.iot_devices
  add column estado text not null default 'en_pruebas'
    constraint iot_devices_estado_check check (estado in ('en_pruebas', 'instalado_por_validar', 'operativo_validado', 'fuera_servicio', 'mantenimiento')),
  add column instalado_en timestamptz,
  add column estado_en timestamptz not null default now();
grant select (estado, instalado_en, estado_en) on public.iot_devices to authenticated;
comment on column public.iot_devices.estado is 'Estado de servicio. Solo «operativo_validado», con su puesta en servicio vigente, produce mediciones oficiales.';

-- Puesta en servicio: una por período. Terminar un período no borra lo medido en él.
create table public.iot_puestas_servicio (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.iot_devices(id) on delete restrict,
  codigo text not null,
  equipo_id uuid not null references public.equipos_planta(id) on delete restrict,
  instalado_en timestamptz not null,
  activado_en timestamptz not null,
  lectura_inicial_h numeric(9,1) not null check (lectura_inicial_h between 0 and 300000),
  validado_por uuid not null references public.usuarios(id) on delete restrict,
  registrado_por uuid references public.usuarios(id) on delete set null default auth.uid(),
  registrado_en timestamptz not null default now(),
  respaldo text not null check (length(btrim(respaldo)) between 10 and 500),
  hasta timestamptz,
  motivo_fin text,
  constraint iot_puestas_orden check (activado_en >= instalado_en and (hasta is null or hasta >= activado_en)),
  constraint iot_puestas_fin check ((hasta is null) = (motivo_fin is null))
);
create unique index iot_puestas_una_vigente on public.iot_puestas_servicio (equipo_id) where hasta is null;
create index iot_puestas_equipo on public.iot_puestas_servicio (equipo_id, activado_en);
create index iot_puestas_device on public.iot_puestas_servicio (device_id);
alter table public.iot_puestas_servicio enable row level security;
create policy iot_puestas_servicio_leer on public.iot_puestas_servicio for select to authenticated using (public.lee_planta());

create table public.iot_dispositivos_historial (
  id bigint generated always as identity primary key,
  device_id uuid not null references public.iot_devices(id) on delete restrict,
  equipo_id uuid not null references public.equipos_planta(id) on delete restrict,
  de text,
  a text not null,
  motivo text,
  usuario_id uuid references public.usuarios(id) on delete set null default auth.uid(),
  creado_en timestamptz not null default now()
);
create index iot_dispositivos_historial_device on public.iot_dispositivos_historial (device_id, creado_en desc);
alter table public.iot_dispositivos_historial enable row level security;
create policy iot_dispositivos_historial_leer on public.iot_dispositivos_historial for select to authenticated using (public.lee_planta());

revoke all on public.iot_puestas_servicio, public.iot_dispositivos_historial from anon, authenticated;
grant select on public.iot_puestas_servicio, public.iot_dispositivos_historial to authenticated;

insert into public.iot_dispositivos_historial (device_id, equipo_id, de, a, motivo, usuario_id)
select id, equipo_id, null, 'en_pruebas', 'Gerencia: el dispositivo está en pruebas y no está instalado en la máquina.', null from public.iot_devices;

alter table public.horas_efectivas_turno
  add column arranque timestamptz,
  add column parada timestamptz,
  add constraint horas_efectivas_turno_arranque check ((arranque is null) = (parada is null) and (parada is null or parada > arranque));
comment on column public.horas_efectivas_turno.arranque is 'Hora de arranque anotada a mano. Null = no se anotó (no se supone).';

-- ¿La máquina tenía un dispositivo validado y en servicio en ese momento?
create or replace function public.iot_medicion_oficial(p_equipo uuid, p_momento timestamptz)
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select exists (select 1 from public.iot_puestas_servicio ps
                  where ps.equipo_id = p_equipo and p_momento >= ps.activado_en and p_momento < coalesce(ps.hasta, 'infinity'))
$$;

create or replace function public.iot_autoriza_servicio()
returns boolean language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.erp_es_gg()
$$;

-- Cambio de estado. Pasar a «operativo y validado» es la puesta en servicio y exige todos sus datos.
create or replace function public.iot_cambiar_estado(p_device uuid, p_estado text, p_datos jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $$
declare
  d public.iot_devices;
  v_motivo text := nullif(btrim(coalesce(p_datos ->> 'motivo', '')), '');
  v_inst timestamptz;
  v_act timestamptz;
  v_lect numeric;
  v_resp uuid;
begin
  if not public.iot_autoriza_servicio() then
    raise exception 'Solo Gerencia o el administrador cambian el estado de un dispositivo.' using errcode = '42501';
  end if;
  select * into d from public.iot_devices where id = p_device for update;
  if d.id is null then raise exception 'El dispositivo no existe.'; end if;
  if p_estado is null or p_estado not in ('en_pruebas', 'instalado_por_validar', 'operativo_validado', 'fuera_servicio', 'mantenimiento') then
    raise exception 'Estado no válido.';
  end if;
  if p_estado = d.estado then raise exception 'El dispositivo ya está en ese estado.'; end if;
  begin
    v_inst := coalesce(nullif(btrim(coalesce(p_datos ->> 'instalado_en', '')), '')::timestamp at time zone 'America/La_Paz', d.instalado_en);
    v_act := nullif(btrim(coalesce(p_datos ->> 'activado_en', '')), '')::timestamp at time zone 'America/La_Paz';
    v_lect := nullif(replace(btrim(coalesce(p_datos ->> 'lectura_inicial', '')), ',', '.'), '')::numeric;
    v_resp := nullif(btrim(coalesce(p_datos ->> 'validado_por', '')), '')::uuid;
  exception when data_exception then
    raise exception 'Hay una fecha o una lectura mal escrita.';
  end;
  if v_inst > now() + interval '5 minutes' then raise exception 'La fecha de instalación no puede ser futura.'; end if;

  if p_estado = 'operativo_validado' then
    if not d.activo then raise exception 'El dispositivo está desactivado: actívelo antes de ponerlo en servicio.'; end if;
    if d.estado <> 'instalado_por_validar' then
      raise exception 'Primero registre la instalación en la máquina (estado «Instalado, pendiente de validación»).';
    end if;
    if v_inst is null then raise exception 'Falta la fecha y hora de instalación.'; end if;
    if v_act is null then v_act := now(); end if;
    -- Nada anterior a la validación se vuelve oficial: la activación no se fecha hacia atrás (margen: 15 minutos).
    if v_act < now() - interval '15 minutes' then
      raise exception 'La activación oficial no puede ser anterior a este momento: lo medido antes de validar no es oficial.';
    end if;
    if v_act > now() + interval '30 days' then raise exception 'La activación oficial está demasiado lejos.'; end if;
    if v_act < v_inst then raise exception 'La activación no puede ser anterior a la instalación.'; end if;
    if v_lect is null then raise exception 'Falta la lectura inicial del horómetro.'; end if;
    if v_lect < 0 or v_lect > 300000 then raise exception 'La lectura inicial va de 0 a 300.000 horas.'; end if;
    v_resp := coalesce(v_resp, auth.uid());
    if not exists (select 1 from public.usuarios u where u.id = v_resp and u.activo) then
      raise exception 'Elija al responsable de la validación.';
    end if;
    if v_motivo is null or length(v_motivo) < 10 then
      raise exception 'Escriba el respaldo de la validación (cómo se comprobó la lectura contra la máquina).';
    end if;
    if exists (select 1 from public.iot_puestas_servicio where equipo_id = d.equipo_id and coalesce(hasta, 'infinity') > v_act) then
      raise exception 'Esa máquina ya tiene un dispositivo en servicio.';
    end if;
    insert into public.iot_puestas_servicio (device_id, codigo, equipo_id, instalado_en, activado_en, lectura_inicial_h, validado_por, respaldo)
    values (d.id, d.codigo, d.equipo_id, v_inst, v_act, round(v_lect, 1), v_resp, v_motivo);
    update public.iot_devices set horometro_placa_h = round(v_lect, 1), horometro_placa_en = v_act where id = d.id;
  else
    if p_estado = 'instalado_por_validar' and v_inst is null then
      raise exception 'Escriba la fecha y hora de instalación en la máquina.';
    end if;
    if p_estado in ('fuera_servicio', 'mantenimiento', 'en_pruebas') and v_motivo is null then
      raise exception 'Escriba el motivo del cambio.';
    end if;
    -- Volver a pruebas o salir de servicio obliga a instalar y validar de nuevo.
    if p_estado in ('en_pruebas', 'fuera_servicio') then v_inst := null; end if;
    update public.iot_puestas_servicio
       set hasta = greatest(now(), activado_en), motivo_fin = coalesce(v_motivo, 'Cambio de estado: ' || p_estado)
     where device_id = d.id and hasta is null;
  end if;
  update public.iot_devices set estado = p_estado, instalado_en = v_inst, estado_en = now() where id = d.id;
  insert into public.iot_dispositivos_historial (device_id, equipo_id, de, a, motivo)
  values (d.id, d.equipo_id, d.estado, p_estado, v_motivo);
  return jsonb_build_object('ok', true, 'estado', p_estado, 'activado_en', v_act);
end $$;

-- Hora «HH:MM» de La Paz dentro del turno. Antes del inicio cuenta como del día siguiente (turnos de noche).
create or replace function public.hora_en_turno(p_duracion jsonb, p_hora text, p_dato text)
returns timestamptz language plpgsql stable set search_path to 'public', 'pg_temp' as $$
declare
  v_ini timestamptz := (p_duracion ->> 'desde')::timestamptz;
  v_fin timestamptz := (p_duracion ->> 'hasta')::timestamptz;
  v_h time;
  v timestamptz;
begin
  if nullif(btrim(coalesce(p_hora, '')), '') is null then return null; end if;
  begin
    v_h := btrim(p_hora)::time;
  exception when data_exception then
    raise exception 'La hora de % va como 07:30.', p_dato;
  end;
  v := ((v_ini at time zone 'America/La_Paz')::date + v_h) at time zone 'America/La_Paz';
  if v < v_ini - interval '30 minutes' then v := v + interval '1 day'; end if;
  if v > v_fin + interval '30 minutes' then raise exception 'La hora de % queda fuera del turno.', p_dato; end if;
  return v;
end $$;

-- Horas de marcha: solo minutos medidos con el dispositivo puesto en servicio y validado.
create or replace function public.iot_horas_marcha(p_equipo uuid, p_desde timestamp with time zone, p_hasta timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select coalesce(sum(m.marcha_s), 0) / 3600.0
    from public.iot_telemetry_minute m
    join public.iot_puestas_servicio ps on ps.equipo_id = m.equipo_id and m.minuto >= ps.activado_en and m.minuto < coalesce(ps.hasta, 'infinity')
   where m.equipo_id = p_equipo and m.minuto >= date_trunc('minute', p_desde) and m.minuto < p_hasta
$function$;

-- Horas del motor: sin dispositivo validado no hay dato (null), no cero.
create or replace function public.iot_horas_motor(p_equipo uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select round(d.horometro_placa_h + public.iot_horas_marcha(d.equipo_id, d.horometro_placa_en), 1)
    from public.iot_devices d
   where d.equipo_id = p_equipo and d.activo and d.horometro_placa_h is not null and d.horometro_placa_en is not null
     and d.estado = 'operativo_validado'
$function$;

-- Mantenimiento por horas: sin dispositivo validado, vuelve a las horas de los turnos.
create or replace function public.horas_marcha_tarea(p_tarea uuid, p_desde timestamp with time zone, p_hasta timestamp with time zone DEFAULT now())
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  ta public.tareas_mantenimiento;
  v_linea uuid;
  v_ini timestamptz;
begin
  select * into ta from public.tareas_mantenimiento where id = p_tarea;
  if ta.id is null or p_desde is null or p_hasta <= p_desde then return 0; end if;
  select linea_id into v_linea from public.equipos_planta where id = ta.equipo_id;
  if ta.horas_iot then
    select horometro_placa_en into v_ini from public.iot_devices
     where equipo_id = ta.equipo_id and activo and horometro_placa_en is not null and estado = 'operativo_validado';
  end if;
  if v_ini is null then
    return public.minutos_marcha_linea(v_linea, p_desde, p_hasta) / 60;
  end if;
  return case when p_desde < v_ini then public.minutos_marcha_linea(v_linea, p_desde, least(v_ini, p_hasta)) / 60 else 0 end
       + case when p_hasta > v_ini then public.iot_horas_marcha(ta.equipo_id, greatest(p_desde, v_ini), p_hasta) else 0 end;
end $function$;

-- Ídem, para la fecha de vencimiento.
create or replace function public.estado_tarea_mantenimiento(p_tarea uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  ta public.tareas_mantenimiento;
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
  v_ini timestamptz;
begin
  select * into ta from public.tareas_mantenimiento where id = p_tarea;
  if ta.id is null then return null; end if;
  select * into v_ultimo from public.mantenimientos_hechos where tarea_id = ta.id order by hecho_en desc, registrado_en desc limit 1;
  v_base := coalesce(v_ultimo.hecho_en, ta.creado_en);
  v_horas := round(public.horas_marcha_tarea(ta.id, v_base), 1);
  v_dias := extract(epoch from now() - v_base) / 86400;
  if ta.horas_iot then
    select horometro_placa_en into v_ini from public.iot_devices
     where equipo_id = ta.equipo_id and activo and horometro_placa_en is not null and estado = 'operativo_validado';
  end if;
  -- Ritmo de marcha de las últimas 2 semanas (horas por día), para estimar cuándo vence por horas. Con ESP32 instalado
  -- hace menos de 2 semanas, se divide por los días que lleva (al menos 1).
  v_ritmo := case when v_ini is not null and v_ini > now() - interval '14 days'
                  then public.iot_horas_marcha(ta.equipo_id, v_ini) / greatest(1, extract(epoch from now() - v_ini) / 86400)
                  else public.horas_marcha_tarea(ta.id, now() - interval '14 days') / 14 end;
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
    'fuente', case when v_ini is not null then 'esp32' else 'turnos' end,
    'ultimo', case when v_ultimo.id is not null then jsonb_build_object('hecho_en', v_ultimo.hecho_en, 'horas_marcha', v_ultimo.horas_marcha) end);
end $function$;

-- Comparación con el sensor en el turno: solo dispositivos en servicio durante ese turno.
create or replace function public.marcha_sensor_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', d.equipo_id,
           'marcha_h', round(coalesce(m.marcha_s, 0) / 3600.0, 2),
           'con_senal_h', round(coalesce(m.cobertura, 0) / 60.0, 2),
           'turno_h', round(extract(epoch from (v.fin - v.inicio)) / 3600.0, 2)) order by d.codigo), '[]'::jsonb)
    from public.turnos_planta t
    cross join lateral public.ventana_turno(t.id) v
    join public.equipos_planta q on q.linea_id = t.linea_id
    join public.iot_devices d on d.equipo_id = q.id and d.activo and d.estado = 'operativo_validado'
    left join lateral (select sum(x.marcha_s) as marcha_s, sum(x.cobertura) as cobertura
                         from public.iot_telemetry_minute x
                         join public.iot_puestas_servicio ps on ps.equipo_id = x.equipo_id and x.minuto >= ps.activado_en and x.minuto < coalesce(ps.hasta, 'infinity')
                        where x.equipo_id = d.equipo_id and x.minuto >= v.inicio and x.minuto < v.fin) m on true
   where t.id = p_turno and public.lee_planta()
     and exists (select 1 from public.iot_puestas_servicio ps where ps.equipo_id = q.id
                    and ps.activado_en < v.fin and coalesce(ps.hasta, 'infinity') > v.inicio)
$function$;

-- Controles del cierre: una parada de un dispositivo en pruebas no exige motivo ni bloquea.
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
     -- Gerencia, 23-dic-2026: solo cuentan las paradas medidas con el dispositivo puesto en servicio y validado.
     and public.iot_medicion_oficial(p.equipo_id, p.inicio)
     and coalesce(p.fin, now()) - greatest(p.inicio, v_ini) >= make_interval(mins => v_min_parada)
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                        and e.parada_inicio < coalesce(p.fin, now()) and coalesce(e.parada_fin, now()) > p.inicio);
  v_items := v_items || jsonb_build_object(
    'clave', 'paradas_sensor', 'ok', jsonb_array_length(v_sin_motivo) = 0, 'bloquea', true,
    'texto', case when jsonb_array_length(v_sin_motivo) = 0 then 'Paradas con motivo'
                  when jsonb_array_length(v_sin_motivo) = 1 then '1 parada del sensor sin motivo'
                  else jsonb_array_length(v_sin_motivo) || ' paradas del sensor sin motivo' end,
    'detalle', case when jsonb_array_length(v_sin_motivo) = 0 then
                      case when exists (select 1 from public.iot_puestas_servicio ps join public.equipos_planta q on q.id = ps.equipo_id
                                         where q.linea_id = t.linea_id and ps.activado_en < v_hasta and coalesce(ps.hasta, 'infinity') > v_ini)
                           then 'Sin paradas del sensor pendientes'
                           else 'Sin dispositivos en servicio: las paradas se registran a mano' end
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

  -- 4. IA1: controles del revisor del cierre de turno (vacío con el interruptor apagado).
  v_items := v_items || public.revisor_items_turno(t.id);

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

-- Aviso «sin registrar envasado»: una parada de ensayo no lo calla.
create or replace function public.turnos_alarmas_fuentes(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
                      where q.linea_id = t.linea_id and ip.fin is null
                        and public.iot_medicion_oficial(ip.equipo_id, ip.inicio))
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
  union all
  -- IA1: turno cerrado con diferencias y la nota del revisor, mientras no se apruebe.
  select 'turno_con_diferencias', t.id::text,
         'Turno con diferencias · ' || l.nombre || ' · ' || coalesce(p.nombre, 'turno') || ' ' || to_char(t.fecha, 'DD/MM'),
         left(r.nota, 280),
         null::text, '/produccion/turnos/' || t.id, r.redactada_en, jsonb_build_object('linea_id', t.linea_id)
    from public.revision_turno r
    join public.turnos_planta t on t.id = r.turno_id
    join public.lineas_planta l on l.id = t.linea_id
    left join public.turnos_plantilla p on p.id = t.turno_id
   where r.estado = 'hecha' and t.estado = 'cerrado' and r.redactada_en > now() - interval '15 days'
$function$;

-- Revisor del cierre: compara solo contra dispositivos en servicio.
create or replace function public.revisor_items_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  d jsonb;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_ventana numeric;
  v_items jsonb := '[]'::jsonb;
  v_mot jsonb;
  v_margen int := public.config_entero('revisor_horas_min', 15);
  v_aviso int := public.config_entero('parada_sensor_aviso_min', 5);
  v_exige int := public.config_entero('parada_sensor_min', 10);
  q record;
  v_marcha numeric;
  v_datos numeric;
  v_dif numeric;
  v_clave text;
  v_cortas jsonb;
  v_hecho boolean;
begin
  if not public.control_activo('revisor_turno') then return '[]'::jsonb; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return '[]'::jsonb; end if;
  v_mot := coalesce((select r.motivos from public.revision_turno r where r.turno_id = t.id), '{}'::jsonb);
  -- La misma duración que usan las horas del turno: desde la apertura (o la marcha anotada) hasta el cierre.
  d := public.duracion_turno_interna(t.id);
  v_desde := (d ->> 'desde')::timestamptz;
  v_hasta := least(coalesce((d ->> 'hasta')::timestamptz, now()), now());
  v_ventana := greatest(floor(extract(epoch from v_hasta - v_desde) / 60), 0);

  -- a) Horas anotadas frente a la marcha del ESP32 (solo equipos con ESP32 y con horas anotadas).
  for q in
    select e.id, e.nombre, h.horas
      from public.equipos_planta e
      join public.horas_efectivas_turno h on h.turno_id = t.id and h.equipo_id = e.id
     where e.linea_id = t.linea_id and e.activo
       and exists (select 1 from public.iot_puestas_servicio ps where ps.equipo_id = e.id
                      and ps.activado_en < v_hasta and coalesce(ps.hasta, 'infinity') > v_desde)
     order by e.nombre
  loop
    select count(*) filter (where m.muestras_marcha * 2 > m.muestras), count(*)
      into v_marcha, v_datos
      from public.iot_telemetry_minute m
      join public.iot_puestas_servicio ps on ps.equipo_id = m.equipo_id and m.minuto >= ps.activado_en and m.minuto < coalesce(ps.hasta, 'infinity')
     where m.equipo_id = q.id and m.minuto >= v_desde and m.minuto < v_hasta;
    v_clave := 'revisor_horas_' || q.id;
    if v_ventana = 0 or v_datos < v_ventana * 0.8 then
      v_items := v_items || jsonb_build_object(
        'clave', v_clave, 'ok', true, 'bloquea', false,
        'texto', 'Horas de ' || q.nombre || ': el ESP32 no tiene datos suficientes',
        'detalle', 'Envió ' || v_datos::int || ' de ' || v_ventana::int || ' minutos del turno; no se compara.',
        'revisor', jsonb_build_object('tipo', 'horas', 'equipo', q.nombre, 'anotadas_h', q.horas, 'sin_datos', true));
      continue;
    end if;
    v_dif := round(q.horas * 60 - v_marcha);
    v_hecho := v_mot ? v_clave;
    v_items := v_items || jsonb_build_object(
      'clave', v_clave,
      'ok', abs(v_dif) < v_margen or v_hecho,
      'bloquea', abs(v_dif) >= v_margen,
      'texto', case when abs(v_dif) < v_margen then 'Horas de ' || q.nombre || ' coinciden con el ESP32'
                    else 'Horas de ' || q.nombre || ': ' || abs(v_dif)::int || ' min ' ||
                         case when v_dif > 0 then 'más' else 'menos' end || ' que el ESP32' end,
      'detalle', 'Anotadas ' || replace(to_char(q.horas, 'FM990D00'), '.', ',') || ' h · ESP32 '
                 || replace(to_char(v_marcha / 60.0, 'FM990D00'), '.', ',') || ' h'
                 || case when abs(v_dif) < v_margen then ''
                         when v_hecho then ' · motivo: ' || (v_mot -> v_clave ->> 'texto')
                         else ' · escriba el motivo para poder cerrar' end,
      'revisor', jsonb_build_object('tipo', 'horas', 'equipo', q.nombre, 'anotadas_h', q.horas,
                                    'esp32_h', round(v_marcha / 60.0, 2), 'diferencia_min', v_dif,
                                    'margen_min', v_margen, 'motivo', v_mot -> v_clave ->> 'texto'));
  end loop;

  -- b) Paradas cortas del sensor (de 5 a 10 min) sin parada registrada: solo aviso.
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo', q2.nombre,
           'desde', to_char(greatest(p.inicio, v_desde) at time zone 'America/La_Paz', 'HH24:MI'),
           'hasta', to_char(least(p.fin, v_hasta) at time zone 'America/La_Paz', 'HH24:MI'),
           'minutos', floor(extract(epoch from least(p.fin, v_hasta) - greatest(p.inicio, v_desde)) / 60)::int)
           order by p.inicio), '[]'::jsonb)
    into v_cortas
    from public.iot_paradas p
    join public.equipos_planta q2 on q2.id = p.equipo_id and q2.linea_id = t.linea_id
   where p.fin is not null and public.iot_medicion_oficial(p.equipo_id, p.inicio) and p.inicio < v_hasta and p.fin > v_desde
     and least(p.fin, v_hasta) - greatest(p.inicio, v_desde) >= make_interval(mins => v_aviso)
     and least(p.fin, v_hasta) - greatest(p.inicio, v_desde) < make_interval(mins => v_exige)
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
                        and e.parada_inicio < p.fin and coalesce(e.parada_fin, now()) > p.inicio);
  if jsonb_array_length(v_cortas) > 0 then
    v_items := v_items || jsonb_build_object(
      'clave', 'revisor_paradas_cortas', 'ok', false, 'bloquea', false,
      'texto', case when jsonb_array_length(v_cortas) = 1 then '1 parada corta del sensor sin registrar'
                    else jsonb_array_length(v_cortas) || ' paradas cortas del sensor sin registrar' end,
      'detalle', (select string_agg(x ->> 'equipo' || ' ' || (x ->> 'desde') || ' a ' || (x ->> 'hasta')
                                    || ' (' || (x ->> 'minutos') || ' min)', ' · ')
                    from jsonb_array_elements(v_cortas) x)
                 || ' · de ' || v_aviso || ' a ' || v_exige || ' min solo se avisa; regístrela si fue una parada real',
      'revisor', jsonb_build_object('tipo', 'paradas_cortas', 'paradas', v_cortas));
  end if;

  return v_items;
end $function$;

-- Avisos al personal: un dispositivo en pruebas no genera alarma de falla de motor.
create or replace function public.iot_alarmas_fuentes(p_todas boolean DEFAULT false)
 RETURNS TABLE(tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamp with time zone, datos jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- El ESP32 marca falla de motor hace 2 minutos o más (cada falla nueva es otra alarma; se cierra al salir de falla).
  select 'falla_motor', s.equipo_id::text || ':' || floor(extract(epoch from s.estado_desde))::bigint::text,
         'Falla de motor · ' || q.nombre,
         'Desde las ' || to_char(s.estado_desde at time zone 'America/La_Paz', 'HH24:MI') || ' · ESP32 ' || d.codigo,
         null::text,
         '/produccion/centro-control' || coalesce('/extrusora/' || substring(q.nombre from '(\d+)\s*$'), ''),
         s.estado_desde, jsonb_build_object('equipo_id', q.id)
    from public.iot_latest_state s
    join public.iot_devices d on d.id = s.device_id and d.activo and d.estado = 'operativo_validado'
    join public.equipos_planta q on q.id = s.equipo_id
   where s.state = 'FAULT' and s.estado_desde <= now() - interval '2 minutes'
  union all
  -- Mantenimiento con horas del ESP32: falta el 10 % del intervalo o menos (lo vencido ya avisa como vencido).
  select 'mantenimiento_proximo', ta.id::text || ':' || (x.e ->> 'desde'),
         'Mantenimiento por vencer · ' || eq.nombre,
         ta.nombre || ' · ' || to_char(greatest(ta.cada_horas - (x.e ->> 'horas')::numeric, 0), 'FM999G990') || ' h de '
           || to_char(ta.cada_horas, 'FM999G990') || ' por hacer',
         null::text, '/produccion/mantenimiento?tarea=' || ta.id, (x.e ->> 'desde')::timestamptz, '{}'::jsonb
    from public.tareas_mantenimiento ta
    join public.equipos_planta eq on eq.id = ta.equipo_id
    cross join lateral (select public.estado_tarea_mantenimiento(ta.id) as e) x
   where p_todas and ta.activo and ta.horas_iot and ta.cada_horas is not null
     and x.e ->> 'estado' <> 'vencida' and (x.e ->> 'horas')::numeric >= ta.cada_horas * 0.9
$function$;

-- Centro de control: informa el estado del dispositivo para rotular la lectura.
create or replace function public.iot_centro_control()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', q.id, 'nombre', q.nombre, 'potencia_kw', q.potencia_kw, 'capacidad_kg_h', q.capacidad_kg_h,
           'dispositivo', d.codigo, 'estado_dispositivo', d.estado, 'firmware', d.firmware, 'ultimo_contacto', d.ultimo_contacto,
           'captured_at', s.captured_at, 'received_at', s.received_at, 'state', s.state, 'estado_desde', s.estado_desde,
           'edad_s', case when s.received_at is not null then floor(extract(epoch from now() - s.received_at)) end,
           'horas_total', round(s.run_seconds_total / 3600.0, 2),
           'marcha_hoy_s', h.marcha_s,
           'horas_hoy', coalesce(round(h.marcha_s / 3600.0, 2),
                          (select round(sum(mi.muestras_marcha) * 5 / 3600.0, 2)
                             from public.iot_telemetry_minute mi
                            where mi.equipo_id = q.id
                              and mi.minuto >= (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz'))),
           'corriente_a', s.motor_current_a, 'tension_v', s.motor_voltage_v, 'potencia_actual_kw', s.motor_power_kw,
           'fp', s.motor_pf, 'temperatura_c', s.extruder_temp_c, 'variador_hz', s.feeder_hz,
           'horometro_placa_h', d.horometro_placa_h, 'horas_motor', public.iot_horas_motor(q.id),
           'mantenimiento', public.iot_mantenimiento_equipo(q.id)
         ) order by q.nombre), '[]'::jsonb)
    from public.iot_devices d
    join public.equipos_planta q on q.id = d.equipo_id
    left join public.iot_latest_state s on s.equipo_id = q.id
    -- Marcha de hoy: suma de los avances del horómetro entre muestras seguidas. Un retroceso (el ESP32 se reinició o
    -- se recargó) no resta, y ningún avance puede ser mayor que el tiempo entre las dos muestras (+10 s de margen).
    left join lateral (
      select sum(least(greatest(x.dh, 0), greatest(x.dt, 0) + 10))::bigint as marcha_s
        from (select r.run_seconds_total - lag(r.run_seconds_total) over w as dh,
                     extract(epoch from r.captured_at - lag(r.captured_at) over w) as dt
                from public.iot_telemetry_raw r
               where r.equipo_id = q.id and r.run_seconds_total is not null
                 and r.captured_at >= (date_trunc('day', now() at time zone 'America/La_Paz') at time zone 'America/La_Paz')
              window w as (order by r.captured_at, r.id)) x
       where x.dh is not null
    ) h on true
   where d.activo
$function$;

-- Desactivar un dispositivo en servicio lo saca de servicio.
create or replace function public.iot_activar_dispositivo(p_id uuid, p_activo boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
begin
  if not public.es_administrador() then raise exception 'Solo el administrador activa o desactiva dispositivos.'; end if;
  if p_activo and exists (select 1 from public.iot_devices x join public.iot_devices d on d.id = p_id
                           where x.equipo_id = d.equipo_id and x.activo and x.id <> d.id) then
    raise exception 'Ese equipo ya tiene otro dispositivo activo.';
  end if;
  -- Apagar un dispositivo en servicio cierra su puesta en servicio: al volver hay que validarlo otra vez.
  if not coalesce(p_activo, false) and exists (select 1 from public.iot_devices where id = p_id and estado = 'operativo_validado') then
    perform public.iot_cambiar_estado(p_id, 'fuera_servicio', jsonb_build_object('motivo', 'Dispositivo desactivado.'));
  end if;
  update public.iot_devices set activo = coalesce(p_activo, false) where id = p_id;
  if not found then raise exception 'El dispositivo no existe.'; end if;
end $function$;

-- Horas por máquina del turno: incluye arranque, parada y responsable del registro manual.
create or replace function public.horas_equipos_turno(p_turno uuid)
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
  v_excep boolean := public.turno_sin_horas_historicas(p_turno);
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
           m.arranque, m.parada, m.registrado_en, (select u.nombre from public.usuarios u where u.id = m.registrado_por) as registro,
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
           'arranque', c.arranque, 'parada', c.parada, 'registrado_por', c.registro, 'registrado_en', c.registrado_en,
           -- Horas efectivas anotadas en el turno (a mano o, más adelante, por el horómetro automático) mandan.
           'fuente', case when v_excep then 'desconocido' when c.efectivas_h is not null then case when c.efectivas_origen = 'horometro' then 'horometro' else 'manual' end
                          when c.horometro_h is not null then 'horometro' else 'horario' end,
           'marcha_h', case when c.efectivas_h is not null then c.efectivas_h
                            when c.horometro_h is not null then least(c.horometro_h, v_turno_h) else c.horario_h end,
           'diferencia_min', case when c.horometro_h is not null then round((c.horometro_h - c.horario_h) * 60) end)
         order by c.nombre), '[]')
    into v_eq from calc c;

  return jsonb_build_object('desde', v_ini, 'hasta', v_fin, 'inicio_horario', v_ini_horario, 'turno_h', v_turno_h,
                            'origen', d -> 'origen', 'equipos', v_eq);
end $function$;

-- Registro manual por máquina: hora de arranque y de parada, y tiempo efectivo. Sin las horas escritas, se calcula
-- con arranque y parada menos las paradas registradas de esa máquina. Nunca supone un dato que falta.
create or replace function public.fijar_horas_efectivas_turno(p_turno uuid, p_horas jsonb)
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

revoke all on function public.iot_medicion_oficial(uuid, timestamptz), public.iot_autoriza_servicio(),
  public.iot_cambiar_estado(uuid, text, jsonb), public.hora_en_turno(jsonb, text, text) from public, anon;
grant execute on function public.iot_medicion_oficial(uuid, timestamptz), public.iot_autoriza_servicio(),
  public.iot_cambiar_estado(uuid, text, jsonb), public.hora_en_turno(jsonb, text, text) to authenticated;
