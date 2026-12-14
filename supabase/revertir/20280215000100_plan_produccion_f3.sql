-- Revierte 20280215000100_plan_produccion_f3 (Plan de producción · Fase 3). Se detiene si ya hay arribos cargados,
-- líneas con materia prima o productos con plan nivelado o lote mínimo, para no perder información.
do $$
begin
  if exists (select 1 from public.arribos_mp_programados) then
    raise exception 'Hay arribos de materia prima cargados: revise antes de revertir.';
  end if;
  if exists (select 1 from public.lineas_planta where materia_prima_id is not null or rendimiento_plan_pct is not null or rechazo_pct is not null) then
    raise exception 'Hay líneas con materia prima o rendimiento para planificar: quítelos antes de revertir.';
  end if;
  if exists (select 1 from public.productos where plan_nivelado or lote_minimo_kg is not null) then
    raise exception 'Hay productos con plan nivelado o lote mínimo: quítelos antes de revertir.';
  end if;
end $$;

-- Vuelve la versión de la fase 2.
create or replace function public.datos_plan_produccion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  -- Día de planta: empieza a las 03:00 de La Paz (el turno de la noche sigue siendo del día en que empezó).
  hoy date := public.dia_planta(now());
begin
  if not public.lee_planta() then
    raise exception 'Sin permiso.' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'hoy', hoy,
    'productos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'nombre', p.nombre, 'producto_base_id', p.producto_base_id, 'activo', p.activo, 'se_planifica', p.se_planifica,
        'capacidad_kg_dia', p.capacidad_kg_dia, 'dias_liberacion', p.dias_liberacion, 'stock_seguridad_kg', p.stock_seguridad_kg) order by p.nombre), '[]')
      from public.productos p),
    'lineas', (with med as (select * from public.capacidad_medida_lineas())
      select coalesce(jsonb_agg(jsonb_build_object(
        'linea_id', l.id, 'linea', l.nombre, 'producto_id', l.producto_id,
        'horas_dia', h.horas,
        'nominal_kg_dia', case when l.capacidad_kg_h is not null and h.horas > 0
                               then round(l.capacidad_kg_h * coalesce(l.factor_capacidad, 1) * h.horas) end,
        'medida_kg_dia', case when m.medida and m.kg_h_medido > 0 and h.horas > 0 then round(m.kg_h_medido * h.horas) end) order by l.orden, l.nombre), '[]')
      from public.lineas_planta l
      cross join lateral (select coalesce(sum(public.turno_minutos(t.hora_inicio, t.hora_fin)), 0)::numeric / 60 as horas
                            from public.turnos_de_linea(l.id) t) h0
      cross join lateral (select least(h0.horas, 24) as horas) h
      left join med m on m.linea_id = l.id
      where l.activo and l.producto_id is not null),
    'existencias', (select coalesce(jsonb_agg(jsonb_build_object(
        'producto_id', x.producto_id, 'estado', x.estado, 'fecha_produccion', x.fecha_produccion, 'kg', x.kg)), '[]')
      from (select producto_id, estado, fecha_produccion, sum(saldo_kg) as kg
              from public.lotes_producidos
             where clase = 'terminado' and saldo_kg > 0 and estado in ('liberado', 'en_produccion', 'en_analisis')
               and (vence is null or vence >= hoy)
             group by 1, 2, 3) x),
    'demanda', (with env as (
        select pe.producto_id, e.fecha_carga_planificada as fecha,
               case when e.fecha_carga_planificada is null then coalesce(e.entrega_vigente, pe.entrega_hasta) end as hasta,
               e.toneladas * 1000 as kg_envio,
               public.tolerancia_pedido(pe.id) as tol,
               (select coalesce(sum(a.kg_lotes), 0) from public.misiones m join public.asignaciones a on a.mision_id = m.id
                 where m.envio_id = e.id and m.etapa <> 'cancelado' and a.etapa <> 'cancelado' and coalesce(a.tramo, 1) = 1) as cargado
          from public.programa_envios e join public.pedidos pe on pe.id = e.pedido_id
         where e.estado in ('planificado', 'pendiente', 'en_curso') and pe.estado not in ('borrador', 'cancelado')
           and pe.producto_id is not null
      ), sin_programar as (
        select pe.producto_id, null::date as fecha, pe.entrega_hasta as hasta,
               pe.toneladas * 1000 - coalesce((select sum(e.toneladas) from public.programa_envios e
                                                where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) * 1000 as kg,
               public.tolerancia_pedido(pe.id) as tol, pe.toneladas * 1000 as total
          from public.pedidos pe
         where pe.estado in ('confirmado', 'en_ejecucion') and pe.producto_id is not null
      ), filas as (
        select producto_id, fecha, hasta, 'envio' as origen,
               case when cargado >= kg_envio * (1 - tol) then 0 else greatest(kg_envio - cargado, 0) end as kg
          from env
        union all
        select producto_id, fecha, hasta, 'pedido', kg from sin_programar where kg > total * tol
      )
      select coalesce(jsonb_agg(jsonb_build_object('producto_id', producto_id, 'fecha', fecha, 'hasta', hasta, 'origen', origen, 'kg', kg)
                                order by fecha nulls last, hasta), '[]')
        from (select producto_id, fecha, hasta, origen, sum(kg) as kg from filas where kg > 0 group by 1, 2, 3, 4) f),
    'paradas', (select coalesce(jsonb_agg(jsonb_build_object('id', pp.id, 'fecha', pp.fecha, 'motivo', pp.motivo, 'linea_id', pp.linea_id,
        'linea', l.nombre, 'horas', pp.horas, 'creado_por', u.nombre) order by pp.fecha, l.nombre nulls first), '[]')
      from public.paradas_planta pp left join public.lineas_planta l on l.id = pp.linea_id left join public.usuarios u on u.id = pp.creado_por
      where pp.fecha >= hoy),
    'plan', (select jsonb_build_object('id', pl.id, 'version', pl.version, 'aprobado_en', pl.aprobado_en, 'aprobado_por', u.nombre, 'nota', pl.nota,
        'congelado_hasta', hoy + 3,
        'dias', (select coalesce(jsonb_agg(jsonb_build_object('fecha', d.fecha, 'linea_id', d.linea_id, 'producto_id', d.producto_id, 'kg', d.kg,
                   'congelado', d.fecha <= hoy + 3) order by d.fecha, d.linea_id), '[]')
                   from public.plan_dias_vigentes(hoy - 1, hoy + 70) d))
      from public.planes_produccion pl left join public.usuarios u on u.id = pl.aprobado_por
      where pl.estado = 'vigente'));
end $$;

create or replace function public.trg_productos_plan_historial()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  if (new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg)
     is distinct from (old.se_planifica, old.capacidad_kg_dia, old.dias_liberacion, old.stock_seguridad_kg) then
    insert into public.productos_plan_historial (producto_id, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg, antes, motivo, cambiado_por)
    values (new.id, new.se_planifica, new.capacidad_kg_dia, new.dias_liberacion, new.stock_seguridad_kg,
            jsonb_build_object('se_planifica', old.se_planifica, 'capacidad_kg_dia', old.capacidad_kg_dia,
                               'dias_liberacion', old.dias_liberacion, 'stock_seguridad_kg', old.stock_seguridad_kg),
            nullif(current_setting('reynales.motivo_plan', true), ''), auth.uid());
  end if;
  return new;
end $$;

drop function public.guardar_modo_plan(uuid, boolean, numeric, text);
drop function public.guardar_materia_prima_linea(uuid, uuid, numeric, numeric, uuid);
alter table public.productos_plan_historial drop column plan_nivelado, drop column lote_minimo_kg;
alter table public.productos drop column plan_nivelado, drop column lote_minimo_kg;
alter table public.lineas_planta
  drop constraint lineas_planta_rechazo_y_rendimiento,
  drop constraint lineas_planta_rechazo_otra_linea,
  drop column rechazo_a_linea_id, drop column rechazo_pct, drop column rendimiento_plan_pct, drop column materia_prima_id;
drop table public.arribos_mp_programados;
