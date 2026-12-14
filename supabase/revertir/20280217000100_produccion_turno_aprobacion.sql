-- Revierte 20280217000100_produccion_turno_aprobacion (revisión y aprobación del turno, encargo B).
-- Vuelven alertas_turno, aprobar_turno, oee_turnos y datos_costo_turnos como estaban (OEE desde la primera
-- parada, horas efectivas = programadas − paradas). Se borran los cuatro interruptores con su historial.
-- Los turnos ya aprobados no cambian.
drop trigger if exists turnos_planta_sin_alertas_rojas on public.turnos_planta;
drop function if exists public.turnos_planta_sin_alertas_rojas();

CREATE OR REPLACE FUNCTION public.alertas_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  v_alertas jsonb := '[]';
  v_pide boolean := false;
  v_horas numeric;
  v_min numeric := public.control_valor('turno_duracion_min_h', 4);
  v_max numeric := public.control_valor('turno_duracion_max_h', 14);
  v_margen numeric := public.control_valor('turno_capacidad_margen_pct', 10);
  v_tardio numeric := public.control_valor('eventos_hora_real', 120);
  v_hi time; v_hf time;
  v_horas_turno numeric;
  v_consumo numeric;
  v_tope numeric;
  v_tardios integer;
begin
  if not (public.opera_planta() or public.es_personal()) then
    raise exception 'Sin permiso para ver las alertas del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;

  -- Duración real (no aplica a un turno cargado tarde, que se abre y cierra de una vez).
  if t.cerrado_en is not null and not coalesce(t.registro_tardio, false) then
    v_horas := round(extract(epoch from (t.cerrado_en - t.abierto_en)) / 3600.0, 2);
    if v_horas < v_min or v_horas > v_max then
      v_alertas := v_alertas || jsonb_build_object('clave', case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end,
        'texto', 'El turno duró ' || replace(to_char(v_horas, 'FM990.0'), '.', ',') || ' h (' ||
                 case when v_horas < v_min then 'mínimo ' || replace(to_char(v_min, 'FM990.##'), '.', ',')
                      else 'máximo ' || replace(to_char(v_max, 'FM990.##'), '.', ',') end || ' h)');
      v_pide := v_pide or public.control_activo(case when v_horas < v_min then 'turno_duracion_min_h' else 'turno_duracion_max_h' end);
    end if;
  end if;

  -- Consumo de soya ≤ capacidad × horas del turno × (1 + margen).
  select coalesce(t.hora_inicio, p.hora_inicio), coalesce(t.hora_fin, p.hora_fin) into v_hi, v_hf
    from public.turnos_plantilla p where p.id = t.turno_id;
  if v_hi is not null and v_hf is not null then
    v_horas_turno := extract(epoch from (v_hf - v_hi)) / 3600.0;
    if v_horas_turno <= 0 then v_horas_turno := v_horas_turno + 24; end if;
  end if;
  if ln.capacidad_kg_h is not null and ln.capacidad_kg_h > 0 and v_horas_turno is not null then
    select coalesce(sum(kg), 0) into v_consumo from public.eventos_turno
     where turno_id = t.id and tipo = 'consumo' and clase = 'materia_prima' and anulado_en is null;
    v_tope := round(ln.capacidad_kg_h * v_horas_turno * (1 + v_margen / 100.0), 1);
    if v_consumo > v_tope then
      v_alertas := v_alertas || jsonb_build_object('clave', 'turno_capacidad_margen_pct',
        'texto', 'Consumo de soya ' || replace(to_char(v_consumo, 'FM999G999G990'), ',', '.') || ' kg: pasa la capacidad de la línea (' ||
                 replace(to_char(v_tope, 'FM999G999G990'), ',', '.') || ' kg en ' || replace(to_char(v_horas_turno, 'FM990.#'), '.', ',') || ' h con margen)');
      v_pide := v_pide or public.control_activo('turno_capacidad_margen_pct');
    end if;
  end if;

  -- Eventos cargados tarde: más de N minutos después de su hora real, o después del cierre.
  select count(*) into v_tardios from public.eventos_turno e
   where e.turno_id = t.id and e.anulado_en is null and not coalesce(e.asiento_estimado, false)
     and ((e.ocurrido_en is not null and e.registrado_en - e.ocurrido_en > make_interval(mins => v_tardio::integer))
          or (t.cerrado_en is not null and e.registrado_en > t.cerrado_en + interval '5 minutes' and e.cierre_dia_id is null));
  if v_tardios > 0 then
    v_alertas := v_alertas || jsonb_build_object('clave', 'eventos_hora_real',
      'texto', v_tardios || case when v_tardios = 1 then ' registro cargado tarde' else ' registros cargados tarde' end ||
               ' (más de ' || v_tardio::integer || ' min después de la hora real o después del cierre)');
    v_pide := v_pide or public.control_activo('eventos_hora_real');
  end if;

  return jsonb_build_object('alertas', v_alertas, 'pide_motivo', v_pide,
                            'texto', (select string_agg(a ->> 'texto', '; ') from jsonb_array_elements(v_alertas) a));
end $function$

;

CREATE OR REPLACE FUNCTION public.aprobar_turno(p_turno uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  d jsonb;
  r jsonb;
  v_fuera boolean;
  v_rend boolean;
  a jsonb;
  v_alerta boolean;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_propio boolean;
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  -- Turnos · E1: en una línea con cierre del día, los turnos se aprueban juntos con el cierre.
  if public.linea_cierre_dia(t.linea_id, t.fecha) then
    raise exception 'Este turno se aprueba junto con el Cierre del día del %.', to_char(t.fecha, 'DD/MM');
  end if;
  if t.correccion_hasta > now() then
    raise exception 'El turno está en corrección hasta las %: termine la corrección antes de aprobar.',
      to_char(t.correccion_hasta at time zone 'America/La_Paz', 'HH24:MI');
  end if;
  -- T1a: quien registró el turno no lo aprueba, y un turno con «error de datos» no se aprueba.
  -- Turnos · E0: el ADMINISTRADOR sí puede aprobar lo que registró, con motivo (queda en el historial).
  v_propio := public.registro_turno(t.id);
  if v_propio and not v_admin then
    raise exception 'Usted registró este turno: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: con el control encendido, ni el administrador aprueba lo que registró.
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este turno: lo aprueba otra persona.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este turno: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') ->> 'semaforo' = 'error_datos' then
    raise exception 'El balance del turno tiene un error de datos (salió más de lo que entró): corríjalo antes de aprobar.';
  end if;
  d := public.diferencia_turno(t.id);
  v_fuera := (d ->> 'fuera')::boolean;
  if v_fuera and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'La diferencia del turno está fuera de la tolerancia (±% %%): escriba el motivo para aprobar.',
      replace(rtrim(rtrim(to_char((d ->> 'tolerancia_pct')::numeric, 'FM990.99'), '0'), '.'), '.', ',');
  end if;
  -- Etapa 2 (costo por tonelada): en una línea con rango de rendimiento, un rendimiento fuera del rango, o un
  -- turno con consumo y sin ninguna merma, se aprueba solo con motivo (como la diferencia fuera de tolerancia).
  r := public.rendimiento_turno(t.id);
  v_rend := coalesce((r ->> 'pide_motivo')::boolean, false);
  if v_rend and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', r ->> 'aviso';
  end if;
  -- Producción · Fase 2: alertas (duración, capacidad, registros tardíos) con su control encendido.
  a := public.alertas_turno(t.id);
  v_alerta := coalesce((a ->> 'pide_motivo')::boolean, false);
  if v_alerta and coalesce(length(v_motivo), 0) < 5 then
    raise exception '%: escriba el motivo para aprobar.', a ->> 'texto';
  end if;
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         aprobado_fuera_tolerancia = v_fuera or v_rend or v_alerta,
         motivo_aprobacion = case when v_fuera or v_rend or v_alerta or v_propio then left(v_motivo, 300) end
   where id = t.id;
  insert into public.turnos_historial (turno_id, accion, motivo, diferencia_pct)
  values (t.id, case when v_fuera or v_rend or v_alerta or v_propio then 'aprobado_con_motivo' else 'aprobado' end,
          case when v_fuera or v_rend or v_alerta or v_propio then left(case when v_propio then 'Aprobación propia: ' else '' end
            || case when v_alerta then 'Alertas: ' || (a ->> 'texto') || '. ' else '' end
            || case when v_rend then 'Rendimiento ' || coalesce(public.pct_texto((r ->> 'rendimiento_pct')::numeric), 'sin dato') || ': ' else '' end
            || v_motivo, 300) end,
          (d ->> 'diferencia_pct')::numeric);
end $function$

;

CREATE OR REPLACE FUNCTION public.oee_turnos(p_turnos uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with tt as (
    select t.id, t.estado,
           least(t.abierto_en, coalesce((select min(e.parada_inicio) from public.eventos_turno e
                                         where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null), t.abierto_en)) as abierto_en,
           coalesce(t.cerrado_en, now()) as fin, l.capacidad_kg_h as cap,
           l.registro_produccion = 'estimado' as est
      from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
     where t.id = any (coalesce(p_turnos, '{}'))
  ), par as (
    select tt.id,
           coalesce(e.parada_tipo, 'no_planificada') as ptipo,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, tt.fin), tt.fin) - greatest(e.parada_inicio, tt.abierto_en)) / 60) end as min,
           (e.parada_inicio is not null and e.parada_fin is null) as abierta
      from tt join public.eventos_turno e on e.turno_id = tt.id and e.tipo = 'parada' and e.anulado_en is null
  ), por_turno as (
    select tt.id, tt.cap,
           greatest(0, extract(epoch from tt.fin - tt.abierto_en) / 60) as real_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'planificada'), 0) as plan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'no_planificada'), 0) as noplan_min,
           coalesce((select sum(min) from par where par.id = tt.id and ptipo = 'externa'), 0) as ext_min,
           -- E2 (M3): en la harina estimada lo producido por la línea es el llenado del silo.
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and anulado_en is null
                                                         and tipo = case when tt.est then 'llenado' else 'envasado' end), 0) as env_kg,
           coalesce((select sum(kg) from public.eventos_turno where turno_id = tt.id and tipo = 'merma' and anulado_en is null
                                                         and destino in ('descarte', 'reproceso')), 0) as nc_kg
      from tt
  ), calc as (
    select *, greatest(0, real_min - plan_min) as planif_min,
           greatest(0, real_min - plan_min - noplan_min - ext_min) as marcha_min
      from por_turno
  ), tot as (
    select count(*) as n, sum(real_min) as real_min, sum(plan_min) as plan_min, sum(noplan_min) as noplan_min, sum(ext_min) as ext_min,
           sum(planif_min) as planif_min, sum(marcha_min) as marcha_min, sum(env_kg) as env_kg, sum(nc_kg) as nc_kg,
           sum(cap * marcha_min / 60) as posible_kg, bool_and(cap is not null) as con_cap,
           case when count(distinct cap) = 1 then max(cap) end as cap
      from calc
  ), r as (
    select tot.*,
           case when planif_min > 0 then marcha_min / planif_min end as disp,
           case when con_cap and posible_kg > 0 then env_kg / posible_kg end as desemp,
           case when env_kg + nc_kg > 0 then env_kg / (env_kg + nc_kg) end as cal
      from tot
  )
  select case when r.n = 0 then null else jsonb_build_object(
    'turnos', r.n,
    'en_curso', exists (select 1 from tt where tt.estado = 'abierto'),
    'parada_abierta', exists (select 1 from par where par.abierta),
    'real_min', round(r.real_min), 'planificada_min', round(r.plan_min), 'no_planificada_min', round(r.noplan_min),
    'externa_min', round(r.ext_min), 'planificado_min', round(r.planif_min), 'marcha_min', round(r.marcha_min),
    'envasado_kg', round(r.env_kg, 1), 'no_conforme_kg', round(r.nc_kg, 1),
    'capacidad_kg_h', r.cap, 'con_capacidad', r.con_cap, 'posible_kg', case when r.con_cap then round(r.posible_kg) end,
    'disponibilidad_pct', round(r.disp * 100, 1), 'desempeno_pct', round(r.desemp * 100, 1), 'calidad_pct', round(r.cal * 100, 1),
    'oee', round(r.disp * r.desemp * r.cal * 100, 1)) end
    from r
$function$

;

CREATE OR REPLACE FUNCTION public.datos_costo_turnos(p_turnos uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with tur as (
    select t.*, l.nombre as linea, tp.nombre as turno_nombre,
           coalesce(t.hora_inicio, tp.hora_inicio) as ini, coalesce(t.hora_fin, tp.hora_fin) as fin
      from public.turnos_planta t
      join public.lineas_planta l on l.id = t.linea_id
      left join public.turnos_plantilla tp on tp.id = t.turno_id
     where t.id = any (p_turnos)
  ),
  horas as (
    select coalesce(sum(extract(epoch from (fin - ini + case when fin <= ini then interval '24 hours' else interval '0' end)) / 3600), 0) as programadas
      from tur where ini is not null and fin is not null
  ),
  ev as (
    select e.* from public.eventos_turno e where e.turno_id = any (p_turnos) and e.anulado_en is null
  ),
  paradas as (
    select coalesce(sum(coalesce(e.minutos,
             ceil(extract(epoch from (coalesce(e.parada_fin, t.cerrado_en) - e.parada_inicio)) / 60)::integer)), 0) as minutos,
           count(*) as cantidad
      from ev e join tur t on t.id = e.turno_id
     where e.tipo = 'parada'
  ),
  consumo as (
    select s.codigo as silo, x.material, e.clase, sum(e.kg) as kg
      from ev e
      left join public.silos s on s.id = e.silo_id
      cross join lateral (
        select coalesce(
          (select string_agg(distinct p.nombre, ' + ')
             from public.movimientos_lote m
             join public.lotes_producidos lp on lp.id = m.lote_id
             join public.productos p on p.id = lp.producto_id
            where m.evento_turno_id = e.id),
          (select p.nombre from public.productos p where p.id = s.producto_id),
          case e.clase when 'materia_prima' then 'Materia prima' when 'aditivo' then 'Aditivo'
                       when 'subproducto' then 'Subproducto' else 'Sin dato' end) as material
      ) x
     where e.tipo = 'consumo'
     group by s.codigo, x.material, e.clase
  ),
  mermas as (
    select m.nombre as motivo, e.destino as grupo, sum(e.kg) as kg
      from ev e left join public.motivos_planta m on m.id = e.motivo_id
     where e.tipo = 'merma'
     group by m.nombre, e.destino
  ),
  envasado as (
    select p.nombre as producto, e.presentacion, sum(e.kg) as kg, sum(e.unidades) as bolsas,
           sum(e.kg) filter (where lp.estado = 'liberado') as liberado_kg
      from ev e
      left join public.productos p on p.id = e.producto_id
      left join public.lotes_producidos lp on lp.id = e.lote_id
     where e.tipo = 'envasado'
     group by p.nombre, e.presentacion
  ),
  energia as (
    -- Plan harina: energía calculada por equipo (potencia × horas de marcha × factor de carga).
    select q ->> 'nombre' as equipo, null::numeric as apertura, null::numeric as cierre,
           sum((q ->> 'kwh')::numeric) as kwh, count(*) as turnos, 0::bigint as incompletas
      from unnest(p_turnos) tt(id)
      cross join lateral jsonb_array_elements(public.energia_turno_interna(tt.id) -> 'equipos') q
     where q ->> 'kwh' is not null
     group by q ->> 'nombre'
  ),
  tot as (
    select (select programadas from horas) as h_prog,
           (select minutos from paradas) as min_par,
           (select coalesce(sum(kg), 0) from consumo) as consumo_kg,
           (select coalesce(sum(kg), 0) from mermas where coalesce(grupo, '') <> 'reproceso') as merma_kg,
           (select coalesce(sum(kg), 0) from envasado) as envasado_kg,
           (select coalesce(sum(liberado_kg), 0) from envasado) as liberado_kg,
           (select coalesce(sum(bolsas), 0) from envasado) as bolsas,
           (select case when count(*) > 0 and sum(incompletas) = 0 then sum(kwh) end from energia) as kwh
  )
  select jsonb_build_object(
    'turnos', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'linea', linea, 'turno', turno_nombre,
                          'estado', estado, 'abierto_en', abierto_en, 'cerrado_en', cerrado_en) order by fecha, ini) from tur), '[]'),
    'horas_programadas', round(tot.h_prog, 2),
    'minutos_parada', tot.min_par,
    'paradas', (select cantidad from paradas),
    'horas_efectivas', round(greatest(tot.h_prog - tot.min_par / 60.0, 0), 2),
    'consumo', coalesce((select jsonb_agg(jsonb_build_object('silo', silo, 'material', material, 'clase', clase, 'kg', kg)
                          order by silo, material) from consumo), '[]'),
    'consumo_kg', tot.consumo_kg,
    'mermas', coalesce((select jsonb_agg(jsonb_build_object('motivo', motivo, 'grupo', grupo, 'kg', kg) order by kg desc) from mermas), '[]'),
    'merma_kg', tot.merma_kg,
    'envasado', coalesce((select jsonb_agg(jsonb_build_object('producto', producto, 'presentacion', presentacion, 'kg', kg,
                          'bolsas', bolsas, 'liberado_kg', coalesce(liberado_kg, 0)) order by producto, presentacion) from envasado), '[]'),
    'envasado_kg', tot.envasado_kg,
    'liberado_kg', tot.liberado_kg,
    'bolsas', tot.bolsas,
    'energia', coalesce((select jsonb_agg(jsonb_build_object('equipo', equipo, 'apertura', apertura, 'cierre', cierre,
                          'kwh', kwh, 'incompletas', incompletas) order by equipo) from energia), '[]'),
    'kwh', tot.kwh,
    'kg_h_efectivo', case when tot.h_prog - tot.min_par / 60.0 > 0
                          then round(tot.envasado_kg / (tot.h_prog - tot.min_par / 60.0), 1) end,
    'rendimiento_pct', case when tot.consumo_kg > 0 then round(tot.envasado_kg / tot.consumo_kg * 100, 1) end)
  from tot
$function$

;

drop function if exists public.alertas_rojas_turno_interna(uuid);
drop function if exists public.periodo_turno_real(public.turnos_planta);
drop function if exists public.num_es(numeric, text);
delete from public.controles_produccion_historial
 where clave in ('aprobar_horometro_imposible', 'aprobar_oee_imposible', 'aprobar_balance_fuera', 'aprobacion_propia_sin_rojas');
delete from public.controles_produccion
 where clave in ('aprobar_horometro_imposible', 'aprobar_oee_imposible', 'aprobar_balance_fuera', 'aprobacion_propia_sin_rojas');
