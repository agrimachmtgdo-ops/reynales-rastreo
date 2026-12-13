-- Turnos · E1 (prueba de punta a punta del 13-dic-2026): existencias correctas de harina y de los silos.
--  A2 · Envasar con el turno abierto: antes de sacar del silo que se está llenando, se asienta el llenado parcial
--       (horas de extrusora hasta ahora). Al recalcular, el llenado vuelve al mismo lote: entra el nuevo y luego sale
--       el anterior, así lo envasado de ese lote no frena el cierre. Antes lo envasado contaba dos veces.
--  A3 · Corte quincenal y conteo semanal no ajustan dos veces el mismo silo: el corte resuelve los conteos pendientes
--       de sus silos hechos antes de su medida, y frena si un conteo ya ajustó después; el conteo frena si un corte
--       aprobado ya ajustó el silo después de contarlo.
--  A1 · El asiento devuelve capacidad, saldo del silo y silo siguiente sugerido (el panel avisa al cerrar).
-- Reversión: supabase/revertir/20271221000100_turnos_e1_existencias.sql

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
  if (v_hay and v_old_llen = v_total and abs(v_old_mp + v_old_falta - v_mp) < 0.05) or (not v_hay and v_total <= 0) then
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
  update public.eventos_turno
     set detalle = jsonb_build_array((detalle -> 0) || jsonb_build_object('materia_prima_kg', v_mp, 'his_ext_kg', v_his, 'soya_kg', v_soya,
                                                                         'faltante_kg', round(greatest(v_resta, 0), 1)))
   where id = v_evento;

  -- E1: silo siguiente sugerido (el de menos harina entre los otros silos de producto de la línea).
  select s2.codigo into v_sig from public.silos s2
   where s2.linea_id = li.id and s2.activo and s2.id <> v_silo
   order by public.saldo_silo(s2.id), s2.codigo limit 1;
  return jsonb_build_object('aplica', true, 'cambio', true, 'llenado_kg', v_total, 'silo', v_silo_codigo, 'lote', lt.codigo,
                            'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap, 'saldo_silo_kg', round(public.saldo_silo(v_silo), 1),
                            'silo_siguiente', v_sig,
                            'his_ext_kg', v_his, 'soya_kg', v_soya, 'faltante_kg', round(greatest(v_resta, 0), 1),
                            'sobre_capacidad', v_cap is not null and public.saldo_silo(v_silo) > v_cap);
end $function$;

CREATE OR REPLACE FUNCTION public.asentar_estimado_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select public.asentar_estimado_turno(p_turno, false)
$function$;

revoke all on function public.asentar_estimado_turno(uuid, boolean) from public, anon, authenticated;
revoke all on function public.asentar_estimado_turno(uuid) from public, anon, authenticated;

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

CREATE OR REPLACE FUNCTION public.aprobar_ajuste_silo(p_conteo uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.conteos_silo;
  s public.silos;
  l record;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_resto numeric;
  v_kg numeric;
  v_texto text;
  v_lotes jsonb := '[]';
  v_lote uuid;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el ajuste del conteo.' using errcode = '42501';
  end if;
  select * into c from public.conteos_silo where id = p_conteo for update;
  if c.id is null then raise exception 'El conteo no existe.'; end if;
  if c.estado <> 'por_aprobar' then
    raise exception 'Este conteo no tiene un ajuste por aprobar.';
  end if;
  if v_motivo is null or length(v_motivo) < 3 then raise exception 'Escriba el motivo del ajuste.'; end if;
  if length(v_motivo) > 300 then raise exception 'El motivo va hasta 300 letras.'; end if;
  select * into s from public.silos where id = c.silo_id for update;
  -- E1: si el corte quincenal ya ajustó este silo después del conteo, la diferencia del conteo ya no vale.
  if exists (select 1 from public.cortes_quincena q, jsonb_array_elements(q.silos) x
              where q.estado = 'aprobado' and q.aprobado_en > c.contado_en
                and x ->> 'silo_id' = s.id::text and (x ->> 'ajusta')::boolean) then
    raise exception 'El silo % ya se ajustó con el corte quincenal aprobado después de este conteo: pida recontar.', s.codigo;
  end if;
  v_texto := left(format('Conteo %s semana %s: %s', s.codigo, to_char(c.semana, 'DD/MM'), v_motivo), 300);
  v_resto := c.diferencia_kg;

  if v_resto < 0 then
    -- Falta producto: se descuenta de los lotes con saldo, del más nuevo al más antiguo.
    for l in select id, saldo_kg from public.lotes_producidos
              where silo_id = s.id and saldo_kg > 0
              order by fecha_produccion desc, creado_en desc
              for update loop
      exit when v_resto >= 0;
      v_kg := greatest(v_resto, -l.saldo_kg);
      insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
      values (l.id, 'ajuste', 'conteo', v_kg, v_texto, c.id);
      v_lotes := v_lotes || jsonb_build_object('lote_id', l.id, 'kg', v_kg);
      v_resto := v_resto - v_kg;
    end loop;
    if v_resto < 0 then
      raise exception 'Desde el conteo salió producto del silo y ya no alcanza el saldo para el ajuste. Pida recontar.';
    end if;
  elsif v_resto > 0 then
    -- Sobra producto: entra al lote más nuevo del silo.
    select id into v_lote from public.lotes_producidos
     where silo_id = s.id
     order by (saldo_kg > 0) desc, fecha_produccion desc, creado_en desc
     limit 1 for update;
    if v_lote is null then
      raise exception 'El silo % no tiene ningún lote donde cargar el sobrante. Registre la entrada como recepción.', s.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, conteo_silo_id)
    values (v_lote, 'ajuste', 'conteo', v_resto, v_texto, c.id);
    v_lotes := v_lotes || jsonb_build_object('lote_id', v_lote, 'kg', v_resto);
  end if;

  update public.conteos_silo
     set estado = 'aprobado', motivo = v_motivo, aprobado_por = auth.uid(), aprobado_en = now()
   where id = c.id;
  return jsonb_build_object('estado', 'aprobado', 'silo', s.codigo, 'ajuste_kg', c.diferencia_kg, 'lotes', v_lotes);
end $function$;
