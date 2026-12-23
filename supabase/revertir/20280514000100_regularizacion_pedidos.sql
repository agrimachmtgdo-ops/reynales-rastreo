-- Reversión de 20280514000100_regularizacion_pedidos. NO usar si ya hay regularizaciones: anúlelas antes desde el pedido.
do $$ begin
  if exists (select 1 from public.regularizaciones_pedido where estado = 'aplicada') then raise exception 'Hay regularizaciones aplicadas: anúlelas antes.'; end if;
end $$;
drop policy regularizacion_subir on storage.objects;
drop policy regularizacion_leer on storage.objects;
drop trigger regularizacion_no_repetir on public.erp_factura_camiones;
drop trigger regularizacion_no_repetir on public.cxc_cuotas;
drop trigger regularizacion_no_repetir on public.vl_notas;

create or replace function public.ultimo_tramo(p_mision uuid)
 RETURNS smallint
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(max(numero), 1)::smallint from public.tramos where mision_id = p_mision
$function$;

create or replace function public.ultimo_tramo_envio(p_envio uuid)
 RETURNS smallint
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select greatest(
    coalesce((select max(t.numero) from public.tramos t join public.misiones mi on mi.id = t.mision_id
               where mi.envio_id = p_envio and mi.etapa <> 'cancelado'), 1),
    (select coalesce(max(sc.tramo), 1) from public.solicitudes_camiones sc
      where sc.envio_id = p_envio and sc.estado in ('pedido', 'confirmado') and sc.tramo > 1),
    case when public.transbordo_de_envio(p_envio) is not null then 2 else 1 end
  )::smallint
$function$;

create or replace function public.recalcular_estado_pedido(p_pedido uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  p public.pedidos;
  vivos int;
  cumplidos int;
  movidos int;
  v_despachadas numeric;
  nuevo text;
begin
  select * into p from public.pedidos where id = p_pedido for update;
  if p.id is null or p.estado not in ('confirmado', 'en_ejecucion', 'cumplido') or p.cerrado_en is not null then return; end if;
  select count(*) filter (where estado <> 'cancelado'),
         count(*) filter (where estado = 'cumplido'),
         count(*) filter (where estado in ('en_curso', 'cumplido'))
    into vivos, cumplidos, movidos
    from public.programa_envios where pedido_id = p_pedido;
  select coalesce(sum(public.toneladas_despachadas_envio(id)), 0) into v_despachadas
    from public.programa_envios where pedido_id = p_pedido and estado = 'cumplido';
  nuevo := case
    when vivos > 0 and cumplidos = vivos and v_despachadas >= p.toneladas * (1 - public.tolerancia_pedido(p.id)) then 'cumplido'
    when movidos > 0 then 'en_ejecucion'
    else 'confirmado'
  end;
  if nuevo <> p.estado then
    update public.pedidos set estado = nuevo, actualizado_en = now() where id = p_pedido;
  end if;
end $function$;

create or replace function public.erp__ciclo(p_pedido uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id uuid, codigo text, cliente_id uuid, tercero_id uuid, cliente text, producto text, estado text, cerrado boolean, entrega_hasta date, pedido_kg numeric, programado_kg numeric, despachado_kg numeric, estimado_kg numeric, entregado_kg numeric, aceptado_kg numeric, sin_constancia_kg numeric, faltante_kg numeric, facturado_kg numeric, por_facturar_kg numeric, entregado_sin_factura_kg numeric, venta_id uuid, venta_numero bigint, venta_estado text, venta_tipo text, moneda text, precio_t numeric, compromiso numeric, facturado numeric, cobrado numeric, acreditado numeric, saldo numeric, vencido numeric, anticipo numeric, cheques numeric)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select p.id, p.codigo, p.cliente_id, c.tercero_id, c.razon_social, p.producto, p.estado, p.cerrado_en is not null, p.entrega_hasta, p.toneladas * 1000,
         coalesce(e.programado, 0), coalesce(e.despachado, 0), coalesce(e.estimado, 0), coalesce(e.entregado, 0), coalesce(e.aceptado, 0), coalesce(e.sin_constancia, 0), coalesce(e.faltante, 0),
         coalesce(f.kg, 0), coalesce(s.kg, 0), coalesce(s.entregado, 0), v.id, v.numero, v.estado, v.tipo, v.moneda, v.precio_t,
         round(coalesce(v.toneladas, p.toneladas) * v.precio_t, 2),
         coalesce(f.total, 0), coalesce(f.cobrado, 0), coalesce(f.nc, 0), coalesce(f.total - f.cobrado - f.nc, 0), coalesce(f.vencido, 0), coalesce(k.anticipo, 0), coalesce(k.cheques, 0)
    from public.pedidos p join public.clientes c on c.id = p.cliente_id
    left join public.erp_ventas v on v.pedido_id = p.id and v.estado in ('registrada', 'aprobada', 'cerrada')
    left join (select x.pedido_id, sum(x.programado_kg) programado, sum(x.despachado_kg) despachado, sum(x.estimado_kg) estimado, sum(x.entregado_kg) entregado, sum(x.aceptado_kg) aceptado,
                      sum(x.sin_constancia_kg) sin_constancia, sum(x.faltante_kg) faltante from public.erp__ciclo_envios(p_pedido) x group by 1) e on e.pedido_id = p.id
    left join (select x.pedido_id, sum(fa.kg * x.parte) kg, sum(public.erp__porcion(fa.total, x.ini, x.fin)) total, sum(public.erp__porcion(ap.v, x.ini, x.fin)) cobrado, sum(public.erp__porcion(nc.v, x.ini, x.fin)) nc,
                      sum(public.erp__porcion(fa.total, x.ini, x.fin) - public.erp__porcion(ap.v, x.ini, x.fin) - public.erp__porcion(nc.v, x.ini, x.fin)) filter (where public.erp__vence(fa.id) < public.erp__hoy()) vencido
                 from public.erp__ciclo_facturas(p_pedido) x join public.erp_facturas fa on fa.id = x.factura_id
                 cross join lateral (select coalesce(sum(a.monto), 0) v from public.erp_cobro_aplicaciones a where a.factura_id = fa.id and a.activa) ap
                 cross join lateral (select coalesce(sum(n.monto), 0) v from public.erp_notas_credito n where n.factura_id = fa.id and n.estado = 'aprobada') nc
                group by 1) f on f.pedido_id = p.id
    -- Pendiente de facturar: camiones que ya salieron y no están en una factura vigente.
    left join (select en.pedido_id, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) kg, sum(coalesce(a.toneladas_cargadas * 1000, en.camion_kg)) filter (where a.etapa = 'entregado' and en.tramos = 1) entregado
                 from public.erp__ciclo_envios(p_pedido) en join public.misiones m on m.envio_id = en.envio_id join public.asignaciones a on a.mision_id = m.id and coalesce(a.tramo, 1) = 1 and a.etapa not in ('programado', 'cancelado')
                where not exists (select 1 from public.erp_factura_camiones fc join public.erp_facturas fa on fa.id = fc.factura_id and fa.estado = 'emitida' where fc.asignacion_id = a.id and fc.activa)
                group by 1) s on s.pedido_id = p.id
    left join (select k.venta_id, sum(public.erp__disponible(k.id)) filter (where k.tipo = 'anticipo') anticipo, sum(k.importe) filter (where k.estado = 'en_cartera') cheques
                 from public.erp_cobros k where k.venta_id is not null group by 1) k on k.venta_id = v.id
   where (p_pedido is null or p.id = p_pedido)
$function$;

create or replace function public.fin_ventas_por_facturar()
 RETURNS TABLE(pedido_id uuid, codigo text, tercero_id uuid, cliente text, moneda text, valor_pedido numeric, facturado numeric, por_facturar numeric, toneladas numeric, despachado_t numeric, despachado_sin_facturar numeric, cobrado_adelantado numeric, estado text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not public.gestiona_tesoreria() then
    raise exception 'Las ventas por facturar las ven administración, gerencia y tesorería.' using errcode = '42501';
  end if;
  return query
  with q as (
    select x.pedido_id, x.moneda,
           sum(p.monto) as valor,
           sum(p.monto) filter (where p.clase = 'factura_venta') as fact,
           sum(p.monto) filter (where p.clase = 'venta_por_facturar') as porf,
           sum(p.monto - p.saldo) filter (where p.clase = 'venta_por_facturar') as cob
      from public.partidas p join public.cxc_cuotas x on x.id = p.origen_id
     where p.origen_tabla = 'cxc_cuotas' and p.estado <> 'anulada' and x.pedido_id is not null
     group by x.pedido_id, x.moneda
  ), d as (
    select q.*, pe.codigo, pe.estado, cl.tercero_id, cl.razon_social, pe.toneladas,
           coalesce((select sum(public.toneladas_despachadas_envio(e.id)) from public.programa_envios e
                      where e.pedido_id = pe.id and e.estado <> 'cancelado'), 0) as desp
      from q join public.pedidos pe on pe.id = q.pedido_id join public.clientes cl on cl.id = pe.cliente_id
     where coalesce(q.porf, 0) > 0 and pe.estado <> 'cancelado'
  )
  select d.pedido_id, d.codigo, d.tercero_id, d.razon_social, d.moneda, d.valor, coalesce(d.fact, 0), d.porf, d.toneladas, d.desp,
         greatest(0, least(d.porf, round(case when coalesce(d.toneladas, 0) > 0 then d.desp / d.toneladas * d.valor else 0 end
                                         - coalesce(d.fact, 0), 2))),
         round(coalesce(d.cob, 0), 2), d.estado
    from d
   order by 11 desc, d.codigo;
end $function$;

drop function public.reg__trg_no_repetir(), public.reg_pedido_anular(uuid, text), public.reg_pedido_decidir(uuid, boolean, text), public.reg__recalcular(uuid), public.reg_pedido_proponer(uuid, jsonb),
  public.reg_pedido_ver(uuid), public.pedido_situacion(uuid), public.reg__validar(uuid), public.reg__nota_kg(uuid, uuid), public.reg__factura(uuid), public.reg__local_kg(uuid), public.reg__envio_entregado(uuid);
drop table public.regularizacion_ventas, public.regularizacion_envios, public.regularizaciones_pedido;
drop function public.reg_ve();
