-- Revierte Venta local · VL1 (20280328000100): quita las notas de venta, precios, cargas, devoluciones y cierres de caja,
-- las columnas nota_venta_id y devuelve la lista de documentos del ERP a como estaba (menú v2, 20280316000100).
-- Se detiene si ya hay notas de venta: borrarlas cambiaría deudas, cobros e inventario ya registrados.
do $$
begin
  if exists (select 1 from public.vl_notas) then
    raise exception 'Ya hay notas de venta local registradas: el cambio no se revierte.';
  end if;
end $$;

drop function if exists public.vl_yo();
drop function if exists public.vl_por_aprobar();
drop function if exists public.vl_carga_dia(uuid);
drop function if exists public.vl_nota_detalle(uuid);
drop function if exists public.vl_notas_lista(uuid, date, date, text);
drop function if exists public.vl_caja_cerrar(uuid, date, numeric, text);
drop function if exists public.vl_caja_dia(uuid, date);
drop function if exists public.vl__efectivo_dia(uuid, date);
drop function if exists public.vl_devolucion_decidir(uuid, boolean, text);
drop function if exists public.vl_devolucion_registrar(uuid, jsonb);
drop function if exists public.vl_nota_anular(uuid, text);
drop function if exists public.vl_salida(uuid, text, text);
drop function if exists public.vl_cargar(uuid, jsonb);
drop function if exists public.vl_cobrar(uuid, jsonb);
drop function if exists public.vl_nota_decidir(uuid, boolean, text);
drop function if exists public.vl_nota_registrar(jsonb);
drop function if exists public.vl_precios_lista(uuid, date);
drop function if exists public.vl_precio_fijar(uuid, uuid, numeric, date);
drop function if exists public.vl_plantas_lista();
drop function if exists public.vl_planta_guardar(uuid, jsonb);
drop function if exists public.vl__facturar(uuid);
drop function if exists public.vl__credito(uuid, numeric);
drop function if exists public.vl__precio(uuid, uuid, date);

drop index if exists public.movimientos_lote_nota_venta;
alter table public.movimientos_lote drop column if exists nota_venta_id;
drop index if exists public.erp_facturas_nota_venta;
alter table public.erp_facturas drop constraint erp_facturas_origen;
alter table public.erp_facturas drop column if exists nota_venta_id;
alter table public.erp_facturas add constraint erp_facturas_origen check (
  (inicial and venta_id is null and vence_fijo is not null)
  or (not inicial and venta_id is not null and kg is not null and precio_t is not null));

drop table if exists public.vl_cierres_caja;
drop table if exists public.vl_devoluciones;
drop table if exists public.vl_cargas;
drop table if exists public.vl_lineas;
drop table if exists public.vl_notas;
drop table if exists public.vl_precios;
drop table if exists public.vl_plantas;

drop function if exists public.vl_ve();
drop function if exists public.vl_fija_precios();
drop function if exists public.vl_configura();
drop function if exists public.vl_porteria();
drop function if exists public.vl_carga();
drop function if exists public.vl_aprueba();
drop function if exists public.vl_cobra();
drop function if exists public.vl_vende();

delete from public.configuracion where clave = 'vl_descuento_max';

-- Lista de documentos del ERP como en el menú v2 (sin la venta local).
create or replace function public.erp_facturas_lista(p_tercero uuid default null, p_abiertas boolean default false)
returns table (id uuid, numero_int bigint, numero text, venta_numero bigint, tipo text, tercero_id uuid, cliente text, fecha date,
               moneda text, tc numeric, sacos integer, peso_saco_kg numeric, kg numeric, precio_t numeric, importe numeric,
               flete numeric, total numeric, cobrado numeric, notas_credito numeric, saldo numeric, vence date,
               dias_vencida integer, camiones text, dex text, certificados text, estado text, motivo text)
language sql stable security definer set search_path = public as $$
  select * from (
    select f.id, f.numero_int, f.numero, v.numero, case when f.inicial then 'saldo_inicial' else v.tipo end, f.tercero_id, t.nombre, f.fecha,
           f.moneda, f.tc, f.sacos, f.peso_saco_kg,
           f.kg, f.precio_t, f.importe, f.flete, f.total,
           coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0),
           coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0),
           coalesce(public.erp__saldo_factura(f.id), 0) saldo, public.erp__vence(f.id),
           greatest(0, public.erp__hoy() - public.erp__vence(f.id))::integer,
           (select string_agg(coalesce(ve.placa, '¿placa?'), ', ') from public.erp_factura_camiones fc
              join public.asignaciones a on a.id = fc.asignacion_id left join public.vehiculos ve on ve.id = a.vehiculo_id
             where fc.factura_id = f.id and (fc.activa or f.estado = 'anulada')),
           f.dex, f.certificados, f.estado, f.motivo
      from public.erp_facturas f left join public.erp_ventas v on v.id = f.venta_id join public.terceros t on t.id = f.tercero_id
     where public.erp_ve_ventas() and (p_tercero is null or f.tercero_id = p_tercero)
  ) x
  where not p_abiertas or (x.estado = 'emitida' and x.saldo > 0)
  order by x.fecha desc, x.numero_int desc
$$;
