-- Revierte 20280816000100: Portería deja de avisar por Calidad y la lista vuelve a mostrar solo los camiones en «programado».
-- Conserva los avisos ya guardados en salida_porteria_datos.
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
do $do$
declare
  v_lista text := replace(pg_get_functiondef('public.porteria_camiones(text)'::regprocedure), chr(13), '');
  v_salida text := replace(pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure), chr(13), '');
  c_viaje constant text := '(b.salida_porteria is null and b.etapa not in (''programado'', ''cancelado'') and coalesce(public.porteria__viaje_desde(b.id) > now() - interval ''3 days'', b.etapa <> ''entregado''))';
  c text[]; v text; n integer;
begin
  v_salida := replace(v_salida, 'salida_porteria_datos = nullif(case when v_calidad', 'salida_porteria_datos = case when v_calidad');
  v_salida := replace(v_salida, 'where m.id = a.mision_id) else ''{}'' end, ''{}''::jsonb)', 'where m.id = a.mision_id) else ''{}'' end');
  foreach c slice 1 in array array[
    ['lista', 'or b.llegada_fabrica > now() - interval ''3 days'')', 'or b.llegada_fabrica > now() - interval ''3 days'' or ' || c_viaje || ')'],
    ['lista', '           a.etapa' || chr(10), '           a.etapa, coalesce(a.fin_carga, a.liberado_en) as cerrada_en' || chr(10)],
    ['lista', 'and (b.llegada_fabrica is not null', 'and (b.llegada_fabrica is not null or b.cerrada_en > now() - interval ''15 days'''],
    ['lista', 'or (b.salida_porteria at time zone', 'or ' || c_viaje || chr(10) || '             or (b.salida_porteria at time zone'],
    ['lista', '   limit 100;', '   limit 200;'],
    ['salida', '  v_faltan text[];', '  v_faltan text[];' || chr(10) || '  v_calidad text[];'],
    ['salida', '  v_faltan := public.porteria__pendientes(a.id);', '  v_faltan := public.porteria__pendientes(a.id);' || chr(10) || '  v_calidad := public.porteria__avisos_calidad(a.id);'],
    ['salida', '         salida_porteria_datos = case when not v_lista then (', '         salida_porteria_datos = case when v_calidad <> ''{}'' then jsonb_build_object(''calidad'', to_jsonb(v_calidad)) else ''{}'' end || case when not v_lista then ('],
    ['salida', 'where m.id = a.mision_id) end', 'where m.id = a.mision_id) else ''{}'' end']
  ] loop
    v := case c[1] when 'lista' then v_lista else v_salida end;
    n := (length(v) - length(replace(v, c[3], ''))) / length(c[3]);
    if n <> 1 then raise exception 'Portería: la función de % no tiene el texto esperado (% veces): %', c[1], n, c[3]; end if;
    if c[1] = 'lista' then v_lista := replace(v_lista, c[3], c[2]); else v_salida := replace(v_salida, c[3], c[2]); end if;
  end loop;
  execute v_lista; execute v_salida;
end $do$;
drop function public.porteria_avisos(uuid[]);
drop function public.porteria__viaje_desde(uuid);
drop function public.porteria__avisos_calidad(uuid);
comment on column public.asignaciones.salida_porteria_datos is 'Placa, conductor y pedido tal como estaban en una salida irregular: no cambian si después se corrige la misión.';
commit;
