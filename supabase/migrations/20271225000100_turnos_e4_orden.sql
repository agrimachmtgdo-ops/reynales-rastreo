-- Turnos · E4 (prueba de punta a punta 13-dic, «orden y limpieza»), aprobada por Ronald con el informe.
--  B1 · Balance: rendimiento sumando lo recuperado (HIS-EXT, partido, harina) frente al teórico, además del de producto.
--  B2 · Balance: las mermas de un grupo muestran cada motivo una sola vez (el cierre del día las repartía en 3 turnos).
--  B3 · Harina estimada: un lote a granel por día de llenado (antes un lote juntaba varios días).
--  B5 · Al cerrar el turno, el asiento vigente vuelve aunque no haya cambiado (aviso de silo lleno incluido).
--  B4 (tablas de altura) es dato de Catálogos; B6 es la prueba 209 (sin cambio en la base).
-- Reversión: supabase/revertir/20271225000100_turnos_e4_orden.sql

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
    -- E4 (B2): cada motivo una sola vez por grupo (el cierre del día reparte la merma en los 3 turnos).
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden_destino')::int, (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', g.etapa, 'orden', min(g.orden), 'estimada', g.estimada,
                                  'destino', g.destino,
                                  'orden_destino', case g.destino when 'descarte' then 1 when 'his_ext' then 2 when 'partido' then 3
                                                        when 'harina' then 4 else 5 end,
                                  'kg', sum(g.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', g.motivo, 'kg', g.kg) order by g.kg desc, g.motivo)) x
          from (select coalesce(et.nombre, 'Sin etapa') as etapa, min(et.orden) as orden, e.estimada,
                       coalesce(e.destino, 'descarte') as destino, m.nombre as motivo, sum(e.kg) as kg
                  from public.eventos_turno e
                  left join public.etapas_planta et on et.id = e.etapa_id
                  left join public.motivos_planta m on m.id = e.motivo_id
                 where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
                 group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte'), m.nombre) g
         group by g.etapa, g.estimada, g.destino) q),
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
                                      'teorico_pct', case when v_teorico > 0 and v_kg_t is not null then round(v_kg_t / v_teorico * 100, 1) end,
                                      -- E4 (B1): lo recuperado (HIS-EXT, partido, harina) no es pérdida: rendimiento sumándolo.
                                      'recuperado_kg', v_recuperado,
                                      'con_recuperado_kg_t', case when v_soya > 0 and v_recuperado > 0 then round((v_prod + v_recuperado) / (v_soya / 1000), 0) end,
                                      'con_recuperado_pct', case when v_teorico > 0 and v_soya > 0 and v_recuperado > 0
                                                                 then round((v_prod + v_recuperado) / (v_soya / 1000) / v_teorico * 100, 1) end),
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
    -- E4 (B5): sin cambio igual devuelve el asiento vigente (al cerrar con una parada abierta ya se había recalculado).
    if v_hay and v_old_silo is not null then
      select codigo, capacidad_kg into v_silo_codigo, v_cap from public.silos where id = v_old_silo;
      select s2.codigo into v_sig from public.silos s2
       where s2.linea_id = li.id and s2.activo and s2.id <> v_old_silo
       order by public.saldo_silo(s2.id), s2.codigo limit 1;
      return jsonb_build_object('aplica', true, 'cambio', false, 'llenado_kg', v_old_llen, 'silo', v_silo_codigo,
                                'lote', (select codigo from public.lotes_producidos where id = v_old_lote),
                                'parcial', t.estado = 'abierto', 'capacidad_kg', v_cap,
                                'saldo_silo_kg', round(public.saldo_silo(v_old_silo), 1), 'silo_siguiente', v_sig,
                                'faltante_kg', round(v_old_falta, 1),
                                'sobre_capacidad', v_cap is not null and public.saldo_silo(v_old_silo) > v_cap);
    end if;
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
       and fecha_produccion = t.fecha  -- E4 (B3): un lote a granel por día de llenado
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
