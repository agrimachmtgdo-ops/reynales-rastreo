-- Revierte 20280214000100_plan_produccion_f2 (Plan de producción · Fase 2). Se detiene si ya hay un plan aprobado,
-- paradas por línea u horas, o cambios en el historial de parámetros, para no perder información.
do $$
begin
  if exists (select 1 from public.planes_produccion) then
    raise exception 'Ya hay planes aprobados: revise antes de revertir.';
  end if;
  if exists (select 1 from public.paradas_planta where linea_id is not null or horas is not null) then
    raise exception 'Hay paradas por línea o por horas: quítelas antes de revertir.';
  end if;
  if exists (select 1 from public.productos_plan_historial) then
    raise exception 'Hay cambios en el historial de parámetros del plan: revise antes de revertir.';
  end if;
end $$;

-- Vuelve la versión de la fase 1.
create or replace function public.datos_plan_produccion()
returns jsonb language plpgsql stable security definer
set search_path = public as $$
declare
  hoy date := (now() at time zone 'America/La_Paz')::date;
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
    'paradas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'fecha', fecha, 'motivo', motivo) order by fecha), '[]')
      from public.paradas_planta where fecha >= hoy));
end $$;

drop function if exists public.guardar_parametros_plan(uuid, numeric, integer, numeric, text);
drop trigger if exists productos_plan_historial on public.productos;
drop function if exists public.trg_productos_plan_historial();
drop table if exists public.productos_plan_historial;
drop policy if exists paradas_planta_crear on public.paradas_planta;
create policy paradas_planta_crear on public.paradas_planta for insert to authenticated
  with check (public.puede_registrar_lotes() or public.es_administrador());
drop index if exists public.paradas_planta_dia_linea;
alter table public.paradas_planta drop column if exists linea_id, drop column if exists horas;
alter table public.paradas_planta add constraint paradas_planta_fecha_key unique (fecha);
drop function if exists public.cumplimiento_plan(date, date);
drop function if exists public.cambiar_dia_plan(date, uuid, numeric, text);
drop function if exists public.aprobar_plan_produccion(jsonb, text);
drop function if exists public.plan_dias_vigentes(date, date);
drop table if exists public.plan_cambios;
drop table if exists public.plan_produccion_dias;
drop table if exists public.planes_produccion;
drop function if exists public.dia_planta(timestamptz);
