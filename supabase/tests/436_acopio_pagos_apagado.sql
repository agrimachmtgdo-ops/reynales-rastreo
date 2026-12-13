-- Fase 1 · D · En una base como la de Yacuiba (módulo «acopio» apagado) las cuentas por pagar a productores, los pagos
-- y los anticipos no hacen nada: las tablas no muestran filas y todas las funciones nuevas se niegan. Las reglas de las
-- tablas (y el disparador que crea la cuenta al aprobar una liquidación) valen igual.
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

insert into auth.users (email) values ('adm436@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('tes436@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
insert into auth.users (email) values ('ger436@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

-- 1 · Apagado, sin nada inventado.
select pg_temp.verificar(not public.acopio_activo(), 'el módulo «acopio» sigue apagado');
select pg_temp.verificar((select siguiente_pago = 1 and pago_plazo_dias is null from public.acopio_configuracion),
  'comprobantes desde el 1 y sin plazo de pago (lo carga gerencia)');
select pg_temp.verificar((select count(*) from public.cuentas_pagar_acopio) = 0 and (select count(*) from public.pagos_acopio) = 0,
  'sin cuentas ni pagos (no hay liquidaciones aprobadas)');
select pg_temp.como(:'adm');
select pg_temp.verificar(not public.acopio_ve_pagos(), 'nadie ve las cuentas de productores con el módulo apagado');

-- 2 · Datos puestos a mano: una liquidación aprobada crea su cuenta (también apagado); nada se ve.
select id as prov from public.proveedores where codigo = 'PM-0001' \gset
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total, aprobado_en)
values (99436, :'prov', current_date, 'aprobada', 'USD', 6.96, 'manual', 'Prueba 436', 12.34, now()) returning id as liq \gset
select pg_temp.verificar((select monto_cts = 1234 and moneda = 'USD' and estado = 'vigente' and numero = 99436 and vence_el is null
  from public.cuentas_pagar_acopio where liquidacion_id = :'liq'), 'la liquidación aprobada tiene su cuenta por pagar: 12,34 USD en centavos');
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total, aprobado_en)
values (99437, :'prov', current_date, 'aprobada', 'USD', 6.96, 'manual', 'Prueba 436', 0, now()) returning id as liq0 \gset
select pg_temp.verificar(not exists (select 1 from public.cuentas_pagar_acopio where liquidacion_id = :'liq0'), 'una liquidación de total cero no crea cuenta');
select id as cuenta from public.cuentas_pagar_acopio where liquidacion_id = :'liq' \gset
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia)
values (99436, 'pago', :'prov', current_date, 'USD', 1000, 'transferencia', 'TRF-436') returning id as pago \gset
insert into public.aplicaciones_pago_acopio (pago_id, cuenta_id, monto_pago_cts, monto_cts) values (:'pago', :'cuenta', 1000, 1000) returning id as apl \gset

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.cuentas_pagar_acopio) = 0 and (select count(*) from public.pagos_acopio) = 0
  and (select count(*) from public.aplicaciones_pago_acopio) = 0 and (select count(*) from public.acopio_pagos_eventos) = 0,
  'el administrador no ve cuentas, pagos, aplicaciones ni su historia con el módulo apagado');
select pg_temp.verificar(pg_temp.error_de(format($$update public.pagos_acopio set monto_cts = 1 where id = %L$$, :'pago')) like '42501%'
  and pg_temp.error_de($$delete from public.aplicaciones_pago_acopio$$) like '42501%'
  and pg_temp.error_de($$update public.cuentas_pagar_acopio set monto_cts = 1$$) like '42501%',
  'authenticated solo lee: no escribe en las tablas nuevas');

-- 3 · Todas las funciones nuevas se niegan.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '1', 'medio', 'efectivo'))$$, :'prov'))
  like '42501 El acopio no está activo en esta base.%', 'registrar un pago o anticipo se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aplicar_pago_acopio(%L, '[]')$$, :'pago')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.anular_pago_acopio(%L, 'Prueba 436')$$, :'pago')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.anular_aplicacion_acopio(%s, 'Prueba 436')$$, :'apl')) like '42501 El acopio no está activo%',
  'aplicar, anular un pago y anular una aplicación se niegan');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_plazo_pago_acopio('{"plazo_dias":30,"motivo":"Prueba 436"}')$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.saldos_productores_acopio()$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select * from public.cuentas_pagar_productor_acopio(%L)$$, :'prov')) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select public.tipo_cambio_pago_acopio(current_date)$$) like '42501 El acopio no está activo%',
  'el plazo de pago y las lecturas se niegan');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Prueba 436')$$, :'liq')) like '42501 El acopio no está activo%',
  'anular la liquidación se niega');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_pago_acopio(jsonb_build_object('tipo', 'anticipo', 'proveedor_id', %L, 'moneda', 'USD', 'monto', '1', 'medio', 'efectivo'))$$, :'prov'))
  like '42501 El acopio no está activo%', 'tampoco tesorería registra nada');
reset role;
select pg_temp.verificar((select count(*) from public.pagos_acopio) = 1 and (select monto_cts = 1000 and anulado_en is null from public.pagos_acopio where id = :'pago'),
  'el pago puesto a mano no se tocó');

-- 4 · Nada se lee ni se ejecuta sin sesión.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.cuentas_pagar_acopio') like '42501%'
  and pg_temp.error_de('select count(*) from public.pagos_acopio') like '42501%'
  and pg_temp.error_de('select count(*) from public.aplicaciones_pago_acopio') like '42501%'
  and pg_temp.error_de('select count(*) from public.acopio_pagos_eventos') like '42501%', 'anon no lee cuentas, pagos, aplicaciones ni historia');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_pago_acopio('{}')$$) like '42501%'
  and pg_temp.error_de($$select * from public.saldos_productores_acopio()$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_ve_pagos()$$) like '42501%', 'anon no registra, no lee saldos, ni la pregunta de permisos');
reset role;

-- 5 · Las reglas de las tablas valen también con el módulo apagado.
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio)
  values (99437, 'pago', %L, current_date, 'USD', 100, 'cheque')$$, :'prov')) like '23514 %pagos_acopio_referencia%', 'un cheque lleva su número');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia)
  values (99437, 'pago', %L, current_date, 'USD', 100, 'transferencia', 'trf 436')$$, :'prov')) like '23505%',
  'la misma referencia de un medio no se repite entre pagos sin anular');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio)
  values (99437, 'pago', %L, current_date, 'EUR', 100, 'efectivo')$$, :'prov')) like '23514%'
  and pg_temp.error_de(format($$insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio)
  values (99437, 'pago', %L, current_date, 'USD', 0, 'efectivo')$$, :'prov')) like '23514%'
  and pg_temp.error_de(format($$insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio)
  values (99437, 'pago', %L, current_date, 'USD', 100, 'bitcoin')$$, :'prov')) like '23514%', 'solo USD o BOB, monto positivo y los cuatro medios');
select pg_temp.verificar(pg_temp.error_de(format($$update public.pagos_acopio set anulado_en = now() where id = %L$$, :'pago'))
  like '23514 %pagos_acopio_anulado%', 'un pago anulado lleva motivo');
select pg_temp.verificar(pg_temp.error_de(format($$update public.pagos_acopio set tipo_cambio = 6.96 where id = %L$$, :'pago'))
  like '23514 %pagos_acopio_tipo_cambio%', 'el tipo de cambio lleva de dónde sale');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.cuentas_pagar_acopio (liquidacion_id, proveedor_id, numero, fecha, moneda, monto_cts, aprobada_en)
  values (%L, %L, 1, current_date, 'USD', 5, now())$$, :'liq', :'prov')) like '23505%', 'una cuenta por liquidación');
select pg_temp.verificar(pg_temp.error_de(format($$update public.liquidaciones_acopio set estado = 'anulada', anulada_en = now(), anulada_motivo = 'Prueba 436' where id = %L$$, :'liq'))
  like '23503 La liquidación 99436 tiene pagos o anticipos aplicados por 10,00 USD: no se anula.%',
  'una liquidación con pagos aplicados no se anula ni escribiendo directo en la tabla');
delete from public.aplicaciones_pago_acopio where id = :'apl';
update public.liquidaciones_acopio set estado = 'anulada', anulada_en = now(), anulada_motivo = 'Prueba 436' where id = :'liq';
select pg_temp.verificar((select estado = 'anulada' and anulada_en is not null from public.cuentas_pagar_acopio where id = :'cuenta')
  and (select string_agg(evento, ',' order by id) from public.acopio_pagos_eventos where cuenta_id = :'cuenta') = 'cuenta_creada,cuenta_anulada',
  'sin pagos aplicados, la liquidación se anula y su cuenta queda anulada (con su historia)');
select pg_temp.verificar(public.acopio_convertir_cts(10000, 'BOB', 'USD', 6.96) = 1437 and public.acopio_convertir_cts(1437, 'USD', 'BOB', 6.96) = 10002
  and public.acopio_convertir_cts(87, 'BOB', 'USD', 6.96) = 13 and public.acopio_convertir_cts(86, 'BOB', 'USD', 6.96) = 12
  and public.acopio_convertir_cts(500, 'USD', 'USD', null) = 500,
  'conversión en centavos: 100 Bs → 14,37 USD; 14,37 USD → 100,02 Bs; 0,87 Bs = 12,5 ¢ → 13 ¢ (desde ,5 hacia arriba); 0,86 Bs → 12 ¢');

-- Limpieza: lo puesto a mano se quita (la prueba 437 trabaja con el módulo prendido).
delete from public.acopio_pagos_eventos where cuenta_id = :'cuenta' or pago_id = :'pago';
delete from public.pagos_acopio where id = :'pago';
delete from public.cuentas_pagar_acopio where id = :'cuenta';
delete from public.liquidaciones_acopio where id in (:'liq', :'liq0');
