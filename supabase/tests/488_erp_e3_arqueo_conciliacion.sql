-- ERP · E3 (20280204000100): arqueo de caja, conciliación de banco, partidas y control.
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
insert into auth.users (email) values ('tes487@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes487b@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger487@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com487@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
delete from public.tipos_cambio where fecha between date '2026-11-01' and date '2026-12-31';
insert into public.tipos_cambio (fecha, bs_por_usd) values (date '2026-11-01', 12.05);

-- 1. Estructura y permisos.
select pg_temp.verificar((select count(*) from public.conceptos_financieros where clave_sistema in ('faltante_caja', 'sobrante_caja')) = 2
                     and (select tipo from public.conceptos_financieros where clave_sistema = 'faltante_caja') = 'egreso'
                     and (select tipo from public.conceptos_financieros where clave_sistema = 'sobrante_caja') = 'ingreso',
                         'conceptos «Faltante de caja» (egreso) y «Sobrante de caja» (ingreso)');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.tesoreria_lineas_sin_conciliar(uuid,date)', 'execute')
                     and not has_function_privilege('authenticated', 'public.tesoreria_cuenta_clase(uuid,text)', 'execute')
                     and has_function_privilege('authenticated', 'public.registrar_arqueo(jsonb)', 'execute')
                     and has_function_privilege('authenticated', 'public.guardar_conciliacion(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.tesoreria_control()', 'execute')
                     and not has_table_privilege('authenticated', 'public.tesoreria_arqueos', 'update')
                     and not has_table_privilege('authenticated', 'public.tesoreria_conciliaciones', 'insert')
                     and (select relrowsecurity from pg_class where oid = 'public.tesoreria_partidas_banco'::regclass), 'permisos de E3');

-- 2. Corte, cuentas y saldos iniciales.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(date '2026-11-30');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco Unión 487","moneda":"BOB","ultimos4":"5997","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja Monteagudo 487","moneda":"BOB","fondo_fijo":3000}') as caja \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja sin saldo 487","moneda":"BOB","fondo_fijo":1000}') as caja2 \gset
select public.cargar_saldo_apertura(:'bob', 50000, 'Extracto al 30-nov') \gset
select public.cargar_saldo_apertura(:'caja', 15000, 'Arqueo del 30-nov') \gset
reset role;
select id as c_otros_eg from public.conceptos_financieros where nombre = 'Gastos de oficina y varios' \gset
select id as c_otros_in from public.conceptos_financieros where nombre = 'Otros ingresos' \gset
select public.concepto_sistema('comision_bancaria') as c_comision \gset
select public.tesoreria_centro_codigo('ADM-001') as cc_adm \gset
create function pg_temp.saldo(c uuid) returns numeric language sql as $$ select public.tesoreria_saldo_cuenta(c) $$;

-- Movimientos de la caja el 05-dic: entró 8.500, salió 6.200 (confirmados) y una salida de 300 por revisar.
select public.tesoreria_hecho_modulo('manual', 't487-1', 'entra', :'caja', date '2026-12-05', 8500, :'c_otros_in', :'cc_adm', null, null, null, 'confirmado', 0::smallint, :'tes', :'tes2') as m1 \gset
select public.tesoreria_hecho_modulo('manual', 't487-2', 'sale', :'caja', date '2026-12-05', 6200, :'c_otros_eg', :'cc_adm', null, null, null, 'confirmado', 0::smallint, :'tes', :'tes2') as m2 \gset
select public.tesoreria_hecho_modulo('manual', 't487-3', 'sale', :'caja', date '2026-12-05', 300, :'c_otros_eg', :'cc_adm', null, null, null, 'por_revisar', 0::smallint, :'tes', null) as m3 \gset

-- 3. Arqueo: previo, validaciones y faltante.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select (j ->> 'anterior')::numeric = 15000 and (j ->> 'entra')::numeric = 8500 and (j ->> 'sale')::numeric = 6200
                                 and (j ->> 'esperado')::numeric = 17300 and (j ->> 'pendientes')::int = 1
                            from (select public.tesoreria_arqueo_previo(:'caja', date '2026-12-05') j) x),
                         'debería haber = 15.000 + 8.500 − 6.200 = 17.300; avisa 1 pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select public.tesoreria_arqueo_previo(%L, %L)', :'bob', '2026-12-05')) like '%es de una caja%',
                         'el arqueo es de una caja, no de un banco');
select pg_temp.verificar(pg_temp.error_de(format('select public.tesoreria_arqueo_previo(%L, %L)', :'caja2', '2026-12-05')) like 'Falta el saldo inicial%',
                         'sin saldo inicial no se arquea');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_arqueo(%L)', json_build_object('cuenta_id', :'caja', 'fecha', '2026-11-30',
  'motivo', 'cierre_dia', 'denominaciones', json_build_object('200', 1)))) like '%posterior al corte%', 'no se arquea en fechas del corte');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_arqueo(%L)', json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-05',
  'motivo', 'cierre_dia', 'denominaciones', json_build_object('doscientos', 1)))) like 'Billete no válido%', 'billete no válido');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_arqueo(%L)', json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-05',
  'motivo', 'cierre_dia', 'denominaciones', json_build_object('200', 1.5)))) like '%debe ser entera%', 'billetes enteros');
reset role;
select pg_temp.verificar((select count(*) from public.tesoreria_arqueos where cuenta_id = :'caja') = 0, 'sin explicación no se guarda una diferencia');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_arqueo(%L)', json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-05',
  'motivo', 'cierre_dia', 'denominaciones', json_build_object('200', 60, '100', 40, '50', 20, '20', 10, '10', 4, 'monedas', 10)))) like 'Explique la diferencia%',
  'una diferencia pide explicación');
select public.registrar_arqueo(json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-05', 'motivo', 'cierre_dia',
  'denominaciones', json_build_object('200', 60, '100', 40, '50', 20, '20', 10, '10', 4, '5', 0, 'monedas', 10),
  'explicacion', 'Vuelto mal dado a un cuadrillero', 'responsable_id', :'tes2', 'vence', '2026-12-07')::jsonb) as arq1 \gset
reset role;
select pg_temp.verificar((select contado = 17250 and esperado = 17300 and diferencia = -50 and estado = 'por_resolver' and pendientes = 1
                                 and custodio_id is null and not (denominaciones ? '5') and registrado_por = :'tes'
                            from public.tesoreria_arqueos where id = :'arq1'), 'faltante de Bs 50 por resolver (conteo limpio, sin ceros)');
select pg_temp.verificar(pg_temp.saldo(:'caja') = 17300, 'contar no cambia el libro');

-- 4. Ajuste: por aprobar; quien lo pide no lo aprueba; aprobado, el arqueo queda resuelto.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_arqueo(%L, %L, %L)', :'arq1', 'ajustar', 'corto')) like '%al menos 10 letras%',
                         'resolver pide nota');
select public.resolver_arqueo(:'arq1', 'ajustar', 'No se recuperó el vuelto') as aju \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_arqueo(%L, %L, %L)', :'arq1', 'ajustar', 'Otra vez el ajuste')) like 'Ya hay un ajuste%',
                         'un solo ajuste esperando a la vez');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_operacion_tesoreria(%L)', :'aju')) is not null, 'quien pidió el ajuste no lo aprueba');
reset role;
select pg_temp.verificar((select o.estado = 'por_aprobar' and o.aprobaciones_requeridas = 1 and m.direccion = 'sale' and m.monto = 50
                                 and k.clave_sistema = 'faltante_caja' and m.centro_id = :'cc_adm' and m.fecha_valor = date '2026-12-05'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id
                            join public.conceptos_financieros k on k.id = m.concepto_id where o.id = :'aju'),
                         'ajuste: salida de Bs 50 «Faltante de caja», ADM-001, por aprobar');
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_operacion_tesoreria(:'aju');
reset role;
select pg_temp.verificar((select estado = 'resuelto' and nota_resolucion like 'Ajustado con MOV-%' from public.tesoreria_arqueos where id = :'arq1')
                     and pg_temp.saldo(:'caja') = 17250, 'aprobado: el libro baja a 17.250 y el arqueo queda resuelto');

-- 5. Arqueo que cuadra y sobrante resuelto sin ajuste.
select pg_temp.como(:'tes2');
set role authenticated;
select public.registrar_arqueo(json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-06', 'motivo', 'cambio_custodio',
  'denominaciones', json_build_object('200', 60, '100', 40, '50', 20, '20', 10, '10', 4, 'monedas', 10))::jsonb) as arq2 \gset
select public.registrar_arqueo(json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-06', 'motivo', 'sorpresa',
  'denominaciones', json_build_object('200', 60, '100', 40, '50', 20, '20', 10, '10', 5, 'monedas', 10),
  'explicacion', 'Billete de 10 sin registrar', 'responsable_id', :'tes', 'vence', '2026-12-08')::jsonb) as arq3 \gset
select public.resolver_arqueo(:'arq3', 'sin_ajuste', 'Era el vuelto de un pago, ya devuelto');
reset role;
select pg_temp.verificar((select estado from public.tesoreria_arqueos where id = :'arq2') = 'cuadra'
                     and (select estado = 'resuelto' and ajuste_operacion_id is null from public.tesoreria_arqueos where id = :'arq3')
                     and pg_temp.saldo(:'caja') = 17250, 'cuadra; el sobrante se resuelve sin tocar el libro');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.tesoreria_arqueos_lista(:'caja')) = 3
                     and (select ajuste_estado from public.tesoreria_arqueos_lista(:'caja') where id = :'arq1') = 'confirmado',
                         'la lista muestra los 3 arqueos y el ajuste confirmado');
select pg_temp.verificar(pg_temp.error_de(format('update public.tesoreria_arqueos set contado = 1 where id = %L', :'arq1')) is not null,
                         'un arqueo no se edita');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.tesoreria_arqueo_previo(%L, %L)', :'caja', '2026-12-05')) is not null
                     and pg_temp.error_de('select * from public.tesoreria_control()') is not null
                     and (select count(*) from public.tesoreria_arqueos) = 0, 'el comercial no ve ni registra arqueos');
reset role;

-- 6. Conciliación del banco.
select public.tesoreria_hecho_modulo('manual', 't487-b1', 'entra', :'bob', date '2026-12-06', 72500, :'c_otros_in', :'cc_adm', null, null, null, 'confirmado', 0::smallint, :'tes', :'tes2') as b1 \gset
select public.tesoreria_hecho_modulo('manual', 't487-b2', 'sale', :'bob', date '2026-12-07', 4320, :'c_otros_eg', :'cc_adm', null, null, null, 'confirmado', 0::smallint, :'tes', :'tes2') as b2 \gset
select public.tesoreria_hecho_modulo('manual', 't487-b3', 'sale', :'bob', date '2026-12-08', 20000, :'c_otros_eg', :'cc_adm', null, null, null, 'confirmado', 0::smallint, :'tes', :'tes2') as b3 \gset
select id as l1 from public.tesoreria_movimientos where operacion_id = :'b1' \gset
select id as l2 from public.tesoreria_movimientos where operacion_id = :'b2' \gset
select id as l3 from public.tesoreria_movimientos where operacion_id = :'b3' \gset

select pg_temp.como(:'tes');
set role authenticated;
select public.agregar_partida_banco(json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-08', 'descripcion', 'Comisión por mantenimiento',
  'direccion', 'sale', 'monto', 500, 'responsable_id', :'tes', 'vence', '2026-12-09')::jsonb) as p1 \gset
select public.agregar_partida_banco(json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-08', 'descripcion', 'Depósito sin identificar',
  'direccion', 'entra', 'monto', 3000, 'responsable_id', :'tes2', 'vence', '2026-12-12')::jsonb) as p2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.agregar_partida_banco(%L)', json_build_object('cuenta_id', :'caja', 'fecha', '2026-12-08',
  'descripcion', 'Comisión', 'direccion', 'sale', 'monto', 5, 'responsable_id', :'tes', 'vence', '2026-12-09'))) like '%cuenta de banco%',
  'las partidas son de un banco');
select pg_temp.verificar((select (j ->> 'saldo_libro')::numeric = 98180 and jsonb_array_length(j -> 'lineas') = 3 and jsonb_array_length(j -> 'partidas') = 2
                            from (select public.tesoreria_conciliacion_previa(:'bob', date '2026-12-08') j) x),
                         'previo: libro 98.180 (50.000 + 72.500 − 4.320 − 20.000), 3 líneas y 2 partidas');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_conciliacion(%L)', json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-08',
  'saldo_extracto', 120000, 'marcados', json_build_array(:'l1', :'l2')))) like 'Queda una diferencia sin explicar de Bs -680%',
  'con diferencia no se guarda (dice cuánto falta)');
select public.guardar_conciliacion(json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-08', 'saldo_extracto', 120680,
  'marcados', json_build_array(:'l1', :'l2'))::jsonb) as k1 \gset
reset role;
select pg_temp.verificar((select saldo_libro = 98180 and en_libro_no_banco = 20000 and en_banco_no_libro = 2500 and lineas_abiertas = 1
                                 and partidas_abiertas = 2 and estado = 'por_revisar' from public.tesoreria_conciliaciones where id = :'k1')
                     and (select count(*) from public.tesoreria_movimientos where conciliacion_id = :'k1') = 2
                     and (select count(*) from public.tesoreria_partidas_banco where conciliacion_id = :'k1') = 2,
                         'libro 98.180 + 20.000 (no debitado) + 2.500 (partidas) = extracto 120.680');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_conciliacion(%L)', json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-08',
  'saldo_extracto', 120680))) like '%ya está conciliado%', 'no se concilia dos veces la misma fecha');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_conciliacion(%L)', :'k1')) like 'La revisa otra persona%', 'quien concilia no revisa');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_partida_libro(%L, %L, %L)', :'p1', :'c_otros_in', :'cc_adm')) like '%debe ser de egreso%',
                         'una comisión (salida) va con concepto de egreso');
select public.registrar_partida_libro(:'p1', :'c_comision', :'cc_adm') as op_p1 \gset
select public.cerrar_partida_banco(:'p2', 'El banco revirtió el depósito el 09-dic');
reset role;
select pg_temp.verificar((select estado = 'por_revisar' and origen_ref = 'partida:' || :'p1' from public.tesoreria_operaciones where id = :'op_p1')
                     and (select conciliacion_id from public.tesoreria_movimientos where operacion_id = :'op_p1') = :'k1'
                     and (select estado from public.tesoreria_partidas_banco where id = :'p1') = 'registrada'
                     and (select estado from public.tesoreria_partidas_banco where id = :'p2') = 'cerrada',
                         'la comisión entra al libro por revisar y ya conciliada; el depósito se cierra con motivo');
select pg_temp.como(:'tes2');
set role authenticated;
select public.revisar_conciliacion(:'k1');
select public.revisar_operacion_tesoreria(:'op_p1');
-- 10-dic: el banco ya debitó los 20.000 y cobró la comisión; el depósito se revirtió.
select public.guardar_conciliacion(json_build_object('cuenta_id', :'bob', 'fecha', '2026-12-10', 'saldo_extracto', 97680,
  'marcados', json_build_array(:'l3'))::jsonb) as k2 \gset
reset role;
select pg_temp.verificar((select estado from public.tesoreria_conciliaciones where id = :'k1') = 'revisada'
                     and (select saldo_libro = 97680 and en_libro_no_banco = 0 and en_banco_no_libro = 0 from public.tesoreria_conciliaciones where id = :'k2'),
                         '10-dic: libro 97.680 = extracto, sin partidas');

-- 7. Anular: solo administración o gerencia, solo la última; las líneas vuelven a pendientes.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_conciliacion(%L, %L)', :'k2', 'Extracto equivocado del día')) is not null,
                         'tesorería no anula conciliaciones');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_conciliacion(%L, %L)', :'k1', 'Extracto equivocado del día')) like 'Solo se anula la última%',
                         'solo se anula la última');
select public.anular_conciliacion(:'k2', 'Extracto equivocado del día');
reset role;
select pg_temp.verificar((select conciliacion_id is null from public.tesoreria_movimientos where id = :'l3')
                     and (select estado from public.tesoreria_conciliaciones where id = :'k2') = 'anulada', 'anulada: la línea vuelve a pendiente');

-- 8. Control y plazos.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select clase = 'banco' and ultima = date '2026-12-08' and estado in ('al_dia', 'atrasada', 'atencion') from public.tesoreria_control() where cuenta_id = :'bob')
                     and (select clase = 'caja' and ultima = date '2026-12-06' and por_resolver = 0 from public.tesoreria_control() where cuenta_id = :'caja')
                     and (select estado = 'sin_datos' from public.tesoreria_control() where cuenta_id = :'caja2'),
                         'control: último conciliado y último arqueo por cuenta; sin saldo inicial = sin datos');
select pg_temp.verificar(pg_temp.error_de('select public.guardar_plazos_tesoreria(3, 1)') is not null, 'tesorería no cambia los plazos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_plazos_tesoreria(3, 2);
select pg_temp.verificar(pg_temp.error_de('select public.guardar_plazos_tesoreria(0, 1)') like 'Días para conciliar%', 'plazos con límites');
reset role;
select pg_temp.verificar((public.tesoreria_plazos() ->> 'dias_conciliacion')::int = 3, 'gerencia cambia los plazos');

rollback;
