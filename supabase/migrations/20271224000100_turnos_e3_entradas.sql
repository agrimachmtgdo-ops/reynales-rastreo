-- Turnos · E3 (prueba de punta a punta del 13-dic-2026): datos de entrada.
--  M1 · Turno abierto tarde: la línea puede anotar desde qué hora corrió (turnos_planta.marcha_desde, al cerrar);
--       el estimado de horas de extrusora cuenta desde esa hora.
--  M2 · Aditivos por receta (% de la harina): lo pesado a mano cuenta; el resto se descuenta del silo o galpón de
--       aditivos de la línea (lineas_planta.silo_aditivos_id); lo que no alcanza queda como faltante.
--  M5 · Silos: el período en curso empieza en el último cierre de lote o corte quincenal; el factor solo sale de un
--       cierre de lote.
--  M6 · Soya para leche: silo de soya por defecto de la línea y aviso si el cierre del día usa otro.
--  M7 · Envasado imposible: pasar capacidad × horas del turno × 1,2 pide confirmación.
-- Reversión: supabase/revertir/20271224000100_turnos_e3_entradas.sql

alter table public.turnos_planta add column if not exists marcha_desde timestamptz;
comment on column public.turnos_planta.marcha_desde is 'Turnos · E3: hora desde la que corrió la línea cuando el turno se abrió tarde (estimado de harina).';
alter table public.lineas_planta add column if not exists silo_aditivos_id uuid references public.silos(id) on delete set null;
comment on column public.lineas_planta.silo_aditivos_id is 'Turnos · E3: silo o galpón del que salen los aditivos de la receta (línea estimada).';

-- M6: la línea con cierre del día toma como silo de soya el del último cierre del día.
update public.lineas_planta l
   set silo_materia_prima_id = (select c.silo_id from public.cierres_dia_planta c where c.linea_id = l.id and c.estado <> 'anulado'
                                 order by c.fecha desc limit 1)
 where l.registro_consumo = 'dia' and l.silo_materia_prima_id is null;

CREATE OR REPLACE FUNCTION public.calcular_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz;
  v_ini_horario timestamptz;
  v_adit_receta numeric;
  v_adit_falta numeric := 0;
  v_fin timestamptz;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_base numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  v_fin := public.fin_turno_planta(t);
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
           at time zone 'America/La_Paz';
  -- E3 (M1): si la línea empezó a correr después del horario (turno abierto tarde), se cuenta desde esa hora.
  v_ini_horario := v_ini;
  if t.marcha_desde is not null then v_ini := least(greatest(v_ini, t.marcha_desde), v_fin); end if;
  if t.estado = 'abierto' and now() < v_fin then v_fin := greatest(now(), v_ini); end if;
  v_turno_h := round(greatest(0, extract(epoch from v_fin - v_ini) / 3600)::numeric, 2);

  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), ex as (
    select q.id, q.nombre, q.capacidad_kg_h as cap,
           round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min
      from public.equipos_planta q
     where q.linea_id = l.id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', ex.id, 'nombre', ex.nombre, 'capacidad_kg_h', ex.cap, 'turno_h', v_turno_h, 'paradas_min', ex.paradas_min,
           'marcha_h', round(greatest(0, v_turno_h - ex.paradas_min / 60.0), 2),
           'kg', round(greatest(0, v_turno_h - ex.paradas_min / 60.0) * ex.cap * l.factor_capacidad, 1))
         order by ex.nombre), '[]')
    into v_ext from ex;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  -- E3 (M2): aditivos por receta (% de la harina); lo pesado a mano cuenta y el resto se descuenta del silo de aditivos.
  if l.aditivos_receta_pct is not null then
    v_adit_receta := round(v_total * l.aditivos_receta_pct / 100, 1);
    v_adit_falta := round(greatest(0, v_adit_receta - v_aditivos), 1);
  end if;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos - v_adit_falta) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', v_ini, 'hasta', v_fin, 'turno_h', v_turno_h,
    'inicio_horario', v_ini_horario, 'abierto_en', t.abierto_en, 'marcha_desde', t.marcha_desde,
    'abierto_tarde', t.abierto_en > v_ini_horario + interval '1 hour',
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'aditivos_receta_kg', v_adit_receta, 'aditivos_por_receta_kg', v_adit_falta,
    'silo_aditivos', (select codigo from public.silos where id = l.silo_aditivos_id),
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $function$;

CREATE OR REPLACE FUNCTION public.asentar_estimado_turno(p_turno uuid, p_parcial boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  li public.lineas_planta;
  e jsonb;
  v_total numeric;
  v_mp numeric;
  v_adit numeric;
  v_adit_tomado numeric := 0;
  v_resta numeric;
  v_his numeric := 0;
  v_soya numeric := 0;
  v_tomado numeric;
  v_old_llen numeric;
  v_old_mp numeric;
  v_old_silo uuid;
  v_old_falta numeric;
  v_old_lote uuid;
  v_hay boolean;
  v_silo uuid;
  v_silo_codigo text;
  v_cap numeric;
  v_prod uuid;
  v_evento uuid;
  v_motivo text := 'Recalculado: cambió el estimado del turno';
  lt public.lotes_producidos;
  ev record;
  m record;
  s record;
  v_dif_id uuid;
  v_dif_lote uuid;
  v_dif_kg numeric;
  v_sig text;
begin
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then return jsonb_build_object('aplica', false); end if;
  select * into li from public.lineas_planta where id = t.linea_id;
  -- E1 (prueba de punta a punta): con el turno abierto solo se asienta a pedido del envasado (llenado parcial hasta ahora).
  if li.registro_produccion <> 'estimado' or (t.estado = 'abierto' and not coalesce(p_parcial, false)) then
    return jsonb_build_object('aplica', false);
  end if;

  e := public.calcular_estimado_turno(t.id);
  v_total := round(coalesce((e ->> 'total_kg')::numeric, 0), 1);
  v_mp := case when e ->> 'materia_prima_kg' is null then 0
               else round(greatest(0, (e ->> 'materia_prima_kg')::numeric - coalesce((e ->> 'consumo_registrado_kg')::numeric, 0)), 1) end;

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         (array_agg(silo_id) filter (where tipo = 'llenado'))[1], (array_agg(lote_id) filter (where tipo = 'llenado'))[1],
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_silo, v_old_lote, v_old_falta
    from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null;
  v_silo := coalesce(v_old_silo, li.silo_llenado_id);

  -- Mismo llenado y misma materia prima por receta (descontada + faltante): no se toca.
  -- E3 (M2): aditivos de la receta que faltan sobre lo pesado a mano.
  v_adit := round(coalesce((e ->> 'aditivos_por_receta_kg')::numeric, 0), 1);
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp - v_adit) < 0.05) or (not v_hay and v_total <= 0) then
    return jsonb_build_object('aplica', true, 'cambio', false);
  end if;

  -- Deshacer el asiento anterior.
  for ev in select * from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null for update loop
    if ev.tipo = 'llenado' and v_total > 0 and ev.silo_id = v_silo
       and exists (select 1 from public.lotes_producidos where id = ev.lote_id and silo_id = v_silo) then
      -- E1: el llenado vuelve al mismo lote: primero entra el nuevo y después sale el anterior, así lo que ya se
      -- envasó de ese lote no frena el recálculo (antes contaba dos veces lo envasado con el turno abierto).
      v_dif_id := ev.id; v_dif_lote := ev.lote_id; v_dif_kg := ev.kg;
      continue;
    end if;
    if ev.tipo = 'llenado' then
      select * into lt from public.lotes_producidos where id = ev.lote_id for update;
      if lt.saldo_kg < ev.kg then
        raise exception 'El silo % ya envasó parte de la harina estimada de este turno (lote %): el cambio no se puede recalcular. Regístrelo con un cierre de lote del silo.',
          (select codigo from public.silos where id = ev.silo_id), lt.codigo;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lt.id, 'anulacion_envasado', -ev.kg, ev.id, v_motivo);
      update public.lotes_producidos set kg_producidos = greatest(kg_producidos - ev.kg, 0) where id = lt.id;
    else
      for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = ev.id and tipo = 'consumo' loop
        insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
        values (m.lote_id, 'anulacion_consumo', -m.kg, ev.id, v_motivo);
      end loop;
    end if;
    update public.eventos_turno set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = ev.id;
  end loop;

  if v_total <= 0 then
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0);
  end if;
  if v_silo is null then
    -- Sin silo elegido: no se asienta (se avisa en el turno). Se asienta al elegirlo.
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0, 'falta_silo', true);
  end if;
  v_prod := li.producto_id;
  if v_prod is null then
    raise exception 'La línea % no tiene producto: asígnelo en Catálogos → Planta → Líneas.', li.nombre;
  end if;

  -- Llenado: el mismo lote del asiento anterior, o el lote del silo con saldo (el llenado en curso), o uno nuevo.
  select codigo, capacidad_kg into v_silo_codigo, v_cap from public.silos where id = v_silo for update;
  select * into lt from public.lotes_producidos where id = v_old_lote and silo_id = v_silo for update;
  if lt.id is null then
    select * into lt from public.lotes_producidos
     where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
     order by creado_en desc limit 1
     for update;
  end if;
  if lt.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id)
    values (v_prod, public.codigo_lote_planta(v_prod, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion', 'terminado',
            v_total, v_silo)
    returning * into lt;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + v_total where id = lt.id returning * into lt;
  end if;
  insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, nota, detalle)
  values (t.id, gen_random_uuid(), 'llenado', v_total, v_silo, lt.id, v_prod, true, true, 'Estimado por horas de extrusora',
          jsonb_build_array(jsonb_build_object('lote_id', lt.id, 'codigo', lt.codigo, 'kg', v_total, 'silo', v_silo_codigo,
                             'producto', (select nombre from public.productos where id = v_prod),
                             'factor', e -> 'factor', 'base_kg', e -> 'base_kg',
                             'marcha_h', (select coalesce(sum((x ->> 'marcha_h')::numeric), 0) from jsonb_array_elements(e -> 'extrusoras') x),
                             'extrusoras', e -> 'extrusoras',
                             'parcial', t.estado = 'abierto', 'hasta', e -> 'hasta')))
  returning id into v_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (lt.id, 'produccion', v_total, v_evento,
          'Llenado estimado turno ' || t.fecha || case when t.estado = 'abierto' then ' (parcial, al envasar)' else '' end);
  -- E1: ahora sale el llenado anterior del mismo lote.
  if v_dif_id is not null then
    select * into lt from public.lotes_producidos where id = v_dif_lote for update;
    if lt.saldo_kg < v_dif_kg then
      raise exception 'El silo % ya envasó parte de la harina estimada de este turno (lote %): el cambio no se puede recalcular. Regístrelo con un cierre de lote del silo.',
        v_silo_codigo, lt.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
    values (lt.id, 'anulacion_envasado', -v_dif_kg, v_dif_id, v_motivo);
    update public.lotes_producidos set kg_producidos = greatest(kg_producidos - v_dif_kg, 0) where id = lt.id;
    update public.eventos_turno set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = v_motivo where id = v_dif_id;
  end if;

  -- Materia prima por receta: primero HIS-EXT, luego soya.
  v_resta := v_mp;
  for s in select distinct silo_id from public.motivos_planta
            where destino = 'his_ext' and silo_id is not null and activo order by silo_id loop
    exit when v_resta <= 0;
    v_tomado := public.consumo_por_receta(t.id, s.silo_id, 'subproducto', v_resta);
    v_his := v_his + v_tomado;
    v_resta := v_resta - v_tomado;
  end loop;
  if v_resta > 0 then
    v_tomado := public.consumo_por_receta(t.id, li.silo_materia_prima_id, 'materia_prima', v_resta);
    v_soya := v_tomado;
    v_resta := v_resta - v_tomado;
  end if;
  -- E3 (M2): aditivos por receta, del silo o galpón de aditivos de la línea; lo que no alcanza queda como faltante.
  if v_adit > 0 then
    v_adit_tomado := public.consumo_por_receta(t.id, li.silo_aditivos_id, 'aditivo', v_adit);
    v_resta := greatest(v_resta, 0) + (v_adit - v_adit_tomado);
  end if;
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'aditivos_kg', v_adit_tomado, 'aditivos_receta_kg', v_adit,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_evento;

  -- E1: silo siguiente sugerido (el de menos harina entre los otros silos de producto de la línea).
  select s2.codigo into v_sig from public.silos s2
   where s2.linea_id = li.id and s2.activo and s2.id <> v_silo
   order by public.saldo_silo(s2.id), s2.codigo limit 1;
  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_silo_codigo, 'lote', lt.codigo,
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap, 'saldo_silo_kg', round(public.saldo_silo(v_silo), 1),
                            'silo_siguiente', v_sig,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'aditivos_kg', v_adit_tomado, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'sobre_capacidad', v_cap is not null and public.saldo_silo(v_silo) > v_cap);
end $function$;

CREATE OR REPLACE FUNCTION public.estimado_real_silo(p_silo uuid, p_cierre uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  k public.cierres_lote_silo;
  v_desde timestamptz;
  v_hasta timestamptz;
  v_estimado numeric;
  v_real numeric;
  v_base numeric;
  v_horas numeric;
  v_llenados integer;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  if p_cierre is not null then
    select * into k from public.cierres_lote_silo where id = p_cierre and silo_id = p_silo;
    if k.id is null then raise exception 'El cierre de lote no es de ese silo.'; end if;
    v_desde := k.desde;
    v_hasta := k.hasta;
  else
    select max(hasta) into v_desde from public.cierres_lote_silo where silo_id = p_silo and anulado_en is null;
    -- E3 (M5): el período en curso empieza también en el último corte quincenal aprobado que midió el silo.
    select greatest(v_desde, max(q.medido_en)) into v_desde
      from public.cortes_quincena q, jsonb_array_elements(q.silos) x
     where q.estado = 'aprobado' and x ->> 'silo_id' = p_silo::text;
    v_hasta := now();
  end if;

  select coalesce(sum(m.kg) filter (where m.tipo = 'produccion' or (m.tipo = 'anulacion_envasado' and e.tipo = 'llenado')), 0),
         - coalesce(sum(m.kg) filter (where m.tipo in ('consumo', 'anulacion_consumo')), 0)
    into v_estimado, v_real
    from public.movimientos_lote m
    join public.lotes_producidos l on l.id = m.lote_id
    left join public.eventos_turno e on e.id = m.evento_turno_id
   where l.silo_id = p_silo and (v_desde is null or m.creado_en > v_desde) and m.creado_en <= v_hasta;

  select coalesce(sum((e.detalle -> 0 ->> 'base_kg')::numeric), 0), coalesce(sum((e.detalle -> 0 ->> 'marcha_h')::numeric), 0), count(*)
    into v_base, v_horas, v_llenados
    from public.eventos_turno e
   where e.silo_id = p_silo and e.tipo = 'llenado' and e.anulado_en is null
     and (v_desde is null or e.registrado_en > v_desde) and e.registrado_en <= v_hasta;

  return jsonb_build_object(
    'desde', v_desde, 'hasta', case when p_cierre is not null then v_hasta end,
    'llenados', v_llenados, 'horas_extrusora', round(v_horas, 2),
    'estimado_kg', round(v_estimado, 1), 'real_kg', round(v_real, 1),
    'diferencia_kg', round(v_real - v_estimado, 1),
    'diferencia_pct', case when v_estimado > 0 then round((v_real - v_estimado) / v_estimado * 100, 1) end,
    'kg_por_hora', case when v_horas > 0 then round(v_real / v_horas, 1) end,
    -- E3 (M5): el factor solo sale de un cierre de lote (silo vacío): antes, «real» es solo lo envasado hasta ahora.
    'factor_propuesto', case when p_cierre is not null and v_base > 0 and v_real > 0 then round(v_real / v_base, 2) end);
end $function$;

CREATE OR REPLACE FUNCTION public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  ln public.lineas_planta;
  c public.cierres_dia_planta;
  v_pin jsonb;
  v_turnos uuid[];
  v_env numeric[];
  v_envasado numeric := 0;
  v_silo text;
  v_disp numeric;
  v_merma jsonb;
  v_mermas jsonb := '[]';
  v_motivos uuid[] := '{}';
  mo public.motivos_planta;
  v_kg numeric;
  v_destino text;
  v_descarte numeric := 0; v_his numeric := 0; v_repro numeric := 0;
  v_salida numeric;
  v_partes numeric[];
  v_turnos_json jsonb := '[]';
  v_lotes jsonb := '{}';
  t public.turnos_planta;
  t_ancla public.turnos_planta;
  v_ev uuid;
  v_falta numeric; v_sale numeric; v_detalle jsonb;
  l record;
  lm public.lotes_producidos;
  i integer;
  v_nombre text;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el cierre del día.' using errcode = '42501';
  end if;
  if p_uid is null then raise exception 'Falta el identificador del cierre.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('cierre_dia:' || p_linea::text || ':' || p_fecha::text, 0));
  select * into c from public.cierres_dia_planta where uid = p_uid;
  if c.id is not null then
    return jsonb_build_object('estado', 'repetido', 'cierre_id', c.id);
  end if;

  select * into ln from public.lineas_planta where id = p_linea;
  if ln.id is null then raise exception 'La línea no existe.'; end if;
  if not public.linea_cierre_dia(p_linea, p_fecha) then
    raise exception 'La línea «%» registra el consumo y las mermas en cada turno: no lleva cierre del día.', ln.nombre;
  end if;
  if p_fecha > (now() at time zone 'America/La_Paz')::date then
    raise exception 'No se cierra un día que todavía no empezó.';
  end if;
  if exists (select 1 from public.cierres_dia_planta where linea_id = p_linea and fecha = p_fecha and estado <> 'anulado') then
    raise exception 'El cierre del % ya está registrado.', to_char(p_fecha, 'DD/MM');
  end if;

  -- Turnos del día, en orden de inicio: todos cerrados.
  for t in select * from public.turnos_planta where linea_id = p_linea and fecha = p_fecha
            order by hora_inicio, abierto_en for update loop
    select nombre into v_nombre from public.turnos_plantilla where id = t.turno_id;
    if t.estado = 'abierto' then
      raise exception 'El turno % sigue abierto: ciérrelo antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t.correccion_hasta > now() then
      raise exception 'El turno % está en corrección: termine la corrección antes del cierre del día.', coalesce(v_nombre, '');
    end if;
    if t_ancla.id is null then t_ancla := t; end if;
    v_turnos := v_turnos || t.id;
    v_env := v_env || coalesce((select sum(kg) from public.eventos_turno
                                 where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0);
    v_envasado := v_envasado + v_env[array_length(v_env, 1)];
    v_turnos_json := v_turnos_json || jsonb_build_object('turno_id', t.id, 'nombre', v_nombre,
                                                         'envasado_kg', v_env[array_length(v_env, 1)]);
  end loop;
  if t_ancla.id is null then
    raise exception 'El % no tiene turnos registrados en «%».', to_char(p_fecha, 'DD/MM'), ln.nombre;
  end if;

  -- Mermas del día por motivo.
  if p_mermas is null or jsonb_typeof(p_mermas) <> 'array' then raise exception 'Faltan las mermas del día.'; end if;
  for v_merma in select * from jsonb_array_elements(p_mermas) loop
    begin
      v_kg := round(nullif(v_merma ->> 'kg', '')::numeric, 1);
      select * into mo from public.motivos_planta where id = nullif(v_merma ->> 'motivo_id', '')::uuid;
    exception when data_exception then
      raise exception 'Hay un dato mal escrito en las mermas: revise lo que escribió.';
    end;
    continue when v_kg is null or v_kg = 0;
    if mo.id is null or mo.tipo <> 'merma' or not mo.activo then raise exception 'Elija el motivo de cada merma.'; end if;
    if v_kg < 0 or v_kg > 200000 then raise exception 'Revise los kg de «%».', mo.nombre; end if;
    if mo.id = any (v_motivos) then raise exception 'El motivo «%» está dos veces.', mo.nombre; end if;
    v_motivos := v_motivos || mo.id;
    v_destino := coalesce(mo.destino, 'descarte');
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'kg', v_kg);
  end loop;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_salida then
    raise exception 'El silo % tiene % kg de soya; la salida del día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''))
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_salida, v_env);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima', 'Cierre del día (repartido)', c.id)
    returning id into v_ev;
    v_falta := v_partes[i];
    v_detalle := '[]';
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_ev, left('Cierre del día ' || to_char(p_fecha, 'DD/MM/YYYY'), 300));
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_lotes := jsonb_set(v_lotes, array[l.id::text],
                           jsonb_build_object('lote_id', l.id, 'codigo', l.codigo,
                                              'kg', coalesce((v_lotes -> l.id::text ->> 'kg')::numeric, 0) + v_sale));
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo,
        translate(to_char(v_falta, 'FM999,999,990.0'), ',.', '.,');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_ev;
  end loop;
  update public.cierres_dia_planta
     set lotes = coalesce((select jsonb_agg(x order by x ->> 'codigo') from jsonb_each(v_lotes) e(k, x)), '[]')
   where id = c.id;

  -- Mermas repartidas por turno; las que van a silo forman un lote del día (anclado al primer turno).
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    select * into mo from public.motivos_planta where id = (v_merma ->> 'motivo_id')::uuid;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_env);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id, 'Cierre del día (repartido)',
              v_merma ->> 'destino', c.id)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.envasar_turno(p_turno uuid, p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_uid uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_kg numeric;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_previo record;
  v_pin jsonb;
  v_vida integer;
  l public.lotes_producidos;
  v_id uuid;
  v_balanza numeric;
  v_origen text;
  v_silo uuid;
  v_silo_codigo text;
  v_con_silos boolean;
  v_disp numeric;
  v_falta numeric;
  v_sale numeric;
  v_origenes jsonb := '[]';
  lg record;
  lu public.lotes_producidos;
  v_cap numeric;
  v_ini timestamptz;
  v_h numeric;
  v_tope numeric;
  v_lleva numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
      -- T1b: peso de balanza del big bag (opcional; sin él queda «nominal»).
      v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    end if;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select e.id, e.lote_id, l2.codigo into v_previo
    from public.eventos_turno e left join public.lotes_producidos l2 on l2.id = e.lote_id where e.uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo.id, 'lote_id', v_previo.lote_id, 'codigo', v_previo.codigo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;
  if not exists (select 1 from public.productos_envasado_linea(t.linea_id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then raise exception 'Elija la presentación.'; end if;
  if v_pres = 'granel' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg envasados a granel.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
  else
    if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
    if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
    v_kg := v_unid * public.kg_por_unidad(v_pres);
    v_origen := 'nominal';
    if v_pres = 'big_bag_1200' and v_balanza is not null then
      if v_balanza < v_unid * public.kg_por_unidad(v_pres) * 0.7 or v_balanza > v_unid * public.kg_por_unidad(v_pres) * 1.3 then
        raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
          case when v_unid = 1 then '' else 's' end, replace(to_char(v_unid * public.kg_por_unidad(v_pres), 'FM999,999,990'), ',', '.');
      end if;
      v_kg := v_balanza;
      v_origen := 'pesado';
    end if;
  end if;
  if v_pres = 'granel' then v_origen := 'pesado'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  -- E3b: línea estimada con silos de producto: se elige de qué silo sale.
  v_con_silos := exists (select 1 from public.lineas_planta li where li.id = t.linea_id and li.registro_produccion = 'estimado')
             and exists (select 1 from public.silos s where s.linea_id = t.linea_id and s.activo);
  if v_con_silos then
    select codigo into v_silo_codigo from public.silos where id = v_silo and linea_id = t.linea_id and activo for update;
    if v_silo_codigo is null then raise exception 'Elija el silo de producto del que sale lo envasado.'; end if;
  else
    v_silo := null;
  end if;

  -- E3 (M7): lo envasado del turno no puede pasar la capacidad × horas del turno × 1,2 sin confirmarlo
  -- (un error de digitación registró 1.874 sacos en un turno de 8 h). En la harina lo envasado sale del silo.
  if not v_con_silos and not coalesce((p_datos ->> 'confirmar_exceso')::boolean, false) then
    select capacidad_kg_h into v_cap from public.lineas_planta where id = t.linea_id;
    if v_cap is not null then
      v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id))) at time zone 'America/La_Paz';
      v_h := greatest(1, extract(epoch from public.fin_turno_planta(t) - v_ini) / 3600);
      v_tope := round(v_cap * v_h * 1.2);
      select coalesce(sum(kg), 0) into v_lleva from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null;
      if v_lleva + v_kg > v_tope then
        raise exception 'Revise la cantidad: con este registro el turno llevaría % kg envasados y la línea da como máximo % kg en % h. Si es correcto, marque «Confirmo la cantidad» y registre de nuevo.',
          translate(to_char(v_lleva + v_kg, 'FM999,999,990'), ',', '.'), translate(to_char(v_tope, 'FM999,999,990'), ',', '.'),
          replace(rtrim(rtrim(to_char(round(v_h, 1), 'FM990.0'), '0'), '.'), '.', ',');
      end if;
    end if;
  end if;

  -- T2a: firma vigente (30 minutos) o PIN.
  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lote del turno para ese producto y presentación, mientras siga sin liberar.
  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = v_producto and presentacion = v_pres and clase = 'terminado'
     and estado in ('en_produccion', 'en_analisis')
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    select vida_util_dias into v_vida from public.productos where id = v_producto;
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                         unidades_producidas, kg_producidos, turno_id)
    values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, t.fecha + v_vida, v_pres, 'en_analisis',
            'produccion', 'terminado', v_unid, v_kg, t.id)
    returning * into l;
  else
    update public.lotes_producidos
       set unidades_producidas = case when v_pres = 'granel' then null else unidades_producidas + v_unid end,
           kg_producidos = kg_producidos + v_kg
     where id = l.id;
  end if;

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen, silo_id)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen, v_silo)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);

  if v_con_silos then
    -- E1: con el turno abierto, lo producido hasta ahora entra al silo que se está llenando antes de envasar de él
    -- (sin esto el silo estaba vacío, lo envasado entraba como ajuste y al cerrar volvía a entrar con el llenado).
    if t.estado = 'abierto' and (v_silo = (select silo_llenado_id from public.lineas_planta where id = t.linea_id)
        or exists (select 1 from public.eventos_turno where turno_id = t.id and tipo = 'llenado' and asiento_estimado
                    and anulado_en is null and silo_id = v_silo)) then
      perform public.asentar_estimado_turno(t.id, true);
    end if;
    -- Sale del silo por orden de llenado. Si el silo tiene menos que lo envasado, lo estimado se quedó corto:
    -- la diferencia entra como ajuste al lote en curso (o a uno nuevo) y se ve en el cierre de lote.
    select coalesce(sum(q.saldo_kg), 0) into v_disp
      from (select saldo_kg from public.lotes_producidos
             where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             order by id for update) q;
    if v_disp < v_kg then
      select * into lu from public.lotes_producidos
       where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel'
       order by creado_en desc limit 1 for update;
      if lu.id is null or (lu.saldo_kg = 0 and exists (select 1 from public.cierres_lote_silo
                                                         where silo_id = v_silo and anulado_en is null and hasta > lu.creado_en)) then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_producto, public.codigo_lote_planta(v_producto, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion',
                'terminado', 0, v_silo)
        returning * into lu;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, evento_turno_id, motivo)
      values (lu.id, 'ajuste', 'otro', round(v_kg - v_disp, 1), v_id,
              left(format('Envasado mayor que lo estimado en %s (turno %s)', v_silo_codigo, to_char(t.fecha, 'DD/MM')), 300));
    end if;
    v_falta := v_kg;
    for lg in select id, codigo, saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
               order by creado_en, codigo
               for update loop
      exit when v_falta <= 0;
      v_sale := least(lg.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lg.id, 'consumo', -v_sale, v_id, 'Envasado turno ' || t.fecha || ' (lote ' || l.codigo || ')');
      v_origenes := v_origenes || jsonb_build_object('lote_id', lg.id, 'codigo', lg.codigo, 'kg', v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    update public.eventos_turno
       set detalle = jsonb_set(jsonb_set(detalle, '{0,silo}', to_jsonb(v_silo_codigo)), '{0,origen}', v_origenes)
     where id = v_id;
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;

-- M1 · Hora desde la que corrió la línea (HH:MM), para un turno abierto tarde. Con el turno cerrado se reasienta.
CREATE OR REPLACE FUNCTION public.fijar_marcha_turno(p_turno uuid, p_hora time)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_ini timestamptz;
  v_fin timestamptz;
  v_desde timestamptz;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anotan la marcha del turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  if not exists (select 1 from public.lineas_planta where id = t.linea_id and registro_produccion = 'estimado') then
    raise exception 'La hora de marcha es solo para líneas con producción estimada.';
  end if;
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id))) at time zone 'America/La_Paz';
  v_fin := public.fin_turno_planta(t);
  if p_hora is null then
    v_desde := null;
  else
    v_desde := (t.fecha + p_hora) at time zone 'America/La_Paz';
    if v_desde < v_ini then v_desde := v_desde + interval '1 day'; end if;
    if v_desde > v_fin then
      raise exception 'La hora de marcha debe estar dentro del turno (de % a %).',
        to_char(v_ini at time zone 'America/La_Paz', 'HH24:MI'), to_char(v_fin at time zone 'America/La_Paz', 'HH24:MI');
    end if;
    if v_desde = v_ini then v_desde := null; end if;
  end if;
  update public.turnos_planta set marcha_desde = v_desde where id = t.id;
  if t.estado <> 'abierto' then perform public.asentar_estimado_turno(t.id); end if;
  return jsonb_build_object('estado', 'ok', 'marcha_desde', v_desde);
end $function$;
revoke execute on function public.fijar_marcha_turno(uuid, time) from public, anon;
grant execute on function public.fijar_marcha_turno(uuid, time) to authenticated;

-- M2 · Silo o galpón de aditivos de la línea.
CREATE OR REPLACE FUNCTION public.guardar_silo_aditivos(p_linea uuid, p_silo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la receta de la línea.' using errcode = '42501';
  end if;
  if p_silo is not null and not exists (select 1 from public.silos where id = p_silo and activo) then
    raise exception 'Elija un silo activo.';
  end if;
  update public.lineas_planta set silo_aditivos_id = p_silo where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $function$;
revoke execute on function public.guardar_silo_aditivos(uuid, uuid) from public, anon;
grant execute on function public.guardar_silo_aditivos(uuid, uuid) to authenticated;
