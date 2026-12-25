-- Vuelve atrás la migración 20280607000100. No toca cierres, lotes ni movimientos. Si ya hay cierres con pesajes
-- individuales o pesajes guardados, NO se revierte: se perdería esa información.
do $$
begin
  if exists (select 1 from public.cierres_dia_planta where captura is not null) or exists (select 1 from public.cierre_pesajes)
     or exists (select 1 from public.cierre_conceptos) or exists (select 1 from public.cierre_pesajes_historial) then
    raise exception 'Ya hay pesajes individuales o cierres registrados con ellos: esta migración no se revierte.';
  end if;
end $$;
drop trigger cierres_dia_suelta_pesajes on public.cierres_dia_planta;
drop function public.trg_cierre_dia_suelta_pesajes();
drop function public.cierre_dia_registrar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb, text);
drop function public.cierre_dia_previsualizar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_ejecutar(uuid, date, uuid, uuid, text, text, uuid, jsonb, jsonb);
drop function public.cierre_dia_captura(uuid, date);
create or replace function public.merma_a_silo(t turnos_planta, mo motivos_planta, p_kg numeric, p_evento uuid)
 RETURNS lotes_producidos
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lotes_producidos;
  v_rechazo text;
  v_silo text;
begin
  select codigo into v_silo from public.silos where id = mo.silo_id and activo for update;
  if v_silo is null then
    raise exception 'El silo de «%» no está activo: revíselo en Catálogos → Planta → Motivos.', mo.nombre;
  end if;
  select public.silo_rechaza_producto(s, p, false) into v_rechazo
    from public.silos s, public.productos p where s.id = mo.silo_id and p.id = mo.producto_id;
  if v_rechazo is not null then raise exception '%', v_rechazo; end if;

  select * into l from public.lotes_producidos
   where turno_id = t.id and producto_id = mo.producto_id and silo_id = mo.silo_id and clase = 'subproducto'
     and motivo_planta_id = mo.id
   order by creado_en desc limit 1
   for update;
  if l.id is null then
    insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase,
                                         kg_producidos, silo_id, turno_id, motivo_planta_id)
    values (mo.producto_id, public.codigo_lote_planta(mo.producto_id, t.fecha), t.fecha, 'granel', 'liberado', 'produccion',
            'subproducto', p_kg, mo.silo_id, t.id, mo.id)
    returning * into l;
  else
    update public.lotes_producidos set kg_producidos = kg_producidos + p_kg where id = l.id returning * into l;
  end if;

  update public.eventos_turno
     set lote_id = l.id, silo_id = mo.silo_id, producto_id = mo.producto_id, clase = 'subproducto',
         detalle = jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', p_kg, 'silo', v_silo,
                     'producto', (select nombre from public.productos where id = mo.producto_id)))
   where id = p_evento;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', p_kg, p_evento, left('Merma ' || mo.nombre || ' · turno ' || t.fecha, 300));
  return l;
end $function$;
drop function public.cierre_concepto_declarar(uuid, date, uuid, text, text, uuid, boolean);
drop function public.cierre_pesaje_eliminar(uuid, integer);
drop function public.cierre_dia_pesajes(uuid, date);
drop function public.cierre_concepto_retirar_cero(uuid, date, uuid);
drop function public.cierre_pesaje_guardar(uuid, date, uuid, uuid, integer, jsonb);
drop function public.concepto_de_linea(public.motivos_planta, uuid);
drop function public.cierre_dia_abierto(uuid, date, uuid);
CREATE OR REPLACE FUNCTION public.registrar_cierre_dia(p_linea uuid, p_fecha date, p_silo uuid, p_mermas jsonb, p_jefe uuid, p_pin text, p_novedades text, p_uid uuid, p_consumo jsonb DEFAULT NULL::jsonb, p_pesaje jsonb DEFAULT NULL::jsonb)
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
  v_etapa uuid;
  v_medido numeric;
  v_fuente text;
  v_nota_consumo text;
  v_consumo numeric;
  v_fin_ultimo timestamptz;
  -- J3: borrador de mermas del jefe y pesaje del día.
  v_j3 boolean;
  v_borrador_ok boolean;
  v_pesos numeric[];
  v_suma numeric;
  v_por text;
  v_rep jsonb;
  v_merma_turno numeric[];
  v_peso_cons numeric[];
  v_mermas2 jsonb := '[]';
  v_pesado_por uuid;
  v_pesado_en timestamptz;
  v_misma boolean := false;
  v_real text[] := '{}';
  w public.trabajadores;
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
  -- Producción · Fase 2: el cierre del día va después del fin del último turno de la línea.
  if public.control_activo('cierre_dia_tras_ultimo_turno') then
    v_fin_ultimo := public.fin_ultimo_turno(p_linea, p_fecha);
    if v_fin_ultimo is not null and now() < v_fin_ultimo then
      raise exception 'El último turno del día termina el % a las %: registre el cierre después.',
        to_char(v_fin_ultimo at time zone 'America/La_Paz', 'DD/MM'), to_char(v_fin_ultimo at time zone 'America/La_Paz', 'HH24:MI');
    end if;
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
    if mo.clasificacion = 'merma_real' then v_real := v_real || mo.nombre; end if;
    if v_destino = 'reproceso' then v_repro := v_repro + v_kg;
    elsif v_destino = 'descarte' then v_descarte := v_descarte + v_kg;
    else v_his := v_his + v_kg;  -- his_ext (y el antiguo «partido»): aprovechado
    end if;
    -- Fase 1: punto de rechazo (etapa de la línea); si no se indica, el punto por defecto del motivo.
    begin
      v_etapa := coalesce(nullif(v_merma ->> 'etapa_id', '')::uuid, mo.etapa_id);
    exception when data_exception then
      raise exception 'El punto de rechazo de «%» está mal escrito.', mo.nombre;
    end;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta e
                                            where e.id = v_etapa and e.linea_id = p_linea and e.activo) then
      if nullif(v_merma ->> 'etapa_id', '') is not null then
        raise exception 'El punto de rechazo de «%» no es una etapa activa de la línea.', mo.nombre;
      end if;
      v_etapa := null;  -- el punto por defecto del motivo es de otra línea: se deja sin punto
    end if;
    v_mermas := v_mermas || jsonb_build_object('motivo_id', mo.id, 'motivo', mo.nombre, 'destino', v_destino, 'clasificacion', mo.clasificacion, 'kg', v_kg,
                                               'etapa_id', v_etapa,
                                               'etapa', (select nombre from public.etapas_planta where id = v_etapa));
  end loop;
  -- La merma real se comprueba: el cierre dice cómo se verificó.
  if cardinality(v_real) > 0 and coalesce(length(btrim(coalesce(p_novedades, ''))), 0) < 10 then
    raise exception 'Merma real (%): escriba en Novedades cómo se comprobó (pesaje, humedad de entrada y salida, acta).', array_to_string(v_real, ', ');
  end if;
  v_salida := v_envasado + v_descarte + v_his;
  if v_salida <= 0 then raise exception 'No hay nada envasado ni mermas en el día: no hay salida de soya que registrar.'; end if;

  -- J3: desde su fecha, el cierre lleva quién pesó y a qué hora; el peso de cada motivo se reparte entre los turnos según
  -- el borrador de cada jefe (si todos los turnos lo dejaron y el motivo tiene cantidades); si no, por lo envasado.
  v_j3 := p_fecha >= coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'jefe_turno_j3_desde'), date '2999-01-01');
  if v_j3 or (p_pesaje is not null and jsonb_typeof(p_pesaje) = 'object') then
    begin
      v_pesado_por := nullif(p_pesaje ->> 'pesado_por', '')::uuid;
      v_pesado_en := nullif(p_pesaje ->> 'pesado_en', '')::timestamptz;
    exception when data_exception then
      raise exception 'Revise quién pesó y la hora del pesaje.';
    end;
    if v_pesado_por is null then raise exception 'Elija quién pesó las mermas del día.'; end if;
    select * into w from public.trabajadores where id = v_pesado_por and activo;
    if w.id is null then raise exception 'Quien pesó no está en Personal (o está inactivo).'; end if;
    if v_pesado_en is null then raise exception 'Anote la hora del pesaje.'; end if;
    if v_pesado_en > now() + interval '5 minutes' then raise exception 'La hora del pesaje no puede ser futura.'; end if;
    if v_pesado_en < (p_fecha::timestamp at time zone 'America/La_Paz') then
      raise exception 'La hora del pesaje es anterior al día que se cierra.';
    end if;
    -- Pesó y registra la misma persona: la cuenta que registra es la de quien pesó, o firma con el PIN de quien pesó.
    v_misma := (w.usuario_id is not null and w.usuario_id = auth.uid()) or (w.jefe_turno_id is not null and w.jefe_turno_id = p_jefe);
  end if;
  v_borrador_ok := v_j3 and not exists (select 1 from public.turnos_planta x where x.id = any (v_turnos) and x.borrador_mermas_en is null);
  v_merma_turno := array_fill(0::numeric, array[array_length(v_turnos, 1)]);
  for v_merma in select * from jsonb_array_elements(v_mermas) loop
    v_pesos := '{}'; v_suma := 0;
    if v_borrador_ok then
      for i in 1 .. array_length(v_turnos, 1) loop
        v_pesos := v_pesos || coalesce((select b.cantidad from public.mermas_borrador_turno b
                                         where b.turno_id = v_turnos[i] and b.motivo_id = (v_merma ->> 'motivo_id')::uuid), 0);
        v_suma := v_suma + v_pesos[i];
      end loop;
    end if;
    v_por := case when v_borrador_ok and v_suma > 0 then 'borrador' else 'envasado' end;
    if v_por = 'envasado' then v_pesos := v_env; end if;
    v_partes := public.repartir_kg((v_merma ->> 'kg')::numeric, v_pesos);
    v_rep := '[]';
    for i in 1 .. array_length(v_turnos, 1) loop
      v_rep := v_rep || jsonb_build_object('turno_id', v_turnos[i], 'kg', v_partes[i],
                                           'cantidad', case when v_por = 'borrador' then v_pesos[i] end);
      if v_merma ->> 'destino' <> 'reproceso' then v_merma_turno[i] := v_merma_turno[i] + v_partes[i]; end if;
    end loop;
    v_mermas2 := v_mermas2 || (v_merma || jsonb_build_object('reparto_por', v_por, 'reparto', v_rep,
                   'unidad', public.unidad_borrador_merma(v_merma ->> 'destino')));
  end loop;
  v_mermas := v_mermas2;
  -- La soya que salió se reparte por lo que entró a cada turno: su envasado más su merma.
  v_peso_cons := '{}';
  for i in 1 .. array_length(v_turnos, 1) loop
    v_peso_cons := v_peso_cons || (v_env[i] + v_merma_turno[i]);
    v_turnos_json := jsonb_set(v_turnos_json, array[(i - 1)::text, 'merma_kg'], to_jsonb(v_merma_turno[i]));
  end loop;

  -- Fase 1: consumo medido (báscula de tolva o nivel del silo). Lo medido es lo que sale del silo.
  if p_consumo is not null and jsonb_typeof(p_consumo) = 'object' and nullif(p_consumo ->> 'kg', '') is not null then
    begin
      v_medido := round((p_consumo ->> 'kg')::numeric, 1);
    exception when data_exception then
      raise exception 'Los kg medidos de soya están mal escritos.';
    end;
    v_fuente := coalesce(nullif(p_consumo ->> 'fuente', ''), 'otro');
    if v_fuente not in ('tolva', 'nivel_silo', 'bascula', 'otro') then
      raise exception 'Indique de dónde sale la medición: báscula de tolva, nivel del silo, báscula u otra.';
    end if;
    v_nota_consumo := nullif(btrim(coalesce(p_consumo ->> 'nota', '')), '');
    if v_medido <= 0 or v_medido > 2000000 then raise exception 'Revise los kg medidos de soya.'; end if;
    if v_medido < v_salida then
      raise exception 'La soya medida (% kg) es menor que lo que salió del día (% kg entre envasado y mermas). Revise la medición o lo envasado.',
        translate(to_char(v_medido, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_salida, 'FM999,999,990.0'), ',.', '.,');
    end if;
    if v_fuente = 'otro' and v_nota_consumo is null then
      raise exception 'Si la medición no es de la tolva ni del nivel del silo, escriba cómo se midió.';
    end if;
  elsif public.control_activo('cierre_dia_consumo_medido') then
    raise exception 'Anote los kg de soya que salieron del silo (báscula de tolva o nivel del silo): el cierre del día ya no se registra solo con lo envasado.';
  end if;
  v_consumo := coalesce(v_medido, v_salida);

  -- Silo de soya: debe alcanzar (se bloquean los lotes antes de sumar).
  select codigo into v_silo from public.silos where id = p_silo and activo;
  if v_silo is null then raise exception 'Elija el silo de soya del que salió la materia prima.'; end if;
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = p_silo and clase = 'materia_prima' and estado = 'liberado' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_consumo then
    raise exception 'El silo % tiene % kg de soya; lo que salió en el día es % kg. Revise el silo o registre la recepción que falta.',
      v_silo, translate(to_char(v_disp, 'FM999,999,990.0'), ',.', '.,'), translate(to_char(v_consumo, 'FM999,999,990.0'), ',.', '.,');
  end if;

  -- Firma del jefe de día (un PIN errado cuenta el intento y no registra nada).
  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  insert into public.cierres_dia_planta (uid, linea_id, fecha, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg,
                                         reproceso_kg, salida_kg, mermas, turnos, novedades,
                                         consumo_medido_kg, consumo_fuente, consumo_nota, merma_no_explicada_kg,
                                         pesado_por, pesado_en, misma_persona_pesaje, reparto_por)
  values (p_uid, p_linea, p_fecha, p_silo, p_jefe, v_envasado, v_descarte, v_his, v_repro, v_salida, v_mermas,
          (select jsonb_agg(x || jsonb_build_object('parte_pct',
                   case when v_envasado = 0 then round(100.0 / jsonb_array_length(v_turnos_json), 1)
                        else round((x ->> 'envasado_kg')::numeric * 100 / v_envasado, 1) end))
             from jsonb_array_elements(v_turnos_json) x),
          nullif(btrim(coalesce(p_novedades, '')), ''),
          v_medido, case when v_medido is not null then v_fuente end, left(v_nota_consumo, 300),
          case when v_medido is not null then v_medido - v_salida end,
          v_pesado_por, v_pesado_en, v_misma, case when v_j3 then case when v_borrador_ok then 'borrador' else 'envasado' end end)
  returning * into c;

  -- Salida de soya repartida por turno, por orden de llegada de los lotes del silo.
  v_partes := public.repartir_kg(v_consumo, v_peso_cons);
  for i in 1 .. array_length(v_turnos, 1) loop
    continue when v_partes[i] <= 0;
    select * into t from public.turnos_planta where id = v_turnos[i];
    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, nota, cierre_dia_id)
    values (t.id, gen_random_uuid(), 'consumo', v_partes[i], p_silo, 'materia_prima',
            case when v_medido is null then 'Cierre del día (repartido)' else 'Cierre del día (medido, repartido)' end, c.id)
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
    select array_agg((x ->> 'kg')::numeric order by o) into v_partes
      from jsonb_array_elements(v_merma -> 'reparto') with ordinality q(x, o);
    for i in 1 .. array_length(v_turnos, 1) loop
      continue when v_partes[i] <= 0;
      insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, nota, destino, cierre_dia_id, etapa_id)
      values (v_turnos[i], gen_random_uuid(), 'merma', v_partes[i], mo.id,
              case when v_merma ->> 'reparto_por' = 'borrador' then 'Cierre del día (repartido por borrador)' else 'Cierre del día (repartido)' end,
              v_merma ->> 'destino', c.id, nullif(v_merma ->> 'etapa_id', '')::uuid)
      returning id into v_ev;
      if mo.silo_id is not null and mo.producto_id is not null then
        lm := public.merma_a_silo(t_ancla, mo, v_partes[i], v_ev);
      end if;
    end loop;
  end loop;

  -- E3 (M6): aviso si la soya salió de otro silo que el de la línea (Catálogos → Planta → Líneas).
  return jsonb_build_object('estado', 'ok', 'cierre_id', c.id, 'salida_kg', v_salida,
    'reparto_por', c.reparto_por, 'misma_persona_pesaje', v_misma,
    'consumo_kg', v_consumo, 'merma_no_explicada_kg', case when v_medido is not null then v_medido - v_salida end,
    'aviso_silo', case when ln.silo_materia_prima_id is not null and ln.silo_materia_prima_id <> p_silo then
      format('La soya salió de %s y el silo de la línea es %s: revise que sea correcto.', v_silo,
             (select codigo from public.silos where id = ln.silo_materia_prima_id)) end);
end $function$;

CREATE OR REPLACE FUNCTION public.balance_masa(p_linea uuid, p_desde date, p_hasta date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a producción.' using errcode = '42501'; end if;
  if p_hasta - p_desde > 92 or p_hasta < p_desde then raise exception 'Elija hasta tres meses.'; end if;
  with dias as (
    select t.fecha, count(*) as turnos, count(*) filter (where t.estado = 'cerrado') as por_aprobar,
           count(*) filter (where t.estado = 'abierto') as abiertos, array_agg(t.id) as ids
      from public.turnos_planta t
     where t.linea_id = p_linea and t.fecha between p_desde and p_hasta and public.linea_cierre_dia(t.linea_id, t.fecha)
     group by t.fecha
  ), filas as (
    select d.*, c.id as cierre_id, c.estado as cierre_estado, c.envasado_kg, c.salida_kg, c.consumo_medido_kg, c.consumo_fuente,
           c.merma_no_explicada_kg, c.mermas, c.pesado_en,
           coalesce(c.envasado_kg, (select coalesce(sum(e.kg), 0) from public.eventos_turno e
                                     where e.turno_id = any (d.ids) and e.tipo = 'envasado' and e.anulado_en is null)) as pt
      from dias d
      left join public.cierres_dia_planta c on c.linea_id = p_linea and c.fecha = d.fecha and c.estado <> 'anulado'
  ), det as (
    select f.fecha, x.cl, sum(x.kg) as kg
      from filas f cross join lateral (select public.clasificacion_merma(m) as cl, (m ->> 'kg')::numeric as kg from jsonb_array_elements(f.mermas) m) x
     group by f.fecha, x.cl
  ), tot as (
    select f.*, coalesce(f.consumo_medido_kg, f.salida_kg) as consumo,
           (select jsonb_object_agg(cl, kg) from det where det.fecha = f.fecha) as por_clase
      from filas f
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'fecha', fecha, 'turnos', turnos, 'turnos_por_aprobar', por_aprobar, 'turnos_abiertos', abiertos,
      'cierre_id', cierre_id, 'situacion', case when cierre_id is null then 'sin_cierre' when cierre_estado = 'aprobado' then 'aprobado' else 'por_aprobar' end,
      'producto_kg', pt, 'consumo_kg', consumo,
      'consumo_metodo', case when cierre_id is null then null when consumo_medido_kg is not null then 'medido' else 'calculado' end, 'consumo_fuente', consumo_fuente,
      'subproducto_kg', case when cierre_id is not null then coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) end,
      'descarte_kg', case when cierre_id is not null then coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) end,
      'por_clasificar_kg', case when cierre_id is not null then coalesce((por_clase ->> 'por_clasificar')::numeric, 0) end,
      'merma_real_kg', case when cierre_id is not null then coalesce((por_clase ->> 'merma_real')::numeric, 0) end,
      'reproceso_kg', case when cierre_id is not null then coalesce((por_clase ->> 'reproceso')::numeric, 0) end,
      'diferencia_kg', merma_no_explicada_kg,
      'comercial_pct', round(pt * 100 / nullif(consumo, 0), 1),
      'extrusion_pct', round(coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'descarte_pct', round(coalesce((por_clase ->> 'descarte_comercializable')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'merma_pct', round(coalesce((por_clase ->> 'merma_real')::numeric, 0) * 100 / nullif(consumo, 0), 1),
      'aprovechamiento_pct', round((pt + coalesce((por_clase ->> 'subproducto_extrusion')::numeric, 0)) * 100 / nullif(consumo, 0), 1),
      'mermas', (select jsonb_agg(jsonb_build_object('motivo', m ->> 'motivo', 'kg', (m ->> 'kg')::numeric, 'clasificacion', public.clasificacion_merma(m)))
                   from jsonb_array_elements(mermas) m),
      'borrador', case when cierre_id is null then (
          select jsonb_agg(jsonb_build_object('motivo', q.nombre, 'cantidad', q.n, 'unidad', q.u) order by q.nombre)
            from (select mo.nombre, sum(b.cantidad) as n, public.unidad_borrador_merma(mo.destino) as u
                    from public.mermas_borrador_turno b join public.motivos_planta mo on mo.id = b.motivo_id
                   where b.turno_id = any (ids) and b.cantidad > 0 group by mo.nombre, mo.destino) q) end
    ) order by fecha), '[]') into v from tot;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.aprobar_cierre_dia(p_cierre uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cierres_dia_planta;
  v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_admin boolean := public.es_administrador() or public.tiene_perfil('administrador');
  v_propio boolean;
  ln public.lineas_planta;
  v_consumo numeric;
  v_pct numeric;
  v_rend numeric;
  v_aviso text;
begin
  if not (v_admin or public.tiene_perfil('produccion') or public.tiene_perfil('gerencia')) then
    raise exception 'Solo producción o el administrador aprueban el cierre del día (gerencia, si pesó y registró la misma persona).' using errcode = '42501';
  end if;
  select * into c from public.cierres_dia_planta where id = p_cierre for update;
  if c.id is null then raise exception 'El cierre del día no existe.'; end if;
  -- J3: si pesó y registró la misma persona, lo aprueba gerencia o el administrador; gerencia aprueba solo esos días.
  if coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('gerencia')) then
    raise exception 'Pesó y registró la misma persona: este día lo aprueba gerencia o el administrador.' using errcode = '42501';
  end if;
  if not coalesce(c.misma_persona_pesaje, false) and not (v_admin or public.tiene_perfil('produccion')) then
    raise exception 'Gerencia aprueba solo los días que pesó y registró la misma persona: este lo aprueba producción.' using errcode = '42501';
  end if;
  if c.estado = 'aprobado' then raise exception 'El cierre del día ya está aprobado.'; end if;
  if c.estado = 'anulado' then raise exception 'El cierre del día está anulado: registre uno nuevo.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha
               and (estado = 'abierto' or correccion_hasta > now())) then
    raise exception 'Hay un turno del día abierto o en corrección: termínelo antes de aprobar.';
  end if;
  -- Como en los turnos: quien registró el día (el cierre o alguno de sus turnos) no lo aprueba; el administrador sí, con motivo.
  v_propio := c.registrado_por = auth.uid()
           or exists (select 1 from public.turnos_planta t
                       where t.linea_id = c.linea_id and t.fecha = c.fecha and public.registro_turno(t.id));
  if v_propio and not v_admin then
    raise exception 'Usted registró este día: lo aprueba otra persona de producción o el administrador.' using errcode = '42501';
  end if;
  if v_propio and coalesce(length(v_motivo), 0) < 5 then
    raise exception 'Usted registró este día: escriba el motivo para aprobarlo (queda en el historial).';
  end if;
  if v_propio and public.control_activo('aprobacion_otra_persona') then
    raise exception 'Usted registró este día: lo aprueba otra persona.' using errcode = '42501';
  end if;
  -- Producción · Fase 2: la misma tolerancia que el turno, con la del día de la línea.
  if public.control_activo('cierre_dia_tolerancia') then
    select * into ln from public.lineas_planta where id = c.linea_id;
    v_consumo := coalesce(c.consumo_medido_kg, c.salida_kg);
    if c.merma_no_explicada_kg is not null and v_consumo > 0 then
      v_pct := round(c.merma_no_explicada_kg * 100.0 / v_consumo, 2);
      if v_pct > coalesce(ln.tolerancia_dia_pct, 1.5) then
        v_aviso := 'Diferencia de balance pendiente de investigación ' || public.pct_texto(v_pct) || ' (tolerancia del día ' || public.pct_texto(coalesce(ln.tolerancia_dia_pct, 1.5)) || ')';
      end if;
    end if;
    if v_consumo > 0 and (ln.rendimiento_min_pct is not null or ln.rendimiento_max_pct is not null) then
      v_rend := round(c.envasado_kg * 100.0 / v_consumo, 2);
      if v_rend < coalesce(ln.rendimiento_min_pct, 0) or v_rend > coalesce(ln.rendimiento_max_pct, 100) then
        v_aviso := coalesce(v_aviso || '; ', '') || 'Rendimiento ' || public.pct_texto(v_rend) || ' fuera del rango de la línea';
      end if;
    end if;
    if v_aviso is not null and coalesce(length(v_motivo), 0) < 5 then
      raise exception '%: escriba el motivo para aprobar el día.', v_aviso;
    end if;
  end if;

  update public.cierres_dia_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(),
         motivo_aprobacion = case when v_propio or v_aviso is not null then left(v_motivo, 300) end
   where id = c.id;
  insert into public.turnos_historial (turno_id, accion, motivo)
  select id, case when v_propio or v_aviso is not null then 'aprobado_con_motivo' else 'aprobado' end,
         case when v_propio or v_aviso is not null then left(case when v_propio then 'Aprobación propia (cierre del día): ' else 'Cierre del día: ' end
           || coalesce(v_aviso || '. ', '') || v_motivo, 300) end
    from public.turnos_planta where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
  update public.turnos_planta
     set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now(), aprobado_fuera_tolerancia = v_aviso is not null,
         motivo_aprobacion = case when v_propio then left(v_motivo, 300) end
   where linea_id = c.linea_id and fecha = c.fecha and estado = 'cerrado';
end $function$;

alter table public.cierres_dia_planta drop constraint cierres_dia_planta_consumo_medido;
alter table public.cierres_dia_planta drop column captura, drop column en_proceso_inicial_kg, drop column en_proceso_final_kg;
drop table public.cierre_pesajes_historial;
drop table public.cierre_conceptos;
drop table public.cierre_pesajes;
alter table public.cierres_dia_planta add constraint cierres_dia_planta_consumo_medido check ((consumo_medido_kg is null and consumo_fuente is null and merma_no_explicada_kg is null)
    or (consumo_medido_kg >= salida_kg and consumo_fuente in ('tolva', 'nivel_silo', 'bascula', 'otro') and merma_no_explicada_kg = consumo_medido_kg - salida_kg));
