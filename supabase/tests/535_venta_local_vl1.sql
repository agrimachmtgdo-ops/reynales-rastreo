-- Venta local · VL1 (20280328000100): nota de venta con numeración por planta, precio de lista en Bs por saco, descuento
-- hasta el 5 % (más, gerencia), crédito solo con límite, cobro de la contadora sin confirmación del Gerente General,
-- carga por lote, salida por portería, anulación, devolución y cierre de caja del día. Todo dentro de una transacción.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ven535@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('con535@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ger535@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('alm535@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('log535@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora');
update public.configuracion set valor = 'false'::jsonb where clave = 'lotes_bloquear_no_liberado';
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select id as mon from public.unidades_negocio where nombre = 'Monteagudo' \gset
select public.erp__hoy() as hoy \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias)
values ('Harina Integral 535', 'terminado', 'HI', 'saco_50', 180) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias)
values ('Torta 535', 'terminado', 'EX', 'saco_40', 180) returning id as ex \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
values (:'hi', 'HI-535-01', current_date, current_date + 180, 'saco_50', 'liberado', 'inventario_inicial', 100, 5000) returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 100, 5000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
values (:'ex', 'EX-535-01', current_date, current_date + 180, 'saco_40', 'liberado', 'inventario_inicial', 50, 2000) returning id as lote_ex \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote_ex', 'inventario_inicial', 50, 2000);
insert into public.clientes (razon_social, pais, nit_ruc) values ('Avícola 535', 'BO', '5350001') returning tercero_id as t1 \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Granja 535', 'BO', '5350002') returning tercero_id as t2 \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, uso) values ('Caja ventas Yacuiba 535', 'BOB', 'efectivo', 'caja', 'cobros')
returning id as caja \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 535', 'BOB', '5350', 'cobros') returning id as banco \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.vl_notas'::regclass, 'public.vl_lineas'::regclass,
                            'public.vl_cargas'::regclass, 'public.vl_precios'::regclass, 'public.vl_plantas'::regclass,
                            'public.vl_devoluciones'::regclass, 'public.vl_cierres_caja'::regclass))
                     and not has_table_privilege('authenticated', 'public.vl_notas', 'insert')
                     and not has_function_privilege('anon', 'public.vl_nota_registrar(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.vl__facturar(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.vl_cobrar(uuid,jsonb)', 'execute'),
                         'tablas con RLS, sin escritura directa, solo por funciones y las internas cerradas');
select pg_temp.verificar((select string_agg(prefijo, ',' order by prefijo) from public.vl_plantas) = 'MON,YAC',
                         'cada planta tiene su prefijo (YAC y MON)');

-- 2. Precios: los fija gerencia, desde hoy.
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_precio_fijar(%L, %L, 210, null)', :'yac', :'hi')) like '%gerencia%',
                         'el vendedor no fija precios');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_precio_fijar(%L, %L, 210, %L)', :'yac', :'hi', :'hoy'::date - 1)) like '%hacia atrás%',
                         'el precio no se fija hacia atrás');
select public.vl_precio_fijar(:'yac', :'hi', 200, null);
select public.vl_precio_fijar(:'yac', :'hi', 210, null);
select public.vl_precio_fijar(:'yac', :'hi', 220, :'hoy'::date + 10);
select pg_temp.verificar((select precio_saco = 210 and proximo = 220 from public.vl_precios_lista(:'yac') where producto_id = :'hi'),
                         'precio vigente Bs 210 (el del mismo día se reemplaza) y el próximo Bs 220 desde dentro de 10 días');
reset role;

-- 3. Nota al contado con descuento dentro del 5 %.
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1',
                           'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'ex', 'sacos', 5))))) like '%no tiene precio de lista%',
                         'sin precio de lista en la planta no se vende');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1', 'modalidad', 'retiro', 'forma_pago', 'contado',
  'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 40, 'precio', 200)))) as n1 \gset
select pg_temp.verificar((select codigo = 'NV-YAC-000001' and estado = 'por_cobrar' and total = 8000 and total_lista = 8400
                                 and descuento_max_pct = 4.76 and factura_id is null from public.vl_notas where id = :'n1'),
                         'nota NV-YAC-000001: Bs 8.000, descuento 4,76 %, por cobrar y sin deuda todavía');
select pg_temp.verificar((select siguiente = 2 from public.vl_plantas where unidad_id = :'yac'), 'la numeración de Yacuiba sigue en 2');
reset role;

-- 4. Descuento mayor al 5 %: espera a gerencia; nadie aprueba lo que registró.
select pg_temp.como(:'ven');
set role authenticated;
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t1', 'forma_pago', 'contado',
  'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 10, 'precio', 180)))) as n2 \gset
select pg_temp.verificar((select estado = 'por_aprobar' and razones = '{descuento}' and codigo = 'NV-YAC-000002' from public.vl_notas where id = :'n2'),
                         'descuento de 14,29 % espera a gerencia');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_decidir(%L, true, null)', :'n2')) like '%gerencia%',
                         'el vendedor no aprueba');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cobrar(%L, %L)', :'n2', '{"medio":"efectivo"}')) like '%aprobación de gerencia%',
                         'no se cobra una nota que espera aprobación');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.vl_nota_decidir(:'n2', true, 'Cliente frecuente');
select pg_temp.verificar((select estado = 'por_cobrar' and decidido_por = :'ger'::uuid from public.vl_notas where id = :'n2'), 'gerencia aprueba: pasa a por cobrar');
reset role;

-- 5. Sin cobro no se carga ni sale.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cargar(%L, %L)', :'n1',
                           jsonb_build_array(jsonb_build_object('linea_id', (select id from public.vl_lineas where nota_id = :'n1'), 'lote_id', :'lote', 'sacos', 40))))
                         like '%no está cobrada%', 'almacén no carga una nota sin cobrar');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_salida(%L, %L, %L)', :'n1', '2345XYZ', 'Mario Vaca')) like '%no está pagada%',
                         'portería no deja salir una nota sin pagar');
reset role;

-- 6. Caja de la planta y cobro de la contadora (sin confirmación del Gerente General).
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cobrar(%L, %L)', :'n1', '{"medio":"efectivo"}')) like '%no tiene caja de ventas%',
                         'sin caja de ventas no se cobra en efectivo');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_planta_guardar(%L, %L)', :'yac', jsonb_build_object('caja_id', :'caja'))) like '%configura%',
                         'la contadora no configura la caja de la planta');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_planta_guardar(%L, %L)', :'yac', '{"siguiente": 1}')) like '%mayor%',
                         'la numeración no vuelve atrás');
select public.vl_planta_guardar(:'yac', jsonb_build_object('caja_id', :'caja'));
select pg_temp.verificar(pg_temp.falla(format('select public.vl_planta_guardar(%L, %L)', :'mon', jsonb_build_object('caja_id', :'caja'))) like '%otra planta%',
                         'una caja es de una sola planta');
reset role;
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cobrar(%L, %L)', :'n1', '{"medio":"efectivo"}')) like '%contadora%',
                         'el vendedor no cobra');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cobrar(%L, %L)', :'n2', jsonb_build_object('medio', 'qr', 'cuenta_id', :'banco'))) like '%número de operación%',
                         'QR sin número de operación no se registra');
select public.vl_cobrar(:'n1', '{"medio":"efectivo"}') as k1 \gset
select public.vl_cobrar(:'n2', jsonb_build_object('medio', 'qr', 'cuenta_id', :'banco', 'referencia', 'OP-77')) as k2 \gset
reset role;
select pg_temp.verificar((select n.estado = 'lista' and k.estado = 'confirmado' and k.confirmado_por = :'con'::uuid and k.cuenta_id = :'caja'::uuid
                                 and f.numero = 'NV-YAC-000001' and f.nota_venta_id = n.id and f.total = 8000 and f.vence_fijo = :'hoy'::date
                                 and f.kg = 2000 and f.sacos = 40 and public.erp__saldo_factura(f.id) = 0
                            from public.vl_notas n join public.erp_cobros k on k.id = n.cobro_id join public.erp_facturas f on f.id = n.factura_id
                           where n.id = :'n1'),
                         'cobrado: documento por cobrar NV-YAC-000001 en el ERP, cobro confirmado por la contadora a la caja, saldo 0');
select pg_temp.verificar(public.erp__saldo_cuenta(:'caja', null) = 8000 and public.erp__saldo_cuenta(:'banco', null) = 1800,
                         'el efectivo entra a la caja de ventas y el QR al banco');
select pg_temp.verificar((select tipo = 'venta_local' from public.erp_facturas_lista(:'t1') where numero = 'NV-YAC-000001'),
                         'la lista de documentos del ERP la muestra como venta local');

-- 7. Carga por lote: completa y del producto de la línea.
select id as l1 from public.vl_lineas where nota_id = :'n1' \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cargar(%L, %L)', :'n1',
                           jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'lote_id', :'lote_ex', 'sacos', 40)))) like '%otro producto%',
                         'no se carga un lote de otro producto');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_cargar(%L, %L)', :'n1',
                           jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'lote_id', :'lote', 'sacos', 38)))) like '%no coinciden%',
                         'los sacos cargados deben coincidir con la nota');
select public.vl_cargar(:'n1', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'lote_id', :'lote', 'sacos', 40)));
select pg_temp.verificar((select count(*) = 1 and bool_and(total is null) from (select to_jsonb(x) -> 'total' total from public.vl_carga_dia(:'yac') x where x.id = :'n1') y),
                         'almacén ve la nota sin montos');
reset role;
select pg_temp.verificar((select estado = 'cargada' from public.vl_notas where id = :'n1')
                     and (select saldo_unidades = 60 and saldo_kg = 3000 from public.lotes_producidos where id = :'lote')
                     and (select count(*) = 1 from public.movimientos_lote where nota_venta_id = :'n1' and tipo = 'carga' and asignacion_id is null),
                         'cargada: el lote baja a 60 sacos con un movimiento de carga ligado a la nota (sin misión)');

-- 8. Portería deja salir con placa y conductor.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_salida(%L, null, %L)', :'n1', 'Mario Vaca')) like '%placa%',
                         'sin placa no sale');
select public.vl_salida(:'n1', '2345-xyz', 'Mario Vaca');
reset role;
select pg_temp.verificar((select estado = 'salio' and placa = '2345-XYZ' and salida_por = :'log'::uuid from public.vl_notas where id = :'n1'),
                         'salió con placa y conductor');

-- 9. Cliente ocasional: nombre y NIT o CI obligatorios, solo contado; se registra una vez.
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac',
                           'ocasional', jsonb_build_object('nombre', 'Juan Pérez 535'), 'forma_pago', 'contado',
                           'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 2))))) like '%obligatorio%',
                         'cliente ocasional sin NIT o CI no se registra');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac',
                           'ocasional', jsonb_build_object('nombre', 'Juan Pérez 535', 'documento', '5823417535'), 'forma_pago', 'credito', 'plazo_dias', 15,
                           'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 2))))) like '%contado%',
                         'el cliente ocasional paga al contado');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'ocasional', jsonb_build_object('nombre', 'Juan Pérez 535', 'documento', '5823417535'),
  'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 2)))) as n3 \gset
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'ocasional', jsonb_build_object('nombre', 'Juan Perez', 'documento', '5823417535'),
  'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 1)))) as n4 \gset
reset role;
select pg_temp.verificar((select count(distinct tercero_id) = 1 from public.vl_notas where id in (:'n3', :'n4'))
                     and (select 'cliente' = any (public.erp_roles_tercero(tercero_id)) and ocasional and total = 420 from public.vl_notas where id = :'n3'),
                         'el ocasional queda registrado como cliente y se reutiliza con el mismo documento');

-- 10. Crédito: solo con límite; fuera del límite, gerencia.
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t2',
                           'forma_pago', 'credito', 'plazo_dias', 30, 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 10)))))
                         like '%no tiene límite de crédito%', 'sin límite de crédito la venta es al contado');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_registrar(%L)', jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t2',
                           'forma_pago', 'credito', 'plazo_dias', 45, 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 10)))))
                         like '%15 o 30 días%', 'el crédito es a 15 o 30 días');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_credito_fijar(:'t2', 'BOB', 5000, 30);
reset role;
select pg_temp.como(:'ven');
set role authenticated;
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t2', 'forma_pago', 'credito', 'plazo_dias', 30,
  'factura_numero', 'F-0099', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 20)))) as n5 \gset
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'t2', 'forma_pago', 'credito', 'plazo_dias', 15,
  'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'hi', 'sacos', 10)))) as n6 \gset
reset role;
select pg_temp.verificar((select n.estado = 'lista' and n.factura_numero = 'F-0099' and f.total = 4200 and f.vence_fijo = :'hoy'::date + 30
                                 and public.erp__saldo_factura(f.id) = 4200
                            from public.vl_notas n join public.erp_facturas f on f.id = n.factura_id where n.id = :'n5'),
                         'crédito dentro del límite: lista para cargar y deuda de Bs 4.200 que vence en 30 días');
select pg_temp.verificar((select estado = 'por_aprobar' and razones = '{credito}' and factura_id is null from public.vl_notas where id = :'n6'),
                         'crédito que pasa el límite espera a gerencia (sin deuda todavía)');
select pg_temp.como(:'ger');
set role authenticated;
select public.vl_nota_decidir(:'n6', true, null);
reset role;
select pg_temp.verificar((select estado = 'lista' and factura_id is not null from public.vl_notas where id = :'n6'), 'gerencia aprueba: deuda y lista para cargar');

-- 11. Anular antes de la salida: el vendedor solo lo suyo sin cobrar; gerencia lo demás; los sacos vuelven.
select id as l5 from public.vl_lineas where nota_id = :'n5' \gset
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.vl_lineas), 'almacén no lee las líneas con precios');
select public.vl_cargar(:'n5', jsonb_build_array(jsonb_build_object('linea_id', :'l5', 'lote_id', :'lote', 'sacos', 20)));
reset role;
select pg_temp.como(:'ven');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.vl_nota_anular(%L, %L)', :'n5', 'Se equivocó')) like '%gerencia%',
                         'el vendedor no anula una nota a crédito ya cargada');
select public.vl_nota_anular(:'n4', 'Duplicada');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.vl_nota_anular(:'n5', 'El cliente desistió');
reset role;
select pg_temp.verificar((select n.estado = 'anulada' and f.estado = 'anulada' from public.vl_notas n join public.erp_facturas f on f.id = n.factura_id where n.id = :'n5')
                     and (select saldo_unidades = 60 from public.lotes_producidos where id = :'lote')
                     and (select estado = 'anulada' from public.vl_notas where id = :'n4'),
                         'anulada: documento anulado en el ERP y los 20 sacos vuelven al lote');

-- 12. Devolución después de la salida: la aprueba gerencia; vuelve al lote y la deuda baja con nota de crédito.
select pg_temp.como(:'ven');
set role authenticated;
select id as c1 from public.vl_cargas where nota_id = :'n1' \gset
select pg_temp.verificar(pg_temp.falla(format('select public.vl_devolucion_registrar(%L, %L)', :'n1',
                           jsonb_build_object('motivo', 'Sacos rotos', 'cargas', jsonb_build_array(jsonb_build_object('carga_id', :'c1', 'sacos', 41)))))
                         like '%salieron 40%', 'no se devuelven más sacos de los que salieron');
select public.vl_devolucion_registrar(:'n1', jsonb_build_object('motivo', 'Sacos rotos', 'cargas',
  jsonb_build_array(jsonb_build_object('carga_id', :'c1', 'sacos', 10)))) as d1 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.vl_devolucion_decidir(%L, true, null)', :'d1')) like '%gerencia%',
                         'el vendedor no aprueba la devolución');
reset role;
select pg_temp.verificar((select monto = 2000 and sacos = 10 from public.vl_devoluciones where id = :'d1'), 'la devolución vale Bs 2.000 (10 sacos a Bs 200)');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.vl_por_aprobar() where clase = 'devolucion' and puedo_aprobar), 'gerencia la ve por aprobar');
select public.vl_devolucion_decidir(:'d1', true, null);
reset role;
select pg_temp.verificar((select saldo_unidades = 70 from public.lotes_producidos where id = :'lote')
                     and (select public.erp__saldo_factura(factura_id) = 0 from public.vl_notas where id = :'n1')
                     and public.erp__disponible(:'k1') = 2000
                     and (select count(*) = 1 from public.erp_notas_credito where tipo = 'devolucion' and estado = 'aprobada' and monto = 2000),
                         'aprobada: 10 sacos vuelven al lote, nota de crédito de Bs 2.000 y el cobro queda Bs 2.000 a favor del cliente');

-- 13. Caja del día: resumen y cierre de la contadora.
select pg_temp.como(:'con');
set role authenticated;
select public.vl_cobrar(:'n3', '{"medio":"efectivo"}');
select pg_temp.verificar((select (x ->> 'efectivo')::numeric = 8420 and (x ->> 'qr')::numeric = 1800 and (x ->> 'credito')::numeric = 2100
                                 and (x ->> 'por_cobrar')::numeric = 0 from (select public.vl_caja_dia(:'yac') x) y),
                         'caja del día: efectivo Bs 8.420, QR Bs 1.800 y a crédito Bs 2.100');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_caja_cerrar(%L, null, 8400, null)', :'yac')) like '%diferencia%',
                         'con diferencia hay que escribir el motivo');
select public.vl_caja_cerrar(:'yac', null, 8400, 'Cambio entregado de más');
select pg_temp.verificar((select estado = 'con_diferencia' and diferencia = -20 from public.vl_cierres_caja where unidad_id = :'yac'),
                         'cierre con diferencia de −Bs 20 y su motivo');
select pg_temp.verificar(pg_temp.falla(format('select public.vl_caja_cerrar(%L, null, 8420, null)', :'yac')) like '%ya está cerrada%',
                         'la caja del día se cierra una sola vez');
reset role;

-- 14. Sin sesión no se ve nada.
set role anon;
select pg_temp.verificar(pg_temp.falla('select count(*) from public.vl_notas') like '%permission denied%', 'anon no lee las notas');
reset role;
rollback;
