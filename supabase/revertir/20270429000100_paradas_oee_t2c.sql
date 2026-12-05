-- Reversión de 20270429000100_paradas_oee_t2c.sql. Las paradas quedan solo con minutos (las abiertas se
-- terminan ahora; las de menos de 10 minutos quedan en 10). Se pierde el tipo y la hora de cada parada.
drop trigger if exists turnos_planta_cerrar_paradas on public.turnos_planta;
drop function if exists public.cerrar_paradas_abiertas();
drop function if exists public.terminar_parada(uuid, text);
drop function if exists public.paradas_turno(uuid);
drop function if exists public.guardar_capacidad_linea(uuid, numeric);

update public.eventos_turno
   set minutos = least(720, greatest(10, coalesce(minutos, round(extract(epoch from now() - parada_inicio) / 60)::integer)))
 where tipo = 'parada';

drop index if exists public.eventos_turno_parada_abierta;
alter table public.eventos_turno drop constraint if exists eventos_turno_parada_horas;
alter table public.eventos_turno drop constraint if exists eventos_turno_parada;
alter table public.eventos_turno drop constraint if exists eventos_turno_minutos_check;
alter table public.eventos_turno add constraint eventos_turno_minutos_check check (minutos is null or minutos between 10 and 720);
alter table public.eventos_turno add constraint eventos_turno_parada check (tipo <> 'parada' or (minutos is not null and motivo_id is not null));

create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text; v_destino text;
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
    v_destino := nullif(p_evento ->> 'destino', '');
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
    -- T1a: a dónde va la merma. Sin destino (envío de una versión anterior) se toma el del motivo.
    if v_destino is not null and v_destino not in ('descarte', 'alimento_animal', 'reproceso', 'harina') then
      raise exception 'Elija a dónde va la merma: descarte, alimento animal o reproceso.';
    end if;
    v_destino := coalesce(v_destino, (select destino from public.motivos_planta where id = v_motivo), 'descarte');
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota, destino)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota, v_destino)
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

create or replace function public.balance_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return public.calcular_balance_planta(t.linea_id, array[t.id], 'turno');
end $$;

create or replace function public.balance_oficial(p_linea uuid, p_fecha date, p_periodo text default 'dia')
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  l public.lineas_planta;
  v_turnos uuid[];
  v_lunes date;
  v_dia date;
  v_dias jsonb := '[]';
  v_incl uuid[] := '{}';
  v_excl jsonb := '[]';
  b jsonb;
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  select * into l from public.lineas_planta where id = p_linea;
  if l.id is null then raise exception 'La línea no existe.'; end if;

  if p_periodo = 'semana' then
    -- Semana de lunes a domingo. Un día que no se puede calcular queda fuera de la cifra de la semana.
    v_lunes := p_fecha - (extract(isodow from p_fecha)::integer - 1);
    for v_dia in select generate_series(v_lunes, v_lunes + 6, interval '1 day')::date loop
      select array_agg(id order by abierto_en) into v_turnos
        from public.turnos_planta where linea_id = p_linea and fecha = v_dia;
      if v_turnos is null then
        v_dias := v_dias || jsonb_build_object('fecha', v_dia, 'turnos', 0);
        continue;
      end if;
      b := public.calcular_balance_planta(p_linea, v_turnos, 'dia');
      v_dias := v_dias || jsonb_build_object(
        'fecha', v_dia, 'turnos', cardinality(v_turnos),
        'por_aprobar', (select count(*) from public.turnos_planta where id = any (v_turnos) and estado <> 'aprobado'),
        'semaforo', b ->> 'semaforo', 'tolerancia_pct', b -> 'tolerancia_pct',
        'diferencia_pct', coalesce(b ->> 'diferencia_ms_pct', b ->> 'diferencia_pct')::numeric,
        'aviso', (select a ->> 'texto' from jsonb_array_elements(b -> 'avisos') a
                   where a ->> 'tipo' in ('error_datos', 'sin_consumo', 'sin_humedad', 'sin_humedad_salida') limit 1));
      if b ->> 'semaforo' in ('verde', 'amarillo', 'rojo') then
        v_incl := v_incl || v_turnos;
      else
        v_excl := v_excl || to_jsonb(v_dia);
      end if;
    end loop;
    return jsonb_build_object('periodo', 'semana', 'linea_id', l.id, 'linea', l.nombre, 'desde', v_lunes, 'hasta', v_lunes + 6,
      'dias', v_dias, 'excluidos', v_excl,
      'balance', case when cardinality(v_incl) > 0 then public.calcular_balance_planta(p_linea, v_incl, 'semana') end);
  end if;

  select array_agg(id order by abierto_en) into v_turnos
    from public.turnos_planta where linea_id = p_linea and fecha = p_fecha;
  return jsonb_build_object('periodo', 'dia', 'linea_id', l.id, 'linea', l.nombre, 'fecha', p_fecha,
    'balance', case when v_turnos is not null then public.calcular_balance_planta(p_linea, v_turnos, 'dia') end,
    'turnos', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', t.id, 'nombre', tp.nombre, 'hora_inicio', tp.hora_inicio, 'hora_fin', tp.hora_fin, 'estado', t.estado,
               'registro', ua.nombre, 'aprobo', ub.nombre,
               'entradas_kg', (x.b -> 'entradas' ->> 'total_kg')::numeric,
               'descarte_kg', (x.b -> 'merma_destino' ->> 'descarte_kg')::numeric,
               'recuperado_kg', (x.b -> 'merma_destino' ->> 'recuperado_kg')::numeric,
               'envasado_kg', (x.b ->> 'envasado_kg')::numeric,
               'semaforo', x.b ->> 'semaforo',
               'diferencia_pct', coalesce(x.b ->> 'diferencia_ms_pct', x.b ->> 'diferencia_pct')::numeric)
             order by t.abierto_en)
        from public.turnos_planta t
        join public.turnos_plantilla tp on tp.id = t.turno_id
        left join public.usuarios ua on ua.id = t.abierto_por
        left join public.usuarios ub on ub.id = t.aprobado_por
        cross join lateral (select public.calcular_balance_planta(t.linea_id, array[t.id], 'turno') as b) x
       where t.id = any (v_turnos)), '[]'));
end $$;

create or replace function public.balance_dia(p_fecha date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
begin
  if not public.ve_balance_planta() then
    raise exception 'El balance de planta lo ven producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  return (select coalesce(jsonb_agg(public.calcular_balance_planta(q.linea_id, q.turnos, 'dia') order by q.orden), '[]')
            from (select t.linea_id, min(l.orden) as orden, array_agg(t.id) as turnos
                    from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
                   where t.fecha = p_fecha
                   group by t.linea_id) q);
end $$;


drop function if exists public.oee_turnos(uuid[]);
drop function if exists public.validar_parada(public.turnos_planta, uuid, timestamptz, timestamptz);
drop function if exists public.hora_en_turno(public.turnos_planta, text);
alter table public.eventos_turno drop column if exists parada_inicio, drop column if exists parada_fin, drop column if exists parada_tipo;
alter table public.lineas_planta drop column if exists capacidad_kg_h;
comment on column public.etapas_planta.tolerancia_pct is null;
