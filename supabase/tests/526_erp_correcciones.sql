-- ERP · Correcciones de la prueba de punta a punta (20280320000100): logística solo paga fletes y estiba, y ve y liquida
-- la estiba; el cheque en cartera cuenta para la deuda vencida; el límite suma el camión que sale; el arqueo del cierre
-- es del mes; el Gerente General firma la conciliación; el cheque entra al flujo en su fecha; aviso de rendir la caja chica.
-- Decisiones del dueño: control de despacho encendido, producción confirma la recepción de compras y la venta nacional a
-- crédito espera la aprobación del Gerente General (nadie aprueba lo propio).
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
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ger526@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef526@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('aux526@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('con526@reynales.test') returning id as con \gset
insert into auth.users (email) values ('des526@reynales.test') returning id as des \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'aux', :'con', :'des');
update public.usuarios set nombre = 'Gerente 526' where id = :'ger';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'aux', 'auxiliar_adm'),
  (:'con', 'contadora'), (:'des', 'despacho');
-- Solo las cuentas de esta prueba cuentan en la lista de control del cierre.
update public.cuentas_bancarias set activa = false;
select (date_trunc('month', current_date) - interval '1 month')::date as mp, date_trunc('month', current_date)::date as mh \gset

-- 0. Estructura y permisos.
select pg_temp.verificar(to_regprocedure('public.erp_conciliacion_firmar(uuid)') is not null
                     and has_function_privilege('authenticated', 'public.erp_conciliacion_firmar(uuid)', 'execute')
                     and not has_function_privilege('anon', 'public.erp_conciliacion_firmar(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.erp_cc_estado()', 'execute')
                     and not has_function_privilege('anon', 'public.erp_cc_estado()', 'execute')
                     and not has_function_privilege('anon', 'public.erp_conciliacion_ver(uuid)', 'execute')
                     and (select count(*) = 2 from information_schema.columns where table_name = 'erp_conciliaciones' and column_name in ('firmada_por', 'firmada_en')),
                         'firma de la conciliación: columnas y función, solo para usuarios con sesión');

-- Terceros, catálogo de logística y viajes.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_tercero_guardar(null, '{"nombre":"Proveedor 526","documento":"5260001","tipo_documento":"ci","roles":["proveedor"]}') as prv \gset
select public.erp_tercero_guardar(null, '{"nombre":"Transportes 526","documento":"5260002","tipo_documento":"ci","roles":["transportista"]}') as ttr \gset
select public.erp_tercero_guardar(null, '{"nombre":"Cuadrilla 526","documento":"5260003","tipo_documento":"ci","roles":["cuadrilla"]}') as tcu \gset
reset role;
insert into public.clientes (razon_social, pais, nit_ruc) values ('Distribuidora 526', 'BO', '5260004') returning id as cli, tercero_id as tcl \gset
insert into public.transportistas (razon_social, nit, tercero_id) values ('Transportes 526', '5260002', :'ttr') returning id as tr \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla 526', 'Jefe 526', :'tcu') returning id as cua \gset
insert into public.conductores (transportista_id, nombre, ci) values (:'tr', 'Chofer 526', '5260005') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '5261AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '5262AAA') returning id as v2 \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cli', :'fab', :'dst', :'har') returning id as mis \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'mis', :'tr', :'ch', :'v1', 45060, 15000, now() - interval '3 days 3 hours', now() - interval '3 days', :'cua') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'mis', :'tr', :'ch', :'v2', 45060, 15000, now() - interval '5 hours', now() - interval '2 hours', :'cua') returning id as a2 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
select x, :'har', 'HI-526', 'saco_50', 600, 30000 from unnest(array[:'a1', :'a2']::uuid[]) x;
insert into public.tarifas_estiba_vigencia (presentacion, monto_bs, vigente_desde) values ('saco_50', 0.70, current_date - 61);

-- 1. Logística solo registra pagos de fletes y estiba (antes, sin origen, la condición daba nulo y no bloqueaba).
select pg_temp.como(:'des');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(%L)', jsonb_build_object('tipo', 'anticipo', 'tercero_id', :'prv',
                           'moneda', 'BOB', 'monto', 500, 'medio', 'efectivo'))) like '%permiso%',
                         'despacho no registra un anticipo al proveedor (sin flete ni estiba)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(%L)', jsonb_build_object('tipo', 'pago', 'tercero_id', :'ttr',
                           'moneda', 'BOB', 'monto', 500, 'medio', 'efectivo'))) like '%permiso%',
                         'despacho no registra un pago sin su liquidación, ni siquiera al transportista');
select public.erp_pago_registrar(jsonb_build_object('tipo', 'anticipo', 'tercero_id', :'ttr', 'moneda', 'BOB', 'monto', 800, 'medio', 'efectivo',
  'nota', 'Viáticos del chofer')) as an_tr \gset
select public.erp_pago_registrar(jsonb_build_object('tipo', 'anticipo', 'tercero_id', :'tcu', 'moneda', 'BOB', 'monto', 100, 'medio', 'efectivo')) as an_cu \gset
select pg_temp.verificar((select count(*) = 2 from public.erp_pagos where id in (:'an_tr', :'an_cu') and estado = 'registrado'),
                         'despacho sí registra el anticipo al transportista y a la cuadrilla, a cuenta del viaje o la carga');

-- 8. Logística ve y liquida la estiba, como los fletes; no la aprueba.
select pg_temp.verificar((select count(*) = 2 and bool_and(monto_bs > 0) from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'),
                         'despacho ve las dos cargas de estiba por liquidar');
select sum(monto_bs) as est_bs from public.erp_estiba_pendientes() where cuadrilla_id = :'cua' \gset
select public.erp_estiba_liquidar('acumulada', (select jsonb_agg(jsonb_build_object('asignacion_id', asignacion_id, 'cuadrilla_id', cuadrilla_id))
                                                  from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'), 'Liquidada por logística') as est \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(not puedo_aprobar) and sum(total) = :est_bs from public.erp_estiba_lista() where id = :'est')
                         and (select count(*) = 1 from public.erp_estiba where id = :'est')
                         and (select count(*) = 1 and bool_and(not puedo_aprobar) from public.erp_pendientes() where clase = 'estiba' and id = :'est'),
                         'despacho liquida la estiba y la ve en la lista, en la tabla y en la bandeja (sin poder aprobarla)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_decidir(%L, true, null)', :'est')) like '%la aprueba el Jefe%',
                         'despacho no aprueba la estiba');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_estiba_decidir(:'est', true, null);
reset role;
select pg_temp.como(:'des');
set role authenticated;
select public.erp_pago_registrar(jsonb_build_object('tipo', 'pago', 'tercero_id', :'tcu', 'moneda', 'BOB', 'monto', :est_bs, 'medio', 'efectivo',
  'origen_tipo', 'estiba', 'origen_id', :'est')) as p_est \gset
select pg_temp.verificar((select count(*) = 1 from public.erp_pagos_lista() where id = :'p_est')
                         and (select count(*) = 1 from public.erp_pagos_fase3() where id = :'p_est')
                         and (select saldo_bob = :est_bs from public.erp_saldos() where tercero_id = :'tcu')
                         and (select count(*) >= 1 from public.erp_libro_tercero(:'tcu') where origen_tipo = 'estiba'),
                         'despacho registra el pago de la estiba (queda por confirmar) y ve la deuda con la cuadrilla');
reset role;

-- Cuentas de la empresa (desde el mes pasado) y caja chica de Bs 1.000 que custodia el auxiliar.
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 526","moneda":"BOB","ultimos4":"5260"}') as bnb \gset
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 526 USD","moneda":"USD","ultimos4":"5261"}') as usd \gset
select public.erp_cuenta_propia_guardar(format('{"clase":"caja","nombre":"Caja chica 526","moneda":"BOB","fondo_fijo":1000,"custodio_id":"%s"}', :'aux')::jsonb) as cc \gset
select public.erp_saldo_inicial_registrar(:'cc', :'mp'::date, 1000);
reset role;
update public.cuentas_bancarias set creado_en = :'mp'::date where id in (:'bnb', :'usd', :'cc');
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_saldo_inicial_decidir(:'cc', true, null);
reset role;

-- 2 y 3. Cheque en cartera y límite de crédito con el camión que sale.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'referencia', 'Pedido 526', 'tercero_id', :'tcl',
  'producto_id', :'har', 'moneda', 'BOB', 'precio_t', 3000, 'forma_pago', 'credito', 'plazo_dias', 15, 'facturacion', 'camion', 'flete', 'incluido')) as ven \gset
reset role;
-- 9c. La venta nacional a crédito nace pendiente y la aprueba el Gerente General.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select estado = 'registrada' from public.erp_ventas where id = :'ven')
                         and (select puedo_aprobar and nivel = 'Gerente General' and descripcion like 'Nacional a crédito%'
                                from public.erp_pendientes_ventas() where clase = 'venta' and id = :'ven'),
                         'la venta nacional a crédito nace pendiente y llega a la bandeja del Gerente General');
select public.erp_venta_decidir(:'ven', true, null);
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ven', 'numero', 'N-5261', 'fecha', current_date - 40, 'camiones', jsonb_build_array(:'a1'))) as f1 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_credito_fijar(:'tcl', 'BOB', 500000, 15);
select pg_temp.verificar((public.erp_control_camion(:'a2') ->> 'credito_requiere')::boolean and (public.erp_control_camion(:'a2') ->> 'vencido_bs')::numeric = 90000,
                         'factura vencida de Bs 90.000: el siguiente camión espera la autorización');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tcl', 'fecha', current_date - 1, 'moneda', 'BOB', 'recibido', 60000,
  'medio', 'cheque', 'cuenta_id', :'bnb', 'cheque_numero', '526001', 'cheque_banco', 'Banco Unión', 'cheque_fecha', current_date - 1)) as chq1 \gset
select pg_temp.verificar((select vencido = 30000 and pendiente = 90000 and cheques_cartera = 60000 from public.erp_cartera() where tercero_id = :'tcl' and moneda = 'BOB')
                         and (select saldo = 90000 from public.erp_facturas_lista(:'tcl') where id = :'f1')
                         and (public.erp_control_camion(:'a2') ->> 'credito_requiere')::boolean,
                         'cheque de Bs 60.000 en cartera: la deuda vencida baja a Bs 30.000, la factura sigue debiendo Bs 90.000 y el camión aún espera');
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tcl', 'fecha', current_date, 'moneda', 'BOB', 'recibido', 30000,
  'medio', 'cheque', 'cuenta_id', :'bnb', 'cheque_numero', '526002', 'cheque_banco', 'Banco Unión', 'cheque_fecha', current_date)) as chq2 \gset
select pg_temp.verificar((select vencido = 0 and pendiente = 90000 and cheques_cartera = 90000 from public.erp_cartera() where tercero_id = :'tcl' and moneda = 'BOB')
                         and (select estado = 'en_cartera' from public.erp_cobros where id = :'chq2'),
                         'con los cheques en cartera por todo lo vencido, el cliente ya no figura con deuda vencida (no está cobrado en banco)');
select pg_temp.verificar(not (public.erp_control_camion(:'a2') ->> 'credito_requiere')::boolean
                         and (public.erp_control_camion(:'a2') ->> 'vencido_bs')::numeric = 0
                         and (public.erp_control_camion(:'a2') ->> 'camion_bs')::numeric = 90000,
                         'límite Bs 500.000: pendiente Bs 90.000 más el camión de Bs 90.000; sin deuda vencida el camión sale');
select pg_temp.verificar((public.erp_control_camion(:'a1') ->> 'camion_bs')::numeric = 0, 'el camión ya facturado no se suma dos veces (ya está en lo pendiente)');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_credito_fijar(:'tcl', 'BOB', 150000, 15);
select pg_temp.verificar((public.erp_control_camion(:'a2') ->> 'credito_requiere')::boolean,
                         'límite Bs 150.000: Bs 90.000 pendientes no lo superan, pero con el camión (Bs 180.000) sí: espera la autorización');
select public.erp_credito_fijar(:'tcl', 'BOB', 180000, 15);
select pg_temp.verificar(not (public.erp_control_camion(:'a2') ->> 'credito_requiere')::boolean, 'límite Bs 180.000: pendiente más el camión llega justo al límite y sale');
reset role;

-- 6. Posición: el cheque en cartera (también el diferido) entra al flujo en su fecha; lo que cubre se descuenta de las facturas.
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'ven', 'numero', 'N-5262', 'camiones', jsonb_build_array(:'a2'))) as f2 \gset
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tcl', 'moneda', 'BOB', 'recibido', 20000,
  'medio', 'cheque', 'cuenta_id', :'bnb', 'cheque_numero', '526003', 'cheque_banco', 'Banco Unión', 'cheque_fecha', current_date + 10)) as chq3 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_posicion(30) as pos \gset
select pg_temp.verificar(exists (select 1 from jsonb_to_recordset(:'pos'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                                  where x.tipo = 'entrada' and x.concepto like 'Cheque 526003%' and x.fecha = current_date + 10 and x.monto = 20000),
                         'el cheque diferido entra al flujo en su fecha de cobro');
select pg_temp.verificar((select count(*) = 2 and sum(x.monto) = 90000 and bool_and(x.fecha = current_date)
                            from jsonb_to_recordset(:'pos'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                           where x.concepto like 'Cheque 52600_ %' and x.concepto not like 'Cheque 526003%'),
                         'los cheques con fecha ya cumplida entran hoy');
select pg_temp.verificar((select count(*) = 1 and sum(x.monto) = 70000 and min(x.fecha) = current_date + 15
                            from jsonb_to_recordset(:'pos'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                           where x.concepto like 'Factura N-5262%'),
                         'la factura N-5262 (Bs 90.000) entra al vencer solo por lo que no cubren los cheques (Bs 70.000): no se cuenta dos veces');
select pg_temp.verificar(not exists (select 1 from jsonb_to_recordset(:'pos'::jsonb -> 'flujo') x(concepto text) where x.concepto like 'Factura N-5261%')
                         and (:'pos'::jsonb -> 'cobrar' -> 'BOB' ->> 'vencido')::numeric = 90000,
                         'la factura vencida sigue aparte en lo que nos deben (no entra al flujo)');
reset role;

-- 4. Cierre: el arqueo de caja chica tiene que ser dentro del mes que se cierra.
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_arqueo_registrar(:'cc', 1000, null) as arq_hoy \gset
reset role;
select pg_temp.verificar((select cantidad = 1 from public.erp__cierre_control(:'mp') where clave = 'arqueo')
                         and (select cantidad = 0 from public.erp__cierre_control(:'mh') where clave = 'arqueo'),
                         'el arqueo de este mes cuenta para este mes, no para el mes pasado');
insert into public.erp_arqueos (caja_id, fecha, contado, saldo_sistema, estado, hecho_por) values (:'cc', :'mp'::date + 27, 1000, 1000, 'cuadra', :'jef')
  returning id as arq_mp \gset
select pg_temp.verificar((select cantidad = 0 from public.erp__cierre_control(:'mp') where clave = 'arqueo'), 'con un arqueo dentro del mes pasado, la lista de control queda conforme');
select pg_temp.verificar((select count(*) = 1 and bool_and(x.numero = (select numero from public.erp_arqueos where id = :'arq_mp'))
                            from jsonb_to_recordset(public.erp__cierre_paquete(:'mp') -> 'arqueos') x(numero bigint)),
                         'el paquete del mes pasado muestra solo el arqueo de ese mes (no el de los primeros días de este)');

-- 5. Conciliación: la contadora la hace y la cierra; el Gerente General la revisa y la firma.
select pg_temp.como(:'con');
set role authenticated;
select public.erp_conciliacion_abrir(:'bnb', :'mp') as k1 \gset
select public.erp_conciliacion_guardar(:'k1', 0, '{}');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k1')) like '%Primero la contadora%',
                         'no se firma una conciliación abierta');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select public.erp_conciliacion_cerrar(:'k1', null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k1')) like '%Gerente General%',
                         'la contadora no firma la conciliación que cerró');
reset role;
select pg_temp.verificar((select cantidad = 1 and not bloquea from public.erp__cierre_control(:'mp') where clave = 'bancos_firma'),
                         'la lista de control muestra la conciliación sin la firma del Gerente General (no impide cerrar)');
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k1')) like '%Gerente General%',
                         'el Jefe adm. financiero tampoco la firma');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_conciliacion_firmar(:'k1');
select pg_temp.verificar((select firmada_por = 'Gerente 526' and firmada_en is not null from public.erp_conciliacion_ver(:'k1')),
                         'el Gerente General firma la conciliación y queda a la vista quién y cuándo');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k1')) like '%ya está firmada%', 'una conciliación se firma una sola vez');
-- Si la conciliación la cerró el propio Gerente General, no la firma él.
select public.erp_conciliacion_abrir(:'usd', :'mp') as k2 \gset
select public.erp_conciliacion_guardar(:'k2', 0, '{}');
select public.erp_conciliacion_cerrar(:'k2', null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k2')) like '%Nadie firma%',
                         'el Gerente General no firma la conciliación que cerró él mismo');
reset role;
select pg_temp.verificar((select cantidad = 1 from public.erp__cierre_control(:'mp') where clave = 'bancos_firma')
                         and (select bool_and((x.firmada_por = 'Gerente 526') = (x.cuenta = 'Banco 526 · 5260'))
                                from jsonb_to_recordset(public.erp__cierre_paquete(:'mp') -> 'conciliaciones') x(cuenta text, firmada_por text)),
                         'queda pendiente solo la conciliación en dólares; el paquete dice quién firmó cada una');

-- 7. Caja chica: aviso de rendir a la semana de la última rendición o al gastar la mitad del fondo.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar((select not toca_rendir and toca_rendir_motivo is null from public.erp_cc_estado() where caja_id = :'cc'), 'sin gastos no toca rendir');
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'fecha', current_date - 8, 'concepto', 'Pasajes', 'monto', 100, 'comprobante', 'sin_comprobante')) as gasto1 \gset
select pg_temp.verificar((select toca_rendir and toca_rendir_motivo = 'Pasaron 8 días desde la última rendición' from public.erp_cc_estado() where caja_id = :'cc'),
                         'sin rendiciones, a los 8 días del gasto más antiguo toca rendir (aunque se gastó solo el 10 %)');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 and bool_and(not puedo_aprobar) and sum(monto) = 100 from public.erp_pendientes_caja()
                           where clase = 'rendir_caja_chica' and id = :'cc'),
                         'el aviso de rendir aparece en la bandeja (solo informa: no se aprueba)');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_cc_rendir(:'cc') as ren \gset
select pg_temp.verificar((select not toca_rendir from public.erp_cc_estado() where caja_id = :'cc')
                         and not exists (select 1 from public.erp_pendientes_caja() where clase = 'rendir_caja_chica'),
                         'presentada la rendición, el aviso se apaga');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cc_rendicion_decidir(:'ren', true, :'bnb', null);
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'concepto', 'Repuesto', 'monto', 300, 'comprobante', 'recibo', 'comprobante_numero', 'R-1')) as gasto2 \gset
select pg_temp.verificar((select not toca_rendir from public.erp_cc_estado() where caja_id = :'cc'), 'rendida hoy y gastado el 30 %: todavía no toca');
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'concepto', 'Herramienta', 'monto', 300, 'comprobante', 'recibo', 'comprobante_numero', 'R-2')) as gasto3 \gset
select pg_temp.verificar((select toca_rendir and toca_rendir_motivo = 'Se gastó el 60 % del fondo' and por_rendir = 600 from public.erp_cc_estado() where caja_id = :'cc'),
                         'gastado el 60 % del fondo: toca rendir');
reset role;

-- 9. Decisiones del dueño.
-- 9a. Control de despacho encendido.
select pg_temp.verificar(public.erp_control_despacho_activo(), 'el control de despacho queda encendido');

-- 9b. Producción (y báscula) confirma la llegada de una compra; nada más de finanzas.
insert into auth.users (email) values ('pro526@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_compra_registrar(format('{"tercero_id":"%s","area":"Envasado","solicitante":"Producción","moneda":"BOB","forma_pago":"credito","plazo_dias":30,
  "lineas":[{"descripcion":"Sacos 526","cantidad":100,"unidad":"u","precio":2}]}', :'prv')::jsonb) as cpr \gset
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, null)', :'cpr')) like '%compra aprobada%',
                         'producción no recibe una compra que todavía no está aprobada');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_compra_decidir(:'cpr', true, null);
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(not public.erp_acceso() and (select count(*) from public.erp_saldos()) = 0
                         and pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","moneda":"BOB","forma_pago":"contado","lineas":[{"descripcion":"Bolsas de prueba","cantidad":1,"precio":1}]}')$$, :'prv')) like '%permiso%'
                         and pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'cpr', 'Prueba')) like '%permiso%'
                         and pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'cpr')) is not null,
                         'producción no ve deudas ni registra, aprueba o anula compras');
select public.erp_compra_recibir(:'cpr', 'F-526');
reset role;
select pg_temp.verificar((select estado = 'recibida' and recibido_por = :'pro' and factura_numero = 'F-526' from public.erp_compras where id = :'cpr')
                         and exists (select 1 from public.erp_libro where origen_tipo = 'compra' and origen_id = :'cpr' and tipo = 'deuda' and monto = 200),
                         'producción confirma la llegada: la compra queda recibida y nace la deuda de Bs 200');
-- 9c. Nadie aprueba lo propio; al contado y la exportación no cambian.
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'tercero_id', :'tcl', 'producto_id', :'har',
  'moneda', 'BOB', 'precio_t', 3000, 'forma_pago', 'credito', 'plazo_dias', 15)) as vgg \gset
select pg_temp.verificar((select estado = 'registrada' from public.erp_ventas where id = :'vgg')
                         and pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vgg')) like '%nadie aprueba lo que registró%'
                         and (select not puedo_aprobar and nivel = 'Jefe adm. financiero' from public.erp_pendientes_ventas() where id = :'vgg'),
                         'el Gerente General no aprueba la venta a crédito que él registró: va al Jefe adm. financiero');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vgg')) like '%Gerente General%',
                         'el auxiliar no aprueba ventas a crédito');
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'tercero_id', :'tcl', 'producto_id', :'har',
  'moneda', 'BOB', 'precio_t', 3000, 'forma_pago', 'contado')) as vco \gset
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'tercero_id', :'tcl', 'producto_id', :'har',
  'moneda', 'BOB', 'precio_t', 3000, 'forma_pago', 'anticipado')) as van \gset
select public.erp_venta_registrar(jsonb_build_object('tipo', 'exportacion', 'documento', 'proforma', 'tercero_id', :'tcl', 'producto_id', :'har',
  'moneda', 'USD', 'precio_t', 450, 'incoterm', 'FCA', 'forma_pago', 'credito', 'plazo_dias', 30)) as vex \gset
select pg_temp.verificar((select estado from public.erp_ventas where id = :'vco') = 'aprobada' and (select estado from public.erp_ventas where id = :'van') = 'aprobada'
                         and (select estado from public.erp_ventas where id = :'vex') = 'registrada',
                         'la nacional al contado o anticipada nace aprobada; la exportación sigue esperando al Gerente General');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vex')) like '%exportación los aprueba el Gerente General%',
                         'el Jefe adm. financiero no aprueba exportaciones');
select public.erp_venta_decidir(:'vgg', true, null);
select pg_temp.verificar((select estado = 'aprobada' and decidido_por = :'jef' from public.erp_ventas where id = :'vgg'),
                         'el Jefe adm. financiero aprueba la venta a crédito que registró el Gerente General');
reset role;

rollback;
