-- Reversión de 20280319000100_iot_mantenimiento_horometro: quitan las alarmas de falla de motor y de mantenimiento por
-- vencer (con sus avisos), vuelven alarmas_fuentes (20280102000100), estado_tarea_mantenimiento y registrar_mantenimiento
-- (20270502000100), iot_resumir_minutos_equipo e iot_centro_control (20280318000100), y se quitan las columnas nuevas.
-- Las tareas de engrase y aceite y los servicios anotados quedan, y vuelven a contar horas por los turnos.
delete from public.alarma_eventos where alarma_id in (select id from public.alarmas where tipo in ('falla_motor', 'mantenimiento_proximo'));
delete from public.alarmas where tipo in ('falla_motor', 'mantenimiento_proximo');
delete from public.alarma_tipos where tipo in ('falla_motor', 'mantenimiento_proximo');

create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $$
  -- Las de siempre, menos «sin contacto» y «fuera de ruta» de camiones detenidos en un bloqueo registrado,
  -- y menos la diferencia de estiba de la base (abajo va la que cuenta solo diferencias distintas de cero).
  select f.* from public.alarmas_fuentes_base(p_todas) f
   where not (f.tipo in ('sin_contacto', 'sin_contacto_aviso', 'desvio_ruta')
              and exists (select 1 from public.asignaciones a where a.id::text = f.ref_id and a.bloqueo_id is not null))
     and f.tipo <> 'estiba_diferencias'
  union all
  -- El chofer avisó un bloqueo (Avisar demora → Bloqueo de ruta) y despacho todavía no lo confirmó.
  select 'bloqueo_reportado', a.id::text,
         'El chofer avisó un bloqueo · ' || coalesce(v.placa, 'camión'),
         concat_ws(' · ', c.nombre, m.codigo, cl.razon_social),
         null::text, '/misiones/bloqueos?camion=' || a.id, a.demora_desde, '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
    left join public.conductores c on c.id = a.conductor_id
    left join public.clientes cl on cl.id = m.cliente_id
   where a.demora_motivo = 'bloqueo' and a.demora_hasta > now() and a.bloqueo_id is null
     and a.etapa in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera')
  union all
  -- Bloqueo abierto hace más de 24 horas: aviso a gerencia.
  select 'bloqueo_largo', b.id::text,
         'Bloqueo de ruta hace ' || floor(extract(epoch from now() - b.inicio) / 3600)::int || ' h · ' || b.lugar,
         concat_ws(' · ', case b.causa when 'social' then 'Bloqueo social' when 'clima' then 'Clima o camino cerrado'
                                       when 'frontera' then 'Frontera o aduana cerrada' else 'Otra causa' end,
                   (select count(*) from public.bloqueo_camiones bc where bc.bloqueo_id = b.id and bc.hasta is null) || ' camiones detenidos'),
         null::text, '/misiones/bloqueos', b.inicio,
         jsonb_build_object('horas', floor(extract(epoch from now() - b.inicio) / 3600)::int)
    from public.bloqueos b
   where b.fin is null
     and b.inicio < now() - make_interval(hours => public.config_entero('bloqueo_aviso_gerencia_h', 24))
  union all
  -- C0 · Pasaron 9 días sin guardar una semana nueva de la SUNAT (lo que no se guarda se pierde).
  select 'mercado_crudo_atrasado', coalesce(x.semana, 'sin_crudos'),
         'Semanas de la SUNAT sin guardar hace ' || floor(extract(epoch from now() - x.desde) / 86400)::int || ' días',
         case when x.semana is null then 'Todavía no se guardó ninguna semana.'
              else 'La última semana guardada es la del ' || substr(x.semana, 1, 2) || ' al ' || substr(x.semana, 3, 2) || '/'
                   || substr(x.semana, 5, 2) || '/20' || substr(x.semana, 7, 2) || '.' end
           || ' La SUNAT solo publica unas 8 semanas: revise la lectura de Aduanet.',
         null::text, '/precios/mercado', x.desde + interval '9 days',
         jsonb_build_object('semana', x.semana)
    from public.mercado_crudo_atraso() x
   where p_todas and x.atrasado
  union all
  -- C0 · El crudo de un archivo falló demasiadas veces: la función ya no lo reintenta sola.
  select 'mercado_crudo_fallido', f.archivo,
         'Crudo de la SUNAT que no se pudo guardar · ' || f.archivo,
         'Falló ' || f.fallos || ' veces y ya no se reintenta solo. Último error: ' || coalesce(f.ultimo_error, 'sin detalle')
           || ' · La SUNAT lo deja publicado unas 8 semanas. Para reintentar: select public.mercado_crudo_reintentar('''
           || f.archivo || ''');',
         null::text, '/precios/mercado', f.ultimo_intento,
         jsonb_build_object('semana', f.semana, 'fallos', f.fallos)
    from public.mercado_crudo_fallos f
   where p_todas
     and f.fallos >= public.config_entero('mercado_crudo_max_fallos', 3)
     and not exists (select 1 from public.mercado_crudos c where c.fuente = f.fuente and lower(c.archivo) = f.archivo)
     and public.mercado_semana_orden(f.semana) >= to_char((now() at time zone 'America/La_Paz') - interval '70 days', 'YYMMDD')
  union all
  -- I3: camiones de una semana de estiba ya cerrada que cambiaron después y SÍ cambian el pago.
  select 'estiba_diferencias', le.cuadrilla_id || ':' || le.semana,
         'Diferencia de estiba · ' || c.nombre,
         'Semana del ' || to_char(le.semana, 'DD/MM') || ' · ' || count(*)
           || case when count(*) = 1 then ' camión con diferencia' else ' camiones con diferencia' end,
         null::text, '/almacen/estiba', (le.semana + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from public.lineas_estiba le
    join public.cuadrillas c on c.id = le.cuadrilla_id
   where p_todas and le.revisar and public.diferencia_linea_estiba(le.id) <> 0
   group by le.cuadrilla_id, le.semana, c.nombre
  union all
  -- C1: semana terminada (lunes a domingo) con cuadrillas externas que cargaron y no se cerró ni se pagó.
  select 'estiba_semana_sin_cerrar', s.semana::text,
         'Estiba sin cerrar · semana del ' || to_char(s.semana, 'DD/MM'),
         string_agg(distinct s.nombre, ', ') || ' · ' || count(distinct s.asig)
           || case when count(distinct s.asig) = 1 then ' camión' else ' camiones' end,
         null::text, '/almacen/estiba?semana=' || s.semana, ((s.semana + 7) + time '00:00') at time zone 'America/La_Paz', '{}'::jsonb
    from (
      select public.semana_estiba(a.fin_carga) as semana, c.id as cua, c.nombre, a.id as asig, public.fecha_estiba(a.fin_carga) as dia
        from public.asignaciones a
        cross join lateral (values (a.cuadrilla_id), (a.cuadrilla_relevo_id)) x(cua)
        join public.cuadrillas c on c.id = x.cua
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.semana + 7 <= public.fecha_estiba(now())
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s.semana and l.cuadrilla_id = s.cua)
     and not exists (select 1 from public.pagos_estiba pg where pg.semana = s.semana and pg.cuadrilla_id = s.cua and pg.anulado_en is null)
   group by s.semana
  union all
  -- C1: camiones con la carga cerrada y sin cuadrilla de estiba (una alarma por semana).
  select 'estiba_sin_cuadrilla', public.semana_estiba(a.fin_carga)::text,
         'Camiones sin cuadrilla de estiba · semana del ' || to_char(public.semana_estiba(a.fin_carga), 'DD/MM'),
         count(*) || case when count(*) = 1 then ' camión: ' else ' camiones: ' end
           || string_agg(coalesce(v.placa, m.codigo), ', ' order by a.fin_carga),
         null::text, '/almacen/estiba?semana=' || public.semana_estiba(a.fin_carga), min(a.fin_carga), '{}'::jsonb
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.vehiculos v on v.id = a.vehiculo_id
   where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
     and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null
   group by public.semana_estiba(a.fin_carga)
  union all
  -- I5: presentación cargada por una cuadrilla externa sin tarifa para ese día (el monto saldría en cero).
  select 'estiba_sin_tarifa', s.presentacion,
         'Falta la tarifa de estiba · ' || case s.presentacion when 'saco_50' then 'saco de 50 kg' when 'saco_40' then 'saco de 40 kg'
                                                              when 'big_bag_1200' then 'big bag' when 'granel' then 'granel'
                                                              else s.presentacion end,
         count(distinct s.asig) || case when count(distinct s.asig) = 1 then ' camión cargado' else ' camiones cargados' end
           || ' desde el ' || to_char(min(s.dia), 'DD/MM') || ' sin tarifa',
         null::text, '/almacen/estiba?vista=tarifas', min(s.fin_carga), '{}'::jsonb
    from (
      select a.id as asig, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia, x.cuadrilla_id as cua, x.presentacion, x.cantidad
        from public.asignaciones a
        cross join lateral public.reparto_estiba(a.id) x
       where a.fin_carga is not null and a.fin_carga > now() - interval '120 days'
         and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
    ) s
   where s.cua is not null and s.cantidad > 0
     and public.tipo_cuadrilla_en(s.cua, s.dia) <> 'planta'
     and public.tarifa_estiba_en(s.presentacion, null, s.dia) is null
     and not exists (select 1 from public.liquidaciones_estiba l where l.semana = public.semana_estiba(s.fin_carga) and l.cuadrilla_id = s.cua)
   group by s.presentacion
  union all
  -- K3 · Cobranzas: anticipados despachados sin pago, cuotas que vencen en 48 h y cuotas sin fecha con carga despachada.
  select k.* from public.cxc_alarmas_fuentes() k
$$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;
drop function if exists public.iot_alarmas_fuentes(boolean);

-- Mantenimiento como en 20270502000100.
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
revoke execute on function public.estado_tarea_mantenimiento(uuid) from public, anon, authenticated;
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
revoke execute on function public.registrar_mantenimiento(uuid, jsonb) from public, anon;
grant execute on function public.registrar_mantenimiento(uuid, jsonb) to authenticated;

-- IoT como en 20280318000100.
-- 1. Resumen por minuto de un equipo ----------------------------------------------------------------------------------
create or replace function public.iot_resumir_minutos_equipo(p_equipo uuid, p_desde timestamptz, p_hasta timestamptz)
returns integer language plpgsql security definer
set search_path = public, pg_temp as $$
declare
  n integer;
begin
  if p_equipo is null or p_desde is null then return 0; end if;
  with res as (
    select date_trunc('minute', r.captured_at) as minuto,
           count(*)::int as muestras,
           count(*) filter (where r.state = 'RUNNING')::int as marcha,
           count(*) filter (where r.state = 'FAULT')::int as falla,
           min(r.run_seconds_total) as h_min, max(r.run_seconds_total) as h_max,
           avg(r.motor_current_a) as c_prom, min(r.motor_current_a) as c_min, max(r.motor_current_a) as c_max,
           avg(r.motor_power_kw) as p_prom, min(r.motor_power_kw) as p_min, max(r.motor_power_kw) as p_max,
           avg(r.extruder_temp_c) as t_prom, min(r.extruder_temp_c) as t_min, max(r.extruder_temp_c) as t_max,
           avg(r.feeder_hz) as hz
      from public.iot_telemetry_raw r
     where r.equipo_id = p_equipo
       and r.captured_at >= date_trunc('minute', p_desde)
       and r.captured_at < date_trunc('minute', coalesce(p_hasta, p_desde)) + interval '1 minute'
     group by 1
  )
  insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura,
    horometro_s_min, horometro_s_max, corriente_prom, corriente_min, corriente_max, potencia_prom, potencia_min, potencia_max,
    temperatura_prom, temperatura_min, temperatura_max, hz_prom)
  select p_equipo, minuto, muestras, marcha, falla, least(1, round(muestras / 12.0, 3)), h_min, h_max,
         round(c_prom, 2), c_min, c_max, round(p_prom, 2), p_min, p_max, round(t_prom, 1), t_min, t_max, round(hz, 2)
    from res
  on conflict (equipo_id, minuto) do update set
    muestras = excluded.muestras, muestras_marcha = excluded.muestras_marcha, muestras_falla = excluded.muestras_falla,
    cobertura = excluded.cobertura, horometro_s_min = excluded.horometro_s_min, horometro_s_max = excluded.horometro_s_max,
    corriente_prom = excluded.corriente_prom, corriente_min = excluded.corriente_min, corriente_max = excluded.corriente_max,
    potencia_prom = excluded.potencia_prom, potencia_min = excluded.potencia_min, potencia_max = excluded.potencia_max,
    temperatura_prom = excluded.temperatura_prom, temperatura_min = excluded.temperatura_min,
    temperatura_max = excluded.temperatura_max, hz_prom = excluded.hz_prom;
  get diagnostics n = row_count;
  return n;
end $$;
revoke execute on function public.iot_resumir_minutos_equipo(uuid, timestamptz, timestamptz) from public, anon, authenticated;

-- Corre con los permisos de quien llama (RLS): sin permiso de planta no devuelve nada.
create or replace function public.iot_centro_control()
returns jsonb language sql stable
set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'equipo_id', q.id, 'nombre', q.nombre, 'potencia_kw', q.potencia_kw, 'capacidad_kg_h', q.capacidad_kg_h,
           'dispositivo', d.codigo, 'firmware', d.firmware, 'ultimo_contacto', d.ultimo_contacto,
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
           'fp', s.motor_pf, 'temperatura_c', s.extruder_temp_c, 'variador_hz', s.feeder_hz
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
$$;
revoke execute on function public.iot_centro_control() from public, anon;
grant execute on function public.iot_centro_control() to authenticated;

drop function if exists public.iot_mantenimiento_equipo(uuid);
drop function if exists public.iot_datos_motor(uuid, jsonb);
drop function if exists public.horas_marcha_tarea(uuid, timestamptz, timestamptz);
drop function if exists public.iot_horas_motor(uuid);
drop function if exists public.iot_horas_marcha(uuid, timestamptz, timestamptz);
alter table public.tareas_mantenimiento drop column if exists horas_iot;
revoke select (horometro_placa_h, horometro_placa_en, ultimo_engrase, ultimo_aceite, datos_motor_en) on public.iot_devices from authenticated;
alter table public.iot_devices
  drop column if exists horometro_placa_h, drop column if exists horometro_placa_en, drop column if exists ultimo_engrase,
  drop column if exists ultimo_aceite, drop column if exists datos_motor_por, drop column if exists datos_motor_en;
alter table public.iot_telemetry_minute drop column if exists marcha_s;
