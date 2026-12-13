-- Turnos · E2 (prueba de punta a punta del 13-dic-2026): balance de harina que sirva.
--  A4 · En una línea estimada (harina) la salida de la línea es el llenado del silo, no lo envasado (que sale del silo,
--       a veces de otro turno). El turno y el día no se juzgan: el semáforo es «estimado» y la diferencia real se revisa
--       en el corte quincenal. Aprobar el turno o el parte diario ya no pide motivo por rendimiento ni por diferencia.
--  M4 · Una sola tolerancia por turno: la de la línea (tolerancia_turno_pct), también para aprobar.
--  M3 · Capacidad de una línea estimada = suma de sus extrusoras activas (se mantiene sola); el OEE usa el llenado.
-- Reversión: supabase/revertir/20271222000100_turnos_e2_balance_harina.sql

CREATE OR REPLACE FUNCTION public.diferencia_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_entra numeric; v_envasado numeric; v_silo numeric; v_merma numeric; v_dif numeric; v_tol numeric;
  v_llenado numeric; v_est boolean; v_salida numeric;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'llenado'), 0)
    into v_entra, v_envasado, v_silo, v_merma, v_llenado
    from public.eventos_turno
   where turno_id = p_turno and anulado_en is null;
  -- E2 (M4): una sola tolerancia por turno, la de la línea (Catálogos → Planta → Líneas). La de Configuración queda
  -- solo para un turno sin línea.
  select l.tolerancia_turno_pct, l.registro_produccion = 'estimado' into v_tol, v_est
    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id where t.id = p_turno;
  v_tol := coalesce(v_tol, public.config_numero('turnos_tolerancia_pct', 3));
  v_est := coalesce(v_est, false);
  -- E2 (A4): en una línea estimada (harina) lo que sale de la línea es el llenado del silo; el envasado sale del silo.
  v_salida := case when v_est then v_llenado else v_envasado end + v_silo + v_merma;
  v_dif := case when v_entra > 0 then round((v_entra - v_salida) / v_entra * 100, 2) end;
  return jsonb_build_object(
    'entra_kg', v_entra, 'envasado_kg', v_envasado, 'silo_kg', v_silo, 'merma_kg', v_merma, 'llenado_kg', v_llenado,
    'diferencia_kg', v_entra - v_salida,
    'diferencia_pct', v_dif, 'tolerancia_pct', v_tol, 'estimado', v_est,
    -- Sin materia prima registrada no hay con qué comparar: se revisa como si estuviera fuera.
    -- E2 (A4): la harina estimada no se juzga por turno: la diferencia real se revisa en el corte quincenal.
    'fuera', not v_est and (v_dif is null or abs(v_dif) > v_tol));
end $function$;

CREATE OR REPLACE FUNCTION public.rendimiento_turno(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_consumo numeric; v_envasado numeric; v_mermas integer; v_pct numeric;
  v_con_rango boolean; v_fuera boolean; v_sin_merma boolean; v_aviso text;
  v_est boolean; v_llenado numeric;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  select coalesce(sum(kg) filter (where tipo = 'consumo'), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         count(*) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso'),
         coalesce(sum(kg) filter (where tipo = 'llenado'), 0)
    into v_consumo, v_envasado, v_mermas, v_llenado
    from public.eventos_turno
   where turno_id = p_turno and anulado_en is null;
  -- E2 (A4): en una línea estimada (harina) el rendimiento es llenado ÷ consumo por receta, solo informativo:
  -- no pide motivo al aprobar (la diferencia real se revisa en el corte quincenal).
  v_est := l.registro_produccion = 'estimado';
  v_pct := case when v_consumo > 0 then round(case when v_est then v_llenado else v_envasado end / v_consumo * 100, 1) end;
  v_con_rango := not v_est and (l.rendimiento_min_pct is not null or l.rendimiento_max_pct is not null);
  v_fuera := v_con_rango and v_pct is not null
             and (v_pct < coalesce(l.rendimiento_min_pct, 0) or v_pct > coalesce(l.rendimiento_max_pct, 100));
  v_sin_merma := v_con_rango and v_consumo > 0 and v_mermas = 0;
  v_aviso := case when v_fuera or v_sin_merma then
    'Rendimiento de ' || public.pct_texto(v_pct) || ': revise consumo y mermas antes de aprobar'
    || case when v_sin_merma and not v_fuera then ' (el turno no tiene mermas registradas)' else '' end end;
  return jsonb_build_object(
    'consumo_kg', v_consumo, 'envasado_kg', v_envasado, 'mermas', v_mermas,
    'rendimiento_pct', v_pct, 'min_pct', l.rendimiento_min_pct, 'max_pct', l.rendimiento_max_pct,
    'con_rango', v_con_rango, 'fuera_rango', coalesce(v_fuera, false), 'sin_merma', coalesce(v_sin_merma, false),
    'pide_motivo', coalesce(v_fuera or v_sin_merma, false), 'aviso', v_aviso,
    'estimado', v_est, 'llenado_kg', v_llenado);
end $function$;

CREATE OR REPLACE FUNCTION public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text DEFAULT 'turno'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0; v_his_ext numeric := 0; v_partido numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
  -- T1b: producto en proceso, envasado con su peso real y rendimiento en tres cifras.
  v_primero uuid; v_ultimo uuid;
  v_proc_ini numeric; v_proc_fin numeric; v_ini_reg boolean; v_fin_reg boolean; v_disp numeric;
  v_env_nom numeric := 0; v_env_est numeric := 0;
  v_teorico numeric; v_kg_t numeric; v_rend_ms numeric; v_ms_env numeric;
  -- E2 (A4): línea con producción estimada (harina): sale de la línea el llenado del silo.
  v_est boolean; v_llenado numeric := 0; v_prod numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  -- T1a: tolerancia según el periodo (el turno es informativo; día y semana, el oficial).
  v_tol := case p_periodo when 'dia' then l.tolerancia_dia_pct when 'semana' then l.tolerancia_balance_pct
                          else l.tolerancia_turno_pct end;

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- T1b: lo que había dentro de la línea al abrir el primer turno y lo que quedó al cerrar el último.
  select id into v_primero from public.turnos_planta where id = any (p_turnos) order by abierto_en, id limit 1;
  select id into v_ultimo from public.turnos_planta where id = any (p_turnos) order by abierto_en desc, id desc limit 1;
  v_proc_ini := public.en_proceso_kg(v_primero, 'apertura');
  v_proc_fin := public.en_proceso_kg(v_ultimo, 'cierre');
  v_ini_reg := v_proc_ini is not null; v_fin_reg := v_proc_fin is not null;
  v_proc_ini := coalesce(v_proc_ini, 0); v_proc_fin := coalesce(v_proc_fin, 0);
  v_disp := v_entradas + v_proc_ini - v_proc_fin;

  -- Humedad de entrada (T1a): la medida en el turno en la alimentación de la extrusora (etapa marcada
  -- «humedad de entrada»); si no se midió, la de la recepción de cada lote consumido (dato del mismo grano).
  select round(avg(e.valor), 2), count(*) into v_h_e, v_h_e_medidas
    from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
   where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_entrada;
  if v_h_e is not null then
    v_h_e_origen := 'medida';
  else
    select coalesce(sum((d ->> 'kg')::numeric), 0),
           coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
      into v_kg_h, v_ms_h
      from public.eventos_turno e
      cross join lateral jsonb_array_elements(e.detalle) d
      join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
     where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
    if v_kg_h > 0 then
      v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
      v_h_e_origen := 'recepcion';
      if v_kg_h < v_entradas - 0.5 then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
          'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
      end if;
    end if;
  end if;

  -- Mermas por grupo (M1): el reproceso vuelve a la línea y no es pérdida; HIS-EXT, grano partido y
  -- «pasa a harina» salen de la línea pero se aprovechan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('his_ext', 'partido', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'his_ext'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'partido'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_his_ext, v_partido, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  -- T1b: el envasado cuenta con su peso real (big bag de balanza; sacos corregidos con la muestra de 5).
  select coalesce(sum(kg_balance), 0), coalesce(sum(kg_balance) filter (where origen = 'nominal'), 0),
         coalesce(sum(kg_balance) filter (where origen = 'estimado'), 0)
    into v_env, v_env_nom, v_env_est
    from public.envasado_balance(p_turnos);
  v_est := l.registro_produccion = 'estimado';
  select coalesce(sum(kg), 0) into v_llenado from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'llenado' and anulado_en is null;
  -- E2 (A4): en la harina lo envasado sale del silo (puede ser de otro turno): la salida de la línea es el llenado.
  v_prod := case when v_est then v_llenado else v_env end;
  v_salidas := v_prod + v_trans;
  if v_env_nom > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'peso_nominal',
      'texto', format('%s kg envasados con peso nominal (big bags sin peso de balanza o sacos sin muestra de 5). El balance es menos confiable.', round(v_env_nom)));
  end if;
  if v_merma_est > 0 then
    v_avisos := v_avisos || jsonb_build_object('tipo', 'merma_estimada',
      'texto', format('%s kg de merma son estimados. Si se pesan, el balance es más confiable.', round(v_merma_est)));
  end if;

  -- Tipos consumidos que no están marcados para esta línea (solo aviso, nunca bloquea).
  select v_avisos || coalesce(jsonb_agg(jsonb_build_object('tipo', 'tipo_no_marcado', 'producto_id', q.id, 'producto', q.nombre,
           'texto', format('%s no está marcado para la línea %s: se consumieron %s kg. Revise si fue a propósito.', q.nombre, l.nombre, round(q.kg)))
           order by q.nombre), '[]')
    into v_avisos
    from (select p.id, p.nombre, sum((d ->> 'kg')::numeric) kg
            from public.eventos_turno e
            cross join lateral jsonb_array_elements(e.detalle) d
            join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
            join public.productos p on p.id = lp.producto_id
           where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
             and public.tipo_no_marcado(p.id, p_linea)
           group by p.id, p.nombre) q;

  -- Humedad de salida (solo base seca), T1a: solo medidas del mismo turno, nunca de otro. Cada envasado
  -- o transferencia toma la última medida anterior de su turno (o la primera posterior si no hay antes),
  -- y el promedio se pondera por esos kg.
  if l.base_seca then
    select round(sum(s.kg * h.valor) / nullif(sum(s.kg) filter (where h.valor is not null), 0), 2),
           coalesce(sum(s.kg) filter (where h.valor is null), 0)
      into v_h_s, v_sin_h
      from public.eventos_turno s
      left join lateral (
        select e.valor from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
         where e.turno_id = s.turno_id and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         order by (e.registrado_en <= s.registrado_en) desc,
                  abs(extract(epoch from e.registrado_en - s.registrado_en))
         limit 1) h on true
     where s.turno_id = any (p_turnos) and s.tipo in ('envasado', 'transferencia') and s.anulado_en is null;
    select count(*), max(e.registrado_en) into v_h_s_medidas, v_h_s_cuando
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida;
    select et.nombre into v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_sin_h > 0 then
      -- Un turno envasó sin medir la humedad de salida: no se calcula (gris), no se toma la de otro turno.
      v_h_s := null;
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad_salida',
        'texto', format('%s kg salieron en un turno sin humedad de salida medida: no se puede calcular. Registre la humedad en ese turno.', round(v_sin_h)));
    elsif v_salidas = 0 then
      v_h_s := coalesce((select round(avg(e.valor), 2) from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
                          where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida), v_h_e);
    end if;
    if v_entradas > 0 and v_h_e is null then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', 'Falta la humedad de entrada: no se puede calcular. Mídala en la alimentación de la extrusora.');
    end if;
  end if;

  -- Diferencia no explicada. T1b: sobre lo disponible = consumo + en proceso al inicio − en proceso al final.
  if v_entradas > 0 or v_proc_ini > 0 then
    if v_disp <= 0 then
      v_semaforo := 'error_datos';
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Quedó más producto en proceso (%s kg) que lo que entró y había al inicio (%s kg): revise el producto en proceso.',
                        round(v_proc_fin), round(v_entradas + v_proc_ini)));
    else
      if l.base_seca and v_h_e is not null and v_h_s is not null then
        v_ms_e := v_disp * (1 - v_h_e / 100);
        v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
        v_dif_ms := v_ms_e - v_ms_s;
        v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
        v_dif := v_dif_ms / (1 - v_h_e / 100);
        v_agua := v_disp - v_merma - v_merma_est - v_salidas - v_dif;
        v_ref := v_dif_ms_pct;
        v_ms_env := v_prod * (1 - v_h_s / 100);
        v_rend_ms := round(v_ms_env / v_ms_e * 100, 1);
      else
        v_dif := v_disp - v_merma - v_merma_est - v_salidas;
        v_ref := round(v_dif / v_disp * 100, 2);
      end if;
      v_dif_pct := round(v_dif / v_disp * 100, 2);
      v_semaforo := case
        -- T1a: salió más de lo que había (en kg): falta un consumo o hay un registro duplicado.
        when v_salidas + v_merma + v_merma_est > v_disp + 0.5 then 'error_datos'
        -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
        when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
        when abs(v_ref) <= v_tol then 'verde'
        when abs(v_ref) <= 2 * v_tol then 'amarillo'
        else 'rojo' end;
      -- E2 (A4): la harina estimada no se juzga por turno ni por día (consumo y llenado salen de la receta):
      -- la diferencia real se revisa en el corte quincenal.
      if v_est then v_semaforo := 'estimado'; end if;
      if v_semaforo = 'error_datos' then
        v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
          'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos y en proceso (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                          round(v_salidas + v_merma + v_merma_est), round(v_disp), round(v_salidas + v_merma + v_merma_est - v_disp)));
      end if;
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

  -- T1b: kg de producto por tonelada de soya y % del teórico del producto de la línea.
  if v_est and v_semaforo is distinct from 'sin_datos' then
    v_semaforo := 'estimado';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'estimado',
      'texto', 'Harina estimada por horas de extrusora: consumo y llenado salen de la receta. La diferencia real se revisa en el corte quincenal.');
  end if;
  if v_soya > 0 then v_kg_t := round(v_prod / (v_soya / 1000), 0); end if;
  select p.rendimiento_teorico_kg_t into v_teorico from public.productos p where p.id = l.producto_id;

  v_obs := coalesce(l.observacion_hasta,
                    (select min(fecha) + 28 from public.turnos_planta where linea_id = p_linea));
  v_en_obs := v_obs is null or (select max(fecha) from public.turnos_planta where id = any (p_turnos)) < v_obs;

  select sum(c.lectura - a.lectura) into v_kwh
    from public.lecturas_energia_turno a
    join public.lecturas_energia_turno c on c.turno_id = a.turno_id and c.equipo_id = a.equipo_id and c.momento = 'cierre'
   where a.turno_id = any (p_turnos) and a.momento = 'apertura';

  return jsonb_build_object(
    'linea_id', l.id, 'linea', l.nombre, 'codigo', l.codigo, 'base_seca', l.base_seca,
    'periodo', coalesce(p_periodo, 'turno'),
    'tolerancia_pct', v_tol,
    'tolerancias', jsonb_build_object('turno', l.tolerancia_turno_pct, 'dia', l.tolerancia_dia_pct, 'semana', l.tolerancia_balance_pct),
    'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e,
                                   'humedad_origen', v_h_e_origen, 'humedad_medidas', v_h_e_medidas),
    'consumos', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto', x ->> 'codigo'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'codigo', d ->> 'codigo', 'kg', sum((d ->> 'kg')::numeric),
                                  'humedad_pct', max(r.humedad_pct), 'silo', max(s.codigo),
                                  'producto_id', p.id, 'producto', p.nombre,
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, d ->> 'codigo', p.id, p.nombre) q),
    'por_tipo', (select coalesce(jsonb_agg(x order by x ->> 'clase', x ->> 'producto'), '[]') from (
        select jsonb_build_object('clase', e.clase, 'producto_id', p.id, 'producto', coalesce(p.nombre, 'Sin tipo'),
                                  'kg', sum((d ->> 'kg')::numeric),
                                  'pct', case when v_entradas > 0 then round(sum((d ->> 'kg')::numeric) / v_entradas * 100, 1) end,
                                  'humedad_pct', round(sum((d ->> 'kg')::numeric * r.humedad_pct)
                                                       / nullif(sum((d ->> 'kg')::numeric) filter (where r.humedad_pct is not null), 0), 2),
                                  'lotes', count(distinct d ->> 'codigo'),
                                  'silos', coalesce(jsonb_agg(distinct s.codigo) filter (where s.codigo is not null), '[]'),
                                  'no_marcado', coalesce(public.tipo_no_marcado(p.id, p_linea), false)) x
          from public.eventos_turno e
          cross join lateral jsonb_array_elements(e.detalle) d
          left join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
          left join public.lotes_producidos lp on lp.id = (d ->> 'lote_id')::uuid
          left join public.productos p on p.id = lp.producto_id
          left join public.silos s on s.id = e.silo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null
         group by e.clase, p.id, p.nombre) q),
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', coalesce(et.nombre, 'Sin etapa'), 'orden', min(et.orden), 'estimada', e.estimada,
                                  'destino', coalesce(e.destino, 'descarte'),
                                  'orden_destino', case coalesce(e.destino, 'descarte') when 'descarte' then 1 when 'his_ext' then 2 when 'partido' then 3
                                                        when 'harina' then 4 else 5 end,
                                  'kg', sum(e.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', m.nombre, 'kg', e.kg))) x
          from public.eventos_turno e
          left join public.etapas_planta et on et.id = e.etapa_id
          left join public.motivos_planta m on m.id = e.motivo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
         group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte')) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto', x ->> 'presentacion'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', b.presentacion,
                                  'kg', sum(b.kg_balance), 'kg_registrado', sum(b.kg), 'unidades', sum(b.unidades),
                                  -- Origen del peso: el menos confiable del grupo.
                                  'origen', case when bool_or(b.origen = 'nominal') then 'nominal'
                                                 when bool_or(b.origen = 'estimado') then 'estimado' else 'pesado' end,
                                  'muestra_kg', max(b.muestra_kg),
                                  'lotes', jsonb_agg(distinct b.lote)) x
          from public.envasado_balance(p_turnos) b join public.productos p on p.id = b.producto_id
         group by p.nombre, b.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_nominal_kg', v_env_nom, 'envasado_estimado_kg', v_env_est,
    'proceso', jsonb_build_object('inicio_kg', v_proc_ini, 'fin_kg', v_proc_fin, 'inicio_registrado', v_ini_reg,
                                  'fin_registrado', v_fin_reg, 'disponible_kg', v_disp),
    'rendimiento', jsonb_build_object('ms_pct', v_rend_ms, 'ms_salida_kg', round(v_ms_env), 'ms_entrada_kg', round(v_ms_e),
                                      'kg_t', v_kg_t, 'envasado_t', round(v_env / 1000, 1), 'soya_t', round(v_soya / 1000, 1),
                                      'teorico_kg_t', v_teorico,
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end),
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso,
                                        'his_ext_kg', v_his_ext, 'partido_kg', v_partido),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo, 'estimado', v_est, 'llenado_kg', v_llenado,
    'rendimiento_pct', case when v_entradas > 0 then round(v_prod / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_prod / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $function$;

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
$function$;

-- M3 · Capacidad de la línea estimada = suma de las capacidades de sus equipos activos.
CREATE OR REPLACE FUNCTION public.capacidad_extrusoras(p_linea uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select nullif(round(coalesce(sum(capacidad_kg_h), 0), 1), 0) from public.equipos_planta
   where linea_id = p_linea and activo and capacidad_kg_h is not null
$function$;
revoke execute on function public.capacidad_extrusoras(uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_capacidad_linea_estimada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cap numeric;
begin
  if tg_table_name = 'lineas_planta' then
    if new.registro_produccion = 'estimado' then
      v_cap := public.capacidad_extrusoras(new.id);
      if v_cap is not null then new.capacidad_kg_h := v_cap; end if;
    end if;
    return new;
  end if;
  -- equipos_planta: recalcula la línea (y la anterior si el equipo cambió de línea).
  update public.lineas_planta l set capacidad_kg_h = public.capacidad_extrusoras(l.id)
   where l.registro_produccion = 'estimado' and public.capacidad_extrusoras(l.id) is not null
     and l.id in (case when tg_op <> 'DELETE' then new.linea_id end, case when tg_op <> 'INSERT' then old.linea_id end);
  return null;
end $function$;
revoke execute on function public.trg_capacidad_linea_estimada() from public, anon, authenticated;

drop trigger if exists lineas_planta_capacidad_estimada on public.lineas_planta;
create trigger lineas_planta_capacidad_estimada before insert or update of registro_produccion, capacidad_kg_h on public.lineas_planta
  for each row execute function public.trg_capacidad_linea_estimada();
drop trigger if exists equipos_planta_capacidad_linea on public.equipos_planta;
create trigger equipos_planta_capacidad_linea after insert or update of capacidad_kg_h, activo, linea_id or delete on public.equipos_planta
  for each row execute function public.trg_capacidad_linea_estimada();

-- Hoy: la harina integral pasa de 2.500 a 2.000 kg/h (Extrusora - 1 y - 2 de 1.000 kg/h).
update public.lineas_planta set capacidad_kg_h = capacidad_kg_h where registro_produccion = 'estimado';
