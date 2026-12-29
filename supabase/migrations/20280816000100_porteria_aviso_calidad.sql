-- Portería y despacho · Aviso de Calidad sin bloqueo, y camiones que no se pierden de la lista (casos C02, T09, A18).
-- Antes: con «Calidad obligatoria» apagada, un camión de misión con un lote en análisis se veía «PUEDE SALIR» sin ninguna advertencia:
--    porteria__pendientes solo trae a Calidad cuando el control está encendido, y el aviso quedaba escrito después de la salida.
--    Además, si el chofer pulsaba «Iniciar viaje» dentro de la planta, el camión pasaba a «cargado» y desaparecía de Portería sin marca de puerta,
--    y uno con la carga cerrada y sin llegada anotada desaparecía a los tres días.
-- Ahora: Portería recibe el aviso antes de dar salida, la salida guarda ese aviso en salida_porteria_datos, y el camión sigue en la lista hasta que se marque la puerta.
-- No enciende ningún control, no impide ni autoriza salidas, y no cambia datos anteriores.
-- Reversión: supabase/revertir/20280816000100_porteria_aviso_calidad.sql

-- Lotes que Calidad objeta en este momento en un camión de misión. No depende del interruptor: es solo información.
create function public.porteria__avisos_calidad(p_asignacion uuid) returns text[]
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(array_agg('lote ' || o.codigo || ' ' || case o.causa when 'sin lote de inventario' then 'no está en inventario' else replace(o.causa, '_', ' ') end order by o.codigo), '{}')
    from public.exi__salida_observada(p_asignacion, null) o where o.codigo is not null
$$;

-- Primera señal de que el viaje empezó, sin contar la que produce la propia marca de la puerta.
create function public.porteria__viaje_desde(p_asignacion uuid) returns timestamptz
language sql stable security definer set search_path = public, pg_temp as $$
  select min(e.ocurrido_en) from public.eventos e
   where e.asignacion_id = p_asignacion and e.tipo = 'cambio_etapa'
     and e.etapa_nueva in ('cargado', 'en_ruta', 'en_frontera', 'cruzo_frontera', 'entregado')
     and e.detalle ->> 'motivo' is distinct from 'salida_porteria'
$$;
revoke execute on function public.porteria__avisos_calidad(uuid), public.porteria__viaje_desde(uuid) from public, anon, authenticated;

-- Avisos de cada camión, y sus tres registros por separado: carga cerrada, puerta (viene en porteria_camiones) y señal de viaje.
-- Si ya salió, calidad es lo que se avisó al salir, no el estado de hoy.
create function public.porteria_avisos(p_ids uuid[])
returns table (asignacion_id uuid, calidad text[], carga timestamptz, puerta timestamptz, viaje timestamptz, viaje_sin_puerta boolean)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not (public.usa_porteria() or public.es_personal()) then raise exception 'Esta consulta es de portería y del personal del panel.' using errcode = '42501'; end if;
  return query
  select a.id,
         case when a.salida_porteria is not null then coalesce((select array_agg(x) from jsonb_array_elements_text(a.salida_porteria_datos -> 'calidad') x), '{}')
              when a.etapa in ('programado', 'cargado') then public.porteria__avisos_calidad(a.id) else '{}' end,
         a.fin_carga, a.salida_porteria, public.porteria__viaje_desde(a.id), a.salida_porteria is null and a.etapa not in ('programado', 'cancelado')
    from public.asignaciones a where a.id = any (p_ids[1:200]) and coalesce(a.tramo, 1) = 1;
end $$;
revoke execute on function public.porteria_avisos(uuid[]) from public, anon;
grant execute on function public.porteria_avisos(uuid[]) to authenticated;

comment on column public.asignaciones.salida_porteria_datos is 'Placa, conductor y pedido tal como estaban en una salida irregular: no cambian si después se corrige la misión. En «calidad», los lotes que Calidad no había liberado al salir, aunque la salida fuera autorizada.';

do $do$
declare
  v_lista text := replace(pg_get_functiondef('public.porteria_camiones(text)'::regprocedure), chr(13), '');
  v_salida text := replace(pg_get_functiondef('public.porteria_marcar_salida(uuid, text)'::regprocedure), chr(13), '');
  c_viaje constant text := '(b.salida_porteria is null and b.etapa not in (''programado'', ''cancelado'') and coalesce(public.porteria__viaje_desde(b.id) > now() - interval ''3 days'', b.etapa <> ''entregado''))';
  c text[]; v text; n integer;
begin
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
    n := (length(v) - length(replace(v, c[2], ''))) / length(c[2]);
    if n <> 1 then raise exception 'Portería: la función de % no tiene el texto esperado (% veces): %', c[1], n, c[2]; end if;
    if c[1] = 'lista' then v_lista := replace(v_lista, c[2], c[3]); else v_salida := replace(v_salida, c[2], c[3]); end if;
  end loop;
  -- Sin aviso ni irregularidad, el dato sigue vacío como antes.
  v_salida := replace(v_salida, 'salida_porteria_datos = case when v_calidad', 'salida_porteria_datos = nullif(case when v_calidad');
  v_salida := replace(v_salida, 'where m.id = a.mision_id) else ''{}'' end', 'where m.id = a.mision_id) else ''{}'' end, ''{}''::jsonb)');
  execute v_lista; execute v_salida;
end $do$;
