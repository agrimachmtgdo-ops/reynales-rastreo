-- F01-B. Una salida física y una carga cerrada o liberada, en cualquier orden.
-- La autorización permanece en Portería. No se fabrican posiciones ni entregas.
create function public.trg_porteria_etapa() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- Usar la fila actual por si otro disparador ya avanzó la etapa.
  if not exists (select 1 from public.asignaciones a where a.id = new.id
      and a.etapa = 'programado' and a.salida_porteria = new.salida_porteria
      and coalesce(a.tramo, 1) = 1 and (a.fin_carga is not null or a.liberado_en is not null))
  then return new; end if;

  -- Conservar el registro de la puerta incluso si un control impide avanzar.
  begin
    perform public.aplicar_etapa(new.id, 'en_ruta', 'sistema', new.salida_porteria,
      jsonb_build_object('motivo', 'salida_porteria', 'autorizada', new.salida_porteria_autorizada,
                         'salida_porteria', new.salida_porteria, 'registrado_en', now()));
  exception when raise_exception then
    insert into public.eventos(asignacion_id, tipo, origen, detalle)
    values (new.id, 'incidencia', 'sistema', jsonb_build_object('motivo', 'salida_porteria_pendiente',
      'salida_porteria', new.salida_porteria, 'detalle', sqlerrm));
  end;
  return new;
end $$;
revoke all on function public.trg_porteria_etapa() from public, anon, authenticated;

create trigger asignaciones_porteria_etapa
after update of salida_porteria, fin_carga, liberado_en on public.asignaciones
for each row when (new.etapa = 'programado' and coalesce(new.tramo, 1) = 1
  and new.salida_porteria is not null and (new.fin_carga is not null or new.liberado_en is not null)
  and (old.salida_porteria is null or (old.fin_carga is null and old.liberado_en is null)))
execute function public.trg_porteria_etapa();

-- La cola de facturación usa las mismas etapas de salida que Pedidos y el ciclo comercial.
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
     and a.etapa not in ('programado', 'cancelado')
     and exists (select 1 from public.cargas_lote l where l.asignacion_id = a.id)
     and coalesce(a.fin_carga, a.inicio_carga, a.creado_en) >=
         (coalesce((select (valor #>> '{}')::date from public.configuracion where clave = 'erp_ventas_desde'), public.erp__hoy())::timestamp
          at time zone 'America/La_Paz')
     and not exists (select 1 from public.erp_factura_camiones fc where fc.asignacion_id = a.id and fc.activa)
   order by 2, 3
$function$;
