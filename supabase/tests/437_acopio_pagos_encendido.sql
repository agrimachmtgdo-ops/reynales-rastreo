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
-- Tipo de cambio cargado (6,96) hoy y hace 14 días: para un pago con fecha de hace 5 días, el último cargado tiene 9 días
-- (más que los 7 de tipo_cambio_max_dias de la Parte C) y no se usa; para uno de hace 10 días tiene 4 y sí.
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date, 6.96), (current_date - 14, 6.96)
  on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd;
delete from public.tipos_cambio where fecha between current_date - 13 and current_date - 1;
-- Un proveedor que no es productor (sin el tipo de proveedor del acopio).
insert into public.proveedores (codigo, nombre, documento) values ('PX-437', 'Proveedor 437 sin tipo de productor', '437437') returning id as otro \gset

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
--   4005 Rosa 200 kg, 2 sacos → 199,70 kg C2
select gen_random_uuid() as m1 \gset
select gen_random_uuid() as m2 \gset
select gen_random_uuid() as m3 \gset
select gen_random_uuid() as m4 \gset
select gen_random_uuid() as m5 \gset
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":1000,"sacos":10}]'::jsonb)) ->> 'id' as b1 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":200,"sacos":2}]'::jsonb)) ->> 'id' as b2 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":100,"sacos":1}]'::jsonb)) ->> 'id' as b3 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":50,"sacos":1}]'::jsonb)) ->> 'id' as b4 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":200,"sacos":2}]'::jsonb)) ->> 'id' as b5 \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b1', 'partes', jsonb_build_array(jsonb_build_object('id', :'m1', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b2', 'partes', jsonb_build_array(jsonb_build_object('id', :'m2', 'clase_id', :'c2')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b3', 'partes', jsonb_build_array(jsonb_build_object('id', :'m3', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b4', 'partes', jsonb_build_array(jsonb_build_object('id', :'m4', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b5', 'partes', jsonb_build_array(jsonb_build_object('id', :'m5', 'clase_id', :'c2')))) \g /dev/null
select pg_temp.calidad(:'m1', :'c1');
select pg_temp.calidad(:'m2', :'c2');
select pg_temp.calidad(:'m3', :'c1');
select pg_temp.calidad(:'m4', :'c1');
select pg_temp.calidad(:'m5', :'c2');
reset role;

-- 4 · Plazo de pago general: gerencia o el administrador, con motivo; vale para las liquidaciones que se preparen desde ahora.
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
-- 20271211000100: el plazo es de cada liquidación (lo tomó al prepararla); el cambio del general vale para las que se
-- preparen o recalculen desde ahora.
select pg_temp.verificar((select vence_el = current_date + 30 and monto_cts = 4980 from public.cuentas_pagar_acopio where liquidacion_id = :'ld')
  and (select vence_el = current_date + 30 from public.cuentas_pagar_acopio where liquidacion_id = :'la')
  and (select pago_plazo_dias = 30 and pago_plazo_origen = 'general' from public.liquidaciones_acopio where id = :'ld'),
  'el cambio del plazo general no toca las liquidaciones ya preparadas (Ld se preparó a 30 días y vence a los 30)');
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
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'medio', 'transferencia', 'referencia', '--'))$$, :'antA', :'maria'))
  = 'P0001 La referencia lleva al menos 2 letras o números: el número de operación, de cheque o de depósito.',
  'una referencia «--» no vale: lleva al menos 2 letras o números');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L))$$, :'antA', :'otro'))
  like 'P0001 Los pagos y anticipos del acopio son solo para productores (proveedores del tipo «%»): el elegido no lo es.',
  'solo se paga a productores (el tipo de proveedor del acopio)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'fecha', current_date - 8))$$, :'antA', :'maria'))
  = '42501 La fecha del pago es de hace 8 días y tesorería registra hasta 7 días atrás: con esa fecha lo registra el administrador (o alguien de tesorería que también sea de gerencia).',
  'tesorería no pone una fecha de más de 7 días atrás');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'tipo_cambio', '1', 'tipo_cambio_motivo', 'Tipo de cambio de prueba 437'))$$, :'antA', :'maria'))
  = '42501 El tipo de cambio escrito (1) se aparta más de 2 % del cargado (6,96 del ' || to_char(current_date, 'DD/MM/YYYY')
    || '): tesorería escribe uno dentro de esa banda; fuera de ella lo registra el administrador (o alguien de tesorería que también sea de gerencia).'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'tipo_cambio', '7.2', 'tipo_cambio_motivo', 'Tipo de cambio de prueba 437'))$$, :'antA', :'maria'))
  like '42501 El tipo de cambio escrito (7,2) se aparta más de 2 % del cargado%',
  'tesorería no escribe un tipo de cambio fuera de ±2 % del cargado: 1,00 ni 7,20 (3,4 %) contra 6,96');
reset role;
-- Reglas de los pagos: gerencia o el administrador, con motivo (la banda y los días hacia atrás).
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_pagos_acopio('{"fecha_atras_dias":3,"motivo":"Prueba 437"}')$$)
  like '42501 Las reglas de los pagos las cambian gerencia o el administrador.%', 'tesorería no cambia las reglas de los pagos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_pagos_acopio('{"fecha_atras_dias":3}')$$) like 'P0001 Escriba el motivo del cambio%'
  and pg_temp.error_de($$select public.guardar_reglas_pagos_acopio('{"tc_manual_tolerancia_pct":"25","motivo":"Prueba 437"}')$$) like 'P0001 La banda del tipo de cambio escrito va en %, de 0 a 20%'
  and pg_temp.error_de($$select public.guardar_reglas_pagos_acopio('{"fecha_atras_dias":"2.5","motivo":"Prueba 437"}')$$) like 'P0001 Los días hacia atrás van en días enteros%',
  'las reglas piden motivo, banda de 0 a 20 % y días enteros');
select public.guardar_reglas_pagos_acopio('{"tc_manual_tolerancia_pct":"1","fecha_atras_dias":"3","motivo":"Prueba 437 más estricta"}') \g /dev/null
reset role;
select pg_temp.verificar((select tc_manual_tolerancia_pct = 1 and pago_fecha_atras_dias = 3 from public.acopio_configuracion)
  and (select detalle = '{"antes": {"fecha_atras_dias": 7, "tc_manual_tolerancia_pct": 2}, "despues": {"fecha_atras_dias": 3, "tc_manual_tolerancia_pct": 1}}'::jsonb
       and usuario = :'ger' from public.acopio_pagos_eventos where evento = 'reglas'),
  'banda de 1 % y 3 días hacia atrás, con su historia');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'fecha', current_date - 5))$$, :'antA', :'maria'))
  like '42501 La fecha del pago es de hace 5 días y tesorería registra hasta 3 días atrás%'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'tipo_cambio', '6.85', 'tipo_cambio_motivo', 'Tipo de cambio de prueba 437'))$$, :'antA', :'maria'))
  like '42501 El tipo de cambio escrito (6,85) se aparta más de 1 % del cargado%',
  'con las reglas nuevas: 5 días atrás ya no, ni 6,85 (1,6 % de 6,96)');
select pg_temp.verificar((select vigente and valor = 6.96 and max_dias = 7 and tolerancia_pct = 1 and atras_dias = 3
  from jsonb_to_record(public.tipo_cambio_pago_acopio(current_date)) as t (valor numeric, vigente boolean, max_dias int, tolerancia_pct numeric, atras_dias int))
  and (select not vigente and fecha = current_date - 14 from jsonb_to_record(public.tipo_cambio_pago_acopio(current_date - 5)) as t (fecha date, vigente boolean)),
  'tesorería lee el tipo de cambio a la fecha del pago y las reglas (el de hace 5 días es de hace 14: no vigente)');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_reglas_pagos_acopio('{"tc_manual_tolerancia_pct":"2","fecha_atras_dias":"7","motivo":"Vuelven las reglas por omisión"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_pagos_acopio('{"fecha_atras_dias":"7","motivo":"Otra vez lo mismo"}')$$)
  = 'P0001 No hay cambios en las reglas de los pagos.', 'sin cambios no se guarda nada');
reset role;
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 0 and (select siguiente from public.acopio_pagos_numeracion) = 1,
  'nada rechazado quedó registrado ni gastó número de comprobante');

-- 8 · Anticipo A1 de María: 1.000,00 Bs en efectivo hace 5 días. El último tipo de cambio cargado a esa fecha es de hace
--     14 días (9 días antes del anticipo, más de 7): no se usa y el anticipo, que no lo necesita, queda sin tipo de cambio.
--     Un pago en USD de esa fecha a una liquidación en Bs sí lo necesita: se niega con el cargado viejo, y tesorería no
--     escribe uno a mano sin un cargado vigente con el que compararlo.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'fecha', current_date - 5,
  'moneda', 'USD', 'monto', '10', 'medio', 'efectivo', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10'))))$$, :'maria', :'kb'))
  = 'P0001 El tipo de cambio cargado es del ' || to_char(current_date - 14, 'DD/MM/YYYY') || ' (9 días antes del pago; más de 7): no se usa. Escriba el tipo de cambio a mano, con su motivo.'
  and pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'fecha', current_date - 5,
  'moneda', 'USD', 'monto', '10', 'medio', 'efectivo', 'tipo_cambio_fuente', 'tipos_cambio', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10'))))$$, :'maria', :'kb'))
  like 'P0001 El tipo de cambio cargado es del % (9 días antes del pago; más de 7): no se usa.%',
  'un tipo de cambio cargado de 9 días antes del pago no se usa (más de los 7 de la Parte C)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'fecha', current_date - 5,
  'moneda', 'USD', 'monto', '10', 'medio', 'efectivo', 'tipo_cambio', '6.96', 'tipo_cambio_motivo', 'Tipo de cambio de prueba 437',
  'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10'))))$$, :'maria', :'kb'))
  like '42501 No hay tipo de cambio cargado de los 7 días anteriores al pago para compararlo: uno escrito a mano lo registra entonces el administrador%',
  'sin un cargado vigente, tesorería no escribe el tipo de cambio a mano');
select public.registrar_pago_acopio(:'antA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'fecha', current_date - 5, 'referencia', 'Recibo 12')) as r \gset
select (:'r'::jsonb ->> 'id') as a1 \gset
reset role;
select pg_temp.verificar((select numero = 1 and tipo = 'anticipo' and monto_cts = 100000 and moneda = 'BOB' and tipo_cambio is null and tipo_cambio_fuente is null
  and tipo_cambio_fecha is null and tipo_cambio_oficial is null and not tc_fuera_banda and not fecha_atrasada and referencia = 'Recibo 12' and registrado_por = :'tes'
  from public.pagos_acopio where id = :'a1')
  and (:'r'::jsonb ->> 'disponible_cts')::bigint = 100000 and (select siguiente from public.acopio_pagos_numeracion) = 2,
  'anticipo CP-00001: 1.000,00 Bs, sin tipo de cambio (el cargado tiene 9 días), todo disponible');

-- 9 · Pagos parciales de La (998,50 USD): P1 500,00 USD por transferencia; P2 300,00 USD con cheque → saldo 198,50.
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '500', 'medio', 'transferencia',
  'referencia', 'TRF-001', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'ka', 'monto', '500')))) ->> 'id' as p1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '1', 'medio', 'transferencia',
  'referencia', 'trf 001', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '1'))))$$, :'maria', :'ka'))
  like 'P0001 Ya hay un pago sin anular con la referencia «trf 001» por transferencia%', 'la misma transferencia no se registra dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'fecha', current_date - 1,
  'moneda', 'USD', 'monto', '1', 'medio', 'transferencia', 'referencia', 'TRF-AYER', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '1'))))$$, :'maria', :'ka'))
  = 'P0001 El pago es del ' || to_char(current_date - 1, 'DD/MM/YYYY') || ' y la liquidación ' || (select numero from public.cuentas_pagar_acopio where id = :'ka')
    || ' se aprobó el ' || to_char(current_date, 'DD/MM/YYYY') || ': un pago no tiene fecha anterior a la liquidación que paga (lo entregado antes se registra como anticipo y se aplica después).',
  'un pago no tiene fecha anterior a la aprobación de la liquidación que paga');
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
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '10')))$$, :'a1', :'ka'))
  like 'P0001 La liquidación % es en USD y el pago en BOB: el pago necesita su tipo de cambio (a un anticipo sin él se lo ponen gerencia o el administrador).',
  'sin tipo de cambio, el anticipo en Bs no va a una liquidación en USD');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tipo_cambio_pago_acopio(%L, '{"tipo_cambio":"6.96","motivo":"Prueba 437"}')$$, :'a1'))
  like '42501 El tipo de cambio de un anticipo registrado sin él lo ponen gerencia o el administrador.%', 'tesorería no le pone el tipo de cambio');
reset role;
-- Gerencia se lo pone, con motivo: 6,96. A la fecha del anticipo no había cargado vigente: queda «fuera de banda».
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tipo_cambio_pago_acopio(%L, '{"tipo_cambio":"6.96"}')$$, :'a1'))
  like 'P0001 Escriba por qué se usa un tipo de cambio escrito a mano%', 'el tipo de cambio puesto después lleva motivo');
select public.fijar_tipo_cambio_pago_acopio(:'a1', '{"tipo_cambio":"6.96","motivo":"Tipo de cambio del día del anticipo"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tipo_cambio_pago_acopio(%L, '{"tipo_cambio":"7","motivo":"Otro tipo de cambio"}')$$, :'a1'))
  = 'P0001 El comprobante CP-00001 ya tiene tipo de cambio (6,96): no se cambia.', 'una vez puesto, no se cambia');
reset role;
select pg_temp.verificar((select tipo_cambio = 6.96 and tipo_cambio_fuente = 'manual' and tipo_cambio_motivo = 'Tipo de cambio del día del anticipo'
  and tipo_cambio_oficial = 6.96 and tipo_cambio_oficial_fecha = current_date - 14 and tc_fuera_banda and tipo_cambio_puesto_por = :'ger'
  and tipo_cambio_puesto_en is not null from public.pagos_acopio where id = :'a1')
  and (select motivo = 'Tipo de cambio del día del anticipo' and (detalle ->> 'tc_fuera_banda')::boolean and usuario = :'ger'
       from public.acopio_pagos_eventos where pago_id = :'a1' and evento = 'tipo_cambio'),
  'gerencia puso 6,96 al anticipo, con el oficial al lado (de hace 14 días) y marcado fuera de banda (no había cargado vigente)');
select pg_temp.como(:'tes');
set role authenticated;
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
--      6,90 está a 0,9 % del cargado (6,96): tesorería lo escribe y queda con el oficial al lado.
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
select pg_temp.verificar((select tipo_cambio = 6.9 and tipo_cambio_fuente = 'manual' and tipo_cambio_motivo = 'Cambio pactado con la productora'
  and tipo_cambio_oficial = 6.96 and tipo_cambio_oficial_fecha = current_date and not tc_fuera_banda from public.pagos_acopio where id = :'p3')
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

-- 12b · Pago en USD de una liquidación en Bs: Le (Rosa) 998,50 Bs, a 6,96. 143,46 USD = 998,48 Bs deja 0,02 Bs sin
--       cubrir; 143,47 USD = 998,5512 → 998,55 Bs pasa el saldo por 0,05 Bs, menos de un centavo de dólar (6,96 centavos
--       de Bs): el abono se topa en 998,50 y la cuenta se cierra. 143,48 USD = 998,62 Bs pasa por 0,12 Bs: se niega.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosB'::jsonb || jsonb_build_object('proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'b5'))) ->> 'id' as le \gset
select public.enviar_liquidacion_acopio(:'le') \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_liquidacion_acopio(:'le') \g /dev/null
reset role;
select pg_temp.cuenta(:'le') as ke \gset
select pg_temp.verificar((select moneda = 'BOB' and monto_cts = 99850 from public.cuentas_pagar_acopio where id = :'ke'), 'Le: 998,50 Bs por pagar');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '143.48', 'medio', 'transferencia',
  'referencia', 'TRF-437-USD', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', %L, 'monto', '143.48'))))$$, :'rosa', :'ke'))
  = 'P0001 A la liquidación ' || (select numero from public.cuentas_pagar_acopio where id = :'ke') || ' se le abonaría 998,62 Bs y su saldo es 998,50 Bs: aplique menos.',
  '143,48 USD pasa el saldo por más de un centavo de dólar: se niega');
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'pago', 'proveedor_id', :'rosa', 'moneda', 'USD', 'monto', '143.47', 'medio', 'transferencia',
  'referencia', 'TRF-437-USD', 'aplicaciones', jsonb_build_array(jsonb_build_object('cuenta_id', :'ke', 'monto', '143.47')))) ->> 'id' as p7 \gset
reset role;
select pg_temp.verificar(pg_temp.saldo(:'le') = 0 and pg_temp.disp(:'p7') = 0
  and (select monto_pago_cts = 14347 and monto_cts = 99850 and tipo_cambio = 6.96 from public.aplicaciones_pago_acopio where pago_id = :'p7')
  and (select (detalle ->> 'tope_saldo')::boolean and (detalle ->> 'credito_calculado_cts')::bigint = 99855 and (detalle ->> 'monto_cts')::bigint = 99850
       and (detalle ->> 'ajuste_cts')::bigint = 5 from public.acopio_pagos_eventos where pago_id = :'p7' and evento = 'aplicacion'),
  '998,50 Bs pagados con 143,47 USD: el abono (998,55) se topa en el saldo y la cuenta se cierra; la historia guarda lo calculado y lo topado');
-- Un aviso de la Parte C en Le ya pagada (puesto a mano): cuenta como «pagada con aviso» en el resumen.
insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo, estado_liquidacion, texto)
values (:'le', :'m5', 'retenido', 'liberado', 'retenido', 'aprobada', 'Microlote de prueba 437 cambió a retenido después de pagar.') returning id as alerta_e \gset
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select con_avisos = 1 and pagadas_con_aviso = 1 and cuentas_abiertas = 0 from public.saldos_productores_acopio() where proveedor_id = :'rosa' and moneda = 'BOB')
  and (select avisos like 'Microlote de prueba 437 cambió a retenido después de pagar.' and saldo_cts = 0 from public.cuentas_pagar_productor_acopio(:'rosa') where id = :'ke'),
  'una cuenta pagada con aviso sin resolver se cuenta en el resumen y muestra su aviso');
reset role;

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
-- Y como además decide, registra con fecha de hace 10 días y un tipo de cambio escrito fuera de la banda (7,50 contra el
-- cargado de hace 14 días, vigente para esa fecha: 7,8 %): queda marcado.
select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', :'maria', 'moneda', 'USD', 'monto', '20', 'medio', 'efectivo',
  'fecha', current_date - 10, 'tipo_cambio', '7.5', 'tipo_cambio_motivo', 'Cambio de la calle ese día')) ->> 'id' as a3 \gset
select pg_temp.verificar((select fecha_atrasada and tc_fuera_banda and tipo_cambio = 7.5 and tipo_cambio_oficial = 6.96 and tipo_cambio_oficial_fecha = current_date - 14
  from public.pagos_acopio where id = :'a3')
  and (select (detalle ->> 'fecha_atrasada')::boolean and (detalle ->> 'tc_fuera_banda')::boolean from public.acopio_pagos_eventos where pago_id = :'a3' and evento = 'anticipo'),
  'quien además decide registra con fecha atrasada y tipo de cambio fuera de banda, y queda marcado');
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
  like 'P0001 La liquidación % es en USD y el pago en BOB: el pago necesita su tipo de cambio%', 'sin tipo de cambio no se convierte');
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
                                             || ':' || cuentas_abiertas || ':' || vencidas || ':' || con_avisos || ':' || pagadas_con_aviso, ',' order by proveedor_id = :'maria' desc, moneda desc)
  from public.saldos_productores_acopio() where proveedor_id in (:'maria', :'rosa'))
  = 'M:USD:49850:6100:43750:1:0:0:0,M:BOB:0:10000:-10000:0:0:0:0,R:USD:0:20:-20:0:0:0:0,R:BOB:0:0:0:0:0:1:1',
  'saldo por productor y moneda: por pagar, a favor, saldo neto, cuentas abiertas, vencidas, con avisos y pagadas con aviso');
select pg_temp.verificar((select string_agg(numero || ':' || estado || ':' || saldo_cts, ',' order by fecha, numero) from public.cuentas_pagar_productor_acopio(:'maria'))
  = (select string_agg(numero || ':' || case when id = :'kd' then 'anulada:0' when id = :'kb' then 'vigente:0' else 'vigente:49850' end, ',' order by fecha, numero)
       from public.cuentas_pagar_acopio where proveedor_id = :'maria'),
  'las cuentas de María con su saldo');
select pg_temp.verificar((select string_agg(evento || '=' || n, ',' order by evento) from (select evento, count(*) n from public.acopio_pagos_eventos
  where proveedor_id in (:'maria', :'rosa') and en >= now() - interval '1 hour' and pago_id is distinct from :'a6' group by evento) x)
  = 'anticipo=5,aplicacion=9,aplicacion_anulada=2,cuenta_anulada=1,cuenta_creada=5,pago=6,pago_anulado=3,tipo_cambio=1',
  'historia: 5 cuentas, 5 anticipos, 6 pagos, 9 aplicaciones, 3 pagos anulados, 2 aplicaciones anuladas, 1 cuenta anulada y 1 tipo de cambio puesto después');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.resolver_alerta_liquidacion_acopio(:'alerta_e', 'Revisado: el pago a Rosa queda') \g /dev/null
reset role;
-- Parte C: el aviso automático de un microlote bloquea la liquidación antes de dejar el aviso (no se cruza con un pago).
select pg_temp.verificar(position('for no key update of l' in pg_get_functiondef('public.acopio_alerta_liquidacion()'::regprocedure)) > 0,
  'el aviso automático de la Parte C bloquea la liquidación (for no key update)');

-- 18b · Plazo de pago pactado con el productor y plazo de cada liquidación (20271211000100). Al contado (0) o a crédito,
-- según lo negociado. Se prueba dentro de una transacción que se deshace: lo de arriba (y la ida y vuelta de las
-- reversiones en run-local.sh) no cambia. Plazo general de 45 días; María pacta al contado; Rosa, 60 días.
begin;
select gen_random_uuid() as m6 \gset
select gen_random_uuid() as m7 \gset
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":100,"sacos":1}]'::jsonb)) ->> 'id' as b6 \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":100,"sacos":1}]'::jsonb)) ->> 'id' as b7 \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b6', 'partes', jsonb_build_array(jsonb_build_object('id', :'m6', 'clase_id', :'c1')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'b7', 'partes', jsonb_build_array(jsonb_build_object('id', :'m7', 'clase_id', :'c1')))) \g /dev/null
select pg_temp.calidad(:'m6', :'c1');
select pg_temp.calidad(:'m7', :'c1');
reset role;
\set pactoM '{"plazo_dias":0,"motivo":"Al contado, acordado con María"}'
-- Solo gerencia o el administrador cargan pactados y cambian el plazo de una liquidación.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'vigente_desde', current_date - 5))$$, :'pactoM', :'maria'))
  like '42501 Los plazos de pago pactados con un productor los ponen gerencia o el administrador.%', 'tesorería no carga plazos pactados');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(%L::jsonb || jsonb_build_object('proveedor_id', %L, 'vigente_desde', current_date - 5))$$, :'pactoM', :'maria'))
  like '42501 Los plazos de pago pactados con un productor los ponen gerencia o el administrador.%', 'producción tampoco');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_plazo_pago_acopio('{"plazo_dias":45,"motivo":"Plazo general de la campaña 437"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', 0, 'vigente_desde', current_date))$$, :'maria'))
    like 'P0001 Escriba el motivo del plazo pactado%'
  and pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', '7.5', 'vigente_desde', current_date, 'motivo', 'Prueba 437'))$$, :'maria'))
    like 'P0001 El plazo va en días enteros, de 0 (al contado) a 365.%'
  and pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', 400, 'vigente_desde', current_date, 'motivo', 'Prueba 437'))$$, :'maria'))
    like 'P0001 El plazo va en días enteros%'
  and pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', '', 'vigente_desde', current_date, 'motivo', 'Prueba 437'))$$, :'maria'))
    like 'P0001 Escriba el plazo en días (0 = al contado).%'
  and pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', 0, 'motivo', 'Prueba 437'))$$, :'maria'))
    like 'P0001 Escriba desde qué fecha vale el plazo pactado.%',
  'el plazo pactado pide motivo, días enteros de 0 a 365 y la fecha desde la que vale');
select public.guardar_plazo_pago_pactado_acopio(:'pactoM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'vigente_desde', current_date - 5)) as ppm \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'plazo_dias', 15, 'vigente_desde', current_date - 10, 'vigente_hasta', current_date - 3, 'motivo', 'Prueba 437'))$$, :'maria'))
  like '23P01 El productor ya tiene un plazo de pago pactado vigente del % al hoy (sin fecha de cierre)%',
  'dos plazos pactados del mismo productor no se superponen');
-- Rosa: 60 días desde hace 3 días; uno nuevo de 90 desde mañana cierra el anterior hoy.
select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', :'rosa', 'plazo_dias', 60, 'vigente_desde', current_date - 3, 'motivo', 'Crédito a 60 días con Rosa')) as ppr \gset
select public.guardar_plazo_pago_pactado_acopio(jsonb_build_object('proveedor_id', :'rosa', 'plazo_dias', 90, 'vigente_desde', current_date + 1, 'motivo', 'Crédito a 90 días desde mañana')) as ppr2 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_plazo_pago_pactado_acopio(%L, current_date - 1, 'Prueba 437')$$, :'ppr2'))
  like 'P0001 El plazo pactado empieza el %: no se cierra antes.%'
  and pg_temp.error_de(format($$select public.cerrar_plazo_pago_pactado_acopio(%L, current_date + 5, 'Pr')$$, :'ppr2')) like 'P0001 Escriba el motivo%',
  'un pactado no se cierra antes de empezar, y se cierra con motivo');
select public.cerrar_plazo_pago_pactado_acopio(:'ppr2', current_date + 30, 'Termina la campaña de Rosa') \g /dev/null
reset role;
select pg_temp.verificar((select vigente_hasta = current_date and cerrado_por = :'ger' from public.acopio_plazos_pago_pactados where id = :'ppr')
  and (select vigente_hasta = current_date + 30 from public.acopio_plazos_pago_pactados where id = :'ppr2')
  and (select string_agg(coalesce(detalle ->> 'plazo_dias', '') || ':' || coalesce(detalle #>> '{cierra,id}', '-') || ':' || coalesce(detalle ->> 'vigente_hasta', '-'), ',' order by id)
         from public.acopio_pagos_eventos where evento = 'plazo_pactado' and proveedor_id = :'rosa')
      = format('60:-:-,90:%s:-,90:-:%s', :'ppr', current_date + 30)
  and (select count(*) from public.acopio_pagos_eventos where evento = 'plazo_pactado' and proveedor_id = :'maria' and motivo = 'Al contado, acordado con María' and usuario = :'ger') = 1,
  'el pactado nuevo de Rosa cerró el anterior el día antes; altas y cierres quedan en la historia de los pagos');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_plazos_pago_pactados) = 3, 'tesorería ve los plazos pactados');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_plazos_pago_pactados) = 0, 'almacén no los ve');
reset role;

-- Al preparar, cada liquidación toma el pactado vigente en su fecha o, si no hay, el general.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'b6'))) ->> 'id' as lm \gset
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'b7'))) ->> 'id' as lr \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_plazo_pago_liquidacion_acopio(%L, '{"plazo_dias":10,"motivo":"Prueba 437"}')$$, :'lr'))
  like '42501 El plazo de pago de una liquidación lo cambian gerencia o el administrador.%', 'producción no cambia el plazo de una liquidación');
reset role;
select pg_temp.verificar((select pago_plazo_dias = 0 and pago_plazo_origen = 'pactado' and pago_plazo_pactado_id = :'ppm' from public.liquidaciones_acopio where id = :'lm')
  and (select pago_plazo_dias = 60 and pago_plazo_origen = 'pactado' and pago_plazo_pactado_id = :'ppr' from public.liquidaciones_acopio where id = :'lr'),
  'el pactado le gana al general: María al contado, Rosa a 60 días');
-- Sin pactado vigente, el general: se cierra el de Rosa antes de ayer (la fecha de la liquidación es la de La Paz) y se recalcula.
select pg_temp.como(:'ger');
set role authenticated;
select public.cerrar_plazo_pago_pactado_acopio(:'ppr', current_date - 2, 'Prueba 437: sin pactado hoy') \g /dev/null
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('id', :'lr', 'proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'b7'))) \g /dev/null
reset role;
select pg_temp.verificar((select pago_plazo_dias = 45 and pago_plazo_origen = 'general' and pago_plazo_pactado_id is null from public.liquidaciones_acopio where id = :'lr'),
  'al recalcular sin pactado vigente, toma el plazo general (45 días)');

-- Gerencia cambia el plazo de un borrador con motivo; un recálculo lo respeta.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_plazo_pago_liquidacion_acopio(%L, '{"plazo_dias":10}')$$, :'lr')) like 'P0001 Escriba el motivo del cambio%'
  and pg_temp.error_de(format($$select public.cambiar_plazo_pago_liquidacion_acopio(%L, '{"plazo_dias":366,"motivo":"Prueba 437"}')$$, :'lr')) like 'P0001 El plazo va en días enteros, de 0 (al contado) a 365%',
  'el cambio del plazo de una liquidación pide motivo y días de 0 a 365');
select public.cambiar_plazo_pago_liquidacion_acopio(:'lr', '{"plazo_dias":10,"motivo":"Rosa pidió 10 días en esta entrega"}') \g /dev/null
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosU'::jsonb || jsonb_build_object('id', :'lr', 'proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'b7'))) \g /dev/null
select public.enviar_liquidacion_acopio(:'lm') \g /dev/null
select public.enviar_liquidacion_acopio(:'lr') \g /dev/null
reset role;
select pg_temp.verificar((select pago_plazo_dias = 10 and pago_plazo_origen = 'manual' and pago_plazo_motivo = 'Rosa pidió 10 días en esta entrega' from public.liquidaciones_acopio where id = :'lr')
  and (select detalle = '{"antes": 45, "despues": 10, "origen": "manual", "origen_antes": "general"}' and estado = 'borrador' and motivo = 'Rosa pidió 10 días en esta entrega' and usuario = :'ger'
         from public.liquidaciones_acopio_eventos where liquidacion_id = :'lr' and evento = 'plazo'),
  'el plazo cambiado a mano queda con su motivo e historia, y un recálculo no lo pisa');
-- En revisión también se cambia (con motivo): vuelve al general y después Rosa a 20 días.
select pg_temp.como(:'ger');
set role authenticated;
select public.cambiar_plazo_pago_liquidacion_acopio(:'lr', '{"automatico":true,"motivo":"Vuelve al plazo general"}') \g /dev/null
select pg_temp.verificar((select pago_plazo_dias = 45 and pago_plazo_origen = 'general' and pago_plazo_motivo is null and estado = 'en_revision' from public.liquidaciones_acopio where id = :'lr'),
  'en revisión, gerencia la vuelve al plazo del productor o al general (45 días)');
select public.cambiar_plazo_pago_liquidacion_acopio(:'lr', '{"plazo_dias":"20","motivo":"Rosa: 20 días según lo negociado"}') \g /dev/null
select public.aprobar_liquidacion_acopio(:'lm') \g /dev/null
select public.aprobar_liquidacion_acopio(:'lr') \g /dev/null
-- El plazo general cambia después de aprobar: las cuentas ya creadas no cambian.
select public.guardar_plazo_pago_acopio('{"plazo_dias":5,"motivo":"Prueba 437 después de aprobar"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.cambiar_plazo_pago_liquidacion_acopio(%L, '{"plazo_dias":30,"motivo":"Prueba 437"}')$$, :'lm'))
  like 'P0001 La liquidación % está aprobada: el plazo de pago solo se cambia antes de aprobarla.%',
  'una liquidación aprobada no cambia su plazo');
reset role;
select pg_temp.verificar((select vence_el = (aprobada_en at time zone 'America/La_Paz')::date and vence_el = (now() at time zone 'America/La_Paz')::date
         from public.cuentas_pagar_acopio where liquidacion_id = :'lm')
  and (select vence_el = (now() at time zone 'America/La_Paz')::date + 20 from public.cuentas_pagar_acopio where liquidacion_id = :'lr')
  and (select pago_plazo_dias = 0 from public.liquidaciones_acopio where id = :'lm'),
  'al contado (0) vence el día que se aprueba; Rosa vence a los 20 días; el cambio posterior del general no las toca');
rollback;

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
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 11 and (select count(*) from public.cuentas_pagar_acopio) = 5, 'apagado: los datos se conservan');
