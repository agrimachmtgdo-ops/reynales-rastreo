-- ERP · E6b (20280220000100): fondos por rendir (aprobación, entrega al libro, rendición por comprobante con devolución,
-- revisión por otra persona, reintegro, atraso que bloquea otro fondo) y caja chica de fondo fijo (tope por gasto,
-- observados que esperan, rendición semanal, gastos confirmados y reposición banco → caja).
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
insert into auth.users (email) values ('tes502@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes2502@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger502@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
delete from public.tipos_cambio where fecha >= current_date - 90;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 90, 6.96);
update public.configuracion set valor = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb where clave = 'tesoreria_limites';
update public.configuracion set valor = '[]'::jsonb where clave = 'tesoreria_propietarios';
update public.configuracion set valor = '{"tope_gasto": 500, "dias_rendicion": 7}'::jsonb where clave = 'tesoreria_caja_chica';
insert into public.terceros (nombre, tipo_persona) values ('Carlos Quispe 502', 'natural') returning id as cq \gset
insert into public.terceros (nombre, tipo_persona) values ('Ana Flores 502', 'natural') returning id as af \gset
select id as egr from public.conceptos_financieros where nombre = 'Gastos de oficina y varios' \gset
select id as egr2 from public.conceptos_financieros where tipo = 'egreso' and clave_sistema is null and activo and nombre <> 'Gastos de oficina y varios' order by orden limit 1 \gset
select id as ing from public.conceptos_financieros where nombre = 'Otros ingresos' \gset
select public.tesoreria_centro_codigo('MAN-001') as cen \gset
select public.tesoreria_centro_codigo('LOG-001') as cen2 \gset
select public.concepto_sistema('fondo_por_rendir') as kfon \gset
select public.concepto_sistema('devolucion_fondo') as kdev \gset
select public.concepto_sistema('transferencia_propia') as ktrf \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where oid in ('public.fondos_rendir'::regclass,
                           'public.fondos_rendir_aprobaciones'::regclass, 'public.fondos_rendir_gastos'::regclass,
                           'public.caja_chica_gastos'::regclass, 'public.caja_chica_rendiciones'::regclass)), 'RLS en las 5 tablas nuevas');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.registrar_fondo_rendir(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.registrar_gasto_caja(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.fondo_entregar(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.tesoreria_transferencia_modulo(text,text,uuid,uuid,date,numeric,text,text,uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.caja_efectivo_previsto(uuid)', 'execute')
                     and not has_table_privilege('authenticated', 'public.caja_chica_gastos', 'insert')
                     and not has_table_privilege('authenticated', 'public.fondos_rendir_gastos', 'delete'), 'permisos de E6b');
select pg_temp.verificar((select count(*) = 2 from public.conceptos_financieros
                           where (clave_sistema = 'fondo_por_rendir' and tipo = 'egreso') or (clave_sistema = 'devolucion_fondo' and tipo = 'ingreso')),
                         'conceptos del sistema: entrega (egreso) y devolución (ingreso)');

-- 2. Corte hace 30 días; banco y caja chica con saldo inicial.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_fecha_corte(current_date - 30);
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_cuenta_dinero(null, '{"clase":"banco","nombre":"Banco 502","moneda":"BOB","ultimos4":"5020","uso":"cobros_pagos"}') as bob \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja chica 502","moneda":"BOB","fondo_fijo":3000}') as caja \gset
select public.guardar_cuenta_dinero(null, '{"clase":"caja","nombre":"Caja sin fondo 502","moneda":"BOB"}') as caja2 \gset
select public.cargar_saldo_apertura(:'bob', 50000, 'Extracto 502') \gset
select public.cargar_saldo_apertura(:'caja', 3000, 'Arqueo 502') \gset

-- 3. Fondo por rendir: validaciones.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', %L, 'finalidad', 'Viaje', 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date - 40, 'rinde_hasta', current_date, 'monto', 100))$q$, :'cq', :'caja')) like '%saldo de apertura%',
                         'hasta el corte: no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', %L, 'finalidad', 'Repuestos del viaje', 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date - 1, 'monto', 100))$q$, :'cq', :'caja')) like '%hasta cuándo%',
                         'pide el plazo para rendir');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', %L, 'finalidad', 'Repuestos del viaje', 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date - 1, 'rinde_hasta', current_date + 5, 'monto', 100))$q$, :'cq', :'bob')) like '%sale de una caja%',
                         'efectivo sale de una caja');

-- 4. Fondo de Bs 5.000 a Carlos (efectivo de banco no: transferencia). Lo aprueba otra persona; sale al libro por revisar.
select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', :'cq', 'finalidad', 'Repuestos y combustible del viaje a Santa Cruz',
  'centro_id', :'cen', 'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date - 6, 'rinde_hasta', current_date + 2, 'monto', 5000)) as f1 \gset
select pg_temp.verificar((select numero like 'FPR-____-____' and estado = 'por_aprobar' and aprobaciones_requeridas = 1 from public.fondos_rendir where id = :'f1'),
                         'fondo por aprobar con 1 aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_fondo_rendir(%L)', :'f1')) like 'Aprueban administración o gerencia%', 'tesorería no aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_fondo_rendir(:'f1') = 'entregado', 'aprobado: entregado');
select operacion_id as op_f1 from public.fondos_rendir where id = :'f1' \gset
select pg_temp.verificar((select o.estado = 'por_revisar' and o.origen = 'fondos' and o.origen_ref = 'fondo:' || :'f1' and m.direccion = 'sale'
                            and m.monto = 5000 and m.concepto_id = :'kfon' and m.centro_id = :'cen' and o.tercero_id = :'cq'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id where o.id = :'op_f1'),
                         'sale al libro por revisar con «Fondos entregados por rendir»');
select pg_temp.verificar((select ruta like '/tesoreria/fondos#FPR-%' from public.tesoreria_origenes(array[:'op_f1']::uuid[])), 'el libro enlaza al fondo');
select pg_temp.verificar(pg_temp.error_de(format('update public.tesoreria_operaciones set estado = %L, motivo_anulacion = %L where id = %L', 'anulado', 'x', :'op_f1')) is not null,
                         'el libro no anula lo que viene de fondos');
reset role;

-- 5. Rendición: comprobantes con concepto y centro; sin foto queda observado y no se envía.
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', :'f1', 'fecha', current_date - 5, 'comprobante', 'Fac. 881 Repuestos Oriente',
  'tipo_doc', 'factura', 'concepto_id', :'egr', 'monto', 2500, 'foto_ruta', 'fon/2027/a.jpg')) as g1 \gset
select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', :'f1', 'fecha', current_date - 4, 'comprobante', 'Fac. 30211 Combustible',
  'tipo_doc', 'factura', 'concepto_id', :'egr2', 'centro_id', :'cen2', 'monto', 800, 'foto_ruta', 'fon/2027/b.jpg')) as g2 \gset
select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', :'f1', 'fecha', current_date - 4, 'comprobante', 'Recibo transporte de carga',
  'tipo_doc', 'recibo', 'concepto_id', :'egr', 'monto', 400)) as g3 \gset
select pg_temp.verificar((select centro_id = :'cen' from public.fondos_rendir_gastos where id = :'g1'), 'sin centro toma el del fondo');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', %L, 'fecha', current_date - 9, 'comprobante', 'Fac. vieja', 'concepto_id', %L, 'monto', 10))$q$, :'f1', :'egr')) like '%antes de la entrega%',
                         'gasto antes de la entrega: no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', %L, 'fecha', current_date - 4, 'comprobante', 'Otro ingreso', 'concepto_id', %L, 'monto', 10))$q$, :'f1', :'ing')) like '%no es de gasto%',
                         'el concepto debe ser de gasto');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', %L, 'devolucion_monto', 1300, 'devolucion_cuenta_id', %L, 'devolucion_medio', 'efectivo', 'devolucion_fecha', current_date - 1))$q$, :'f1', :'caja')) like '%sin foto%',
                         'comprobante sin foto: no se envía');
select public.guardar_gasto_fondo(jsonb_build_object('id', :'g3', 'fecha', current_date - 4, 'comprobante', 'Recibo transporte de carga',
  'tipo_doc', 'recibo', 'concepto_id', :'egr', 'monto', 400, 'foto_ruta', 'fon/2027/c.jpg'));
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', %L, 'devolucion_monto', 1000, 'devolucion_cuenta_id', %L, 'devolucion_medio', 'efectivo', 'devolucion_fecha', current_date - 1))$q$, :'f1', :'caja')) like '%faltan 300%',
                         'gastos + devolución deben cubrir lo entregado');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', %L, 'devolucion_monto', 1300, 'devolucion_cuenta_id', %L, 'devolucion_medio', 'transferencia', 'devolucion_fecha', current_date - 1))$q$, :'f1', :'caja')) like '%pasa por un banco%',
                         'devolución por transferencia entra a un banco');
select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', :'f1', 'devolucion_monto', 1300, 'devolucion_cuenta_id', :'caja',
  'devolucion_medio', 'efectivo', 'devolucion_fecha', current_date - 1));
select pg_temp.verificar((select estado = 'en_revision' and devolucion_monto = 1300 and reintegro = 0 from public.fondos_rendir where id = :'f1'),
                         '2.500 + 800 + 400 + devolución 1.300 = 5.000: en revisión');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_rendicion_fondo(%L)', :'f1')) like '%otra persona%', 'quien la envió no la aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.quitar_gasto_fondo(%L)', :'g1')) like '%ya se envió%', 'en revisión no se quitan comprobantes');
reset role;
-- La otra persona la observa: vuelve; se reenvía y se aprueba.
select pg_temp.como(:'tes2');
set role authenticated;
select public.observar_rendicion_fondo(:'f1', 'Falta la firma del recibo de transporte');
select pg_temp.verificar((select estado = 'entregado' and observacion like 'Falta la firma%' and devolucion_monto = 0 from public.fondos_rendir where id = :'f1'),
                         'observada: vuelve a entregado con la nota');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', :'f1', 'devolucion_monto', 1300, 'devolucion_cuenta_id', :'caja',
  'devolucion_medio', 'efectivo', 'devolucion_fecha', current_date - 1));
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select public.aprobar_rendicion_fondo(:'f1');
select devolucion_operacion_id as op_dev from public.fondos_rendir where id = :'f1' \gset
select pg_temp.verificar((select estado = 'cerrado' and revisado_por = :'tes2' from public.fondos_rendir where id = :'f1'), 'aprobada: el fondo se cierra');
select pg_temp.verificar((select o.estado = 'por_revisar' and m.cuenta_id = :'caja' and m.direccion = 'entra' and m.monto = 1300 and m.concepto_id = :'kdev'
                            from public.tesoreria_operaciones o join public.tesoreria_movimientos m on m.operacion_id = o.id where o.id = :'op_dev'),
                         'la devolución entra a la caja por revisar');
select pg_temp.verificar((select count(*) = 3 and sum(monto) = 3700 from public.fondo_gastos(:'f1')), 'detalle de la rendición: 3.700 en gastos');
reset role;

-- 6. Reintegro: gastó de más.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', :'af', 'finalidad', 'Peajes y viáticos de la semana',
  'cuenta_id', :'caja', 'medio', 'efectivo', 'fecha', current_date - 3, 'rinde_hasta', current_date + 4, 'monto', 600)) as f2 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_fondo_rendir(:'f2');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.guardar_gasto_fondo(jsonb_build_object('fondo_id', :'f2', 'fecha', current_date - 2, 'comprobante', 'Peajes ida y vuelta',
  'tipo_doc', 'recibo', 'concepto_id', :'egr', 'centro_id', :'cen2', 'monto', 750, 'foto_ruta', 'fon/2027/d.jpg'));
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', %L, 'devolucion_monto', 50, 'devolucion_cuenta_id', %L, 'devolucion_medio', 'efectivo', 'devolucion_fecha', current_date))$q$, :'f2', :'caja')) like '%nada que devolver%',
                         'gastó de más: no hay devolución');
select public.enviar_rendicion_fondo(jsonb_build_object('fondo_id', :'f2'));
select pg_temp.verificar((select reintegro = 150 from public.fondos_rendir where id = :'f2'), 'reintegro de 150');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select public.aprobar_rendicion_fondo(:'f2');
select public.pagar_reintegro_fondo(jsonb_build_object('fondo_id', :'f2', 'cuenta_id', :'caja', 'medio', 'efectivo', 'fecha', current_date)) as op_rei \gset
select pg_temp.verificar((select m.direccion = 'sale' and m.monto = 150 and m.concepto_id = :'kfon' from public.tesoreria_movimientos m where m.operacion_id = :'op_rei'),
                         'el reintegro sale por revisar');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.pagar_reintegro_fondo(jsonb_build_object('fondo_id', %L, 'cuenta_id', %L, 'medio', 'efectivo', 'fecha', current_date))$q$, :'f2', :'caja')) like '%ya se pagó%',
                         'el reintegro se paga una sola vez');
reset role;

-- 7. Atraso: un fondo vencido sin rendir bloquea otro al mismo custodio.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', :'af', 'finalidad', 'Viáticos atrasados de prueba',
  'cuenta_id', :'bob', 'medio', 'transferencia', 'fecha', current_date - 10, 'rinde_hasta', current_date - 3, 'monto', 1200)) as f3 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_fondo_rendir(:'f3');
select pg_temp.verificar((select dias_atraso = 3 from public.fondos_rendir_lista() where fondo_id = :'f3'), 'la lista marca 3 días de atraso');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_fondo_rendir(jsonb_build_object('tercero_id', %L, 'finalidad', 'Otro fondo para Ana', 'cuenta_id', %L, 'medio', 'transferencia', 'fecha', current_date, 'rinde_hasta', current_date + 3, 'monto', 100))$q$, :'af', :'bob')) like '%atrasado%',
                         'con un fondo atrasado no se entrega otro');
select public.anular_fondo_rendir(:'f3', 'Se entregó por error, el dinero volvió');
select pg_temp.verificar((select estado = 'anulado' from public.fondos_rendir where id = :'f3')
                     and (select o.estado = 'rechazado' from public.tesoreria_operaciones o join public.fondos_rendir f on f.operacion_id = o.id where f.id = :'f3'),
                         'anulado sin gastos: el libro lo retira');
reset role;

-- 8. Caja chica: tope, observados, efectivo disponible.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-x0', 'caja_id', %L, 'fecha', current_date, 'descripcion', 'Algo', 'concepto_id', %L, 'monto', 10))$q$, :'caja2', :'egr')) like '%no es una caja chica%',
                         'sin fondo fijo no es caja chica');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-x1', 'caja_id', %L, 'fecha', current_date, 'descripcion', 'Compra grande', 'concepto_id', %L, 'monto', 600, 'foto_ruta', 'fon/x.jpg'))$q$, :'caja', :'egr')) like '%tope por gasto%',
                         'más de Bs 500 va por Por pagar');
select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-g1', 'caja_id', :'caja', 'fecha', current_date - 2, 'descripcion', 'Ferretería Sucre · Fac. 552',
  'concepto_id', :'egr', 'centro_id', :'cen', 'monto', 480, 'foto_ruta', 'fon/2027/e.jpg')) as cg1 \gset
select pg_temp.verificar(public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-g1', 'caja_id', :'caja', 'fecha', current_date - 2, 'descripcion', 'Ferretería Sucre · Fac. 552',
  'concepto_id', :'egr', 'centro_id', :'cen', 'monto', 480, 'foto_ruta', 'fon/2027/e.jpg')) = :'cg1', 'misma clave: un solo gasto');
select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-g2', 'caja_id', :'caja', 'fecha', current_date - 1, 'descripcion', 'Agua y refrigerio de cuadrilla',
  'tipo_doc', 'recibo', 'concepto_id', :'egr', 'centro_id', :'cen', 'monto', 320, 'foto_ruta', 'fon/2027/f.jpg')) as cg2 \gset
select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-g3', 'caja_id', :'caja', 'fecha', current_date - 1, 'descripcion', 'Taxi a Sucre',
  'tipo_doc', 'sin_documento', 'concepto_id', :'egr', 'centro_id', :'cen', 'monto', 150)) as cg3 \gset
select pg_temp.verificar((select estado = 'observado' and observacion like '%foto%' from public.caja_chica_gastos where id = :'cg3'), 'sin foto: observado');
select pg_temp.verificar((select o.estado = 'por_revisar' and o.origen = 'fondos' and m.cuenta_id = :'caja' and m.direccion = 'sale' and m.monto = 480
                            from public.caja_chica_gastos g join public.tesoreria_operaciones o on o.id = g.operacion_id
                            join public.tesoreria_movimientos m on m.operacion_id = o.id where g.id = :'cg1'),
                         'el gasto sale de la caja al libro una sola vez (por revisar)');
-- Saldo inicial 3.000 + devolución 1.300 − fondo de Ana 600 − reintegro 150 − 950 de gastos = 2.600 previstos.
select pg_temp.verificar((select efectivo_previsto = 2600 and gastado = 800 and gastos = 2 and observados = 150 and n_observados = 1
                            and vence = current_date - 2 + 7 and dias_atraso is null
                            from public.cajas_chicas_resumen() where caja_id = :'caja'), 'resumen de la caja chica');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_gasto_caja(jsonb_build_object('clave', 'cc502-x2', 'caja_id', %L, 'fecha', current_date, 'descripcion', 'Sin efectivo', 'concepto_id', %L, 'centro_id', %L, 'monto', 300))$q$, :'caja2', :'egr', :'cen')) is not null,
                         'otra caja no se usa como chica');
select public.corregir_gasto_caja(jsonb_build_object('id', :'cg2', 'concepto_id', :'egr2', 'centro_id', :'cen2'));
select pg_temp.verificar((select m.concepto_id = :'egr2' and m.centro_id = :'cen2' from public.caja_chica_gastos g join public.tesoreria_movimientos m on m.operacion_id = g.operacion_id where g.id = :'cg2'),
                         'corregir el concepto cambia el libro mientras está por revisar');

-- 9. Rendición semanal: solo los gastos con comprobante; la revisa otra persona que no registró gastos.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_caja(jsonb_build_object('caja_id', %L, 'banco_id', %L))$q$, :'caja', :'caja2')) like '%sale de un banco%',
                         'la reposición sale de un banco');
select public.enviar_rendicion_caja(jsonb_build_object('caja_id', :'caja', 'banco_id', :'bob')) as r1 \gset
select pg_temp.verificar((select total = 800 and gastos = 2 and numero like 'RCC-____-____' and estado = 'en_revision' from public.caja_chica_rendiciones where id = :'r1'),
                         'rendición de 800 (el observado espera)');
select pg_temp.verificar((select rendicion_id is null and estado = 'observado' from public.caja_chica_gastos where id = :'cg3'), 'el observado no entra');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.enviar_rendicion_caja(jsonb_build_object('caja_id', %L, 'banco_id', %L))$q$, :'caja', :'bob')) like '%ya tiene una rendición%',
                         'una rendición en revisión a la vez');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_gasto_caja(jsonb_build_object(%L, %L, %L, %L))', 'id', :'cg1', 'descripcion', 'Cambio')) like '%rendición en revisión%',
                         'un gasto en revisión no se corrige');
reset role;
select pg_temp.como(:'tes2');
set role authenticated;
select public.devolver_rendicion_caja(:'r1', 'Revise el recibo del refrigerio, no se lee');
select pg_temp.verificar((select count(*) = 2 from public.caja_chica_gastos where caja_id = :'caja' and estado = 'registrado' and rendicion_id is null),
                         'devuelta: los gastos quedan libres');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.enviar_rendicion_caja(jsonb_build_object('caja_id', :'caja', 'banco_id', :'bob')) as r2 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_rendicion_caja(:'r2') as op_rep \gset
select pg_temp.verificar((select bool_and(o.estado = 'confirmado' and o.revisado_por = :'ger') and bool_and(g.estado = 'rendido')
                            from public.caja_chica_gastos g join public.tesoreria_operaciones o on o.id = g.operacion_id where g.rendicion_id = :'r2'),
                         'aprobada: los gastos quedan confirmados en el libro');
select pg_temp.verificar((select o.tipo = 'transferencia' and o.estado = 'por_revisar' and o.origen = 'fondos'
                            and (select count(*) = 2 and sum(case when m.direccion = 'sale' and m.cuenta_id = :'bob' then 1 else 0 end) = 1
                                    and sum(case when m.direccion = 'entra' and m.cuenta_id = :'caja' then 1 else 0 end) = 1 and min(m.monto) = 800
                                    and bool_and(m.concepto_id = :'ktrf')
                                   from public.tesoreria_movimientos m where m.operacion_id = o.id)
                            from public.tesoreria_operaciones o where o.id = :'op_rep'),
                         'reposición = transferencia banco → caja por 800, por revisar (no es otro gasto)');
select pg_temp.verificar((select ruta like '/tesoreria/caja-chica?caja=%' from public.tesoreria_origenes(array[:'op_rep']::uuid[])), 'el libro enlaza a la caja chica');
select public.revisar_operacion_tesoreria(:'op_rep');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
-- Confirmados: 3.000 inicial − 800 gastos rendidos + 800 reposición = 3.000; previsto descuenta lo pendiente (devolución, reintegro, observado).
select pg_temp.verificar((select saldo_confirmado = 3000 and gastado = 0 and rendicion_id is null from public.cajas_chicas_resumen() where caja_id = :'caja'),
                         'tras la reposición la caja vuelve a su fondo fijo');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_gasto_caja(%L, %L)', :'cg1', 'Prueba de anular rendido')) like '%no está rendido%',
                         'un gasto rendido no se anula');
select public.anular_gasto_caja(:'cg3', 'El taxi lo pagó el cliente, no la caja');
select pg_temp.verificar((select o.estado = 'rechazado' from public.caja_chica_gastos g join public.tesoreria_operaciones o on o.id = g.operacion_id where g.id = :'cg3'),
                         'anular un gasto pendiente lo retira del libro');
select pg_temp.verificar((select count(*) >= 1 from public.caja_chica_rendiciones_lista(:'caja') where estado = 'aprobada'), 'historial de rendiciones');
reset role;

-- 10. Configuración y bitácora.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_caja_chica_config(800, 7)') like 'Lo cambian%', 'tesorería no cambia el tope');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_caja_chica_config(800, 7);
select pg_temp.verificar((select tope_gasto = 800 from public.cajas_chicas_resumen() where caja_id = :'caja'), 'gerencia cambia el tope');
reset role;
select pg_temp.verificar((select count(*) >= 8 from public.tesoreria_bitacora where entidad = 'fondo')
                     and (select count(*) >= 6 from public.tesoreria_bitacora where entidad = 'caja_chica'), 'bitácora de fondos y caja chica');

rollback;
