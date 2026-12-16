-- Revierte el menú v2 del ERP (20280316000100): la contadora deja de registrar y se quita el «saldo inicial por cobrar».
-- Devuelve las funciones a como estaban en la fase 2. No toca lo demás.
-- Se detiene si ya hay saldos iniciales aprobados: borrarlos cambiaría deudas de clientes ya firmadas.
do $$
begin
  if exists (select 1 from public.erp_cxc_iniciales where estado = 'aprobado') then
    raise exception 'Ya hay saldos iniciales por cobrar aprobados: el cambio no se revierte.';
  end if;
end $$;

drop function if exists public.erp_cxc_iniciales_lista();
drop function if exists public.erp_cxc_inicial_decidir(uuid, boolean, text);
drop function if exists public.erp_cxc_inicial_registrar(jsonb);
drop table if exists public.erp_cxc_iniciales;

-- Funciones como en las fases 1 y 2 (sin la contadora ni el saldo inicial).
create or replace function public.erp_registra() returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce(public.erp_cargo() in ('gerente_general', 'jefe_adm_financiero', 'auxiliar_adm'), false) or public.es_administrador()
$$;

create or replace function public.erp__vence(p_factura uuid) returns date
language sql stable security definer set search_path = public as $$
  select case when v.plazo_desde = 'entrega'
              then (select max(a.llegada_destino at time zone 'America/La_Paz')::date from public.erp_factura_camiones fc
                      join public.asignaciones a on a.id = fc.asignacion_id where fc.factura_id = f.id and fc.activa) + v.plazo_dias
              else f.fecha + v.plazo_dias end
    from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id where f.id = p_factura
$$;

create or replace function public.erp_facturas_lista(p_tercero uuid default null, p_abiertas boolean default false)
returns table (id uuid, numero_int bigint, numero text, venta_numero bigint, tipo text, tercero_id uuid, cliente text, fecha date,
               moneda text, tc numeric, sacos integer, peso_saco_kg numeric, kg numeric, precio_t numeric, importe numeric,
               flete numeric, total numeric, cobrado numeric, notas_credito numeric, saldo numeric, vence date,
               dias_vencida integer, camiones text, dex text, certificados text, estado text, motivo text)
language sql stable security definer set search_path = public as $$
  select * from (
    select f.id, f.numero_int, f.numero, v.numero, v.tipo, f.tercero_id, t.nombre, f.fecha, f.moneda, f.tc, f.sacos, f.peso_saco_kg,
           f.kg, f.precio_t, f.importe, f.flete, f.total,
           coalesce((select sum(a.monto) from public.erp_cobro_aplicaciones a where a.factura_id = f.id and a.activa), 0),
           coalesce((select sum(n.monto) from public.erp_notas_credito n where n.factura_id = f.id and n.estado = 'aprobada'), 0),
           coalesce(public.erp__saldo_factura(f.id), 0) saldo, public.erp__vence(f.id),
           greatest(0, public.erp__hoy() - public.erp__vence(f.id))::integer,
           (select string_agg(coalesce(ve.placa, '¿placa?'), ', ') from public.erp_factura_camiones fc
              join public.asignaciones a on a.id = fc.asignacion_id left join public.vehiculos ve on ve.id = a.vehiculo_id
             where fc.factura_id = f.id and (fc.activa or f.estado = 'anulada')),
           f.dex, f.certificados, f.estado, f.motivo
      from public.erp_facturas f join public.erp_ventas v on v.id = f.venta_id join public.terceros t on t.id = f.tercero_id
     where public.erp_ve_ventas() and (p_tercero is null or f.tercero_id = p_tercero)
  ) x
  where not p_abiertas or (x.estado = 'emitida' and x.saldo > 0)
  order by x.fecha desc, x.numero_int desc
$$;

-- Estado de cuenta: facturas (+), notas de crédito y cobros confirmados (−), con saldo acumulado por moneda.
create or replace function public.erp_estado_cuenta(p_tercero uuid)
returns table (fecha date, tipo text, documento text, detalle text, moneda text, cargo numeric, abono numeric, saldo numeric)
language sql stable security definer set search_path = public as $$
  with mov as (
    select f.fecha, 'factura' tipo, f.numero documento, coalesce(f.sacos || ' sacos · ', '') || f.kg || ' kg' detalle, f.moneda,
           f.total cargo, 0::numeric abono, f.registrado_en orden
      from public.erp_facturas f where f.tercero_id = p_tercero and f.estado = 'emitida'
    union all
    select n.fecha, 'nota_credito', 'NC-' || n.numero, n.motivo, n.moneda, 0, n.monto, n.decidido_en
      from public.erp_notas_credito n where n.tercero_id = p_tercero and n.estado = 'aprobada'
    union all
    select k.fecha, k.tipo, 'C-' || k.numero, k.medio || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, 0, k.importe, k.confirmado_en
      from public.erp_cobros k where k.tercero_id = p_tercero and k.estado = 'confirmado'
  )
  select fecha, tipo, documento, detalle, moneda, cargo, abono,
         sum(cargo - abono) over (partition by moneda order by fecha, orden rows unbounded preceding)
    from mov where public.erp_ve_ventas()
   order by moneda, fecha, orden
$$;

-- Bandeja de firmas de ventas y cobros (mismas columnas que erp_pendientes de la fase 1).
create or replace function public.erp_pendientes_ventas()
returns table (clase text, id uuid, numero bigint, tercero text, descripcion text, moneda text, monto numeric, registrado_por text,
               registrado_en timestamptz, nivel text, puedo_aprobar boolean)
language sql stable security definer set search_path = public as $$
  select * from (
    select 'venta', v.id, v.numero, t.nombre,
           'Exportación · ' || v.documento || coalesce(' ' || v.referencia, '') || ' · ' || v.incoterm || ' · ' || coalesce(v.toneladas || ' t', '')
             || ' a ' || v.precio_t || '/t', v.moneda, round(coalesce(v.toneladas, 0) * v.precio_t, 2), u.nombre, v.registrado_en,
           'Gerente General', public.erp_es_gg()
      from public.erp_ventas v join public.terceros t on t.id = v.tercero_id left join public.usuarios u on u.id = v.registrado_por
     where v.estado = 'registrada'
    union all
    select 'cobro', k.id, k.numero, t.nombre,
           initcap(k.tipo) || ' · ' || k.medio || case when k.medio = 'cheque' then ' (cobrar el ' || to_char(k.cheque_fecha, 'DD/MM') || ')' else '' end
             || case when k.comision > 0 then ' · comisión ' || k.comision else '' end,
           k.moneda, k.importe, u.nombre, k.registrado_en,
           case when public.erp_cargo_de(k.registrado_por) = 'gerente_general' then 'Jefe adm. financiero' else 'Gerente General' end,
           public.erp_confirma_cobro(k.registrado_por)
      from public.erp_cobros k join public.terceros t on t.id = k.tercero_id left join public.usuarios u on u.id = k.registrado_por
     where k.estado in ('registrado', 'en_cartera')
    union all
    select 'nota_credito', n.id, n.numero, t.nombre, 'Nota de crédito · factura ' || f.numero || ' · ' || n.motivo, n.moneda, n.monto,
           u.nombre, n.registrado_en, 'Gerente General', public.erp_es_gg()
      from public.erp_notas_credito n join public.erp_facturas f on f.id = n.factura_id join public.terceros t on t.id = n.tercero_id
      left join public.usuarios u on u.id = n.registrado_por
     where n.estado = 'propuesta'
  ) x (clase, id, numero, tercero, descripcion, moneda, monto, registrado_por, registrado_en, nivel, puedo_aprobar)
  where public.erp_acceso()
  order by puedo_aprobar desc, registrado_en
$$;

alter table public.erp_facturas drop constraint if exists erp_facturas_origen;
alter table public.erp_facturas drop column if exists vence_fijo;
alter table public.erp_facturas drop column if exists inicial;
alter table public.erp_facturas alter column precio_t set not null;
alter table public.erp_facturas alter column kg set not null;
alter table public.erp_facturas alter column venta_id set not null;
