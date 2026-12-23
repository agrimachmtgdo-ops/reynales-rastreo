-- F6 · Un viaje o una carga de estiba se liquida una sola vez, también si dos personas lo hacen al mismo tiempo.
-- Solo cambia el orden de espera: no toca liquidaciones, montos ni permisos.
CREATE OR REPLACE FUNCTION public.erp_flete_liquidar(p_modalidad text, p_asignaciones uuid[], p_nota text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_terceros uuid[];
  v_id uuid;
  v_total numeric;
begin
  if not public.erp_liquida_fletes() then raise exception 'No tiene permiso para liquidar fletes.'; end if;
  -- F6 (T18, A06): quien liquida el mismo camión a la vez espera aquí y después lo encuentra ya liquidado.
  perform 1 from public.asignaciones where id = any (p_asignaciones) order by id for no key update;
  create temp table if not exists erp_tmp_viajes (asignacion_id uuid, tercero_id uuid, monto numeric) on commit drop;
  delete from erp_tmp_viajes;
  insert into erp_tmp_viajes
  select p.asignacion_id, p.tercero_id, p.monto_bs from public.erp_fletes_pendientes() p where p.asignacion_id = any (p_asignaciones);
  if (select count(*) from erp_tmp_viajes) <> coalesce(cardinality(p_asignaciones), 0) or cardinality(p_asignaciones) = 0 then
    raise exception 'Algún viaje ya está liquidado, no está entregado o no tiene costo.';
  end if;
  select array_agg(distinct tercero_id), sum(monto) into v_terceros, v_total from erp_tmp_viajes;
  if cardinality(v_terceros) <> 1 or v_terceros[1] is null then
    raise exception 'Liquide los viajes de un solo transportista, y que esté ligado a un tercero.';
  end if;
  perform public.erp__exigir_documento(v_terceros[1]);
  if p_modalidad = 'viaje' and cardinality(p_asignaciones) <> 1 then raise exception 'Por viaje se liquida un viaje a la vez.'; end if;
  insert into public.erp_fletes (tercero_id, modalidad, total, nota) values (v_terceros[1], p_modalidad, v_total, nullif(btrim(p_nota), ''))
  returning id into v_id;
  insert into public.erp_flete_viajes (liquidacion_id, asignacion_id, monto) select v_id, asignacion_id, monto from erp_tmp_viajes;
  return v_id;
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
