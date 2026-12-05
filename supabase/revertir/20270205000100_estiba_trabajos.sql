-- Reversión de 20270205000100_estiba_trabajos.sql (P1b: tarifas con fecha y trabajos adicionales).
-- Vuelve calcular_estiba y fijar_tarifa_estiba como estaban (relevo y D2) y quita las tablas nuevas.
-- Se detiene si ya hay trabajos registrados en camiones (para no perderlos sin aviso).
-- Ojo: tarifas_estiba conserva la tarifa vigente hoy; las tarifas con fecha futura y el historial se pierden.
set search_path = public, extensions;
do $$
begin
  if exists (select 1 from public.trabajos_camion) then
    raise exception 'Hay trabajos adicionales registrados en camiones: bórrelos a propósito (delete from public.trabajos_camion) antes de revertir.';
  end if;
end $$;

drop function if exists public.guardar_trabajos_camion(uuid, jsonb);
drop function if exists public.guardar_trabajo_estiba(uuid, text, text, boolean);
drop function if exists public.quitar_tarifa_estiba(uuid);
drop function if exists public.fijar_tarifa_estiba_desde(text, uuid, numeric, date);
drop function if exists public.tarifas_estiba_en(date);
drop function if exists public.ultimo_dia_pagado_estiba();
drop function if exists public.refrescar_tarifa_actual(text);

create or replace function public.fijar_tarifa_estiba(p_presentacion text, p_monto numeric)
returns void language plpgsql security definer
set search_path = public as $$
begin
  if not public.es_administrador() then
    raise exception 'Solo el administrador carga las tarifas de estiba.' using errcode = '42501';
  end if;
  if p_presentacion is null or p_presentacion not in ('saco_50', 'saco_40', 'big_bag_1200', 'granel') then
    raise exception 'Presentación no válida.';
  end if;
  if p_monto is null then
    delete from public.tarifas_estiba where presentacion = p_presentacion;
    return;
  end if;
  if p_monto < 0 or p_monto > 10000 then raise exception 'La tarifa va de 0 a 10.000 Bs.'; end if;
  insert into public.tarifas_estiba (presentacion, monto_bs, actualizado_por, actualizado_en)
  values (p_presentacion, round(p_monto, 2), auth.uid(), now())
  on conflict (presentacion) do update set monto_bs = excluded.monto_bs, actualizado_por = auth.uid(), actualizado_en = now();
end $$;

create or replace function public.calcular_estiba(p_semana date)
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  v_ve boolean := public.puede_ver_costos();
  v_ini timestamptz := (p_semana::timestamp at time zone 'America/La_Paz');
  v_fin timestamptz := ((p_semana + 7)::timestamp at time zone 'America/La_Paz');
  v jsonb;
begin
  with cam as (
    select a.id, a.cuadrilla_id, a.cuadrilla_relevo_id, a.fin_carga, v.placa, m.id as mision_id, m.codigo as mision
      from public.asignaciones a
      join public.misiones m on m.id = a.mision_id
      left join public.vehiculos v on v.id = a.vehiculo_id
     where coalesce(a.tramo, 1) = 1 and a.etapa <> 'cancelado' and a.fin_carga >= v_ini and a.fin_carga < v_fin
  ),
  partes as (
    select cam.id, cam.cuadrilla_id as cua, cam.cuadrilla_relevo_id as otra, cam.fin_carga, cam.placa, cam.mision_id, cam.mision from cam
    union all
    select cam.id, cam.cuadrilla_relevo_id, cam.cuadrilla_id, cam.fin_carga, cam.placa, cam.mision_id, cam.mision
      from cam where cam.cuadrilla_relevo_id is not null
  ),
  u as (
    select cam.id, x.cuadrilla_id as cua, x.presentacion, x.cantidad from cam cross join lateral public.reparto_estiba(cam.id) x
  ),
  porcam as (
    select p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision,
           coalesce(jsonb_object_agg(u.presentacion, u.cantidad) filter (where u.presentacion is not null), '{}'::jsonb) as unidades,
           sum(u.cantidad * case when cq.tipo = 'planta' then 0 else t.monto_bs end) as monto,
           bool_or(u.cantidad > 0 and t.monto_bs is null and coalesce(cq.tipo, 'externa') <> 'planta') as sin_tarifa
      from partes p
      left join u on u.id = p.id and u.cua is not distinct from p.cua
      left join public.tarifas_estiba t on t.presentacion = u.presentacion
      left join public.cuadrillas cq on cq.id = p.cua
     group by p.id, p.cua, p.otra, p.fin_carga, p.placa, p.mision_id, p.mision
  ),
  porcua as (
    select c.id, c.nombre, c.jefe, c.tipo,
           count(p.id) as camiones,
           coalesce((select jsonb_object_agg(k, s) from (
              select x.key as k, sum(x.value::numeric) as s from porcam p2, jsonb_each_text(p2.unidades) x
               where p2.cua = c.id group by x.key) z), '{}'::jsonb) as unidades,
           sum(p.monto) as monto,
           coalesce(bool_or(p.sin_tarifa), false) as sin_tarifa,
           coalesce(jsonb_agg(jsonb_build_object('asignacion_id', p.id, 'mision_id', p.mision_id, 'mision', p.mision, 'placa', p.placa,
                                                 'fin_carga', p.fin_carga, 'unidades', p.unidades,
                                                 'compartido_con', (select nombre from public.cuadrillas o where o.id = p.otra),
                                                 'monto', case when v_ve then p.monto end) order by p.fin_carga)
                    filter (where p.id is not null), '[]'::jsonb) as detalle
      from public.cuadrillas c left join porcam p on p.cua = c.id
     group by c.id, c.nombre, c.jefe, c.tipo
  )
  select jsonb_build_object(
    'semana', p_semana,
    've_montos', v_ve,
    'tarifas', case when v_ve then coalesce((select jsonb_object_agg(presentacion, monto_bs) from public.tarifas_estiba), '{}'::jsonb) end,
    'obligatoria', public.estiba_cuadrilla_obligatoria(),
    'cuadrillas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'cuadrilla_id', q.id, 'nombre', q.nombre, 'jefe', q.jefe, 'tipo', q.tipo, 'camiones', q.camiones, 'unidades', q.unidades,
               'sin_tarifa', q.sin_tarifa, 'detalle', q.detalle,
               'monto', case when v_ve then coalesce(q.monto, 0) end,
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
                                          'fin_carga', p.fin_carga, 'unidades', p.unidades) order by p.fin_carga)
        from porcam p where p.cua is null), '[]'::jsonb)
  ) into v;
  return v;
end $$;

drop function if exists public.tarifa_estiba_en(text, uuid, date);
drop function if exists public.fecha_estiba(timestamptz);
drop table if exists public.trabajos_camion;
drop table if exists public.tarifas_estiba_vigencia;
drop table if exists public.trabajos_estiba;
