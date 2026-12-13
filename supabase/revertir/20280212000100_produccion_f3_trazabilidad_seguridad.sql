-- Revierte 20280212000100_produccion_f3_trazabilidad_seguridad (Producción · Fase 3).
-- Se detiene si algún control de la fase 3 está encendido, si hay certificados congelados o
-- anulaciones firmadas, para no perder información. Los turnos que los lotes guardaron y los
-- vencimientos que se calcularon se quedan (son datos correctos).
-- Ojo: un PIN de 7 u 8 números deja de servir al revertir (vuelve el límite de 6): cámbielo antes.
do $$
begin
  if exists (select 1 from public.controles_produccion where clave in ('lote_codigo_unico','lote_vence_automatico','coa_congelado','pin_jefe_seguro','anulacion_con_firma') and activo) then
    raise exception 'Hay controles de la fase 3 encendidos: apáguelos antes de revertir.';
  end if;
  if exists (select 1 from public.coa_lotes where contenido is not null) then
    raise exception 'Hay certificados de análisis congelados: revise antes de revertir.';
  end if;
  if exists (select 1 from public.eventos_turno where anulado_jefe_id is not null) then
    raise exception 'Hay anulaciones firmadas por un jefe: revise antes de revertir.';
  end if;
end $$;

drop trigger if exists movimientos_lote_turno on public.movimientos_lote;
drop function if exists public.trg_lote_turno_desde_produccion();
drop trigger if exists lotes_producidos_codigo_unico on public.lotes_producidos;
drop function if exists public.trg_lote_codigo_unico();
drop trigger if exists lotes_producidos_vence on public.lotes_producidos;
drop function if exists public.trg_lote_vence_automatico();
drop function if exists public.trazabilidad_lote(uuid);
drop function if exists public.lotes_entrada_lote(uuid);
drop function if exists public.lotes_salida_lote(uuid);
drop function if exists public.congelar_coa(uuid, jsonb);
alter table public.coa_lotes drop column if exists contenido, drop column if exists congelado_en, drop column if exists congelado_por;

drop function if exists public.anular_evento_turno(uuid, text, uuid, text);
CREATE OR REPLACE FUNCTION public.anular_evento_turno(p_evento uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  l public.lotes_producidos;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  if e.asiento_estimado then
    raise exception 'Este registro lo calcula el sistema con las horas de marcha: corrija las paradas o los aditivos y se recalcula solo.';
  end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if public.turno_rechaza_eventos(t, true) is not null then
    raise exception '%', public.turno_rechaza_eventos(t, true);
  end if;

  -- M2: una merma que entró a un silo (HIS-EXT o descarte) también descuenta su lote.
  if e.tipo in ('envasado', 'transferencia') or (e.tipo = 'merma' and e.lote_id is not null) then
    select * into l from public.lotes_producidos where id = e.lote_id for update;
    if l.saldo_kg < e.kg or (e.unidades is not null and coalesce(l.saldo_unidades, 0) < e.unidades) then
      raise exception 'El lote % ya no tiene lo que entró con este registro (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
    values (l.id, 'anulacion_envasado', -e.unidades, -e.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    -- Lo producido del lote baja siempre, también hasta cero (sin kg fantasma).
    update public.lotes_producidos
       set kg_producidos = greatest(kg_producidos - e.kg, 0),
           unidades_producidas = case when e.unidades is null or unidades_producidas is null then unidades_producidas
                                      else greatest(unidades_producidas - e.unidades, 0) end
     where id = l.id;
    -- E3b: envasado desde un silo de producto: la harina vuelve al lote a granel (y se quita el ajuste
    -- «envasado mayor que lo estimado» que hizo lugar para él).
    if e.tipo = 'envasado' then
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
        insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
      end loop;
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'ajuste' loop
        insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'ajuste', 'otro', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
      end loop;
    end if;
  else
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    end loop;
  end if;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $function$;
revoke execute on function public.anular_evento_turno(uuid, text) from public, anon;
grant execute on function public.anular_evento_turno(uuid, text) to authenticated;
alter table public.eventos_turno drop column if exists anulado_jefe_id;

CREATE OR REPLACE FUNCTION public.verificar_pin_jefe(p_jefe uuid, p_pin text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  j public.jefes_turno;
begin
  select * into j from public.jefes_turno where id = p_jefe for update;
  if j.id is null or not j.activo then
    return jsonb_build_object('estado', 'jefe_inactivo');
  end if;
  if j.pin_bloqueado_hasta > now() then
    return jsonb_build_object('estado', 'bloqueado', 'hasta', j.pin_bloqueado_hasta);
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' or crypt(p_pin, j.pin_hash) <> j.pin_hash then
    update public.jefes_turno
       set pin_intentos = case when pin_intentos + 1 >= 5 then 0 else pin_intentos + 1 end,
           pin_bloqueado_hasta = case when pin_intentos + 1 >= 5 then now() + interval '15 minutes' end
     where id = j.id
    returning * into j;
    if j.pin_bloqueado_hasta > now() then
      return jsonb_build_object('estado', 'bloqueado', 'hasta', j.pin_bloqueado_hasta);
    end if;
    return jsonb_build_object('estado', 'pin_incorrecto', 'restantes', 5 - j.pin_intentos);
  end if;
  update public.jefes_turno set pin_intentos = 0 where id = j.id and pin_intentos <> 0;
  return jsonb_build_object('estado', 'ok');
end $function$;

CREATE OR REPLACE FUNCTION public.guardar_jefe_turno(p_id uuid, p_nombre text, p_pin text, p_activo boolean DEFAULT true)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare
  v_id uuid;
  v_pin text := nullif(btrim(coalesce(p_pin, '')), '');
begin
  if not public.puede_editar_planta() then
    raise exception 'Solo el administrador, gerencia o producción editan los jefes de turno.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_nombre)), 0) < 2 then
    raise exception 'Escriba el nombre del jefe de turno.';
  end if;
  if v_pin is not null and v_pin !~ '^[0-9]{4,6}$' then
    raise exception 'El PIN lleva de 4 a 6 números.';
  end if;
  if p_id is null then
    if v_pin is null then raise exception 'Escriba el PIN del jefe de turno (4 a 6 números).'; end if;
    insert into public.jefes_turno (nombre, pin_hash, activo)
    values (btrim(p_nombre), crypt(v_pin, gen_salt('bf', 8)), coalesce(p_activo, true))
    returning id into v_id;
  else
    update public.jefes_turno
       set nombre = btrim(p_nombre), activo = coalesce(p_activo, activo),
           pin_hash = case when v_pin is null then pin_hash else crypt(v_pin, gen_salt('bf', 8)) end,
           pin_intentos = case when v_pin is null then pin_intentos else 0 end,
           pin_bloqueado_hasta = case when v_pin is null then pin_bloqueado_hasta end
     where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'El jefe de turno ya no existe.'; end if;
  end if;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.resumen_produccion_linea(p_linea uuid, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_est boolean;
  v_todos uuid[];
  v_aprob uuid[];
  v_dia record;
  b jsonb;
  o jsonb;
  v_dias jsonb := '[]';
  v_env numeric := 0; v_uni bigint := 0; v_llen numeric := 0; v_mp numeric := 0; v_soya numeric := 0; v_adit numeric := 0;
  v_his numeric := 0; v_desc numeric := 0; v_repr numeric := 0; v_merma numeric := 0; v_par numeric := 0;
  v_env_ofi numeric := 0; v_llen_ofi numeric := 0;
  v_rend_env numeric := 0; v_rend_soya numeric := 0; v_dias_rend integer := 0; v_dias_sin_cierre integer := 0;
  v_horario numeric := 0; v_marcha numeric := 0; v_plan_min numeric := 0; v_n_horo integer := 0; v_n_hor integer := 0;
  v_equipos jsonb := '[]';
  v_silo_env numeric := 0; v_silo_uni bigint := 0;
  v_productos jsonb;
  v_harina jsonb;
  v_atender jsonb := '[]';
  v_n integer;
  q record;
  h jsonb;
  e jsonb;
begin
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then return null; end if;
  v_est := l.registro_produccion = 'estimado';

  select coalesce(array_agg(id order by abierto_en), '{}'),
         coalesce(array_agg(id order by abierto_en) filter (where estado = 'aprobado'), '{}')
    into v_todos, v_aprob
    from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta;

  -- Por día: el mismo cálculo del Parte diario.
  for v_dia in select fecha, array_agg(id order by abierto_en) as turnos,
                      count(*) filter (where estado = 'aprobado') as aprobados,
                      count(*) filter (where estado = 'abierto') as abiertos,
                      bool_and(estado = 'aprobado') as todo_aprobado
                 from public.turnos_planta where linea_id = p_linea and fecha between p_desde and p_hasta
                group by fecha order by fecha loop
    b := public.calcular_balance_planta(p_linea, v_dia.turnos, 'dia');
    o := public.oee_turnos(v_dia.turnos);
    v_env := v_env + coalesce((b ->> 'envasado_kg')::numeric, 0);
    v_uni := v_uni + coalesce((b ->> 'envasado_unidades')::numeric, 0)::bigint;
    v_llen := v_llen + coalesce((b ->> 'llenado_kg')::numeric, 0);
    v_mp := v_mp + coalesce((b -> 'entradas' ->> 'total_kg')::numeric, 0);
    v_soya := v_soya + coalesce((b -> 'entradas' ->> 'soya_kg')::numeric, 0);
    v_adit := v_adit + coalesce((b -> 'entradas' ->> 'aditivos_kg')::numeric, 0);
    v_his := v_his + coalesce((b -> 'merma_destino' ->> 'his_ext_kg')::numeric, 0);
    v_desc := v_desc + coalesce((b -> 'merma_destino' ->> 'descarte_kg')::numeric, 0);
    v_repr := v_repr + coalesce((b -> 'merma_destino' ->> 'reproceso_kg')::numeric, 0);
    v_merma := v_merma + coalesce((b ->> 'merma_kg')::numeric, 0);
    v_par := v_par + coalesce((b ->> 'parada_min')::numeric, 0);
    if v_dia.todo_aprobado then
      v_env_ofi := v_env_ofi + coalesce((b ->> 'envasado_kg')::numeric, 0);
      v_llen_ofi := v_llen_ofi + coalesce((b ->> 'llenado_kg')::numeric, 0);
    end if;
    -- Rendimiento solo en líneas pesadas y días con materia prima registrada (soya: con cierre del día).
    if not v_est and coalesce((b -> 'entradas' ->> 'soya_kg')::numeric, 0) > 0 then
      v_rend_env := v_rend_env + coalesce((b ->> 'envasado_kg')::numeric, 0);
      v_rend_soya := v_rend_soya + (b -> 'entradas' ->> 'soya_kg')::numeric;
      v_dias_rend := v_dias_rend + 1;
    elsif not v_est then
      v_dias_sin_cierre := v_dias_sin_cierre + 1;
    end if;
    v_dias := v_dias || jsonb_build_object(
      'fecha', v_dia.fecha, 'turnos', cardinality(v_dia.turnos), 'aprobados', v_dia.aprobados, 'abiertos', v_dia.abiertos,
      'provisional', not v_dia.todo_aprobado,
      'envasado_kg', (b ->> 'envasado_kg')::numeric, 'envasado_unidades', (b ->> 'envasado_unidades')::numeric,
      'llenado_kg', (b ->> 'llenado_kg')::numeric,
      'materia_prima_kg', (b -> 'entradas' ->> 'total_kg')::numeric, 'soya_kg', (b -> 'entradas' ->> 'soya_kg')::numeric,
      'aditivos_kg', (b -> 'entradas' ->> 'aditivos_kg')::numeric,
      'his_ext_kg', (b -> 'merma_destino' ->> 'his_ext_kg')::numeric, 'descarte_kg', (b -> 'merma_destino' ->> 'descarte_kg')::numeric,
      'reproceso_kg', (b -> 'merma_destino' ->> 'reproceso_kg')::numeric,
      'rendimiento_pct', case when not v_est then (b ->> 'rendimiento_soya_pct')::numeric end,
      'semaforo', b ->> 'semaforo',
      'disponibilidad_pct', (o ->> 'disponibilidad_pct')::numeric, 'desempeno_pct', (o ->> 'desempeno_pct')::numeric,
      'calidad_pct', (o ->> 'calidad_pct')::numeric, 'oee', (o ->> 'oee')::numeric,
      'parada_min', (b ->> 'parada_min')::numeric);
  end loop;

  o := case when cardinality(v_todos) > 0 then public.oee_turnos(v_todos) end;

  -- Horas: en la harina, horómetro de cada extrusora (o horario − paradas); en lo demás, las del desempeño (OEE).
  if v_est and cardinality(v_todos) > 0 then
    for q in select x.id from unnest(v_todos) x(id) loop
      h := public.horas_equipos_turno(q.id);
      v_horario := v_horario + coalesce((h ->> 'turno_h')::numeric, 0);
      for e in select * from jsonb_array_elements(coalesce(h -> 'equipos', '[]')) loop
        if e ->> 'fuente' = 'horometro' then v_n_horo := v_n_horo + 1; else v_n_hor := v_n_hor + 1; end if;
        v_equipos := v_equipos || jsonb_build_object('id', e -> 'id', 'nombre', e -> 'nombre', 'marcha_h', (e ->> 'marcha_h')::numeric,
                                                      'turno_h', (e ->> 'turno_h')::numeric, 'fuente', e -> 'fuente');
      end loop;
    end loop;
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'marcha_h', round(marcha, 2), 'turno_h', round(turno, 2),
                                                 'horometro_turnos', nh, 'horario_turnos', nt) order by nombre), '[]'),
           coalesce(avg(marcha), 0)
      into v_equipos, v_marcha
      from (select x ->> 'id' as id, x ->> 'nombre' as nombre, sum((x ->> 'marcha_h')::numeric) as marcha, sum((x ->> 'turno_h')::numeric) as turno,
                   count(*) filter (where x ->> 'fuente' = 'horometro') as nh, count(*) filter (where x ->> 'fuente' <> 'horometro') as nt
              from jsonb_array_elements(v_equipos) x group by 1, 2) s;
  elsif o is not null then
    v_horario := coalesce((o ->> 'real_min')::numeric, 0) / 60;
    v_marcha := coalesce((o ->> 'marcha_min')::numeric, 0) / 60;
  end if;
  v_plan_min := coalesce((o ->> 'planificada_min')::numeric, 0);

  -- Productos envasados en los turnos del período (y, en harina, también desde silo sin turno).
  select coalesce(jsonb_agg(jsonb_build_object('producto_id', s.producto_id, 'producto', p.nombre, 'presentacion', s.presentacion,
                                               'kg', s.kg, 'unidades', s.uni, 'origen', s.origen) order by s.kg desc), '[]')
    into v_productos
    from (select e.producto_id, e.presentacion, 'turno' as origen, sum(e.kg) as kg, sum(coalesce(e.unidades, 0)) as uni
            from public.eventos_turno e
           where e.turno_id = any (v_todos) and e.tipo = 'envasado' and e.anulado_en is null
           group by 1, 2
          union all
          select v.producto_id, v.presentacion, 'silo', sum(v.kg), sum(v.unidades)
            from public.envasados_silo v
           where v.linea_id = p_linea and v.anulado_en is null
             and (v.envasado_en at time zone 'America/La_Paz')::date between p_desde and p_hasta
           group by 1, 2) s
    left join public.productos p on p.id = s.producto_id;

  if v_est then
    select coalesce(sum(kg), 0), coalesce(sum(unidades), 0) into v_silo_env, v_silo_uni
      from public.envasados_silo
     where linea_id = p_linea and anulado_en is null and (envasado_en at time zone 'America/La_Paz')::date between p_desde and p_hasta;
    v_harina := jsonb_build_object(
      'factor_en_uso', l.factor_capacidad,
      'envasado_silo_kg', v_silo_env, 'envasado_silo_unidades', v_silo_uni,
      'envasado_real_kg', v_env + v_silo_env,
      'cortes', coalesce((select jsonb_agg(jsonb_build_object('desde', c.desde, 'hasta', c.hasta, 'estado', c.estado,
                                  'estimado_kg', c.estimado_kg, 'real_kg', c.real_kg, 'diferencia_pct', c.diferencia_pct,
                                  'factor_actual', c.factor_actual, 'factor_propuesto', c.factor_propuesto,
                                  'factor_aprobado', c.factor_aprobado, 'aprobado_en', c.aprobado_en) order by c.hasta desc)
                            from (select * from public.cortes_quincena where linea_id = p_linea order by hasta desc limit 3) c), '[]'),
      'silos', coalesce((select jsonb_agg(jsonb_build_object('silo_id', s.id, 'codigo', s.codigo, 'capacidad_kg', s.capacidad_kg,
                                  'kg', x.kg, 'lotes', x.lotes, 'desde', x.desde, 'dias', (current_date - x.desde)) order by s.codigo)
                           from public.silos s
                           left join lateral (select round(coalesce(sum(lp.saldo_kg), 0), 1) as kg, count(*) filter (where lp.saldo_kg > 0) as lotes,
                                                     min(lp.fecha_produccion) filter (where lp.saldo_kg > 0) as desde
                                                from public.lotes_producidos lp
                                               where lp.silo_id = s.id and lp.clase = 'terminado' and lp.presentacion = 'granel') x on true
                          where s.linea_id = p_linea and s.activo), '[]'));
  end if;

  -- Por atender de la línea (todo lo que está pendiente hoy, no solo del período).
  select count(*) into v_n from public.turnos_planta where linea_id = p_linea and estado = 'cerrado';
  if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'por_aprobar', 'cantidad', v_n); end if;
  select count(*) into v_n from public.turnos_planta t
   where t.linea_id = p_linea and t.estado = 'abierto' and t.abierto_en < now() - interval '24 hours';
  if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'sin_cerrar', 'cantidad', v_n); end if;
  if l.registro_consumo = 'dia' then
    select count(distinct t.fecha) into v_n from public.turnos_planta t
     where t.linea_id = p_linea and t.fecha >= l.cierre_dia_desde and t.fecha < (now() at time zone 'America/La_Paz')::date
       and t.estado in ('cerrado', 'aprobado')
       and not exists (select 1 from public.cierres_dia_planta c where c.linea_id = p_linea and c.fecha = t.fecha and c.estado <> 'anulado');
    if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'cierre_dia', 'cantidad', v_n); end if;
  end if;
  if v_est then
    declare
      v_q record;
    begin
      select * into v_q from public.ultima_quincena((now() at time zone 'America/La_Paz')::date);
      if exists (select 1 from public.turnos_planta where linea_id = p_linea and fecha between v_q.desde and v_q.hasta)
         and not exists (select 1 from public.cortes_quincena where linea_id = p_linea and desde = v_q.desde) then
        v_atender := v_atender || jsonb_build_object('tipo', 'corte_pendiente', 'desde', v_q.desde, 'hasta', v_q.hasta,
                                                     'dias', (now() at time zone 'America/La_Paz')::date - v_q.hasta);
      end if;
    end;
    select count(*) into v_n from public.cortes_quincena where linea_id = p_linea and estado = 'por_aprobar';
    if v_n > 0 then v_atender := v_atender || jsonb_build_object('tipo', 'corte_por_aprobar', 'cantidad', v_n); end if;
    for q in select x ->> 'codigo' as codigo, (x ->> 'dias')::integer as dias from jsonb_array_elements(v_harina -> 'silos') x
              where (x ->> 'kg')::numeric > 0 and (x ->> 'dias')::integer > 7 loop
      v_atender := v_atender || jsonb_build_object('tipo', 'silo_antiguo', 'silo', q.codigo, 'dias', q.dias);
    end loop;
  end if;

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'estimado', v_est, 'registro_consumo', l.registro_consumo,
    'capacidad_kg_h', l.capacidad_kg_h, 'desde', p_desde, 'hasta', p_hasta,
    'turnos', cardinality(v_todos), 'aprobados', cardinality(v_aprob), 'provisionales', cardinality(v_todos) - cardinality(v_aprob),
    'envasado_kg', v_env, 'envasado_unidades', v_uni, 'envasado_oficial_kg', v_env_ofi,
    'llenado_kg', v_llen, 'llenado_oficial_kg', v_llen_ofi,
    'produccion_kg', case when v_est then v_llen else v_env end,
    'materia_prima_kg', v_mp, 'soya_kg', v_soya, 'aditivos_kg', v_adit,
    'his_ext_kg', v_his, 'descarte_kg', v_desc, 'reproceso_kg', v_repr, 'merma_kg', v_merma,
    'rendimiento_pct', case when v_rend_soya > 0 then round(v_rend_env / v_rend_soya * 100, 1) end,
    'dias_con_rendimiento', v_dias_rend, 'dias_sin_cierre', v_dias_sin_cierre,
    'horas', jsonb_build_object('horario_h', round(v_horario, 2), 'marcha_h', round(v_marcha, 2),
                                'planificada_h', round(v_plan_min / 60, 2), 'parada_min', v_par,
                                'fuente', case when v_est then case when v_n_horo > 0 and v_n_hor = 0 then 'horometro'
                                                                    when v_n_horo > 0 then 'mixta' else 'horario' end
                                               else 'horario' end,
                                'disponibilidad_pct', case when v_horario - v_plan_min / 60 > 0
                                                           then round(least(v_marcha / (v_horario - v_plan_min / 60), 1) * 100, 1) end,
                                'equipos', v_equipos),
    'oee', o, 'dias', v_dias, 'productos', v_productos, 'harina', v_harina, 'por_atender', v_atender);
end $function$;

CREATE OR REPLACE FUNCTION public.lotes_en_silos(p_linea uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.ve_balance_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'fecha', x.fecha, 'silos', x.silos, 'lotes', x.lotes, 'entro_kg', x.entro, 'saldo_kg', x.saldo,
             'salio_kg', greatest(x.entro - x.saldo, 0), 'dias', current_date - x.fecha, 'cerrado', x.cerrado)
           order by x.fecha), '[]')
      from (select lp.fecha_produccion as fecha,
                   array_agg(distinct s.codigo order by s.codigo) as silos,
                   array_agg(lp.codigo order by s.codigo) as lotes,
                   round(sum(lp.kg_producidos), 1) as entro, round(sum(lp.saldo_kg), 1) as saldo,
                   bool_and(lp.estado <> 'en_produccion') as cerrado
              from public.lotes_producidos lp join public.silos s on s.id = lp.silo_id
             where s.linea_id = p_linea and lp.clase = 'terminado' and lp.presentacion = 'granel' and lp.saldo_kg > 0
             group by lp.fecha_produccion) x);
end $function$;

alter table public.jefes_turno drop column if exists pin_bloqueos;

-- Vuelve el permiso TRUNCATE que Supabase da por defecto.
grant truncate on all tables in schema public to anon, authenticated;
alter default privileges in schema public grant truncate on tables to anon, authenticated;

delete from public.controles_produccion_historial where clave in ('lote_codigo_unico','lote_vence_automatico','coa_congelado','pin_jefe_seguro','anulacion_con_firma');
delete from public.controles_produccion where clave in ('lote_codigo_unico','lote_vence_automatico','coa_congelado','pin_jefe_seguro','anulacion_con_firma');
