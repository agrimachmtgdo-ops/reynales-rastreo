-- ERP · E1 (20280201000100): una sola empresa; plantas, centros, conceptos, terceros, cuentas y cajas, saldos de apertura.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('tes482@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('tes482b@reynales.test') returning id as tes2 \gset
insert into auth.users (email) values ('ger482@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com482@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'tes', :'tes2');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

-- 1. Datos iniciales.
select pg_temp.verificar(to_regclass('public.empresas') is null and to_regclass('public.empresa_usuarios') is null,
                         'una sola empresa: no hay tabla de empresas ni accesos por empresa');
select pg_temp.verificar(public.tesoreria_fecha_corte() = date '2026-12-31', 'fecha de corte 31-dic-2026');
select pg_temp.verificar((select count(*) from public.unidades_negocio) = 2
                     and exists (select 1 from public.unidades_negocio where nombre = 'Yacuiba')
                     and exists (select 1 from public.unidades_negocio where nombre = 'Monteagudo'), '2 plantas: Yacuiba y Monteagudo');
select pg_temp.verificar((select count(*) from public.centros_costo) = 12
                     and (select u.nombre from public.centros_costo c join public.unidades_negocio u on u.id = c.unidad_id where c.codigo = 'MON-003') = 'Monteagudo'
                     and (select unidad_id is null from public.centros_costo where codigo = 'ADM-001'), '12 centros (MON-003 en Monteagudo; ADM-001 general)');
select pg_temp.verificar((select count(*) from public.conceptos_financieros) = 40
                     and (select count(*) from public.conceptos_financieros where tipo = 'ingreso') = 8
                     and (select count(*) from public.conceptos_financieros where tipo = 'egreso') = 29
                     and (select count(*) from public.conceptos_financieros where tipo = 'neutro' and not pide_centro) = 3
                     and (select codigo from public.conceptos_financieros where nombre = 'Cobro de exportación') = 'ING-01', '40 conceptos (8 ingresos, 29 egresos, 3 neutros sin centro)');
select pg_temp.verificar(not exists (select 1 from public.clientes where tercero_id is null)
                     and not exists (select 1 from public.transportistas where tercero_id is null)
                     and not exists (select 1 from public.proveedores where tercero_id is null)
                     and not exists (select 1 from public.cuadrillas where tercero_id is null), 'cada registro de catálogo que ya existía tiene su ficha de tercero');
select pg_temp.verificar(not exists (select 1 from public.cuentas_bancarias where clase <> 'banco'), 'las cuentas que ya existían quedan como bancos');
select pg_temp.verificar(public.documento_normalizado('0') is null and public.documento_normalizado(' 000 ') is null
                     and public.documento_normalizado('7574 832') = '7574832' and public.documento_normalizado('900055494-6') = '9000554946',
                         'documento: «0» no es válido; se quitan espacios y guiones');

-- 2. Permisos de las funciones.
select pg_temp.verificar(not has_function_privilege('anon', 'public.terceros_lista()', 'execute')
                     and not has_function_privilege('anon', 'public.cargar_saldo_apertura(uuid,numeric,text,text)', 'execute')
                     and not has_function_privilege('authenticated', 'public.trg_tercero_origen()', 'execute')
                     and has_function_privilege('authenticated', 'public.guardar_cuenta_dinero(uuid,jsonb)', 'execute')
                     and not has_table_privilege('authenticated', 'public.terceros', 'insert')
                     and not has_table_privilege('anon', 'public.unidades_negocio', 'select')
                     and not has_function_privilege('anon', 'public.guardar_fecha_corte(date)', 'execute'), 'permisos de E1');

-- 3. Un registro nuevo de catálogo recibe su ficha; «0» queda vacío; el cambio de nombre se copia.
insert into public.clientes (razon_social, nit_ruc, pais) values ('Alexander Hugo Arancibia Ramírez', '7574 832', 'BO') returning id as cli, tercero_id as t_cli \gset
insert into public.transportistas (razon_social, nit) values ('Alexander Hugo Arancibia', '0') returning id as tra, tercero_id as t_tra \gset
insert into public.transportistas (razon_social, nit) values ('Transportes Uno 482', '1234567') returning id as tra2, tercero_id as t_tra2 \gset
select pg_temp.verificar(:'t_cli' is not null and :'t_tra' is not null and :'t_cli' <> :'t_tra', 'cliente y transportista nuevos reciben fichas distintas (no se unen solos)');
select pg_temp.verificar((select documento is null from public.terceros where id = :'t_tra'), 'el NIT «0» queda vacío en la ficha');
update public.transportistas set razon_social = 'Transportes Uno 482 SRL' where id = :'tra2';
select pg_temp.verificar((select nombre from public.terceros where id = :'t_tra2') = 'Transportes Uno 482 SRL', 'el cambio de nombre en Catálogos llega a la ficha');

-- 4. Lista, repetidos y unión.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.terceros_lista()') like 'Los terceros los ven%', 'el comercial no ve terceros');
select pg_temp.verificar((select count(*) from public.terceros) = 0, 'el comercial no lee la tabla de terceros');
select pg_temp.verificar((select count(*) from public.unidades_negocio) = 0, 'el comercial no lee plantas');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select faltan from public.terceros_lista() where id = :'t_tra') = 3
                     and (select documento_origen from public.terceros_lista() where id = :'t_tra') = '0'
                     and (select roles from public.terceros_lista() where id = :'t_cli') = '{cliente}', 'la lista muestra roles y datos que faltan (NIT «0» señalado)');
select pg_temp.verificar(exists (select 1 from public.terceros_posibles_duplicados()
                                  where :'t_cli' in (tercero_a, tercero_b) and :'t_tra' in (tercero_a, tercero_b)), 'sugiere a Alexander Hugo Arancibia como posible repetido');
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_terceros(%L, %L, %L)', :'t_cli', :'t_tra', 'Es la misma persona según Ronald')) like 'Unir terceros lo hacen%', 'tesorería no une terceros');
select public.guardar_tercero(:'t_tra', jsonb_build_object('condicion_tributaria', 'sin_factura', 'pago_medio', 'efectivo', 'pago_moneda', 'BOB'));
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tercero(%L, %L)', :'t_tra', '{"documento": "000"}')) like 'El documento%no es válido%', 'un documento de solo ceros se rechaza');
select public.marcar_terceros_distintos(:'t_tra2', :'t_tra');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_terceros(%L, %L, %L)', :'t_cli', :'t_tra', 'corto')) like 'Escriba el motivo%', 'unir pide motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.unir_terceros(%L, %L, %L)', :'t_cli', :'t_tra2', 'Prueba de documentos distintos')) like 'Tienen documentos distintos%', 'no une fichas con documentos distintos');
select public.unir_terceros(:'t_cli', :'t_tra', 'Es la misma persona según Ronald');
select pg_temp.verificar((select roles from public.terceros_lista() where id = :'t_cli') = '{cliente,transportista}'
                     and (select condicion_tributaria = 'sin_factura' and documento = '7574 832' from public.terceros where id = :'t_cli')
                     and not exists (select 1 from public.terceros_lista() where id = :'t_tra')
                     and (select fusionado_en from public.terceros where id = :'t_tra') = :'t_cli'::uuid
                     and not exists (select 1 from public.terceros_posibles_duplicados() where :'t_tra' in (tercero_a, tercero_b)),
                         'unidos: una ficha con 2 roles, datos completados, la otra conservada como unida');
reset role;
select pg_temp.verificar((select tercero_id from public.transportistas where id = :'tra') = :'t_cli'::uuid, 'el transportista apunta a la ficha que queda');

-- 5. Cuentas y cajas.
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco Unión 482', 'BOB', '5482') returning id as union_bs, clase as clase_union \gset
select pg_temp.verificar(:'clase_union' = 'banco', 'una cuenta creada desde Cobranzas queda como banco');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(null, %L)',
  jsonb_build_object('clase', 'caja', 'nombre', 'Caja Yacuiba', 'moneda', 'BOB'))) like 'Las cuentas y cajas las cambian%', 'el comercial no crea cajas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select public.guardar_cuenta_dinero(null, jsonb_build_object('clase', 'caja', 'nombre', 'Caja Yacuiba', 'moneda', 'BOB',
  'unidad_id', :'yac', 'custodio_id', :'tes', 'fondo_fijo', 8000, 'ultimos4', '1234')) as caja \gset
select pg_temp.verificar((select clase = 'caja' and tipo = 'efectivo' and ultimos4 is null and uso = 'pagos_menores' and fondo_fijo = 8000
                            from public.cuentas_bancarias where id = :'caja'), 'caja creada (sin número de cuenta, uso pagos menores, fondo fijo)');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(null, %L)',
  jsonb_build_object('clase', 'caja', 'nombre', 'caja yacuiba', 'moneda', 'BOB'))) like 'Esa cuenta o caja ya está registrada%', 'no se repite una caja');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(null, %L)',
  jsonb_build_object('clase', 'banco', 'nombre', 'Towerbank', 'moneda', 'USD', 'ultimos4', '12'))) like 'Escriba los 4 últimos%', 'un banco pide 4 dígitos');
select public.guardar_cuenta_dinero(null, jsonb_build_object('clase', 'banco', 'nombre', 'Towerbank 482', 'moneda', 'USD',
  'ultimos4', '0000 1111 4410', 'uso', 'cobros')) as tower \gset
select pg_temp.verificar((select ultimos4 from public.cuentas_bancarias where id = :'tower') = '4410', 'del número completo se guardan los 4 últimos');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(null, %L)',
  jsonb_build_object('clase', 'caja', 'nombre', 'Caja Sucre', 'moneda', 'BOB', 'unidad_id', gen_random_uuid()))) like 'No existe la planta%', 'la planta debe existir');

-- 6. Saldos de apertura.
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_saldo_apertura(%L, -5, %L)', :'caja', 'Arqueo 31-dic')) like 'Una caja no puede%', 'una caja no tiene saldo negativo');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_saldo_apertura(%L, 100, %L)', :'caja', 'x')) like 'Anote el soporte%', 'el saldo pide soporte');
select public.cargar_saldo_apertura(:'caja', 6400, 'Arqueo del 31-dic-2026 por billete') as s1 \gset
select pg_temp.verificar((select fecha_corte = date '2026-12-31' and moneda = 'BOB' and monto = 6400 and vigente from public.saldos_apertura where id = :'s1'), 'saldo de la caja al corte');
select pg_temp.verificar(pg_temp.error_de(format('select public.revisar_saldo_apertura(%L)', :'s1')) like 'Lo revisa otra persona%', 'quien carga no revisa');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_saldo_apertura(%L, 6500, %L)', :'caja', 'Arqueo corregido')) like 'Escriba el motivo%', 'corregir pide motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cuenta_dinero(%L, %L)', :'caja',
  jsonb_build_object('nombre', 'Caja Yacuiba', 'moneda', 'USD'))) like 'Esta cuenta ya tiene saldo inicial%', 'con saldo inicial no se cambia la moneda');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes2', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.revisar_saldo_apertura(:'s1');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_saldo_apertura(%L, 6500, %L, %L)', :'caja', 'Arqueo corregido', 'Faltaba un billete de 100'))
                         like 'Este saldo ya fue revisado%', 'un saldo revisado no lo cambia tesorería');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_saldo_apertura(:'caja', 6500, 'Arqueo corregido', 'Faltaba un billete de 100') as s2 \gset
select pg_temp.verificar((select count(*) from public.saldos_apertura where cuenta_id = :'caja') = 2
                     and (select monto from public.saldos_apertura where cuenta_id = :'caja' and vigente) = 6500
                     and (select revisado_por is null from public.saldos_apertura where id = :'s2'), 'gerencia corrige con motivo; la versión anterior se conserva y la nueva vuelve a revisión');
select pg_temp.verificar(pg_temp.error_de('select public.guardar_fecha_corte(date ''2027-01-31'')') like 'Ya hay saldos iniciales%', 'con saldos no se cambia la fecha de corte');
select public.guardar_fecha_corte(date '2026-12-31');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.guardar_fecha_corte(date ''2026-12-31'')') like 'La fecha de corte la cambian%', 'tesorería no cambia la fecha de corte');
select pg_temp.verificar((select count(*) from public.saldos_apertura) = 2, 'tesorería ve los saldos');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.saldos_apertura) = 0, 'el comercial no ve saldos');
reset role;

-- 7. Centros y conceptos.
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_centro_costo(null, %L)',
  jsonb_build_object('codigo', 'YAC-003', 'nombre', 'Envasado'))) like 'Los centros de costo los cambian%', 'tesorería no cambia centros');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_centro_costo(null, %L)',
  jsonb_build_object('codigo', 'yac3', 'nombre', 'Envasado'))) like 'El código va como%', 'código de centro con formato');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_centro_costo(null, %L)',
  jsonb_build_object('codigo', 'SUC-001', 'nombre', 'Sucre', 'unidad_id', gen_random_uuid()))) like 'No existe la planta%', 'el centro pide una planta que exista');
select public.guardar_unidad(null, '{"nombre": "Sucre"}');
select pg_temp.verificar(pg_temp.error_de('select public.guardar_unidad(null, ''{"nombre": "Sucre"}'')') like 'Ya hay una planta%', 'no se repite una planta');
select public.guardar_centro_costo(null, jsonb_build_object('codigo', 'yac-003', 'nombre', 'Envasado', 'unidad_id', :'yac', 'responsable_id', :'tes'));
select pg_temp.verificar(exists (select 1 from public.centros_costo where codigo = 'YAC-003' and responsable_id = :'tes'::uuid), 'centro nuevo con responsable');
select public.guardar_concepto(null, jsonb_build_object('nombre', 'Viáticos', 'tipo', 'egreso', 'grupo', 'operacion')) as con \gset
select pg_temp.verificar((select codigo from public.conceptos_financieros where id = :'con') = 'EGR-30', 'código del concepto nuevo: EGR-30');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_concepto(%L, %L)', :'con',
  jsonb_build_object('nombre', 'Viáticos', 'tipo', 'ingreso', 'grupo', 'operacion'))) like 'El tipo de un concepto no se cambia%', 'el tipo de un concepto no cambia');
reset role;

select pg_temp.verificar((select count(*) from public.tesoreria_bitacora where entidad in ('tercero', 'cuenta', 'saldo', 'corte', 'unidad', 'centro', 'concepto')) >= 12, 'todo queda en la bitácora');
rollback;
