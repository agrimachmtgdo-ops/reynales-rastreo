-- =============================================================================
-- Control de exportaciones: vista y advertencias. NO cambia los requisitos de carga del PR 511.
--
--   1. Cada camión de exportación muestra su cadena: pedido, proforma, contrato, anticipo y autorización excepcional.
--   2. Lo que el control de carga no alcanza (misión sin pedido, camión sin envío, pedido anterior al control) se advierte.
--   3. El anticipo distingue el comprobante presentado por Comercial del cobro confirmado por Tesorería.
--   4. Historial de excepciones: quién autorizó, cuándo, qué camión y por qué.
--
-- Solo lectura: no crea tablas ni disparadores, no escribe datos y no devuelve importes.
-- Reversión: supabase/revertir/20280506000100_control_exportaciones.sql.
-- =============================================================================

-- El camión visto como exportación. Sin filas si no es de exportación. Tramo 1: es el que se carga en planta.
create function public.exportacion__camion(p_asignacion uuid)
returns table (asignacion_id uuid, mision_id uuid, envio_id uuid, pedido_id uuid, cotizacion_id uuid, alcance text, contrato text, anticipo text)
language plpgsql stable security definer set search_path = public as $$
declare
  p public.pedidos; r jsonb;
  v_encendido boolean := coalesce((select valor = 'true'::jsonb from public.configuracion where clave = 'exigir_contrato_anticipo'), false);
  v_desde timestamptz := coalesce((select (valor #>> '{}')::timestamptz from public.configuracion where clave = 'control_carga_desde'), 'infinity');
  v_moneda text; v_requerido numeric; v_confirmado numeric; v_presentado boolean; v_incompleto boolean := false; v_exige boolean;
begin
  select a.id, a.mision_id, m.envio_id, e.pedido_id into asignacion_id, mision_id, envio_id, pedido_id
    from public.asignaciones a join public.misiones m on m.id = a.mision_id join public.clientes c on c.id = m.cliente_id
    left join public.programa_envios e on e.id = m.envio_id
   where a.id = p_asignacion and coalesce(a.tramo, 1) = 1 and coalesce(c.pais, 'BO') <> 'BO';
  if asignacion_id is null then return; end if;
  if pedido_id is null then
    alcance := case when envio_id is null then 'sin_envio' else 'sin_pedido' end; contrato := 'sin_dato'; anticipo := 'sin_dato';
    return next; return;
  end if;
  select * into p from public.pedidos where id = exportacion__camion.pedido_id;
  cotizacion_id := p.cotizacion_id;
  alcance := case when not v_encendido then 'apagado' when p.creado_en < v_desde then 'anterior' else 'controlado' end;
  if p.cotizacion_id is not null then
    r := public.cotizacion__requisitos(p.cotizacion_id);
    contrato := case when (r ->> 'hay_contrato')::boolean then 'vigente' else 'falta' end;
    v_exige := (r ->> 'anticipo_exigido')::boolean;
    v_presentado := (r ->> 'hay_anticipo')::boolean;
    v_incompleto := (r ->> 'anticipo_recibido')::numeric > 0 or (r ->> 'anticipo_sin_monto')::integer > 0;
    v_moneda := r ->> 'moneda'; v_requerido := (r ->> 'anticipo_requerido')::numeric;
  else
    contrato := case when exists (select 1 from public.documentos_comerciales d where d.pedido_id = p.id and d.anulado_en is null and d.tipo = 'contrato') then 'vigente' else 'falta' end;
    select k.terminos_pago in ('anticipado', 'anticipo_y_saldo') into v_exige from public.condiciones_pedido k where k.pedido_id = p.id;
    v_presentado := exists (select 1 from public.documentos_comerciales d where d.pedido_id = p.id and d.anulado_en is null and d.tipo = 'anticipo');
  end if;
  -- Confirmado: anticipo que Tesorería confirmó, ligado a la venta de este pedido o de su proforma.
  select sum(k.importe) into v_confirmado
    from public.erp_cobros k join public.erp_ventas v on v.id = k.venta_id
   where k.tipo = 'anticipo' and k.estado = 'confirmado' and v.estado not in ('rechazada', 'anulada')
     and (v.pedido_id = p.id or (p.cotizacion_id is not null and v.cotizacion_id = p.cotizacion_id))
     and (v_moneda is null or k.moneda = v_moneda);
  anticipo := case when v_exige is null then 'sin_condiciones' when not v_exige then 'no_corresponde'
                   when coalesce(v_confirmado, 0) > 0 and (v_requerido is null or v_confirmado >= v_requerido - 0.01) then 'confirmado'
                   when coalesce(v_confirmado, 0) > 0 then 'confirmado_parcial'
                   when v_presentado then 'presentado' when v_incompleto then 'presentado_incompleto' else 'falta' end;
  return next;
end $$;

-- Quién consulta: los mismos de «Autorización de salida», y el comercial, solo sus clientes.
create function public.exportacion__ve(p_mision uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.erp_acceso() or public.erp_autoriza_peso() or public.tiene_perfil('logistica') or public.tiene_perfil('almacen')
      or (public.tiene_perfil('comercial') and public.mision_propia(p_mision))
$$;

create function public.erp_exportaciones_control(p_dias integer default 30)
returns table (asignacion_id uuid, placa text, mision_id uuid, mision text, cliente text, etapa text, fecha timestamptz, envio integer, pedido_id uuid, pedido text,
               cotizacion_id uuid, proforma text, alcance text, contrato text, anticipo text, fuera_programa text,
               autorizado_por text, autorizado_en timestamptz, autorizado_motivo text)
language sql stable security definer set search_path = public as $$
  select a.id, ve.placa, m.id, m.codigo, c.razon_social, a.etapa::text, coalesce(a.fin_carga, a.inicio_carga, a.creado_en), e.numero, x.pedido_id, p.codigo,
         x.cotizacion_id, case when q.numero is not null then q.numero || '/' || right(q.anio::text, 2) end, x.alcance, x.contrato, x.anticipo, m.fuera_programa_motivo,
         case when au.id is not null then coalesce(u.nombre, 'Sin nombre') end, au.autorizado_en, au.motivo
    from public.asignaciones a
    join public.misiones m on m.id = a.mision_id join public.clientes c on c.id = m.cliente_id and coalesce(c.pais, 'BO') <> 'BO'
    cross join lateral public.exportacion__camion(a.id) x
    left join public.vehiculos ve on ve.id = a.vehiculo_id left join public.programa_envios e on e.id = x.envio_id
    left join public.pedidos p on p.id = x.pedido_id left join public.cotizaciones q on q.id = x.cotizacion_id
    left join lateral (select d.* from public.erp_despacho_autorizaciones d where d.asignacion_id = a.id and d.tipo = 'documentos' order by d.autorizado_en desc limit 1) au on true
    left join public.usuarios u on u.id = au.autorizado_por
   where a.etapa <> 'cancelado' and public.exportacion__ve(m.id)
     and (a.etapa = 'programado' or coalesce(a.fin_carga, a.creado_en) >= now() - make_interval(days => least(greatest(coalesce(p_dias, 30), 1), 366)))
   order by a.etapa <> 'programado', 7 desc
$$;

-- Un camión, para avisar en Almacén y en la misión.
create function public.camion_exportacion(p_asignacion uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('alcance', x.alcance, 'contrato', x.contrato, 'anticipo', x.anticipo)
    from public.exportacion__camion(p_asignacion) x where public.exportacion__ve(x.mision_id)
$$;

-- Todas las autorizaciones excepcionales de salida: documentos, crédito y peso. No se borran ni se editan.
create function public.erp_excepciones_historial(p_desde date, p_hasta date)
returns table (id uuid, asignacion_id uuid, tipo text, accion text, motivo text, autorizado_por text, autorizado_en timestamptz, placa text, mision_id uuid, mision text,
               cliente text, pedido_id uuid, pedido text, etapa text)
language sql stable security definer set search_path = public as $$
  select d.id, a.id, d.tipo, d.accion, d.motivo, coalesce(u.nombre, 'Sin nombre'), d.autorizado_en, ve.placa, m.id, m.codigo, c.razon_social, p.id, p.codigo, a.etapa::text
    from public.erp_despacho_autorizaciones d join public.asignaciones a on a.id = d.asignacion_id join public.misiones m on m.id = a.mision_id
    left join public.clientes c on c.id = m.cliente_id left join public.programa_envios e on e.id = m.envio_id left join public.pedidos p on p.id = e.pedido_id
    left join public.vehiculos ve on ve.id = a.vehiculo_id left join public.usuarios u on u.id = d.autorizado_por
   where public.exportacion__ve(m.id)
     and (d.autorizado_en at time zone 'America/La_Paz')::date between coalesce(p_desde, '-infinity'::date) and coalesce(p_hasta, 'infinity'::date)
   order by d.autorizado_en desc
$$;

revoke all on function public.exportacion__camion(uuid), public.exportacion__ve(uuid) from public, anon, authenticated;
revoke all on function public.erp_exportaciones_control(integer), public.camion_exportacion(uuid), public.erp_excepciones_historial(date, date) from public, anon;
grant execute on function public.erp_exportaciones_control(integer), public.camion_exportacion(uuid), public.erp_excepciones_historial(date, date) to authenticated;
comment on function public.erp_exportaciones_control(integer) is 'Camiones de exportación con su pedido, proforma, contrato, anticipo y autorización. Sin importes.';
comment on function public.erp_excepciones_historial(date, date) is 'Historial de autorizaciones excepcionales de salida: quién, cuándo, qué camión y por qué.';
