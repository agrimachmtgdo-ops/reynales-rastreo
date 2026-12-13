-- Producción v2 · P4 (plan v2 aprobado el 13-dic-2026; diseño P4 aprobado el 13-dic-2026 11:49 La Paz):
--  1 · Silos de harina en cascada (regla de planta de Ronald, 13-dic): EX-01 → EX-02 → EX-03 → EX-04 se llenan solos;
--      al llenarse uno pasa al siguiente (el primero vacío en orden; si no hay vacío, el primero con lugar). El
--      operador no elige. asentar_estimado_turno reparte el estimado del turno entre los silos y mueve solo el
--      «silo que se está llenando». Con todos llenos, lo que sobra queda en el último y se avisa.
--  2 · Factor de harina en el corte: puede proponer desde 0,30 (antes 0,50, igual que la línea desde PR #410);
--      el real del corte suma también lo envasado desde el silo sin turno; mantener el factor propuesto pide motivo.
--  3 · Metas y umbrales por línea, editables por gerencia o el administrador, con motivo e historial.
--  4 · Conciliación: motivo de cada diferencia de harina por turno (envasado mayor que lo estimado).
--  5 · Lotes a granel en los silos de la línea (pestaña Silos y factor).
-- Reversión: supabase/revertir/20271229000100_produccion_p4.sql

-- ---------------------------------------------------------------------------
-- 1 · Cascada: silo siguiente y «todos llenos» (internas; las usa el asiento).
-- ---------------------------------------------------------------------------
create or replace function public.silo_siguiente_llenado(p_linea uuid, p_actual uuid)
returns uuid language sql stable security definer
set search_path = public as $$
  select id from (
    select s.id, s.codigo, public.saldo_silo(s.id) as saldo, s.capacidad_kg
      from public.silos s
     where s.linea_id = p_linea and s.activo and s.id is distinct from p_actual) x
   where x.capacidad_kg is null or x.saldo < x.capacidad_kg
   order by (x.saldo <= 0.5) desc, x.codigo
   limit 1
$$;

create or replace function public.silos_llenos_linea(p_linea uuid)
returns boolean language sql stable security definer
set search_path = public as $$
  select count(*) > 0 and bool_and(s.capacidad_kg is not null and public.saldo_silo(s.id) >= s.capacidad_kg)
    from public.silos s where s.linea_id = p_linea and s.activo
$$;
revoke execute on function public.silo_siguiente_llenado(uuid, uuid), public.silos_llenos_linea(uuid) from public, anon, authenticated;

-- asentar_estimado_turno: llenado en cascada (reemplaza la versión de 20271225000100_turnos_e4_orden).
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
                                 'total_turno_kg', v_total, 'orden', jsonb_array_length(v_reparto) + 1,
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
                            'todos_llenos', v_llenos, 'sobre_capacidad', v_llenos);
end $function$;

-- Lo asentado del turno con todos sus silos (reemplaza 20271212000100_harina_silos_e3b).
create or replace function public.estimado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  r jsonb;
  t public.turnos_planta;
  ll public.eventos_turno;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso para ver el turno.' using errcode = '42501';
  end if;
  r := public.calcular_estimado_turno(p_turno);
  if not (r ->> 'aplica')::boolean then return r; end if;
  select * into t from public.turnos_planta where id = p_turno;
  select * into ll from public.eventos_turno
   where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null
   order by registrado_en desc limit 1;
  return r || jsonb_build_object(
    'estado_turno', t.estado,
    'silo_llenado', (select jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre)
                       from public.lineas_planta l join public.silos s on s.id = l.silo_llenado_id where l.id = t.linea_id),
    'asiento', case when ll.id is null and not exists (select 1 from public.eventos_turno
                                                        where turno_id = p_turno and asiento_estimado and anulado_en is null) then null
      else jsonb_build_object(
        -- P4 · cascada: el turno puede llenar más de un silo (un llenado por silo, en el orden en que se llenaron).
        'llenado_kg', (select sum(kg) from public.eventos_turno where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null),
        'silo', (select string_agg(s.codigo, ' + ' order by e.registrado_en, (e.detalle -> 0 ->> 'orden')::int)
                   from public.eventos_turno e join public.silos s on s.id = e.silo_id
                  where e.turno_id = p_turno and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null),
        'lote', (select string_agg(l.codigo, ', ' order by e.registrado_en, (e.detalle -> 0 ->> 'orden')::int)
                   from public.eventos_turno e join public.lotes_producidos l on l.id = e.lote_id
                  where e.turno_id = p_turno and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null),
        'reparto', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'kg', e.kg, 'lote', l.codigo)
                                              order by e.registrado_en, (e.detalle -> 0 ->> 'orden')::int), '[]')
                      from public.eventos_turno e join public.silos s on s.id = e.silo_id
                      left join public.lotes_producidos l on l.id = e.lote_id
                     where e.turno_id = p_turno and e.tipo = 'llenado' and e.asiento_estimado and e.anulado_en is null),
        'faltante_kg', (select coalesce(sum((detalle -> 0 ->> 'faltante_kg')::numeric), 0) from public.eventos_turno
                         where turno_id = p_turno and tipo = 'llenado' and asiento_estimado and anulado_en is null),
        'consumos', (select coalesce(jsonb_agg(jsonb_build_object('silo', s.codigo, 'clase', e.clase, 'kg', e.kg) order by e.registrado_en), '[]')
                       from public.eventos_turno e join public.silos s on s.id = e.silo_id
                      where e.turno_id = p_turno and e.tipo = 'consumo' and e.asiento_estimado and e.anulado_en is null))
    end);
end $$;


-- ---------------------------------------------------------------------------
-- 2 · Factor del corte desde 0,30.
-- ---------------------------------------------------------------------------
alter table public.cortes_quincena drop constraint if exists cortes_quincena_factor_propuesto_check;
alter table public.cortes_quincena add constraint cortes_quincena_factor_propuesto_check
  check (factor_propuesto is null or factor_propuesto between 0.30 and 1.50);
alter table public.cortes_quincena drop constraint if exists cortes_quincena_factor_aprobado_check;
alter table public.cortes_quincena add constraint cortes_quincena_factor_aprobado_check
  check (factor_aprobado is null or factor_aprobado between 0.30 and 1.50);

-- Real del corte con lo envasado desde silo (reemplaza 20271216000100).
create or replace function public.calcular_corte_quincena(p_linea uuid, p_desde date, p_fin timestamptz)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_ant public.cortes_quincena;
  v_inicio timestamptz;
  v_horas numeric;
  v_base numeric;
  v_est numeric;
  v_env numeric;
  v_silos jsonb;
begin
  select * into l from public.lineas_planta where id = p_linea;
  select * into v_ant from public.cortes_quincena
   where linea_id = p_linea and estado = 'aprobado' and desde < p_desde order by desde desc limit 1;
  v_inicio := coalesce(v_ant.medido_en, p_desde::timestamp at time zone 'America/La_Paz');

  select coalesce(sum((e.detalle -> 0 ->> 'marcha_h')::numeric), 0), coalesce(sum((e.detalle -> 0 ->> 'base_kg')::numeric), 0),
         coalesce(sum(e.kg), 0)
    into v_horas, v_base, v_est
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and e.tipo = 'llenado' and e.anulado_en is null
     and e.registrado_en > v_inicio and e.registrado_en <= p_fin;
  select coalesce(sum(e.kg), 0) into v_env
    from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where t.linea_id = p_linea and e.tipo = 'envasado' and e.anulado_en is null
     and e.registrado_en > v_inicio and e.registrado_en <= p_fin;
  -- P4: también lo envasado desde el silo sin turno de producción (baja el silo igual que el envasado del turno).
  v_env := v_env + coalesce((select sum(v.kg) from public.envasados_silo v
                              where v.linea_id = p_linea and v.anulado_en is null
                                and v.registrado_en > v_inicio and v.registrado_en <= p_fin), 0);

  with roles as (
    select s.id, 'producto'::text as rol, 1 as orden from public.silos s where s.linea_id = p_linea and s.activo
    union all select l.silo_materia_prima_id, 'materia_prima', 2 where l.silo_materia_prima_id is not null
    union all select distinct m.silo_id, 'his_ext', 3 from public.motivos_planta m
     where m.destino = 'his_ext' and m.silo_id is not null and m.activo
    union all select distinct e.silo_id, 'insumo', 4
      from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
     where t.linea_id = p_linea and e.tipo = 'consumo' and e.anulado_en is null and e.silo_id is not null
       and e.registrado_en > v_inicio and e.registrado_en <= p_fin
  ), unicos as (
    select distinct on (id) id, rol, orden from roles order by id, orden
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo_id', s.id, 'codigo', s.codigo, 'nombre', s.nombre, 'producto', p.nombre, 'rol', u.rol,
           'capacidad_kg', s.capacidad_kg,
           'tabla', exists (select 1 from public.silos_tabla_altura t where t.silo_id = s.id),
           'sistema_kg', round(public.saldo_silo(s.id), 1),
           'inicio_kg', case when u.rol = 'producto' then round(coalesce(
              (select (x ->> 'medido_kg')::numeric from jsonb_array_elements(v_ant.silos) x where x ->> 'silo_id' = s.id::text),
              public.saldo_silo_en(s.id, v_inicio)), 1) end)
         order by u.orden, s.codigo), '[]')
    into v_silos
    from unicos u join public.silos s on s.id = u.id
    left join public.productos p on p.id = s.producto_id
   where s.activo;

  return jsonb_build_object(
    'inicio', v_inicio, 'corte_anterior', v_ant.id, 'horas_extrusora', round(v_horas, 2), 'base_kg', round(v_base, 1),
    'estimado_kg', round(v_est, 1), 'envasado_kg', round(v_env, 1), 'factor_actual', l.factor_capacidad,
    'silos', v_silos);
end $$;

-- Factor propuesto desde 0,30 (reemplaza 20271216000100).
create or replace function public.registrar_corte_quincena(p_linea uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  c public.cortes_quincena;
  q record;
  u record;
  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_fecha date;
  v_jefe uuid;
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_pin jsonb;
  v_calc jsonb;
  s jsonb;
  v_in jsonb;
  v_kg numeric;
  v_altura numeric;
  v_motivo text;
  v_sis numeric;
  v_pct numeric;
  v_ajusta boolean;
  v_filas jsonb := '[]';
  v_fin numeric := 0;
  v_ini numeric := 0;
  v_real numeric;
  v_base numeric;
  v_factor numeric;
  v_prop numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran el corte.' using errcode = '42501';
  end if;
  begin
    v_fecha := nullif(p_datos ->> 'fecha', '')::date;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (fecha): revise lo que escribió e inténtelo de nuevo.';
  end;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if l.registro_produccion is distinct from 'estimado' then
    raise exception 'El corte quincenal es para líneas con producción estimada por horas (como la harina integral).';
  end if;
  select * into u from public.ultima_quincena(v_hoy);
  select * into q from public.quincena_de(coalesce(v_fecha, u.hasta));
  if q.desde > u.desde then
    raise exception 'El corte de la quincena del % al % se registra desde el %.', to_char(q.desde, 'DD/MM'), to_char(q.hasta, 'DD/MM'), to_char(q.hasta, 'DD/MM');
  end if;
  if q.desde < u.desde then
    raise exception 'Solo se registra el corte de la última quincena terminada (del % al %).', to_char(u.desde, 'DD/MM'), to_char(u.hasta, 'DD/MM');
  end if;
  if exists (select 1 from public.cortes_quincena where linea_id = l.id and desde < q.desde and estado = 'por_aprobar') then
    raise exception 'Hay un corte anterior por aprobar: apruébelo antes de registrar este.';
  end if;
  select * into c from public.cortes_quincena where linea_id = l.id and desde = q.desde for update;
  if c.estado = 'aprobado' then raise exception 'El corte de esta quincena ya está aprobado.'; end if;
  if v_nota is not null and length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma la medida.'; end if;
  if jsonb_typeof(p_datos -> 'silos') is distinct from 'array' then raise exception 'Escriba la medida de los silos.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  v_calc := public.calcular_corte_quincena(l.id, q.desde, now());
  for s in select * from jsonb_array_elements(v_calc -> 'silos') loop
    v_in := null;
    select x into v_in from jsonb_array_elements(p_datos -> 'silos') x where x ->> 'silo_id' = s ->> 'silo_id' limit 1;
    if v_in is null then
      raise exception 'Falta la medida del silo %.', s ->> 'codigo';
    end if;
    begin
      v_kg := round(nullif(v_in ->> 'kg', '')::numeric, 1);
      v_altura := round(nullif(v_in ->> 'altura_m', '')::numeric, 2);
    exception when data_exception then
      raise exception 'La medida del silo % está mal escrita.', s ->> 'codigo';
    end;
    if coalesce((v_in ->> 'vacio')::boolean, false) then
      v_kg := 0; v_altura := null;
    elsif v_altura is not null then
      if v_altura < 0 or v_altura > 60 then raise exception 'La altura va de 0 a 60 m (silo %).', s ->> 'codigo'; end if;
      if not (s ->> 'tabla')::boolean then
        raise exception 'El silo % no tiene tabla de altura: escriba los kg.', s ->> 'codigo';
      end if;
      v_kg := public.kg_por_altura((s ->> 'silo_id')::uuid, v_altura);
      if v_kg is null then
        raise exception 'La altura % m pasa la última fila de la tabla del silo %.', replace(v_altura::text, '.', ','), s ->> 'codigo';
      end if;
    end if;
    if v_kg is null then raise exception 'Falta la medida del silo %.', s ->> 'codigo'; end if;
    if v_kg < 0 or v_kg > 50000000 then raise exception 'Los kg del silo % van de 0 a 50.000.000.', s ->> 'codigo'; end if;
    if (s ->> 'capacidad_kg') is not null and v_kg > (s ->> 'capacidad_kg')::numeric * 1.1 then
      raise exception 'La medida del silo % pasa su capacidad. Revísela.', s ->> 'codigo';
    end if;
    v_sis := (s ->> 'sistema_kg')::numeric;
    v_pct := case when v_sis > 0 then round((v_kg - v_sis) / v_sis * 100, 2) end;
    v_ajusta := v_kg <> v_sis and (v_pct is null or abs(v_pct) > public.tolerancia_conteo_silo());
    v_motivo := nullif(btrim(coalesce(v_in ->> 'motivo', '')), '');
    if v_ajusta and (v_motivo is null or length(v_motivo) < 3) then
      raise exception 'El silo % sale % kg distinto del sistema: escriba el motivo del ajuste.',
        s ->> 'codigo', translate(to_char(v_kg - v_sis, 'FMS999,999,990.0'), ',.', '.,');
    end if;
    if v_motivo is not null and length(v_motivo) > 200 then raise exception 'El motivo del silo % va hasta 200 letras.', s ->> 'codigo'; end if;
    v_filas := v_filas || (s || jsonb_build_object('medido_kg', v_kg, 'altura_m', v_altura,
                 'vacio', coalesce((v_in ->> 'vacio')::boolean, false),
                 'diferencia_kg', round(v_kg - v_sis, 1), 'diferencia_pct', v_pct, 'ajusta', v_ajusta,
                 'motivo', case when v_ajusta then v_motivo end));
    if s ->> 'rol' = 'producto' then
      v_fin := v_fin + v_kg;
      v_ini := v_ini + coalesce((s ->> 'inicio_kg')::numeric, 0);
    end if;
  end loop;

  v_real := round((v_calc ->> 'envasado_kg')::numeric + v_fin - v_ini, 1);
  v_base := (v_calc ->> 'base_kg')::numeric;
  v_factor := case when v_base > 0 and v_real > 0 then v_real / v_base end;
  v_prop := case when v_factor is not null then least(greatest(round(v_factor, 2), 0.30), 1.50) end;

  if c.id is not null then delete from public.cortes_quincena where id = c.id; end if;
  insert into public.cortes_quincena (linea_id, desde, hasta, inicio, horas_extrusora, base_kg, estimado_kg, envasado_kg,
                                      silos_inicio_kg, silos_fin_kg, real_kg, diferencia_pct, factor_actual, factor_propuesto,
                                      factor_fuera, silos, jefe_id, nota)
  values (l.id, q.desde, q.hasta, (v_calc ->> 'inicio')::timestamptz, (v_calc ->> 'horas_extrusora')::numeric, v_base,
          (v_calc ->> 'estimado_kg')::numeric, (v_calc ->> 'envasado_kg')::numeric, v_ini, v_fin, v_real,
          case when (v_calc ->> 'estimado_kg')::numeric > 0
               then round((v_real - (v_calc ->> 'estimado_kg')::numeric) / (v_calc ->> 'estimado_kg')::numeric * 100, 2) end,
          l.factor_capacidad, v_prop,
          case when v_factor is not null and round(v_factor, 2) not between 0.30 and 1.50 then round(v_factor, 3) end,
          v_filas, v_jefe, v_nota)
  returning * into c;

  return jsonb_build_object('estado', 'por_aprobar', 'corte_id', c.id, 'real_kg', c.real_kg, 'estimado_kg', c.estimado_kg,
                            'diferencia_kg', c.diferencia_kg, 'diferencia_pct', c.diferencia_pct,
                            'factor_actual', c.factor_actual, 'factor_propuesto', c.factor_propuesto,
                            'ajustes', (select count(*) from jsonb_array_elements(v_filas) x where (x ->> 'ajusta')::boolean));
end $$;

-- Mantener el factor propuesto pide motivo (reemplaza 20271221000100_turnos_e1_existencias).
CREATE OR REPLACE FUNCTION public.aprobar_corte_quincena(p_corte uuid, p_usar_factor boolean, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cortes_quincena;
  ln public.lineas_planta;
  s jsonb;
  lt record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  v_resto numeric;
  v_kg numeric;
  v_texto text;
  v_lote uuid;
  v_silo public.silos;
  v_ajustes jsonb := '[]';
  v_factor numeric;
begin
  if not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el corte quincenal.' using errcode = '42501';
  end if;
  select * into c from public.cortes_quincena where id = p_corte for update;
  if c.id is null then raise exception 'El corte no existe.'; end if;
  if c.estado = 'aprobado' then raise exception 'El corte ya está aprobado.'; end if;
  v_propio := c.registrado_por = auth.uid();
  if v_propio and not v_admin then
    raise exception 'Usted registró este corte: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este corte: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_motivo is not null and length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if coalesce(p_usar_factor, false) and c.factor_propuesto is null then
    raise exception 'Este corte no tiene factor propuesto (sin horas de marcha o sin producción real): mantenga el actual.';
  end if;
  -- P4: mantener el factor cuando el corte propone otro pide motivo (queda en el historial del factor).
  if not coalesce(p_usar_factor, false) and c.factor_propuesto is not null and c.factor_propuesto <> c.factor_actual
     and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Para mantener el factor % cuando el corte propone % escriba el motivo (al menos 5 letras).',
      replace(to_char(c.factor_actual, 'FM0.00'), '.', ','), replace(to_char(c.factor_propuesto, 'FM0.00'), '.', ',');
  end if;
  select * into ln from public.lineas_planta where id = c.linea_id for update;
  -- E1: un silo que el conteo semanal ya ajustó DESPUÉS de esta medida no se ajusta otra vez.
  select string_agg(distinct si.codigo, ', ') into v_texto
    from jsonb_array_elements(c.silos) x
    join public.conteos_silo k on k.silo_id = (x ->> 'silo_id')::uuid
    join public.silos si on si.id = k.silo_id
   where (x ->> 'ajusta')::boolean and k.estado = 'aprobado' and k.aprobado_en > c.medido_en
     and coalesce(k.diferencia_kg, 0) <> 0 and coalesce(k.motivo, '') not like 'Resuelto por el corte quincenal%';
  if v_texto is not null then
    raise exception 'El conteo semanal ya ajustó % después de esta medida: registre el corte de nuevo para no ajustar dos veces.', v_texto;
  end if;

  for s in select * from jsonb_array_elements(c.silos) loop
    continue when not (s ->> 'ajusta')::boolean;
    select * into v_silo from public.silos where id = (s ->> 'silo_id')::uuid for update;
    v_texto := left(format('Corte quincenal %s al %s · %s: %s', to_char(c.desde, 'DD/MM'), to_char(c.hasta, 'DD/MM'),
                           v_silo.codigo, s ->> 'motivo'), 300);
    v_resto := (s ->> 'diferencia_kg')::numeric;
    if v_resto < 0 then
      for lt in select id, saldo_kg from public.lotes_producidos
                 where silo_id = v_silo.id and saldo_kg > 0
                 order by fecha_produccion desc, creado_en desc for update loop
        exit when v_resto >= 0;
        v_kg := greatest(v_resto, -lt.saldo_kg);
        insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, corte_quincena_id)
        values (lt.id, 'ajuste', 'conteo', v_kg, v_texto, c.id);
        v_resto := v_resto - v_kg;
      end loop;
      if v_resto < -0.05 then
        raise exception 'Desde la medida salió producto del silo % y ya no alcanza el saldo para el ajuste: registre el corte de nuevo.', v_silo.codigo;
      end if;
    elsif v_resto > 0 then
      select id into v_lote from public.lotes_producidos
       where silo_id = v_silo.id
       order by (saldo_kg > 0) desc, fecha_produccion desc, creado_en desc
       limit 1 for update;
      if v_lote is null and s ->> 'rol' = 'producto' and v_silo.producto_id is not null then
        insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                             kg_producidos, silo_id)
        values (v_silo.producto_id, public.codigo_lote_planta(v_silo.producto_id, c.hasta), c.hasta, 'granel', 'en_produccion',
                'produccion', 'terminado', 0, v_silo.id)
        returning id into v_lote;
      end if;
      if v_lote is null then
        raise exception 'El silo % no tiene ningún lote donde cargar el sobrante. Registre la entrada como recepción.', v_silo.codigo;
      end if;
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, corte_quincena_id)
      values (v_lote, 'ajuste', 'conteo', v_resto, v_texto, c.id);
    end if;
    v_ajustes := v_ajustes || jsonb_build_object('silo', v_silo.codigo, 'kg', (s ->> 'diferencia_kg')::numeric);
  end loop;

  -- E1: los conteos semanales pendientes de esos silos, hechos antes de esta medida, quedan resueltos por el corte
  -- (su diferencia ya no vale: el corte midió después). Así no se ajusta dos veces el mismo silo.
  update public.conteos_silo k
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo = left(format('Resuelto por el corte quincenal %s al %s (medida del %s)', to_char(c.desde, 'DD/MM'), to_char(c.hasta, 'DD/MM'),
                              to_char(c.medido_en at time zone 'America/La_Paz', 'DD/MM HH24:MI')), 300)
   where k.estado in ('por_aprobar', 'recontar') and k.contado_en <= c.medido_en
     and k.silo_id in (select (x ->> 'silo_id')::uuid from jsonb_array_elements(c.silos) x);

  if coalesce(p_usar_factor, false) then
    v_factor := c.factor_propuesto;
    update public.lineas_planta set factor_capacidad = v_factor where id = ln.id;
  end if;
  update public.cortes_quincena
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), factor_aprobado = v_factor,
         motivo_aprobacion = case when v_motivo is not null then left(case when v_propio then 'Aprobación propia: ' else '' end || v_motivo, 300) end
   where id = c.id;
  return jsonb_build_object('estado', 'aprobado', 'ajustes', v_ajustes, 'factor', coalesce(v_factor, ln.factor_capacidad),
                            'factor_cambio', v_factor is not null and v_factor <> ln.factor_capacidad);
end $function$;

-- ---------------------------------------------------------------------------
-- 3 · Metas y umbrales por línea (reemplazan las metas fijas del tablero).
-- ---------------------------------------------------------------------------
create table if not exists public.metas_produccion (
  linea_id uuid primary key references public.lineas_planta(id) on delete cascade,
  valores jsonb not null,
  actualizado_por uuid default auth.uid(),
  actualizado_en timestamptz not null default now()
);
alter table public.metas_produccion enable row level security;
comment on table public.metas_produccion is 'Producción v2 · P4: metas y umbrales de los semáforos por línea. Solo por funciones.';

create table if not exists public.metas_produccion_historial (
  id uuid primary key default gen_random_uuid(),
  linea_id uuid not null references public.lineas_planta(id) on delete cascade,
  antes jsonb,
  despues jsonb not null,
  capacidad_antes numeric,
  capacidad_despues numeric,
  motivo text not null check (length(btrim(motivo)) between 5 and 300),
  por uuid default auth.uid(),
  en timestamptz not null default now()
);
create index if not exists metas_produccion_historial_linea on public.metas_produccion_historial (linea_id, en desc);
alter table public.metas_produccion_historial enable row level security;
comment on table public.metas_produccion_historial is 'Producción v2 · P4: cada cambio de metas con quién, cuándo, antes, después y motivo.';

create or replace function public.edita_metas_produccion()
returns boolean language sql stable security definer
set search_path = public as $$
  select public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('gerencia')
$$;

-- Metas de todas las líneas activas con su historial (últimos 20 cambios por línea).
create or replace function public.metas_produccion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_balance_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'puede_editar', public.edita_metas_produccion(),
    'lineas', (select coalesce(jsonb_agg(jsonb_build_object(
        'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'estimado', l.registro_produccion = 'estimado',
        'capacidad_kg_h', l.capacidad_kg_h,
        'capacidad_de_equipos', l.registro_produccion = 'estimado' and public.capacidad_extrusoras(l.id) is not null,
        'factor_en_uso', l.factor_capacidad,
        'valores', m.valores, 'actualizado_en', m.actualizado_en,
        'actualizado_por', (select nombre from public.usuarios where id = m.actualizado_por),
        'historial', (select coalesce(jsonb_agg(jsonb_build_object('en', h.en, 'por', u.nombre, 'antes', h.antes, 'despues', h.despues,
                                                                   'capacidad_antes', h.capacidad_antes, 'capacidad_despues', h.capacidad_despues,
                                                                   'motivo', h.motivo) order by h.en desc), '[]')
                        from (select * from public.metas_produccion_historial where linea_id = l.id order by en desc limit 20) h
                        left join public.usuarios u on u.id = h.por))
      order by l.orden, l.nombre), '[]')
      from public.lineas_planta l left join public.metas_produccion m on m.linea_id = l.id
     where l.activo));
end $$;

-- Guarda las metas de una línea (y su capacidad kg/h si no sale de las extrusoras). Gerencia o el administrador.
create or replace function public.guardar_metas_produccion(p_linea uuid, p_valores jsonb, p_capacidad numeric, p_motivo text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_antes jsonb;
  v_motivo text := btrim(coalesce(p_motivo, ''));
  v_clave text;
  v_valor jsonb;
  v_cap numeric;
  n numeric;
  v_limpio jsonb := '{}';
begin
  if not public.edita_metas_produccion() then
    raise exception 'Solo gerencia o el administrador cambian las metas.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea for update;
  if l.id is null then raise exception 'La línea no existe.'; end if;
  if length(v_motivo) < 5 then raise exception 'Escriba el motivo del cambio (al menos 5 letras).'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  if p_valores is null or jsonb_typeof(p_valores) <> 'object' then raise exception 'Faltan las metas.'; end if;

  for v_clave, v_valor in select * from jsonb_each(p_valores) loop
    if v_clave not in ('disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo',
                       'capacidad_bien', 'capacidad_bajo', 'capacidad_revisar', 'velocidad_meta',
                       'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo') then
      raise exception 'Meta desconocida: %.', v_clave;
    end if;
    if jsonb_typeof(v_valor) = 'null' then continue; end if;
    if jsonb_typeof(v_valor) <> 'number' then raise exception 'La meta % debe ser un número.', v_clave; end if;
    n := (v_valor #>> '{}')::numeric;
    if v_clave = 'velocidad_meta' then
      if n < 0.3 or n > 2 then raise exception 'La velocidad meta va de 0,30 a 2,00.'; end if;
    elsif v_clave like 'silo_%' then
      if n < 1 or n > 90 then raise exception 'Los días en silo van de 1 a 90.'; end if;
    elsif n <= 0 or n > 150 then
      raise exception 'Las metas en %% van de 1 a 150.';
    end if;
    v_limpio := v_limpio || jsonb_build_object(v_clave, round(n, 2));
  end loop;
  foreach v_clave in array array['disponibilidad_bien', 'disponibilidad_bajo', 'calidad_bien', 'calidad_bajo', 'capacidad_bien',
                                  'capacidad_bajo', 'capacidad_revisar', 'factor_atencion', 'factor_bajo', 'silo_atencion', 'silo_bajo'] loop
    if v_limpio -> v_clave is null then raise exception 'Falta la meta %.', v_clave; end if;
  end loop;
  if (v_limpio ->> 'disponibilidad_bien')::numeric <= (v_limpio ->> 'disponibilidad_bajo')::numeric
     or (v_limpio ->> 'calidad_bien')::numeric <= (v_limpio ->> 'calidad_bajo')::numeric
     or (v_limpio ->> 'capacidad_bien')::numeric <= (v_limpio ->> 'capacidad_bajo')::numeric then
    raise exception '«Bien» debe ser mayor que «Bajo».';
  end if;
  if (v_limpio ->> 'capacidad_revisar')::numeric <= (v_limpio ->> 'capacidad_bien')::numeric then
    raise exception '«Revisar kg/h» debe ser mayor que «Bien».';
  end if;
  if (v_limpio ->> 'factor_atencion')::numeric >= (v_limpio ->> 'factor_bajo')::numeric
     or (v_limpio ->> 'silo_atencion')::numeric >= (v_limpio ->> 'silo_bajo')::numeric then
    raise exception '«Atención» debe ser menor que «Bajo».';
  end if;

  v_cap := l.capacidad_kg_h;
  if p_capacidad is not null and p_capacidad is distinct from l.capacidad_kg_h then
    if l.registro_produccion = 'estimado' and public.capacidad_extrusoras(l.id) is not null then
      raise exception 'La capacidad de % es la suma de sus extrusoras: cámbiela en Catálogos → Planta → Equipos.', l.nombre;
    end if;
    if p_capacidad < 1 or p_capacidad > 1000000 then raise exception 'La capacidad va de 1 a 1.000.000 kg/h.'; end if;
    update public.lineas_planta set capacidad_kg_h = round(p_capacidad, 1) where id = l.id returning capacidad_kg_h into v_cap;
  end if;

  select valores into v_antes from public.metas_produccion where linea_id = l.id;
  if v_antes is not distinct from v_limpio and v_cap is not distinct from l.capacidad_kg_h then
    return jsonb_build_object('cambio', false);
  end if;
  insert into public.metas_produccion (linea_id, valores, actualizado_por, actualizado_en)
  values (l.id, v_limpio, auth.uid(), now())
  on conflict (linea_id) do update set valores = excluded.valores, actualizado_por = excluded.actualizado_por, actualizado_en = excluded.actualizado_en;
  insert into public.metas_produccion_historial (linea_id, antes, despues, capacidad_antes, capacidad_despues, motivo)
  values (l.id, v_antes, v_limpio, l.capacidad_kg_h, v_cap, v_motivo);
  return jsonb_build_object('cambio', true);
end $$;
revoke execute on function public.edita_metas_produccion(), public.metas_produccion(),
  public.guardar_metas_produccion(uuid, jsonb, numeric, text) from public, anon;
grant execute on function public.edita_metas_produccion(), public.metas_produccion(),
  public.guardar_metas_produccion(uuid, jsonb, numeric, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4 · Conciliación: motivo de la diferencia de harina de un turno.
-- ---------------------------------------------------------------------------
create table if not exists public.conciliacion_turnos (
  turno_id uuid primary key references public.turnos_planta(id) on delete cascade,
  motivo text not null check (motivo in ('envasado_directo', 'factor', 'conteo', 'otro_periodo', 'otro')),
  nota text check (nota is null or length(nota) <= 300),
  registrado_por uuid default auth.uid(),
  registrado_en timestamptz not null default now(),
  constraint conciliacion_turnos_otro_nota check (motivo <> 'otro' or length(btrim(coalesce(nota, ''))) >= 5)
);
alter table public.conciliacion_turnos enable row level security;
comment on table public.conciliacion_turnos is 'Producción v2 · P4: por qué un turno de harina envasó más de lo estimado. Solo por funciones.';

create or replace function public.guardar_conciliacion_turno(p_turno uuid, p_motivo text, p_nota text)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_nota text := nullif(btrim(coalesce(p_nota, '')), '');
begin
  if not public.ve_balance_planta() then
    raise exception 'Solo producción, gerencia o el administrador anotan la conciliación.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
                  where t.id = p_turno and l.registro_produccion = 'estimado') then
    raise exception 'El turno no existe o no es de una línea estimada.';
  end if;
  if nullif(btrim(coalesce(p_motivo, '')), '') is null then
    delete from public.conciliacion_turnos where turno_id = p_turno;
    return jsonb_build_object('estado', 'sin_motivo');
  end if;
  if p_motivo not in ('envasado_directo', 'factor', 'conteo', 'otro_periodo', 'otro') then raise exception 'Motivo desconocido.'; end if;
  if p_motivo = 'otro' and coalesce(length(v_nota), 0) < 5 then raise exception 'Con «Otro» escriba la nota (al menos 5 letras).'; end if;
  if length(v_nota) > 300 then raise exception 'La nota va hasta 300 letras.'; end if;
  insert into public.conciliacion_turnos (turno_id, motivo, nota, registrado_por, registrado_en)
  values (p_turno, p_motivo, v_nota, auth.uid(), now())
  on conflict (turno_id) do update set motivo = excluded.motivo, nota = excluded.nota,
                                       registrado_por = excluded.registrado_por, registrado_en = excluded.registrado_en;
  return jsonb_build_object('estado', 'ok');
end $$;

create or replace function public.conciliacion_turnos(p_desde date, p_hasta date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_balance_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('turno_id', c.turno_id, 'motivo', c.motivo, 'nota', c.nota,
                                                      'por', u.nombre, 'en', c.registrado_en)), '[]')
            from public.conciliacion_turnos c
            join public.turnos_planta t on t.id = c.turno_id
            left join public.usuarios u on u.id = c.registrado_por
           where t.fecha between p_desde and p_hasta);
end $$;
revoke execute on function public.guardar_conciliacion_turno(uuid, text, text), public.conciliacion_turnos(date, date) from public, anon;
grant execute on function public.guardar_conciliacion_turno(uuid, text, text), public.conciliacion_turnos(date, date) to authenticated;

-- ---------------------------------------------------------------------------
-- 5 · Lotes a granel en los silos de la línea, agrupados por día de llenado (un día puede ocupar dos silos).
-- ---------------------------------------------------------------------------
create or replace function public.lotes_en_silos(p_linea uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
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
end $$;
revoke execute on function public.lotes_en_silos(uuid) from public, anon;
grant execute on function public.lotes_en_silos(uuid) to authenticated;
