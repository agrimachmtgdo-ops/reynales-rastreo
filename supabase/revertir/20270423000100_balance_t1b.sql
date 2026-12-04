-- Reversión de 20270423000100_balance_t1b.sql: vuelve el balance de T1a y el envasado de T0.
-- Se pierden el producto en proceso, el peso de balanza de los big bags (los kg quedan como se registraron),
-- las muestras de sacos (se borran esos eventos) y el rendimiento teórico.
set search_path = public, extensions;

drop function if exists public.balance_oficial(uuid, date, text);
drop function if exists public.guardar_teorico_producto(uuid, numeric);
drop function if exists public.guardar_en_proceso(uuid, text, jsonb);
drop function if exists public.registrar_muestra_sacos(uuid, jsonb);

create or replace function public.calcular_balance_planta(p_linea uuid, p_turnos uuid[], p_periodo text default 'turno')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_tol numeric;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad de recepción y su materia seca
  v_h_e numeric; v_h_e_origen text; v_h_e_medidas integer := 0;
  v_descarte numeric := 0; v_recuperado numeric := 0; v_reproceso numeric := 0;
  v_merma numeric := 0; v_merma_est numeric := 0;  -- mermas que salen de la línea (sin reproceso)
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_medidas integer := 0; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_sin_h numeric := 0;                            -- kg de salida de turnos sin humedad de salida medida
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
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

  -- Mermas por destino (T1a): el reproceso vuelve a la línea y no es pérdida; alimento animal y
  -- «pasa a harina» salen de la línea pero se recuperan; el descarte se pierde.
  select coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, 'descarte') = 'descarte'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino in ('alimento_animal', 'harina')), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and destino = 'reproceso'), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and coalesce(destino, '') <> 'reproceso' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_descarte, v_recuperado, v_reproceso, v_merma, v_merma_est, v_env, v_env_u, v_trans
    from public.eventos_turno
   where turno_id = any (p_turnos) and anulado_en is null;
  v_salidas := v_env + v_trans;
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

  -- Diferencia no explicada.
  if v_entradas > 0 then
    if l.base_seca and v_h_e is not null and v_h_s is not null then
      v_ms_e := v_entradas * (1 - v_h_e / 100);
      v_ms_s := (v_merma + v_merma_est) * (1 - v_h_e / 100) + v_salidas * (1 - v_h_s / 100);
      v_dif_ms := v_ms_e - v_ms_s;
      v_dif_ms_pct := round(v_dif_ms / v_ms_e * 100, 2);
      v_dif := v_dif_ms / (1 - v_h_e / 100);
      v_agua := v_entradas - v_merma - v_merma_est - v_salidas - v_dif;
      v_ref := v_dif_ms_pct;
    else
      v_dif := v_entradas - v_merma - v_merma_est - v_salidas;
      v_ref := round(v_dif / v_entradas * 100, 2);
    end if;
    v_dif_pct := round(v_dif / v_entradas * 100, 2);
    v_semaforo := case
      -- T1a: salió más de lo que entró (en kg): falta un consumo o hay un registro duplicado.
      when v_salidas + v_merma + v_merma_est > v_entradas + 0.5 then 'error_datos'
      -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
      when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
      when abs(v_ref) <= v_tol then 'verde'
      when abs(v_ref) <= 2 * v_tol then 'amarillo'
      else 'rojo' end;
    if v_semaforo = 'error_datos' then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'error_datos',
        'texto', format('Salió más de lo que entró: %s kg envasados, transferidos y de merma contra %s kg consumidos (%s kg de más). Falta registrar un consumo o hay un registro duplicado.',
                        round(v_salidas + v_merma + v_merma_est), round(v_entradas), round(v_salidas + v_merma + v_merma_est - v_entradas)));
    end if;
  elsif v_salidas > 0 then
    v_semaforo := 'error_datos';
    v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_consumo',
      'texto', format('Se envasó sin consumo registrado: salieron %s kg y no entró nada de los silos.', round(v_salidas)));
  else
    v_semaforo := 'sin_datos';
  end if;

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
                                  'orden_destino', case coalesce(e.destino, 'descarte') when 'descarte' then 1 when 'alimento_animal' then 2
                                                        when 'harina' then 3 else 4 end,
                                  'kg', sum(e.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', m.nombre, 'kg', e.kg))) x
          from public.eventos_turno e
          left join public.etapas_planta et on et.id = e.etapa_id
          left join public.motivos_planta m on m.id = e.motivo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
         group by coalesce(et.nombre, 'Sin etapa'), e.estimada, coalesce(e.destino, 'descarte')) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', e.presentacion,
                                  'kg', sum(e.kg), 'unidades', sum(e.unidades),
                                  'lotes', jsonb_agg(distinct e.detalle -> 0 ->> 'codigo')) x
          from public.eventos_turno e join public.productos p on p.id = e.producto_id
         where e.turno_id = any (p_turnos) and e.tipo = 'envasado' and e.anulado_en is null
         group by p.nombre, e.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'merma_destino', jsonb_build_object('descarte_kg', v_descarte, 'recuperado_kg', v_recuperado, 'reproceso_kg', v_reproceso),
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', 'medida', 'ponderada', true, 'medidas', v_h_s_medidas,
        'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
    'agua_kg', round(v_agua, 1),
    'diferencia_kg', round(v_dif, 1), 'diferencia_pct', v_dif_pct,
    'diferencia_ms_kg', round(v_dif_ms, 1), 'diferencia_ms_pct', v_dif_ms_pct,
    'materia_seca_entrada_kg', round(v_ms_e, 1),
    'semaforo', v_semaforo,
    'rendimiento_pct', case when v_entradas > 0 then round(v_env / v_entradas * 100, 1) end,
    'rendimiento_soya_pct', case when v_soya > 0 then round(v_env / v_soya * 100, 1) end,
    'transferido_pct', case when v_entradas > 0 and v_trans > 0 then round(v_trans / v_entradas * 100, 1) end,
    'merma_pct', case when v_entradas > 0 then round((v_merma + v_merma_est) / v_entradas * 100, 1) end,
    'parada_min', (select coalesce(sum(minutos), 0) from public.eventos_turno
                    where turno_id = any (p_turnos) and tipo = 'parada' and anulado_en is null),
    'kwh', v_kwh,
    'kwh_t', case when v_kwh is not null and v_env > 0 then round(v_kwh / (v_env / 1000), 1) end,
    'avisos', v_avisos);
end $$;

create or replace function public.envasar_turno(p_turno uuid, p_datos jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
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
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    if v_pres = 'granel' then
      v_kg := round(nullif(p_datos ->> 'kg', '')::numeric, 1);
    else
      v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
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
  end if;
  if v_jefe is null then raise exception 'Elija el jefe de turno que firma.'; end if;

  v_pin := public.verificar_pin_jefe(v_jefe, p_datos ->> 'pin');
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

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))))
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo);
end $$;


drop function if exists public.envasado_balance(uuid[]);
drop function if exists public.en_proceso_kg(uuid, text);
drop table if exists public.en_proceso_turno;

delete from public.eventos_turno where tipo = 'muestra';
alter table public.eventos_turno drop constraint if exists eventos_turno_muestra;
alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota', 'envasado', 'transferencia'));
alter table public.eventos_turno drop column if exists peso_origen;
alter table public.productos drop column if exists rendimiento_teorico_kg_t;
