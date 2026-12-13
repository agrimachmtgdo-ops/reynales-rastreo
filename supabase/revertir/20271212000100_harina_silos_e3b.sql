-- Revertir E3b (20271212000100_harina_silos_e3b): vuelven cerrar_turno, anular_evento_turno, envasar_turno,
-- opciones_envasado y estimado_turno como estaban; se quitan las funciones nuevas, los silos EX creados y las columnas.
-- Se detiene si ya hay llenados asentados o lotes en silos de producto (perderían su registro).
do $$
begin
  if exists (select 1 from public.eventos_turno where tipo = 'llenado') then
    raise exception 'Hay llenados de silos de producto registrados: no se puede revertir sin perderlos.';
  end if;
  if exists (select 1 from public.lotes_producidos l join public.silos s on s.id = l.silo_id where s.linea_id is not null) then
    raise exception 'Hay lotes en silos de producto: no se puede revertir sin perderlos.';
  end if;
  if exists (select 1 from public.eventos_turno where asiento_estimado) then
    raise exception 'Hay consumos asentados por receta: no se puede revertir sin perderlos.';
  end if;
end $$;

drop trigger if exists eventos_turno_reasentar on public.eventos_turno;
drop function if exists public.eventos_turno_reasentar();
drop function if exists public.asentar_estimado(uuid);
drop function if exists public.asentar_estimado_turno(uuid);
drop function if exists public.consumo_por_receta(uuid, uuid, text, numeric);
drop function if exists public.silos_producto_linea(uuid);
drop function if exists public.cambiar_silo_llenado(uuid, uuid);
drop function if exists public.guardar_silo_receta(uuid, uuid);
drop function if exists public.estimado_real_silo(uuid, uuid);

create or replace function public.estimado_turno(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
  l public.lineas_planta;
  v_ini timestamptz;
  v_fin timestamptz;
  v_turno_h numeric;
  v_ext jsonb;
  v_total numeric;
  v_aditivos numeric;
  v_registrado numeric;
  v_teo numeric;
  v_mp numeric;
  v_his_saldo numeric;
  v_his numeric;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso para ver el turno.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  select * into l from public.lineas_planta where id = t.linea_id;
  if l.registro_produccion <> 'estimado' then
    return jsonb_build_object('aplica', false);
  end if;

  v_fin := public.fin_turno_planta(t);
  v_ini := (t.fecha + coalesce(t.hora_inicio, (select hora_inicio from public.turnos_plantilla where id = t.turno_id)))
           at time zone 'America/La_Paz';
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

  select coalesce(sum(kg) filter (where clase = 'aditivo'), 0), coalesce(sum(kg) filter (where clase is distinct from 'aditivo'), 0)
    into v_aditivos, v_registrado
    from public.eventos_turno where turno_id = t.id and tipo = 'consumo' and anulado_en is null;

  select rendimiento_teorico_kg_t into v_teo from public.productos where id = l.producto_id;
  if v_teo is not null and v_teo > 0 then
    v_mp := round(greatest(0, v_total - v_aditivos) / (v_teo / 1000), 1);
    select coalesce(sum(public.saldo_silo(s.silo_id)), 0) into v_his_saldo
      from (select distinct silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo) s;
    v_his := least(v_mp, round(v_his_saldo, 1));
  end if;

  return jsonb_build_object(
    'aplica', true,
    'desde', v_ini, 'hasta', v_fin, 'turno_h', v_turno_h,
    'factor', l.factor_capacidad, 'capacidad_linea_kg_h', l.capacidad_kg_h,
    'extrusoras', v_ext,
    'total_kg', round(v_total, 1),
    'aditivos_kg', v_aditivos,
    'aditivos_pct', case when v_total > 0 then round(v_aditivos / v_total * 100, 1) end,
    'aditivos_receta_pct', l.aditivos_receta_pct,
    'rendimiento_teorico_kg_t', v_teo,
    'materia_prima_kg', v_mp,
    'his_ext_kg', v_his,
    'his_ext_saldo_kg', round(v_his_saldo, 1),
    'soya_kg', case when v_mp is not null then v_mp - v_his end,
    'consumo_registrado_kg', v_registrado,
    'envasado_kg', coalesce((select sum(kg) from public.eventos_turno where turno_id = t.id and tipo = 'envasado' and anulado_en is null), 0));
end $$;

drop function if exists public.calcular_estimado_turno(uuid);

create or replace function public.cerrar_turno(p_turno uuid, p_jefe uuid, p_pin text, p_novedades text, p_lecturas jsonb,
                                               p_uid uuid default null, p_en_proceso jsonb default null)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  t public.turnos_planta;
  v_pin jsonb;
begin
  if not public.opera_planta() then
    raise exception 'Solo la tableta de planta, producción o el administrador cierran turnos.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno for update;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  -- C5: el mismo envío llegó dos veces (se perdió la respuesta y la tableta reintentó).
  if p_uid is not null and t.cierre_uid = p_uid then
    return jsonb_build_object('estado', 'ok', 'turno_id', t.id, 'repetido', true);
  end if;
  if t.estado <> 'abierto' then raise exception 'El turno ya está cerrado.'; end if;
  if length(coalesce(p_novedades, '')) > 1000 then
    raise exception 'Las novedades van hasta 1.000 letras.';
  end if;
  if p_jefe is null then
    raise exception 'Elija el jefe de turno que cierra.';
  end if;

  v_pin := public.verificar_pin_jefe(p_jefe, p_pin);
  if v_pin ->> 'estado' <> 'ok' then
    return v_pin;
  end if;

  -- Lo que queda dentro de la línea pasa como «en proceso al abrir» del turno siguiente (T1b).
  if p_en_proceso is not null then
    perform public.guardar_en_proceso(t.id, 'cierre', p_en_proceso);
  end if;
  perform public.guardar_lecturas_turno(t.id, t.linea_id, 'cierre', p_lecturas);
  update public.turnos_planta
     set estado = 'cerrado', jefe_cierre_id = p_jefe, cerrado_en = now(),
         novedades = nullif(btrim(coalesce(p_novedades, '')), ''),
         cierre_uid = p_uid
   where id = t.id;
  return jsonb_build_object('estado', 'ok', 'turno_id', t.id);
end $function$;

revoke execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) from public, anon;
grant execute on function public.cerrar_turno(uuid, uuid, text, text, jsonb, uuid, jsonb) to authenticated;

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

  -- M2: una merma que entró a un silo (HIS-EXT o descarte) también descuenta su lote.
  if e.tipo in ('envasado', 'transferencia') or (e.tipo = 'merma' and e.lote_id is not null) then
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
  v_balanza numeric;
  v_origen text;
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

  insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, presentacion, producto_id, lote_id, jefe_id, nota, detalle, peso_origen)
  values (t.id, v_uid, 'envasado', v_kg, v_unid, v_pres, v_producto, l.id, v_jefe, v_nota,
          jsonb_build_array(jsonb_build_object('lote_id', l.id, 'codigo', l.codigo, 'kg', v_kg,
            'producto', (select nombre from public.productos where id = v_producto))), v_origen)
  returning id into v_id;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, evento_turno_id, motivo)
  values (l.id, 'produccion', v_unid, v_kg, v_id, 'Envasado turno ' || t.fecha);
  return jsonb_build_object('estado', 'ok', 'evento_id', v_id, 'lote_id', l.id, 'codigo', l.codigo,
                            'firma', v_pin ->> 'firma', 'vence', v_pin ->> 'vence');
end $$;

create or replace function public.opciones_envasado(p_turno uuid)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  t public.turnos_planta;
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null then raise exception 'El turno no existe.'; end if;
  return jsonb_build_object(
    'productos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre, 'codigo', p.codigo,
                    'clase_tamano', p.clase_tamano) order by p.clase_tamano nulls first, p.nombre), '[]')
                    from public.productos_envasado_linea(t.linea_id) p),
    'lotes', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'codigo', l.codigo, 'producto_id', l.producto_id,
                'presentacion', l.presentacion, 'estado', l.estado, 'clase', l.clase, 'silo_id', l.silo_id,
                'unidades', l.saldo_unidades, 'kg', l.saldo_kg) order by l.creado_en), '[]')
                from public.lotes_producidos l where l.turno_id = t.id),
    'subproductos', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.codigo), '[]')
                       from public.productos p where p.activo and p.tipo_material = 'subproducto'),
    'silos', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'codigo', s.codigo, 'nombre', s.nombre,
                'subproducto_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                                    where l.silo_id = s.id and l.clase = 'subproducto'),
                'otro_kg', (select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l
                             where l.silo_id = s.id and l.clase <> 'subproducto')) order by s.codigo), '[]')
                from public.silos s where s.activo));
end $$;

update public.lineas_planta set silo_llenado_id = null, silo_materia_prima_id = null;
delete from public.silos s
 where s.linea_id is not null and s.codigo in ('EX-01', 'EX-02', 'EX-03', 'EX-04')
   and not exists (select 1 from public.lotes_producidos l where l.silo_id = s.id)
   and not exists (select 1 from public.eventos_turno e where e.silo_id = s.id)
   and not exists (select 1 from public.motivos_planta m where m.silo_id = s.id);

drop index if exists public.eventos_turno_asiento_idx;
alter table public.eventos_turno drop constraint eventos_turno_llenado;
alter table public.eventos_turno drop constraint eventos_turno_tipo_check;
alter table public.eventos_turno add constraint eventos_turno_tipo_check
  check (tipo in ('consumo', 'merma', 'parada', 'humedad', 'energia', 'nota', 'envasado', 'transferencia', 'muestra'));
alter table public.eventos_turno drop column asiento_estimado;
alter table public.lineas_planta drop column silo_llenado_id, drop column silo_materia_prima_id;
alter table public.silos drop column linea_id;
