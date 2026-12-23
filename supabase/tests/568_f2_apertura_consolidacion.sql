-- F2 · Apertura y consolidación por planta. Dos plantas, dos monedas y datos de prueba con las cuentas hechas a mano.
-- Todo dentro de una transacción que se deshace.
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
create function pg_temp.v(p_planta text, p_rubro text, p_moneda text, p_corte date default null) returns numeric language sql as $$
  select coalesce(sum(importe), 0) from public.fin_consolidado(p_corte) where unidad = p_planta and rubro = p_rubro and moneda = p_moneda
$$;
select public.erp__hoy() as hoy \gset

insert into auth.users (email) values ('gg568@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('con568@reynales.test') returning id as con \gset
insert into auth.users (email) values ('aux568@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('com568@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'aux');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora'), (:'aux', 'auxiliar_adm')
  on conflict (usuario_id) do update set cargo = excluded.cargo;

insert into public.unidades_negocio (nombre, orden) values ('Planta A 568', 901) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Planta B 568', 902) returning id as pb \gset
insert into public.terceros (nombre) values ('Cliente 568') returning id as cli \gset
insert into public.terceros (nombre) values ('Proveedor 568') returning id as prov \gset

-- Una fila de control antes: lo que ya hubiera en la base no cambia.
select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') as antes from public.erp_libro t \gset

insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, uso, clase, unidad_id) values ('Banco 568', 'BOB', 'corriente', '5681', 'cobros_pagos', 'banco', :'pa') returning id as ba \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, uso, clase, unidad_id) values ('Banco 568', 'USD', 'corriente', '5682', 'cobros_pagos', 'banco', :'pb') returning id as bb \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ba', :'hoy'::date - 30, 1000, 'aprobado'), (:'bb', :'hoy'::date - 30, 500, 'aprobado');

-- Cliente: factura inicial de USD 900 en la planta A y de USD 300 en la B; cobro de USD 400 al banco de B, 250 aplicados a la de A.
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('568-A', :'cli', :'hoy'::date - 20, 'USD', 6.96, 900, true, :'hoy'::date + 10) returning id as fa \gset
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('568-B', :'cli', :'hoy'::date - 20, 'USD', 6.96, 300, true, :'hoy'::date + 10) returning id as fb \gset
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('cobro', :'cli', :'hoy'::date - 5, 'USD', 6.96, 400, 'transferencia', :'bb', 'confirmado', now()) returning id as co \gset
delete from public.erp_cobro_aplicaciones where cobro_id = :'co';
insert into public.erp_cobro_aplicaciones (cobro_id, factura_id, monto, fecha) values (:'co', :'fa', 250, :'hoy'::date - 5);
-- Proveedor: deuda de Bs 700 (compra de A), y en B un anticipo de Bs 120. Mismo tercero, dos plantas.
select gen_random_uuid() as c1, gen_random_uuid() as c2 \gset
insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id) values
  (:'prov', 'BOB', :'hoy'::date - 10, 'deuda', 'Compra 568', 700, 'soya', :'c1'), (:'prov', 'BOB', :'hoy'::date - 3, 'anticipo', 'Anticipo 568', -120, 'flete', :'c2');

select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.v('Planta A 568', 'bancos', 'BOB') = 1000 and pg_temp.v('Planta B 568', 'bancos', 'USD') = 900, 'bancos por planta: 1.000 Bs y 500 + 400 USD');
select pg_temp.verificar((select sum(saldo) from public.fin_consolidado_detalle('por_cobrar', 'USD') where titular_id = :'cli') = 950, 'por cobrar: 900 − 250 + 300 = 950 USD');
select pg_temp.verificar((select sum(saldo) from public.fin_consolidado_detalle('anticipos_clientes', 'USD') where titular_id = :'cli') = 150, 'anticipo del cliente sin aplicar: 150 USD, aparte de lo que debe');
select pg_temp.verificar((select count(distinct unidad) = 1 and min(unidad) = 'Sin planta' from public.fin_consolidado_detalle('por_cobrar', 'USD') where titular_id = :'cli'), 'sin planta anotada no se adivina');
select pg_temp.verificar((select sum(saldo) from public.fin_consolidado_detalle('por_pagar', 'BOB') where titular_id = :'prov') = 700
  and (select sum(saldo) from public.fin_consolidado_detalle('anticipos_proveedores', 'BOB') where titular_id = :'prov') = 120, 'el proveedor muestra 700 Bs de deuda y 120 Bs de anticipo: no se restan solos');
select pg_temp.verificar((select cantidad >= 1 from public.fin_consolidado_controles() where clave = 'saldo_sin_planta'), 'el control avisa los saldos sin planta');

select pg_temp.verificar((select count(*) from public.fin_control_detalle('saldo_sin_planta') where id in (:'fa', :'fb', :'co', :'c1', :'c2') and asignable) = 5, 'la lista muestra las cinco operaciones sin planta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fin_unidad_asignar_varias('[{"tipo":"factura","id":"%s"},{"tipo":"factura","id":"%s"}]', %L, 'Motivo largo')$$, :'fa', gen_random_uuid(), :'pa')) like '%no existe%'
  and (select count(*) from public.fin_control_detalle('saldo_sin_planta') where id = :'fa') = 1, 'si una falla, no se asigna ninguna');
select public.fin_unidad_asignar('factura', :'fa', :'pa', 'Venta de la planta A'), public.fin_unidad_asignar('factura', :'fb', :'pb', 'Venta de la planta B'),
       public.fin_unidad_asignar('cobro', :'co', :'pb', 'Cobrado en la planta B'), public.fin_unidad_asignar('soya', :'c1', :'pa', 'Recibida en la planta A'),
       public.fin_unidad_asignar('flete', :'c2', :'pb', 'Flete de la planta B');
select pg_temp.verificar((select count(*) from public.fin_control_detalle('saldo_sin_planta') where id in (:'fa', :'fb', :'co', :'c1', :'c2') and asignable) = 0, 'asignadas, salen de la lista');
select pg_temp.verificar(pg_temp.v('Planta A 568', 'por_cobrar', 'USD') = 650 and pg_temp.v('Planta B 568', 'por_cobrar', 'USD') = 300, 'por cobrar por planta: 650 y 300 USD');
select pg_temp.verificar(pg_temp.v('Planta A 568', 'por_pagar', 'BOB') = 700 and pg_temp.v('Planta B 568', 'anticipos_proveedores', 'BOB') = 120, 'una planta debe 700 y la otra tiene 120 anticipados: no se compensan');
select pg_temp.verificar(pg_temp.v('Planta A 568', 'por_cobrar', 'USD', :'hoy'::date - 10) = 900 and pg_temp.v('Planta B 568', 'bancos', 'USD', :'hoy'::date - 10) = 500, 'al corte de hace 10 días el cobro todavía no existía');
select pg_temp.verificar(pg_temp.v('Planta A 568', 'por_cobrar', 'USD', :'hoy'::date - 25) = 0, 'antes de la factura no hay saldo');
select pg_temp.verificar(not exists (select 1 from public.fin_consolidado() where moneda not in ('BOB', 'USD')), 'cada importe conserva su moneda');
select pg_temp.verificar(pg_temp.error_de($$select * from public.fin_consolidado(public.erp__hoy() + 1)$$) is not null, 'no hay corte futuro');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_unidad_asignar(''factura'', %L, %L, ''Motivo largo'')', gen_random_uuid(), :'pa')) like '%no existe%', 'una operación inexistente no recibe planta');
select pg_temp.verificar(pg_temp.error_de('select * from public.fin__saldos(current_date)') like '42501%', 'la función interna no se llama desde fuera');
select pg_temp.verificar(pg_temp.error_de('select * from public.fin_aperturas') like '42501%', 'las tablas no se leen directo');
reset role;

-- ===== Apertura de una planta nueva (C), con las cuentas hechas a mano =====
insert into public.unidades_negocio (nombre, orden) values ('Planta C 568', 903) returning id as pc \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, uso, clase, unidad_id) values ('Banco C 568', 'BOB', 'corriente', '5683', 'cobros_pagos', 'banco', :'pc') returning id as bc \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, uso, clase, unidad_id) values ('Caja C 568', 'BOB', 'efectivo', 'cobros_pagos', 'caja', :'pc') returning id as cc \gset
insert into public.terceros (nombre, documento) values ('Doble papel 568', '5680001') returning id as dob \gset
insert into public.terceros (nombre, documento) values ('Vendedor 568', '5680002') returning id as ven \gset
-- El sistema ya tiene una factura de 100 USD (con 30 cobrados) y una compra de Bs 200 de esa planta.
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) values ('568-YA', :'dob', :'hoy'::date - 40, 'USD', 6.96, 100, true, :'hoy'::date - 10) returning id as fya \gset
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('cobro', :'dob', :'hoy'::date - 30, 'USD', 6.96, 30, 'transferencia', :'bb', 'confirmado', now()) returning id as cya \gset
insert into public.erp_cobro_aplicaciones (cobro_id, factura_id, monto, fecha) values (:'cya', :'fya', 30, :'hoy'::date - 30);
insert into public.erp_compras (tercero_id, fecha, moneda, forma_pago, con_factura, factura_numero, total, estado) values (:'ven', :'hoy'::date - 40, 'BOB', 'credito', true, 'FV-77', 200, 'recibida') returning id as cv \gset
insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id) values (:'ven', 'BOB', :'hoy'::date - 40, 'deuda', 'Compra 568', 200, 'compra', :'cv');
select (:'hoy'::date - 1)::text as corte, (:'hoy'::date - 20)::text as f1, (:'hoy'::date + 20)::text as v1 \gset
-- Los controles son de toda la base: lo que ya hubiera se aparta aquí y se deshace al final.
update public.cuentas_bancarias set activa = false where id not in (:'ba', :'bb', :'bc', :'cc');
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('factura', :'fya', :'pc', 'Prueba 568'), ('compra', :'cv', :'pc', 'Prueba 568'), ('cobro', :'cya', :'pb', 'Prueba 568');
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) select distinct origen_tipo, origen_id, :'pb'::uuid, 'Prueba 568' from public.fin__partidas(:'corte')
  where unidad_id is null and saldo <> 0 and origen_tipo in ('factura', 'cobro', 'compra', 'pago', 'soya', 'flete', 'estiba', 'ajuste_cierre');

select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_crear(%L, %L)', :'pc', :'corte')) like '42501%', 'comercial no prepara la apertura');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.fin_apertura_crear(:'pc', :'hoy') as ap \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_crear(%L, %L)', :'pc', :'corte')) like '%ya tiene una apertura%', 'una sola apertura vigente por planta');
select public.fin_apertura_corte(:'ap', :'corte');
select pg_temp.verificar((public.fin_apertura_ver(:'ap') ->> 'corte') = :'corte', 'la fecha de corte se cambia mientras se prepara');
select jsonb_build_array(
  jsonb_build_object('rubro', 'caja', 'moneda', 'BOB', 'cuenta', 'Caja C 568', 'importe', 500, 'fuente', 'Arqueo firmado', 'responsable', 'Caja'),
  jsonb_build_object('rubro', 'bancos', 'moneda', 'BOB', 'cuenta', '5683', 'importe', 10000, 'extracto', 9700, 'fuente', 'Extracto', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'por_conciliar', 'moneda', 'BOB', 'cuenta', '5683', 'documento', 'DEP-9', 'fecha', :'f1', 'importe', 300, 'fuente', 'Boleta de depósito', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'por_cobrar', 'moneda', 'USD', 'nit', '5680001', 'documento', '568 ya', 'fecha', :'f1', 'vence', :'v1', 'importe', 70, 'fuente', 'Factura', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'por_cobrar', 'moneda', 'BOB', 'nit', '5680001', 'documento', 'NV-1', 'fecha', :'f1', 'vence', :'v1', 'importe', 800, 'fuente', 'Nota de venta', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'por_pagar', 'moneda', 'BOB', 'nit', '5680001', 'documento', 'P-1', 'fecha', :'f1', 'vence', :'v1', 'importe', 600, 'fuente', 'Factura', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'por_pagar', 'moneda', 'BOB', 'nombre', 'vendedor 568', 'documento', 'fv 77', 'fecha', :'f1', 'importe', 250, 'fuente', 'Factura', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'anticipos_clientes', 'moneda', 'BOB', 'nit', '5680001', 'documento', 'R-1', 'fecha', :'f1', 'importe', 150, 'fuente', 'Recibo', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'anticipos_proveedores', 'moneda', 'BOB', 'nit', '5680001', 'documento', 'AP-1', 'fecha', :'f1', 'importe', 90, 'fuente', 'Recibo', 'responsable', 'Contabilidad'),
  jsonb_build_object('rubro', 'cheques', 'moneda', 'BOB', 'nit', '5680001', 'documento', '00123', 'banco', 'Banco X', 'cuenta', '5683', 'fecha', :'f1', 'vence', :'v1', 'importe', 400, 'fuente', 'Cheque', 'responsable', 'Caja')) as filas \gset

-- Validación previa: revisa y no guarda.
select pg_temp.verificar((select (r ->> 'nuevas') = '10' and (r ->> 'errores') = '0' from public.fin_apertura_cargar(:'ap', :'filas') r) and jsonb_array_length(public.fin_apertura_ver(:'ap') -> 'docs') = 0, 'la revisión previa acepta las diez filas y no guarda ninguna');
select pg_temp.verificar((select r #>> '{filas,0,mensaje}' from public.fin_apertura_cargar(:'ap', '[{"rubro":"por_pagar","moneda":"BOB","nombre":"Nadie 568","documento":"1","fecha":"2020-01-01","importe":5,"fuente":"Factura","responsable":"Conta"}]') r) like '%no está en Terceros%', 'un tercero desconocido se rechaza: no se crea solo');
select pg_temp.verificar((select r #>> '{filas,0,mensaje}' from public.fin_apertura_cargar(:'ap', jsonb_build_array(jsonb_build_object('rubro', 'por_pagar', 'moneda', 'BOB', 'nit', '5680001', 'documento', '2', 'fecha', :'hoy', 'importe', 5, 'fuente', 'Factura', 'responsable', 'Conta'))) r) like 'La fecha de emisión es posterior al corte%', 'un documento emitido después del corte se rechaza');
select pg_temp.verificar((select r #>> '{filas,1,mensaje}' from public.fin_apertura_cargar(:'ap', jsonb_build_array(:'filas'::jsonb -> 5, :'filas'::jsonb -> 5)) r) like '%repetida%', 'la misma línea dos veces en la plantilla se avisa');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_cargar(%L, %L, true)', :'ap', '[{"rubro":"por_pagar","moneda":"BOB"}]')) like '%no se guardó ninguna%', 'con un error no se guarda ninguna');
select public.fin_apertura_cargar(:'ap', :'filas', true) as r1 \gset
select public.fin_apertura_cargar(:'ap', :'filas', true) as r2 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'nuevas') = '10' and (:'r2'::jsonb ->> 'iguales') = '10' and jsonb_array_length(public.fin_apertura_ver(:'ap') -> 'docs') = 10, 'A21: repetir la importación deja las mismas diez líneas');

create temp table d568 as select x.* from jsonb_to_recordset(public.fin_apertura_ver(:'ap') -> 'docs') x (id uuid, rubro text, documento text, situacion text, sistema numeric, por_registrar numeric, importe numeric);
select pg_temp.verificar((select situacion = 'en_sistema' and por_registrar = 0 from d568 where documento = '568 ya'), 'la factura que ya está se reconoce aunque se escriba distinto, y no se vuelve a registrar');
select pg_temp.verificar((select situacion = 'diferencia' and sistema = 200 and por_registrar = 0 from d568 where documento = 'fv 77'), 'la compra se reconoce por su número de factura: el sistema dice 200 y el documento 250');
select pg_temp.verificar((select count(*) = 7 from d568 where situacion = 'nuevo'), 'las otras siete se registrarían');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_presentar(%L)', :'ap')) like '%explicar la diferencia de por pagar%', 'sin explicar la diferencia no se presenta');
select public.fin_apertura_diferencia(:'ap', 'por_pagar', 'BOB', 'La factura llegó por 250 y se registró 200', 'Compras');

-- Un documento parecido (mismo tercero, moneda e importe) detiene hasta que alguien confirme.
select public.fin_apertura_cargar(:'ap', jsonb_build_array(jsonb_build_object('rubro', 'por_cobrar', 'moneda', 'USD', 'nit', '5680001', 'documento', 'OTRA', 'fecha', :'f1', 'vence', :'v1', 'importe', 70, 'fuente', 'Factura', 'responsable', 'Contabilidad')), true) as r3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_presentar(%L)', :'ap')) like '%se parece a 568-YA%', 'un documento parecido no pasa sin confirmación');
select x.id as otra from jsonb_to_recordset(public.fin_apertura_ver(:'ap') -> 'docs') x (id uuid, documento text) where documento = 'OTRA' \gset
select public.fin_apertura_doc_quitar(:'otra', 'Era la misma factura');
select public.fin_apertura_presentar(:'ap');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_cargar(%L, %L, true)', :'ap', :'filas')) like '%no está en preparación%', 'presentada ya no se cambia');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_decidir(%L, true)', :'ap')) like '42501%', 'la contadora no la valida');
reset role;
select count(*) as n0 from public.erp_libro \gset
select pg_temp.verificar(not exists (select 1 from public.erp_facturas where numero = 'NV-1') and not exists (select 1 from public.erp_saldos_iniciales where cuenta_id = :'bc'), 'antes de validar no se registró ningún saldo');

select coalesce(string_agg(titulo, '; '), '') as quedan from public.fin__controles(:'corte') where bloquea and cantidad > 0 \gset
select pg_temp.verificar(:'quedan' = '', 'controles en cero para la prueba: ' || :'quedan');
select pg_temp.como(:'gg'); set local role authenticated;
select public.fin_apertura_decidir(:'ap', true);
reset role;
select pg_temp.verificar((select sum(monto) from public.erp_saldos_iniciales where cuenta_id in (:'bc', :'cc')) = 10500, 'caja y banco reciben su saldo inicial');
select pg_temp.verificar((select count(*) from public.erp_facturas where tercero_id = :'dob' and estado = 'emitida') = 2, 'la factura que ya existía no se duplicó: hay dos, la anterior y NV-1');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.v('Planta C 568', 'bancos', 'BOB', :'corte') = 10000 and pg_temp.v('Planta C 568', 'caja', 'BOB', :'corte') = 500, 'el anticipo inicial no vuelve a sumar en caja: el saldo de la cuenta ya lo incluye');
select pg_temp.verificar(pg_temp.v('Planta C 568', 'cheques', 'BOB', :'corte') = 400 and pg_temp.v('Planta C 568', 'por_cobrar', 'BOB') = 800 and pg_temp.v('Planta C 568', 'por_cobrar', 'USD') = 70, 'cheques aparte; bolívares y dólares separados');
select pg_temp.verificar(pg_temp.v('Planta C 568', 'por_pagar', 'BOB') = 800 and pg_temp.v('Planta C 568', 'anticipos_proveedores', 'BOB') = 90 and pg_temp.v('Planta C 568', 'anticipos_clientes', 'BOB') = 150, 'deuda 600 + 200, anticipo al proveedor 90 y del cliente 150, cada uno por su lado');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_crear(%L, %L)', :'pc', :'corte')) like '%ya tiene una apertura%', 'abrir otra vez no se puede: los saldos no se repiten');
select pg_temp.verificar((select provisional and diferencias = 1 from public.fin_consolidado_estado(:'corte') where unidad = 'Planta C 568'), 'validada con una diferencia pendiente: sigue marcada como provisional');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_decidir(%L, true)', :'ap')) like '%no está presentada%', 'validar dos veces no registra dos veces');
reset role;

-- Ficha: el mismo tercero es cliente y proveedor; lo que debe y lo que se le debe van aparte.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select jsonb_object_agg((s ->> 'rubro') || ' ' || (s ->> 'moneda'), (s ->> 'importe')::numeric) from jsonb_array_elements(public.fin_ficha(:'dob') -> 'saldos') s)
  = '{"por_cobrar BOB": 800, "por_cobrar USD": 70, "por_pagar BOB": 600, "anticipos_clientes BOB": 150, "anticipos_proveedores BOB": 90, "cheques BOB": 400}', 'la ficha no compensa: seis saldos separados');
select pg_temp.verificar((select saldo from public.fin_tercero_estado(:'dob', 'cobrar', 'BOB') order by n desc limit 1) = 650 and (select saldo from public.fin_tercero_estado(:'dob', 'cobrar', 'USD') order by n desc limit 1) = 70
  and (select saldo from public.fin_tercero_estado(:'dob', 'pagar', 'BOB') order by n desc limit 1) = 510, 'estado de cuenta: 800 − 150 por cobrar, 600 − 90 por pagar, y dólares aparte');
select pg_temp.verificar((select array_agg(coalesce(concepto, '') || ':' || saldo order by n) from public.fin_tercero_estado(:'dob', 'cobrar', 'USD', :'hoy'::date - 35)) = array['Saldo anterior:100.00', 'Cobro · transferencia:70.00'], 'con fecha desde: saldo anterior y luego los movimientos');
select x.origen_id as docp from jsonb_to_recordset(public.fin_ficha(:'dob') -> 'abiertas') x (origen_id uuid, documento text) where documento = 'P-1' \gset
select x.origen_id as docap from jsonb_to_recordset(public.fin_ficha(:'dob') -> 'abiertas') x (origen_id uuid, documento text) where documento = 'AP-1' \gset
-- Anticipo: baja una sola vez.
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_anticipo_aplicar(%L, %L, 91)', :'docap', :'docp')) like '%no pasar de 90%', 'no se aplica más de lo que hay');
select public.fin_anticipo_aplicar(:'docap', :'docp', 90) as apl \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_anticipo_aplicar(%L, %L, 90)', :'docap', :'docp')) like '%ya no tiene saldo%', 'el anticipo no se descuenta dos veces');
select pg_temp.verificar(pg_temp.v('Planta C 568', 'por_pagar', 'BOB') = 710 and pg_temp.v('Planta C 568', 'anticipos_proveedores', 'BOB') = 0 and (select saldo from public.fin_tercero_estado(:'dob', 'pagar', 'BOB') order by n desc limit 1) = 510, 'aplicado: la deuda baja a 710 y el libro sigue en 510');
select pg_temp.verificar(pg_temp.v('Planta C 568', 'por_pagar', 'BOB', :'corte') = 800, 'el saldo al corte no cambia por lo que pasa después');
select pg_temp.verificar((select count(*) from jsonb_array_elements(public.fin_rastro('apertura', :'docp') -> 'lazos') l where l ->> 'relacion' = 'Anticipo aplicado' and l ->> 'documento' = 'AP-1') = 1
  and (public.fin_rastro('apertura', :'docp') ->> 'saldo')::numeric = 510, 'el recorrido del documento muestra el anticipo y lo que queda');
select pg_temp.verificar((select count(*) from jsonb_array_elements(public.fin_rastro('factura', :'fya') -> 'lazos') l where l ->> 'relacion' = 'Cobro aplicado') = 1, 'el recorrido de la factura muestra su cobro');
reset role;

-- Reversión.
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_revertir(%L, ''Se cargó con un corte equivocado'')', :'ap')) like '%P-1: ya tiene pagos o anticipos%', 'con un anticipo aplicado no se revierte');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.fin_anticipo_quitar(:'apl', 'Se deshace para revertir');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_apertura_revertir(%L, ''Se cargó con un corte equivocado'')', :'ap')) like '42501%', 'solo Gerencia revierte');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.fin_apertura_revertir(:'ap', 'Se cargó con un corte equivocado');
reset role;
select pg_temp.verificar((select sum(importe) from public.fin__saldos(:'corte') where unidad_id = :'pc') = 270, 'revertida: queda solo lo que ya existía (70 USD y 200 Bs)');
select pg_temp.verificar((select sum(monto) from public.erp_libro where origen_tipo = 'apertura' and tercero_id = :'dob') = 0 and (select count(*) from public.erp_libro) > :n0, 'el libro conserva el asiento y su contraasiento');
select pg_temp.verificar((select estado from public.erp_facturas where numero = 'NV-1') = 'anulada' and (select estado from public.erp_facturas where id = :'fya') = 'emitida', 'la factura inicial queda anulada, no borrada; la anterior no se toca');
select pg_temp.verificar(pg_temp.error_de('update public.fin_apertura_eventos set detalle = null') like '%no se cambia%' and pg_temp.error_de('delete from public.fin_apertura_eventos') like '%no se cambia%', 'el historial no se cambia ni se borra');
-- Y se puede volver a abrir: los saldos salen iguales, no dobles.
select pg_temp.como(:'con'); set local role authenticated;
select public.fin_apertura_crear(:'pc', :'corte') as ap2 \gset
select public.fin_apertura_cargar(:'ap2', :'filas', true) as r4 \gset
select public.fin_apertura_diferencia(:'ap2', 'por_pagar', 'BOB', 'La factura llegó por 250 y se registró 200', 'Compras');
select public.fin_apertura_presentar(:'ap2');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.fin_apertura_decidir(:'ap2', true);
select pg_temp.verificar(pg_temp.v('Planta C 568', 'bancos', 'BOB') = 10000 and pg_temp.v('Planta C 568', 'por_cobrar', 'BOB') = 800 and pg_temp.v('Planta C 568', 'por_pagar', 'BOB') = 800 and pg_temp.v('Planta C 568', 'cheques', 'BOB') = 400, 'A21: abrir de nuevo después de revertir da los mismos saldos');
-- El cheque suma al banco solo cuando se acredita.
reset role;
select id as chq from public.erp_cobros where inicial and medio = 'cheque' and estado = 'en_cartera' and tercero_id = :'dob' \gset
update public.erp_cobros set estado = 'confirmado', confirmado_en = now() where id = :'chq';
select pg_temp.verificar(public.erp__saldo_cuenta(:'bc', :'hoy') = 10400 and public.erp__saldo_cuenta(:'bc', :'corte') = 10000, 'acreditado: el banco sube 400 desde hoy, no al corte');
select pg_temp.verificar((select coalesce(sum(importe), 0) from public.fin__saldos(:'hoy') where unidad_id = :'pc' and rubro = 'cheques') = 0, 'y deja de estar pendiente');

-- ===== Fechas del corte y documentos que el sistema ya tiene (planta D) =====
reset role;
insert into public.unidades_negocio (nombre, orden) values ('Planta D 568', 904) returning id as pd \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, ultimos4, uso, clase, unidad_id) values ('Banco D 568', 'BOB', 'corriente', '5684', 'cobros_pagos', 'banco', :'pd') returning id as bd \gset
insert into public.terceros (nombre, documento) values ('Tercero D 568', '5680003') returning id as td \gset
-- Antes de la apertura: una liquidación abierta de 500, otra de 400 ya pagada, y después del corte una compra de 90 y un cobro de 300.
insert into public.erp_fletes (tercero_id, modalidad, total) values (:'td', 'viaje', 500) returning id as fl1, numero as nl1 \gset
insert into public.erp_fletes (tercero_id, modalidad, total) values (:'td', 'viaje', 400) returning id as fl2, numero as nl2 \gset
insert into public.erp_compras (tercero_id, fecha, moneda, forma_pago, con_factura, factura_numero, total, estado) values (:'td', :'hoy', 'BOB', 'credito', true, 'POST-1', 90, 'recibida') returning id as cpos \gset
insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id) values
  (:'td', 'BOB', :'hoy'::date - 9, 'deuda', 'Flete 568', 500, 'flete', :'fl1'), (:'td', 'BOB', :'hoy'::date - 9, 'deuda', 'Flete 568', 400, 'flete', :'fl2');
insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, origen_tipo, origen_id, fecha, moneda, monto, medio, estado) values ('pago', :'td', :'td', 'flete', :'fl2', :'hoy'::date - 6, 'BOB', 400, 'transferencia', 'registrado') returning id as pg2 \gset
insert into public.erp_libro (tercero_id, moneda, fecha, tipo, concepto, monto, origen_tipo, origen_id) values
  (:'td', 'BOB', :'hoy'::date - 6, 'pago', 'Pago 568', -400, 'pago', :'pg2'), (:'td', 'BOB', :'hoy', 'deuda', 'Compra 568', 90, 'compra', :'cpos');
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, estado, confirmado_en) values ('cobro', :'td', :'hoy', 'BOB', 6.96, 300, 'transferencia', :'bd', 'confirmado', now()) returning id as cpd \gset
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('flete', :'fl1', :'pd', 'Prueba 568'), ('flete', :'fl2', :'pd', 'Prueba 568'), ('compra', :'cpos', :'pd', 'Prueba 568'), ('cobro', :'cpd', :'pd', 'Prueba 568'), ('pago', :'pg2', :'pd', 'Prueba 568');

select pg_temp.como(:'con'); set local role authenticated;
select public.fin_apertura_crear(:'pd', :'corte') as ad \gset
select pg_temp.verificar((select saldo is null from public.fin_apertura_plantilla(:'ad') where rubro = 'bancos'), 'una cuenta sin saldo inicial va vacía en la plantilla, no en cero');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements_text(public.fin_apertura_ver(:'ad') -> 'impide') m where m like 'Falta el saldo de Banco D 568%'), 'y la apertura no se presenta mientras falte su saldo');
-- Emisión hasta el corte; vencimiento libre.
create function pg_temp.doc(p_rubro text, p_doc text, p_fecha text, p_vence text, p_importe numeric, p_moneda text default 'BOB') returns jsonb language sql as $$
  select jsonb_build_object('rubro', p_rubro, 'moneda', p_moneda, 'nit', '5680003', 'documento', p_doc, 'fecha', p_fecha, 'vence', p_vence, 'importe', p_importe, 'fuente', 'Factura', 'responsable', 'Contabilidad')
    || case when p_rubro = 'cheques' then jsonb_build_object('banco', 'Banco X', 'cuenta', '5684') else '{}' end $$;
create function pg_temp.dice(p_id uuid, p_fila jsonb) returns text language sql as $$ select coalesce(r #>> '{filas,0,mensaje}', r #>> '{filas,0,estado}') from public.fin_apertura_cargar(p_id, jsonb_build_array(p_fila)) r $$;
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-1', :'corte', :'v1', 10)) = 'nueva', 'emitido el mismo día del corte y con vencimiento posterior: se acepta por cobrar');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_pagar', 'E-2', :'corte', :'v1', 10)) = 'nueva', 'y por pagar');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('cheques', '900', :'corte', :'v1', 10)) = 'nueva', 'y un cheque recibido hasta el corte que se cobra después');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-1', :'f1', :'f1', 10)) = 'nueva', 'vencido antes del corte también se carga');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-3', :'hoy', :'v1', 10)) like 'La fecha de emisión es posterior al corte%', 'emitido un día después del corte: se rechaza');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('cheques', '901', :'hoy', :'v1', 10)) like 'La fecha de recepción es posterior al corte%', 'cheque recibido después del corte: se rechaza');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-4', :'corte', :'f1', 10)) like 'El vencimiento es anterior%', 'un vencimiento anterior a la emisión se rechaza');
select pg_temp.verificar(pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-5', :'corte', null, 10)) = 'Falta el vencimiento.' and pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-6', null, :'v1', 10)) = 'Falta la fecha.'
  and pg_temp.dice(:'ad', pg_temp.doc('por_cobrar', 'E-7', :'corte', :'v1', null)) = 'Falta el importe.', 'lo que falta se pide: no se completa con hoy ni con cero');
select public.fin_apertura_cargar(:'ad', jsonb_build_array(
  jsonb_build_object('rubro', 'bancos', 'moneda', 'BOB', 'cuenta', '5684', 'importe', 1000, 'extracto', 1000, 'fuente', 'Extracto', 'responsable', 'Contabilidad'),
  pg_temp.doc('por_cobrar', 'V-1', :'corte', :'v1', 250), pg_temp.doc('por_cobrar', 'V-2', :'f1', (:'hoy'::date - 5)::text, 60), pg_temp.doc('por_pagar', 'V-3', :'corte', :'v1', 70),
  pg_temp.doc('por_pagar', 'Fletes F-' || :'nl1', (:'hoy'::date - 9)::text, null, 500),
  pg_temp.doc('por_pagar', 'F-' || :'nl2', (:'hoy'::date - 9)::text, null, 400), pg_temp.doc('por_pagar', 'post 1', :'corte', null, 95)), true) as rd \gset
create temp table dd as select x.* from jsonb_to_recordset(public.fin_apertura_ver(:'ad') -> 'docs') x (id uuid, documento text, situacion text, por_registrar numeric, parecido_a text);
select pg_temp.verificar((select situacion = 'en_sistema' and por_registrar = 0 from dd where documento = 'Fletes F-' || :'nl1'), 'la liquidación que ya está no se vuelve a registrar');
select pg_temp.verificar((select situacion = 'parecido' and parecido_a like '%sin saldo al corte%' from dd where documento = 'F-' || :'nl2'), 'una liquidación ya pagada no revive como deuda');
select pg_temp.verificar((select situacion = 'parecido' and parecido_a like '%posterior al corte%' from dd where documento = 'post 1'), 'una compra registrada después del corte no entra dos veces');
select public.fin_apertura_doc_quitar(id, 'Ya estaba en el sistema') from dd where situacion = 'parecido';
select public.fin_apertura_presentar(:'ad');
reset role;
create temp table libro0 as select * from public.erp_libro;
create temp table cobro0 as select * from public.erp_cobros;
create temp table factura0 as select * from public.erp_facturas;
select pg_temp.como(:'gg'); set local role authenticated;
select public.fin_apertura_decidir(:'ad', true);
select pg_temp.verificar(pg_temp.v('Planta D 568', 'por_cobrar', 'BOB') = 310 and pg_temp.v('Planta D 568', 'por_cobrar', 'BOB', :'corte') = 310, 'por cobrar 310: lo que vence después del corte también cuenta');
select pg_temp.verificar((select vence = :'v1'::date and saldo = 250 from public.fin_consolidado_detalle('por_cobrar', 'BOB') where documento = 'V-1') and (select vence = :'hoy'::date - 5 from public.fin_consolidado_detalle('por_cobrar', 'BOB') where documento = 'V-2'), 'cada uno con su vencimiento: V-1 por vencer y V-2 vencida');
select pg_temp.verificar(pg_temp.v('Planta D 568', 'por_pagar', 'BOB', :'corte') = 570 and pg_temp.v('Planta D 568', 'por_pagar', 'BOB') = 660, 'por pagar al corte 500 + 70; hoy también la compra posterior de 90');
select pg_temp.verificar(pg_temp.v('Planta D 568', 'bancos', 'BOB', :'corte') = 1000 and pg_temp.v('Planta D 568', 'bancos', 'BOB') = 1300, 'el cobro posterior al corte se conserva: 1.000 al corte y 1.300 hoy');
reset role;
select pg_temp.verificar(not exists (select * from libro0 except select * from public.erp_libro) and not exists (select * from cobro0 except select * from public.erp_cobros) and not exists (select * from factura0 except select * from public.erp_facturas), 'ninguna operación anterior cambió');
select pg_temp.verificar((select count(*) = 2 and bool_and(inicial) from public.erp_facturas where tercero_id = :'td') and (select count(*) = 1 from public.erp_libro where tercero_id = :'td' and origen_tipo = 'apertura'), 'lo registrado por la apertura queda marcado como inicial, distinto de lo nuevo');

-- ===== Accesos (A17) =====
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_usuario_unidades_fijar(%L, null)', :'gg')) like '%propio alcance%', 'nadie amplía su propio alcance');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_usuario_unidades_fijar(%L, %L)', :'com', array[:'pb']::uuid[])) like '%cargo de Finanzas%', 'solo se limita a quien tiene un cargo de Finanzas');
select public.fin_usuario_unidades_fijar(:'con', array[:'pb']::uuid[]);
select pg_temp.verificar((select unidades from public.fin_usuario_unidades_lista() where usuario_id = :'con') = array[:'pb']::uuid[], 'gerencia ve las plantas de cada usuario');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((public.fin_yo() ->> 'restringido')::boolean and (public.fin_yo() ->> 've')::boolean, 'el usuario sabe que tiene plantas asignadas');
select pg_temp.verificar((select count(*) from public.fin_consolidado() where unidad <> 'Planta B 568') = 0 and pg_temp.v('Planta B 568', 'por_cobrar', 'USD') = 300, 'A17: solo ve su planta');
select pg_temp.verificar((select count(*) from public.fin_consolidado_detalle('por_cobrar', 'USD', null, :'pa')) = 0, 'A17: pedir la otra planta no devuelve nada');
select pg_temp.verificar((select count(*) from public.fin_consolidado_cuentas() where unidad <> 'Planta B 568') = 0 and (select count(*) from public.fin_consolidado_estado() where unidad <> 'Planta B 568') = 0, 'A17: tampoco las cuentas ni el estado de las otras');
select pg_temp.verificar((select count(*) from public.fin_aperturas_lista()) = 0 and pg_temp.error_de(format('select public.fin_apertura_ver(%L)', :'ap2')) like '%no existe%', 'A17: no ve la apertura de otra planta');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_ficha(%L)', :'ven')) like '%no existe%' and (select count(*) from public.fin_terceros('Vendedor 568')) = 0, 'A17: un tercero sin operaciones en su planta no aparece');
select pg_temp.verificar(position('568-A' in public.fin_ficha(:'cli')::text) = 0 and position('568-B' in public.fin_ficha(:'cli')::text) > 0, 'A17: la ficha muestra solo los documentos de su planta');
select pg_temp.verificar((select saldo from public.fin_tercero_estado(:'cli', 'cobrar', 'USD') order by n desc limit 1) = -100, 'A17: el estado de cuenta también (300 − 400 de su planta)');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_rastro(''factura'', %L)', :'fa')) like '%no existe%', 'A17: ni el recorrido de un documento ajeno');
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_unidad_asignar(''factura'', %L, %L, ''Motivo largo'')', :'fa', :'pb')) like '42501%', 'A17: no se lleva a su planta lo de otra');
select pg_temp.verificar((select count(*) from public.fin_consolidado_controles()) = 0 and (select count(*) from public.fin_control_detalle('saldo_sin_planta')) = 0, 'A17: los controles de toda la base no se muestran');
-- Las lecturas de siempre, que no filtran por planta, se le cierran.
select pg_temp.verificar((select count(*) from public.erp_libro) = 0 and (select count(*) from public.erp_facturas) = 0 and (select count(*) from public.erp_cobros) = 0 and (select count(*) from public.erp_pagos) = 0 and (select count(*) from public.erp_compras) = 0
  and (select count(*) from public.erp_saldos_iniciales) = 0 and (select count(*) from public.erp_cxc_iniciales) = 0, 'A17: las tablas de Finanzas quedan cerradas');
select pg_temp.verificar(not public.erp_acceso() and public.erp_cargo() is null and not public.erp_puede_terceros() and not public.gestiona_tesoreria() and (select count(*) from public.erp_cobros_lista()) = 0, 'A17: y también las pantallas anteriores');
reset role;
select pg_temp.como(:'aux'); set local role authenticated;
select pg_temp.verificar(public.erp_cargo() = 'auxiliar_adm' and public.erp_acceso() and (select count(*) from public.erp_facturas where numero = '568-A') = 1, 'sin plantas asignadas todo sigue como antes');
reset role;
select pg_temp.como(:'com'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.fin_consolidado()') like '42501%' and pg_temp.error_de(format('select public.fin_ficha(%L)', :'cli')) like '42501%', 'comercial no ve el consolidado ni la ficha financiera');
reset role;
select set_config('request.jwt.claims', '', true);

-- Cada fuente da lo mismo que la pantalla de siempre.
select pg_temp.verificar(not exists (
  select 1 from (select tercero_id t, moneda m, sum(monto) v from public.erp_libro group by 1, 2) a
  full join (select titular_id t, moneda m, sum(case when lado = 'pasivo' then importe else -importe end) v from public.fin__saldos(:'hoy') where rubro in ('por_pagar', 'anticipos_proveedores') group by 1, 2) b using (t, m)
  where coalesce(a.v, 0) <> coalesce(b.v, 0)), 'proveedores: igual que Deudas y saldos');
select pg_temp.verificar((select coalesce(sum(public.erp__saldo_factura(id)), 0) from public.erp_facturas where estado = 'emitida' and fecha <= :'hoy')
  = (select coalesce(sum(importe), 0) from public.fin__saldos(:'hoy') where rubro = 'por_cobrar'), 'por cobrar: igual que la cartera');
select pg_temp.verificar(not public.acopio_activo() or (select coalesce(sum(saldo_cts), 0) / 100.0 from public.acopio_filas_saldos(null, null) where tipo = 'cuenta')
  = (select coalesce(sum(importe), 0) from public.fin__saldos(:'hoy') where rubro = 'productores'), 'productores: igual que sus cuentas de acopio');
select pg_temp.verificar(not public.acopio_activo() or (select coalesce(sum(saldo_cts), 0) / 100.0 from public.acopio_filas_saldos(null, null) where tipo = 'a_favor')
  = (select coalesce(sum(importe), 0) from public.fin__saldos(:'hoy') where rubro = 'anticipos_productores'), 'anticipos a productores: igual que sus cuentas de acopio');
rollback;
