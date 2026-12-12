-- Cobranzas R4: Tesorería (confirmar con diferencia, rechazar, mover lo aplicado, saldo a favor inicial, cierre de mes).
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

insert into auth.users (email) values ('tes301@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('ger301@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('adm301@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com301@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cari 301', 'PE', :'com') returning id as cli \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Towerbank 301', 'USD', '8301') returning id as cta \gset
-- Mes anterior (se cerrará al final).
select (date_trunc('month', current_date) - interval '1 month')::date as mp,
       (date_trunc('month', current_date) - interval '1 month')::date + 9 as dia \gset

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_saldos_al(date)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_mes_cerrado(date)', 'execute')
                     and has_function_privilege('authenticated', 'public.confirmar_abono_banco(uuid,numeric,jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.rechazar_abono(uuid,text)', 'execute')
                     and not has_function_privilege('anon', 'public.meses_cxc()', 'execute'), 'permisos de R4');

-- Facturas del mes anterior (saldos iniciales): 70 por 32.220 y 71 por 1.000.
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 32220, 'factura_numero', '70', 'factura_fecha', :'dia')) as f70 \gset
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 1000, 'factura_numero', '71', 'factura_fecha', :'dia')) as f71 \gset
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 5000, 'factura_numero', '72', 'factura_fecha', :'dia')) as f72 \gset
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 1000, 'factura_numero', '73', 'factura_fecha', :'dia')) as f73 \gset
reset role;

-- El comercial avisa los depósitos (quedan por confirmar).
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', :'dia', 'moneda', 'USD',
  'monto', 32200, 'numero_operacion', '9205117', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'f70', 'monto', 32200)))) as ab1 \gset
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', :'dia', 'moneda', 'USD',
  'monto', 900, 'numero_operacion', 'OP-RECH', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'f71', 'monto', 900)))) as ab2 \gset
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', :'dia', 'moneda', 'USD',
  'monto', 5000, 'numero_operacion', 'OP-MENOS', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', :'f72', 'monto', 5000)))) as ab3 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.rechazar_abono(%L, %L)', :'ab2', 'no figura en el extracto')) like 'Rechazar un abono lo hacen%', 'el comercial no rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_abono_banco(%L)', :'ab1')) like 'Confirmar en banco lo hacen%', 'el comercial no confirma');
reset role;

-- 1 · Confirmar: faltan USD 20 en la factura 70 → Tesorería los cierra (comisión del banco).
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_abono_banco(%L, null, %L::jsonb)', :'ab1',
  json_build_array(json_build_object('cuota_id', :'f70', 'categoria', 'otra'))::text)) like 'Elija el motivo de la diferencia%', 'la diferencia necesita un motivo válido');
select (public.confirmar_abono_banco(:'ab1', 32200, jsonb_build_array(jsonb_build_object('cuota_id', :'f70', 'categoria', 'comision_banco'))) ->> 'cerradas')::int as cerradas \gset
select pg_temp.verificar(:cerradas = 1, 'una diferencia cerrada');
select pg_temp.verificar((select estado = 'pagada' and saldo_confirmado = 0 from public.cuotas_cxc(:'cli') where id = :'f70'), 'factura 70 queda pagada (32.200 + nota de crédito 20)');
select pg_temp.verificar((select estado = 'aprobado' and monto = 20 and categoria = 'comision_banco' from public.cxc_ajustes where cuota_id = :'f70'), 'nota de crédito de 20 aprobada por Tesorería');

-- 1b · Entró menos de lo avisado (4.900 de 5.000): se descuenta de lo aplicado; quedan 100 > 50 → propuesto a gerencia.
select (public.confirmar_abono_banco(:'ab3', 4900, jsonb_build_array(jsonb_build_object('cuota_id', :'f72', 'categoria', 'corresponsal'))) ->> 'propuestas')::int as prop \gset
select pg_temp.verificar(:prop = 1, 'diferencia de USD 100 propuesta a gerencia');
select pg_temp.verificar((select monto = 4900 and monto_declarado = 5000 and estado = 'confirmado' from public.cxc_abonos where id = :'ab3'), 'abono con el monto del banco y el avisado guardado');
select pg_temp.verificar((select sum(monto) = 4900 from public.cxc_aplicaciones where abono_id = :'ab3'), 'lo aplicado bajó a 4.900');
select pg_temp.verificar((select estado = 'propuesto' and monto = 100 from public.cxc_ajustes where cuota_id = :'f72'), 'ajuste de 100 propuesto');

-- 2 · Rechazar: libera lo aplicado y el mismo depósito se puede volver a registrar.
select pg_temp.verificar(pg_temp.error_de(format('select public.rechazar_abono(%L, %L)', :'ab2', 'no')) like 'Escriba el motivo%', 'rechazar pide motivo');
select public.rechazar_abono(:'ab2', 'No figura en el extracto del banco');
select pg_temp.verificar((select estado = 'rechazado' and rechazado_motivo is not null from public.cxc_abonos where id = :'ab2')
                     and not exists (select 1 from public.cxc_aplicaciones where abono_id = :'ab2'), 'abono rechazado y aplicaciones liberadas');
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_abono(%L, %L::jsonb)', :'ab2',
  json_build_array(json_build_object('cuota_id', :'f71', 'monto', 10))::text)) like 'El abono está rechazado%', 'un rechazado no se aplica');
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', :'dia', 'moneda', 'USD',
  'monto', 900, 'numero_operacion', 'OP-RECH', 'confirmar', true)) as ab4 \gset
select pg_temp.verificar(:'ab4' is not null, 'el mismo n.º de operación se registra de nuevo tras el rechazo');

-- 3 · Mover lo aplicado: el 900 confirmado va a la factura 71, luego se pasa 400 a la 73 y se quita 100.
select public.aplicar_abono(:'ab4', jsonb_build_array(jsonb_build_object('cuota_id', :'f71', 'monto', 900)));
select id as apl from public.cxc_aplicaciones where abono_id = :'ab4' \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.mover_aplicacion(%L, %L)', :'apl', 'corto')) like 'Escriba el motivo%', 'mover pide motivo');
select public.mover_aplicacion(:'apl', 'Se aplicó a la factura equivocada', :'f73', 400);
select pg_temp.verificar((select sum(monto) filter (where cuota_id = :'f71') = 500 and sum(monto) filter (where cuota_id = :'f73') = 400
                            from public.cxc_aplicaciones where abono_id = :'ab4'), 'pasar 400 a otra cuota');
select public.mover_aplicacion(:'apl', 'Cliente pidió dejarlo a cuenta', null, 100);
select pg_temp.verificar((select sum(monto) = 800 from public.cxc_aplicaciones where abono_id = :'ab4'), 'quitar 100: queda a favor del cliente');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.mover_aplicacion(%L, %L)', :'apl', 'Se aplicó mal la factura')) like 'Quitar o pasar lo aplicado lo hacen%', 'el comercial no mueve lo aplicado');
select pg_temp.verificar((select estado = 'rechazado' from public.cxc_abonos where id = :'ab2'), 'el comercial ve su abono rechazado');
reset role;

-- 4 · Saldo a favor inicial.
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_saldo_favor_inicial(jsonb_build_object('cliente_id', :'cli', 'moneda', 'USD', 'monto', 5000, 'fecha', :'dia', 'referencia', 'Anticipo oct-2026 (Excel)')) as fav \gset
select pg_temp.verificar((select estado = 'confirmado' and origen = 'saldo_inicial' and cuenta_id is null from public.cxc_abonos where id = :'fav'), 'saldo a favor = abono confirmado sin cuenta');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_saldo_favor_inicial(%L::jsonb)',
  json_build_object('cliente_id', :'cli', 'moneda', 'USD', 'monto', 5000, 'fecha', :'dia', 'referencia', 'anticipo OCT-2026 (excel)')::text)) like 'Ese saldo a favor ya está cargado%', 'no se carga dos veces');
reset role;

-- 5 · Cierre de mes: con pendientes no se cierra; tesorería no cierra; gerencia sí.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_mes_cxc(%L)', :'mp')) like 'No se puede cerrar%1 ajuste(s) por aprobar%', 'con un ajuste por aprobar no se cierra');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_mes_cxc(%L)', current_date)) like '%todavía no terminó%', 'el mes en curso no se cierra');
select public.resolver_ajuste_cxc((select id from public.cxc_ajustes where cuota_id = :'f72' and estado = 'propuesto'), true, 'Comisión del corresponsal');
select pg_temp.verificar((select estado = 'listo' from public.meses_cxc() where mes = :'mp'), 'el mes queda listo para cerrar');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_mes_cxc(%L)', :'mp')) like 'El cierre de mes lo hacen%', 'tesorería no cierra el mes');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_mes_cxc(:'mp') is not null as cerrado \gset
select pg_temp.verificar((select estado = 'cerrado' from public.meses_cxc() where mes = :'mp'), 'mes anterior cerrado');
-- Saldo al cierre: cargos 39.220 − 20 − 100 = 39.100; abonos confirmados 32.200 + 4.900 + 900 + 5.000 = 43.000 → −3.900 (a favor).
select pg_temp.verificar((select (e ->> 'saldo')::numeric = -3900 from public.cxc_meses x, jsonb_array_elements(x.saldos) e
                           where x.mes = :'mp' and e ->> 'cliente_id' = :'cli'), 'saldo del cliente guardado al cierre');
reset role;

-- Con el mes cerrado nada se registra, rechaza ni mueve con fecha de ese mes.
select set_config('request.jwt.claims', json_build_object('sub', :'tes', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_abono(jsonb_build_object('cliente_id', %L, 'cuenta_id', %L, 'fecha_valor', %L, 'moneda', 'USD', 'monto', 10))$q$, :'cli', :'cta', :'dia')) like 'El mes de % está cerrado%', 'no se registra un abono con fecha de un mes cerrado');
select pg_temp.verificar(pg_temp.error_de(format('select public.mover_aplicacion(%L, %L)', :'apl', 'Se aplicó mal la factura')) like 'El mes de % está cerrado%', 'no se mueve lo aplicado de un mes cerrado');
select pg_temp.verificar(pg_temp.error_de(format('select public.aplicar_abono(%L, %L::jsonb)', :'fav',
  json_build_array(json_build_object('cuota_id', :'f71', 'monto', 10))::text)) like 'El mes de % está cerrado%', 'no se aplica un abono de un mes cerrado');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_mes_cxc(%L, %L)', :'mp', 'Depósito con fecha equivocada')) like 'Reabrir un mes cerrado lo hace solo el administrador%', 'tesorería no reabre');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_mes_cxc(%L, %L)', :'mp', 'corto')) like 'Escriba el motivo%', 'reabrir pide motivo');
select public.reabrir_mes_cxc(:'mp', 'Depósito registrado con fecha equivocada');
select pg_temp.verificar((select estado = 'listo' and reabierto_motivo is not null from public.meses_cxc() where mes = :'mp'), 'el administrador reabre el mes con motivo');
select public.aplicar_abono(:'fav', jsonb_build_array(jsonb_build_object('cuota_id', :'f71', 'monto', 10)));
select pg_temp.verificar(true, 'reabierto: se puede aplicar de nuevo');
reset role;

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cxc_bitacora where cliente_id = :'cli' or entidad = 'mes';
delete from public.cxc_meses;
delete from public.cxc_aplicaciones where abono_id in (select id from public.cxc_abonos where cliente_id = :'cli');
alter table public.cxc_abonos disable trigger cxc_abono_mes_cerrado;
delete from public.cxc_abonos where cliente_id = :'cli';
alter table public.cxc_abonos enable trigger cxc_abono_mes_cerrado;
delete from public.cxc_ajustes where cliente_id = :'cli';
delete from public.cxc_cuotas where cliente_id = :'cli';
