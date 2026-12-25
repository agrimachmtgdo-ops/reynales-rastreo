-- Revierte 20280603120000_estibaje_ventas_locales: la estiba vuelve a leer solo camiones y la carga local deja de anotar quién cargó.
-- Primero se vuelve a la publicación anterior del panel. No se revierte si hay labores liquidadas: habría deuda o pagos sin su detalle.
-- Si hay labores sin liquidar, quedan copiadas en respaldos antes de quitar la tabla.
do $$
begin
  if exists (select 1 from public.erp_estiba_cargas where labor_id is not null or ajuste_id is not null) or exists (select 1 from public.lineas_estiba where origen <> 'camion') then
    raise exception 'Hay ventas locales o ajustes en liquidaciones de estiba: no se puede revertir sin perder el detalle de lo que se debe o se pagó.';
  end if;
  if exists (select 1 from public.estiba_labores) then
    create schema if not exists respaldos;
    execute format('create table respaldos.%I as select * from public.estiba_labores', 'estiba_labores_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS'));
    execute format('create table respaldos.%I as select * from public.estiba_correcciones', 'estiba_correcciones_' || to_char(clock_timestamp(), 'YYYYMMDDHH24MISS'));
  end if;
end $$;
drop trigger trabajos_estiba_unidad on public.trabajos_estiba;
drop trigger tarifas_estiba_vigencia_labores on public.tarifas_estiba_vigencia;
drop trigger ajustes_estiba_liquidado on public.ajustes_estiba;
drop trigger estiba_labores_cuidar on public.estiba_labores;
CREATE OR REPLACE FUNCTION public.calcular_estiba(p_semana date, p_interno boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_ve boolean := coalesce(p_interno, false) or public.puede_dinero_estiba();
  v_ini timestamptz := (p_semana::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_semana + 7)::timestamp at time zone 'America/La_Paz');
  v jsonb;
begin
  with cam as (
    select a.id, a.cuadrilla_id, a.cuadrilla_relevo_id, a.fin_carga, public.fecha_estiba(a.fin_carga) as dia,
           v.placa, m.id as mision_id, m.codigo as mision
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga >= v_ini and a.fin_carga < v_fin
  ),
  partes as (
    select cam.id, cam.cuadrilla_id as cua, cam.cuadrilla_relevo_id as otra, cam.fin_carga, cam.dia, cam.placa, cam.mision_id, cam.mision from cam
    union all
    select cam.id, cam.cuadrilla_relevo_id, cam.cuadrilla_id, cam.fin_carga, cam.dia, cam.placa, cam.mision_id, cam.mision
      from cam where cam.cuadrilla_relevo_id is not null
  ),
  u as (
    select cam.id, x.cuadrilla_id as cua, x.presentacion, x.cantidad, public.tarifa_estiba_en(x.presentacion, null, cam.dia) as tarifa
      from cam cross join lateral public.reparto_estiba(cam.id) x
  ),
  tr as (
    select cam.id,
           case when tc.cuadrilla_id is not null and tc.cuadrilla_id in (cam.cuadrilla_id, cam.cuadrilla_relevo_id) then tc.cuadrilla_id
                else coalesce(cam.cuadrilla_relevo_id, cam.cuadrilla_id) end as cua,
           te.nombre, te.unidad, tc.cantidad, public.tarifa_estiba_en(null, te.id, cam.dia) as tarifa
      from cam join public.trabajos_camion tc on tc.asignacion_id = cam.id join public.trabajos_estiba te on te.id = tc.trabajo_id
  ),
  porcam as (
    select p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision,
           coalesce((select jsonb_object_agg(u.presentacion, u.cantidad) from u where u.id = p.id and u.cua is not distinct from p.cua), '{}'::jsonb) as unidades,
           coalesce((select sum(u.cantidad * case when tq.tipo = 'planta' then 0 else u.tarifa end)
                       from u where u.id = p.id and u.cua is not distinct from p.cua), 0) as base,
           coalesce((select sum(tr.cantidad * case when tq.tipo = 'planta' then 0 else tr.tarifa end)
                       from tr where tr.id = p.id and tr.cua is not distinct from p.cua), 0) as extra,
           coalesce(tq.tipo, 'externa') <> 'planta' and (
             exists (select 1 from u where u.id = p.id and u.cua is not distinct from p.cua and u.cantidad > 0 and u.tarifa is null)
             or exists (select 1 from tr where tr.id = p.id and tr.cua is not distinct from p.cua and tr.tarifa is null)) as sin_tarifa,
           (select jsonb_agg(jsonb_build_object('nombre', tr.nombre, 'unidad', tr.unidad, 'cantidad', tr.cantidad,
                                                'monto', case when v_ve then tr.cantidad * case when tq.tipo = 'planta' then 0 else tr.tarifa end end)
                             order by tr.nombre)
              from tr where tr.id = p.id and tr.cua is not distinct from p.cua) as trabajos
      from partes p
      cross join lateral (select case when p.cua is null then null else public.tipo_cuadrilla_en(p.cua, p.dia) end as tipo) tq
  ),
  porcua as (
    select c.id, c.nombre, c.jefe, c.tipo,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cua = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.base + p.extra) as monto,
           sum(p.extra) as monto_trabajos,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'compartido_con', (select nombre from public.cuadrillas o where o.id = p.otra),
                                                 'trabajos', coalesce(p.trabajos, '[]'::jsonb),
                                                 'base', case when v_ve then p.base end,
                                                 'monto_trabajos', case when v_ve then p.extra end,
                                                 'monto', case when v_ve then p.base + p.extra end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cua = c.id
     group by c.id, c.nombre, c.jefe, c.tipo
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then public.tarifas_estiba_en(p_semana + 6) -> 'presentaciones' end,
    'tarifa_cambia', exists (select 1 from public.tarifas_estiba_vigencia tv where tv.vigente_desde > p_semana and tv.vigente_desde <= p_semana + 6),
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'tipo', q.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
               'sin_tarifa', q.sin_tarifa, 'detalle', q.detalle,
               'monto', case when v_ve then coalesce(q.monto, 0) end,
               'monto_trabajos', case when v_ve then coalesce(q.monto_trabajos, 0) end,
               'ajustes', case when v_ve then coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo,
                                                                                            'creado_en', aj.creado_en) order by aj.creado_en)
                                                          from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id), '[]'::jsonb) end,
               'total', case when v_ve then coalesce(q.monto, 0) + coalesce((select sum(monto_bs) from public.ajustes_estiba aj
                                                                             where aj.semana = p_semana and aj.cuadrilla_id = q.id), 0) end
             ) order by q.nombre)
        from porcua q
       where q.camiones > 0 or exists (select 1 from public.ajustes_estiba aj where aj.semana = p_semana and aj.cuadrilla_id = q.id)), '[]'::jsonb),
    'sin_cuadrilla', coalesce((
      select jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades, 'trabajos', coalesce(p.trabajos, '[]'::jsonb),
                                          'monto', case when v_ve and not p.sin_tarifa then p.base + p.extra end) order by p.fin_carga)
        from porcam p where p.cua is null), '[]'::jsonb)
  ) into v;
  return v;
end $function$;

CREATE OR REPLACE FUNCTION public.cerrar_estiba(p_semana date, p_cuadrilla uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  c public.cuadrillas;
  v jsonb;
  x jsonb;
  v_id uuid;
  v_dif numeric := 0;
  v_ant numeric := 0;
  v_saldo numeric := 0;
  v_neto numeric;
  p record;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador cierran la semana.' using errcode = '42501';
  end if;
  if p_semana is null or extract(isodow from p_semana) <> 1 then raise exception 'La semana empieza el lunes.'; end if;
  if p_semana + 7 > public.fecha_estiba(now()) then
    raise exception 'La semana todavía no terminó: se cierra desde el lunes siguiente.';
  end if;
  select * into c from public.cuadrillas where id = p_cuadrilla for update;
  if c.id is null then raise exception 'No existe esa cuadrilla.'; end if;
  -- C4: cuenta el tipo que tenía la cuadrilla esa semana (si cambió después, la semana no cambia).
  if public.tipo_cuadrilla_en(p_cuadrilla, p_semana + 6) = 'planta' then
    raise exception 'La cuadrilla de planta no cobra estiba: no se cierra.';
  end if;
  if exists (select 1 from public.liquidaciones_estiba where semana = p_semana and cuadrilla_id = p_cuadrilla) then
    raise exception 'Esa semana ya está cerrada para %.', c.nombre;
  end if;
  v := public.calcular_estiba(p_semana);
  -- C2: los camiones sin cuadrilla ya no traban esta cuadrilla. Si después se le asigna uno a ella,
  -- el bloqueo de asignaciones pide reabrir la semana.
  select e into x from jsonb_array_elements(v -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
  if x is not null and (x ->> 'sin_tarifa')::boolean then
    raise exception 'Falta la tarifa de alguna presentación o trabajo de esta semana: el administrador debe cargarla antes de cerrar.';
  end if;
  select coalesce(sum(monto), 0) into v_dif from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana);
  v_ant := public.anticipos_semana_estiba(p_semana, p_cuadrilla);
  v_saldo := public.saldo_pendiente_estiba(p_cuadrilla, p_semana);
  if x is null and v_dif = 0 and v_ant = 0 and v_saldo = 0 then
    raise exception '% no tiene camiones, ajustes, anticipos ni diferencias esa semana.', c.nombre;
  end if;
  -- P4: a pagar = carga + ajustes + diferencias + saldo en contra anterior − anticipos; si queda negativo,
  -- se paga 0 y el saldo en contra pasa a la semana siguiente.
  v_neto := coalesce((x ->> 'total')::numeric, 0) + v_dif + v_saldo - v_ant;

  insert into public.liquidaciones_estiba (semana, cuadrilla_id, camiones, unidades, base_bs, trabajos_bs, ajustes_bs, diferencias_bs, total_bs,
                                           anticipos_bs, saldo_anterior_bs, saldo_bs)
  values (p_semana, p_cuadrilla, coalesce((x ->> 'camiones')::integer, 0), coalesce(x -> 'unidades', '{}'::jsonb),
          coalesce((x ->> 'monto')::numeric, 0) - coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'monto_trabajos')::numeric, 0),
          coalesce((x ->> 'total')::numeric, 0) - coalesce((x ->> 'monto')::numeric, 0),
          v_dif, greatest(v_neto, 0), v_ant, v_saldo, least(v_neto, 0))
  returning id into v_id;
  update public.liquidaciones_estiba set saldo_llevado_a = v_id
   where cuadrilla_id = p_cuadrilla and saldo_bs < 0 and saldo_llevado_a is null and semana < p_semana;

  insert into public.lineas_estiba (liquidacion_id, semana, cuadrilla_id, asignacion_id, mision_id, mision, placa, fin_carga, compartido_con,
                                    unidades, trabajos, base_bs, trabajos_bs, monto_bs)
  select v_id, p_semana, p_cuadrilla, (d ->> 'asignacion_id')::uuid, (d ->> 'mision_id')::uuid, d ->> 'mision', d ->> 'placa',
         (d ->> 'fin_carga')::timestamptz, d ->> 'compartido_con', coalesce(d -> 'unidades', '{}'::jsonb), coalesce(d -> 'trabajos', '[]'::jsonb),
         coalesce((d ->> 'base')::numeric, 0), coalesce((d ->> 'monto_trabajos')::numeric, 0), coalesce((d ->> 'monto')::numeric, 0)
    from jsonb_array_elements(coalesce(x -> 'detalle', '[]'::jsonb)) d;

  for p in select * from public.diferencias_pendientes_estiba(p_cuadrilla, p_semana) loop
    insert into public.diferencias_estiba (liquidacion_id, linea_id, semana_origen, monto_bs, motivo)
    values (v_id, p.linea_id, p.semana_origen, p.monto,
            format('Cambio después del cierre: %s · %s (semana del %s)', coalesce(p.placa, 'camión'), coalesce(p.mision, ''), to_char(p.semana_origen, 'DD/MM')));
  end loop;
  update public.lineas_estiba set revisar = false where cuadrilla_id = p_cuadrilla and revisar and semana < p_semana;

  insert into public.historial_liquidacion_estiba (semana, cuadrilla_id, accion, total_bs)
  values (p_semana, p_cuadrilla, 'cerrada', greatest(v_neto, 0));
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.diferencias_pendientes_estiba(p_cuadrilla uuid, p_antes date)
 RETURNS TABLE(linea_id uuid, semana_origen date, asignacion_id uuid, placa text, mision text, monto numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare
  calc jsonb := '{}'::jsonb;
  r record;
  s text;
  m numeric;
begin
  for r in
    select l.id as l_id, l.semana as l_semana, l.asignacion_id as l_asig, l.placa as l_placa, l.mision as l_mision, l.monto_bs as l_monto,
           a.fin_carga as a_fin, a.etapa as a_etapa, a.tramo as a_tramo
      from public.lineas_estiba l left join public.asignaciones a on a.id = l.asignacion_id
     where l.cuadrilla_id = p_cuadrilla and l.revisar and l.semana < p_antes
     order by l.semana, l.fin_carga
  loop
    -- Lo mismo que monto_vivo_estiba, con el cálculo de cada semana guardado para las líneas siguientes.
    m := 0;
    if r.l_asig is not null and r.a_fin is not null and r.a_etapa <> 'cancelado' and coalesce(r.a_tramo, 1) = 1 then
      s := public.semana_estiba(r.a_fin)::text;
      if not calc ? s then calc := calc || jsonb_build_object(s, public.calcular_estiba(s::date, true)); end if;
      select (d ->> 'monto')::numeric into m
        from jsonb_array_elements(calc -> s -> 'cuadrillas') c, jsonb_array_elements(c -> 'detalle') d
       where (c ->> 'cuadrilla_id')::uuid = p_cuadrilla and (d ->> 'asignacion_id')::uuid = r.l_asig;
      m := coalesce(m, 0);
    end if;
    m := round(m - r.l_monto - coalesce((select sum(x.monto_bs) from public.diferencias_estiba x where x.linea_id = r.l_id), 0), 2);
    if m <> 0 then
      linea_id := r.l_id; semana_origen := r.l_semana; asignacion_id := r.l_asig; placa := r.l_placa; mision := r.l_mision; monto := m;
      return next;
    end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.diferencia_linea_estiba(p_linea uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select round(public.monto_vivo_estiba(l.asignacion_id, l.cuadrilla_id) - l.monto_bs
               - coalesce((select sum(d.monto_bs) from public.diferencias_estiba d where d.linea_id = l.id), 0), 2)
    from public.lineas_estiba l where l.id = p_linea
$function$;

CREATE OR REPLACE FUNCTION public.liquidacion_congelada_estiba(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  q public.liquidaciones_estiba;
  c public.cuadrillas;
  v_ve boolean := public.puede_dinero_estiba();
  r jsonb;
begin
  select * into q from public.liquidaciones_estiba where id = p_id;
  if q.id is null then return null; end if;
  select * into c from public.cuadrillas where id = q.cuadrilla_id;
  r := jsonb_build_object(
    'cuadrilla_id', q.cuadrilla_id, 'nombre', c.nombre, 'jefe', c.jefe, 'tipo', c.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
    'sin_tarifa', false, 'congelada', true, 'estado', q.estado,
    'cerrada_en', q.cerrada_en, 'cerrada_por', (select nombre from public.usuarios where id = q.cerrada_por),
    'aprobada_en', q.aprobada_en, 'aprobada_por', (select nombre from public.usuarios where id = q.aprobada_por),
    'pagada_en', q.pagada_en,
    'pagada_por', (select u.nombre from public.pagos_estiba p join public.usuarios u on u.id = p.pagada_por
                    where p.semana = q.semana and p.cuadrilla_id = q.cuadrilla_id and p.anulado_en is null),
    'puede_aprobar', q.estado = 'cerrada' and public.puede_aprobar_estiba() and auth.uid() is distinct from q.cerrada_por,
    'detalle', coalesce((select jsonb_agg(jsonb_build_object(
                 'asignacion_id', l.asignacion_id, 'mision_id', l.mision_id, 'mision', l.mision, 'placa', l.placa, 'fin_carga', l.fin_carga,
                 'unidades', l.unidades, 'compartido_con', l.compartido_con,
                 'trabajos', case when v_ve then l.trabajos
                                  else (select coalesce(jsonb_agg(t - 'monto'), '[]'::jsonb) from jsonb_array_elements(l.trabajos) t) end,
                 'base', case when v_ve then l.base_bs end, 'monto_trabajos', case when v_ve then l.trabajos_bs end,
                 'monto', case when v_ve then l.monto_bs end) order by l.fin_carga)
               from public.lineas_estiba l where l.liquidacion_id = q.id), '[]'::jsonb));
  if v_ve then
    r := r || jsonb_build_object(
      'monto', q.base_bs + q.trabajos_bs, 'monto_trabajos', q.trabajos_bs,
      'ajustes', coalesce((select jsonb_agg(jsonb_build_object('id', aj.id, 'monto', aj.monto_bs, 'motivo', aj.motivo, 'creado_en', aj.creado_en)
                                            order by aj.creado_en)
                             from public.ajustes_estiba aj where aj.semana = q.semana and aj.cuadrilla_id = q.cuadrilla_id), '[]'::jsonb),
      'diferencias', coalesce((select jsonb_agg(jsonb_build_object('semana_origen', d.semana_origen, 'placa', l.placa, 'mision', l.mision,
                                                                    'monto', d.monto_bs, 'motivo', d.motivo) order by d.semana_origen, l.fin_carga)
                                 from public.diferencias_estiba d join public.lineas_estiba l on l.id = d.linea_id
                                where d.liquidacion_id = q.id), '[]'::jsonb),
      'total', q.total_bs,
      -- Cambios después del cierre que todavía no pasaron a otra semana.
      'cambios_despues', coalesce((select sum(public.diferencia_linea_estiba(l.id)) from public.lineas_estiba l
                                    where l.liquidacion_id = q.id and l.revisar), 0));
  end if;
  return r;
end $function$;

CREATE OR REPLACE FUNCTION public.pendientes_estiba()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_ve boolean := public.puede_dinero_estiba();
  v_actual date := public.semana_estiba(now());
  v_desde timestamptz := now() - interval '120 days';
  v_lista jsonb := '[]'::jsonb;
  s date;
  v jsonb;
  sc jsonb;
  pc jsonb;
  pa jsonb;
  pp jsonb;
  v_aprobar jsonb := '[]'::jsonb;
  v_firmar jsonb := '[]'::jsonb;
begin
  if not (public.puede_cargar() or v_ve) then
    raise exception 'Sin permiso para ver la estiba.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where a.fin_carga is not null and a.fin_carga > v_desde and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado'
       and public.semana_estiba(a.fin_carga) < v_actual
    union
    select l.semana from public.liquidaciones_estiba l where v_ve and l.estado <> 'pagada' and l.semana < v_actual
    union
    select an.semana from public.anticipos_estiba an
     where v_ve and an.anulado_en is null and an.semana < v_actual and an.creado_en > v_desde
       and not exists (select 1 from public.liquidaciones_estiba l where l.semana = an.semana and l.cuadrilla_id = an.cuadrilla_id)
    order by 1
  loop
    select coalesce(jsonb_agg(jsonb_build_object('asignacion_id', a.id, 'placa', ve.placa, 'mision', m.codigo, 'fin_carga', a.fin_carga)
                              order by a.fin_carga), '[]'::jsonb)
      into sc
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos ve on ve.id = a.vehiculo_id
     where a.fin_carga >= (s::timestamp at time zone 'America/La_Paz') and a.fin_carga < ((s + 7)::timestamp at time zone 'America/La_Paz')
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.cuadrilla_id is null;
    pc := '[]'::jsonb; pa := '[]'::jsonb; pp := '[]'::jsonb;
    if v_ve then
      v := public.calcular_estiba(s, true);
      -- Sin cerrar: cuadrillas externas con camiones de esa semana, o con anticipos, sin liquidación ni pago anterior a P2.
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', c.id, 'nombre', c.nombre, 'camiones', x.camiones, 'monto', x.total)
                                order by c.nombre), '[]'::jsonb)
        into pc
        from public.cuadrillas c
        cross join lateral (
          select (e ->> 'camiones')::int as camiones, (e ->> 'total')::numeric as total
            from jsonb_array_elements(v -> 'cuadrillas') e
           where (e ->> 'cuadrilla_id')::uuid = c.id) x
       where public.tipo_cuadrilla_en(c.id, s + 6) <> 'planta'
         and (x.camiones > 0 or exists (select 1 from public.anticipos_estiba an where an.semana = s and an.cuadrilla_id = c.id and an.anulado_en is null))
         and not exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = c.id)
         and not exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = c.id and pg.anulado_en is null);
      select coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs,
                                                   'puede_aprobar', public.puede_aprobar_estiba() and auth.uid() is distinct from l.cerrada_por)
                                order by c.nombre) filter (where l.estado = 'cerrada'), '[]'::jsonb),
             coalesce(jsonb_agg(jsonb_build_object('cuadrilla_id', l.cuadrilla_id, 'nombre', c.nombre, 'monto', l.total_bs)
                                order by c.nombre) filter (where l.estado = 'aprobada'), '[]'::jsonb)
        into pa, pp
        from public.liquidaciones_estiba l join public.cuadrillas c on c.id = l.cuadrilla_id
       where l.semana = s and l.estado in ('cerrada', 'aprobada');
    end if;
    if jsonb_array_length(sc) + jsonb_array_length(pc) + jsonb_array_length(pa) + jsonb_array_length(pp) > 0 then
      v_lista := v_lista || jsonb_build_array(jsonb_build_object('semana', s, 'sin_cuadrilla', sc, 'por_cerrar', pc, 'por_aprobar', pa, 'por_pagar', pp));
    end if;
  end loop;
  if v_ve then
    select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                                 'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs,
                                                 'puede_aprobar', a.creado_por is distinct from auth.uid()) order by a.creado_en), '[]'::jsonb)
      into v_aprobar
      from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
     where a.anulado_en is null and a.por_aprobar and a.aprobado_en is null;
    select coalesce(jsonb_agg(x order by x ->> 'numero'), '[]'::jsonb) into v_firmar from (
      select jsonb_build_object('tipo', 'anticipo', 'id', a.id, 'numero', a.numero, 'semana', a.semana, 'cuadrilla_id', a.cuadrilla_id,
                                'nombre', coalesce(a.cuadrilla_nombre, c.nombre), 'monto', a.monto_bs) as x
        from public.anticipos_estiba a join public.cuadrillas c on c.id = a.cuadrilla_id
       where a.anulado_en is null and a.comprobante is null and (not a.por_aprobar or a.aprobado_en is not null)
      union all
      select jsonb_build_object('tipo', 'pago', 'id', p.id, 'numero', p.numero, 'semana', p.semana, 'cuadrilla_id', p.cuadrilla_id,
                                'nombre', coalesce(p.cuadrilla_nombre, c.nombre), 'monto', p.total_bs)
        from public.pagos_estiba p join public.cuadrillas c on c.id = p.cuadrilla_id
       where p.anulado_en is null and p.comprobante is null and p.numero is not null and p.total_bs > 0) z;
  end if;
  return jsonb_build_object('semanas', v_lista, 'anticipos_por_aprobar', case when v_ve then v_aprobar end,
                            'por_firmar', case when v_ve then v_firmar end);
end $function$;

CREATE OR REPLACE FUNCTION public.cuenta_cuadrilla_estiba(p_cuadrilla uuid, p_semanas integer DEFAULT 26)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_actual date := public.semana_estiba(now());
  v_desde date := public.semana_estiba(now()) - 7 * least(greatest(coalesce(p_semanas, 26), 1), 104);
  v_lista jsonb := '[]'::jsonb;
  s date;
  x jsonb;
  v_ant numeric;
begin
  if not public.puede_dinero_estiba() then
    raise exception 'Solo gerencia o el administrador ven la cuenta de la cuadrilla.' using errcode = '42501';
  end if;
  for s in
    select public.semana_estiba(a.fin_carga) from public.asignaciones a
     where p_cuadrilla in (a.cuadrilla_id, a.cuadrilla_relevo_id) and a.fin_carga is not null
       and coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and public.semana_estiba(a.fin_carga) >= v_desde
    union
    select an.semana from public.anticipos_estiba an
     where an.cuadrilla_id = p_cuadrilla and an.anulado_en is null and an.semana >= v_desde
    order by 1 desc
  loop
    continue when exists (select 1 from public.liquidaciones_estiba l where l.semana = s and l.cuadrilla_id = p_cuadrilla)
               or exists (select 1 from public.pagos_estiba pg where pg.semana = s and pg.cuadrilla_id = p_cuadrilla and pg.anulado_en is null);
    select e into x from jsonb_array_elements(public.calcular_estiba(s, true) -> 'cuadrillas') e where (e ->> 'cuadrilla_id')::uuid = p_cuadrilla;
    v_ant := public.anticipos_semana_estiba(s, p_cuadrilla);
    v_lista := v_lista || jsonb_build_array(jsonb_build_object(
      'semana', s, 'en_curso', s = v_actual, 'camiones', coalesce((x ->> 'camiones')::int, 0), 'unidades', coalesce(x -> 'unidades', '{}'::jsonb),
      'total', coalesce((x ->> 'total')::numeric, 0), 'anticipos', v_ant));
  end loop;
  return jsonb_build_object(
    'semanas_abiertas', v_lista,
    'saldo_en_contra', public.saldo_pendiente_estiba(p_cuadrilla, v_actual + 7),
    'diferencias', (select coalesce(sum(d.monto), 0) from public.diferencias_pendientes_estiba(p_cuadrilla, v_actual + 7) d));
end $function$;

CREATE OR REPLACE FUNCTION public.erp_estiba_liquidar(p_modalidad text, p_cargas jsonb, p_nota text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_cuadrillas uuid[];
  v_tercero uuid;
  v_total numeric;
  v_id uuid;
  v_n integer := jsonb_array_length(coalesce(p_cargas, '[]'));
begin
  if not public.erp_liquida_fletes() then raise exception 'No tiene permiso para liquidar estiba.'; end if;
  -- F6 (T18, A06): quien liquida el mismo camión a la vez espera aquí y después lo encuentra ya liquidado.
  perform 1 from public.asignaciones where id in (select (j ->> 'asignacion_id')::uuid from jsonb_array_elements(p_cargas) j) order by id for no key update;
  create temp table if not exists erp_tmp_cargas (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, fecha date, monto numeric) on commit drop;
  delete from erp_tmp_cargas;
  insert into erp_tmp_cargas
  select p.asignacion_id, p.cuadrilla_id, p.tercero_id, p.fecha, p.monto_bs from public.erp_estiba_pendientes() p
   where exists (select 1 from jsonb_array_elements(p_cargas) j
                  where (j ->> 'asignacion_id')::uuid = p.asignacion_id and (j ->> 'cuadrilla_id')::uuid = p.cuadrilla_id);
  if v_n = 0 or (select count(*) from erp_tmp_cargas) <> v_n then raise exception 'Alguna carga ya está liquidada o no tiene monto.'; end if;
  select array_agg(distinct cuadrilla_id), max(tercero_id::text)::uuid, sum(monto) into v_cuadrillas, v_tercero, v_total from erp_tmp_cargas;
  if cardinality(v_cuadrillas) <> 1 then raise exception 'Liquide las cargas de una sola cuadrilla.'; end if;
  if v_tercero is null then raise exception 'La cuadrilla no está ligada a un tercero; regístrela primero.'; end if;
  perform public.erp__exigir_documento(v_tercero);
  if p_modalidad = 'dia' and (select count(distinct fecha) from erp_tmp_cargas) <> 1 then
    raise exception 'La liquidación del día lleva cargas de un solo día.';
  end if;
  insert into public.erp_estiba (cuadrilla_id, tercero_id, modalidad, total, nota)
  values (v_cuadrillas[1], v_tercero, p_modalidad, v_total, nullif(btrim(p_nota), '')) returning id into v_id;
  insert into public.erp_estiba_cargas (liquidacion_id, asignacion_id, cuadrilla_id, monto)
  select v_id, asignacion_id, cuadrilla_id, monto from erp_tmp_cargas;
  return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.integridad_operaciones()
 RETURNS TABLE(regla text, modulo text, cruce text, gravedad text, titulo text, referencia text, detalle text, propuesta text, desde date, enlace text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select b.* from public.integridad_base() b
   where public.es_administrador() or public.tiene_perfil('gerencia')
   order by case b.gravedad when 'alta' then 0 else 1 end, b.modulo, b.regla, b.desde, b.referencia
$function$;

drop function public.erp_estiba_pendientes();
CREATE OR REPLACE FUNCTION public.erp_estiba_pendientes()
 RETURNS TABLE(asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select x.asignacion_id, x.cuadrilla_id, cu.tercero_id, cu.nombre, public.fecha_estiba(x.fin_carga), m.codigo, v.placa, x.monto
    from (
      select a.id as asignacion_id, q.cuadrilla_id, a.fin_carga, a.mision_id, a.vehiculo_id,
             round(public.monto_vivo_estiba(a.id, q.cuadrilla_id), 2) as monto
        from public.asignaciones a
        cross join lateral (select distinct c from unnest(array[a.cuadrilla_id, a.cuadrilla_relevo_id]) c where c is not null) q(cuadrilla_id)
       where a.fin_carga is not null and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1
    ) x
    join public.cuadrillas cu on cu.id = x.cuadrilla_id
    left join public.misiones m on m.id = x.mision_id
    left join public.vehiculos v on v.id = x.vehiculo_id
   where public.erp_liquida_fletes() and x.monto > 0
     and not exists (select 1 from public.erp_estiba_cargas ec join public.erp_estiba e on e.id = ec.liquidacion_id
                      where ec.asignacion_id = x.asignacion_id and ec.cuadrilla_id = x.cuadrilla_id and e.estado in ('registrada', 'aprobada'))
   order by 4, 5
$function$;

drop function public.erp_estiba_lista();
CREATE OR REPLACE FUNCTION public.erp_estiba_lista()
 RETURNS TABLE(id uuid, numero bigint, tercero_id uuid, cuadrilla text, modalidad text, cargas bigint, total numeric, estado text, registrado_por text, registrado_en timestamp with time zone, motivo text, nota text, puedo_aprobar boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select e.id, e.numero, e.tercero_id, cu.nombre, e.modalidad, (select count(*) from public.erp_estiba_cargas c where c.liquidacion_id = e.id),
         e.total, e.estado, u.nombre, e.registrado_en, e.motivo, e.nota,
         e.estado = 'registrada' and public.erp_puede_aprobar('estiba', e.total, e.registrado_por)
    from public.erp_estiba e join public.cuadrillas cu on cu.id = e.cuadrilla_id left join public.usuarios u on u.id = e.registrado_por
   where public.erp_liquida_fletes()
   order by e.numero desc
$function$;

revoke all on function public.erp_estiba_pendientes(), public.erp_estiba_lista() from public, anon;
grant execute on function public.erp_estiba_pendientes(), public.erp_estiba_lista() to authenticated;
drop function public.estiba__integridad();
drop function public.estiba_costos(date, date);
drop function public.vl_estiba_notas(uuid);
drop function public.estiba_opciones();
drop function public.estiba_trabajos_lista(date, date);
drop function public.erp_estiba_resumen();
drop function public.estiba_correccion_decidir(uuid, boolean, text);
drop function public.estiba_correccion_proponer(uuid, integer, text);
drop function public.estiba_trabajo_interno(jsonb);
drop function public.estiba_nota_registrar(uuid, jsonb);
drop function public.vl_cargar_estiba(uuid, jsonb, jsonb);
drop function public.estiba__registrar(uuid, jsonb, boolean);
drop function public.trg_estiba_trabajo_unidad();
drop function public.trg_estiba_valorar_labores();
drop function public.trg_estiba_ajuste_liquidado();
drop function public.trg_estiba_labor();
drop function public.estiba__trabajos(date, date);
drop function public.estiba__vivo(uuid, uuid, date);
drop function public.estiba__liquidacion_de(uuid, uuid);
drop function public.estiba__importe(text, uuid, numeric, numeric);
alter table public.lineas_estiba drop column origen_id, drop column origen;
drop index public.erp_estiba_cargas_ajuste_idx;
drop index public.erp_estiba_cargas_labor_idx;
drop index public.erp_estiba_cargas_sin_repetir;
alter table public.erp_estiba_cargas drop constraint erp_estiba_cargas_una, drop column tarifa, drop column cantidad, drop column ajuste_id, drop column labor_id,
  alter column asignacion_id set not null, add constraint erp_estiba_cargas_pkey primary key (liquidacion_id, asignacion_id, cuadrilla_id);
drop table public.estiba_correcciones;
drop table public.estiba_labores;
