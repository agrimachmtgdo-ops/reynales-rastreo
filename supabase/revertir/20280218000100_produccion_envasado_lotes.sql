-- Revierte 20280218000100_produccion_envasado_lotes (envasado desde silo con tope, código PT, origen y nave).
-- Se detiene si el código PT está encendido (los lotes PT ya creados quedan como están: son datos correctos).
do $$
begin
  if exists (select 1 from public.controles_produccion where clave = 'envasado_codigo_pt' and activo) then
    raise exception 'El interruptor envasado_codigo_pt está encendido: apáguelo antes de revertir.';
  end if;
end $$;

drop function if exists public.tope_envasado_silo(uuid);
drop function if exists public.codigo_lote_pt(text);
delete from public.controles_produccion where clave in ('envasado_tope_silo', 'envasado_codigo_pt');
alter table public.envasados_silo drop column if exists nave;
drop index if exists public.lotes_producidos_origen_idx;
alter table public.lotes_producidos drop column if exists lote_origen_id;

-- Funciones como estaban (20271226000100 y 20280212000100).
CREATE OR REPLACE FUNCTION public.envasar_desde_silo(p_datos jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid;
  v_silo uuid;
  v_producto uuid;
  v_pres text := coalesce(p_datos ->> 'presentacion', '');
  v_unid integer;
  v_balanza numeric;
  v_kg numeric;
  v_kgu numeric;
  v_origen text := 'nominal';
  v_en timestamptz;
  v_destino text := nullif(btrim(coalesce(p_datos ->> 'destino', '')), '');
  v_nota text := nullif(btrim(coalesce(p_datos ->> 'nota', '')), '');
  v_jefe uuid;
  v_pin jsonb;
  s public.silos;
  li public.lineas_planta;
  t public.turnos_planta;
  v_previo public.envasados_silo;
  v_id uuid;
  v_disp numeric;
  lu public.lotes_producidos;
  lg record;
  l public.lotes_producidos;
  v_falta numeric;
  v_sale numeric;
  v_acum numeric := 0;
  v_u_antes integer := 0;
  v_u integer;
  v_vida integer;
  v_partes jsonb := '[]';
  v_ajuste numeric := 0;
  v_saldo numeric;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador envasan.' using errcode = '42501';
  end if;
  begin
    v_uid := nullif(p_datos ->> 'uid', '')::uuid;
    v_silo := nullif(p_datos ->> 'silo_id', '')::uuid;
    v_producto := nullif(p_datos ->> 'producto_id', '')::uuid;
    v_jefe := nullif(p_datos ->> 'jefe_id', '')::uuid;
    v_unid := nullif(p_datos ->> 'unidades', '')::numeric::integer;
    v_balanza := round(nullif(p_datos ->> 'kg_balanza', '')::numeric, 1);
    v_en := coalesce(nullif(p_datos ->> 'envasado_en', '')::timestamptz, now());
  exception when data_exception then
    raise exception 'Hay un dato mal escrito (número, fecha o código): revise lo que escribió e inténtelo de nuevo.';
  end;
  if v_uid is null then raise exception 'Falta el identificador del envasado. Recargue la pantalla.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('envasado_silo:' || v_uid::text, 0));
  select * into v_previo from public.envasados_silo where uid = v_uid;
  if v_previo.id is not null then
    return jsonb_build_object('estado', 'repetido', 'id', v_previo.id, 'detalle', v_previo.detalle);
  end if;

  select * into s from public.silos where id = v_silo and activo for update;
  if s.id is null then raise exception 'Elija el silo del que sale lo envasado.'; end if;
  select * into li from public.lineas_planta where id = s.linea_id;
  if li.id is null or li.registro_produccion <> 'estimado' then
    raise exception 'El envasado desde silo es para los silos de producto de una línea con producción estimada.';
  end if;
  if not exists (select 1 from public.productos_envasado_linea(li.id) p where p.id = v_producto) then
    raise exception 'Elija un producto que salga de esta línea.';
  end if;
  if v_pres not in ('saco_50', 'saco_40', 'big_bag_1200') then raise exception 'Elija la presentación.'; end if;
  if v_unid is null or v_unid < 1 then raise exception 'Escriba cuántos sacos o big bags se envasaron.'; end if;
  if v_unid > 5000 then raise exception 'Revise la cantidad: son más de 5.000 en un registro.'; end if;
  v_kgu := public.kg_por_unidad(v_pres);
  v_kg := v_unid * v_kgu;
  if v_pres = 'big_bag_1200' and v_balanza is not null then
    if v_balanza < v_kg * 0.7 or v_balanza > v_kg * 1.3 then
      raise exception 'Revise el peso de balanza: % big bag% deberían pesar cerca de % kg.', v_unid,
        case when v_unid = 1 then '' else 's' end, replace(to_char(v_kg, 'FM999,999,990'), ',', '.');
    end if;
    v_kg := v_balanza;
    v_origen := 'pesado';
  end if;
  if v_en > now() + interval '10 minutes' then raise exception 'La fecha y hora del envasado no puede ser futura.'; end if;
  if v_en < now() - interval '7 days' then raise exception 'La fecha del envasado es de hace más de 7 días: pídale al administrador que lo registre.'; end if;
  if length(coalesce(v_destino, '')) > 120 then raise exception 'El destino va hasta 120 letras.'; end if;
  if length(coalesce(v_nota, '')) > 500 then raise exception 'La nota va hasta 500 letras.'; end if;
  if v_jefe is null then raise exception 'Elija el encargado que firma.'; end if;

  v_pin := public.verificar_firma_jefe(v_jefe, p_datos ->> 'pin', p_datos ->> 'firma');
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Con un turno abierto que está llenando este silo, lo producido hasta ahora entra al silo antes de envasar (E1).
  select * into t from public.turnos_planta where linea_id = li.id and estado = 'abierto' order by abierto_en desc limit 1;
  if t.id is not null and (s.id = li.silo_llenado_id
      or exists (select 1 from public.eventos_turno where turno_id = t.id and tipo = 'llenado' and asiento_estimado
                  and anulado_en is null and silo_id = s.id)) then
    perform public.asentar_estimado_turno(t.id, true);
  end if;

  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en,
                                     destino, nota, jefe_id)
  values (v_uid, s.id, li.id, v_producto, v_pres, v_unid, v_kg, v_origen, v_en, v_destino, v_nota, v_jefe)
  returning id into v_id;

  -- Si el silo tiene menos de lo envasado, lo estimado se quedó corto: la diferencia entra como ajuste al lote más
  -- nuevo del silo y se ve en el cierre de lote y en el corte quincenal.
  select coalesce(sum(q.saldo_kg), 0) into v_disp
    from (select saldo_kg from public.lotes_producidos
           where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
           order by id for update) q;
  if v_disp < v_kg then
    select * into lu from public.lotes_producidos
     where silo_id = s.id and clase = 'terminado' and presentacion = 'granel'
     order by creado_en desc limit 1 for update;
    if lu.id is null or (lu.saldo_kg = 0 and exists (select 1 from public.cierres_lote_silo
                                                       where silo_id = s.id and anulado_en is null and hasta > lu.creado_en)) then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
      values (li.producto_id, public.codigo_lote_planta(li.producto_id, (v_en at time zone 'America/La_Paz')::date),
              (v_en at time zone 'America/La_Paz')::date, 'granel', 'en_produccion', 'produccion', 'terminado', 0, s.id)
      returning * into lu;
    end if;
    v_ajuste := round(v_kg - v_disp, 1);
    insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, envasado_silo_id, motivo)
    values (lu.id, 'ajuste', 'otro', v_ajuste, v_id,
            left(format('Envasado desde %s mayor que lo estimado en el silo', s.codigo), 300));
  end if;

  -- Sale el lote más antiguo primero; cada parte va a un lote envasado con la fecha de producción de su día.
  v_falta := v_kg;
  select vida_util_dias into v_vida from public.productos where id = v_producto;
  for lg in select id, codigo, saldo_kg, fecha_produccion from public.lotes_producidos
             where silo_id = s.id and clase = 'terminado' and presentacion = 'granel' and saldo_kg > 0
             order by creado_en, codigo
             for update loop
    exit when v_falta <= 0;
    v_sale := round(least(lg.saldo_kg, v_falta), 1);
    continue when v_sale <= 0;
    v_acum := v_acum + v_sale;
    -- Sacos repartidos por kg: la suma de las partes da los sacos registrados.
    v_u := case when v_falta - v_sale <= 0 then v_unid - v_u_antes
                else least(v_unid - v_u_antes, round(v_acum / v_kg * v_unid)::integer - v_u_antes) end;
    v_u_antes := v_u_antes + v_u;

    select * into l from public.lotes_producidos
     where producto_id = v_producto and presentacion = v_pres and clase = 'terminado' and turno_id is null and silo_id is null
       and fecha_produccion = lg.fecha_produccion and estado in ('en_produccion', 'en_analisis')
       and exists (select 1 from public.movimientos_lote m where m.lote_id = lotes_producidos.id and m.envasado_silo_id is not null)
     order by creado_en desc limit 1
     for update;
    if l.id is null then
      insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, clase,
                                           unidades_producidas, kg_producidos)
      values (v_producto, public.codigo_lote_planta(v_producto, lg.fecha_produccion), lg.fecha_produccion,
              lg.fecha_produccion + v_vida, v_pres, 'en_analisis', 'produccion', 'terminado', v_u, v_sale)
      returning * into l;
    else
      update public.lotes_producidos
         set unidades_producidas = unidades_producidas + v_u, kg_producidos = kg_producidos + v_sale
       where id = l.id;
    end if;
    if v_u > 0 then
      insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_u, v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    else
      insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
      values (l.id, 'produccion', v_sale, v_id, left(format('Envasado desde %s (lote %s)', s.codigo, lg.codigo), 300));
    end if;
    insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, motivo)
    values (lg.id, 'consumo', -v_sale, v_id, left(format('Envasado a %s (%s)', l.codigo, s.codigo), 300));
    v_partes := v_partes || jsonb_build_object('origen_id', lg.id, 'origen', lg.codigo, 'fecha_produccion', lg.fecha_produccion,
                                               'lote_id', l.id, 'codigo', l.codigo, 'kg', v_sale, 'unidades', v_u);
    v_falta := round(v_falta - v_sale, 1);
  end loop;

  select coalesce(sum(saldo_kg), 0) into v_saldo
    from public.lotes_producidos where silo_id = s.id and clase = 'terminado' and presentacion = 'granel';
  update public.envasados_silo
     set detalle = jsonb_build_object('silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste, 'saldo_silo_kg', v_saldo)
   where id = v_id;

  return jsonb_build_object('estado', 'ok', 'id', v_id, 'silo', s.codigo, 'partes', v_partes, 'ajuste_kg', v_ajuste,
                            'saldo_silo_kg', v_saldo, 'propone_cierre_lote', v_saldo <= 0,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $function$;
revoke execute on function public.envasar_desde_silo(jsonb) from public, anon;
grant execute on function public.envasar_desde_silo(jsonb) to authenticated;

create or replace function public.lotes_entrada_lote(p_lote uuid)
returns table (lote_id uuid, kg numeric)
language sql
stable
security definer
set search_path = public
as $$
  with grupos as (
    select coalesce(e.turno_id, e.cierre_dia_id) as g
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where m.lote_id = p_lote and m.tipo in ('produccion', 'anulacion_envasado')
     group by 1
    having sum(m.kg) > 0
  )
  select m.lote_id, -sum(m.kg)
    from public.movimientos_lote m
    join public.eventos_turno e on e.id = m.evento_turno_id
   where coalesce(e.turno_id, e.cierre_dia_id) in (select g from grupos)
     and m.tipo in ('consumo', 'anulacion_consumo') and m.lote_id <> p_lote
   group by m.lote_id
  having sum(m.kg) < 0
$$;
revoke execute on function public.lotes_entrada_lote(uuid) from public, anon, authenticated;

create or replace function public.lotes_salida_lote(p_lote uuid)
returns table (lote_id uuid, kg numeric)
language sql
stable
security definer
set search_path = public
as $$
  with grupos as (
    select coalesce(e.turno_id, e.cierre_dia_id) as g
      from public.movimientos_lote m
      join public.eventos_turno e on e.id = m.evento_turno_id
     where m.lote_id = p_lote and m.tipo in ('consumo', 'anulacion_consumo')
     group by 1
    having sum(m.kg) < 0
  )
  select m.lote_id, sum(m.kg)
    from public.movimientos_lote m
    join public.eventos_turno e on e.id = m.evento_turno_id
   where coalesce(e.turno_id, e.cierre_dia_id) in (select g from grupos)
     and m.tipo in ('produccion', 'anulacion_envasado') and m.lote_id <> p_lote
   group by m.lote_id
  having sum(m.kg) > 0
$$;
revoke execute on function public.lotes_salida_lote(uuid) from public, anon, authenticated;
