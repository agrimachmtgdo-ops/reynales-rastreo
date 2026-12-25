-- F03. Aceptación, pedido por línea, registro económico y reintentos.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select (now() at time zone 'America/La_Paz')::date as hoy \gset

insert into auth.users (email) values ('gg6053@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger6053@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com6053@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm6053@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Exterior 6053', 'PE', :'com', '60530001') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Nacional 6053', 'BO', :'com', '60530002') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 6053', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 6053', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 6053', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 6053', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Ana'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset

select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'cot')) is not null, 'un borrador no genera pedido');
update public.cotizaciones set estado='enviada', lugar_carga_id=(select id from public.ubicaciones where nombre='Planta 6053'), emitida_en=now(), vence_el=:'hoy'::date+5 where id=:'cot';
insert into public.documentos_comerciales(cotizacion_id,tipo,ruta,sha256,bytes,mime)
 values (:'cot','aceptacion','cotizaciones/6053/aceptacion.pdf',repeat('e',64),1000,'application/pdf');
select count(*) as facturas from public.erp_facturas \gset
select count(*) as cobros from public.erp_cobros \gset
select public.aprobar_cotizacion(:'cot','documento',null,now());
select pg_temp.verificar((select count(*)=2 from public.pedidos where cotizacion_id=:'cot'), 'dos pedidos al aceptar');
select pg_temp.verificar((select count(*)=2 and count(distinct v.pedido_id)=2 and
  bool_and(v.tipo='exportacion' and v.estado='registrada' and v.decidido_por is null and v.documento='proforma'
   and v.tercero_id=c.tercero_id and v.producto_id=p.producto_id and v.toneladas=p.toneladas
   and v.moneda='USD' and v.forma_pago='anticipo_y_saldo' and v.anticipo_pct=50 and v.plazo_dias=30
   and v.precio_t=case when v.producto_id=:'p1' then 500 else 400 end)
  from public.erp_ventas v join public.pedidos p on p.id=v.pedido_id join public.clientes c on c.id=p.cliente_id
  where v.cotizacion_id=:'cot'), 'una venta por producto con descuento y aprobación pendiente');
select pg_temp.verificar(public.generar_pedido_cotizacion(:'cot')=(select pedido_id from public.cotizaciones where id=:'cot'), 'reintento devuelve el primer pedido');
select pg_temp.verificar((select count(*)=2 from public.erp_ventas where cotizacion_id=:'cot') and
  (select count(*)=1 from public.cotizacion_eventos where cotizacion_id=:'cot' and tipo='pedido_generado'), 'sin duplicar ventas ni eventos');
select pg_temp.verificar(not has_function_privilege('authenticated','public.f03__venta_pedido(uuid)','execute'), 'no hay alta directa por el auxiliar');
select pg_temp.verificar((select count(*) from public.erp_facturas)=:facturas and (select count(*) from public.erp_cobros)=:cobros,'no se crean facturas ni cobros');
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Ana'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as otra \gset

update public.cotizaciones set estado='aprobada', aprobada_en=now(), terminos_pago='carta_credito', anticipo_pct=null, saldo_dias=null where id=:'otra';
select public.generar_pedido_cotizacion(:'otra');
select public.generar_pedido_cotizacion(:'otra');
select pg_temp.verificar(not exists(select 1 from public.erp_ventas where cotizacion_id=:'otra')
 and (select count(*)=2 from public.tareas_comerciales where cotizacion_id=:'otra' and titulo like 'Revisar venta de %'),
 'las condiciones no representables se revisan una vez por pedido sin inventar contado');
rollback;
