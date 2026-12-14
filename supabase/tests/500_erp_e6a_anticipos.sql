-- ERP · E6a (20280209000100): anticipos a proveedores (dos aprobaciones, salida al libro por revisar, aplicar a una
-- factura sin mover la caja, devolución, anulación) y saldo unificado de anticipos.
-- Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('tes500@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes2500@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('adm500@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger500@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
delete from public.tipos_cambio where fecha >= current_date - 90;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 90, 6.96);
update public.configuracion set valor = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb where clave = 'tesoreria_limites';
update public.configuracion set valor = '[]'::jsonb where clave = 'tesoreria_propietarios';
insert into public.terceros (nombre, documento) values ('Sacos 500', '5000001') returning id as pa \gset
insert into public.terceros (nombre, documento) values ('Taller 500', '5000002') returning id as pb \gset
select id as egr from public.conceptos_financieros where nombre = 'Sacos y envases' \gset
select id as cen from public.centros_costo where codigo = 'MAN-001' \gset
select id as kant from public.conceptos_financieros where clave_sistema = 'anticipo_proveedor' \gset
select id as kdev from public.conceptos_financieros where clave_sistema = 'devolucion_anticipo' \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.cxp_anticipos'::regclass,
                           'public.cxp_anticipo_aprobaciones'::regclass, 'public.cxp_anticipo_aplicaciones'::regclass,
                           'public.cxp_anticipo_devoluciones'::regclass)), 'RLS en las 4 tablas nuevas');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.registrar_anticipo_cxp(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.registrar_anticipo_cxp(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxp_anticipo_entregar(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxp_anticipo_saldo(uuid)', 'execute')
                     and not has_table_privilege('authenticated', 'public.cxp_anticipos', 'insert'), 'permisos de E6a');
select pg_temp.verificar((select count(*) = 2 from public.conceptos_financieros where clave_sistema in ('anticipo_proveedor', 'devolucion_anticipo')
                           and ((clave_sistema = 'anticipo_proveedor' and tipo = 'egreso') or (clave_sistema = 'devolucion_anticipo' and tipo = 'ingreso'))),
                         'conceptos del sistema: egreso del anticipo e ingreso de la devolución');

-- 2. Corte hace 30 días; cuentas.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(current_date - 30);
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco 500","moneda":"BOB","ultimos4":"5000","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco USD 500","moneda":"USD","ultimos4":"5001","uso":"cobros_pagos"}') as usd \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja 500","moneda":"BOB","fondo_fijo":3000}') as caja \gset

-- 3. Validaciones al registrar.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', %L, 'finalidad', 'Sacos', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date - 40, 'monto', 100))$q$, :'pa', :'bob')) like '%saldo de apertura%',
                         'hasta el corte: no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', %L, 'finalidad', 'Sacos', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'monto', 100))$q$, :'pa', :'caja')) like '%pasa por un banco%',
                         'transferencia no sale de una caja');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', %L, 'finalidad', 'abc', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'monto', 100))$q$, :'pa', :'bob')) like '%para qué es el anticipo%',
                         'pide la finalidad');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', %L, 'finalidad', '20.000 sacos', 'entrega_esperada', current_date - 3, 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'monto', 100))$q$, :'pa', :'bob')) like '%entrega esperada%',
                         'entrega antes del anticipo: no');

-- 4. Anticipo de Bs 40.000 a Sacos: siempre dos aprobaciones, ninguna de quien registró.
select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', :'pa', 'finalidad', '20.000 sacos de 50 kg', 'entrega_esperada', current_date + 5,
  'centro_id', :'cen', 'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date - 2, 'monto', 40000, 'referencia', 'TRX-500')) as a1 \gset
select public.registrar_anticipo_cxp(jsonb_build_object('tercero_id', :'pa', 'finalidad', 'Anticipo chico de prueba', 'cuenta_id', :'bob',
  'medio', 'transferencia', 'fecha', current_date - 1, 'monto', 500)) as a2 \gset
select pg_temp.verificar((select aprobaciones_requeridas = 2 and not requiere_propietario and numero like 'ANP-____-____' and estado = 'por_aprobar'
                            from public.cxp_anticipos where id = :'a1'), 'anticipo por aprobar con 2 aprobaciones');
select pg_temp.verificar((select aprobaciones_requeridas = 2 from public.cxp_anticipos where id = :'a2'), 'aun pequeño, todo anticipo pide 2');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_anticipo_cxp(%L)', :'a1')) like 'Aprueban administración o gerencia%',
                         'tesorería no aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_anticipo_cxp(:'a1') = 'falta_otra', 'primera aprobación: falta otra');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_anticipo_cxp(%L)', :'a1')) like 'Usted ya lo aprobó%', 'la misma persona no aprueba dos veces');
select pg_temp.verificar((select estado = 'por_aprobar' and operacion_id is null from public.cxp_anticipos where id = :'a1'), 'con una aprobación no sale el dinero');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.aprobar_anticipo_cxp(:'a1') = 'entregado', 'segunda aprobación: entregado');
select operacion_id as op1 from public.cxp_anticipos where id = :'a1' \gset
select pg_temp.verificar((select o.estado = 'por_revisar' and o.origen = 'cxp' and o.origen_ref = 'anticipo:' || :'a1'
                            and m.direccion = 'sale' and m.monto = 40000 and m.concepto_id = :'kant' and m.centro_id = :'cen'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id where o.id = :'op1'),
                         'sale al libro por revisar con concepto Anticipos a proveedores');
select pg_temp.verificar((select count(*) = 1 from public.tesoreria_origenes(array[:'op1']::uuid[]) where ruta like '/tesoreria/anticipos#ANP-%'),
                         'el libro enlaza al anticipo');
select public.rechazar_anticipo_cxp(:'a2', 'Se pidió por error, no corresponde');
select pg_temp.verificar((select estado = 'rechazado' and operacion_id is null from public.cxp_anticipos where id = :'a2'), 'rechazado: no sale dinero');
reset role;

-- 5. Factura de Sacos por 125.000 en 2 cuotas; aplicar el anticipo rebaja la deuda sin mover la caja.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pa', 'tipo', 'factura', 'numero_proveedor', 'F4512', 'fecha', current_date - 1,
  'moneda', 'BOB', 'monto', 125000, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(
    jsonb_build_object('monto', 25000, 'vence', current_date + 1), jsonb_build_object('monto', 100000, 'vence', current_date + 30)))) as df \gset
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pb', 'tipo', 'factura', 'numero_proveedor', 'T1', 'fecha', current_date - 1,
  'moneda', 'BOB', 'monto', 800, 'concepto_id', :'egr', 'centro_id', :'cen', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 800, 'vence', current_date + 1)))) as dt \gset
select id as q1 from public.cxp_cuotas where documento_id = :'df' and monto = 25000 \gset
select id as q2 from public.cxp_cuotas where documento_id = :'df' and monto = 100000 \gset
select id as qt from public.cxp_cuotas where documento_id = :'dt' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_anticipo_cxp(%L, %L, 1000)', :'a1', :'q1')) like '%no está aprobado%',
                         'a un documento sin aprobar: no');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_documento_cxp(:'df');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.aprobar_documento_cxp(:'df');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select count(*) as movs_antes from public.tesoreria_movimientos \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_anticipo_cxp(%L, %L, 100)', :'a1', :'qt')) like '%de otro tercero%',
                         'a otro tercero: no');
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_anticipo_cxp(%L, %L, 25001)', :'a1', :'q1')) like '%no se aplica más%',
                         'no más que la cuota');
select public.aplicar_anticipo_cxp(:'a1', :'q1', 25000) as ap1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_anticipo_cxp(%L, %L, 15001)', :'a1', :'q2')) like '%quedan 15%no se aplica más%',
                         'no más que lo que queda del anticipo');
select public.aplicar_anticipo_cxp(:'a1', :'q2', 15000) as ap2 \gset
select pg_temp.verificar((select count(*) = :movs_antes from public.tesoreria_movimientos), 'aplicar no mueve la caja');
select pg_temp.verificar((select sum(saldo) = 85000 from public.cxp_cuotas_saldo(current_date, :'pa')), 'queda por pagar 85.000 (125.000 − 40.000)');
select pg_temp.verificar((select saldo = 0 and aplicado = 40000 from public.cxp_anticipos_lista() where anticipo_id = :'a1'), 'el anticipo queda en 0');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_anticipo_cxp(%L, %L)', :'a1', 'Prueba de anular con aplicaciones')) like 'Anulan administración o gerencia%',
                         'tesorería no anula uno entregado');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_documento_cxp(%L, %L)', :'df', 'Prueba con anticipo aplicado')) like '%ya tiene pagos%',
                         'un documento con anticipo aplicado no se anula');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_anticipo_cxp(%L, %L)', :'a1', 'Prueba de anular con aplicaciones')) like '%quite primero%',
                         'con aplicaciones no se anula');
select public.quitar_aplicacion_anticipo_cxp(:'ap2', 'Se aplicó a la cuota equivocada');
select pg_temp.verificar((select saldo = 15000 from public.cxp_anticipos_lista() where anticipo_id = :'a1')
                     and (select sum(saldo) = 100000 from public.cxp_cuotas_saldo(current_date, :'pa')), 'quitar la aplicación devuelve el saldo');
reset role;

-- 6. Devolución de 5.000 a la caja (efectivo): entra al libro por revisar; idempotente; no más que el saldo.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.devolver_anticipo_cxp(jsonb_build_object('clave', 'k500-usd', 'anticipo_id', %L, 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'monto', 100))$q$, :'a1', :'usd')) like '%cuenta en esa moneda%',
                         'devolución en otra moneda: no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.devolver_anticipo_cxp(jsonb_build_object('clave', 'k500-mas', 'anticipo_id', %L, 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date, 'monto', 15001))$q$, :'a1', :'caja')) like '%no se devuelve más%',
                         'no más que el saldo del anticipo');
select public.devolver_anticipo_cxp(jsonb_build_object('clave', 'k500-dev1', 'anticipo_id', :'a1', 'cuenta_id', :'caja', 'medio', 'efectivo',
  'fecha', current_date, 'monto', 5000)) as dv1 \gset
select pg_temp.verificar(public.devolver_anticipo_cxp(jsonb_build_object('clave', 'k500-dev1', 'anticipo_id', :'a1', 'cuenta_id', :'caja', 'medio', 'efectivo',
  'fecha', current_date, 'monto', 5000)) = :'dv1', 'mismo envío dos veces: una sola devolución');
select operacion_id as opd from public.cxp_anticipo_devoluciones where id = :'dv1' \gset
select pg_temp.verificar((select o.estado = 'por_revisar' and m.direccion = 'entra' and m.monto = 5000 and m.concepto_id = :'kdev'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id where o.id = :'opd'),
                         'la devolución entra al libro por revisar');
select pg_temp.verificar((select saldo = 10000 and devuelto = 5000 from public.cxp_anticipos_lista() where anticipo_id = :'a1'), 'queda 10.000 por aplicar');
select pg_temp.verificar((select count(*) = 3 from public.cxp_anticipo_movimientos(:'a1')), 'movimientos del anticipo: 2 aplicaciones y 1 devolución');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_operacion_tesoreria(%L)', :'opd')) like 'Lo revisa otra persona%', 'quien registró no revisa');
select public.anular_devolucion_anticipo_cxp(:'dv1', 'Se registró en la caja equivocada');
select pg_temp.verificar((select estado = 'rechazado' from public.tesoreria_operaciones where id = :'opd')
                     and (select saldo = 15000 from public.cxp_anticipos_lista() where anticipo_id = :'a1'), 'anular la devolución pendiente: sin efecto y el saldo vuelve');
reset role;

-- 7. Saldo unificado y atraso de entrega.
update public.cxp_anticipos set entrega_esperada = current_date - 3 where id = :'a1';
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select dias_atraso = 3 from public.cxp_anticipos_lista() where anticipo_id = :'a1'), 'entrega vencida: 3 días de atraso');
select pg_temp.verificar((select count(*) = 1 and sum(saldo) = 15000 from public.anticipos_unificados() where origen = 'cxp'), 'saldo unificado: el anticipo de Por pagar');
select pg_temp.verificar(not exists (select 1 from public.anticipos_unificados() where origen = 'estiba'), 'tesorería no ve el dinero de estiba');
reset role;

-- 8. Anular un anticipo entregado sin aplicaciones: el libro se corrige solo.
select pg_temp.como(:'ger');
set role authenticated;
select public.quitar_aplicacion_anticipo_cxp(:'ap1', 'Prueba: dejar el anticipo sin aplicaciones');
select public.revisar_operacion_tesoreria(:'op1');
select public.anular_anticipo_cxp(:'a1', 'El proveedor no entregará los sacos');
select pg_temp.verificar((select estado = 'anulado' from public.cxp_anticipos where id = :'a1')
                     and (select estado = 'anulado' from public.tesoreria_operaciones where id = :'op1')
                     and exists (select 1 from public.tesoreria_operaciones where reversa_de = :'op1' and estado = 'confirmado'),
                         'anulado confirmado: queda una reversa en el libro');
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_anticipo_cxp(%L, %L, 10)', :'a1', :'q1')) like '%ya entregado%', 'anulado no se aplica');
reset role;

-- 9. Bitácora.
select pg_temp.verificar((select count(*) >= 9 from public.tesoreria_bitacora where entidad = 'cxp_anticipo'), 'bitácora de anticipos');

rollback;
