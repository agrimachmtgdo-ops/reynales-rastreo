-- Portería · Con «Calidad obligatoria» encendida, un camión «cargado» sin marca de puerta dice qué lote falta (T09).
-- Antes: si el chofer pulsaba «Iniciar viaje» dentro de la planta, porteria__pendientes no devolvía nada, Portería lo mostraba en verde,
--    exi__trg_salida rechazaba la salida y la pantalla no ofrecía escribir el motivo: el guardia no podía registrar que el camión salió.
-- Ahora: el faltante de Calidad también se informa en «cargado»; con motivo se registra como salida sin autorización, igual que en «programado».
-- No enciende ningún control: con «Calidad obligatoria» apagada no cambia nada. Crédito y peso siguen viéndose solo en «programado».
-- Reversión: supabase/revertir/20280818000100_porteria_calidad_viaje_iniciado.sql

CREATE OR REPLACE FUNCTION public.porteria__pendientes(p_asignacion uuid)
 RETURNS text[]
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare j jsonb; v_calidad text[] := '{}';
begin
  if not exists (select 1 from public.asignaciones where id = p_asignacion and etapa in ('programado', 'cargado') and coalesce(tramo, 1) = 1) then return '{}'; end if;
  -- Calidad (F5) va aparte: no depende del control de crédito y peso, ni ninguna autorización comercial la resuelve.
  -- Sin carga cerrada ya falta eso; con ella cerrada, el producto tiene que estar apto ahora.
  if to_regprocedure('public.exi__salida_pendientes(uuid)') is not null
     and exists (select 1 from public.asignaciones where id = p_asignacion and (fin_carga is not null or liberado_en is not null)) then
    execute 'select public.exi__salida_pendientes($1)' into v_calidad using p_asignacion;
  end if;
  -- Con el viaje iniciado dentro de la planta («cargado») la puerta todavía revisa a Calidad: se dice aquí, para que el guardia pueda anotar el motivo.
  if not public.erp_control_despacho_activo() or exists (select 1 from public.asignaciones where id = p_asignacion and etapa <> 'programado') then return v_calidad; end if;
  j := public.erp__control(p_asignacion);
  return array_remove(array[
    case when (j ->> 'credito_requiere')::boolean and not (j ->> 'credito_autorizado')::boolean then 'Autorización de crédito' end,
    case when (j ->> 'peso_requiere')::boolean and not (j ->> 'peso_autorizado')::boolean then 'Diferencia de peso sin resolver' end], null) || v_calidad;
end $function$;
