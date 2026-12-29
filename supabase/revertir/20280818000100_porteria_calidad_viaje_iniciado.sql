-- Revierte 20280818000100: lo que falta de Calidad vuelve a informarse solo en «programado».
begin;
set local lock_timeout = '15s'; -- Si alguien está usando las tablas, se detiene sin cambiar nada: repítala.
CREATE OR REPLACE FUNCTION public.porteria__pendientes(p_asignacion uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare j jsonb; v_calidad text[] := '{}';
begin
  if not exists (select 1 from public.asignaciones where id = p_asignacion and etapa = 'programado' and coalesce(tramo, 1) = 1) then return '{}'; end if;
  -- Calidad (F5) va aparte: no depende del control de crédito y peso, ni ninguna autorización comercial la resuelve.
  -- Sin carga cerrada ya falta eso; con ella cerrada, el producto tiene que estar apto ahora.
  if to_regprocedure('public.exi__salida_pendientes(uuid)') is not null
     and exists (select 1 from public.asignaciones where id = p_asignacion and (fin_carga is not null or liberado_en is not null)) then
    execute 'select public.exi__salida_pendientes($1)' into v_calidad using p_asignacion;
  end if;
  if not public.erp_control_despacho_activo() then return v_calidad; end if;
  j := public.erp__control(p_asignacion);
  return array_remove(array[
    case when (j ->> 'credito_requiere')::boolean and not (j ->> 'credito_autorizado')::boolean then 'Autorización de crédito' end,
    case when (j ->> 'peso_requiere')::boolean and not (j ->> 'peso_autorizado')::boolean then 'Diferencia de peso sin resolver' end], null) || v_calidad;
end $function$;
commit;
