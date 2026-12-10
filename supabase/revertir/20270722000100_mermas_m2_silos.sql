-- Reversión de 20270722000100_mermas_m2_silos: las mermas dejan de cargar lotes y vuelven los grupos
-- de M1. Quita los lotes que solo se formaron con mermas (si alguno ya se usó, queda con su saldo y su
-- silo), los silos HIS-01 y DES-01 y sus productos si quedan vacíos; vuelve registrar_evento_turno a M1
-- y anular a T0.

create temporary table _m2_lotes as
  select distinct lote_id from public.eventos_turno where tipo = 'merma' and lote_id is not null;
delete from public.movimientos_lote m
 using public.eventos_turno e
 where m.evento_turno_id = e.id and e.tipo = 'merma';
update public.eventos_turno
   set lote_id = null, silo_id = null, producto_id = null, clase = null, detalle = '[]'
 where tipo = 'merma' and lote_id is not null;
delete from public.lotes_producidos l
 using _m2_lotes x
 where l.id = x.lote_id
   and not exists (select 1 from public.movimientos_lote m where m.lote_id = l.id)
   and not exists (select 1 from public.eventos_turno e where e.lote_id = l.id);
drop table _m2_lotes;

drop function if exists public.merma_a_silo(public.turnos_planta, public.motivos_planta, numeric, uuid);
alter table public.motivos_planta drop constraint if exists motivos_planta_silo_aprovechado;
alter table public.motivos_planta drop column if exists silo_id, drop column if exists producto_id;

delete from public.silos s
 where s.codigo in ('HIS-01', 'DES-01')
   and not exists (select 1 from public.lotes_producidos l where l.silo_id = s.id);
delete from public.productos p
 where p.codigo in ('SP-HIS', 'SP-DES')
   and not exists (select 1 from public.lotes_producidos l where l.producto_id = p.id)
   and not exists (select 1 from public.silos s where s.producto_id = p.id);
update public.productos set activo = true where codigo in ('SP-LIM', 'SP-LIV', 'SP-REL', 'SP-PAR');

-- Grupos de M1.
update public.motivos_planta m set destino = r.destino
  from public.mermas_m2_respaldo r where r.tabla = 'motivos_planta' and r.id = m.id;
update public.eventos_turno e set destino = r.destino
  from public.mermas_m2_respaldo r where r.tabla = 'eventos_turno' and r.id = e.id;
update public.eventos_turno e set destino = m.destino
  from public.motivos_planta m
 where e.tipo = 'merma' and e.motivo_id = m.id and m.destino is not null and e.destino is distinct from m.destino;
drop table public.mermas_m2_respaldo;


create or replace function public.registrar_evento_turno(p_turno uuid, p_evento jsonb)
returns jsonb language plpgsql security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  v_uid uuid; v_tipo text; v_kg numeric; v_silo uuid; v_lote uuid; v_clase text; v_etapa uuid;
  v_equipo uuid; v_motivo uuid; v_minutos integer; v_valor numeric; v_estimada boolean; v_nota text; v_destino text;
  v_previo uuid;
  v_ptipo text; v_ini timestamptz; v_fin timestamptz;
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
    -- M1: el grupo sale siempre del motivo (descarte, his_ext, partido o reproceso); el destino
    -- que mande la pantalla se ignora.
    v_destino := coalesce((select destino from public.motivos_planta where id = v_motivo), 'descarte');
    if v_etapa is not null and not exists (select 1 from public.etapas_planta where id = v_etapa and linea_id = t.linea_id) then
      raise exception 'Esa etapa no es de esta línea.';
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada, nota, destino)
    values (t.id, v_uid, 'merma', v_kg, v_motivo, v_etapa, v_estimada, v_nota, v_destino)
    returning id into v_id;

  elsif v_tipo = 'parada' then
    -- T2c: hora de inicio y de fin (el fin puede quedar vacío: la línea sigue parada) y tipo.
    if not exists (select 1 from public.motivos_planta where id = v_motivo and tipo = 'parada' and activo) then
      raise exception 'Elija el motivo de la parada.';
    end if;
    if v_equipo is not null and not exists (select 1 from public.equipos_planta where id = v_equipo and linea_id = t.linea_id) then
      raise exception 'Ese equipo no es de esta línea.';
    end if;
    v_ptipo := coalesce(nullif(p_evento ->> 'parada_tipo', ''), 'no_planificada');
    if v_ptipo not in ('planificada', 'no_planificada', 'externa') then raise exception 'Elija el tipo de parada.'; end if;
    if nullif(p_evento ->> 'inicio', '') is not null then
      v_ini := public.hora_en_turno(t, p_evento ->> 'inicio');
      if nullif(p_evento ->> 'fin', '') is not null then v_fin := public.hora_en_turno(t, p_evento ->> 'fin'); end if;
    else
      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
      if v_minutos is null or v_minutos < 10 then raise exception 'Se registran paradas de 10 minutos o más.'; end if;
      if v_minutos > 720 then raise exception 'Una parada va hasta 720 minutos (12 horas).'; end if;
      v_fin := date_trunc('minute', least(now(), coalesce(t.cerrado_en, now())));
      v_ini := greatest(v_fin - v_minutos * interval '1 minute', date_trunc('minute', t.abierto_en));
    end if;
    perform public.validar_parada(t, null, v_ini, v_fin);
    v_minutos := case when v_fin is not null then round(extract(epoch from v_fin - v_ini) / 60)::integer end;
    if v_fin is not null and v_minutos < 10 then
      raise exception 'Se registran paradas de 10 minutos o más (esta dura % min).', v_minutos;
    end if;
    insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin, parada_tipo)
    values (t.id, v_uid, 'parada', v_minutos, v_motivo, v_equipo, v_nota, v_ini, v_fin, v_ptipo)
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

-- ---------------------------------------------------------------------------
-- Balance oficial con OEE y kWh/t por día (resto igual que T1b)
-- ---------------------------------------------------------------------------


create or replace function public.anular_evento_turno(p_evento uuid, p_motivo text)
returns void language plpgsql security definer
set search_path = public as $$
declare
  e public.eventos_turno;
  t public.turnos_planta;
  l public.lotes_producidos;
  m record;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador anulan eventos.' using errcode = '42501';
  end if;
  if coalesce(length(btrim(p_motivo)), 0) < 3 then
    raise exception 'Escriba por qué se anula (ej. un cero de más).';
  end if;
  select * into e from public.eventos_turno where id = p_evento for update;
  if e.id is null then raise exception 'El evento no existe.'; end if;
  if e.anulado_en is not null then raise exception 'El evento ya está anulado.'; end if;
  select * into t from public.turnos_planta where id = e.turno_id for update;
  if public.turno_rechaza_eventos(t, true) is not null then
    raise exception '%', public.turno_rechaza_eventos(t, true);
  end if;

  if e.tipo in ('envasado', 'transferencia') then
    select * into l from public.lotes_producidos where id = e.lote_id for update;
    if l.saldo_kg < e.kg or (e.unidades is not null and coalesce(l.saldo_unidades, 0) < e.unidades) then
      raise exception 'El lote % ya no tiene lo que entró con este registro (se cargó o se consumió): no se puede anular. Use un ajuste en Lotes.', l.codigo;
    end if;
    insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
    values (l.id, 'anulacion_envasado', -e.unidades, -e.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    -- Lo producido del lote baja siempre, también hasta cero (sin kg fantasma).
    update public.lotes_producidos
       set kg_producidos = greatest(kg_producidos - e.kg, 0),
           unidades_producidas = case when e.unidades is null or unidades_producidas is null then unidades_producidas
                                      else greatest(unidades_producidas - e.unidades, 0) end
     where id = l.id;
  else
    for m in select lote_id, kg from public.movimientos_lote where evento_turno_id = e.id and tipo = 'consumo' loop
      insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, motivo)
      values (m.lote_id, 'anulacion_consumo', -m.kg, e.id, left('Anulado: ' || btrim(p_motivo), 300));
    end loop;
  end if;
  update public.eventos_turno
     set anulado_en = now(), anulado_por = auth.uid(), motivo_anulacion = btrim(p_motivo)
   where id = e.id;
end $$;
