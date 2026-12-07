-- Reversión de 20270421000100_balance_t1a.sql: vuelve el balance y la aprobación de turnos a como
-- estaban en T0 (una sola tolerancia, humedad de salida «supuesta» de la línea, merma sin destino,
-- aprueba también quien registró, solo el administrador reabre, el balance lo ve todo el personal).
-- Se pierde el destino anotado en las mermas y las tolerancias de turno y día (la de semana queda
-- como la tolerancia única).
set search_path = public, extensions;

drop function public.calcular_balance_planta(uuid, uuid[], text);
drop function public.guardar_balance_linea(uuid, numeric, numeric, numeric, date);

create function public.calcular_balance_planta(p_linea uuid, p_turnos uuid[])
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_inicio timestamptz;
  v_fin timestamptz;
  v_soya numeric := 0; v_aditivos numeric := 0; v_sub numeric := 0; v_entradas numeric := 0;
  v_kg_h numeric := 0; v_ms_h numeric := 0;      -- kg con humedad conocida y su materia seca
  v_h_e numeric;                                  -- humedad de entrada (promedio por kg)
  v_merma numeric := 0; v_merma_est numeric := 0;
  v_env numeric := 0; v_env_u integer := 0; v_trans numeric := 0; v_salidas numeric;
  v_h_s numeric; v_h_s_origen text; v_h_s_cuando timestamptz; v_h_s_etapa text;
  v_ms_e numeric; v_ms_s numeric; v_dif_ms numeric; v_dif_ms_pct numeric;
  v_dif numeric; v_dif_pct numeric; v_agua numeric := 0;
  v_obs date; v_en_obs boolean; v_ref numeric; v_semaforo text;
  v_avisos jsonb := '[]';
  v_kwh numeric;
begin
  select * into l from public.lineas_planta where id = p_linea;
  select min(abierto_en), max(coalesce(cerrado_en, now())) into v_inicio, v_fin
    from public.turnos_planta where id = any (p_turnos);

  -- Entradas por clase.
  select coalesce(sum(kg) filter (where clase = 'materia_prima'), 0),
         coalesce(sum(kg) filter (where clase = 'aditivo'), 0),
         coalesce(sum(kg) filter (where clase = 'subproducto'), 0)
    into v_soya, v_aditivos, v_sub
    from public.eventos_turno
   where turno_id = any (p_turnos) and tipo = 'consumo' and anulado_en is null;
  v_entradas := v_soya + v_aditivos + v_sub;

  -- Humedad de entrada: la de la recepción de cada lote consumido.
  select coalesce(sum((d ->> 'kg')::numeric), 0),
         coalesce(sum((d ->> 'kg')::numeric * (1 - r.humedad_pct / 100)), 0)
    into v_kg_h, v_ms_h
    from public.eventos_turno e
    cross join lateral jsonb_array_elements(e.detalle) d
    join public.recepciones_planta r on r.lote_id = (d ->> 'lote_id')::uuid and r.anulada_en is null
   where e.turno_id = any (p_turnos) and e.tipo = 'consumo' and e.anulado_en is null;
  if v_kg_h > 0 then
    v_h_e := round((1 - v_ms_h / v_kg_h) * 100, 2);
    if v_kg_h < v_entradas - 0.5 then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_entrada_parcial',
        'texto', format('%s kg consumidos sin humedad de recepción: se toma el promedio de los demás.', round(v_entradas - v_kg_h)));
    end if;
  end if;

  -- Mermas y salidas.
  select coalesce(sum(kg) filter (where tipo = 'merma' and not estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'merma' and estimada), 0),
         coalesce(sum(kg) filter (where tipo = 'envasado'), 0),
         coalesce(sum(unidades) filter (where tipo = 'envasado'), 0),
         coalesce(sum(kg) filter (where tipo = 'transferencia'), 0)
    into v_merma, v_merma_est, v_env, v_env_u, v_trans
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

  -- Humedad de salida (solo base seca).
  if l.base_seca then
    select e.valor, e.registrado_en, et.nombre into v_h_s, v_h_s_cuando, v_h_s_etapa
      from public.eventos_turno e join public.etapas_planta et on et.id = e.etapa_id
     where e.turno_id = any (p_turnos) and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
     order by e.registrado_en desc limit 1;
    if v_h_s is not null then
      v_h_s_origen := 'medida';
    else
      select e.valor, e.registrado_en, et.nombre into v_h_s, v_h_s_cuando, v_h_s_etapa
        from public.eventos_turno e
        join public.etapas_planta et on et.id = e.etapa_id
        join public.turnos_planta t on t.id = e.turno_id
       where t.linea_id = p_linea and e.tipo = 'humedad' and e.anulado_en is null and et.humedad_salida
         and e.registrado_en < v_inicio and e.registrado_en >= v_inicio - interval '7 days'
       order by e.registrado_en desc limit 1;
      if v_h_s is not null then
        v_h_s_origen := 'supuesta';
        v_avisos := v_avisos || jsonb_build_object('tipo', 'humedad_supuesta',
          'texto', 'No se midió la humedad de salida en el turno: se usa la última medida de la línea.');
      end if;
    end if;
    if v_entradas > 0 and (v_h_s is null or v_h_e is null) then
      v_avisos := v_avisos || jsonb_build_object('tipo', 'sin_humedad',
        'texto', case when v_h_e is null then 'Falta la humedad de entrada: el balance no corrige el agua evaporada.'
                      else 'Falta la humedad de salida: el balance no corrige el agua evaporada.' end);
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
    -- Línea en base seca sin humedad: no se juzga (gris), nunca rojo por falta de un dato.
    v_semaforo := case when l.base_seca and (v_h_e is null or v_h_s is null) then 'incompleto'
                       when abs(v_ref) <= l.tolerancia_balance_pct then 'verde'
                       when abs(v_ref) <= 2 * l.tolerancia_balance_pct then 'amarillo'
                       else 'rojo' end;
  elsif v_salidas > 0 then
    v_semaforo := 'rojo';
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
    'tolerancia_pct', l.tolerancia_balance_pct, 'observacion_hasta', v_obs, 'en_observacion', v_en_obs,
    'turnos', cardinality(p_turnos),
    'abiertos', (select count(*) from public.turnos_planta where id = any (p_turnos) and estado = 'abierto'),
    'entradas', jsonb_build_object('soya_kg', v_soya, 'aditivos_kg', v_aditivos, 'subproducto_kg', v_sub,
                                   'total_kg', v_entradas, 'humedad_pct', v_h_e),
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
    'mermas', (select coalesce(jsonb_agg(x order by (x ->> 'orden')::int nulls last, x ->> 'etapa'), '[]') from (
        select jsonb_build_object('etapa', coalesce(et.nombre, 'Sin etapa'), 'orden', min(et.orden), 'estimada', e.estimada,
                                  'kg', sum(e.kg),
                                  'motivos', jsonb_agg(jsonb_build_object('motivo', m.nombre, 'kg', e.kg))) x
          from public.eventos_turno e
          left join public.etapas_planta et on et.id = e.etapa_id
          left join public.motivos_planta m on m.id = e.motivo_id
         where e.turno_id = any (p_turnos) and e.tipo = 'merma' and e.anulado_en is null
         group by coalesce(et.nombre, 'Sin etapa'), e.estimada) q),
    'envasado', (select coalesce(jsonb_agg(x order by x ->> 'producto'), '[]') from (
        select jsonb_build_object('producto', p.nombre, 'presentacion', e.presentacion,
                                  'kg', sum(e.kg), 'unidades', sum(e.unidades),
                                  'lotes', jsonb_agg(distinct e.detalle -> 0 ->> 'codigo')) x
          from public.eventos_turno e join public.productos p on p.id = e.producto_id
         where e.turno_id = any (p_turnos) and e.tipo = 'envasado' and e.anulado_en is null
         group by p.nombre, e.presentacion) q),
    'merma_kg', v_merma, 'merma_estimada_kg', v_merma_est,
    'envasado_kg', v_env, 'envasado_unidades', v_env_u, 'transferido_kg', v_trans,
    'humedad_salida', case when v_h_s is null then null else jsonb_build_object(
        'pct', v_h_s, 'origen', v_h_s_origen, 'etapa', v_h_s_etapa, 'cuando', v_h_s_cuando) end,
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

create or replace function public.balance_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return public.calcular_balance_planta(t.linea_id, array[t.id]);
end $$;

create or replace function public.balance_dia(p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(public.calcular_balance_planta(q.linea_id, q.turnos) order by q.orden), '[]')
            from (select t.linea_id, min(l.orden) as orden, array_agg(t.id) as turnos
                    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
                   where t.fecha = p_fecha
                   group by t.linea_id) q);
end $$;

create or replace function public.semaforo_turnos(p_turnos uuid[])
returns table (turno_id uuid, semaforo text, diferencia_pct numeric, en_observacion boolean)
language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.es_personal() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return query
    select t.id, b ->> 'semaforo',
           coalesce((b ->> 'diferencia_ms_pct')::numeric, (b ->> 'diferencia_pct')::numeric),
           (b ->> 'en_observacion')::boolean
      from public.turnos_planta t
      cross join lateral public.calcular_balance_planta(t.linea_id, array[t.id]) b
     where t.id = any (p_turnos) and t.estado <> 'abierto';
end $$;

create function public.guardar_balance_linea(p_linea uuid, p_tolerancia numeric, p_observacion_hasta date)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador cambian el balance.' using errcode = '42501';
  end if;
  if p_tolerancia is null or p_tolerancia < 0.1 or p_tolerancia > 10 then
    raise exception 'La tolerancia va de 0,1 a 10 %%.';
  end if;
  update public.lineas_planta set tolerancia_balance_pct = p_tolerancia, observacion_hasta = p_observacion_hasta
   where id = p_linea;
  if not found then raise exception 'La línea no existe.'; end if;
end $$;

create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text;
  v_previo uuid;
  v_id uuid;
  v_silo_codigo text;
  v_disponible numeric;
  v_falta numeric;
  v_sale numeric;
  v_detalle jsonb := '[]';
  l record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador registran eventos.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_evento ->> 'uid', '')::uuid;
    v_tipo := p_evento ->> 'tipo';
    v_kg := round(nullif(p_evento ->> 'kg', '')::numeric, 1);
    v_silo := nullif(p_evento ->> 'silo_id', '')::uuid;
    v_lote := nullif(p_evento ->> 'lote_id', '')::uuid;
    v_clase := nullif(p_evento ->> 'clase', '');
    v_etapa := nullif(p_evento ->> 'etapa_id', '')::uuid;
    v_equipo := nullif(p_evento ->> 'equipo_id', '')::uuid;
    v_motivo := nullif(p_evento ->> 'motivo_id', '')::uuid;
    v_minutos := nullif(p_evento ->> 'minutos', '')::numeric::integer;
    v_valor := round(nullif(p_evento ->> 'valor', '')::numeric, 1);
    v_estimada := coalesce(nullif(p_evento ->> 'estimada', '')::boolean, false);
    v_nota := nullif(btrim(coalesce(p_evento ->> 'nota', '')), '');
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del evento.'; end if;

  -- Envío repetido desde la tableta (también dos envíos al mismo tiempo): no se registra dos veces.
  perform pg_advisory_xact_lock(hashtextextended('evento_turno:' || v_uid::text, 0));
  select id into v_previo from public.eventos_turno where uid = v_uid;
  if v_previo is not null then
    return jsonb_build_object('estado', 'repetido', 'evento_id', v_previo);
  end if;

  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if public.turno_rechaza_eventos(t) is not null then
    raise exception '%', public.turno_rechaza_eventos(t);
  end if;

  if v_tipo = 'consumo' then
    if v_kg is null or v_kg <= 0 then raise exception 'Escriba los kg que salen del silo.'; end if;
    if v_kg > 200000 then raise exception 'Revise los kg: son más de 200.000.'; end if;
    if v_clase is null or v_clase not in ('materia_prima', 'aditivo', 'subproducto') then
      raise exception 'Indique si es soya, aditivo o subproducto.';
    end if;
    select codigo into v_silo_codigo from public.silos where id = v_silo and activo;
    if v_silo_codigo is null then raise exception 'Elija un silo activo.'; end if;

    if v_lote is not null then
      -- Lote elegido a mano.
      select * into l from public.lotes_producidos where id = v_lote and silo_id = v_silo for update;
      if l.id is null or l.clase <> v_clase then raise exception 'Ese lote no está en el silo %.', v_silo_codigo; end if;
      if l.estado <> 'liberado' then
        raise exception 'El lote % no está liberado (%): no se consume.', l.codigo,
          case l.estado when 'en_analisis' then 'en cuarentena' when 'rechazado' then 'rechazado' else l.estado end;
      end if;
      if l.saldo_kg < v_kg then
        raise exception 'El lote % tiene % kg: no alcanza para % kg.', l.codigo, replace(to_char(l.saldo_kg, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    else
      -- Se bloquean los lotes antes de sumar: dos consumos a la vez no sacan más de lo que hay.
      select coalesce(sum(q.saldo_kg), 0) into v_disponible
        from (select saldo_kg from public.lotes_producidos
               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0
               order by id for update) q;
      if v_disponible < v_kg then
        raise exception 'El silo % tiene % kg disponibles para consumir; no alcanza para % kg.', v_silo_codigo, replace(to_char(v_disponible, 'FM999,999,990'), ',', '.'), replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
      end if;
    end if;

    insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, lote_id, clase, nota)
    values (t.id, v_uid, 'consumo', v_kg, v_silo, v_lote, v_clase, v_nota)
    returning id into v_id;

    -- El más antiguo primero (o solo el elegido).
    v_falta := v_kg;
    for l in select id, codigo, saldo_kg from public.lotes_producidos
              where (v_lote is not null and id = v_lote)
                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
              order by fecha_produccion, creado_en, codigo
              for update loop
      exit when v_falta <= 0;
      v_sale := least(l.saldo_kg, v_falta);
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (l.id, 'consumo', -v_sale, v_id, 'Consumo turno ' || t.fecha);
      v_detalle := v_detalle || jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'saldo', l.saldo_kg - v_sale);
      v_falta := v_falta - v_sale;
    end loop;
    if v_falta > 0 then
      raise exception 'El silo % ya no tiene saldo suficiente (otro registro lo usó): faltan % kg.', v_silo_codigo, replace(to_char(v_falta, 'FM999,999,990'), ',', '.');
    end if;
    update public.eventos_turno set detalle = v_detalle where id = v_id;

  elsif v_tipo = 'merma' then
    if v_kg is null or v_kg <= 0 or v_kg > 50000 then raise exception 'Escriba los kg de la merma (hasta 50.000).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'merma' and activo) then
      raise exception 'Elija el motivo de la merma.';
    end if;
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota)
    returning id into v_id;

  elsif v_tipo = 'parada' then
    if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
    if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota)
    returning id into v_id;

  elsif v_tipo = 'humedad' then
    if not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Elija la etapa donde midió la humedad.';
    end if;
    if v_valor is null or v_valor < 2 or v_valor > 30 then raise exception 'La humedad va de 2 a 30 %%.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, nota)
    values (t.id, v_uid, 'humedad', v_etapa, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'energia' then
    if not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id and medidor_energia) then
      raise exception 'Elija un equipo de esta línea con medidor de energía.';
    end if;
    if v_valor is null or v_valor < 0 then raise exception 'Escriba la lectura del medidor.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, valor, nota)
    values (t.id, v_uid, 'energia', v_equipo, v_valor, v_nota)
    returning id into v_id;

  elsif v_tipo = 'nota' then
    if v_nota is null or length(v_nota) < 2 then raise exception 'Escriba la nota.'; end if;
    if length(v_nota) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
    insert into public.eventos_turno (turno_id, uid, tipo, nota)
    values (t.id, v_uid, 'nota', v_nota)
    returning id into v_id;

  else
    raise exception 'Tipo de evento no válido.';
  end if;

  return jsonb_build_object('estado', 'ok', 'evento_id', v_id);
end $$;

create or replace function public.aprobar_turno(p_turno uuid)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno sigue abierto: ciérrelo primero en la tableta.'; end if;
  if t.estado = 'aprobado' then raise exception 'El turno ya está aprobado.'; end if;
  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now() where id = t.id;
end $$;

create or replace function public.aprobar_parte_diario(p_fecha date, p_novedades text[], p_metas jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  v_nov text[];
  v_abiertos integer;
  v_turnos integer;
  v_aprobados integer;
  p public.partes_diarios;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador') or public.tiene_perfil('produccion')) then
    raise exception 'Solo producción o el administrador aprueban el parte diario.' using errcode = '42501';
  end if;
  select coalesce(array_agg(btrim(x) order by o), '{}') into v_nov
    from unnest(coalesce(p_novedades, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '';
  if cardinality(v_nov) > 3 then raise exception 'Son hasta tres novedades.'; end if;
  if exists (select 1 from unnest(v_nov) x where length(x) > 300) then
    raise exception 'Cada novedad va hasta 300 letras.';
  end if;
  select * into p from public.partes_diarios where fecha = p_fecha for update;
  if p.fecha is not null and p.estado = 'aprobado' then raise exception 'El parte de ese día ya está aprobado.'; end if;
  select count(*), count(*) filter (where estado = 'abierto') into v_turnos, v_abiertos
    from public.turnos_planta where fecha = p_fecha;
  if v_turnos = 0 then raise exception 'No hay turnos ese día.'; end if;
  if v_abiertos > 0 then
    raise exception 'Hay % turno% abierto%: ciérrelo% en la tableta antes de aprobar el día.',
      v_abiertos, case when v_abiertos = 1 then '' else 's' end, case when v_abiertos = 1 then '' else 's' end,
      case when v_abiertos = 1 then '' else 's' end;
  end if;

  update public.turnos_planta set estado = 'aprobado', aprobado_por = auth.uid(), aprobado_en = now()
   where fecha = p_fecha and estado = 'cerrado';
  get diagnostics v_aprobados = row_count;

  insert into public.partes_diarios (fecha, estado, novedades, copia, aprobado_por, aprobado_en)
  values (p_fecha, 'aprobado', v_nov,
          jsonb_build_object('lineas', public.balance_dia(p_fecha), 'metas', coalesce(p_metas, '{}'), 'turnos', v_turnos),
          auth.uid(), now())
  on conflict (fecha) do update
    set estado = 'aprobado', novedades = excluded.novedades, copia = excluded.copia,
        aprobado_por = excluded.aprobado_por, aprobado_en = excluded.aprobado_en;
  return jsonb_build_object('turnos_aprobados', v_aprobados);
end $$;

create or replace function public.reabrir_turno(p_turno uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not (public.es_administrador() or public.tiene_perfil('administrador')) then
    raise exception 'Solo el administrador reabre turnos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 5 then
    raise exception 'Escriba por qué se reabre el turno.';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  if t.estado = 'abierto' then raise exception 'El turno ya está abierto.'; end if;
  if exists (select 1 from public.turnos_planta where linea_id = t.linea_id and estado = 'abierto') then
    raise exception 'La línea tiene otro turno abierto. Ciérrelo antes de reabrir este.';
  end if;
  update public.turnos_planta
     set estado = 'abierto', cerrado_en = null, jefe_cierre_id = null, aprobado_en = null, aprobado_por = null,
         reabierto_en = now(), reabierto_por = auth.uid(), motivo_reapertura = btrim(p_motivo)
   where id = t.id;
  delete from public.lecturas_energia_turno where turno_id = t.id and momento = 'cierre';
  -- Si el día ya tenía el parte aprobado, el parte pasa a «reabierto» (la copia queda en el historial).
  update public.partes_diarios
     set estado = 'reabierto',
         historial = historial || jsonb_build_object('aprobado_en', aprobado_en, 'aprobado_por', aprobado_por,
                        'novedades', to_jsonb(novedades), 'copia', copia,
                        'reabierto_en', now(), 'reabierto_por', auth.uid(),
                        'motivo', left('Se reabrió un turno: ' || btrim(p_motivo), 300))
   where fecha = t.fecha and estado = 'aprobado';
end $$;

revoke execute on function public.calcular_balance_planta(uuid, uuid[]) from public, anon, authenticated;
revoke execute on function public.guardar_balance_linea(uuid, numeric, date) from public, anon;
grant execute on function public.guardar_balance_linea(uuid, numeric, date) to authenticated;

drop function public.ve_balance_planta();
drop function public.registro_turno(uuid);

alter table public.eventos_turno drop constraint eventos_turno_destino;
alter table public.eventos_turno drop column destino;
alter table public.etapas_planta drop column humedad_entrada;
alter table public.lineas_planta drop column tolerancia_turno_pct, drop column tolerancia_dia_pct;
comment on column public.lineas_planta.tolerancia_balance_pct is 'Diferencia no explicada aceptada (±%) del balance. Amarillo hasta el doble.';
