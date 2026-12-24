-- Retirar la automatización sin borrar el historial de los viajes.
drop trigger asignaciones_porteria_etapa on public.asignaciones;
drop function public.trg_porteria_etapa();
CREATE OR REPLACE FUNCTION public.erp_camiones_por_facturar()
 RETURNS TABLE(asignacion_id uuid, fecha date, placa text, mision text, tercero_id uuid, cliente text, etapa text, sacos integer, peso_saco numeric, kg_nominal numeric, neto_kg numeric, ventas_abiertas bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select a.id, (coalesce(a.fin_carga, a.inicio_carga, a.creado_en) at time zone 'America/La_Paz')::date, ve.placa, m.codigo,
         c.tercero_id, t.nombre, a.etapa::text, k.sacos, k.peso_saco, k.kg_nominal, k.neto_kg,
         (select count(*) from public.erp_ventas v where v.tercero_id = c.tercero_id and v.estado = 'aprobada')
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id
    left join public.terceros t on t.id = c.tercero_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id
    cross join lateral public.erp__carga_camion(a.id) k
   where public.erp_acceso() and coalesce(a.tramo, 1) = 1
     and (a.etapa not in ('programado', 'cancelado') or a.fin_carga is not null) and a.etapa <> 'cancelado'
     and exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
     and coalesce(a.fin_carga, a.inicio_carga, a.creado_en) >=
         (coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'erp_ventas_desde'), public.erp__hoy())::timestamp
          at time zone 'America/La_Paz')
     and not exists (select 1 from public.erp_factura_camiones fc where fc.asignacion_id = a.id and fc.activa)
   order by 2, 3
$function$;
