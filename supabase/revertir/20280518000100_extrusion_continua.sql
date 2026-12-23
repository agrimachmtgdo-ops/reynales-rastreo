-- Vuelve atrás la migración 20280518000100. Si algún turno ya registró fórmulas o ingredientes, NO se revierte: se perdería
-- cómo se midió cada consumo y cambiaría su cálculo.
do $$
begin
  if exists (select 1 from public.incorporaciones_ingrediente) or exists (select 1 from public.turno_formulas)
     or exists (select 1 from public.lineas_planta where ingredientes_desde is not null) then
    raise exception 'Ya hay turnos con ingredientes registrados o la línea está activada: esta migración no se revierte.';
  end if;
end $$;
create or replace function public.calcular_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  h jsonb;
  v_ini_horario timestamptz;
  v_adit_receta numeric;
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
  v_pct numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  -- Fase 1: el factor vigente al abrir el turno (un corte quincenal posterior no cambia este turno).
  l.factor_capacidad := coalesce(t.factor_capacidad, l.factor_capacidad);
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  -- Plan harina: horas de cada extrusora desde el horómetro (si se leyó al cerrar) o horario − paradas.
  h := public.horas_equipos_turno(t.id);
  v_turno_h := (h ->> 'turno_h')::numeric;
  v_ini_horario := (h ->> 'inicio_horario')::timestamptz;
  select coalesce(jsonb_agg(x || jsonb_build_object(
           'kg', round((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric * l.factor_capacidad, 1))
         order by x ->> 'nombre'), '[]')
    into v_ext
    from jsonb_array_elements(h -> 'equipos') x
   where coalesce((x ->> 'capacidad_kg_h')::numeric, 0) > 0;
  v_total := coalesce((select sum((x ->> 'kg')::numeric) from jsonb_array_elements(v_ext) x), 0);
  -- Lo que darían las horas a la capacidad nominal (sin factor): base para proponer el factor en cada cierre de lote.
  v_base := coalesce((select sum((x ->> 'marcha_h')::numeric * (x ->> 'capacidad_kg_h')::numeric) from jsonb_array_elements(v_ext) x), 0);

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null and not asiento_estimado;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  -- Plan harina (Ronald, 13-dic): los aditivos varían de turno a turno: cuentan solo los pesados y registrados.
  -- La receta queda como referencia (aviso si la proporción se aleja más de 3 puntos).
  if l.aditivos_receta_pct is not null then
    v_adit_receta := round(v_total * l.aditivos_receta_pct / 100, 1);
  end if;
  v_pct := case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', h -> 'desde', 'hasta', h -> 'hasta', 'turno_h', v_turno_h,
    'inicio_horario', v_ini_horario, 'abierto_en', t.abierto_en, 'marcha_desde', t.marcha_desde,
    'abierto_tarde', t.abierto_en > v_ini_horario + interval '1 hour',
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'con_horometro', exists (select 1 from jsonb_array_elements(v_ext) x where (x ->> 'horometro')::boolean),
    'total_kg', round(v_total, 1),
    'base_kg', round(v_base, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', v_pct,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'aditivos_receta_kg', v_adit_receta, 'aditivos_por_receta_kg', 0,
    'aditivos_fuera_receta', l.aditivos_receta_pct is not null and v_pct is not null and abs(v_pct - l.aditivos_receta_pct) > 3,
    'silo_aditivos', (select codigo from public.silos where id = l.silo_aditivos_id),
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $function$;
create or replace function public.asentar_estimado_turno_base(p_turno uuid, p_parcial boolean)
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
  v_old_falta numeric;
  v_hay boolean;
  v_prod uuid;
  v_evento uuid;
  v_primero uuid;
  v_motivo text := 'Recalculado: cambió el estimado del turno';
  lt public.lotes_producidos;
  ev record;
  m record;
  s record;
  -- P4 · llenado en cascada: los silos de producto de la línea en su orden (código), con capacidad y saldo.
  v_ids uuid[] := '{}';
  v_cod text[] := '{}';
  v_cap numeric[] := '{}';
  v_sal numeric[] := '{}';      -- saldo del silo SIN lo de este turno, más lo que el reparto nuevo le pone
  v_viejo_kg numeric[] := '{}'; -- lo que el asiento anterior puso en cada silo
  v_viejo_lote uuid[] := '{}';
  v_nuevo numeric[] := '{}';    -- lo que pone el reparto nuevo en cada silo
  v_orden int[] := '{}';        -- orden de llenado: primero los silos del asiento anterior, después los nuevos
  v_n int;
  v_i int;
  v_j int;
  v_act int;
  v_sig int;
  v_falta numeric;
  v_toma numeric;
  v_lugar numeric;
  v_llenos boolean := false;
  v_viejos uuid[];
  v_reparto jsonb := '[]';
  v_llenando int;
  v_ya_envasado numeric := 0;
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
  -- Ajuste de envasado: lo que este turno produjo y ya salió en sacos por un ajuste de envasado (turno registrado
  -- después del envasado) no entra otra vez al silo. La materia prima sí se descuenta completa.
  v_ya_envasado := public.absorber_ajustes_envasado(t.id, v_total, e);
  v_total := round(greatest(v_total - v_ya_envasado, 0), 1);
  v_mp := case when e ->> 'materia_prima_kg' is null then 0
               else round(greatest(0, (e ->> 'materia_prima_kg')::numeric - coalesce((e ->> 'consumo_registrado_kg')::numeric, 0)), 1) end;
  v_adit := round(coalesce((e ->> 'aditivos_por_receta_kg')::numeric, 0), 1);

  select count(*) > 0, coalesce(sum(kg) filter (where tipo = 'llenado'), 0), coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric) filter (where tipo = 'llenado'), 0)
    into v_hay, v_old_llen, v_old_mp, v_old_falta
    from public.eventos_turno where turno_id = t.id and asiento_estimado and anulado_en is null;

  -- Silos de la cascada: los de producto de la línea (activos), el que figura en uso y los del asiento anterior.
  for s in select x.id, x.codigo, x.capacidad_kg from public.silos x
            where (x.linea_id = li.id and x.activo) or x.id = li.silo_llenado_id
               or x.id in (select silo_id from public.eventos_turno
                            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado')
            order by x.codigo for update of x loop
    v_ids := v_ids || s.id; v_cod := v_cod || s.codigo; v_cap := v_cap || s.capacidad_kg;
    v_viejo_kg := v_viejo_kg || 0::numeric; v_viejo_lote := v_viejo_lote || null::uuid; v_nuevo := v_nuevo || 0::numeric;
  end loop;
  v_n := coalesce(array_length(v_ids, 1), 0);
  -- Asiento anterior por silo, en el orden en que se llenó.
  for s in select silo_id, sum(kg) as kg, (array_agg(lote_id order by registrado_en))[1] as lote, min(registrado_en) as desde
             from public.eventos_turno
            where turno_id = t.id and asiento_estimado and anulado_en is null and tipo = 'llenado'
            group by silo_id order by min(registrado_en), min((detalle -> 0 ->> 'orden')::int) loop
    v_i := array_position(v_ids, s.silo_id);
    v_viejo_kg[v_i] := s.kg; v_viejo_lote[v_i] := s.lote;
    v_orden := v_orden || v_i;
  end loop;

  -- Mismo llenado y misma materia prima (descontada + faltante): no se toca; se devuelve el asiento vigente.
  -- Un asiento anterior a la cascada que dejó un silo sobre su capacidad se reparte aunque el estimado no cambie.
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp - v_adit) < 0.05
      and not exists (select 1 from unnest(v_orden) o(i)
                       where v_cap[o.i] is not null and public.saldo_silo(v_ids[o.i]) > v_cap[o.i] + 0.5
                         and public.silo_siguiente_llenado(li.id, v_ids[o.i]) is not null))
     or (not v_hay and v_total <= 0) then
    if v_hay and cardinality(v_orden) > 0 then
      for v_j in 1 .. cardinality(v_orden) loop
        v_i := v_orden[v_j];
        v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', v_viejo_kg[v_i],
                                                     'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_i]));
      end loop;
      v_act := v_orden[cardinality(v_orden)];
      return jsonb_build_object('aplica', true, 'cambio', false, 'llenado_kg', v_old_llen, 'silo', v_cod[v_act],
                                'lote', (select codigo from public.lotes_producidos where id = v_viejo_lote[v_act]),
                                'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                                'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                                'llenando', (select codigo from public.silos where id = li.silo_llenado_id),
                                'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                                'faltante_kg', round(v_old_falta, 1), 'reparto', v_reparto,
                                'todos_llenos', public.silos_llenos_linea(li.id),
                                'sobre_capacidad', public.silos_llenos_linea(li.id));
    end if;
    return jsonb_build_object('aplica', true, 'cambio', false);
  end if;

  v_prod := li.producto_id;
  if v_total > 0 and v_n > 0 and v_prod is null then
    raise exception 'La línea % no tiene producto: asígnelo en Catálogos → Planta → Líneas.', li.nombre;
  end if;

  -- Reparto nuevo. Se respeta lo que ya entró en cada silo (el pasado no cambia de silo).
  for v_i in 1 .. v_n loop
    v_sal := v_sal || (public.saldo_silo(v_ids[v_i]) - v_viejo_kg[v_i]);
  end loop;
  -- Lo que ya entró se respeta hasta la capacidad de cada silo (un asiento anterior que pasó la capacidad, de antes
  -- de la cascada, se reparte ahora: el exceso sigue al siguiente silo).
  v_toma := 0;  -- lo que se conserva del asiento anterior
  foreach v_i in array v_orden loop
    v_lugar := case when v_cap[v_i] is null then v_viejo_kg[v_i] else greatest(v_cap[v_i] - v_sal[v_i], 0) end;
    v_nuevo[v_i] := least(v_viejo_kg[v_i], v_lugar);
    v_sal[v_i] := v_sal[v_i] + v_nuevo[v_i];
    v_toma := v_toma + v_nuevo[v_i];
  end loop;
  if cardinality(v_orden) > 0 and v_total >= v_toma then
    --  · si el estimado sube, lo que falta entra al último silo que se llenaba y sigue en cascada;
    v_falta := v_total - v_toma;
    v_act := v_orden[cardinality(v_orden)];
  elsif cardinality(v_orden) > 0 then
    --  · si baja, sale primero del último silo que se llenó.
    v_falta := 0;
    v_toma := v_toma - v_total;
    for v_j in reverse cardinality(v_orden) .. 1 loop
      v_i := v_orden[v_j];
      v_lugar := least(v_nuevo[v_i], v_toma);
      v_nuevo[v_i] := v_nuevo[v_i] - v_lugar; v_sal[v_i] := v_sal[v_i] - v_lugar;
      v_toma := v_toma - v_lugar;
    end loop;
    v_act := null;
  else
    v_falta := v_total;
    v_act := coalesce(array_position(v_ids, li.silo_llenado_id), case when v_n > 0 then 1 end);
    if v_act is not null then v_orden := v_orden || v_act; end if;
  end if;
  -- Cascada: llena el silo actual hasta su capacidad y pasa al siguiente (el primero vacío en orden; si no hay vacío,
  -- el primero con lugar). El operador no elige. Si los silos están llenos, lo que sobra queda en el último y se avisa.
  while v_falta > 0 and v_act is not null loop
    v_lugar := case when v_cap[v_act] is null then v_falta else greatest(v_cap[v_act] - v_sal[v_act], 0) end;
    v_toma := least(v_lugar, v_falta);
    v_nuevo[v_act] := v_nuevo[v_act] + v_toma; v_sal[v_act] := v_sal[v_act] + v_toma; v_falta := v_falta - v_toma;
    exit when v_falta <= 0;
    v_sig := null;
    for v_i in 1 .. v_n loop
      if not v_i = any (v_orden) and v_sal[v_i] <= 0.5 then v_sig := v_i; exit; end if;
    end loop;
    if v_sig is null then
      for v_i in 1 .. v_n loop
        if not v_i = any (v_orden) and (v_cap[v_i] is null or v_sal[v_i] < v_cap[v_i]) then v_sig := v_i; exit; end if;
      end loop;
    end if;
    if v_sig is null then
      v_llenos := true;
      v_nuevo[v_act] := v_nuevo[v_act] + v_falta; v_sal[v_act] := v_sal[v_act] + v_falta; v_falta := 0;
      exit;
    end if;
    v_orden := v_orden || v_sig;
    v_act := v_sig;
  end loop;

  -- Lo del asiento anterior se guarda para sacarlo DESPUÉS de que entre el nuevo (E1: lo ya envasado no frena).
  select coalesce(array_agg(id), '{}') into v_viejos from public.eventos_turno
   where turno_id = t.id and asiento_estimado and anulado_en is null;
  perform 1 from public.eventos_turno where id = any (v_viejos) for update;

  if v_total > 0 and v_n = 0 then
    -- Sin silo de producto: no se asienta (se avisa en el turno). Se asienta al marcar los silos.
    v_orden := '{}';
  end if;

  -- Llenados nuevos, uno por silo: el mismo lote del asiento anterior, o el lote a granel del día con saldo, o uno nuevo.
  if cardinality(v_orden) > 0 and v_total > 0 then
    foreach v_i in array v_orden loop
      continue when v_nuevo[v_i] <= 0;
      lt := null;
      select * into lt from public.lotes_producidos where id = v_viejo_lote[v_i] and silo_id = v_ids[v_i] for update;
      if lt.id is null then
        select * into lt from public.lotes_producidos
         where silo_id = v_ids[v_i] and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
           and fecha_produccion = t.fecha  -- E4 (B3): un lote a granel por día de llenado
         order by creado_en desc limit 1
         for update;
      end if;
      if lt.id is null then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_prod, public.codigo_lote_planta(v_prod, t.fecha), t.fecha, 'granel', 'en_produccion', 'produccion', 'terminado',
                round(v_nuevo[v_i], 1), v_ids[v_i])
        returning * into lt;
      else
        update public.lotes_producidos set kg_producidos = kg_producidos + round(v_nuevo[v_i], 1) where id = lt.id returning * into lt;
      end if;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, producto_id, estimada, asiento_estimado, nota, detalle)
      values (t.id, gen_random_uuid(), 'llenado', round(v_nuevo[v_i], 1), v_ids[v_i], lt.id, v_prod, true, true,
              'Estimado por horas de extrusora' || case when cardinality(v_orden) > 1 then ' (llenado en cascada)' else '' end,
              jsonb_build_array(jsonb_build_object('lote_id', lt.id, 'codigo', lt.codigo, 'kg', round(v_nuevo[v_i], 1), 'silo', v_cod[v_i],
                                 'producto', (select nombre from public.productos where id = v_prod),
                                 'factor', e -> 'factor', 'base_kg',
                                   case when v_primero is null then e -> 'base_kg' else '0'::jsonb end,
                                 'marcha_h', case when v_primero is null
                                   then (select coalesce(sum((x ->> 'marcha_h')::numeric), 0) from jsonb_array_elements(e -> 'extrusoras') x) else 0 end,
                                 'extrusoras', case when v_primero is null then e -> 'extrusoras' else '[]'::jsonb end,
                                 'total_turno_kg', v_total, 'ya_envasado_kg', v_ya_envasado, 'orden', jsonb_array_length(v_reparto) + 1,
                                 'parcial', t.estado = 'abierto', 'hasta', e -> 'hasta')))
      returning id into v_evento;
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (lt.id, 'produccion', round(v_nuevo[v_i], 1), v_evento,
              'Llenado estimado turno ' || t.fecha || case when t.estado = 'abierto' then ' (parcial, al envasar)' else '' end);
      v_primero := coalesce(v_primero, v_evento);
      v_reparto := v_reparto || jsonb_build_object('silo', v_cod[v_i], 'kg', round(v_nuevo[v_i], 1), 'lote', lt.codigo);
    end loop;
  end if;

  -- Ahora sale el asiento anterior (llenados y consumos de materia prima).
  for ev in select * from public.eventos_turno where id = any (v_viejos) order by registrado_en loop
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
  if v_primero is null then
    return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', 0, 'falta_silo', true);
  end if;

  -- Materia prima por receta: primero HIS-EXT, luego soya (va con el primer llenado del turno).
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
  if v_adit > 0 then
    v_adit_tomado := public.consumo_por_receta(t.id, li.silo_aditivos_id, 'aditivo', v_adit);
    v_resta := greatest(v_resta, 0) + (v_adit - v_adit_tomado);
  end if;
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'aditivos_kg', v_adit_tomado, 'aditivos_receta_kg', v_adit,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_primero;

  -- El silo que se está llenando pasa solo: el último del reparto, o el siguiente si ese quedó lleno.
  v_act := null;
  foreach v_i in array v_orden loop
    if v_nuevo[v_i] > 0 then v_act := v_i; end if;
  end loop;
  v_llenando := v_act;
  if v_cap[v_act] is not null and public.saldo_silo(v_ids[v_act]) >= v_cap[v_act] then
    v_llenando := coalesce(array_position(v_ids, public.silo_siguiente_llenado(li.id, v_ids[v_act])), v_act);
  end if;
  -- Solo lo mueve el turno más reciente con llenado: recalcular un turno anterior no hace retroceder la cascada.
  if not exists (select 1 from public.eventos_turno e2 join public.turnos_planta t2 on t2.id = e2.turno_id
                  where t2.linea_id = li.id and t2.id <> t.id and t2.abierto_en > t.abierto_en
                    and e2.tipo = 'llenado' and e2.asiento_estimado and e2.anulado_en is null) then
    update public.lineas_planta set silo_llenado_id = v_ids[v_llenando] where id = li.id and silo_llenado_id is distinct from v_ids[v_llenando];
  else
    v_llenando := array_position(v_ids, li.silo_llenado_id);
  end if;

  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_cod[v_act],
                            'lote', v_reparto -> -1 ->> 'lote',
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap[v_act],
                            'saldo_silo_kg', round(public.saldo_silo(v_ids[v_act]), 1),
                            'llenando', case when v_llenando is not null then v_cod[v_llenando] end,
                            'silo_siguiente', (select codigo from public.silos where id = public.silo_siguiente_llenado(li.id, v_ids[v_act])),
                            'reparto', v_reparto,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'aditivos_kg', v_adit_tomado, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'todos_llenos', v_llenos, 'sobre_capacidad', v_llenos,
                            'ya_envasado_kg', v_ya_envasado);
end $function$;
create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid; v_clase text; v_silo uuid; v_lote uuid; v_kg numeric;
  t public.turnos_planta;
  l public.lineas_planta;
  v_disponible numeric;
  v_codigo text;
  v_falta numeric;
  v_r jsonb;
  v_aviso text;
begin
  if not public.opera_planta() or coalesce(p_evento ->> 'tipo', '') <> 'consumo' then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
  exception when data_exception then
    return public.registrar_evento_turno_base(p_turno, p_evento);   -- la base da el mensaje del dato mal escrito
  end;
  -- Envío repetido: lo resuelve la base sin volver a controlar.
  if v_uid is null or v_silo is null or v_kg is null or v_kg <= 0
     or exists (select 1 from public.eventos_turno where uid = v_uid) then
    return public.registrar_evento_turno_base(p_turno, p_evento);
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then return public.registrar_evento_turno_base(p_turno, p_evento); end if;
  select * into l from public.lineas_planta where id = t.linea_id;

  if v_clase = 'materia_prima' and l.silo_materia_prima_id is not null and v_silo <> l.silo_materia_prima_id then
    raise exception 'La soya de la línea % sale del silo %: elija ese silo.',
      l.nombre, (select codigo from public.silos where id = l.silo_materia_prima_id);
  end if;
  if v_clase = 'aditivo' and cardinality(l.silos_aditivos) > 0 and not (v_silo = any (l.silos_aditivos)) then
    raise exception 'Los aditivos de la línea % salen de %: elija uno de esos silos.',
      l.nombre, (select string_agg(codigo, ', ' order by codigo) from public.silos where id = any (l.silos_aditivos));
  end if;

  -- Aditivo pesado en planta: su peso real se registra aunque pase el saldo del sistema.
  if v_clase = 'aditivo' and v_lote is null then
    select coalesce(sum(saldo_kg), 0) into v_disponible
      from public.lotes_producidos
     where silo_id = v_silo and clase = 'aditivo' and estado = 'liberado' and saldo_kg > 0;
    if v_kg > v_disponible then
      select codigo into v_codigo from public.silos where id = v_silo;
      if v_disponible <= 0 then
        raise exception 'El silo % no tiene aditivo en el sistema: registre primero la recepción del aditivo y después su peso real.', coalesce(v_codigo, '');
      end if;
      v_r := public.registrar_evento_turno_base(p_turno, jsonb_set(p_evento, '{kg}', to_jsonb(v_disponible)));
      if v_r ->> 'estado' = 'ok' then
        v_falta := v_kg - v_disponible;
        v_aviso := format('El peso real (%s kg) pasa el saldo del sistema en %s (%s kg): faltan %s kg por registrar en la recepción del aditivo.',
          replace(trim_scale(v_kg)::text, '.', ','), v_codigo, replace(trim_scale(v_disponible)::text, '.', ','), replace(trim_scale(v_falta)::text, '.', ','));
        update public.eventos_turno
           set kg = v_kg, nota = left(concat_ws(' · ', nota, v_aviso), 500)
         where id = (v_r ->> 'evento_id')::uuid;
        -- Línea estimada con el turno cerrado: el asiento se recalcula con el peso real.
        if l.registro_produccion = 'estimado' and t.estado <> 'abierto' then
          perform public.asentar_estimado_turno(t.id);
        end if;
        v_r := v_r || jsonb_build_object('aviso', v_aviso, 'faltante_kg', v_falta);
      end if;
      return v_r;
    end if;
  end if;

  return public.registrar_evento_turno_base(p_turno, p_evento);
end $function$;
create or replace function public.alertas_rojas_turno_interna(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  ln public.lineas_planta;
  p record;
  v jsonb := '[]';
  v_tol_min numeric := coalesce(public.control_valor('horometro_dentro_turno', 30), 30);
  v_margen numeric := public.control_valor('aprobar_balance_fuera', 2);
  v_horo text;
  o jsonb;
  v_factores text;
  v_entra numeric; v_sale numeric; v_dif numeric; v_tol numeric;
begin
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or t.cerrado_en is null then return v; end if;
  select * into ln from public.lineas_planta where id = t.linea_id;
  select * into p from public.periodo_turno_real(t);

  -- Horómetro mayor que la duración (datos imposibles).
  select string_agg(q.nombre || ' ' || public.num_es(h.cierre - h.apertura, 'FM999G990.09') || ' h', ', ' order by q.nombre)
    into v_horo
    from public.lecturas_horometro_turno h join public.equipos_planta q on q.id = h.equipo_id
   where h.turno_id = t.id and (h.cierre - h.apertura) * 60 > p.minutos + v_tol_min;
  if v_horo is not null then
    v := v || jsonb_build_object('clave', 'aprobar_horometro_imposible', 'nivel', 'rojo',
      'bloquea', public.control_activo('aprobar_horometro_imposible'),
      'texto', 'Horómetro mayor que el turno: ' || v_horo || ' en un turno de ' || public.num_es(round(p.minutos / 60, 2), 'FM990.09')
               || ' h (' || round(p.minutos) || ' min, de ' || to_char(p.inicio at time zone 'America/La_Paz', 'HH24:MI')
               || ' a ' || to_char(p.fin at time zone 'America/La_Paz', 'HH24:MI') || ')');
  end if;

  -- OEE con un factor sobre 100 %.
  o := public.oee_turnos_todos(array[t.id]);
  if o is not null then
    select string_agg(x.nombre || ' ' || public.num_es(x.v, 'FM999G990.0') || ' %', ', ') into v_factores
      from (values ('disponibilidad', (o ->> 'disponibilidad_pct')::numeric), ('desempeño', (o ->> 'desempeno_pct')::numeric),
                   ('calidad', (o ->> 'calidad_pct')::numeric)) x(nombre, v)
     where x.v > 100;
    if v_factores is not null then
      v := v || jsonb_build_object('clave', 'aprobar_oee_imposible', 'nivel', 'rojo',
        'bloquea', public.control_activo('aprobar_oee_imposible'),
        'texto', 'OEE imposible: ' || v_factores || ' (no puede pasar de 100 %; revise horómetro, paradas y capacidad)');
    end if;
  end if;

  -- Balance del turno en rojo (las líneas con cierre del día cuadran con el día).
  if not public.linea_cierre_dia(t.linea_id, t.fecha) then
    select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
           coalesce(sum(kg) filter (where (tipo = 'envasado' and ln.registro_produccion is distinct from 'estimado')
                                       or (tipo = 'llenado' and ln.registro_produccion = 'estimado')
                                       or tipo = 'transferencia'
                                       or (tipo = 'merma' and coalesce(destino, '') <> 'reproceso')), 0)
      into v_entra, v_sale
      from public.eventos_turno where turno_id = t.id and anulado_en is null;
    v_tol := coalesce(ln.tolerancia_turno_pct, public.config_numero('turnos_tolerancia_pct', 3));
    if v_entra > 0 then
      v_dif := round((v_entra - v_sale) / v_entra * 100, 2);
      if abs(v_dif) > v_tol + v_margen then
        v := v || jsonb_build_object('clave', 'aprobar_balance_fuera', 'nivel', 'rojo',
          'bloquea', public.control_activo('aprobar_balance_fuera'),
          'texto', 'Balance en rojo: diferencia ' || case when v_dif > 0 then '+' else '' end || public.num_es(v_dif, 'FM999G990.0')
                   || ' % (tolerancia ±' || public.num_es(v_tol, 'FM990.09') || ' %, rojo desde ±' || public.num_es(v_tol + v_margen, 'FM990.09') || ' %)');
      end if;
    end if;
  end if;
  return v;
end $function$;
create or replace function public.faltantes_cierre_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  v_horas jsonb;
  v_adit jsonb;
begin
  select * into t from public.turnos_planta where id = p_turno;
  -- Fase 0: solo quien lee planta (o una función de la base, como cerrar_turno) ve lo que falta.
  if t.id is null or not (public.lee_planta() or public.es_llamada_interna()) or not public.cierre_con_datos_reales(t.linea_id) then
    return jsonb_build_object('aplica', false, 'horas', '[]'::jsonb, 'aditivos', '[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('equipo_id', q.id, 'nombre', q.nombre) order by q.nombre), '[]')
    into v_horas
    from public.equipos_planta q
   where q.linea_id = t.linea_id and q.activo and coalesce(q.capacidad_kg_h, 0) > 0
     and not exists (select 1 from public.horas_efectivas_turno h where h.turno_id = t.id and h.equipo_id = q.id)
     -- Aprobación excepcional: horas históricas inexistentes, autorizadas por Gerencia para ese turno.
     and not public.turno_sin_horas_historicas(t.id);
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo,
           'producto', coalesce(p.nombre, (select string_agg(distinct pr.nombre, ', ') from public.lotes_producidos lp
                                             join public.productos pr on pr.id = lp.producto_id
                                            where lp.silo_id = s.id and lp.clase = 'aditivo'), s.nombre, s.codigo))
         order by s.codigo), '[]')
    into v_adit
    from public.lineas_planta l
    cross join lateral unnest(l.silos_aditivos) as x(silo_id)
    join public.silos s on s.id = x.silo_id and s.activo
    left join public.productos p on p.id = s.producto_id
   where l.id = t.linea_id
     and not exists (select 1 from public.eventos_turno e
                      where e.turno_id = t.id and e.tipo = 'consumo' and e.clase = 'aditivo' and e.silo_id = s.id
                        and e.anulado_en is null and not coalesce(e.asiento_estimado, false) and e.kg > 0);
  return jsonb_build_object('aplica', true, 'horas', v_horas, 'aditivos', v_adit);
end $function$;
drop trigger formulacion_versiones_inmutable on public.formulacion_versiones;
drop trigger formulacion_ingredientes_inmutable on public.formulacion_ingredientes;
do $$
declare f record;
begin
  for f in select oid::regprocedure as firma from pg_proc where pronamespace = 'public'::regnamespace and proname = any (array['trg_formulacion_inmutable', 'linea_usa_ingredientes', 'formula_autoriza', 'formula_edita', 'rendimiento_mezcla_en', 'big_bag_saldo', 'turno_origenes_soya', 'turno_destinos', 'turno_ingredientes_abierto', 'incorporar_ingrediente', 'corregir_incorporacion', 'ingrediente_sin_uso', 'turno_fijar_formula', 'turno_fijar_silo_soya', 'turno_fijar_silo_destino', 'turno_periodos_formula', 'turno_ingredientes_ver', 'turno_balance_extrusion', 'turno_trazabilidad_mezcla', 'formulacion_guardar', 'formulacion_composicion', 'formulacion_revision', 'formulacion_decidir', 'rendimiento_mezcla_proponer', 'rendimiento_mezcla_decidir', 'presentacion_guardar', 'big_bag_registrar', 'big_bag_evaluar', 'big_bag_anular', 'big_bags_ver', 'composicion_registrar', 'alergenos_guardar', 'valoracion_guardar', 'valoraciones_ver', 'valoracion_decidir', 'formulacion_costo', 'silos_conciliacion', 'turnos_consumo_historico', 'linea_ingredientes_activar']) loop
    execute format('drop function %s', f.firma);
  end loop;
end $$;
drop table public.valoraciones_ingrediente, public.alergenos_ingrediente, public.composicion_ingrediente, public.incorporaciones_ingrediente, public.big_bags_subproducto, public.turno_ingrediente_sin_uso, public.turno_silos_destino, public.turno_silos_soya, public.turno_formulas, public.formulacion_ingredientes, public.formulacion_versiones, public.formulaciones, public.presentaciones_ingrediente, public.rendimientos_mezcla, public.linea_ingredientes_historial;
alter table public.lineas_planta drop column ingredientes_desde, drop column silos_materia_prima;
delete from public.controles_produccion where clave = 'his_ext_aptitud';
