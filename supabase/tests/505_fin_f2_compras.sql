-- Finanzas · F2 (20280222000100): orden de compra → recepción → factura con cotejo de tres vías.
-- Firmas por monto (gerencia desde Bs 20.000; el propietario firma último desde Bs 100.000), recepción con tolerancia,
-- factura que cuadra queda aprobada y en el libro; la que no cuadra queda por aprobar con la causa; recibido sin facturar.
-- Todo dentro de una transacción que se deshace.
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
-- ¿Falla la sentencia? (devuelve el mensaje o null)
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 30, 6.96);
insert into auth.users (email) values ('tes505@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('ger505@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('pro505@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('log505@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'ger', :'pro');
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
delete from public.configuracion where clave = 'tesoreria_propietarios';
insert into public.configuracion (clave, valor) values ('tesoreria_propietarios', jsonb_build_array(:'pro'::text));
insert into public.terceros (nombre, documento) values ('Sacos 505', '5050001') returning id as tsac \gset
select id as kon from public.conceptos_financieros where codigo = 'EGR-04' \gset
select id as cen from public.centros_costo where activo order by codigo limit 1 \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.ordenes_compra'::regclass,
                           'public.oc_lineas'::regclass, 'public.oc_recepciones'::regclass, 'public.oc_facturado'::regclass,
                           'public.oc_firmas'::regclass)), 'RLS en las tablas de compras');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.ordenes_compra', 'insert')
                     and not has_function_privilege('anon', 'public.registrar_orden_compra(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.oc_cotejar(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.registrar_factura_oc(uuid,jsonb)', 'execute'),
                         'solo se escribe por las funciones');

-- 2. Órdenes: firmas según el monto.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_orden_compra(jsonb_build_object('tercero_id', :'tsac', 'categoria', 'sacos', 'fecha', current_date - 5,
         'moneda', 'BOB', 'concepto_id', :'kon', 'centro_id', :'cen', 'plazo_dias', 15,
         'lineas', jsonb_build_array(jsonb_build_object('descripcion', 'Saco de polipropileno 50 kg', 'unidad', 'unidad',
                                                        'cantidad', 100, 'precio', 5)))) as oc1 \gset
select pg_temp.verificar((select estado = 'aprobada' and total = 500 and firmas_requeridas = 0 and numero like 'OC-%'
                            from public.ordenes_compra where id = :'oc1'), 'orden de Bs 500: aprobada sin firma');
select public.registrar_orden_compra(jsonb_build_object('tercero_id', :'tsac', 'categoria', 'sacos', 'moneda', 'BOB',
         'concepto_id', :'kon', 'centro_id', :'cen',
         'lineas', jsonb_build_array(jsonb_build_object('descripcion', 'Saco 50 kg', 'unidad', 'unidad', 'cantidad', 6000, 'precio', 5)))) as oc2 \gset
select public.registrar_orden_compra(jsonb_build_object('tercero_id', :'tsac', 'categoria', 'sacos', 'moneda', 'USD',
         'concepto_id', :'kon', 'centro_id', :'cen',
         'lineas', jsonb_build_array(jsonb_build_object('descripcion', 'Saco 50 kg', 'unidad', 'unidad', 'cantidad', 30000, 'precio', 0.5)))) as oc3 \gset
select pg_temp.verificar((select firmas_requeridas = 1 and not requiere_propietario and estado = 'por_firmar'
                            from public.ordenes_compra where id = :'oc2'), 'orden de Bs 30.000: una firma de gerencia');
select pg_temp.verificar((select firmas_requeridas = 2 and requiere_propietario and equivalente_bs = 104400
                            from public.ordenes_compra where id = :'oc3'), 'orden de USD 15.000 (Bs 104.400): gerencia y propietario');
select pg_temp.verificar(pg_temp.falla(format('select public.firmar_orden_compra(%L)', :'oc2')) like 'Firman%',
                         'tesorería no firma');
select pg_temp.verificar(pg_temp.falla(format('select public.registrar_recepcion_oc(%L, %L)', :'oc2',
                           '{"lineas": []}')) like '%todavía no está firmada%', 'no se recibe contra una orden sin firmar');
reset role;

select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.firmar_orden_compra(:'oc2') = 'aprobada', 'gerencia firma la de Bs 30.000');
select coalesce(pg_temp.falla(format('select public.firmar_orden_compra(%L)', :'oc3')), '') as err_firma \gset
select pg_temp.verificar(:'err_firma' = '' and (select estado from public.ordenes_compra where id = :'oc3') = 'por_firmar',
                         'la de Bs 104.400 con una firma sigue por firmar');
reset role;
-- Otra persona de gerencia que no es el propietario no puede dar la última firma.
insert into auth.users (email) values ('ger2505@reynales.test') returning id as ger2 \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger2';
select pg_temp.como(:'ger2');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.firmar_orden_compra(%L)', :'oc3')) like '%la da el propietario%',
                         'desde Bs 100.000 la última firma es del propietario');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(public.firmar_orden_compra(:'oc3') = 'aprobada', 'el propietario firma y queda aprobada');
reset role;

-- 3. Recepción con tolerancia del 5 %.
select id as l1 from public.oc_lineas where orden_id = :'oc1' \gset
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_recepcion_oc(:'oc1', jsonb_build_object('fecha', current_date - 3,
         'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'cantidad', 60)))) \gset
select pg_temp.verificar(pg_temp.falla(format('select public.registrar_recepcion_oc(%L, %L)', :'oc1',
                           jsonb_build_object('lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'cantidad', 50))))) like '%más de lo pedido%',
                         'no se recibe más de lo pedido más la tolerancia');
select public.registrar_recepcion_oc(:'oc1', jsonb_build_object('fecha', current_date - 2,
         'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'cantidad', 40)))) \gset
select pg_temp.verificar((select monto = 500 and pendiente = 100 from public.fin_recibido_sin_facturar() where orden_id = :'oc1'),
                         'recibido sin facturar: 100 sacos, Bs 500');
select pg_temp.verificar((select avance = 'recibida' and recibido_monto = 500 from public.fin_ordenes_compra() where id = :'oc1'),
                         'la orden figura recibida');

-- 4. Factura que cuadra: aprobada sin otra firma y en el libro de partidas.
select public.registrar_factura_oc(:'oc1', jsonb_build_object('numero_proveedor', 'FAC-505-1', 'fecha', current_date - 1, 'monto', 300,
         'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'cantidad', 60)))) as f1 \gset
reset role;
select pg_temp.verificar((select estado = 'aprobado' and cotejo = 'cuadra' and orden_id = :'oc1' and acuerdo = (select numero from public.ordenes_compra where id = :'oc1')
                            from public.cxp_documentos where id = :'f1'), 'la factura que cuadra queda aprobada');
select pg_temp.verificar((select sum(p.saldo) = 300 and bool_and(p.lado = 'pagar' and p.clase = 'factura_proveedor' and p.tercero_id = :'tsac'
                                 and p.vence_el = current_date - 1 + 15)
                            from public.partidas p join public.cxp_cuotas q on q.id = p.origen_id
                           where p.origen_tabla = 'cxp_cuotas' and q.documento_id = :'f1'),
                         'la deuda nace con la factura: Bs 300 por pagar, vence con el plazo de la orden');
select pg_temp.verificar((select monto = 200 from public.fin_recibido_sin_facturar() where orden_id = :'oc1'),
                         'recibido sin facturar baja a Bs 200');

-- 5. Factura que no cuadra: más de lo recibido y precio más alto → por aprobar con la causa.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_factura_oc(:'oc1', jsonb_build_object('numero_proveedor', 'FAC-505-2', 'fecha', current_date - 1, 'monto', 275,
         'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l1', 'cantidad', 50, 'precio', 5.5)))) as f2 \gset
reset role;
select pg_temp.verificar((select estado = 'por_aprobar' and cotejo = 'no_cuadra' and aprobaciones_requeridas >= 1
                                 and cotejo_detalle like '%recibido 100%' and cotejo_detalle like '%precio 5_50 y en la orden 5_00%'
                            from public.cxp_documentos where id = :'f2'), 'la que no cuadra queda por aprobar con la causa');

-- 6. Lo que no se puede deshacer sin orden.
select pg_temp.como(:'tes');
set role authenticated;
select id as r2 from public.oc_recepciones where linea_id = :'l1' and cantidad = 40 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.anular_recepcion_oc(%L, %L)', :'r2', 'prueba')) like '%ya está facturada%',
                         'no se anula una recepción ya facturada');
select pg_temp.verificar(pg_temp.falla(format('select public.anular_orden_compra(%L, %L)', :'oc1', 'prueba')) like '%tiene recepciones%',
                         'no se anula una orden con recepciones');
select coalesce(pg_temp.falla(format('select public.anular_orden_compra(%L, %L)', :'oc2', 'prueba')), '') as err_anular \gset
select pg_temp.verificar(:'err_anular' = '' and (select estado from public.ordenes_compra where id = :'oc2') = 'anulada',
                         'una orden sin movimientos se anula');
reset role;

-- 7. Logística no ve compras.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.ordenes_compra) and (select count(*) = 0 from public.fin_recibido_sin_facturar()),
                         'logística no ve las compras');
select pg_temp.verificar(pg_temp.falla(format('select public.registrar_recepcion_oc(%L, %L)', :'oc1', '{"lineas": []}')) like 'Registran%',
                         'logística no registra recepciones');
reset role;
select pg_temp.verificar((select count(*) = 0 from public.fin_sinc_errores where en > now() - interval '1 hour'), 'sin errores de sincronización');
rollback;
