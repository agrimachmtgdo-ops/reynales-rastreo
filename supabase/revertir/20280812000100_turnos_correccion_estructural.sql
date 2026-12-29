-- Revierte 20280812000100_turnos_correccion_estructural.sql. No mueve existencias ni recalcula turnos.
-- Las excepciones, incidencias y constancias ya escritas quedan en turno_revision_avances: no se borra nada.
-- Apague antes los controles «his_ext_al_entregar» y «horas_sobre_maximo».
do $$ begin
  if public.control_activo('his_ext_al_entregar') or public.control_activo('horas_sobre_maximo') then raise exception 'Hay controles de la etapa 02-B encendidos: apáguelos antes de revertir.'; end if;
end $$;

-- Cada texto que la migración cambió vuelve a ser el anterior.
do $do$
declare r text[]; v text; f text;
begin
  for f, r in select * from (values
    ('public.confiabilidad_planta()', array[$a$  v_hoy date := (now() at time zone 'America/La_Paz')::date;
  v_declarar uuid[] := (select coalesce(array_agg((x ->> 'turno_id')::uuid), '{}') from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'cerrado');
$a$, $a$  v_hoy date := (now() at time zone 'America/La_Paz')::date;
$a$]),
    ('public.confiabilidad_planta()', array[$a$where x ->> 'clave' not in ('lote_sin_analisis', 'turno_por_declarar', 'consumo_turno_abierto');$a$, $a$where x ->> 'clave' not in ('lote_sin_analisis');$a$]),
    ('public.confiabilidad_planta()', array[$a$    (16, 'turno_pendiente', 'Turnos por aprobar', 'informativo', 'avisa', 'Ya declararon todo. Sus kilos son provisionales hasta la aprobación.'),
    (17, 'turno_por_declarar', 'Turnos cerrados que faltan declarar', 'informativo', 'bloquea la aprobación', 'Son los mismos turnos de «Consumos sin declarar»: aquí figura su producción.'),
    (18, 'consumo_turno_abierto', 'Turnos en curso con HIS-EXT por declarar', 'informativo', 'avisa', 'No es un atraso: se declara al entregar el turno.'))$a$, $a$    (16, 'turno_pendiente', 'Turnos por aprobar', 'informativo', 'avisa', 'Sus kilos son provisionales hasta la aprobación.'))$a$]),
    ('public.confiabilidad_planta()', array[$a$''), case when t.id = any (v_declarar) then 'Cerrado y sin declarar el HIS-EXT: todavía no se puede aprobar' else 'Cerrado sin aprobar: sus kilos pueden cambiar' end, g.kg$a$, $a$''), 'Cerrado sin aprobar: sus kilos pueden cambiar', g.kg$a$]),
    ('public.confiabilidad_planta()', array[$a$    select case when t.id = any (v_declarar) then 'turno_por_declarar' else 'turno_pendiente' end, li.nombre$a$, $a$    select 'turno_pendiente', li.nombre$a$]),
    ('public.confiabilidad_planta()', array[$a$from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'cerrado'
    union all
    select 'consumo_turno_abierto', (x ->> 'linea') || ' · ' || to_char((x ->> 'fecha')::date, 'DD/MM/YYYY') || coalesce(' · ' || (x ->> 'turno'), ''), 'Turno en curso: el HIS-EXT se declara al entregarlo' || coalesce('. Responsable: ' || (x ->> 'responsable'), ''),
           (x ->> 'pendiente_kg')::numeric, null::timestamptz, '/planta/' || (x ->> 'turno_id') from jsonb_array_elements(public.his_ext_por_declarar()) x where x ->> 'estado' = 'abierto'
$a$, $a$from jsonb_array_elements(public.his_ext_por_declarar()) x
$a$]),
    ('public.registrar_his_ext_turno(uuid, uuid, numeric, text, text, boolean)', array[$a$  if v_silo is null then raise exception 'No hay un silo de HIS-EXT configurado.'; end if;
  perform pg_advisory_xact_lock(hashtext('his_ext__declarar'));
  if p_kg > public.his_ext__saldo_turno(t.id) and not exists (select 1 from public.eventos_turno where uid = p_uid) then
    raise exception 'Quedan % kg de HIS-EXT para este turno y declara % kg: no alcanza. Revise la cantidad o lo que declararon los otros turnos.', public.num_es(public.his_ext__saldo_turno(t.id), 'FM999G990.0'), public.num_es(p_kg, 'FM999G990.0');
  end if;
$a$, $a$  if v_silo is null then raise exception 'No hay un silo de HIS-EXT configurado.'; end if;
$a$]),
    ('public.decidir_lote(uuid, text, text, text)', array[$a$    if public.lote__es_his_ext(l.id) and not public.autoriza_calidad() then raise exception 'La liberación de HIS-EXT la da una persona autorizada para Calidad.' using errcode = '42501'; end if;
    if l.estado = 'liberado' then raise exception 'El lote ya está liberado.'; end if;
$a$, $a$    if l.estado = 'liberado' then raise exception 'El lote ya está liberado.'; end if;
$a$]),
    ('public.terminar_parada(uuid, text)', array[$a$set parada_fin = v_fin, minutos = v_min, detalle = '[]' where id = e.id;$a$, $a$set parada_fin = v_fin, minutos = v_min where id = e.id;$a$]),
    ('public.terminar_parada(uuid, text)', array[$a$  if e.parada_inicio is null or (e.parada_fin is not null and not e.detalle @> '[{"fin_supuesto": true}]') then raise exception 'La parada ya está terminada.'; end if;
  if e.parada_fin is not null and nullif(btrim(coalesce(p_fin, '')), '') is null then raise exception 'Escriba a qué hora terminó la parada.'; end if;
$a$, $a$  if e.parada_inicio is null or e.parada_fin is not null then raise exception 'La parada ya está terminada.'; end if;
$a$]),
    ('public.cerrar_paradas_abiertas()', array[$a$         detalle = case when public.turnos_02b_rige(new.abierto_en) then '[{"fin_supuesto": true}]' else detalle end,
         minutos = least(720,$a$, $a$         minutos = least(720,$a$]),
    ('public.registrar_evento_turno_base(uuid, jsonb)', array[$a$      if public.turnos_02b_rige(t.abierto_en) then raise exception 'Escriba la hora de inicio y la de fin de la parada: los minutos solos no dicen cuándo fue.'; end if;
      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
$a$, $a$      -- Registro guardado sin señal por una versión anterior del panel: solo minutos, terminada al registrar.
$a$]),
    ('public.registrar_evento_turno_base(uuid, jsonb)', array[$a$      if not public.his_ext__lote_del_turno(l.id, t.id) then raise exception 'El lote % entró después de este turno: no pudo usarlo.', l.codigo; end if;
      if l.saldo_kg < v_kg then
$a$, $a$      if l.saldo_kg < v_kg then
$a$]),
    ('public.registrar_evento_turno_base(uuid, jsonb)', array[$a$                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0 and public.his_ext__lote_del_turno(id, t.id))
$a$, $a$                 or (v_lote is null and silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0)
$a$]),
    ('public.registrar_evento_turno_base(uuid, jsonb)', array[$a$               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0 and public.his_ext__lote_del_turno(id, t.id)
$a$, $a$               where silo_id = v_silo and clase = v_clase and estado = 'liberado' and saldo_kg > 0
$a$]),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  insert into public.turno_revision_avances (id, turno_id, clave, estado, nota, datos)
  values (gen_random_uuid(), t.id, 'his_ext', 'declarado', case when length(v_fund) >= 3 then left(v_fund, 500) end,
          jsonb_build_object('metodo', v_metodo, 'kg', coalesce(v_kg, 0), 'es_total', v_total or v_metodo = 'no_usado', 'antes', v_saldos, 'despues', public.his_ext__saldos_turno(t.id),
                             'movidos', public.his_ext__movidos(v_mov)));
  return jsonb_build_object('estado', 'ok', 'evento_id', r ->> 'evento_id', 'antes', v_antes,$a$, $a$  return jsonb_build_object('estado', 'ok', 'evento_id', r ->> 'evento_id', 'antes', v_antes,$a$]),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  select coalesce(jsonb_agg(jsonb_build_object('silo', q.silo, 'lote', q.lote, 'producto', q.producto, 'kg', q.kg, 'saldo_kg', q.saldo) order by q.silo, q.lote), '[]') into v_mov
$a$, $a$  insert into public.turno_revision_avances (id, turno_id, clave, estado, nota, datos)
  values (gen_random_uuid(), t.id, 'his_ext', 'declarado', case when length(v_fund) >= 3 then left(v_fund, 500) end,
          jsonb_build_object('metodo', v_metodo, 'kg', coalesce(v_kg, 0), 'es_total', v_total or v_metodo = 'no_usado', 'antes', v_saldos, 'despues', public.his_ext__saldos(t.linea_id)));
  select coalesce(jsonb_agg(jsonb_build_object('silo', q.silo, 'lote', q.lote, 'producto', q.producto, 'kg', q.kg, 'saldo_kg', q.saldo) order by q.silo, q.lote), '[]') into v_mov
$a$]),
    ('public.his_ext__declarar(uuid, uuid, jsonb)', array[$a$  v_saldos := public.his_ext__saldos_turno(t.id);
$a$, $a$  v_saldos := public.his_ext__saldos(t.linea_id);
$a$]),
    ('public.alertas_rojas_turno_interna(uuid)', array[$a$  -- HIS-EXT: con el control, no se aprueba sin decir si se usó, aunque no haya saldo. Una incidencia se aprueba con su motivo escrito.
  if v_registro and v_pend <= 0 and public.control_rige('his_ext_al_entregar', t.abierto_en) and public.his_ext__sin_declarar(t.id) then
    v := v || jsonb_build_object('clave', 'his_ext_sin_declarar', 'nivel', 'rojo', 'bloquea', true, 'texto', 'Falta decir si se usó HIS-EXT. El saldo en libros es cero, pero eso no lo responde: confirme que no se usó o anote la incidencia');
  end if;
  if exists (select 1 from public.turno_revision_avances a where a.turno_id = t.id and a.clave = 'his_ext_incidencia' and a.datos ->> 'declara' = 'true'
              and not exists (select 1 from public.turno_his_ext_confirmaciones c where c.turno_id = t.id and c.anulado_en is null and c.registrado_en > a.registrado_en)) then
    v := v || jsonb_build_object('clave', 'his_ext_incidencia', 'nivel', 'rojo', 'bloquea', false, 'texto', 'HIS-EXT entregado con una incidencia: sus kilos no se descontaron de ningún lote');
  end if;

  -- Paradas sin inicio o sin fin, y más horas que el tiempo posible de esa extrusora, descontadas sus paradas una sola vez.
  if public.control_rige('horas_sobre_maximo', t.abierto_en) and public.turno__texto_incompletas(t.id) is not null then
    v := v || jsonb_build_object('clave', 'paradas_incompletas', 'nivel', 'rojo', 'bloquea', true, 'texto', 'Paradas incompletas. ' || public.turno__texto_incompletas(t.id));
  end if;
  if public.control_rige('horas_sobre_maximo', t.abierto_en) and public.turno__texto_exceso(t.id) is not null then
    v := v || jsonb_build_object('clave', 'horas_sobre_maximo', 'nivel', 'rojo', 'bloquea', true, 'texto', 'Horas por encima de lo posible. ' || public.turno__texto_exceso(t.id));
  end if;

  -- Horómetro mayor que la duración (datos imposibles).
$a$, $a$  -- Horómetro mayor que la duración (datos imposibles).
$a$]),
    ('public.controles_cierre_turno(uuid)', array[$a$  -- HIS-EXT y horas de cada extrusora al entregar.
  v_items := v_items || public.turno__controles_entrega(t.id);

  -- 4. IA1: controles del revisor$a$, $a$  -- 4. IA1: controles del revisor$a$]),
    ('public.fijar_horas_efectivas_turno(uuid, jsonb)', array[$a$    if v_txt is null and v_arr is not null and public.turnos_02b_rige(t.abierto_en) and exists (select 1 from public.turno__paradas_incompletas(t.id) z where z.equipo_id = e.id or z.equipo_id is null) then
      raise exception 'Hay paradas de % sin hora de inicio o de fin: complételas o escriba las horas. No se calculan con un dato que falta.', e.nombre;
    end if;
    if v_txt is null and v_arr is not null then
$a$, $a$    if v_txt is null and v_arr is not null then
$a$]),
    ('public.fijar_horas_efectivas_turno(uuid, jsonb)', array[$a$      v_det := public.paradas_equipo_min(t.id, e.id, v_arr, v_par);
$a$, $a$      select coalesce(sum(case when ev.parada_inicio is null then coalesce(ev.minutos, 0)
                               else greatest(0, extract(epoch from least(coalesce(ev.parada_fin, v_par), v_par) - greatest(ev.parada_inicio, v_arr)) / 60) end), 0)
        into v_det from public.eventos_turno ev
       where ev.turno_id = t.id and ev.tipo = 'parada' and ev.anulado_en is null and (ev.equipo_id = e.id or ev.equipo_id is null);
$a$]),
    ('public.horas_equipos_turno(uuid)', array[$a$round(public.paradas_equipo_min(t.id, q.id, v_ini, v_fin)) as paradas_min$a$, $a$round(coalesce((select sum(min) from par where par.equipo_id = q.id or par.equipo_id is null), 0)) as paradas_min$a$]),
    ('public.horas_equipos_turno(uuid)', array[$a$  with eq as ($a$, $a$  with par as (
    select e.equipo_id,
           case when e.parada_inicio is null then coalesce(e.minutos, 0)::numeric
                else greatest(0, extract(epoch from least(coalesce(e.parada_fin, v_fin), v_fin) - greatest(e.parada_inicio, v_ini)) / 60) end as min
      from public.eventos_turno e
     where e.turno_id = t.id and e.tipo = 'parada' and e.anulado_en is null
  ), eq as ($a$])
  ) z(f, r) loop
    v := pg_get_functiondef(f::regprocedure);
    if (length(v) - length(replace(v, r[1], ''))) / length(r[1]) <> 1 then raise exception '% no es la esperada: %', f, left(r[1], 80); end if;
    execute replace(v, r[1], r[2]);
  end loop;
end $do$;

CREATE OR REPLACE FUNCTION public.his_ext_por_declarar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v jsonb; v_his text;
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then return '[]'; end if;
  select string_agg(distinct s.codigo, ', ') into v_his from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo;
  select coalesce(jsonb_agg(jsonb_build_object('turno_id', q.id, 'fecha', q.fecha, 'linea', q.linea, 'turno', q.turno, 'estado', q.estado,
           'responsable', q.jefe, 'cerrado_en', q.cerrado_en, 'pendiente_kg', q.pend, 'silo_his', v_his, 'silo_soya', q.silo_soya) order by q.fecha, q.abierto_en), '[]')
    into v
    from (select t.id, t.fecha, t.abierto_en, t.estado, t.cerrado_en, l.nombre as linea, tp.nombre as turno, j.nombre as jefe, s.codigo as silo_soya,
                 (public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric as pend
            from public.turnos_planta t
            join public.lineas_planta l on l.id = t.linea_id
            left join public.turnos_plantilla tp on tp.id = t.turno_id
            left join public.jefes_turno j on j.id = coalesce(t.jefe_cierre_id, t.jefe_apertura_id)
            left join public.silos s on s.id = l.silo_materia_prima_id
           where t.estado in ('abierto', 'cerrado') and l.his_ext_registro_desde <= t.abierto_en) q
   where q.pend > 0;
  return v;
end $function$;
CREATE OR REPLACE FUNCTION public.his_ext_conciliacion()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_turnos jsonb; v_his numeric; v_soya numeric; v_total numeric; v_tope numeric; v_cod_his text; v_cod_soya text; v_ids uuid[]; v_soyas uuid[];
begin
  if not (public.lee_planta() or public.ve_balance_planta()) then return null; end if;
  select array_agg(s.id), string_agg(s.codigo, ', ' order by s.codigo), coalesce(sum(public.saldo_silo(s.id)), 0) into v_ids, v_cod_his, v_his
    from public.silos s where s.id in (select silo_id from public.motivos_planta where destino = 'his_ext' and activo);
  select coalesce(jsonb_agg(jsonb_build_object('turno_id', q.id, 'fecha', q.fecha, 'turno', q.turno, 'responsable', q.jefe, 'cerrado_en', q.cerrado_en, 'pendiente_kg', q.pend,
           'his_max_kg', least(q.pend, q.disp), 'rechaza', q.rechaza) order by q.abierto_en), '[]'),
         coalesce(sum(q.pend), 0), least(v_his, coalesce(sum(least(q.pend, q.disp)), 0)), array_agg(distinct q.silo) filter (where q.silo is not null)
    into v_turnos, v_total, v_tope, v_soyas
    from (select t.id, t.fecha, t.abierto_en, t.cerrado_en, tp.nombre as turno, j.nombre as jefe, l.silo_materia_prima_id as silo, public.turno_rechaza_eventos(t) as rechaza,
                 (public.calcular_estimado_turno(t.id) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric as pend, public.his_ext__saldo_turno(t.id) as disp
            from public.turnos_planta t join public.lineas_planta l on l.id = t.linea_id
            left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.jefes_turno j on j.id = coalesce(t.jefe_cierre_id, t.jefe_apertura_id)
           where t.estado = 'cerrado' and l.his_ext_registro_desde <= t.abierto_en) q
   where q.pend > 0;
  if v_soyas is null then select array_agg(distinct silo_materia_prima_id) into v_soyas from public.lineas_planta where activo and his_ext_registro_desde is not null and silo_materia_prima_id is not null; end if;
  select string_agg(s.codigo, ', ' order by s.codigo), coalesce(sum(public.saldo_silo(s.id)), 0) into v_cod_soya, v_soya from public.silos s where s.id = any (v_soyas);
  return jsonb_build_object('his', jsonb_build_object('silo', v_cod_his, 'saldo_kg', v_his), 'soya', jsonb_build_object('silo', v_cod_soya, 'saldo_kg', v_soya),
    -- El saldo es contable; el físico es el último conteo, si lo hay.
    'conteo_his', (select jsonb_build_object('kg', c.kg_contado, 'en', c.contado_en) from public.conteos_silo c where c.silo_id = any (v_ids) order by c.contado_en desc limit 1),
    'turnos', v_turnos, 'total_kg', v_total, 'his_max_kg', v_tope,
    'proyeccion', jsonb_build_object('his_min', v_his - v_tope, 'his_max', v_his, 'soya_min', v_soya - v_total, 'soya_max', v_soya - v_total + v_tope, 'suma', v_his + v_soya - v_total),
    'regularizados', (select coalesce(jsonb_agg(x.fila order by x.en desc), '[]') from (
        select a.registrado_en as en, jsonb_build_object('turno_id', t.id, 'fecha', t.fecha, 'turno', tp.nombre, 'por', u.nombre, 'en', a.registrado_en, 'datos', a.datos) as fila
          from public.turno_revision_avances a join public.turnos_planta t on t.id = a.turno_id left join public.turnos_plantilla tp on tp.id = t.turno_id left join public.usuarios u on u.id = a.registrado_por
         where a.estado = 'declarado' order by a.registrado_en desc limit 10) x));
end $function$;
CREATE OR REPLACE FUNCTION public.turno_his_ext_ver(p_turno uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  t public.turnos_planta;
  e jsonb;
begin
  if not public.lee_planta() then raise exception 'No tiene acceso a Planta.' using errcode = '42501'; end if;
  select * into t from public.turnos_planta where id = p_turno;
  if t.id is null or not public.his_ext_por_registro(t.linea_id, t.abierto_en) then return jsonb_build_object('aplica', false); end if;
  e := public.calcular_estimado_turno(t.id);
  return jsonb_build_object('aplica', true,
    'silo', (select s.codigo from public.motivos_planta m join public.silos s on s.id = m.silo_id where m.destino = 'his_ext' and m.activo order by m.silo_id limit 1),
    'saldo_kg', round(public.his_ext__saldo_turno(t.id), 1),
    'registrado_kg', e -> 'his_ext_registro' -> 'registrado_kg',
    'pendiente_kg', e -> 'his_ext_registro' -> 'pendiente_kg',
    'puede', public.opera_planta() and public.turno_rechaza_eventos(t) is null,
    'registros', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'kg', x.kg, 'estimada', x.estimada, 'nota', x.nota, 'registrado_en', x.registrado_en) order by x.registrado_en)
                             from public.eventos_turno x
                            where x.turno_id = t.id and x.tipo = 'consumo' and x.clase = 'subproducto' and x.anulado_en is null and not x.asiento_estimado), '[]'),
    'confirmacion', (select jsonb_build_object('nota', c.nota, 'registrado_en', c.registrado_en, 'registrado_kg', c.registrado_kg)
                       from public.turno_his_ext_confirmaciones c where c.turno_id = t.id and c.anulado_en is null));
end $function$;
CREATE OR REPLACE FUNCTION public.his_ext__saldo_turno(p_turno uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(sum(lp.saldo_kg), 0) from public.lotes_producidos lp cross join (select coalesce(cerrado_en, now()) as corte from public.turnos_planta where id = p_turno) t
   where lp.clase = 'subproducto' and lp.estado = 'liberado' and lp.saldo_kg > 0 and (lp.creado_en <= t.corte or lp.fecha_produccion <= (t.corte at time zone 'America/La_Paz')::date)
     and lp.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
$function$;
CREATE OR REPLACE FUNCTION public.his_ext_disponible_turno(p_turno uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select greatest(0, coalesce((
           select sum(m.kg) from public.turnos_planta t
             join public.lotes_producidos lp on lp.clase = 'subproducto' and lp.estado = 'liberado' and lp.creado_en <= coalesce(t.cerrado_en, 'infinity')
              and lp.silo_id in (select silo_id from public.motivos_planta where destino = 'his_ext' and silo_id is not null and activo)
             join public.movimientos_lote m on m.lote_id = lp.id
             left join public.eventos_turno e on e.id = m.evento_turno_id
            where t.id = p_turno
              and case when e.turno_id = t.id then not e.asiento_estimado
                       else m.creado_en <= coalesce(t.cerrado_en, 'infinity') or m.tipo in ('produccion', 'recepcion', 'inventario_inicial') end), 0)
       -- El asiento se recalcula al insertar el registro, antes de que salga del lote: lo aún no movido no está disponible.
       - coalesce((select sum(greatest(0, e.kg + coalesce((select sum(m.kg) from public.movimientos_lote m where m.evento_turno_id = e.id), 0)))
                     from public.eventos_turno e
                    where e.turno_id = p_turno and e.tipo = 'consumo' and e.clase = 'subproducto' and not e.asiento_estimado and e.anulado_en is null), 0))
$function$;

drop function public.his_ext__puede_autorizar(uuid), public.control_rige(text, timestamptz), public.paradas_equipo_min(uuid, uuid, timestamptz, timestamptz), public.turno__horas_maximas(uuid), public.turno_horas_maximas(uuid), public.turno__texto_exceso(uuid),
  public.turno__silos_soya(uuid), public.turno__soya_por_silo(uuid, numeric), public.turno__silos_texto(uuid), public.his_ext__saldos_turno(uuid), public.lotes__dictamen(uuid[]), public.conteo__a_ciegas(), public.his_ext__fondo(), public.turno__his_usado(uuid),
  public.turno__his_incidencias(uuid), public.his_ext__excepcion(uuid), public.his_ext__falta_entrega(uuid), public.his_ext_excepcion_solicitar(uuid, uuid, jsonb), public.his_ext_incidencia_registrar(uuid, uuid, jsonb),
  public.turnos_02b_rige(timestamptz), public.turno__paradas_incompletas(uuid), public.turno__incompletas_lista(uuid), public.turno__texto_incompletas(uuid), public.autoriza_calidad(), public.calidad_autorizar(uuid, boolean, text), public.lote__es_his_ext(uuid),
  public.his_ext_dictaminar(uuid, uuid, text, text), public.his_ext__sin_declarar(uuid), public.his_ext_excepcion_resolver(uuid, uuid, uuid, boolean, text), public.his_ext_excepciones_pendientes(), public.his_ext__a_tiempo(timestamptz, date, timestamptz),
  public.his_ext__lote_del_turno(uuid, uuid), public.turnos_02b_preparacion(), public.calidad_autorizados_lista(),
  public.turno__controles_entrega(uuid), public.his_ext__movidos(jsonb), public.turno__foto_impacto(uuid), public.turno__corregir(uuid, jsonb), public.turno_correccion_previa(uuid, jsonb), public.turno_correccion_aplicar(uuid, jsonb, text);
-- Los dictámenes y las autorizaciones de Calidad se guardan antes de quitar sus tablas.
do $$
declare x text; v text;
begin
  create schema if not exists respaldos;
  foreach x in array array['calidad_autorizados', 'his_ext_dictamenes'] loop
    v := x || '_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS');
    execute format('create table respaldos.%I as select * from public.%I', v, x);
    execute format('revoke all on respaldos.%I from public', v);
  end loop;
end $$;
drop table public.his_ext_dictamenes, public.calidad_autorizados;
delete from public.configuracion where clave = 'turnos_02b_desde';
delete from public.controles_produccion_historial where clave in ('his_ext_al_entregar', 'horas_sobre_maximo');
delete from public.controles_produccion where clave in ('his_ext_al_entregar', 'horas_sobre_maximo');
