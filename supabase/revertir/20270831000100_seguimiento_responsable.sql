-- Reversión de F7 + F8 · Seguimiento con responsable y canal. Quita el bloque F7, disparadores, funciones y columnas.
-- Las tareas ya reasignadas quedan con su responsable; el contacto_id elegido queda (columna anterior a F7).
set search_path = public, extensions;
do $$
declare
  v_src text := replace(pg_get_functiondef('public.guardar_cotizacion(uuid,jsonb,jsonb,jsonb)'::regprocedure), E'\r\n', E'\n');
  v_bloque text := E'  if p_datos ? ''seguimiento_canal'' or p_datos ? ''contacto_id'' then   -- F7\n'
            || E'    perform public.cotizacion_seguimiento_guardar(v_id, p_datos);\n'
            || E'  end if;\n';
begin
  if position('F7' in v_src) > 0 then
    if position(v_bloque in v_src) = 0 then raise exception 'guardar_cotizacion cambió después de F7: revise la reversión.'; end if;
    execute replace(v_src, v_bloque, '');
  end if;
end $$;
drop trigger if exists tareas_seguimiento_responsable on public.cotizaciones;
drop trigger if exists cotizacion_seguimiento_heredar on public.cotizaciones;
drop function if exists public.tarea_seguimiento_responsable();
drop function if exists public.cotizacion_seguimiento_heredar();
drop function if exists public.cotizacion_seguimiento_guardar(uuid, jsonb);
drop function if exists public.cotizacion_seguimiento_campos(uuid, jsonb);
alter table public.cotizaciones drop column if exists seguimiento_responsable, drop column if exists seguimiento_canal;
