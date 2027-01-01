-- ERP · Prueba de punta a punta del módulo de finanzas (fases 1 a 4) con el equipo de Yacuiba y un mes completo de trabajo.
-- Recorre, en el orden del negocio: terceros → compras y OC (a ambos lados de Bs 20.000) → lote de soya (camiones, precio,
-- ajuste) → fletes y estiba → anticipos y pagos parciales → propuesta de pagos (firmas y firma anulada por cambio de cuenta)
-- → ventas nacional y de exportación, cobros con diferencia de cambio, límite de crédito, cheque en cartera → caja chica
-- (gasto, rendición, reposición, arqueo) → cuentas, saldo inicial y conciliación → posición diaria (7/30) → cierre mensual.
-- Decisiones del dueño (16-dic-2026): control de despacho encendido; Edwin confirma la recepción de compras; el pedido nacional
-- a crédito espera la aprobación de Ronald; Rosalía, con cargo de contadora, registra compras y concilia.
-- Equipo: Ronald (Gerente General), Maribel (Jefe adm. financiero), Rosalía (auxiliar adm. / contadora, custodia la caja
-- chica), Tatiana (despacho), Edwin (producción y báscula, sin cargo en el ERP) y un usuario de Comercial.
-- Convención de los mensajes:
--   ok - …       comprobado y conforme.
--   FALLA: …     el sistema no cumple el requerimiento aprobado (la prueba sigue hasta el final).
--   FALTA: …     el requerimiento no tiene función en el sistema.
-- «Mes pasado» (mp) es el mes que se cierra; lo demás ocurre en el mes en curso. Tipo de cambio: 6,96 desde el 1 del mes
-- pasado y 6,97 hoy (para que la diferencia de cambio sea visible). Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Requerimiento que el sistema debería cumplir: si no lo cumple, se anota y la prueba sigue.
create function pg_temp.requisito(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if coalesce(condicion, false) then raise notice 'ok - %', mensaje;
  else raise notice 'FALLA: %', mensaje; end if;
end $$;
create function pg_temp.falta(mensaje text) returns void language plpgsql as $$
begin
  raise notice 'FALTA: %', mensaje;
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.requisito(boolean, text), pg_temp.falta(text), pg_temp.como(uuid),
  pg_temp.falla(text) to authenticated, anon;

begin;
-- ═══ 0. Equipo, cargos, tipo de cambio y fechas ═══════════════════════════════════════════════════════════════════════
insert into auth.users (email) values ('ronald@reynales.test') returning id as ron \gset
insert into auth.users (email) values ('maribel@reynales.test') returning id as mar \gset
insert into auth.users (email) values ('rosalia@reynales.test') returning id as ros \gset
insert into auth.users (email) values ('tatiana@reynales.test') returning id as tat \gset
insert into auth.users (email) values ('edwin@reynales.test') returning id as edw \gset
insert into auth.users (email) values ('comercial@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ron', :'mar', :'ros', :'tat');
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'edw';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set nombre = 'Ronald Reynales' where id = :'ron';
update public.usuarios set nombre = 'Maribel (Jefe adm. financiero)' where id = :'mar';
update public.usuarios set nombre = 'Rosalía (auxiliar y contadora)' where id = :'ros';
update public.usuarios set nombre = 'Tatiana (despacho)' where id = :'tat';
update public.usuarios set nombre = 'Edwin (producción y báscula)' where id = :'edw';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ron', 'gerente_general');
delete from public.tipos_cambio where fecha >= current_date - 90;
select (date_trunc('month', current_date) - interval '1 month')::date as mp, date_trunc('month', current_date)::date as mh \gset
insert into public.tipos_cambio (fecha, bs_por_usd) values (:'mp'::date, 6.96), (current_date, 6.97);
update public.configuracion set valor = to_jsonb(:'mp'::text) where clave = 'erp_ventas_desde';

select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cargo_asignar(%L, %L)', :'mar', 'jefe_adm_financiero')) like '%Solo el Gerente General%',
                         'Maribel no se asigna su propio cargo: los cargos los asigna Ronald');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_cargo_asignar(:'mar', 'jefe_adm_financiero');
select public.erp_cargo_asignar(:'ros', 'auxiliar_adm');
select public.erp_cargo_asignar(:'tat', 'despacho');
select public.erp_cargo_asignar(:'com', 'comercial');
select pg_temp.verificar((select count(*) = 5 from public.erp_cargos), 'Ronald asigna los cargos: Maribel jefe adm. financiero, Rosalía auxiliar, Tatiana despacho y Comercial');
reset role;
select pg_temp.como(:'edw');
set role authenticated;
select pg_temp.verificar(not public.erp_acceso() and (select count(*) from public.erp_saldos()) = 0
                         and pg_temp.falla('select public.erp_soya_sincronizar()') like '%acceso al ERP%',
                         'Edwin (producción y báscula) no tiene cargo en el ERP: no ve deudas ni toca los lotes');
reset role;

-- ═══ 1. Cuentas de la empresa y saldos iniciales (apertura del mes pasado) ══════════════════════════════════════════
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla($$select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"BNB","moneda":"BOB","ultimos4":"4521"}')$$)
                         like '%Gerente General o el Jefe%', 'Rosalía no crea cuentas de la empresa');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"BNB Bs","moneda":"BOB","ultimos4":"4521","titular":"Industrias Reynales"}') as bnb \gset
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"BNB USD","moneda":"USD","ultimos4":"7788","titular":"Industrias Reynales"}') as usd \gset
select public.erp_cuenta_propia_guardar('{"clase":"caja","nombre":"Caja Yacuiba","moneda":"BOB","caja_cobros":true}') as caja \gset
select public.erp_cuenta_propia_guardar(format('{"clase":"caja","nombre":"Caja chica Yacuiba","moneda":"BOB","fondo_fijo":10000,"custodio_id":"%s"}', :'ros')::jsonb) as cc \gset
reset role;
-- Las cuentas existen desde el mes pasado (así el cierre de ese mes las exige conciliadas y con arqueo).
update public.cuentas_bancarias set creado_en = :'mp'::date where id in (:'bnb', :'usd', :'caja', :'cc');
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_saldo_inicial_registrar(:'bnb', :'mp'::date, 250000);
select public.erp_saldo_inicial_registrar(:'usd', :'mp'::date, 5000);
select public.erp_saldo_inicial_registrar(:'caja', :'mp'::date, 15000);
select public.erp_saldo_inicial_registrar(:'cc', :'mp'::date, 10000);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_saldo_inicial_decidir(%L, true, null)', :'bnb')) like '%Gerente General%',
                         'Maribel no aprueba el saldo inicial que ella registró');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select count(*) = 4 and bool_and(puedo_aprobar) from public.erp_pendientes_caja() where clase = 'saldo_inicial'),
                         'los cuatro saldos iniciales llegan a la bandeja de Ronald');
select public.erp_saldo_inicial_decidir(x, true, null) from unnest(array[:'bnb', :'usd', :'caja', :'cc']::uuid[]) x;
select pg_temp.verificar((select sum(saldo) filter (where id = :'bnb') = 250000 and sum(saldo) filter (where id = :'usd') = 5000
                                 and sum(saldo) filter (where id = :'caja') = 15000 and sum(saldo) filter (where id = :'cc') = 10000
                            from public.erp_cuentas_propias()),
                         'saldos iniciales aprobados: BNB Bs 250.000, BNB USD 5.000, Caja Bs 15.000, caja chica Bs 10.000');
select public.erp_dia_pagos_fijar(extract(isodow from current_date + 1)::int);
reset role;
-- Comisión del banco del mes pasado (la carga Rosalía con el extracto).
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_mov_banco_registrar(:'bnb', :'mp'::date + 29, 'comision', 25, 'Comisión de mantenimiento de cuenta') as com_nov \gset
reset role;

-- ═══ 2. Terceros ═══════════════════════════════════════════════════════════════════════════════════════════════════
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla($$select public.erp_tercero_guardar(null, '{"nombre":"Agropecuaria San Isidro"}')$$) like '%NIT o CI es obligatorio%',
                         'sin NIT o CI no se registra un tercero');
select public.erp_tercero_guardar(null, '{"nombre":"Agropecuaria San Isidro","documento":"4523187","tipo_documento":"ci","telefono":"72981234","ciudad":"Yacuiba","roles":["proveedor"]}') as soy \gset
select public.erp_tercero_guardar(null, '{"nombre":"Envases del Sur SRL","documento":"1023456027","tipo_documento":"nit","ciudad":"Santa Cruz","roles":["proveedor"]}') as env \gset
select public.erp_tercero_guardar(null, '{"nombre":"Metalmecánica Gran Chaco","documento":"3456712019","tipo_documento":"nit","ciudad":"Yacuiba","roles":["proveedor"]}') as met \gset
select public.erp_tercero_guardar(null, '{"nombre":"Transportes Villamontes SRL","documento":"2398765018","tipo_documento":"nit","ciudad":"Villamontes","roles":["transportista"]}') as tvi \gset
select public.erp_tercero_guardar(null, '{"nombre":"Trans Gran Chaco","documento":"5598321","tipo_documento":"ci","ciudad":"Yacuiba","roles":["transportista"]}') as tgc \gset
select public.erp_tercero_guardar(null, '{"nombre":"Juan Carlos Mamani","documento":"4567890","tipo_documento":"ci","roles":["chofer"]}') as cho \gset
select public.erp_tercero_guardar(null, '{"nombre":"Cuadrilla San Antonio","documento":"6123987","tipo_documento":"ci","roles":["cuadrilla"]}') as tcu \gset
select pg_temp.verificar(pg_temp.falla($$select public.erp_tercero_guardar(null, '{"nombre":"Envases Sur","documento":"1023456-027"}')$$) like '%Ya existe «Envases del Sur SRL»%',
                         'no deja duplicar a Envases del Sur con el mismo NIT escrito de otra forma');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cuenta_registrar(%L, %L, %L, %L, %L)', :'env', 'BNB', '1000234567', 'Envases del Sur SRL', 'BOB'))
                         like '%Jefe administrativo financiero%', 'Rosalía no registra cuentas bancarias de proveedores');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cuenta_registrar(%L, %L, %L, %L, %L)', :'env', 'BNB', '1000234567', 'Envases del Sur SRL', 'BOB'))
                         like '%Jefe administrativo financiero%', 'tampoco Ronald: la cuenta bancaria del proveedor solo la registra o cambia Maribel');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_cuenta_registrar(:'soy', 'Banco Unión', '1-4523187', 'Agropecuaria San Isidro', 'BOB');
select public.erp_cuenta_registrar(:'env', 'BNB', '1000234567', 'Envases del Sur SRL', 'BOB');
select public.erp_cuenta_registrar(:'met', 'Banco Fassil', '2045671', 'Metalmecánica Gran Chaco', 'BOB');
select public.erp_cuenta_registrar(:'tvi', 'BISA', '7781234', 'Transportes Villamontes SRL', 'BOB');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select count(*) = 4 from public.erp_avisos_pendientes() where texto like 'Se registró la cuenta bancaria%'),
                         'Ronald recibe un aviso por cada cuenta bancaria registrada');
reset role;
-- Clientes (el catálogo crea su tercero): importador peruano en USD y distribuidor nacional en Bs.
insert into public.clientes (razon_social, pais, nit_ruc) values ('Agroindustrias del Sur Andino SAC', 'PE', '20601234567') returning id as cpe, tercero_id as tpe \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Distribuidora El Granero SRL', 'BO', '1028456021') returning id as cgr, tercero_id as tgr \gset
-- Catálogos de logística y báscula ligados a los terceros (los crea logística, fuera del ERP).
insert into public.proveedores (codigo, nombre, documento, tercero_id) values ('PSI-525', 'Agropecuaria San Isidro', '4523187', :'soy') returning id as prov \gset
insert into public.transportistas (razon_social, nit, tercero_id) values ('Transportes Villamontes SRL', '2398765018', :'tvi') returning id as trv \gset
insert into public.transportistas (razon_social, nit, tercero_id) values ('Trans Gran Chaco', '5598321', :'tgc') returning id as trg \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla San Antonio', 'Mario Vaca', :'tcu') returning id as cua \gset
insert into public.conductores (transportista_id, nombre, ci) values (:'trv', 'Juan Carlos Mamani', '4567890') returning id as chv \gset
insert into public.conductores (transportista_id, nombre, ci) values (:'trg', 'Pedro Arancibia', '5011223') returning id as chg \gset
insert into public.vehiculos (transportista_id, placa) values (:'trv', '3456KLM') returning id as vv1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'trv', '3457KLM') returning id as vv2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'trg', '2201GCH') returning id as vg1 \gset
select pg_temp.verificar((select roles = '{cliente}' from public.erp_terceros('20601234567')) and (select roles = '{proveedor}' from public.erp_terceros('4523187')),
                         'un solo registro de terceros: el cliente del catálogo y el proveedor del ERP se buscan por documento');

-- ═══ 3. Compras de insumos y servicios (a ambos lados de Bs 20.000) ════════════════════════════════════════════════
select pg_temp.como(:'tat');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","moneda":"BOB","forma_pago":"credito","lineas":[{"descripcion":"Sacos","cantidad":1,"precio":1}]}')$$, :'env'))
                         like '%permiso%', 'Tatiana (despacho) no registra compras');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
-- OC de bolsas del mes pasado: 5.000 sacos de polipropileno × Bs 1,70 = Bs 8.500, crédito 30 días.
select public.erp_compra_registrar(format('{"tercero_id":"%s","fecha":"%s","con_oc":true,"area":"Envasado","solicitante":"Edwin (producción)","moneda":"BOB",
  "forma_pago":"credito","plazo_dias":30,"lineas":[{"descripcion":"Saco de polipropileno 50 kg","cantidad":5000,"unidad":"u","precio":1.70}]}', :'env', :'mp'::date + 9)::jsonb) as oc_bol \gset
-- Mantenimiento del secador: Bs 35.000, contado, con factura.
select public.erp_compra_registrar(format('{"tercero_id":"%s","area":"Mantenimiento","solicitante":"Edwin (producción)","moneda":"BOB","forma_pago":"contado",
  "con_factura":true,"factura_numero":"778","lineas":[{"descripcion":"Mantenimiento mayor del secador 2","cantidad":1,"precio":35000}]}', :'met')::jsonb) as c_met \gset
-- Límite exacto: Bs 20.000 ya es de Ronald.
select public.erp_compra_registrar(format('{"tercero_id":"%s","con_oc":true,"moneda":"BOB","forma_pago":"credito","plazo_dias":30,
  "lineas":[{"descripcion":"Big bag 1.200 kg","cantidad":200,"unidad":"u","precio":100}]}', :'env')::jsonb) as c_lim \gset
select pg_temp.verificar((select total from public.erp_compras where id = :'oc_bol') = 8500 and (select total from public.erp_compras where id = :'c_met') = 35000,
                         'totales de las compras: Bs 8.500 (OC de bolsas) y Bs 35.000 (mantenimiento)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'oc_bol')) like '%No le corresponde%',
                         'Rosalía no aprueba la compra que registró');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar((select bool_and(puedo_aprobar = (monto < 20000)) from public.erp_pendientes() where clase = 'compra' and id in (:'oc_bol', :'c_met', :'c_lim')),
                         'en la bandeja de Maribel solo es suya la compra de menos de Bs 20.000');
select public.erp_compra_decidir(:'oc_bol', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'c_met')) like '%desde Bs 20.000%',
                         'Maribel no aprueba la compra de Bs 35.000');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'c_lim')) like '%desde Bs 20.000%',
                         'Maribel tampoco aprueba exactamente Bs 20.000 (desde Bs 20.000 aprueba Ronald)');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select nivel = 'Gerente General' and puedo_aprobar from public.erp_pendientes() where id = :'c_met'), 'la compra de Bs 35.000 va a la bandeja de Ronald');
select public.erp_compra_decidir(:'c_met', true, null);
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_compra_anular(:'c_lim', 'Se compra el próximo mes');
select pg_temp.verificar(public.erp_saldo(:'env', 'BOB') = 0, 'aprobada pero no recibida: la OC de bolsas todavía no es deuda');
reset role;
-- Quien pidió (Edwin, producción y báscula) confirma que llegó (decisión del dueño); no ve deudas ni toca nada más.
select pg_temp.como(:'edw');
set role authenticated;
select pg_temp.requisito(pg_temp.falla(format('select public.erp_compra_recibir(%L, %L)', :'oc_bol', 'F-2231')) is null,
                         'quien pidió (Edwin, producción y báscula) confirma que llegaron las bolsas (requerimiento de insumos: «Recibe: quien pidió»)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'c_met', 'Prueba')) like '%permiso%'
                         and not public.erp_acceso() and (select count(*) from public.erp_saldos()) = 0,
                         'Edwin solo confirma la recepción: no anula compras ni ve deudas');
reset role;
select pg_temp.verificar((select estado = 'recibida' and recibido_por = :'edw' from public.erp_compras where id = :'oc_bol'),
                         'la OC de bolsas queda recibida por Edwin');
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_compra_recibir(:'c_met', null);
select pg_temp.verificar(public.erp_saldo(:'env', 'BOB') = 8500 and public.erp_saldo(:'met', 'BOB') = 35000,
                         'recibidas: se debe Bs 8.500 a Envases del Sur y Bs 35.000 a Metalmecánica Gran Chaco');
select pg_temp.verificar((select (c -> 'compra' ->> 'con_oc')::boolean and c -> 'compra' ->> 'factura_numero' = 'F-2231' and jsonb_array_length(c -> 'lineas') = 1
                            from public.erp_compra_detalle(:'oc_bol') c), 'la OC tiene su detalle y el número de factura para imprimir');
reset role;

-- ═══ 4. Soya: anticipo, camiones de báscula al lote, precio y ajuste que aprueba Ronald ══════════════════════════════
-- Anticipo antes de cerrar el lote (Bs 20.000, urgente): lo firma Ronald y lo paga Maribel desde el BNB.
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":20000,"medio":"transferencia","nota":"Anticipo de cosecha"}', :'soy')::jsonb) as an_soy \gset
select public.erp_pago_urgente(:'an_soy', 'El productor pide el anticipo para la cosecha');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_decidir(%L, true, null)', :'an_soy')) like '%desde Bs 20.000%',
                         'el anticipo de Bs 20.000 no lo firma Maribel');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_pago_decidir(:'an_soy', true, null);
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, %L)', :'an_soy', :'bnb', 'TRF-9001')) like '%Jefe administrativo financiero o el Gerente General%',
                         'Rosalía no ejecuta pagos');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_pago_hacer(:'an_soy', :'bnb', 'TRF-9001');
select pg_temp.verificar(public.erp_saldo(:'soy', 'BOB') = -20000, 'anticipo pagado: el productor queda con Bs 20.000 a favor');
reset role;
-- Edwin pesa tres camiones de soya en báscula (30 t netas tras el descuento por calidad).
select id as soya from public.productos where nombre = 'Soya en grano' \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos, clase, origen, estado)
  values (:'soya', 'SOY-525-1', current_date - 6, 'granel', 0, 'materia_prima', 'recepcion', 'liberado') returning id as lsoy1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos, clase, origen, estado)
  values (:'soya', 'SOY-525-2', current_date - 6, 'granel', 0, 'materia_prima', 'recepcion', 'liberado') returning id as lsoy2 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos, clase, origen, estado)
  values (:'soya', 'SOY-525-3', current_date - 6, 'granel', 0, 'materia_prima', 'recepcion', 'liberado') returning id as lsoy3 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, kg_producidos, clase, origen, estado)
  values (:'soya', 'SOY-525-4', current_date - 6, 'granel', 0, 'materia_prima', 'recepcion', 'liberado') returning id as lsoy4 \gset
select id as silo from public.silos order by 1 limit 1 \gset
insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer, bruto_kg, tara_kg, humedad_base, impurezas_base,
                                       descuento_kg, registrado_por, ticket_salida, lote_id, silo_id, humedad_pct, impurezas_pct)
values ('materia_prima', now() - interval '6 days', :'prov', :'soya', 'G-101', '1122ABC', 'Luis Flores', 25000, 15000, 13, 1, 0, :'edw', 'T-501', :'lsoy1', :'silo', 12.5, 0.8),
       ('materia_prima', now() - interval '5 days', :'prov', :'soya', 'G-102', '1123ABC', 'Luis Flores', 25050, 15000, 13, 1, 40, :'edw', 'T-502', :'lsoy2', :'silo', 12.5, 0.8),
       ('materia_prima', now() - interval '4 days', :'prov', :'soya', 'G-103', '1124ABC', 'Raúl Cruz', 24990, 15000, 13, 1, 0, :'edw', 'T-503', :'lsoy3', :'silo', 12.5, 0.8);
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_soya_sincronizar() >= 3 as sinc \gset
select pg_temp.verificar(:'sinc', 'los camiones cerrados en báscula entran solos al lote abierto del productor');
select id as lote, numero as lote_num from public.erp_soya_lotes() where tercero_id = :'soy' and estado = 'abierto' \gset
select pg_temp.verificar((select camiones = 3 and kilos = 30000 from public.erp_soya_lotes() where id = :'lote'),
                         'un lote con varios camiones: 3 camiones, 30.000 kg netos menos descuento');
select pg_temp.verificar((select soya_kg_sin_precio = 30000 from public.erp_saldos() where tercero_id = :'soy'), 'mientras no hay precio, se ve la soya recibida sin precio');
select public.erp_soya_proponer_precio(:'lote', 'BOB', 2900, true, null, 'Precio negociado por lote');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_decidir_precio(%L, true, null)', :'lote')) like '%Gerente General%',
                         'Rosalía no aprueba el precio que propuso');
reset role;
-- Llega un cuarto camión después de cerrar el precio: no entra al lote cerrado.
insert into public.recepciones_planta (tipo, fecha, proveedor_id, producto_id, guia, placa, chofer, bruto_kg, tara_kg, humedad_base, impurezas_base,
                                       descuento_kg, registrado_por, ticket_salida, lote_id, silo_id, humedad_pct, impurezas_pct)
values ('materia_prima', now() - interval '2 days', :'prov', :'soya', 'G-104', '1122ABC', 'Luis Flores', 24800, 15000, 13, 1, 0, :'edw', 'T-510', :'lsoy4', :'silo', 12.5, 0.8);
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_soya_sincronizar();
select pg_temp.verificar((select camiones = 3 from public.erp_soya_lotes() where id = :'lote')
                         and (select count(*) = 1 from public.erp_soya_lotes() where tercero_id = :'soy' and estado = 'abierto' and kilos = 9800),
                         'el camión que llega después del precio abre un lote nuevo (el lote cerrado no recibe camiones)');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_decidir_precio(%L, true, null)', :'lote')) like '%Gerente General%',
                         'Maribel no aprueba el precio de la soya');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select puedo_aprobar and monto = 87000 from public.erp_pendientes() where clase = 'soya_precio' and id = :'lote'),
                         'Ronald ve en su bandeja el precio del lote: 30 t × Bs 2.900 = Bs 87.000');
select public.erp_soya_decidir_precio(:'lote', true, null);
select pg_temp.verificar(public.erp_saldo(:'soy', 'BOB') = 67000, 'precio aprobado: nace la deuda del lote (87.000 − 20.000 de anticipo = 67.000)');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_ajuste_registrar(%L, %L, 2880, %L)', :'lote', 'precio', '')) like '%motivo%',
                         'un ajuste sin motivo no se registra');
select public.erp_soya_ajuste_registrar(:'lote', 'precio', 2880, 'Rebaja acordada por humedad del lote') as aju \gset
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_ajuste_decidir(%L, true, null)', :'aju')) like '%Gerente General%',
                         'Maribel no aprueba el ajuste del lote');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_soya_ajuste_decidir(:'aju', true, null);
select pg_temp.verificar((select monto = 86400 and precio_t = 2880 from public.erp_soya_lotes() where id = :'lote') and public.erp_saldo(:'soy', 'BOB') = 66400,
                         'ajuste de precio aprobado por Ronald: lote Bs 86.400; se debe Bs 66.400');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":70000,"medio":"transferencia"}'')', :'soy'))
                         like '%supera lo que se le debe%', 'un pago no supera la deuda del lote');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":60000,"medio":"efectivo"}'')', :'soy'))
                         like '%Bs 50.000%', 'desde Bs 50.000 no se paga en efectivo');
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":30000,"medio":"transferencia","origen_tipo":"soya","origen_id":"%s","nota":"Abono parcial lote"}', :'soy', :'lote')::jsonb) as p_soy \gset
reset role;

-- ═══ 5. Fletes y estiba ══════════════════════════════════════════════════════════════════════════════════════════
-- Viajes: dos camiones de exportación (Villamontes) y dos nacionales (Gran Chaco), cargados por la Cuadrilla San Antonio;
-- un tercer camión nacional queda programado (se usa en el control de crédito).
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst_pe from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cpe', :'fab', :'dst_pe', :'har') returning id as m_pe \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cgr', :'fab', :'dst_pe', :'har') returning id as m_gr \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'m_pe', :'trv', :'chv', :'vv1', 45060, 15000, (:'mp'::date + 23) + time '08:00', (:'mp'::date + 23) + time '11:00', :'cua') returning id as e1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'m_pe', :'trv', :'chv', :'vv2', 45060, 15000, now() - interval '30 hours', now() - interval '27 hours', :'cua') returning id as e2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'m_gr', :'trg', :'chg', :'vg1', 45060, 15000, (:'mp'::date + 13) + time '08:00', (:'mp'::date + 13) + time '11:00', :'cua') returning id as n0 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg, inicio_carga, fin_carga, cuadrilla_id)
  values (:'m_gr', :'trg', :'chg', :'vg1', 45060, 15000, now() - interval '6 days 4 hours', now() - interval '6 days 1 hour', :'cua') returning id as n1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, peso_bruto_kg, tara_kg)
  values (:'m_gr', :'trg', :'chg', :'vg1', 45060, 15000) returning id as n2 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
select x, :'har', 'HI-525', 'saco_50', 600, 30000 from unnest(array[:'e1', :'e2', :'n0', :'n1', :'n2']::uuid[]) x;
-- La tarifa de estiba del saco de 50 kg ya regía el mes pasado (catálogo de logística).
insert into public.tarifas_estiba_vigencia (presentacion, monto_bs, vigente_desde) values ('saco_50', 0.70, :'mp'::date - 30);
insert into public.costos_viaje (asignacion_id, tarifa, tarifa_tipo, moneda)
select x, case when x in (:'e1', :'e2') then 12250 else 3500 end, 'viaje', 'BOB' from unnest(array[:'e1', :'e2', :'n0', :'n1']::uuid[]) x;
update public.asignaciones set etapa = 'en_ruta' where id in (:'e1', :'e2', :'n0', :'n1');
update public.asignaciones set etapa = 'entregado', llegada_destino = coalesce(fin_carga, now()) + interval '30 hours' where id in (:'e1', :'n0');
update public.asignaciones set etapa = 'entregado', llegada_destino = now() where id in (:'e2', :'n1');

-- Anticipo al chofer de Villamontes antes de liquidar el viaje (a cuenta del transportista, efectivo de la caja).
select pg_temp.como(:'tat');
set role authenticated;
-- (el punto de retorno deshace el registro si el sistema lo acepta; la división entre cero de antes se evaluaba al
-- planificar la consulta, antes de llamar a la función, y el control nunca llegaba a probar el permiso)
savepoint anticipo_tatiana;
select pg_temp.requisito(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":500,"medio":"efectivo"}'')', :'soy')) like '%permiso%',
                         'Tatiana (despacho) no registra anticipos fuera de fletes (anticipo de Bs 500 al productor de soya)');
rollback to savepoint anticipo_tatiana;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","beneficiario_id":"%s","moneda":"BOB","monto":2000,"medio":"efectivo","nota":"Viáticos viaje a Desaguadero"}', :'tvi', :'cho')::jsonb) as an_cho \gset
select pg_temp.verificar((select beneficiario_id = :'cho' and tercero_id = :'tvi' from public.erp_pagos where id = :'an_cho'),
                         'Tatiana registra el anticipo al chofer, a cuenta del transportista, antes de liquidar el viaje');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_pago_urgente(:'an_cho', 'El camión sale hoy');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_pago_decidir(:'an_cho', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, null)', :'an_cho', :'cc')) like '%caja chica no paga%', 'la caja chica no paga anticipos');
select public.erp_pago_hacer(:'an_cho', :'caja', null);
reset role;

-- Liquidaciones de flete: Tatiana las arma; las firma Maribel (< Bs 20.000) o Ronald (desde Bs 20.000).
select pg_temp.como(:'tat');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and sum(monto_bs) = 24500 from public.erp_fletes_pendientes() where tercero_id = :'tvi')
                         and (select count(*) = 2 and sum(monto_bs) = 7000 from public.erp_fletes_pendientes() where tercero_id = :'tgc'),
                         'viajes entregados por liquidar: Villamontes 2 × Bs 12.250 y Gran Chaco 2 × Bs 3.500');
select public.erp_flete_liquidar('quincena', array[:'e1', :'e2']::uuid[], 'Quincena exportación') as fl_vi \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_flete_liquidar(%L, %L::uuid[], null)', 'viaje', array[:'n0', :'n1']::text[])) like '%un viaje a la vez%',
                         'por viaje se liquida un viaje a la vez');
select public.erp_flete_liquidar('viaje', array[:'n0']::uuid[], null) as fl_gc \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_flete_decidir(%L, true, null)', :'fl_gc')) like '%No le corresponde%', 'Tatiana no aprueba sus liquidaciones');
-- (antes este control exigía que despacho NO viera la estiba, lo contrario del requisito de la línea siguiente)
select pg_temp.requisito((select count(*) = 4 from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'),
                         'Tatiana (despacho/logística) ve la estiba por liquidar, como los fletes');
-- (el punto de retorno deshace la liquidación de prueba: la estiba la liquida Rosalía más abajo)
savepoint estiba_tatiana;
select pg_temp.requisito(pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L::jsonb, null)', 'dia',
                           jsonb_build_array(jsonb_build_object('asignacion_id', :'n1', 'cuadrilla_id', :'cua')))) is null,
                         'Tatiana (despacho/logística) liquida la estiba, como indica el reparto de funciones (el levantamiento dice estiba solo administración y gerencia: a confirmar)');
rollback to savepoint estiba_tatiana;
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_flete_decidir(%L, true, null)', :'fl_vi')) like '%desde Bs 20.000%',
                         'la quincena de Villamontes (Bs 24.500) no la firma Maribel');
select public.erp_flete_decidir(:'fl_gc', true, null);
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_flete_decidir(:'fl_vi', true, null);
select pg_temp.verificar(public.erp_saldo(:'tvi', 'BOB') = 22500 and public.erp_saldo(:'tgc', 'BOB') = 3500,
                         'deuda de fletes: Villamontes 24.500 − 2.000 de anticipo al chofer = 22.500; Gran Chaco 3.500');
reset role;

-- Estiba: Rosalía liquida por cuadrilla (la carga de hoy y la acumulada); la aprueba Maribel sin límite de monto.
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar((select count(*) = 4 and bool_and(monto_bs > 0) from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'),
                         'las cuatro cargas de la Cuadrilla San Antonio están por liquidar con su monto');
select coalesce(sum(monto_bs) filter (where asignacion_id = :'n1'), 0) as est_dia, coalesce(sum(monto_bs) filter (where asignacion_id <> :'n1'), 0) as est_acu
  from public.erp_estiba_pendientes() where cuadrilla_id = :'cua' \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L::jsonb, null)', 'dia',
                           jsonb_build_array(jsonb_build_object('asignacion_id', :'n1', 'cuadrilla_id', :'cua'), jsonb_build_object('asignacion_id', :'e2', 'cuadrilla_id', :'cua'))))
                         like '%un solo día%', 'la liquidación del día lleva cargas de un solo día');
select public.erp_estiba_liquidar('dia', jsonb_build_array(jsonb_build_object('asignacion_id', :'n1', 'cuadrilla_id', :'cua')), 'Carga del día') as es_dia \gset
select public.erp_estiba_liquidar('acumulada', (select jsonb_agg(jsonb_build_object('asignacion_id', asignacion_id, 'cuadrilla_id', cuadrilla_id))
                                                  from public.erp_estiba_pendientes() where cuadrilla_id = :'cua'), 'Acumulado') as es_acu \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_decidir(%L, true, null)', :'es_dia')) like '%nadie aprueba lo que registró%',
                         'Rosalía no aprueba la estiba que liquidó');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_estiba_decidir(:'es_dia', true, null);
select public.erp_estiba_decidir(:'es_acu', true, null);
select pg_temp.verificar(public.erp_saldo(:'tcu', 'BOB') = :est_dia + :est_acu and :est_dia + :est_acu > 0,
                         format('estiba aprobada por Maribel: se debe Bs %s a la cuadrilla', :est_dia + :est_acu));
reset role;

-- ═══ 6. Pagos: propuesta del día fijo, firmas en dos niveles, firma anulada por cambio de cuenta ═════════════════════
select pg_temp.como(:'tat');
set role authenticated;
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":10000,"medio":"transferencia","origen_tipo":"flete","origen_id":"%s","nota":"Abono quincena"}', :'tvi', :'fl_vi')::jsonb) as p_fle \gset
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":8500,"medio":"transferencia","origen_tipo":"compra","origen_id":"%s"}', :'env', :'oc_bol')::jsonb) as p_bol \gset
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":35000,"medio":"transferencia","origen_tipo":"compra","origen_id":"%s"}', :'met', :'c_met')::jsonb) as p_met \gset
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":%s,"medio":"efectivo","origen_tipo":"estiba","origen_id":"%s"}', :'tcu', :est_dia + :est_acu, :'es_acu')::jsonb) as p_est \gset
select pg_temp.verificar(pg_temp.falla('select public.erp_propuesta_crear(current_date + 2, null)') like '%día fijo de pagos%', 'la propuesta va en el día fijo que fijó Ronald');
select public.erp_propuesta_crear(current_date + 1, 'Pagos de la semana') as prop \gset
select pg_temp.verificar(public.erp_propuesta_pagos(:'prop', array[:'p_soy', :'p_bol', :'p_met', :'p_fle', :'p_est']::uuid[]) = 5, 'Rosalía arma la propuesta con cinco pagos');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_decidir(%L, true, null)', :'p_bol')) like '%propuesta del día de pagos%',
                         'un pago de la propuesta no se firma suelto antes de presentarla');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_propuesta_presentar(:'prop');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_propuesta_firmar(%L)', :'prop')) like '%No hay pagos%', 'Rosalía no firma la propuesta que presentó');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar((select me_toca = 3 from public.erp_propuestas_lista() where id = :'prop'), 'a Maribel le tocan los tres pagos de menos de Bs 20.000');
select pg_temp.verificar(public.erp_propuesta_firmar(:'prop') = 3, 'Maribel firma bolsas, flete y estiba');
select pg_temp.verificar((select count(*) = 2 from public.erp_pagos where propuesta_id = :'prop' and estado = 'registrado' and monto >= 20000),
                         'los pagos de Bs 30.000 y Bs 35.000 esperan la firma de Ronald');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar(public.erp_propuesta_firmar(:'prop') = 2, 'Ronald firma soya (Bs 30.000) y mantenimiento (Bs 35.000)');
reset role;
-- Envases del Sur cambia de cuenta después de la firma: la firma de su pago se anula.
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_cuenta_registrar(:'env', 'Banco Mercantil Santa Cruz', '4010998877', 'Envases del Sur SRL', 'BOB');
select pg_temp.verificar((select estado = 'registrado' and aprobado_por is null and nota like '%cambió la cuenta bancaria%' from public.erp_pagos where id = :'p_bol'),
                         'cambio de cuenta del proveedor después de la firma: la firma del pago se anula');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, %L)', :'p_bol', :'bnb', 'TRF-9100')) like '%Solo se paga lo aprobado%',
                         'el pago con la firma anulada no se puede hacer');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.erp_avisos_pendientes() where texto like 'Cambió la cuenta bancaria de Envases del Sur SRL%anuló la firma de 1 pago%'),
                         'Ronald recibe el aviso del cambio de cuenta y de la firma anulada');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(public.erp_propuesta_firmar(:'prop') = 1, 'Maribel vuelve a firmar el pago con la cuenta nueva');
select pg_temp.verificar((select cuenta like 'Banco Mercantil%' from public.erp_pagos_lista() where id = :'p_bol'), 'el pago queda con la cuenta nueva');
select public.erp_pago_hacer(:'p_bol', :'bnb', 'TRF-9101');
select public.erp_pago_hacer(:'p_met', :'bnb', 'TRF-9102');
select public.erp_pago_hacer(:'p_fle', :'bnb', 'TRF-9103');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_hacer(%L, %L, null)', :'p_est', :'bnb')) like '%sale de una caja%', 'el pago en efectivo sale de una caja');
select public.erp_pago_hacer(:'p_est', :'caja', 'Recibo 0451');
select pg_temp.verificar(public.erp_saldo(:'env', 'BOB') = 0 and public.erp_saldo(:'met', 'BOB') = 0 and public.erp_saldo(:'tvi', 'BOB') = 12500
                         and public.erp_saldo(:'tcu', 'BOB') = 0,
                         'pagos hechos: bolsas y mantenimiento en cero; Villamontes debe 12.500 (pago parcial); cuadrilla en cero');
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'caja') = 15000 - 2000 - (:est_dia + :est_acu),
                         'la caja baja por el anticipo al chofer y el pago de estiba');
reset role;

-- ═══ 7. Ventas, cobros, diferencia de cambio, límite de crédito y cheques ════════════════════════════════════════════
-- Exportación: contrato en USD (USD 500/t, 30 t por camión = USD 15.000), 20 % de anticipo proporcional, 30 días desde la factura.
select pg_temp.como(:'com');
set role authenticated;
select public.erp_venta_registrar(jsonb_build_object('tipo', 'exportacion', 'documento', 'contrato', 'referencia', 'CT-2026-045', 'tercero_id', :'tpe',
  'producto_id', :'har', 'toneladas', 60, 'moneda', 'USD', 'precio_t', 500, 'incoterm', 'CPT Desaguadero', 'forma_pago', 'anticipo_y_saldo',
  'anticipo_aplicacion', 'proporcional', 'anticipo_pct', 20, 'plazo_dias', 30, 'plazo_desde', 'factura', 'facturacion', 'camion')) as vx \gset
select public.erp_venta_registrar(jsonb_build_object('tipo', 'nacional', 'documento', 'pedido', 'referencia', 'WhatsApp El Granero', 'tercero_id', :'tgr',
  'producto_id', :'har', 'moneda', 'BOB', 'precio_t', 4200, 'forma_pago', 'credito', 'plazo_dias', 15, 'facturacion', 'camion', 'flete', 'incluido')) as vn \gset
select pg_temp.requisito((select estado from public.erp_ventas where id = :'vx') = 'registrada' and (select estado from public.erp_ventas where id = :'vn') = 'registrada',
                         'el contrato de exportación y el pedido nacional a crédito esperan la aprobación de Ronald');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vn', 'numero', 'N-0000', 'camiones', jsonb_build_array(:'n0')))) is not null,
                         'el pedido nacional a crédito no se factura mientras espera la aprobación');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vx')) like '%Gerente General%', 'Maribel no aprueba contratos de exportación');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_venta_decidir(%L, true, null)', :'vn')) like '%Gerente General%', 'Maribel no aprueba el pedido nacional a crédito');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_credito_fijar(%L, %L, 400000, 15)', :'tgr', 'BOB')) like '%Gerente General%', 'Maribel no fija límites de crédito');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and bool_and(puedo_aprobar) from public.erp_pendientes_ventas() where clase = 'venta' and id in (:'vx', :'vn')),
                         'el contrato y el pedido nacional a crédito están en la bandeja de Ronald');
select public.erp_venta_decidir(:'vx', true, null);
select public.erp_venta_decidir(:'vn', true, null);
select pg_temp.verificar((select estado = 'aprobada' and decidido_por = :'ron' from public.erp_ventas where id = :'vn'), 'Ronald aprueba el pedido nacional a crédito');
select public.erp_credito_fijar(:'tgr', 'BOB', 400000, 15);
reset role;
-- Anticipo del importador (mes pasado, TC 6,96): lo registra Rosalía, lo confirma Ronald.
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'anticipo', 'venta_id', :'vx', 'fecha', :'mp'::date + 19, 'moneda', 'USD', 'recibido', 6000,
  'medio', 'transferencia', 'cuenta_id', :'usd', 'referencia', 'SWIFT 20-11')) as ant_x \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cobro_confirmar(%L)', :'ant_x')) like '%Gerente General%', 'Rosalía no confirma cobros');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cobro_confirmar(%L)', :'ant_x')) like '%Gerente General%', 'Maribel tampoco: los cobros los confirma Ronald');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_cobro_confirmar(:'ant_x');
select pg_temp.verificar((select a_favor = 6000 from public.erp_cartera() where tercero_id = :'tpe' and moneda = 'USD'), 'anticipo confirmado: USD 6.000 a favor del importador');
reset role;
-- Facturas por camión: E-001 del mes pasado (TC 6,96) y E-002 de hoy (TC 6,97).
select pg_temp.como(:'tat');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vx', 'numero', 'E-001', 'camiones', jsonb_build_array(:'e1'))))
                         like '%administración%', 'despacho no emite facturas');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_factura_emitir(%L)', jsonb_build_object('venta_id', :'vx', 'numero', 'E-001', 'camiones', jsonb_build_array(:'e1', :'e2'))))
                         like '%por camión%', 'exportación: una cuenta por cobrar por camión');
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vx', 'numero', 'E-001', 'fecha', :'mp'::date + 24, 'camiones', jsonb_build_array(:'e1'),
  'dex', 'DEX 2026-701-1188', 'certificados', 'Origen CAN 4471 · Fitosanitario SENASAG 9921')) as fx1 \gset
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vx', 'numero', 'E-002', 'camiones', jsonb_build_array(:'e2'), 'dex', 'DEX 2026-701-1254')) as fx2 \gset
select pg_temp.verificar((select total = 15000 and tc = 6.96 and cobrado = 3000 and saldo = 12000 and vence = :'mp'::date + 54 and dex like 'DEX%' and certificados like '%Fitosanitario%'
                            from public.erp_facturas_lista(:'tpe') where id = :'fx1')
                         and (select total = 15000 and tc = 6.97 and cobrado = 3000 and saldo = 12000 from public.erp_facturas_lista(:'tpe') where id = :'fx2'),
                         'facturas de USD 15.000 al TC oficial de su día (6,96 y 6,97), con el 20 % del anticipo descontado, DEX y certificados');
-- Cobro de E-001 hoy (TC 6,97): llegan USD 11.965 y el banco cobra USD 35 de comisión; la factura se cobra completa.
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tpe', 'moneda', 'USD', 'recibido', 11965, 'comision', 35,
  'medio', 'transferencia', 'cuenta_id', :'usd', 'referencia', 'SWIFT 16-12')) as cob_x \gset
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_cobro_confirmar(:'cob_x');
select pg_temp.verificar((select saldo = 0 from public.erp_facturas_lista(:'tpe') where id = :'fx1') and (select saldo = 12000 from public.erp_facturas_lista(:'tpe') where id = :'fx2'),
                         'cobro con comisión descontada: E-001 queda cobrada por su monto completo');
select pg_temp.verificar((select sum(dif_bs) filter (where factura = 'E-001') = 120 and sum(dif_bs) filter (where factura = 'E-002') = -30
                            from public.erp_dif_cambio(:'mp'::date, current_date)),
                         'diferencia de cambio en Bs: +120 en el cobro de E-001 (12.000 × 0,01) y −30 en el anticipo aplicado a E-002');
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'usd') = 5000 + 6000 + 11965, 'al BNB USD entra lo recibido (sin la comisión)');
reset role;
-- Nota de crédito por diferencia de peso en destino: solo Ronald.
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_nc_registrar(:'fx2', 'diferencia_destino', 150, 'Faltante de 300 kg en Desaguadero', null) as nc \gset
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_nc_decidir(%L, true, null)', :'nc')) like '%solo el Gerente General%', 'Maribel no aprueba notas de crédito');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_nc_decidir(:'nc', true, null);
select pg_temp.verificar((select saldo = 11850 from public.erp_facturas_lista(:'tpe') where id = :'fx2'), 'nota de crédito aprobada por Ronald: E-002 queda en USD 11.850');
reset role;

-- Nacional: N-0999 (mes pasado, vencida) y N-1001 (hace 6 días) por Bs 126.000 cada una (30 t × Bs 4.200).
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vn', 'numero', 'N-0999', 'fecha', :'mp'::date + 14, 'camiones', jsonb_build_array(:'n0'))) as fn0 \gset
select public.erp_factura_emitir(jsonb_build_object('venta_id', :'vn', 'numero', 'N-1001', 'fecha', current_date - 6, 'camiones', jsonb_build_array(:'n1'))) as fn1 \gset
select pg_temp.verificar((select pendiente = 252000 and vencido = 126000 and limite = 400000 from public.erp_cartera() where tercero_id = :'tgr' and moneda = 'BOB'),
                         'cartera de El Granero: Bs 252.000 pendientes, Bs 126.000 vencidos, límite Bs 400.000');
select pg_temp.verificar((public.erp_control_camion(:'n2') ->> 'credito_requiere')::boolean, 'con deuda vencida, el siguiente camión espera la autorización de Ronald');
reset role;
select pg_temp.requisito(public.erp_control_despacho_activo()
                         and pg_temp.falla(format('update public.asignaciones set etapa = %L where id = %L', 'en_ruta', :'n2')) like '%deuda vencida%',
                         'con el control de despacho encendido, el camión del cliente con deuda vencida queda esperando la autorización');
select pg_temp.como(:'ros');
set role authenticated;
-- El cliente entrega un cheque de Bs 126.000 por la factura vencida: queda en cartera hasta que el banco acredite.
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tgr', 'fecha', current_date - 1, 'moneda', 'BOB', 'recibido', 126000,
  'medio', 'cheque', 'cuenta_id', :'bnb', 'cheque_numero', '00123456', 'cheque_banco', 'Banco Unión', 'cheque_fecha', current_date - 1)) as chq_a \gset
select pg_temp.verificar((select estado = 'en_cartera' from public.erp_cobros where id = :'chq_a')
                         and (select cheques_cartera = 126000 from public.erp_cartera() where tercero_id = :'tgr' and moneda = 'BOB')
                         and (select saldo = 126000 from public.erp_facturas_lista(:'tgr') where id = :'fn0'),
                         'cheque recibido: en cartera, la factura aún no se da por cobrada');
select pg_temp.requisito((select vencido = 0 from public.erp_cartera() where tercero_id = :'tgr' and moneda = 'BOB'),
                         'con el cheque en cartera la factura deja de figurar como deuda vencida (regla de cheques aprobada)');
select pg_temp.requisito(not (public.erp_control_camion(:'n2') ->> 'credito_requiere')::boolean,
                         'con el cheque en cartera la deuda vencida ya no detiene el despacho del siguiente camión');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select puedo_confirmar from public.erp_cheques_cartera() where id = :'chq_a'), 'el cheque está en la lista de Ronald para confirmar');
select public.erp_cobro_confirmar(:'chq_a');
select pg_temp.verificar((select saldo = 0 from public.erp_facturas_lista(:'tgr') where id = :'fn0')
                         and (select vencido = 0 and pendiente = 126000 and cheques_cartera = 0 from public.erp_cartera() where tercero_id = :'tgr' and moneda = 'BOB'),
                         'cheque acreditado (cobrado): N-0999 queda en cero y ya no hay deuda vencida');
reset role;
-- Cheque diferido por Bs 50.000 a 12 días (abono a N-1001).
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_cobro_registrar(jsonb_build_object('tipo', 'cobro', 'tercero_id', :'tgr', 'moneda', 'BOB', 'recibido', 50000, 'medio', 'cheque', 'cuenta_id', :'bnb',
  'cheque_numero', '00123470', 'cheque_banco', 'Banco Unión', 'cheque_fecha', current_date + 12)) as chq_b \gset
reset role;
-- Límite de crédito: el pedido que sigue (N2, Bs 126.000) supera el límite si se suma a lo pendiente.
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_credito_fijar(:'tgr', 'BOB', 200000, 15);
select pg_temp.requisito((public.erp_control_camion(:'n2') ->> 'credito_requiere')::boolean,
                         'límite Bs 200.000, pendiente Bs 126.000 y el camión N2 lleva Bs 126.000 más: el pedido supera el límite y espera a Ronald');
select public.erp_credito_fijar(:'tgr', 'BOB', 100000, 15);
select pg_temp.verificar((public.erp_control_camion(:'n2') ->> 'credito_requiere')::boolean, 'con límite de Bs 100.000 y Bs 126.000 pendientes, el camión espera la autorización');
select pg_temp.requisito(public.erp_control_despacho_activo(), 'el control de despacho está activo («el despacho espera su autorización»)');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla('select public.erp_control_despacho_fijar(false)') like '%Solo el Gerente General%', 'Maribel no apaga el control de despacho');
reset role;
select pg_temp.verificar(pg_temp.falla(format('update public.asignaciones set etapa = %L where id = %L', 'en_ruta', :'n2')) like '%límite de crédito%',
                         'con el control encendido, el camión N2 no sale sin autorización');
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_despacho_autorizar(%L, %L, null, %L)', :'n2', 'credito', 'Cliente antiguo')) like '%Gerente General%',
                         'Maribel no autoriza el despacho sobre el límite');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_despacho_autorizar(:'n2', 'credito', null, 'Cliente antiguo; paga con cheque la próxima semana');
reset role;
update public.asignaciones set etapa = 'en_ruta' where id = :'n2';
select pg_temp.verificar((select etapa = 'en_ruta' from public.asignaciones where id = :'n2'), 'con la autorización de Ronald el camión sale');

-- ═══ 8. Caja chica: gastos, rendición, reposición y arqueo sorpresa ═════════════════════════════════════════════════
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(%L)', jsonb_build_object('caja_id', :'cc', 'concepto', 'Taxi', 'monto', 50, 'comprobante', 'sin_comprobante')))
                         like '%custodio%', 'Maribel no gasta de la caja chica: solo la custodia (Rosalía)');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'fecha', :'mp'::date + 19, 'concepto', 'Rodamiento para el elevador', 'monto', 850, 'comprobante', 'factura', 'comprobante_numero', '3321'));
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'fecha', :'mp'::date + 26, 'concepto', 'Diésel para montacargas', 'monto', 600, 'comprobante', 'factura', 'comprobante_numero', '8812'));
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(%L)', jsonb_build_object('caja_id', :'cc', 'concepto', 'Soldadura', 'monto', 1200, 'comprobante', 'recibo', 'comprobante_numero', '15')))
                         like '%Bs 1.000%', 'tope de Bs 1.000 por gasto de caja chica');
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'concepto', 'Pasajes a Tarija (trámite SENASAG)', 'monto', 150, 'comprobante', 'sin_comprobante'));
select public.erp_cc_gasto_registrar(jsonb_build_object('caja_id', :'cc', 'concepto', 'Material de limpieza ' || x, 'monto', 950, 'comprobante', 'recibo', 'comprobante_numero', 'R-' || x))
  from generate_series(1, 4) x;
select pg_temp.verificar((select saldo = 4600 and por_rendir = 5400 and gastos_por_rendir = 7 from public.erp_cc_estado() where caja_id = :'cc'),
                         'caja chica: Bs 5.400 gastados, Bs 4.600 en caja');
reset role;
-- Regla aprobada: rendición semanal o al gastar la mitad del fondo. ¿El sistema la pide?
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar((select por_rendir / fondo > 0.5 from public.erp_cc_estado() where caja_id = :'cc'), 'gastado el 54 % del fondo (Bs 5.400 de 10.000)');
select pg_temp.requisito((select toca_rendir and toca_rendir_motivo like '%54 %' from public.erp_cc_estado() where caja_id = :'cc')
                         and exists (select 1 from public.erp_pendientes_caja() where clase = 'rendir_caja_chica' and id = :'cc'),
                         'aviso de rendición de caja chica (semanal o al gastar el 50 % del fondo): erp_cc_estado y erp_pendientes_caja lo marcan');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select public.erp_cc_rendir(:'cc') as ren \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_rendicion_decidir(%L, true, %L, null)', :'ren', :'bnb')) like '%custodio no aprueba%', 'Rosalía no aprueba su propia reposición');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_rendicion_decidir(%L, true, %L, null)', :'ren', :'bnb')) like '%Jefe administrativo financiero%',
                         'la reposición la aprueba Maribel (no Ronald)');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_cc_rendicion_decidir(:'ren', true, :'bnb', null);
select pg_temp.verificar((select saldo = 10000 and por_rendir = 0 from public.erp_cc_estado() where caja_id = :'cc'), 'reposición aprobada por Maribel: la caja chica vuelve a Bs 10.000');
reset role;
-- Lista de control del mes pasado antes del arqueo de este mes.
select pg_temp.verificar((select cantidad = 1 from public.erp__cierre_control(:'mp') where clave = 'arqueo'), 'el mes pasado no tuvo arqueo de caja chica: la lista de control lo marca');
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_arqueo_registrar(%L, 10000, null)', :'cc')) like '%Jefe administrativo financiero o el Gerente General%',
                         'Rosalía no arquea su propia caja');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_arqueo_registrar(:'cc', 9990, 'Faltan Bs 10 de cambio') as arq \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_arqueo_decidir(%L, true, null)', :'arq')) like '%Gerente General%', 'Maribel no aprueba el ajuste de su arqueo');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_arqueo_decidir(:'arq', true, null);
select pg_temp.verificar((select saldo from public.erp_cuentas_propias() where id = :'cc') = 9990, 'arqueo sorpresa con Bs 10 de faltante, ajuste aprobado por Ronald');
reset role;
select pg_temp.requisito((select cantidad = 1 from public.erp__cierre_control(:'mp') where clave = 'arqueo'),
                         'el arqueo de este mes no cuenta como el arqueo mensual del mes pasado (arqueo sorpresa mensual)');
-- El arqueo sorpresa del mes pasado lo hizo Maribel el día 28 y cuadró (Bs 8.550). La app registra el arqueo con la fecha
-- del día, así que se carga directo; sin él, el mes pasado no se puede cerrar (antes contaba el arqueo de este mes).
insert into public.erp_arqueos (caja_id, fecha, contado, saldo_sistema, estado, hecho_por) values (:'cc', :'mp'::date + 27, 8550, 8550, 'cuadra', :'mar');
select pg_temp.verificar((select cantidad = 0 from public.erp__cierre_control(:'mp') where clave = 'arqueo'),
                         'con el arqueo del día 28 del mes pasado, la lista de control de ese mes queda conforme');

-- ═══ 9. Bancos: conciliación del mes pasado ══════════════════════════════════════════════════════════════════════
-- Rosalía concilia con el cargo de contadora (decisión del dueño: la contadora registra compras y concilia).
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_cargo_asignar(:'ros', 'contadora');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
-- La compra de prueba se deshace (punto de guardado) para no cambiar el resto del escenario.
savepoint contadora_compra;
select pg_temp.requisito(pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","moneda":"BOB","forma_pago":"credito","lineas":[{"descripcion":"Bolsas de prueba","cantidad":1,"precio":1}]}')$$, :'env'))
                         is null, 'con el cargo de contadora, Rosalía también registra compras');
rollback to savepoint contadora_compra;
select public.erp_conciliacion_abrir(:'bnb', :'mp') as k_bnb \gset
select public.erp_conciliacion_abrir(:'usd', :'mp') as k_usd \gset
select pg_temp.requisito(:'k_bnb' <> '' and :'k_usd' <> '', 'Rosalía (contadora) hace la conciliación bancaria con su mismo usuario');
select pg_temp.verificar((select saldo_sistema = 249975 from public.erp_conciliacion_ver(:'k_bnb')) and (select saldo_sistema = 11000 from public.erp_conciliacion_ver(:'k_usd')),
                         'saldo del sistema al cierre del mes: BNB Bs 249.975 y BNB USD 11.000');
select array_agg(origen_tipo || '|' || origen_id) as marcas_bnb from public.erp_movimientos_cuenta(:'bnb', null, (:'mp'::date + interval '1 month - 1 day')::date) \gset
select array_agg(origen_tipo || '|' || origen_id) as marcas_usd from public.erp_movimientos_cuenta(:'usd', null, (:'mp'::date + interval '1 month - 1 day')::date) \gset
select public.erp_conciliacion_guardar(:'k_bnb', 249975, :'marcas_bnb');
select public.erp_conciliacion_guardar(:'k_usd', 11000, :'marcas_usd');
select public.erp_conciliacion_cerrar(:'k_bnb', null);
select public.erp_conciliacion_cerrar(:'k_usd', null);
select pg_temp.verificar((select estado = 'cerrada' and diferencia_cierre = 0 from public.erp_conciliacion_ver(:'k_bnb'))
                         and (select estado = 'cerrada' and diferencia_cierre = 0 from public.erp_conciliacion_ver(:'k_usd')),
                         'conciliación del mes pasado cerrada contra el extracto impreso, sin diferencias');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.requisito((select cantidad = 2 and not bloquea from jsonb_to_recordset(public.erp_cierre_ver(:'mp') -> 'control') x(clave text, cantidad bigint, bloquea boolean)
                           where clave = 'bancos_firma'),
                         'la lista de control del cierre muestra las dos conciliaciones sin la firma de Ronald');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.requisito(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k_bnb')) like '%Gerente General%',
                         'la contadora no firma la conciliación que hizo');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select coalesce(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k_bnb')), '') as firma_bnb,
       coalesce(pg_temp.falla(format('select public.erp_conciliacion_firmar(%L)', :'k_usd')), '') as firma_usd \gset
select pg_temp.requisito(:'firma_bnb' = '' and :'firma_usd' = ''
                         and (select firmada_por = 'Ronald Reynales' and firmada_en is not null from public.erp_conciliacion_ver(:'k_bnb'))
                         and (select cantidad = 0 from jsonb_to_recordset(public.erp_cierre_ver(:'mp') -> 'control') x(clave text, cantidad bigint)
                               where clave = 'bancos_firma'),
                         'Ronald revisa y firma las conciliaciones que hizo la contadora');
select public.erp_cargo_asignar(:'ros', 'auxiliar_adm');
reset role;

-- ═══ 10. Posición diaria (7 y 30 días) ═══════════════════════════════════════════════════════════════════════════
select pg_temp.como(:'tat');
set role authenticated;
select pg_temp.verificar(pg_temp.falla('select public.erp_posicion(7)') like '%posición la ven%', 'despacho no ve la posición de caja');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_posicion(7) as pos7, public.erp_posicion(30) as pos30 \gset
select pg_temp.verificar((:'pos7'::jsonb ->> 'dias')::int = 7 and (:'pos30'::jsonb ->> 'dias')::int = 30, 'posición con selector de 7 o 30 días');
select pg_temp.verificar((select bool_and(x.saldo = c.saldo) and count(*) = 4
                            from jsonb_to_recordset(:'pos7'::jsonb -> 'cuentas') x(nombre text, saldo numeric)
                            join public.erp_cuentas_propias() c on x.nombre = c.nombre || coalesce(' · ' || c.ultimos4, '')
                           where c.id in (:'bnb', :'usd', :'caja', :'cc')),
                         'la posición trae el saldo de cada cuenta igual que el libro de bancos');
select pg_temp.verificar((select saldo = 250000 - 25 - 20000 - 8500 - 35000 - 10000 + 126000 - 5400 from public.erp_cuentas_propias() where id = :'bnb'),
                         'BNB Bs = 250.000 − 25 − 20.000 − 8.500 − 35.000 − 10.000 + 126.000 − 5.400 = 297.075');
select pg_temp.verificar((:'pos7'::jsonb -> 'cobrar' -> 'BOB' ->> 'despues')::numeric = 126000 and (:'pos30'::jsonb -> 'cobrar' -> 'BOB' ->> 'periodo')::numeric = 126000
                         and (:'pos7'::jsonb -> 'cobrar' -> 'BOB' ->> 'vencido')::numeric = 0
                         and (:'pos7'::jsonb -> 'cobrar' -> 'USD' ->> 'despues')::numeric = 11850 and (:'pos30'::jsonb -> 'cobrar' -> 'USD' ->> 'periodo')::numeric = 11850,
                         'por cobrar por vencimiento: N-1001 (vence en 9 días) y E-002 (en 30) entran en la vista de 30 días, no en la de 7');
select pg_temp.verificar(exists (select 1 from jsonb_to_recordset(:'pos30'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                                  where x.tipo = 'salida' and x.monto = 30000 and x.fecha = current_date + 1)
                         and exists (select 1 from jsonb_to_recordset(:'pos30'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                                      where x.tipo = 'entrada' and x.concepto like 'Factura N-1001%' and x.fecha = current_date + 9),
                         'flujo: el abono de soya firmado sale mañana (día de pagos); N-1001 entra el día que vence');
select pg_temp.verificar(exists (select 1 from jsonb_to_recordset(:'pos7'::jsonb -> 'cheques') x(numero bigint, cheque text, fecha date, importe numeric)
                                  where x.cheque = '00123470' and x.fecha = current_date + 12 and x.importe = 50000),
                         'el cheque diferido aparece con su fecha de cobro, aparte');
select pg_temp.requisito(exists (select 1 from jsonb_to_recordset(:'pos30'::jsonb -> 'flujo') x(fecha date, tipo text, concepto text, monto numeric)
                                  where x.tipo = 'entrada' and x.fecha = current_date + 12 and x.monto = 50000),
                         'el cheque diferido entra al flujo de caja en su fecha de cobro');
select pg_temp.verificar((:'pos7'::jsonb -> 'soya' ->> 'kg')::numeric = (select sum(kilos) from public.erp_soya_lotes() where estado <> 'aprobado')
                         and (:'pos7'::jsonb -> 'soya' ->> 'kg')::numeric >= 9800, 'la posición muestra los kilos de soya recibidos sin precio');
select public.erp_pago_hacer(:'p_soy', :'bnb', 'TRF-9104');
select pg_temp.verificar(public.erp_saldo(:'soy', 'BOB') = 36400 and (select pagado = 30000 from public.erp_soya_lotes() where id = :'lote'),
                         'abono parcial al productor: quedan Bs 36.400 por pagar del lote');
reset role;

-- ═══ 11. Cierre del mes pasado ═══════════════════════════════════════════════════════════════════════════════════
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mh')) like '%todavía no terminó%', 'el mes en curso no se firma');
select public.erp_cierre_ver(:'mp') as cv \gset
select pg_temp.verificar((:'cv'::jsonb ->> 'bloqueos')::int = 0 and (:'cv'::jsonb ->> 'puedo_firmar_jefe')::boolean,
                         'lista de control del mes pasado en cero: compras recibidas, cobros confirmados, caja chica rendida, bancos conciliados');
select pg_temp.verificar((:'cv'::jsonb ->> 'atrasado')::boolean = (current_date > (:'mp'::date + interval '1 month 4 days')::date),
                         'pasado el día 5 el cierre figura atrasado');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_gg(%L, null)', :'mp')) like '%Primero firma el Jefe%', 'Ronald firma después de Maribel');
reset role;
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_firmar_jefe(%L, null)', :'mp')) like '%primero el Jefe%', 'Rosalía no firma el cierre');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select public.erp_cierre_firmar_jefe(:'mp', 'Conciliado y rendido');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_cierre_firmar_gg(:'mp', null);
select public.erp_cierre_ver(:'mp') as cv \gset
select pg_temp.verificar(:'cv'::jsonb ->> 'estado' = 'cerrado', 'con las dos firmas el mes queda cerrado');
-- N-1001 se emitió hace 6 días: del 1 al 6 de cada mes también pertenece al mes que se cierra.
select pg_temp.verificar((select fin = 249975 from jsonb_to_recordset(:'cv'::jsonb -> 'paquete' -> 'cuentas') x(nombre text, fin numeric) where nombre = 'BNB Bs · 4521')
                         and (select fin = 8550 from jsonb_to_recordset(:'cv'::jsonb -> 'paquete' -> 'cuentas') x(nombre text, fin numeric) where nombre = 'Caja chica Yacuiba')
                         and (select count(*) = 1 and sum(total) = 8500 from jsonb_to_recordset(:'cv'::jsonb -> 'paquete' -> 'compras') x(total numeric))
                         and (select sum(total_bs) = 104400 + 126000 + case when current_date - 6 < :'mh'::date then 126000 else 0 end from jsonb_to_recordset(:'cv'::jsonb -> 'paquete' -> 'ventas') x(total_bs numeric)),
                         'paquete para la contadora: saldos al último día, la OC de Bs 8.500, ventas E-001 (Bs 104.400) y N-0999 (Bs 126.000)');
select pg_temp.requisito(jsonb_array_length(:'cv'::jsonb -> 'paquete' -> 'arqueos') > 0,
                         'el paquete del mes muestra el arqueo que la lista de control aceptó para ese mes');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cierre_devolver(%L, %L)', :'mp', 'Revisar')) like '%no espera%', 'un mes cerrado no se devuelve');
reset role;
select pg_temp.verificar(pg_temp.falla(format('update public.erp_meses set estado = %L where mes = %L', 'devuelto', :'mp')) like '%no se vuelve a abrir%',
                         'un mes cerrado no se reabre, ni desde fuera de la app');
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","fecha":"%s","moneda":"BOB","forma_pago":"credito","lineas":[{"descripcion":"Sacos","cantidad":10,"precio":2}]}')$$, :'env', :'mp'::date + 20))
                         like '%está cerrado%', 'no se registra una compra con fecha del mes cerrado');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cc_gasto_registrar(%L)', jsonb_build_object('caja_id', :'cc', 'fecha', :'mp'::date + 20, 'concepto', 'Olvidado', 'monto', 20, 'comprobante', 'sin_comprobante')))
                         like '%está cerrado%', 'ni un gasto de caja chica con fecha del mes cerrado');
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'oc_bol', 'Error de registro')) like '%está cerrado%',
                         'no se anula la OC del mes cerrado');
reset role;
-- Ajuste de cierre con fecha de hoy: 100 sacos defectuosos de la OC de noviembre (Bs 170 menos).
select pg_temp.como(:'ros');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_ajuste_cierre_registrar(%L)', jsonb_build_object('mes_original', :'mh', 'documento', 'Compra', 'clase', 'deuda',
                           'tercero_id', :'env', 'moneda', 'BOB', 'monto', -170, 'motivo', 'Sacos defectuosos'))) like '%mes ya cerrado%',
                         'el ajuste de cierre es solo para corregir un mes cerrado');
select public.erp_ajuste_cierre_registrar(jsonb_build_object('mes_original', :'mp', 'documento', 'OC ' || (select numero from public.erp_compras where id = :'oc_bol'),
  'clase', 'deuda', 'tercero_id', :'env', 'moneda', 'BOB', 'monto', -170, 'motivo', '100 sacos defectuosos devueltos a Envases del Sur')) as aj \gset
reset role;
select pg_temp.como(:'mar');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_ajuste_cierre_decidir(%L, true, null)', :'aj')) like '%Gerente General%', 'Maribel no aprueba el ajuste de cierre');
reset role;
select pg_temp.como(:'ron');
set role authenticated;
select public.erp_ajuste_cierre_decidir(:'aj', true, null);
select pg_temp.verificar(public.erp_saldo(:'env', 'BOB') = -170 and exists (select 1 from public.erp_libro where origen_tipo = 'ajuste_cierre' and origen_id = :'aj' and fecha = current_date),
                         'ajuste aprobado por Ronald con fecha de hoy: Envases del Sur queda con Bs 170 a favor; el original no se toca');
reset role;

-- ═══ 12. Resumen ═════════════════════════════════════════════════════════════════════════════════════════════════
select pg_temp.verificar((select count(*) = 0 from public.erp_pagos where estado in ('registrado', 'aprobado') and tercero_id in (:'soy', :'env', :'met', :'tvi', :'tgc', :'tcu')),
                         'no queda ningún pago a medio camino');
rollback;
