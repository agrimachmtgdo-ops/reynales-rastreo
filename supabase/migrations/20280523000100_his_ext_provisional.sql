-- Turnos con HIS-EXT por declarar y silos cuyo saldo es provisional mientras tanto (Gerencia, 23-dic). Solo lectura.
create function public.his_ext_por_declarar() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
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
end $$;
revoke all on function public.his_ext_por_declarar() from public, anon;
grant execute on function public.his_ext_por_declarar() to authenticated;
