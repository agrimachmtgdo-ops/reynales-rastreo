-- J2b (jefe de turno, 19-dic-2026): cerrar el turno con controles.
--  · El turno no se cierra sin el equipo anotado (si la línea tiene equipos) ni con paradas del sensor sin motivo
--    (una parada del ESP32 de 10 min o más que no tiene una parada registrada que la cubra).
--  · Cierre tardío: se puede cerrar igual, pero pasados 30 min del fin queda marcado (turnos_planta.cierre_tardio).
--  · Envasado en tramos de 2 h (para la pantalla) y aviso a producción si pasan 2 h 30 sin registrar envasado con la
--    línea en marcha (alarma «envasado_sin_registro»; se cierra sola al registrar o al anotar una parada).
-- Plazos en configuracion: cierre_tardio_min (30), envasado_sin_registro_min (150), parada_sensor_min (10).
-- Requiere 20280403000100 (turno_personal). Reversión: supabase/revertir/20280404000100_turno_controles_j2b.sql

alter table public.turnos_planta add column if not exists cierre_tardio boolean not null default false;
comment on column public.turnos_planta.cierre_tardio is
  'J2b: se cerró pasados cierre_tardio_min (30) minutos de la hora de fin. No bloquea; lo ve el supervisor al aprobar.';

-- Inicio y fin del turno (fecha + horario; el fin pasa al día siguiente si cruza la medianoche).
create or replace function public.ventana_turno(p_turno uuid)
returns table (inicio timestamptz, fin timestamptz)
language sql stable security definer set search_path = public as $$
  select (t.fecha + h.ini) at time zone 'America/La_Paz',
         (t.fecha + h.fin) at time zone 'America/La_Paz' + case when h.fin <= h.ini then interval '1 day' else interval '0' end
    from public.turnos_planta t
    join public.turnos_plantilla p on p.id = t.turno_id
   cross join lateral (select coalesce(t.hora_inicio, p.hora_inicio) as ini, coalesce(t.hora_fin, p.hora_fin) as fin) h
   where t.id = p_turno
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Controles del cierre: tramos de 2 h, lista «Antes de cerrar» y si el cierre ya sería tardío.
-- items: [{clave, ok, bloquea, texto, detalle}] · bloquea = true impide cerrar mientras ok = false.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.controles_cierre_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- cerrar_turno: igual que antes (20280305000100) + controles J2b que bloquean + marca de cierre tardío.
-- ---------------------------------------------------------------------------------------------------------------
create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                               p_uid uuid default null, p_en_proceso jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  t public.turnos_planta;
  v_pin jsonb;
  v_asiento jsonb;
  v_falta jsonb;
  v_ctrl jsonb;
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
  -- Plan de datos reales (16-dic): horas efectivas de cada extrusora y peso real de cada aditivo antes de firmar.
  v_falta := public.faltantes_cierre_turno(t.id);
  if jsonb_array_length(v_falta -> 'horas') > 0 then
    raise exception 'Falta anotar las horas efectivas de %.',
      (select string_agg(x ->> 'nombre', ', ') from jsonb_array_elements(v_falta -> 'horas') x);
  end if;
  if jsonb_array_length(v_falta -> 'aditivos') > 0 then
    raise exception 'Falta el peso real de %. Regístrelo con «+ Agregar aditivo» antes de cerrar.',
      (select string_agg(format('%s (%s)', x ->> 'producto', x ->> 'codigo'), ', ') from jsonb_array_elements(v_falta -> 'aditivos') x);
  end if;
  -- J2b: equipo anotado y paradas del sensor con motivo.
  v_ctrl := public.controles_cierre_turno(t.id);
  if jsonb_array_length(v_ctrl -> 'bloqueos') > 0 then
    raise exception 'No se puede cerrar todavía: %.',
      (select string_agg(x #>> '{}', '; ') from jsonb_array_elements(v_ctrl -> 'bloqueos') x);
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
         cierre_uid = p_uid,
         cierre_tardio = coalesce((v_ctrl ->> 'tardio')::boolean, false)
   where id = t.id;
  -- E3b: harina integral (línea estimada): la producción entra al silo y la materia prima baja por receta.
  v_asiento := public.asentar_estimado_turno(t.id);
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id, 'cierre_tardio', coalesce((v_ctrl ->> 'tardio')::boolean, false))
         || case when (v_asiento ->> 'aplica')::boolean then jsonb_build_object('asiento', v_asiento) else '{}'::jsonb end;
end $$;

-- ---------------------------------------------------------------------------------------------------------------
-- Aviso: turno abierto de una línea que registra envasado, 2 h 30 sin registrar con la línea en marcha.
-- ---------------------------------------------------------------------------------------------------------------
insert into public.alarma_tipos (tipo, nombre, nivel, area, perfiles, cierre, plazo_min, rapida, orden) values
  ('envasado_sin_registro', 'Turno sin registrar envasado', 'decidir', 'produccion', '{produccion,gerencia}', 'origen', null, true, 40)
on conflict (tipo) do nothing;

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
     -- Con una parada abierta (registrada o del sensor) la línea no está en marcha: no avisa.
     and not exists (select 1 from public.eventos_turno e where e.turno_id = t.id and e.tipo = 'parada'
                        and e.anulado_en is null and e.parada_fin is null)
     and not exists (select 1 from public.iot_paradas ip join public.equipos_planta q on q.id = ip.equipo_id
                      where q.linea_id = t.linea_id and ip.fin is null)
$$;

-- alarmas_fuentes: igual que en 20280322000100 + las de turnos de planta.
create or replace function public.alarmas_fuentes(p_todas boolean default false)
returns table (tipo text, ref_id text, titulo text, detalle text, quien text, enlace text, desde timestamptz, datos jsonb)
language sql stable security definer
set search_path = public as $fn$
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
  union all
  -- IoT: falla de motor de una extrusora y mantenimiento por vencer con horas del ESP32.
  select i.* from public.iot_alarmas_fuentes(p_todas) i
  union all
  -- Camión sin registro en planta: sin llegada tras la presentación, carga sin cerrar y revisión de las 20:00.
  select d.* from public.despacho_alarmas_fuentes(p_todas) d
  union all
  -- J2b · Turnos de planta: 2 h 30 sin registrar envasado con la línea en marcha.
  select tp.* from public.turnos_alarmas_fuentes(p_todas) tp
$fn$;
revoke all on function public.alarmas_fuentes(boolean) from public, anon, authenticated;

revoke all on function public.ventana_turno(uuid), public.turnos_alarmas_fuentes(boolean) from public, anon, authenticated;
revoke execute on function public.controles_cierre_turno(uuid) from public, anon;
grant execute on function public.controles_cierre_turno(uuid) to authenticated;
revoke execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) from public, anon;
grant execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) to authenticated;
