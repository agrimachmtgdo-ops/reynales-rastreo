-- ERP · Recepción parcial de compras por producción y firma de conciliaciones por el Gerente General (20280326000100).
-- Producción recibe por partes (la deuda nace solo por lo que llegó), no recibe servicios ni más de lo que falta; la
-- contadora ve el aviso de la compra incompleta y cierra el saldo con motivo. La conciliación se cierra con el extracto
-- adjunto; el Gerente General la devuelve con motivo (queda en el historial) o firma de una vez las que cuadran.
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
insert into auth.users (email) values ('ger533@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef533@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('con533@reynales.test') returning id as con \gset
insert into auth.users (email) values ('pro533@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'con');
update public.usuarios set activo = true, perfiles = '{produccion}', nombre = 'Edwin 533' where id = :'pro';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jef', 'jefe_adm_financiero'), (:'con', 'contadora');
update public.cuentas_bancarias set activa = false;
select (date_trunc('month', current_date) - interval '1 month')::date as mp, date_trunc('month', current_date)::date as mh \gset

-- 0. Estructura y permisos.
select pg_temp.verificar(to_regprocedure('public.erp_compra_recibir(uuid,text)') is null
                     and to_regprocedure('public.erp_conciliacion_cerrar(uuid,text)') is null
                     and has_function_privilege('authenticated', 'public.erp_compra_recibir(uuid,jsonb,text,text,text)', 'execute')
                     and not has_function_privilege('anon', 'public.erp_compra_recibir(uuid,jsonb,text,text,text)', 'execute')
                     and not has_function_privilege('anon', 'public.erp_compras_por_llegar()', 'execute')
                     and not has_function_privilege('anon', 'public.erp_conciliacion_devolver(uuid,text)', 'execute')
                     and not has_function_privilege('anon', 'public.erp_conciliacion_firmar_varias(uuid[])', 'execute')
                     and not has_function_privilege('authenticated', 'public.erp__compra_recibido(uuid)', 'execute')
                     and exists (select 1 from storage.buckets where id = 'erp' and not public),
                         'funciones nuevas solo para usuarios con sesión; las de antes ya no existen; almacenamiento «erp» privado');

-- Proveedor y compras (la contadora registra; el Jefe adm. financiero aprueba).
select pg_temp.como(:'con');
set role authenticated;
select public.erp_tercero_guardar(null, '{"nombre":"Proveedor 533","documento":"5330001","tipo_documento":"ci","roles":["proveedor"]}') as prv \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"credito","plazo_dias":30,"lineas":[
  {"descripcion":"Bolsas 533","cantidad":100,"unidad":"u","precio":2},{"descripcion":"Hilo 533","cantidad":10,"unidad":"rollos","precio":15}]}', :'prv')::jsonb) as ca \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","tipo":"servicio","moneda":"BOB","forma_pago":"contado",
  "lineas":[{"descripcion":"Mantenimiento 533","cantidad":1,"precio":500}]}', :'prv')::jsonb) as cs \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"contado","lineas":[{"descripcion":"Cinta 533","cantidad":10,"unidad":"u","precio":10}]}', :'prv')::jsonb) as cc \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"contado","lineas":[{"descripcion":"Guantes 533","cantidad":10,"unidad":"pares","precio":5}]}', :'prv')::jsonb) as cd \gset
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","tipo":"otro","moneda":"BOB","forma_pago":"contado","lineas":[{"descripcion":"Algo 533","cantidad":1,"precio":1}]}')$$, :'prv')) like '%bien que entra a planta o un servicio%',
                         'el tipo de la compra es bien o servicio');
reset role;
select pg_temp.verificar((select tipo = 'bien' from public.erp_compras where id = :'ca') and (select tipo = 'servicio' from public.erp_compras where id = :'cs'),
                         'la compra guarda su tipo (bien por omisión, servicio cuando se elige)');
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_compra_decidir(x, true, null) from unnest(array[:'ca', :'cs', :'cc', :'cd']::uuid[]) x;
reset role;
select id as la_bol from public.erp_compra_lineas where compra_id = :'ca' and descripcion = 'Bolsas 533' \gset
select id as la_hil from public.erp_compra_lineas where compra_id = :'ca' and descripcion = 'Hilo 533' \gset
select id as lc from public.erp_compra_lineas where compra_id = :'cc' \gset
select id as ld from public.erp_compra_lineas where compra_id = :'cd' \gset
select count(*) as compras_antes from public.erp_compras k where k.estado in ('registrada', 'aprobada', 'parcial') and k.fecha <= current_date \gset

-- 1. Producción ve lo que está por llegar (solo bienes, sin montos) y recibe por partes.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) = 3 from public.erp_compras_por_llegar() where id in (:'ca', :'cs', :'cc', :'cd'))
                         and not exists (select 1 from public.erp_compras_por_llegar() where id = :'cs')
                         and (select que_llega like '%100 u Bolsas 533%' and estado = 'aprobada' from public.erp_compras_por_llegar() where id = :'ca')
                         and not public.erp_acceso() and (select count(*) from public.erp_compras_lista(null)) = 0,
                         'producción ve las compras de bienes por llegar (no el servicio) y no ve la lista con montos');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, null, null, null, null)', :'cs')) like '%servicio%',
                         'producción no recibe un servicio');
select pg_temp.verificar(public.erp_compra_para_recibir(:'cs') is null and public.erp_compra_para_recibir(:'ca') is not null
                         and (select count(*) = 2 from jsonb_array_elements(public.erp_compra_para_recibir(:'ca') -> 'lineas')),
                         'producción abre el panel de una compra de bienes (con sus dos renglones), no el de un servicio');
select public.erp_compra_recibir(:'ca', jsonb_build_array(jsonb_build_object('linea_id', :'la_bol', 'cantidad', 60), jsonb_build_object('linea_id', :'la_hil', 'cantidad', 0)),
  'B-533-1', null, 'Llegó un solo camión') as r1 \gset
reset role;
select pg_temp.verificar((select estado = 'parcial' and recibido_por = :'pro' and factura_numero = 'B-533-1' from public.erp_compras where id = :'ca')
                         and (select sum(monto) = 120 and count(*) = 1 from public.erp_libro where origen_tipo = 'compra' and origen_id = :'ca' and tipo = 'deuda')
                         and (select numero = 1 and nota = 'Llegó un solo camión' from public.erp_compra_recepciones where id = :'r1')
                         and (select count(*) = 1 and sum(cantidad) = 60 from public.erp_compra_recepcion_lineas where recepcion_id = :'r1'),
                         'llegada parcial: la compra queda parcial y la deuda nace solo por lo que llegó (60 × 2 = Bs 120)');
select pg_temp.verificar((select concepto from public.erp_libro where origen_tipo = 'compra' and origen_id = :'ca') = format('Compra %s · recepción 1 · factura B-533-1', (select numero from public.erp_compras where id = :'ca')),
                         'el concepto del libro dice la compra, la recepción y la factura');
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, %L, null, null, null)', :'ca',
                           jsonb_build_array(jsonb_build_object('linea_id', :'la_bol', 'cantidad', 41)))) like '%faltan 40 u%no se recibe más de lo que falta%',
                         'no se recibe más de lo que falta (faltan 40 bolsas)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, %L, null, null, null)', :'ca',
                           jsonb_build_array(jsonb_build_object('linea_id', :'la_bol', 'cantidad', 0)))) like '%al menos un renglón%',
                         'sin nada que llegue no hay recepción');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, %L, null, null, null)', :'ca',
                           jsonb_build_array(jsonb_build_object('linea_id', :'lc', 'cantidad', 1)))) like '%no es de esta compra%',
                         'un renglón de otra compra no se recibe');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_recibir(%L, null, null, %L, null)', :'ca', 'extractos/x.pdf')) like '%archivo de la boleta no es válido%',
                         'la foto de la boleta va en la carpeta de recepciones');
select pg_temp.verificar((select estado = 'parcial' and renglones_faltan = 2 and faltante like '%40 u de Bolsas 533%' and faltante like '%10 rollos de Hilo 533%'
                            from public.erp_compras_por_llegar() where id = :'ca'),
                         'la compra parcial sigue por llegar y dice qué falta');
reset role;
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar((select puedo_aprobar and nivel = 'Contadora' and monto = 230 and descripcion like '%llegó incompleta: faltan 40 u de Bolsas 533%'
                            from public.erp_pendientes() where clase = 'compra_parcial' and id = :'ca'),
                         'la contadora ve el aviso de la compra incompleta (faltan Bs 230 por llegar)');
select pg_temp.verificar((select estado = 'parcial' and tipo = 'bien' and recibido = 120 from public.erp_compras_lista(null) where id = :'ca')
                         and (select jsonb_array_length(public.erp_compra_detalle(:'ca') -> 'recepciones') = 1),
                         'la lista y el detalle de compras muestran la parcial, lo recibido y la recepción');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select not puedo_aprobar from public.erp_pendientes() where clase = 'compra_parcial' and id = :'ca'),
                         'el aviso es para la contadora, no espera la firma del Gerente General');
reset role;
select pg_temp.verificar((select cantidad from public.erp__cierre_control(current_date) where clave = 'compras') >= 1,
                         'la compra parcial cuenta como pendiente en la lista de control del cierre');

-- 2. La segunda llegada completa la compra: queda recibida y la deuda llega al total.
select pg_temp.como(:'pro');
set role authenticated;
insert into storage.objects (bucket_id, name) values ('erp', 'recepciones/533-boleta.jpg');
select pg_temp.verificar(pg_temp.falla($$insert into storage.objects (bucket_id, name) values ('erp', 'extractos/533-no.pdf')$$) is not null,
                         'producción sube la foto de la boleta, pero no a la carpeta de extractos');
select public.erp_compra_recibir(:'ca', jsonb_build_array(jsonb_build_object('linea_id', :'la_bol', 'cantidad', 40), jsonb_build_object('linea_id', :'la_hil', 'cantidad', 10)),
  'B-533-2', 'recepciones/533-boleta.jpg', null) as r2 \gset
select pg_temp.verificar((select count(*) = 2 and bool_or(con_foto and factura_numero = 'B-533-2' and que_llego like '%10 rollos Hilo 533%')
                            from public.erp_compra_recepciones_lista(50) where compra_id = :'ca')
                         and not exists (select 1 from public.erp_compras_por_llegar() where id = :'ca'),
                         'producción ve sus dos recepciones (con la foto) y la compra ya no está por llegar');
reset role;
select pg_temp.verificar((select estado = 'recibida' from public.erp_compras where id = :'ca')
                         and (select sum(monto) = 350 and count(*) = 2 from public.erp_libro where origen_tipo = 'compra' and origen_id = :'ca' and tipo = 'deuda')
                         and (select numero = 2 from public.erp_compra_recepciones where id = :'r2'),
                         'segunda llegada: la compra queda recibida y la deuda suma el total (120 + 230 = Bs 350)');

-- 3. La contadora recibe el servicio de una vez (sin renglones: llega todo lo que falta).
select pg_temp.como(:'con');
set role authenticated;
select public.erp_compra_recibir(:'cs', null, 'F-533', null, null);
reset role;
select pg_temp.verificar((select estado = 'recibida' and con_factura from public.erp_compras where id = :'cs')
                         and (select sum(monto) = 500 from public.erp_libro where origen_tipo = 'compra' and origen_id = :'cs'),
                         'administración confirma el servicio de una vez: recibido y deuda de Bs 500');

-- 4. Cerrar el saldo pendiente: lo que no llegó no se debe. Solo administración, con motivo.
select pg_temp.como(:'pro');
set role authenticated;
select public.erp_compra_recibir(:'cc', jsonb_build_array(jsonb_build_object('linea_id', :'lc', 'cantidad', 4)), null, null, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_cerrar_saldo(%L, %L)', :'cc', 'No llegará')) like '%administración%',
                         'producción no cierra el saldo de una compra');
reset role;
select count(*) as compras_parcial from public.erp_compras k where k.estado in ('registrada', 'aprobada', 'parcial') and k.fecha <= current_date \gset
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_cerrar_saldo(%L, %L)', :'cc', '')) like '%motivo%',
                         'cerrar el saldo pide el motivo');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_cerrar_saldo(%L, %L)', :'ca', 'Prueba')) like '%entrega parcial%',
                         'solo se cierra el saldo de una compra parcial');
select public.erp_compra_cerrar_saldo(:'cc', 'El proveedor no tiene más stock');
reset role;
select pg_temp.verificar((select estado = 'recibida' and motivo = 'El proveedor no tiene más stock' and saldo_cerrado_por = :'con' from public.erp_compras where id = :'cc')
                         and (select sum(monto) = 40 from public.erp_libro where origen_tipo = 'compra' and origen_id = :'cc')
                         and (select count(*) from public.erp_compras k where k.estado in ('registrada', 'aprobada', 'parcial') and k.fecha <= current_date) = :compras_parcial - 1
                         and not exists (select 1 from public.erp_pendientes() where clase = 'compra_parcial' and id = :'cc'),
                         'saldo cerrado: la compra queda recibida, se debe solo lo llegado (Bs 40) y sale del aviso y del cierre');

-- 5. Anular una compra parcial revierte solo lo recibido.
select pg_temp.como(:'pro');
set role authenticated;
select public.erp_compra_recibir(:'cd', jsonb_build_array(jsonb_build_object('linea_id', :'ld', 'cantidad', 2)), null, null, null);
reset role;
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'cd', 'Prueba')) like '%Jefe administrativo%',
                         'una compra parcial la anula el Jefe adm. financiero o el Gerente General');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_compra_anular(:'cd', 'Se devolvieron los guantes');
reset role;
select pg_temp.verificar((select estado = 'anulada' from public.erp_compras where id = :'cd')
                         and (select sum(monto) = 0 and bool_or(tipo = 'anulacion' and monto = -10) from public.erp_libro where origen_tipo = 'compra' and origen_id = :'cd'),
                         'anular la parcial revierte solo lo recibido (Bs 10)');

-- 6. Conciliación: cuentas de banco desde el mes pasado.
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 533","moneda":"BOB","ultimos4":"5330"}') as b1 \gset
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 533 USD","moneda":"USD","ultimos4":"5331"}') as b2 \gset
select public.erp_cuenta_propia_guardar('{"clase":"banco","nombre":"Banco 533 B","moneda":"BOB","ultimos4":"5332"}') as b3 \gset
reset role;
update public.cuentas_bancarias set creado_en = :'mp'::date where id in (:'b1', :'b2', :'b3');

select pg_temp.como(:'con');
set role authenticated;
select public.erp_conciliacion_abrir(:'b1', :'mp') as k1 \gset
select public.erp_conciliacion_guardar(:'k1', 0, '{}');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_cerrar(%L, null, null)', :'k1')) like '%Adjunte el extracto%',
                         'sin el extracto adjunto la conciliación no se cierra');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_cerrar(%L, null, %L)', :'k1', 'extractos/533-no-existe.pdf')) like '%No se encontró el archivo%',
                         'el extracto tiene que estar subido');
insert into storage.objects (bucket_id, name) values ('erp', 'extractos/533-k1.pdf');
select pg_temp.verificar(pg_temp.falla($$insert into storage.objects (bucket_id, name) values ('erp', 'otros/533.pdf')$$) is not null,
                         'la contadora sube el extracto solo a su carpeta');
select public.erp_conciliacion_cerrar(:'k1', null, 'extractos/533-k1.pdf');
reset role;
select pg_temp.verificar((select estado = 'cerrada' and extracto_ruta = 'extractos/533-k1.pdf' and diferencia = 0 from public.erp_conciliaciones where id = :'k1'),
                         'cerrada con el extracto adjunto y diferencia cero');

-- 7. Solo el Gerente General devuelve o firma; devolver pide motivo, reabre y queda en el historial.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_devolver(%L, %L)', :'k1', 'Revisar')) like '%Gerente General%'
                         and pg_temp.falla(format('select public.erp_conciliacion_firmar_varias(array[%L]::uuid[])', :'k1')) like '%Gerente General%',
                         'el Jefe adm. financiero no devuelve ni firma conciliaciones');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select puedo_aprobar and nivel = 'Gerente General' from public.erp_pendientes_caja() where clase = 'conciliacion' and id = :'k1')
                         and (select puedo_firmar and con_extracto and cerrada_por is not null from public.erp_conciliaciones_lista() where id = :'k1'),
                         'la conciliación cerrada espera la firma del Gerente General en su bandeja y en la lista');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_conciliacion_devolver(%L, %L)', :'k1', '')) like '%motivo%',
                         'devolver pide el motivo');
select public.erp_conciliacion_devolver(:'k1', 'Falta marcar la comisión del banco');
reset role;
select pg_temp.verificar((select estado = 'abierta' and cerrada_por is null and diferencia is null and devuelta_motivo = 'Falta marcar la comisión del banco'
                                 and devuelta_por = :'ger' from public.erp_conciliaciones where id = :'k1')
                         and (select count(*) = 1 from public.erp_conciliacion_devoluciones where conciliacion_id = :'k1' and por = :'ger'),
                         'devuelta: vuelve a quedar abierta, con el motivo y una fila en el historial');
select pg_temp.como(:'con');
set role authenticated;
select pg_temp.verificar((select puedo_aprobar and descripcion like '%devuelta: Falta marcar la comisión del banco%' from public.erp_pendientes_caja()
                           where clase = 'conciliacion_devuelta' and id = :'k1')
                         and (select devuelta_motivo = 'Falta marcar la comisión del banco' from public.erp_conciliacion_ver(:'k1')),
                         'la contadora ve la devolución con su motivo');
select public.erp_conciliacion_cerrar(:'k1', null, null);
select pg_temp.verificar((select estado = 'cerrada' and devuelta_motivo is null and extracto_ruta = 'extractos/533-k1.pdf' from public.erp_conciliaciones where id = :'k1')
                         and not exists (select 1 from public.erp_pendientes_caja() where clase = 'conciliacion_devuelta' and id = :'k1'),
                         'cerrada de nuevo con el mismo extracto: el aviso de devolución desaparece');
-- k2: cerrada con diferencia explicada.
select public.erp_conciliacion_abrir(:'b2', :'mp') as k2 \gset
select public.erp_conciliacion_guardar(:'k2', 100, '{}');
insert into storage.objects (bucket_id, name) values ('erp', 'extractos/533-k2.pdf');
select public.erp_conciliacion_cerrar(:'k2', 'Depósito del 31 en tránsito', 'extractos/533-k2.pdf');
reset role;
-- k3: la cierra el propio Gerente General (también concilia).
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_conciliacion_abrir(:'b3', :'mp') as k3 \gset
select public.erp_conciliacion_guardar(:'k3', 0, '{}');
insert into storage.objects (bucket_id, name) values ('erp', 'extractos/533-k3.pdf');
select public.erp_conciliacion_cerrar(:'k3', null, 'extractos/533-k3.pdf');
select pg_temp.verificar((select not puedo_aprobar from public.erp_pendientes_caja() where clase = 'conciliacion' and id = :'k3')
                         and (select puedo_aprobar from public.erp_pendientes_caja() where clase = 'conciliacion' and id = :'k2'),
                         'la que cerró el Gerente General no espera su propia firma');

-- 8. «Firmar todas las que cuadran»: solo las de diferencia cero que no cerró él mismo.
select pg_temp.verificar(public.erp_conciliacion_firmar_varias(array[:'k1', :'k2', :'k3']::uuid[]) = 1, 'firmó una sola de las tres');
reset role;
select pg_temp.verificar((select firmada_por = :'ger' and firmada_en is not null from public.erp_conciliaciones where id = :'k1')
                         and (select firmada_por is null from public.erp_conciliaciones where id = :'k2')
                         and (select firmada_por is null from public.erp_conciliaciones where id = :'k3'),
                         'firmada la que cuadra; no la de diferencia 100 ni la que cerró él mismo');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.erp_conciliacion_firmar_varias(array[:'k1']::uuid[]) = 0
                         and pg_temp.falla(format('select public.erp_conciliacion_devolver(%L, %L)', :'k1', 'Otra vez')) like '%ya está firmada%'
                         and not exists (select 1 from public.erp_pendientes_caja() where clase = 'conciliacion' and id = :'k1')
                         and (select firmada_por is not null and not puedo_firmar from public.erp_conciliaciones_lista() where id = :'k1'),
                         'una firmada no se firma ni se devuelve otra vez y sale de la bandeja');
reset role;
select pg_temp.verificar((select cantidad = 0 from public.erp__cierre_control(:'mp') where clave = 'bancos'),
                         'las tres cuentas quedan conciliadas en la lista de control del mes');

rollback;
