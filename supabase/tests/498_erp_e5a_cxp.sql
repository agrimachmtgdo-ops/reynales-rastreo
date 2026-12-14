-- ERP · E5a (20280207000100): cuentas por pagar generales (documentos, cuotas, aprobaciones, retención,
-- bancarización, disputa, reprogramación y antigüedad). Todo dentro de una transacción que se deshace.
-- (497 lo usa Producción: turno y aprobación.)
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
insert into auth.users (email) values ('tes498@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('adm498@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger498@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com498@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
delete from public.tipos_cambio where fecha >= current_date - 60;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 60, 6.96);
update public.configuracion set valor = '{"una_aprobacion": 1000, "dos_aprobaciones": 20000, "propietario": 100000}'::jsonb where clave = 'tesoreria_limites';
update public.configuracion set valor = '[]'::jsonb where clave = 'tesoreria_propietarios';
insert into public.terceros (nombre, documento, condicion_tributaria) values ('Proveedor 498', '4980001', 'con_factura') returning id as pro \gset
insert into public.terceros (nombre, condicion_tributaria) values ('Campesino 498', 'sin_factura') returning id as cam \gset
insert into public.terceros (nombre, activo) values ('Inactivo 498', false) returning id as ina \gset
select id as egr from public.conceptos_financieros where nombre = 'Repuestos y mantenimiento' \gset
select id as ofi from public.conceptos_financieros where nombre = 'Gastos de oficina y varios' \gset
select id as man from public.conceptos_financieros where clave_sistema = 'materia_prima_mani' \gset
select id as ing from public.conceptos_financieros where nombre = 'Otros ingresos' \gset
select id as cen from public.centros_costo where codigo = 'MAN-001' \gset

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class
                           where oid in ('public.cxp_documentos'::regclass, 'public.cxp_cuotas'::regclass, 'public.cxp_aprobaciones'::regclass)),
                         'RLS en las tablas nuevas');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxp_validar(jsonb,uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxp_aplicar(uuid,jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxp_pagado_cuota(uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.registrar_documento_cxp(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.registrar_documento_cxp(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.cxp_antiguedad(date,uuid)', 'execute')
                     and not has_table_privilege('authenticated', 'public.cxp_documentos', 'insert')
                     and not has_table_privilege('authenticated', 'public.cxp_cuotas', 'update'), 'permisos de E5a');

-- 2. Validaciones al registrar.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp('{"tercero_id": "%s"}')$q$, :'pro')) like 'Registran administración%',
                         'comercial no registra deudas');
select pg_temp.verificar(not exists (select 1 from public.cxp_documentos), 'comercial no ve deudas');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date))))$q$, :'ina', :'egr', :'cen')) like '%inactiva%',
                         'tercero inactivo no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date))))$q$, :'pro', :'man', :'cen')) like 'El maní (acopio) y la estiba%',
                         'maní no se carga aquí');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date))))$q$, :'pro', :'ing', :'cen')) like '%debe ser un egreso%',
                         'concepto de ingreso no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date))))$q$, :'pro', :'egr')) like '%pide centro de costo%',
                         'falta centro de costo');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date))))$q$, :'pro', :'egr', :'cen')) like 'Escriba el número%',
                         'factura sin número no');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 400, 'vence', current_date))))$q$, :'pro', :'egr', :'cen')) like 'Las cuotas suman 400%',
                         'las cuotas deben sumar el total');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', '1', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 500, 'vence', current_date - 1))))$q$, :'pro', :'egr', :'cen')) like '%vence antes%',
                         'una cuota no vence antes del documento');

-- 3. Menos de Bs 1.000: basta registrar.
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'factura', 'numero_proveedor', 'F-10', 'fecha', current_date - 40,
  'moneda', 'BOB', 'monto', 800, 'concepto_id', :'egr', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 800, 'vence', current_date - 10)))) as d1 \gset
select pg_temp.verificar((select estado = 'aprobado' and aprobaciones_requeridas = 0 and numero like 'CXP-%' from public.cxp_documentos where id = :'d1'),
                         'menos de Bs 1.000: aprobado al registrar');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'factura', 'numero_proveedor', 'f-10 ', 'fecha', current_date, 'moneda', 'BOB', 'monto', 100, 'concepto_id', %L, 'centro_id', %L, 'cuotas', jsonb_build_array(jsonb_build_object('monto', 100, 'vence', current_date))))$q$, :'pro', :'egr', :'cen')) like 'Ya está registrado el documento%',
                         'el mismo número del proveedor no se registra dos veces');

-- 4. Bs 5.000 en 2 cuotas: una aprobación, de otra persona.
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'factura', 'numero_proveedor', 'F-11', 'fecha', current_date - 5,
  'moneda', 'BOB', 'monto', 5000, 'concepto_id', :'egr', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 2000, 'vence', current_date + 3, 'prioridad', 'alta'),
                              jsonb_build_object('monto', 3000, 'vence', current_date + 30)))) as d2 \gset
select pg_temp.verificar((select estado = 'por_aprobar' and aprobaciones_requeridas = 1 and not requiere_bancarizar from public.cxp_documentos where id = :'d2')
                     and (select count(*) = 2 and sum(monto) = 5000 from public.cxp_cuotas where documento_id = :'d2'), 'Bs 5.000: una aprobación, 2 cuotas');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_documento_cxp(%L)', :'d2')) like 'Aprueban administración%', 'tesorería no aprueba');
select pg_temp.verificar((select count(*) = 1 and bool_and(not puedo_aprobar) from public.cxp_por_aprobar()), 'bandeja: 1 por aprobar, tesorería no puede');
reset role;
-- Gerencia registra uno y no se lo aprueba ella misma.
select pg_temp.como(:'ger');
set role authenticated;
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'recibo', 'numero_proveedor', 'R-1', 'fecha', current_date,
  'moneda', 'BOB', 'monto', 1500, 'concepto_id', :'egr', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 1500, 'vence', current_date + 15)))) as d3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_documento_cxp(%L)', :'d3')) like 'No puede aprobar lo que usted registró%', 'no aprueba lo suyo');
select pg_temp.verificar(public.aprobar_documento_cxp(:'d2') = 'aprobado', 'gerencia aprueba el de tesorería');
select pg_temp.verificar(pg_temp.error_de(format('select public.observar_documento_cxp(%L, %L)', :'d3', 'corto')) like 'Escriba qué hay que corregir%', 'observar pide motivo');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.observar_documento_cxp(:'d3', 'Falta adjuntar el recibo firmado');
select pg_temp.verificar((select estado = 'observado' from public.cxp_documentos where id = :'d3'), 'observado');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_documento_cxp(%L)', :'d3')) like 'Este documento ya no espera aprobación%', 'observado no se aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.corregir_documento_cxp(:'d3', jsonb_build_object('tercero_id', :'pro', 'tipo', 'recibo', 'numero_proveedor', 'R-1', 'fecha', current_date,
  'moneda', 'BOB', 'monto', 1600, 'concepto_id', :'egr', 'centro_id', :'cen', 'respaldo_ruta', 'cxp/r1.pdf',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 1600, 'vence', current_date + 15))));
select pg_temp.verificar((select estado = 'por_aprobar' and monto = 1600 and observacion is null and respaldo_ruta = 'cxp/r1.pdf' from public.cxp_documentos where id = :'d3'),
                         'corregido vuelve a por aprobar');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.aprobar_documento_cxp(:'d3') = 'aprobado', 'admin aprueba el corregido');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_documento_cxp(%L, %L::jsonb)', :'d3', '{}')) like 'Solo se corrige%', 'aprobado no se corrige');
reset role;

-- 5. USD 4.000 (≈ Bs 27.840): dos aprobaciones distintas. Bs 120.000: propietario (gerencia sin lista) y bancarizar.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'contrato', 'numero_proveedor', 'C-7', 'fecha', current_date,
  'moneda', 'USD', 'monto', 4000, 'concepto_id', :'egr', 'centro_id', :'cen', 'acuerdo', 'Contrato 7',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 4000, 'vence', current_date + 60)))) as d4 \gset
select pg_temp.verificar((select aprobaciones_requeridas = 2 and not requiere_propietario and equivalente_bs = 27840 and not requiere_bancarizar
                            from public.cxp_documentos where id = :'d4'), 'USD 4.000 = Bs 27.840: dos aprobaciones, aún sin bancarizar');
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'contrato', 'numero_proveedor', 'C-8', 'fecha', current_date,
  'moneda', 'USD', 'monto', 4000, 'concepto_id', :'egr', 'centro_id', :'cen', 'acuerdo', 'contrato 7',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 4000, 'vence', current_date + 90)))) as d5 \gset
select pg_temp.verificar((select bool_and(requiere_bancarizar) from public.cxp_documentos where id in (:'d4', :'d5')),
                         'mismo acuerdo suma Bs 55.680: los dos se pagan por banco');
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'factura', 'numero_proveedor', 'F-99', 'fecha', current_date,
  'moneda', 'BOB', 'monto', 120000, 'concepto_id', :'egr', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 120000, 'vence', current_date + 10)))) as d6 \gset
select pg_temp.verificar((select requiere_propietario and requiere_bancarizar from public.cxp_documentos where id = :'d6'), 'Bs 120.000: propietario y banco');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.aprobar_documento_cxp(:'d4') = 'falta_otra', 'primera aprobación: falta otra');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_documento_cxp(%L)', :'d4')) like 'Usted ya lo aprobó%', 'la misma persona no aprueba dos veces');
select pg_temp.verificar(public.aprobar_documento_cxp(:'d6') = 'falta_otra', 'admin da la primera del grande');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_documento_cxp(:'d4') = 'aprobado', 'segunda persona: aprobado');
select pg_temp.verificar(public.aprobar_documento_cxp(:'d6') = 'aprobado', 'gerencia (propietario por defecto) cierra el grande');
reset role;
-- Con una lista de propietarios sin gerencia, gerencia ya no cierra el grande.
update public.configuracion set valor = jsonb_build_array(:'adm'::text) where clave = 'tesoreria_propietarios';
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'factura', 'numero_proveedor', 'F-100', 'fecha', current_date,
  'moneda', 'BOB', 'monto', 150000, 'concepto_id', :'ofi', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 150000, 'vence', current_date + 10)))) as d7 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(public.aprobar_documento_cxp(:'d7') = 'falta_otra', 'gerencia da la primera');
reset role;
insert into auth.users (email) values ('ger2498@reynales.test') returning id as ger2 \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger2';
select pg_temp.como(:'ger2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_documento_cxp(%L)', :'d7')) like 'Desde Bs 100_000 la última aprobación la da el propietario%',
                         'la última la da el propietario');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(public.aprobar_documento_cxp(:'d7') = 'aprobado', 'el propietario cierra');
reset role;
update public.configuracion set valor = '[]'::jsonb where clave = 'tesoreria_propietarios';

-- 6. Retención: no validada → no; validada → cuota al SIN y neto al proveedor.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'otro', 'fecha', current_date, 'moneda', 'BOB', 'monto', 1000, 'concepto_id', %L, 'centro_id', %L, 'retencion_tipo', 'bienes', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 920, 'vence', current_date))))$q$, :'cam', :'egr', :'cen')) like 'La retención por compra de bienes todavía no la validó el contador%',
                         'retención sin validar: no');
select pg_temp.verificar(pg_temp.error_de($q$select public.guardar_retencion_cxp('{"tipo": "bienes", "validada": true, "iue": 5, "it": 3, "nota": "Contador, 14-dic"}')$q$) like 'Las retenciones las anotan%',
                         'tesorería no valida retenciones');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.guardar_retencion_cxp('{"tipo": "bienes", "validada": true, "iue": 5, "it": 3}')$q$) like 'Anote quién la validó%',
                         'validar pide nota');
select public.guardar_retencion_cxp('{"tipo": "bienes", "validada": true, "iue": 5, "it": 3, "nota": "Validada por el contador el 14-dic"}');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'cam', 'tipo', 'otro', 'fecha', current_date, 'moneda', 'BOB', 'monto', 500,
  'concepto_id', :'egr', 'centro_id', :'cen', 'retencion_tipo', 'bienes',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 460, 'vence', current_date)))) as d8 \gset
select pg_temp.verificar((select retencion_monto = 40 and retencion_tasa = 8 and estado = 'aprobado' from public.cxp_documentos where id = :'d8')
                     and (select count(*) = 1 from public.cxp_cuotas where documento_id = :'d8' and destino = 'retencion' and monto = 40)
                     and (select count(*) = 1 from public.cxp_cuotas where documento_id = :'d8' and destino = 'proveedor' and monto = 460),
                         'retención 8 %: 460 al proveedor y 40 al SIN');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_cxp(jsonb_build_object('tercero_id', %L, 'tipo', 'otro', 'fecha', current_date, 'moneda', 'USD', 'monto', 100, 'concepto_id', %L, 'centro_id', %L, 'retencion_tipo', 'bienes', 'cuotas', jsonb_build_array(jsonb_build_object('monto', 92, 'vence', current_date))))$q$, :'cam', :'egr', :'cen')) like 'Las retenciones se registran en bolivianos%',
                         'retención solo en Bs');

-- 7. Reprogramar, prioridad y disputa.
select id as q2 from public.cxp_cuotas where documento_id = :'d2' and numero = 1 \gset
select public.reprogramar_cuota_cxp(:'q2', current_date + 10, 'El proveedor aceptó pagar la próxima semana');
select pg_temp.verificar((select vence_el = current_date + 10 and vence_contractual = current_date + 3 and reprogramada from public.cxp_cuotas where id = :'q2'),
                         'reprogramar conserva el vencimiento contractual');
select public.prioridad_cuota_cxp(:'q2', 'baja');
select pg_temp.verificar((select prioridad = 'baja' from public.cxp_cuotas where id = :'q2'), 'prioridad cambiada');
select public.disputa_documento_cxp(:'d1', true, 'Repuesto llegó dañado, se reclamó');
select pg_temp.verificar((select en_disputa from public.cxp_documentos where id = :'d1'), 'en disputa');

-- 8. Antigüedad y deuda viva.
select pg_temp.verificar((select saldo = 800 and en_disputa = 800 from public.cxp_antiguedad(current_date, :'pro') where tramo = 'd8_15' and moneda = 'BOB'),
                         'factura de hace 40 días vencida hace 10: tramo 8–15 y en disputa');
select pg_temp.verificar((select saldo = 800 from public.cxp_antiguedad(current_date - 12, :'pro') where tramo = 'por_vencer' and moneda = 'BOB'),
                         'hace 12 días estaba por vencer');
select pg_temp.verificar((select sum(saldo) = 4000 from public.cxp_antiguedad(current_date, :'pro') where moneda = 'USD'),
                         'USD: solo el aprobado (4.000); el que espera aprobación no es deuda todavía');
select pg_temp.verificar((select count(*) = 1 from public.cxp_antiguedad(current_date, :'cam') where destino = 'retencion'), 'la retención aparece aparte');
select pg_temp.verificar((select count(*) = 1 from public.cxp_cuotas_saldo(current_date, :'cam') where tercero like 'Impuestos Nacionales%'), 'retención a nombre del SIN');

-- 9. Anular.
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_documento_cxp(%L, %L)', :'d2', 'Se registró por error')) like 'Anulan administración o gerencia%',
                         'tesorería no anula uno aprobado');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.anular_documento_cxp(:'d2', 'Se registró dos veces por error');
select pg_temp.verificar((select estado = 'anulado' from public.cxp_documentos where id = :'d2')
                     and not exists (select 1 from public.cxp_cuotas_saldo(current_date, :'pro') where documento_id = :'d2'), 'anulado sale de la deuda');
select public.registrar_documento_cxp(jsonb_build_object('tercero_id', :'pro', 'tipo', 'factura', 'numero_proveedor', 'F-11', 'fecha', current_date,
  'moneda', 'BOB', 'monto', 100, 'concepto_id', :'egr', 'centro_id', :'cen',
  'cuotas', jsonb_build_array(jsonb_build_object('monto', 100, 'vence', current_date)))) is not null as ok \gset
select pg_temp.verificar(:'ok'::boolean, 'tras anular, el número se puede volver a usar');
reset role;

-- 10. Bitácora.
select pg_temp.verificar((select count(distinct accion) >= 8 from public.tesoreria_bitacora where entidad = 'cxp')
                     and exists (select 1 from public.tesoreria_bitacora where entidad = 'cxp_retencion'), 'bitácora de documentos y retenciones');

rollback;
