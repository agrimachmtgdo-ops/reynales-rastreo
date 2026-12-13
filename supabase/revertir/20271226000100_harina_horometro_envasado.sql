-- Reversión de 20271226000100_harina_horometro_envasado: vuelve el medidor obligatorio, el estimado por horario y receta,
-- la energía por lecturas y el factor mínimo 0,50. Se detiene si ya hay envasados desde silo o un factor menor que 0,50.
do $$
begin
  if exists (select 1 from public.envasados_silo) then
    raise exception 'Hay envasados desde silo registrados: anúlelos y muévalos antes de revertir (no se pierden datos).';
  end if;
  if exists (select 1 from public.lineas_planta where factor_capacidad < 0.50) then
    raise exception 'Hay líneas con factor menor que 0,50: súbalo a 0,50 antes de revertir.';
  end if;
end $$;

drop function if exists public.anular_envasado_silo(uuid, text);
drop function if exists public.envasar_desde_silo(jsonb);
alter table public.movimientos_lote drop column if exists envasado_silo_id;
drop table if exists public.envasados_silo;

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

create or replace function public.datos_costo_turnos(p_turnos uuid[])
returns jsonb
language sql stable security definer set search_path = public
as $$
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
    select q.nombre as equipo, sum(a.lectura) as apertura, sum(c.lectura) as cierre,
           sum(c.lectura - a.lectura) as kwh, count(*) as turnos,
           count(*) filter (where a.lectura is null or c.lectura is null) as incompletas
      from (select distinct turno_id, equipo_id from public.lecturas_energia_turno where turno_id = any (p_turnos)) k
      join public.equipos_planta q on q.id = k.equipo_id
      left join public.lecturas_energia_turno a on a.turno_id = k.turno_id and a.equipo_id = k.equipo_id and a.momento = 'apertura'
      left join public.lecturas_energia_turno c on c.turno_id = k.turno_id and c.equipo_id = k.equipo_id and c.momento = 'cierre'
     group by q.nombre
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
$$;
revoke execute on function public.datos_costo_turnos(uuid[]) from public, anon, authenticated;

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


create or replace function public.guardar_lecturas_turno(p_turno uuid, p_linea uuid, p_momento text, p_lecturas jsonb)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e record;
  v numeric;
  inicio numeric;
begin
  for e in select id, nombre from public.equipos_planta where linea_id = p_linea and activo and medidor_energia order by nombre loop
    v := (select (x ->> 'lectura')::numeric from jsonb_array_elements(coalesce(p_lecturas, '[]')) x
           where x ->> 'equipo_id' = e.id::text limit 1);
    if v is null then
      raise exception 'Falta la lectura de energía de %.', e.nombre;
    end if;
    if v < 0 then
      raise exception 'La lectura de % no puede ser negativa.', e.nombre;
    end if;
    if p_momento = 'cierre' then
      select lectura into inicio from public.lecturas_energia_turno where turno_id = p_turno and equipo_id = e.id and momento = 'apertura';
      if inicio is not null and v < inicio then
        raise exception 'La lectura final de % (%) es menor que la de inicio (%).', e.nombre, v, inicio;
      end if;
    end if;
    insert into public.lecturas_energia_turno (turno_id, equipo_id, momento, lectura)
    values (p_turno, e.id, p_momento, v)
    on conflict (turno_id, equipo_id, momento) do update set lectura = excluded.lectura;
  end loop;
end $$;
revoke execute on function public.guardar_lecturas_turno(uuid, uuid, text, jsonb) from public, anon, authenticated;

create or replace function public.guardar_estimado_linea(p_linea uuid, p_registro text, p_factor numeric, p_aditivos_pct numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian la estimación de la línea.' using errcode = '42501';
  end if;
  if p_registro not in ('pesado', 'estimado') then raise exception 'Elija cómo se registra la producción.'; end if;
  if p_factor is null or p_factor < 0.5 or p_factor > 1.5 then raise exception 'El factor de ajuste va de 0,50 a 1,50.'; end if;
  if p_aditivos_pct is not null and (p_aditivos_pct < 0 or p_aditivos_pct > 50) then
    raise exception 'La proporción de aditivos va de 0 a 50 %%.';
  end if;
  update public.lineas_planta
     set registro_produccion = p_registro, factor_capacidad = round(p_factor, 2), aditivos_receta_pct = round(p_aditivos_pct, 2)
   where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;


drop function if exists public.fijar_factor_carga(numeric);
drop function if exists public.energia_periodo(date, date);
drop function if exists public.energia_turno(uuid);
drop function if exists public.energia_turno_interna(uuid);
drop function if exists public.horas_equipos_turno(uuid);
drop table if exists public.lecturas_horometro_turno;
delete from public.configuracion where clave = 'factor_carga_energia';
alter table public.equipos_planta drop constraint if exists equipos_planta_potencia_kw_check;
alter table public.equipos_planta drop column if exists horometro;
alter table public.equipos_planta drop column if exists potencia_kw;
alter table public.lineas_planta drop constraint if exists lineas_planta_factor_capacidad_check;
alter table public.lineas_planta add constraint lineas_planta_factor_capacidad_check
  check (factor_capacidad >= 0.50 and factor_capacidad <= 1.50);
