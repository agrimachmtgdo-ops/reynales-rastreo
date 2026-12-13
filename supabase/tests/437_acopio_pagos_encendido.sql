-- Fase 1 · D · Con el módulo «acopio» prendido (Planta Monteagudo): cuentas por pagar a productores desde las
-- liquidaciones aprobadas, pagos parciales, anticipos aplicados después, pagos en la otra moneda (redondeo en centavos),
-- anulaciones con separación de funciones, negativas (liquidación con avisos, anulada, de otro productor, saldo) y
-- permisos. Los precios, montos y referencias son DE PRUEBA, no reales. Las cuentas hechas a mano están en los
-- comentarios; los mismos casos de saldo y conversión están en apps/despacho/pruebas/acopioPagos.test.ts.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.calidad(ml uuid, clase uuid) returns void language sql as $$
  select null::void from (select public.registrar_calidad_acopio(jsonb_build_object('microlote_id', ml,
    'valores', '{"humedad":7,"dano_mayor":2,"dano_menor":0,"impurezas_criticas":0,"granos_onza":40}'::jsonb,
    'calibres', jsonb_build_array(jsonb_build_object('clase_id', clase, 'pct', 100))))) x
$$;
-- Saldo de una cuenta y lo disponible de un pago (en centavos), leídos como superusuario.
create function pg_temp.saldo(liq uuid) returns bigint language sql as $$
  select public.acopio_saldo_cuenta(id) from public.cuentas_pagar_acopio where liquidacion_id = liq
$$;
create function pg_temp.cuenta(liq uuid) returns uuid language sql as $$ select id from public.cuentas_pagar_acopio where liquidacion_id = liq $$;
create function pg_temp.disp(p uuid) returns bigint language sql as $$ select public.acopio_disponible_pago(p) $$;

insert into auth.users (email) values ('adm437@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('pro437@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm437@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger437@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('log437@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com437@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('tes437@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
-- Una persona de gerencia que además es de tesorería (para la separación de funciones).
insert into auth.users (email) values ('gyt437@reynales.test') returning id as gyt \gset
update public.usuarios set activo = true, perfiles = '{gerencia,tesoreria}' where id = :'gyt';

select id as mani from public.productos where codigo = 'MD-431' \gset
select id as maria from public.proveedores where codigo = 'PM-0001' \gset
select id as rosa from public.proveedores where codigo = 'PR-X1' \gset
select id as c1 from public.clases_producto where producto_id = :'mani' and codigo = 'C1' \gset
select id as c2 from public.clases_producto where producto_id = :'mani' and codigo = 'C2' \gset
-- Tipo de cambio cargado (6,96) hoy y hace 10 días: un pago con fecha de hace 5 días usa el de hace 10.
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date, 6.96), (current_date - 10, 6.96)
  on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd;
delete from public.tipos_cambio where fecha between current_date - 9 and current_date - 1;

-- 1 · Prender el acopio, sin laboratorio obligatorio; precios de prueba (C1 1,00 USD/kg; C2 5,00 Bs/kg).
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', true) \g /dev/null
select public.guardar_configuracion_acopio(jsonb_build_object('tipo_proveedor_id', (select tipo_proveedor_id from public.acopio_configuracion),
  'producto_id', :'mani', 'tara_saco_kg', '0.15', 'siguiente_numero', 4001)) \g /dev/null
select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false,"motivo":"Prueba 437 sin laboratorio"}') \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c1', 'moneda', 'USD', 'precio_kg', '1', 'vigente_desde', current_date - 30, 'motivo', 'Precio de prueba 437')) \g /dev/null
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c2', 'moneda', 'BOB', 'precio_kg', '5', 'vigente_desde', current_date - 30, 'motivo', 'Precio de prueba 437')) \g /dev/null
reset role;

-- 2 · Quién ve las cuentas de productores.
select pg_temp.como(:'tes');
select pg_temp.verificar(public.acopio_ve_pagos(), 'tesorería ve las cuentas de productores');
select pg_temp.como(:'pro');
select pg_temp.verificar(public.acopio_ve_pagos(), 'producción también (solo lectura)');
select pg_temp.como(:'ger');
select pg_temp.verificar(public.acopio_ve_pagos(), 'gerencia también');
select pg_temp.como(:'alm');
select pg_temp.verificar(not public.acopio_ve_pagos(), 'almacén no');
select pg_temp.como(:'log');
select pg_temp.verificar(not public.acopio_ve_pagos(), 'logística no');
select pg_temp.como(:'com');
select pg_temp.verificar(not public.acopio_ve_pagos(), 'comercial no');

-- 3 · Boletas, microlotes y calidad (Partes A y B); neto = bruto − sacos × 0,15.
--   4001 María 1000 kg, 10 sacos → 998,50 kg C1 · 4002 María 200 kg, 2 sacos → 199,70 kg C2
--   4003 Rosa 100 kg, 1 saco → 99,85 kg C1 · 4004 María 50 kg, 1 saco → 49,85 kg C1
select gen_random_uuid() as m1 \gset
select gen_random_uuid() as m2 \gset
select gen_random_uuid() as m3 \gset
select gen_random_uuid() as m4 \gset
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":1000,"sacos":10}]'::jsonb)) ->> 'id' as b1 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":200,"sacos":2}]'::jsonb)) ->> 'id' as b2 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":100,"sacos":1}]'::jsonb)) ->> 'id' as b3 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb)) ->> 'id' as b4 \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(jsonb_build_object('id', :'m1', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(jsonb_build_object('id', :'m2', 'clase_id', :'c2')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b3', 'partes', jsonb_build_array(jsonb_build_object('id', :'m3', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b4', 'partes', jsonb_build_array(jsonb_build_object('id', :'m4', 'clase_id', :'c1')))) \g /dev/null
select pg_temp.calidad(:'m1', :'c1');
select pg_temp.calidad(:'m2', :'c2');
select pg_temp.calidad(:'m3', :'c1');
select pg_temp.calidad(:'m4', :'c1');
reset role;

-- 4 · Plazo de pago: gerencia o el administrador, con motivo; vale para las cuentas nuevas.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_plazo_pago_acopio('{"plazo_dias":30,"motivo":"Prueba 437"}')$$)
  like '42501 El plazo de pago lo cambian gerencia o el administrador.%', 'tesorería no cambia el plazo');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_plazo_pago_acopio('{"plazo_dias":30}')$$) like 'P0001 Escriba el motivo del cambio%'
  and pg_temp.error_de($$select public.guardar_plazo_pago_acopio('{"plazo_dias":"7.5","motivo":"Prueba 437"}')$$) like 'P0001 El plazo va en días enteros%'
  and pg_temp.error_de($$select public.guardar_plazo_pago_acopio('{"plazo_dias":400,"motivo":"Prueba 437"}')$$) like 'P0001 El plazo va en días enteros%',
  'el plazo pide motivo y días enteros de 0 a 365');
select public.guardar_plazo_pago_acopio('{"plazo_dias":30,"motivo":"Plazo de prueba 437"}') \g /dev/null
reset role;
select pg_temp.verificar((select pago_plazo_dias = 30 from public.acopio_configuracion)
  and (select detalle = '{"antes": null, "despues": 30}' and motivo = 'Plazo de prueba 437' and usuario = :'ger' from public.acopio_pagos_eventos where evento = 'plazo'),
  'plazo de 30 días, con su historia');

-- 5 · Liquidaciones (Parte C): prepara producción, aprueba gerencia. Al aprobar nace la cuenta por pagar.
--   La = 998,50 USD · Lb = 998,50 Bs · Lc (Rosa) = 99,80 USD · Ld = 49,80 USD (los totales los calcula la Parte C)
\set datosU '{"moneda":"USD","tipo_cambio":"6.96","tipo_cambio_motivo":"Tipo de cambio de prueba 437"}'
\set datosB '{"moneda":"BOB","tipo_cambio":"6.96","tipo_cambio_motivo":"Tipo de cambio de prueba 437"}'
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'b1'))) ->> 'id' as la \gset
select public.preparar_liquidacion_acopio(:'datosB'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'b2'))) ->> 'id' as lb \gset
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'b3'))) ->> 'id' as lc \gset
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'b4'))) ->> 'id' as ld \gset
select public.enviar_liquidacion_acopio(:'la') \g /dev/null
select public.enviar_liquidacion_acopio(:'lb') \g /dev/null
select public.enviar_liquidacion_acopio(:'lc') \g /dev/null
select public.enviar_liquidacion_acopio(:'ld') \g /dev/null
reset role;
select pg_temp.verificar((select count(*) from public.cuentas_pagar_acopio where liquidacion_id in (:'la', :'lb', :'lc', :'ld')) = 0,
  'en revisión todavía no hay cuenta por pagar');
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_liquidacion_acopio(:'la') \g /dev/null
select public.aprobar_liquidacion_acopio(:'lb') \g /dev/null
select public.aprobar_liquidacion_acopio(:'lc') \g /dev/null
reset role;
select pg_temp.verificar((select string_agg(k.moneda || ':' || k.monto_cts || ':' || k.estado || ':' || (k.vence_el - current_date) || ':' || (k.numero = l.numero), ',' order by l.numero)
  from public.cuentas_pagar_acopio k join public.liquidaciones_acopio l on l.id = k.liquidacion_id where k.liquidacion_id in (:'la', :'lb', :'lc'))
  = 'USD:99850:vigente:30:true,BOB:99850:vigente:30:true,USD:9980:vigente:30:true',
  'una cuenta por liquidación aprobada, en su moneda y en centavos exactos, que vence a los 30 días');
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_plazo_pago_acopio('{"plazo_dias":"","motivo":"Sin plazo desde ahora"}') \g /dev/null
select public.aprobar_liquidacion_acopio(:'ld') \g /dev/null
reset role;
select pg_temp.verificar((select vence_el is null and monto_cts = 4980 from public.cuentas_pagar_acopio where liquidacion_id = :'ld')
  and (select vence_el = current_date + 30 from public.cuentas_pagar_acopio where liquidacion_id = :'la'),
  'el cambio de plazo vale para las cuentas nuevas (la de Ld no vence; la de La sigue a 30 días)');
select pg_temp.cuenta(:'la') as ka \gset
select pg_temp.cuenta(:'lb') as kb \gset
select pg_temp.cuenta(:'lc') as kc \gset
select pg_temp.cuenta(:'ld') as kd \gset
-- Un aviso de la Parte C en Ld (un microlote cambió después de aprobarla), puesto a mano.
insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo, estado_liquidacion, texto)
values (:'ld', :'m4', 'retenido', 'liberado', 'retenido', 'aprobada', 'Microlote de prueba 437 cambió a retenido después de aprobar.') returning id as alerta \gset

-- 6 · Quién registra: tesorería o el administrador (gerencia, producción, almacén, logística y comercial no).
\set antA '{"tipo":"anticipo","moneda":"BOB","monto":"1000","medio":"efectivo"}'
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'maria'))
  like '42501 Los pagos y anticipos a productores los registran tesorería o el administrador.%', 'gerencia no registra pagos (los anula)');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'maria')) like '42501%',
  'producción tampoco');
select pg_temp.verificar((select count(*) from public.cuentas_pagar_acopio) >= 4, 'producción lee las cuentas');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'maria')) like '42501%'
  and (select count(*) from public.cuentas_pagar_acopio) = 0 and pg_temp.error_de($$select * from public.saldos_productores_acopio()$$) like '42501%',
  'almacén no registra, no lee las cuentas ni los saldos');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'maria')) like '42501%'
  and (select count(*) from public.cuentas_pagar_acopio) = 0, 'logística tampoco');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'maria')) like '42501%'
  and (select count(*) from public.pagos_acopio) = 0, 'ni comercial');
reset role;

-- 7 · Datos que se rechazan (tesorería).
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '10', 'medio', 'efectivo'))$$, :'maria'))
  = 'P0001 Un pago se aplica al menos a una liquidación (si se entrega antes de liquidar, regístrelo como anticipo).', 'un pago va a alguna liquidación');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '10', 'medio', 'efectivo',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10'))))$$, :'maria', :'ka'))
  like 'P0001 Un anticipo se registra sin liquidaciones%', 'un anticipo se registra sin liquidaciones');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'monto', '0'))$$, :'antA', :'maria'))
  like 'P0001 El monto debe ser un número mayor que cero, con hasta 2 decimales.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'monto', '1.005'))$$, :'antA', :'maria'))
  like 'P0001 El monto debe ser un número mayor que cero, con hasta 2 decimales.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'monto', 'mil'))$$, :'antA', :'maria'))
  like 'P0001 El monto debe ser un número mayor que cero, con hasta 2 decimales.', 'monto mayor que cero con hasta 2 decimales');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'moneda', 'EUR'))$$, :'antA', :'maria'))
  = 'P0001 Elija la moneda del pago (USD o BOB).'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'medio', 'trueque'))$$, :'antA', :'maria'))
  like 'P0001 Elija el medio de pago%'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'medio', 'transferencia'))$$, :'antA', :'maria'))
  = 'P0001 Escriba la referencia: número de operación, de cheque o de depósito.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'fecha', current_date + 1))$$, :'antA', :'maria'))
  = 'P0001 La fecha del pago no puede ser posterior a hoy.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', null))$$, :'antA'))
  = 'P0001 Elija el productor.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'tipo_cambio', '6.9'))$$, :'antA', :'maria'))
  like 'P0001 Escriba por qué se usa un tipo de cambio escrito a mano%',
  'moneda, medio, referencia, fecha, productor y motivo del tipo de cambio escrito');
reset role;
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 0 and (select siguiente_pago from public.acopio_configuracion) = 1,
  'nada rechazado quedó registrado ni gastó número de comprobante');

-- 8 · Anticipo A1 de María: 1.000,00 Bs en efectivo hace 5 días (tipo de cambio cargado de hace 10 días: 6,96).
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(:'antA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'fecha', current_date - 5, 'referencia', 'Recibo 12')) as r \gset
select (:'r'::jsonb ->> 'id') as a1 \gset
reset role;
select pg_temp.verificar((select numero = 1 and tipo = 'anticipo' and monto_cts = 100000 and moneda = 'BOB' and tipo_cambio = 6.96 and tipo_cambio_fuente = 'tipos_cambio'
  and tipo_cambio_fecha = current_date - 10 and referencia = 'Recibo 12' and registrado_por = :'tes' from public.pagos_acopio where id = :'a1')
  and (:'r'::jsonb ->> 'disponible_cts')::bigint = 100000 and (select siguiente_pago from public.acopio_configuracion) = 2,
  'anticipo CP-00001: 1.000,00 Bs, con el tipo de cambio cargado a su fecha, todo disponible');

-- 9 · Pagos parciales de La (998,50 USD): P1 500,00 USD por transferencia; P2 300,00 USD con cheque → saldo 198,50.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '500', 'medio', 'transferencia',
  'referencia', 'TRF-001', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'ka', 'monto', '500')))) ->> 'id' as p1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '1', 'medio', 'transferencia',
  'referencia', 'trf 001', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '1'))))$$, :'maria', :'ka'))
  like 'P0001 Ya hay un pago sin anular con la referencia «trf 001» por transferencia%', 'la misma transferencia no se registra dos veces');
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '300', 'medio', 'cheque',
  'referencia', 'CH-0001', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'ka', 'monto', '300')))) ->> 'id' as p2 \gset
reset role;
select pg_temp.verificar(pg_temp.saldo(:'la') = 19850 and pg_temp.disp(:'p1') = 0 and pg_temp.disp(:'p2') = 0
  and (select count(*) from public.aplicaciones_pago_acopio where cuenta_id = :'ka' and al_registrar and monto_cts = monto_pago_cts and tipo_cambio is null) = 2,
  'pagos parciales: 998,50 − 500,00 − 300,00 = 198,50 USD de saldo');

-- 10 · Aplicar el anticipo A1: 900,00 Bs a Lb (998,50 Bs → 98,50) y los 100,00 Bs restantes a La (USD):
--      100,00 Bs ÷ 6,96 = 14,3678… → 14,37 USD → La 198,50 − 14,37 = 184,13 USD.
select pg_temp.como(:'tes');
set role authenticated;
select public.aplicar_pago_acopio(:'a1', jsonb_build_array(jsonb_build_object('cuenta_id', :'kb', 'monto', '900'))) as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'disponible_cts')::bigint = 10000, 'quedan 100,00 Bs del anticipo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '100.01')))$$, :'a1', :'ka'))
  = 'P0001 Lo aplicado pasa lo disponible del comprobante CP-00001 (100,00 Bs).', 'no se aplica más de lo disponible');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '50'), jsonb_build_object('cuenta_id', %L, 'monto', '50')))$$, :'a1', :'ka', :'ka'))
  = 'P0001 Una liquidación va una sola vez en la misma aplicación.', 'una liquidación una sola vez por aplicación');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10')))$$, :'a1', :'kc'))
  = 'P0001 La liquidación ' || (select numero from public.cuentas_pagar_acopio where id = :'kc') || ' es de otro productor.', 'un anticipo de María no paga a Rosa');
select public.aplicar_pago_acopio(:'a1', jsonb_build_array(jsonb_build_object('cuenta_id', :'ka', 'monto', '100'))) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '1')))$$, :'a1', :'kb'))
  = 'P0001 El comprobante CP-00001 ya está aplicado completo.', 'aplicado completo, no queda nada');
reset role;
select pg_temp.verificar(pg_temp.saldo(:'lb') = 9850 and pg_temp.saldo(:'la') = 18413 and pg_temp.disp(:'a1') = 0
  and (select monto_pago_cts = 10000 and monto_cts = 1437 and tipo_cambio = 6.96 and not al_registrar from public.aplicaciones_pago_acopio where pago_id = :'a1' and cuenta_id = :'ka'),
  'anticipo aplicado en dos partes: Lb 98,50 Bs; La 184,13 USD (100,00 Bs → 14,37 USD, redondeo una vez)');

-- 11 · Pago en la otra moneda: P3 10,00 USD con tipo de cambio escrito 6,90 → Lb recibe 69,00 Bs → 29,50 Bs.
--      P4 5,00 USD a 6,96 = 34,80 Bs pasa el saldo de 29,50 Bs: se rechaza entero. P5: 29,50 Bs en efectivo lo salda.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '10', 'medio', 'deposito', 'referencia', 'DEP-77',
  'tipo_cambio', '6.9', 'tipo_cambio_motivo', 'Cambio pactado con la productora', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'kb', 'monto', '10')))) ->> 'id' as p3 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '5', 'medio', 'efectivo',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '5'))))$$, :'maria', :'kb'))
  = 'P0001 A la liquidación ' || (select numero from public.cuentas_pagar_acopio where id = :'kb') || ' se le abonaría 34,80 Bs y su saldo es 29,50 Bs: aplique menos.',
  'lo abonado a una cuenta no pasa su saldo (y el pago no queda a medias)');
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'maria', 'moneda', 'BOB', 'monto', '29.5', 'medio', 'efectivo',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'kb', 'monto', '29.50')))) ->> 'id' as p5 \gset
reset role;
select pg_temp.verificar((select tipo_cambio = 6.9 and tipo_cambio_fuente = 'manual' and tipo_cambio_motivo = 'Cambio pactado con la productora' from public.pagos_acopio where id = :'p3')
  and (select monto_pago_cts = 1000 and monto_cts = 6900 and tipo_cambio = 6.9 from public.aplicaciones_pago_acopio where pago_id = :'p3')
  and pg_temp.saldo(:'lb') = 0 and (select count(*) from public.pagos_acopio) = 5,
  'USD → Bs con el tipo de cambio escrito: 10,00 × 6,90 = 69,00 Bs; Lb queda saldada; el pago rechazado no se guardó');

-- 12 · Pago con saldo a favor: Rosa paga 100,00 USD por depósito a Lc (99,80): aplicar 100,00 pasa el saldo; se aplica
--      99,80 → saldo 0 y 0,20 USD quedan a favor de la empresa en ese comprobante.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '100', 'medio', 'deposito', 'referencia', 'DEP-9',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '100'))))$$, :'rosa', :'kc'))
  like 'P0001 A la liquidación % se le abonaría 100,00 USD y su saldo es 99,80 USD: aplique menos.', 'no se abona 100,00 a una cuenta de 99,80');
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'rosa', 'moneda', 'USD', 'monto', '100', 'medio', 'deposito', 'referencia', 'DEP-9',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'kc', 'monto', '99.80')))) ->> 'id' as p6 \gset
reset role;
select pg_temp.verificar(pg_temp.saldo(:'lc') = 0 and pg_temp.disp(:'p6') = 20, 'Lc saldada y 0,20 USD a favor de la empresa');

-- 13 · Una liquidación con avisos sin resolver no se paga; resuelto el aviso, sí.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '60', 'medio', 'efectivo')) ->> 'id' as a2 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10')))$$, :'a2', :'kd'))
  like 'P0001 La liquidación % tiene avisos sin resolver (Microlote de prueba 437 cambió a retenido después de aprobar.): no se paga%',
  'un anticipo no se aplica a una liquidación con avisos sin resolver');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '10', 'medio', 'efectivo',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10'))))$$, :'maria', :'kd')) like 'P0001 La liquidación % tiene avisos sin resolver%',
  'ni se le registra un pago');
select pg_temp.verificar((select avisos like 'Microlote de prueba 437%' and saldo_cts = 4980 from public.cuentas_pagar_productor_acopio(:'maria') where id = :'kd')
  and (select count(*) from public.liquidaciones_acopio_alertas) = 0,
  'tesorería ve el aviso en su cuenta (sin leer las tablas de la liquidación)');
select pg_temp.verificar((select con_avisos = 1 from public.saldos_productores_acopio() where proveedor_id = :'maria' and moneda = 'USD'), 'y en el saldo del productor');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.resolver_alerta_liquidacion_acopio(:'alerta', 'Revisado con la productora: se paga igual') \g /dev/null
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select public.aplicar_pago_acopio(:'a2', jsonb_build_array(jsonb_build_object('cuenta_id', :'kd', 'monto', '10'))) \g /dev/null
reset role;
select pg_temp.verificar(pg_temp.saldo(:'ld') = 3980 and pg_temp.disp(:'a2') = 5000, 'resuelto el aviso, se aplica: Ld 39,80 USD; quedan 50,00 USD del anticipo');

-- 14 · Una liquidación aprobada con pagos aplicados no se anula (el pendiente de la Parte C).
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Prueba 437')$$, :'la'))
  = 'P0001 La liquidación ' || (select numero from public.liquidaciones_acopio where id = :'la')
    || ' tiene pagos o anticipos aplicados por 814,37 USD (CP-00001, CP-00002, CP-00003): no se anula. Primero gerencia anula esos pagos o sus aplicaciones en Acopio → Cuentas de productores.',
  'La tiene 500 + 300 + 14,37 = 814,37 USD aplicados: no se anula');
reset role;
select pg_temp.verificar((select estado = 'aprobada' from public.liquidaciones_acopio where id = :'la'), 'sigue aprobada');

-- 15 · Anulaciones: gerencia o el administrador, con motivo; quien registró no anula (salvo el administrador, marcado).
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'Prueba 437')$$, :'p2'))
  like '42501 Los pagos y anticipos los anulan gerencia o el administrador.%', 'tesorería no anula pagos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_aplicacion_acopio(%s, 'Prueba 437')$$, (select id from public.aplicaciones_pago_acopio where pago_id = :'p1')))
  like '42501 Las aplicaciones las anulan gerencia o el administrador.%', 'ni aplicaciones');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'Prueba 437')$$, :'p2')) like '42501%', 'producción tampoco');
reset role;
-- Gerencia y tesorería en la misma persona: registra y no puede anular lo suyo.
select pg_temp.como(:'gyt');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '20', 'medio', 'efectivo')) ->> 'id' as a3 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'Me equivoqué de monto')$$, :'a3'))
  = '42501 Quien registró el pago no lo anula: lo anula otra persona de gerencia o el administrador.', 'quien registró el pago no lo anula');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'no')$$, :'a3')) like 'P0001 Escriba el motivo de la anulación%',
  'la anulación pide motivo');
select public.anular_pago_acopio(:'a3', 'Monto equivocado') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'Otra vez')$$, :'a3')) like 'P0001 El comprobante CP-% ya está anulado.', 'no se anula dos veces');
-- P2 (300,00 USD a La): anulado, su aplicación también; La vuelve a 184,13 + 300,00 = 484,13 USD.
select public.anular_pago_acopio(:'p2', 'Cheque rechazado por el banco') \g /dev/null
-- La aplicación de 100,00 Bs del anticipo A1 a La: anulada sola; La 484,13 + 14,37 = 498,50 USD; A1 vuelve a tener 100,00 Bs.
select public.anular_aplicacion_acopio((select id from public.aplicaciones_pago_acopio where pago_id = :'a1' and cuenta_id = :'ka'), 'Se aplica a otra liquidación') \g /dev/null
reset role;
select pg_temp.verificar((select anulado_en is not null and anulado_por = :'ger' and anulado_motivo = 'Cheque rechazado por el banco' and not anulado_sin_separacion
  from public.pagos_acopio where id = :'p2')
  and (select anulada_en is not null and anulada_motivo = 'Pago anulado: Cheque rechazado por el banco' from public.aplicaciones_pago_acopio where pago_id = :'p2')
  and pg_temp.saldo(:'la') = 49850 and pg_temp.disp(:'a1') = 10000 and pg_temp.disp(:'p2') = 0,
  'pago y aplicación anulados (nada se borra): La 498,50 USD; el anticipo recupera 100,00 Bs');
-- El administrador anula lo que él mismo registró: queda marcado sin separación de funciones.
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', :'rosa', 'moneda', 'BOB', 'monto', '5', 'medio', 'efectivo')) ->> 'id' as a4 \gset
select public.anular_pago_acopio(:'a4', 'Prueba del administrador') \g /dev/null
reset role;
select pg_temp.verificar((select anulado_sin_separacion from public.pagos_acopio where id = :'a4')
  and (select (detalle ->> 'sin_separacion')::boolean from public.acopio_pagos_eventos where pago_id = :'a4' and evento = 'pago_anulado'),
  'el administrador sí, y queda marcado «sin separación de funciones»');
-- Con el cheque anulado, su número se puede volver a usar.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '1', 'medio', 'cheque', 'referencia', 'CH-0001')) ->> 'id' as a5 \gset
reset role;
select pg_temp.verificar(:'a5' is not null, 'la referencia de un pago anulado se puede volver a usar');

-- 16 · Anular una liquidación sin pagos aplicados: su cuenta queda anulada y no se le paga más.
select pg_temp.como(:'ger');
set role authenticated;
select public.anular_aplicacion_acopio((select id from public.aplicaciones_pago_acopio where pago_id = :'a2' and cuenta_id = :'kd'), 'Se anula la liquidación') \g /dev/null
select public.anular_liquidacion_acopio(:'ld', 'Se rehace con el microlote retenido') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'anulada' from public.cuentas_pagar_acopio where id = :'kd') and pg_temp.saldo(:'ld') = 0
  and exists (select 1 from public.acopio_pagos_eventos where cuenta_id = :'kd' and evento = 'cuenta_anulada' and motivo = 'Se rehace con el microlote retenido'),
  'sin pagos aplicados, la liquidación se anula y su cuenta también');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10')))$$, :'a2', :'kd'))
  like 'P0001 La liquidación % está anulada: no se paga.', 'una liquidación anulada no se paga');
reset role;

-- 17 · Un pago sin tipo de cambio no se aplica a una cuenta en la otra moneda (puesto a mano, sin tipo de cambio).
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, registrado_por)
values (99437, 'anticipo', :'maria', current_date, 'BOB', 1000, 'efectivo', :'tes') returning id as a6 \gset
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10')))$$, :'a6', :'ka'))
  like 'P0001 La liquidación % es en USD y el pago en BOB: el pago necesita su tipo de cambio.', 'sin tipo de cambio no se convierte');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '0.001')))$$, :'a1', :'ka'))
  like 'P0001 El monto aplicado a cada liquidación debe ser un número mayor que cero, con hasta 2 decimales.', 'aplicaciones en centavos');
reset role;
delete from public.pagos_acopio where id = :'a6';

-- 18 · Saldos por productor y moneda (por pagar − a favor) y la historia.
--   María USD: La 498,50 (P1 500 aplicado; P2 anulado; 14,37 desaplicado) · Ld anulada · A2 60,00 (su aplicación a Ld se anuló) + A5 1,00 a favor
--              (A3 anulado) → 498,50 − 61,00 = 437,50
--   María Bs: Lb 0 · A1 100,00 a favor (P3 y P5 aplicados completos) → −100,00
--   Rosa USD: Lc 0 · P6 0,20 a favor → −0,20 · Rosa Bs: A4 anulado → 0
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select string_agg(case when proveedor_id = :'maria' then 'M' else 'R' end || ':' || moneda || ':' || por_pagar_cts || ':' || a_favor_cts || ':' || saldo_cts
                                             || ':' || cuentas_abiertas || ':' || vencidas || ':' || con_avisos, ',' order by proveedor_id = :'maria' desc, moneda desc)
  from public.saldos_productores_acopio() where proveedor_id in (:'maria', :'rosa'))
  = 'M:USD:49850:6100:43750:1:0:0,M:BOB:0:10000:-10000:0:0:0,R:USD:0:20:-20:0:0:0,R:BOB:0:0:0:0:0:0',
  'saldo por productor y moneda: por pagar, a favor, saldo neto, cuentas abiertas, vencidas y con avisos');
select pg_temp.verificar((select string_agg(numero || ':' || estado || ':' || saldo_cts, ',' order by fecha, numero) from public.cuentas_pagar_productor_acopio(:'maria'))
  = (select string_agg(numero || ':' || case when id = :'kd' then 'anulada:0' when id = :'kb' then 'vigente:0' else 'vigente:49850' end, ',' order by fecha, numero)
       from public.cuentas_pagar_acopio where proveedor_id = :'maria'),
  'las cuentas de María con su saldo');
select pg_temp.verificar((select string_agg(evento || '=' || n, ',' order by evento) from (select evento, count(*) n from public.acopio_pagos_eventos
  where proveedor_id in (:'maria', :'rosa') and en >= now() - interval '1 hour' and pago_id is distinct from :'a6' group by evento) x)
  = 'anticipo=5,aplicacion=8,aplicacion_anulada=2,cuenta_anulada=1,cuenta_creada=4,pago=5,pago_anulado=3',
  'historia: 4 cuentas, 5 anticipos, 5 pagos, 8 aplicaciones, 3 pagos anulados, 2 aplicaciones anuladas y 1 cuenta anulada');
reset role;

-- 19 · Apagado otra vez: todo inerte y los datos se conservan.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 0 and (select count(*) from public.cuentas_pagar_acopio) = 0, 'apagado: no se ven');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, '[]')$$, :'a1')) like '42501 El acopio no está activo%', 'apagado: no se aplica');
reset role;
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 10 and (select count(*) from public.cuentas_pagar_acopio) = 4, 'apagado: los datos se conservan');
