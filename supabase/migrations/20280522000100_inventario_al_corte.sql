-- Reporte de conciliación de inventario con corte por fecha y hora (Gerencia, 23-dic). Solo lectura: no cambia ningún dato.
-- El saldo al corte es la suma de los movimientos registrados hasta esa hora. No usa los conteos semanales.
create function public.inventario_al_corte(p_corte timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_lotes jsonb; v_turnos jsonb;
begin
  if not (public.opera_planta() or public.ve_balance_planta()) then
    raise exception 'El inventario al corte lo ven planta, producción, gerencia y el administrador.' using errcode = '42501';
  end if;
  if p_corte is null or p_corte > now() + interval '1 minute' then raise exception 'Elija una fecha y hora que ya pasó.'; end if;

  with mov as (
    select m.lote_id, m.kg, m.unidades, m.tipo, m.creado_en, coalesce(e.asiento_estimado, false) as automatico,
           coalesce(e.asiento_estimado, false) or coalesce(e.estimada, false) as estimado,
           t.id is not null and (t.estado = 'cerrado' or (t.estado = 'aprobado' and t.aprobado_en > p_corte)) as sin_aprobar
      from public.movimientos_lote m
      left join public.eventos_turno e on e.id = m.evento_turno_id
      left join public.turnos_planta t on t.id = e.turno_id
     where m.creado_en <= p_corte),
  g as (
    select lote_id, sum(kg) as saldo, sum(unidades) as unidades,
           (array_agg(jsonb_build_object('fecha', creado_en, 'tipo', tipo) order by creado_en desc))[1] as ultimo,
           -coalesce(sum(kg) filter (where tipo in ('consumo', 'anulacion_consumo') and automatico), 0) as consumo_auto,
           -coalesce(sum(kg) filter (where tipo in ('consumo', 'anulacion_consumo') and not automatico), 0) as consumo_manual,
           coalesce(sum(kg) filter (where tipo in ('produccion', 'anulacion_envasado') and estimado), 0) as ingreso_estimado,
           count(*) filter (where sin_aprobar and tipo not like 'anulacion%') as por_regularizar,
           coalesce(sum(kg) filter (where sin_aprobar), 0) as por_regularizar_kg
      from mov group by lote_id)
  select coalesce(jsonb_agg(jsonb_build_object(
           'silo', s.codigo, 'nave', l.nave, 'producto', p.nombre, 'clase', l.clase, 'presentacion', l.presentacion, 'lote', l.codigo,
           'estado', l.estado, 'saldo_kg', round(g.saldo, 1), 'unidades', case when l.presentacion <> 'granel' then g.unidades end,
           'ultimo_en', g.ultimo -> 'fecha', 'ultimo_tipo', g.ultimo -> 'tipo',
           'consumo_auto_kg', round(g.consumo_auto, 1), 'consumo_manual_kg', round(g.consumo_manual, 1), 'ingreso_estimado_kg', round(g.ingreso_estimado, 1),
           'por_regularizar', g.por_regularizar, 'por_regularizar_kg', round(g.por_regularizar_kg, 1))
         order by s.codigo nulls last, p.nombre, l.fecha_produccion, l.codigo), '[]')
    into v_lotes
    from g join public.lotes_producidos l on l.id = g.lote_id
    join public.productos p on p.id = l.producto_id
    left join public.silos s on s.id = l.silo_id
   where round(g.saldo, 1) <> 0 or g.por_regularizar > 0;

  -- Turnos cerrados sin aprobar al corte: lo que todavía puede corregirse, su faltante y su HIS-EXT por declarar.
  select coalesce(jsonb_agg(jsonb_build_object('fecha', t.fecha, 'linea', li.nombre, 'turno', tp.nombre, 'cerrado_en', t.cerrado_en,
           'consumo_auto_kg', x.auto, 'consumo_manual_kg', x.manual, 'faltante_kg', x.faltante, 'his_ext_pendiente_kg', x.pend) order by t.fecha, li.nombre, t.abierto_en), '[]')
    into v_turnos
    from public.turnos_planta t
    join public.lineas_planta li on li.id = t.linea_id
    left join public.turnos_plantilla tp on tp.id = t.turno_id
    cross join lateral (select coalesce(sum(e.kg) filter (where e.tipo = 'consumo' and e.asiento_estimado), 0) as auto,
                               coalesce(sum(e.kg) filter (where e.tipo = 'consumo' and not e.asiento_estimado), 0) as manual,
                               coalesce(sum((e.detalle -> 0 ->> 'faltante_kg')::numeric) filter (where e.tipo = 'llenado' and e.asiento_estimado), 0) as faltante,
                               coalesce(sum((e.detalle -> 0 ->> 'his_ext_pendiente_kg')::numeric) filter (where e.tipo = 'llenado' and e.asiento_estimado), 0) as pend
                          from public.eventos_turno e
                         where e.turno_id = t.id and e.registrado_en <= p_corte and (e.anulado_en is null or e.anulado_en > p_corte)) x
   where t.cerrado_en <= p_corte and (t.estado = 'cerrado' or t.aprobado_en > p_corte);
  return jsonb_build_object('corte', p_corte, 'lotes', v_lotes, 'turnos', v_turnos);
end $$;
revoke all on function public.inventario_al_corte(timestamptz) from public, anon;
grant execute on function public.inventario_al_corte(timestamptz) to authenticated;
