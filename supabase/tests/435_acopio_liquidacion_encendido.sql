-- Fase 1 · C · Con el módulo «acopio» prendido (Planta Monteagudo): precios de compra por calibre con vigencia, reglas
-- de la liquidación (reclasificación de calibre por conteo y por distribución, descuentos por calidad), redondeo por
-- línea, flujo borrador → en revisión → aprobada, anulación, separación de funciones y permisos.
-- Los precios, límites y descuentos son DE PRUEBA, no reales. Las cuentas hechas a mano están en los comentarios; son
-- los mismos casos de apps/despacho/pruebas/acopioLiquidacion.test.ts.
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
-- Análisis de calidad de un microlote: valores y un calibre al 100 % (o la distribución que se pase).
create function pg_temp.calidad(ml uuid, valores jsonb, calibres jsonb) returns void language sql as $$
  select null::void from (select public.registrar_calidad_acopio(jsonb_build_object('microlote_id', ml, 'valores', valores, 'calibres', calibres))) x
$$;
create function pg_temp.al100(clase uuid) returns jsonb language sql as $$ select jsonb_build_array(jsonb_build_object('clase_id', clase, 'pct', 100)) $$;
-- Una línea de una vista previa por código de microlote.
create function pg_temp.linea(calc jsonb, codigo text) returns jsonb language sql as $$
  select x from jsonb_array_elements(calc -> 'lineas') x where x ->> 'codigo' = codigo
$$;

insert into auth.users (email) values ('adm435@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('pro435@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm435@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('ger435@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('ge2435@reynales.test') returning id as ge2 \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ge2';
insert into auth.users (email) values ('log435@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com435@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('tes435@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';

select id as mani from public.productos where codigo = 'MD-431' \gset
select id as t_mani from public.tipos_proveedor where nombre = 'Productor de maní 431' \gset
select id as maria from public.proveedores where codigo = 'PM-0001' \gset
select id as rosa from public.proveedores where codigo = 'PR-X1' \gset
select id as sesamo from public.productos where codigo = 'SE-433' \gset
select id as cs1 from public.clases_producto where producto_id = :'sesamo' and codigo = 'S-1' \gset
-- Tipo de cambio del día (el de la liquidación cuando no se escribe otro).
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date, 6.96) on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd;

-- 1 · Prender el acopio; microlotes sin aflatoxina obligatoria (nacen liberados) y un destino para la retención.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', true) \g /dev/null
select public.guardar_configuracion_acopio(jsonb_build_object('tipo_proveedor_id', :'t_mani', 'producto_id', :'mani', 'tara_saco_kg', '0.15',
  'siguiente_numero', 3001)) \g /dev/null
select public.guardar_configuracion_calidad_acopio('{"aflatoxina_obligatoria":false,"motivo":"Prueba 435 sin laboratorio"}') \g /dev/null
select public.guardar_destino_aflatoxina(null, '{"nombre":"Destino 435","limite_ppb":10,"accion":"retener"}') as d435 \gset
reset role;
-- Catálogo de la muestra con el conteo de granos por onza y los calibres C1 a C4 y Partido (de prueba).
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_rubros_recepcion(:'mani', '{"rubros":[
  {"rubro":"humedad","nombre":"Humedad","minimo":2,"maximo":30,"obligatorio":true},
  {"rubro":"impurezas_criticas","nombre":"Impurezas críticas","minimo":0,"maximo":100},
  {"rubro":"dano_mayor","nombre":"Daño mayor","minimo":0,"maximo":100,"obligatorio":true},
  {"rubro":"dano_menor","nombre":"Daño menor","minimo":0,"maximo":100},
  {"rubro":"granos_onza","nombre":"Granos por onza","unidad":"granos/oz","minimo":0,"maximo":500},
  {"rubro":"aflatoxina","nombre":"Aflatoxina","unidad":"ppb","minimo":0,"maximo":1000}],
  "clases":[{"codigo":"C1"},{"codigo":"C2"},{"codigo":"C3"},{"codigo":"C4"},{"codigo":"PARTIDO"}]}') \g /dev/null
reset role;
select id as c1 from public.clases_producto where producto_id = :'mani' and codigo = 'C1' \gset
select id as c2 from public.clases_producto where producto_id = :'mani' and codigo = 'C2' \gset
select id as c3 from public.clases_producto where producto_id = :'mani' and codigo = 'C3' \gset
select id as c4 from public.clases_producto where producto_id = :'mani' and codigo = 'C4' \gset
select id as cp from public.clases_producto where producto_id = :'mani' and codigo = 'PARTIDO' \gset

-- 2 · Quién ve precios y liquidaciones.
select pg_temp.como(:'pro');
select pg_temp.verificar(public.acopio_ve_liquidacion(), 'producción ve precios y liquidaciones');
select pg_temp.como(:'ger');
select pg_temp.verificar(public.acopio_ve_liquidacion(), 'gerencia también');
select pg_temp.como(:'alm');
select pg_temp.verificar(not public.acopio_ve_liquidacion(), 'almacén no (registra el acopio, no ve precios)');
select pg_temp.como(:'log');
select pg_temp.verificar(not public.acopio_ve_liquidacion(), 'logística no');
select pg_temp.como(:'com');
select pg_temp.verificar(not public.acopio_ve_liquidacion(), 'comercial no');
select pg_temp.como(:'tes');
select pg_temp.verificar(not public.acopio_ve_liquidacion(), 'tesorería no (los pagos llegan en la Parte D)');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_descuentos) = 0, 'tesorería no lee ni las reglas');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_descuentos) = 3, 'producción lee las reglas');
reset role;

-- 3 · Boletas y microlotes (Partes A y B).
--   3001 María: 1000 kg bruto, 20 sacos → 997,0 kg neto: ML-003001-1 500 kg C1 y ML-003001-2 497 kg C2.
--   3002 María: 300 kg, 6 sacos → 299,1 kg: ML-003002-1 100 kg C3, -2 100 kg Partido, -3 99,1 kg C4.
--   3003 Rosa: 200 kg, 4 sacos → 199,4 kg: ML-003003-1 50 kg C1, -2 50 kg C2, -3 99,4 kg C2.
--   3004 María: 300,6 kg, 4 sacos → 300,0 kg: ML-003004-1 200,01 kg C2 (el resto, más adelante).
select gen_random_uuid() as m1 \gset
select gen_random_uuid() as m2 \gset
select gen_random_uuid() as m3 \gset
select gen_random_uuid() as m4 \gset
select gen_random_uuid() as m5 \gset
select gen_random_uuid() as m6 \gset
select gen_random_uuid() as m7 \gset
select gen_random_uuid() as m8 \gset
select gen_random_uuid() as m9 \gset
select gen_random_uuid() as m10 \gset
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":1000,"sacos":20}]'::jsonb)) ->> 'id' as ba \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":300,"sacos":6}]'::jsonb)) ->> 'id' as bb \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'rosa', 'pesadas', '[{"bruto_kg":200,"sacos":4}]'::jsonb)) ->> 'id' as bc \gset
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":300.6,"sacos":4}]'::jsonb)) ->> 'id' as bd \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'ba', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'m1', 'kg', 500, 'clase_id', :'c1'), jsonb_build_object('id', :'m2', 'clase_id', :'c2')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'bb', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'m3', 'kg', 100, 'clase_id', :'c3'), jsonb_build_object('id', :'m4', 'kg', 100, 'clase_id', :'cp'),
  jsonb_build_object('id', :'m5', 'clase_id', :'c4')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'bc', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'m6', 'kg', 50, 'clase_id', :'c1'),
  jsonb_build_object('id', :'m7', 'kg', 50, 'clase_id', :'c2', 'destino_id', :'d435', 'ubicacion', 'Pila 7'),
  jsonb_build_object('id', :'m8', 'clase_id', :'c2', 'destino_id', :'d435', 'ubicacion', 'Pila 8')))) \g /dev/null
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'bd', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'m9', 'kg', '200.01', 'clase_id', :'c2')))) \g /dev/null
reset role;
select pg_temp.verificar((select string_agg(codigo || ':' || kg || ':' || estado, ',' order by codigo) from public.microlotes_acopio where boleta_id in (:'ba', :'bb', :'bc', :'bd'))
  = 'ML-003001-1:500.00:liberado,ML-003001-2:497.00:liberado,ML-003002-1:100.00:liberado,ML-003002-2:100.00:liberado,ML-003002-3:99.10:liberado,'
    'ML-003003-1:50.00:liberado,ML-003003-2:50.00:liberado,ML-003003-3:99.40:liberado,ML-003004-1:200.01:liberado',
  'microlotes de prueba armados y liberados');

-- 4 · Quién prepara: producción, gerencia o el administrador.
\set datosA '{"moneda":"USD","tipo_cambio":"6.96"}'
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'maria', :'ba'))
  like '42501 Las liquidaciones las preparan producción, gerencia o el administrador.%', 'almacén no prepara liquidaciones');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'maria', :'ba'))
  like '42501%', 'logística tampoco');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'maria', :'ba'))
  like '42501%', 'ni comercial');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'maria', :'ba'))
  like '42501%', 'ni tesorería');
reset role;

-- 5 · Sin precios ni calidad no se liquida (se dice por qué).
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba'))) as p0 \gset
select pg_temp.verificar(jsonb_array_length(:'p0'::jsonb -> 'lineas') = 0
  and :'p0'::jsonb -> 'bloqueos' ->> 0 = 'ML-003001-1: no hay precio de compra vigente para el calibre C1 al ' || to_char(current_date, 'DD/MM/YYYY') || '.',
  'sin precio vigente: no se liquida y dice qué falta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L, %L)))$$, :'maria', :'ba', :'bc'))
  = 'P0001 La boleta 3003 es de otro productor.', 'una liquidación es de un solo productor');
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', '[]'::jsonb))$$, :'maria'))
  = 'P0001 Elija al menos una boleta.', 'al menos una boleta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L), 'moneda', 'EUR'))$$, :'maria', :'ba'))
  = 'P0001 Elija la moneda de la liquidación (USD o BOB).', 'moneda USD o BOB');
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L), 'tipo_cambio', '0.5'))$$, :'maria', :'ba'))
  = 'P0001 El tipo de cambio va de 1 a 50 bolivianos por dólar.', 'tipo de cambio razonable');
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as p0 \gset
select pg_temp.verificar(:'p0'::jsonb -> 'bloqueos' ->> 0 = 'La boleta 3004 tiene 99,99 kg sin microlote (neto 300 kg): arme sus microlotes antes de liquidar.',
  'una boleta se liquida dividida en microlotes por todo su neto');
reset role;

-- 6 · Precios de compra (de prueba): gerencia o el administrador, con motivo, con vigencia.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', 1, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'c1'))
  like '42501 Los precios de compra los cambian gerencia o el administrador.%', 'producción no cambia precios');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', 1, 'vigente_desde', current_date))$$, :'c1'))
  like 'P0001 Escriba el motivo del precio%', 'el precio pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', 1, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'cs1'))
  = 'P0001 Elija un calibre del producto que se acopia.', 'solo calibres del producto que se acopia');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_precio_acopio(jsonb_build_object('moneda', 'USD', 'precio_kg', 1, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$)
  = 'P0001 Elija el calibre.', 'con calibres, el precio es de un calibre');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'EUR', 'precio_kg', 1, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'c1'))
  = 'P0001 Elija la moneda del precio (USD o BOB).', 'precio en USD o BOB');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', 0, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'c1'))
  = 'P0001 El precio va de más de 0 a 1.000 por kg.', 'precio mayor que 0');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', 1, 'vigente_desde', current_date, 'vigente_hasta', current_date - 1, 'motivo', 'Prueba 435'))$$, :'c1'))
  = 'P0001 La vigencia termina antes de empezar.', 'la vigencia no termina antes de empezar');
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c1', 'moneda', 'USD', 'precio_kg', '1.20', 'vigente_desde', current_date - 30, 'motivo', 'Precios de prueba 435')) as p_c1 \gset
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c2', 'moneda', 'USD', 'precio_kg', '1.05', 'vigente_desde', current_date - 30, 'motivo', 'Precios de prueba 435')) as p_c2 \gset
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c3', 'moneda', 'USD', 'precio_kg', '0.85', 'vigente_desde', current_date - 30, 'motivo', 'Precios de prueba 435')) as p_c3 \gset
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c4', 'moneda', 'USD', 'precio_kg', '0.55', 'vigente_desde', current_date - 30, 'motivo', 'Precios de prueba 435')) as p_c4 \gset
-- El Partido, en bolivianos (la liquidación en USD lo convierte con el tipo de cambio).
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'cp', 'moneda', 'BOB', 'precio_kg', '2.4', 'vigente_desde', current_date - 30, 'motivo', 'Precios de prueba 435')) as p_cp \gset
-- Precio nuevo de C1 desde mañana: cierra el anterior hoy.
select public.guardar_precio_acopio(jsonb_build_object('clase_id', :'c1', 'moneda', 'USD', 'precio_kg', '1.30', 'vigente_desde', current_date + 1, 'motivo', 'Sube el C1 desde mañana')) as p_c1b \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', '1.25', 'vigente_desde', current_date - 5, 'motivo', 'Se superpone'))$$, :'c1'))
  like '23P01 Ya hay un precio de ese calibre vigente del %', 'dos precios del mismo calibre no se superponen');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_precio_acopio(%L, current_date - 40, 'Antes de empezar')$$, :'p_c4'))
  like 'P0001 El precio empieza el %: no se cierra antes.', 'no se cierra antes de que empiece');
select public.cerrar_precio_acopio(:'p_c1b', current_date + 10, 'Vale solo diez días') \g /dev/null
select public.cerrar_precio_acopio(:'p_c1b', null, 'Sigue vigente sin fecha de cierre') \g /dev/null
reset role;
select pg_temp.verificar((select vigente_hasta = current_date and cerrado_por = :'ger' from public.acopio_precios where id = :'p_c1')
  and (select vigente_hasta is null and precio_kg = 1.30 from public.acopio_precios where id = :'p_c1b'),
  'el precio nuevo cierra el anterior el día antes de empezar');
select pg_temp.verificar((public.acopio_precio_vigente(:'mani', :'c1', current_date)).precio_kg = 1.20
  and (public.acopio_precio_vigente(:'mani', :'c1', current_date + 1)).precio_kg = 1.30
  and (public.acopio_precio_vigente(:'mani', :'c1', current_date + 400)).precio_kg = 1.30
  and (public.acopio_precio_vigente(:'mani', :'c1', current_date - 31)).id is null,
  'precio vigente por fecha: hoy 1,20; desde mañana 1,30; antes del primero, ninguno');
select pg_temp.verificar((select count(*) from public.acopio_liquidacion_cambios where tipo = 'precio') = 8
  and (select despues -> 'cierra' ->> 'id' = :'p_c1' and antes ->> 'precio_kg' = '1.2000' and motivo = 'Sube el C1 desde mañana'
       from public.acopio_liquidacion_cambios where referencia = :'p_c1b' and despues ? 'cierra' and despues -> 'cierra' <> 'null'),
  'cada precio y cada cierre quedan en la historia con motivo');

-- 7 · Con precios pero sin análisis: el descuento por daño mayor (prendido) necesita el dato.
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba'))) as p0 \gset
select pg_temp.verificar(:'p0'::jsonb -> 'bloqueos' ->> 0 = 'ML-003001-1: falta «dano_mayor» en su análisis de calidad (descuento por daño mayor).',
  'sin análisis de calidad no se liquida (falta el daño mayor)');
reset role;

-- 8 · Análisis de calidad (Parte B), por microlote.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.calidad(:'m1', '{"humedad":7,"dano_mayor":9,"dano_menor":2,"impurezas_criticas":0,"granos_onza":44}', pg_temp.al100(:'c1'));
select pg_temp.calidad(:'m2', '{"humedad":7,"dano_mayor":8,"dano_menor":6,"impurezas_criticas":0.5,"granos_onza":61}', pg_temp.al100(:'c2'));
select pg_temp.calidad(:'m3', '{"humedad":7,"dano_mayor":3,"dano_menor":0,"impurezas_criticas":1.5,"granos_onza":90}', pg_temp.al100(:'c3'));
select pg_temp.calidad(:'m4', '{"humedad":7,"dano_mayor":12,"dano_menor":1,"impurezas_criticas":0,"granos_onza":200}', pg_temp.al100(:'cp'));
select pg_temp.calidad(:'m5', '{"humedad":7,"dano_mayor":0,"dano_menor":0,"impurezas_criticas":0,"granos_onza":84}', pg_temp.al100(:'c4'));
select pg_temp.calidad(:'m6', '{"humedad":7,"dano_mayor":0,"dano_menor":0,"impurezas_criticas":0,"granos_onza":40}', pg_temp.al100(:'c1'));
select pg_temp.calidad(:'m7', '{"humedad":7,"dano_mayor":0,"dano_menor":0,"impurezas_criticas":0,"granos_onza":50}', pg_temp.al100(:'c2'));
select pg_temp.calidad(:'m8', '{"humedad":7,"dano_mayor":0,"dano_menor":5.5,"impurezas_criticas":2,"granos_onza":53}', pg_temp.al100(:'c2'));
select pg_temp.calidad(:'m9', '{"humedad":7,"dano_mayor":0,"dano_menor":0,"impurezas_criticas":0,"granos_onza":50}',
  jsonb_build_array(jsonb_build_object('clase_id', :'c1', 'pct', 10), jsonb_build_object('clase_id', :'c2', 'pct', 80),
    jsonb_build_object('clase_id', :'c3', 'pct', 6), jsonb_build_object('clase_id', :'c4', 'pct', 4)));
reset role;

-- 9 · Sin rubro de conteo configurado no se reclasifica (neutro): se paga el calibre declarado.
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba'))) as p0 \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'p0'::jsonb -> 'bloqueos') = 0
  and pg_temp.linea(:'p0', 'ML-003001-2') ->> 'reclasificacion' = 'sin_regla' and pg_temp.linea(:'p0', 'ML-003001-2') ->> 'clase_liquidada' = 'C2',
  'sin rubro de conteo: el C2 se paga como C2');

-- 10 · Reglas: gerencia o el administrador, con motivo.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"conteo_rubro":"granos_onza","motivo":"Prueba 435"}')$$)
  like '42501 Las reglas de la liquidación las cambian gerencia o el administrador.%', 'producción no cambia las reglas');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_calibre_liquidacion_acopio(%L, '{"limite_conteo":42,"motivo":"Prueba 435"}')$$, :'c1'))
  like '42501%', 'ni los límites de calibre');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_menor', '{"activo":true,"umbral":5,"monto_kg":0.05,"motivo":"Prueba 435"}')$$)
  like '42501%', 'ni los descuentos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"reclasificacion_tolerancia_pct":60,"motivo":"Prueba 435"}')$$)
  = 'P0001 La tolerancia de la reclasificación va de 0 a 50 %.', 'tolerancia de 0 a 50 %');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"conteo_rubro":"Granos por onza","motivo":"Prueba 435"}')$$)
  like 'P0001 El rubro del conteo es el código del rubro%', 'el rubro del conteo es un código del catálogo');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"reclasificacion_metodo":"azar","motivo":"Prueba 435"}')$$)
  like 'P0001 Elija cómo se reclasifica el calibre%', 'método conocido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"conteo_rubro":"granos_onza"}')$$)
  = 'P0001 Escriba el motivo del cambio (queda en la historia).', 'las reglas piden motivo');
select pg_temp.verificar(public.guardar_reglas_liquidacion_acopio('{"conteo_rubro":" granos_onza ","motivo":"Conteo de la muestra de 1 onza"}'),
  'gerencia pone el rubro del conteo');
select pg_temp.verificar(not public.guardar_reglas_liquidacion_acopio('{"conteo_rubro":"granos_onza","reclasificacion_tolerancia_pct":"5.00"}'), 'sin cambios no pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_calibre_liquidacion_acopio(%L, '{"limite_conteo":42,"motivo":"Prueba 435"}')$$, :'cs1'))
  = 'P0001 Elija un calibre del producto que se acopia.', 'límites solo de calibres del producto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_calibre_liquidacion_acopio(%L, '{"limite_conteo":0,"motivo":"Prueba 435"}')$$, :'c1'))
  = 'P0001 El límite de granos por onza va de más de 0 a 10.000.', 'límite mayor que 0');
-- Límites de prueba (granos por onza): C1 42, C2 50, C3 60, C4 80; Partido exento.
select public.guardar_calibre_liquidacion_acopio(:'c1', '{"limite_conteo":42,"motivo":"Límites de prueba 435"}') \g /dev/null
select public.guardar_calibre_liquidacion_acopio(:'c2', '{"limite_conteo":"50","motivo":"Límites de prueba 435"}') \g /dev/null
select public.guardar_calibre_liquidacion_acopio(:'c3', '{"limite_conteo":60,"motivo":"Límites de prueba 435"}') \g /dev/null
select public.guardar_calibre_liquidacion_acopio(:'c4', '{"limite_conteo":80,"motivo":"Límites de prueba 435"}') \g /dev/null
select public.guardar_calibre_liquidacion_acopio(:'cp', '{"exento":true,"motivo":"El partido no se verifica"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_menor', '{"activo":true,"motivo":"Prueba 435"}')$$)
  = 'P0001 Para aplicar el descuento por daño menor escriba el rubro, el umbral y el monto por kg.', 'un descuento prendido necesita umbral y monto');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('humedad', '{"activo":true,"motivo":"Prueba 435"}')$$)
  = 'P0001 El descuento no existe.', 'solo los tres descuentos previstos');
-- Descuentos de prueba: daño menor > 5 % → 0,05 USD/kg; impurezas críticas > 1 % → 0,30 Bs/kg.
select public.guardar_descuento_acopio('dano_menor', '{"activo":true,"umbral":"5","monto_kg":"0.05","moneda":"USD","motivo":"Descuento de prueba 435"}') \g /dev/null
select public.guardar_descuento_acopio('impurezas_criticas', '{"activo":"true","umbral":1,"monto_kg":"0.30","moneda":"BOB","motivo":"Descuento de prueba 435"}') \g /dev/null
reset role;
select pg_temp.verificar((select conteo_rubro = 'granos_onza' from public.acopio_configuracion)
  and (select count(*) from public.acopio_liquidacion_cambios where tipo = 'reglas') = 1
  and (select count(*) from public.acopio_liquidacion_cambios where tipo = 'calibre') = 5
  and (select count(*) from public.acopio_liquidacion_cambios where tipo = 'descuento') = 2
  and (select antes ->> 'activo' = 'false' and despues ->> 'umbral' = '1.000' and despues ->> 'moneda' = 'BOB' and usuario = :'ger'
       from public.acopio_liquidacion_cambios where referencia = 'impurezas_criticas'),
  'reglas, límites y descuentos guardados, cada uno en la historia con antes, después, motivo y quién');

-- 11 · Liquidación de María (boletas 3001 y 3002) en USD con 6,96 Bs/USD. Cuentas a mano (tolerancia 5 %):
--   ML-003001-1 C1 500 kg, conteo 44 ≤ 42 × 1,05 = 44,1 → conforme. Daño mayor 9 > 8 → −0,10.
--               500 × (1,20 − 0,10) = 550,00 (antes de descuentos 600,00).
--   ML-003001-2 C2 497 kg, conteo 61 > 50 × 1,05 = 52,5 → baja a C3 (61 ≤ 60 × 1,05 = 63): 0,85. Daño mayor 8 no supera 8;
--               daño menor 6 > 5 → −0,05; impurezas críticas 0,5 no superan 1. 497 × 0,80 = 397,60 (bruto 422,45).
--   ML-003002-1 C3 100 kg, conteo 90 > 80 × 1,05 = 84 (ni el C4 lo acomoda) → se paga C4 («4*»): 0,55. Impurezas
--               críticas 1,5 > 1 → −0,30 Bs/kg = −30 Bs = −4,310344… USD. 55 − 4,310344… = 50,689… → 50,69 (bruto 55,00).
--   ML-003002-2 Partido 100 kg, exento: 2,40 Bs/kg = 240 Bs = 34,4827… USD; daño mayor 12 > 8 → −10 USD.
--               24,4827… → 24,48 (bruto 34,48).
--   ML-003002-3 C4 99,1 kg, conteo 84 = 80 × 1,05 → conforme (justo en el límite). 99,1 × 0,55 = 54,505 → 54,51.
--   Total 550,00 + 397,60 + 50,69 + 24,48 + 54,51 = 1.077,28 USD; 1.296,1 kg; × 6,96 = 7.497,8688 → 7.497,87 Bs.
\set datosM '{"moneda":"USD","tipo_cambio":"6.96","tipo_cambio_motivo":"Tipo de cambio de prueba 435"}'
select gen_random_uuid() as l1 \gset
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bb', :'ba'))) as pm \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'pm'::jsonb -> 'bloqueos') = 0 and jsonb_array_length(:'pm'::jsonb -> 'lineas') = 5
  and (:'pm'::jsonb ->> 'total')::numeric = 1077.28 and (:'pm'::jsonb ->> 'total_kg')::numeric = 1296.1
  and (:'pm'::jsonb ->> 'total_otra_moneda')::numeric = 7497.87 and :'pm'::jsonb ->> 'tipo_cambio_fuente' = 'manual',
  'vista previa: 1.077,28 USD por 1.296,1 kg (7.497,87 Bs)');
select pg_temp.verificar((select string_agg(x ->> 'codigo' || ' ' || (x ->> 'reclasificacion') || ' ' || (x ->> 'clase_liquidada') || ' ' || (x ->> 'importe_bruto') || ' ' || (x ->> 'importe'), ' | ' order by n)
  from jsonb_array_elements(:'pm'::jsonb -> 'lineas') with ordinality as t(x, n))
  = 'ML-003001-1 conforme C1 600.00 550.00 | ML-003001-2 reclasificado C3 422.45 397.60 | ML-003002-1 fuera_escala C4 55.00 50.69 | '
    'ML-003002-2 exento PARTIDO 34.48 24.48 | ML-003002-3 conforme C4 54.51 54.51',
  'cada línea: calibre liquidado, importe antes de descuentos y final, redondeados una vez por línea (en orden de boleta)');
select pg_temp.verificar(pg_temp.linea(:'pm', 'ML-003001-2') -> 'regla_calibre' @> '{"metodo":"conteo","conteo":61,"limite":50,"limite_tolerancia":52.5,"limite_liquidado":60}'
  and (select string_agg(d ->> 'regla' || ':' || (d ->> 'aplica'), ',') from jsonb_array_elements(pg_temp.linea(:'pm', 'ML-003001-2') -> 'descuentos') d)
    = 'dano_mayor:false,dano_menor:true,impurezas_criticas:false'
  and pg_temp.linea(:'pm', 'ML-003001-2') -> 'calidad' ->> 'origen' = 'microlote'
  and pg_temp.linea(:'pm', 'ML-003001-2') -> 'tramos' -> 0 ->> 'precio_id' = :'p_c3',
  'el cálculo guarda la regla de calibre, cada descuento (aplicado o no), la calidad usada y el precio');

select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('id', :'l1', 'proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba', :'bb'),
  'observaciones', ' Campaña de prueba ')) as r1 \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'numero')::int = 1 and (:'r1'::jsonb ->> 'total')::numeric = 1077.28, 'liquidación 1 preparada');
select pg_temp.verificar((select estado = 'borrador' and moneda = 'USD' and tipo_cambio = 6.96 and tipo_cambio_fuente = 'manual' and total = 1077.28
  and tipo_cambio_motivo = 'Tipo de cambio de prueba 435' and tipo_cambio_oficial = 6.96 and tipo_cambio_oficial_fecha = current_date
  and tipo_cambio_fecha is null and tipo_cambio_aviso is null
  and total_kg = 1296.1 and total_otra_moneda = 7497.87 and preparado_por = :'pro' and calculado_por = :'pro' and observaciones = 'Campaña de prueba'
  and reglas ->> 'conteo_rubro' = 'granos_onza' and jsonb_array_length(reglas -> 'calibres') = 5 and fecha = current_date
  from public.liquidaciones_acopio where id = :'l1'), 'borrador con totales, tipo de cambio, reglas del momento y quién la preparó');
select pg_temp.verificar((select string_agg(orden || ':' || reclasificacion || ':' || importe, ',' order by orden) from public.lineas_liquidacion_acopio where liquidacion_id = :'l1')
  = '1:conforme:550.00,2:reclasificado:397.60,3:fuera_escala:50.69,4:exento:24.48,5:conforme:54.51'
  and (select sum(importe) from public.lineas_liquidacion_acopio where liquidacion_id = :'l1') = 1077.28
  and (select precio_ids = array[:'p_c1']::uuid[] and clase_declarada = 'C1' and kg = 500 from public.lineas_liquidacion_acopio where liquidacion_id = :'l1' and orden = 1),
  'el total es la suma de las líneas redondeadas');
select pg_temp.verificar((select siguiente_liquidacion from public.acopio_configuracion) = 2, 'la numeración avanza');
-- Enviada dos veces (doble toque): no se duplica.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('id', :'l1', 'proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba', :'bb'),
  'observaciones', 'Campaña de prueba')) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L), 'tipo_cambio', 7, 'tipo_cambio_motivo', 'Prueba 435'))$$, :'maria', :'ba'))
  = 'P0001 No se puede liquidar: ML-003001-1 ya está en la liquidación 1 (borrador). · ML-003001-2 ya está en la liquidación 1 (borrador).',
  'un microlote está en una sola liquidación');
reset role;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio where proveedor_id = :'maria') = 1
  and (select string_agg(evento, ',' order by id) from public.liquidaciones_acopio_eventos where liquidacion_id = :'l1') = 'preparada,recalculada',
  'reenviada: se recalcula la misma, no se duplica');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_microlote_acopio(%L, 'Prueba de anulación')$$, :'m1'))
  = 'P0001 El microlote está en la liquidación 1: anule primero la liquidación.', 'un microlote en una liquidación no se anula');
reset role;

-- 12 · Flujo: enviar, aprobar (otra persona de gerencia), devolver, recalcular.
select pg_temp.como(:'pro');
set role authenticated;
select public.enviar_liquidacion_acopio(:'l1') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_liquidacion_acopio(%L)$$, :'l1'))
  like 'P0001 Solo se envía a revisión una liquidación en borrador (esta está en revision).', 'no se envía dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l1'))
  like '42501 Las liquidaciones las aprueban gerencia o el administrador.%', 'producción no aprueba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('id', %L, 'proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'l1', :'maria', :'ba'))
  = 'P0001 La liquidación 1 está en revision: solo se recalcula en borrador.', 'en revisión no se recalcula');
reset role;
-- Una regla cambia después de calcularla: al aprobar se vuelve a calcular y se pide recalcular.
-- (Daño menor a 0,06: ML-003001-2 = 497 × 0,79 = 392,63; total 1.072,31.)
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_descuento_acopio('dano_menor', '{"monto_kg":"0.06","motivo":"Prueba de cambio 435"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l1'))
  = 'P0001 Desde que se calculó la liquidación 1 cambiaron precios, reglas, calidad o microlotes (total guardado 1077,28, ahora 1072,31 USD): vuelva a calcularla en borrador.',
  'si algo cambió desde el cálculo, no se aprueba: se recalcula');
select pg_temp.verificar(pg_temp.error_de(format($$select public.devolver_liquidacion_acopio(%L, 'no')$$, :'l1'))
  like 'P0001 Escriba el motivo para devolverla a borrador%', 'devolver pide motivo');
select public.devolver_liquidacion_acopio(:'l1', 'Cambió el descuento por daño menor') \g /dev/null
select public.guardar_descuento_acopio('dano_menor', '{"monto_kg":"0.05","motivo":"Vuelve el descuento de prueba"}') \g /dev/null
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('id', :'l1', 'proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba', :'bb'),
  'observaciones', 'Campaña de prueba')) \g /dev/null
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select public.enviar_liquidacion_acopio(:'l1') \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l1'))
  like '42501 Quien preparó, recalculó o envió a revisión la liquidación no la aprueba%', 'quien recalculó no aprueba (separación de funciones)');
reset role;
select pg_temp.como(:'ge2');
set role authenticated;
select public.aprobar_liquidacion_acopio(:'l1') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'aprobada' and aprobado_por = :'ge2' and preparado_por = :'pro' and calculado_por = :'ger' and enviado_por = :'pro'
  and total = 1077.28 from public.liquidaciones_acopio where id = :'l1'), 'otra persona de gerencia aprueba: 1.077,28 USD');
select pg_temp.verificar((select string_agg(evento || ':' || estado || coalesce(':' || motivo, ''), ',' order by id) from public.liquidaciones_acopio_eventos where liquidacion_id = :'l1')
  = 'preparada:borrador,recalculada:borrador,enviada:en_revision,devuelta:borrador:Cambió el descuento por daño menor,recalculada:borrador,enviada:en_revision,aprobada:aprobada',
  'la historia de la liquidación');
select pg_temp.verificar((select detalle ->> 'sin_separacion' = 'false' and detalle ->> 'reglas_actualizadas' = 'false'
    and (select string_agg(c ->> 'tipo' || ':' || (c ->> 'referencia'), ',' order by (c ->> 'id')::bigint) from jsonb_array_elements(detalle -> 'cambios_desde_preparacion') c)
        = 'descuento:dano_menor,descuento:dano_menor'
  from public.liquidaciones_acopio_eventos where liquidacion_id = :'l1' and evento = 'aprobada'),
  'la aprobación guarda que hubo separación de funciones y los cambios de reglas hechos desde que se preparó');

-- 13 · Aprobada: congelada.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_descuento_acopio('dano_mayor', '{"umbral":10,"motivo":"Cambio después de aprobar"}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('id', %L, 'proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'l1', :'maria', :'ba'))
  = 'P0001 La liquidación 1 está aprobada: solo se recalcula en borrador.', 'una aprobada no se recalcula');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_precio_acopio(%L, current_date - 1, 'Cierre hacia atrás')$$, :'p_c3'))
  = 'P0001 El precio ya se usó en liquidaciones aprobadas hasta el ' || to_char(current_date, 'DD/MM/YYYY') || ': no se cierra antes.',
  'un precio usado en una aprobada no se cierra antes de esa fecha');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_acopio(jsonb_build_object('clase_id', %L, 'moneda', 'USD', 'precio_kg', '0.9', 'vigente_desde', current_date, 'motivo', 'Cambio hoy'))$$, :'c3'))
  = 'P0001 El precio anterior ya se usó en liquidaciones aprobadas hasta el ' || to_char(current_date, 'DD/MM/YYYY') || ': el precio nuevo vale desde el ' || to_char(current_date + 1, 'DD/MM/YYYY') || '.',
  'ni se reemplaza desde una fecha ya liquidada');
reset role;
select pg_temp.verificar((select total = 1077.28 from public.liquidaciones_acopio where id = :'l1')
  and (select importe = 550.00 and calculo -> 'descuentos' -> 0 ->> 'umbral' = '8.000' from public.lineas_liquidacion_acopio where liquidacion_id = :'l1' and orden = 1),
  'cambiar una regla no toca lo aprobado (precio, regla y calidad quedan en cada línea)');

-- 14 · Anular una aprobada: gerencia o el administrador, con motivo. Sus microlotes quedan libres.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Error de pesada')$$, :'l1'))
  like '42501 Una liquidación aprobada la anulan gerencia o el administrador.%', 'producción no anula una aprobada');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Error de pesada')$$, :'l1')) like '42501%', 'logística no anula');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, '')$$, :'l1'))
  like 'P0001 Escriba el motivo de la anulación%', 'anular pide motivo');
select public.anular_liquidacion_acopio(:'l1', 'Se rehace con otra pesada') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Otra vez anulada')$$, :'l1'))
  = 'P0001 La liquidación ya está anulada.', 'no se anula dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l1'))
  like 'P0001 Solo se aprueba una liquidación en revisión (esta está anulada).', 'una anulada no se aprueba');
reset role;
select pg_temp.verificar((select estado = 'anulada' and estado_al_anular = 'aprobada' and anulada_por = :'ger' and anulada_motivo = 'Se rehace con otra pesada'
  and total = 1077.28 from public.liquidaciones_acopio where id = :'l1')
  and not exists (select 1 from public.lineas_liquidacion_acopio where liquidacion_id = :'l1' and activa),
  'anulada: queda en la historia con su total; sus líneas ya no cuentan');
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba'))) as p0 \gset
reset role;
select pg_temp.verificar(jsonb_array_length(:'p0'::jsonb -> 'bloqueos') = 0 and jsonb_array_length(:'p0'::jsonb -> 'lineas') = 2,
  'los microlotes de una anulada se liquidan otra vez');

-- 15 · Rosa: retenido, rechazado y pendiente de laboratorio.
select pg_temp.como(:'alm');
set role authenticated;
select public.retener_microlote_acopio(:'m7', 'Sospecha de hongos') \g /dev/null
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'m7', 'ppb', 15, 'metodo', 'HPLC')) \g /dev/null
select public.retener_microlote_acopio(:'m8', 'Otra muestra al laboratorio') \g /dev/null
reset role;
select pg_temp.verificar((select string_agg(codigo || ':' || estado, ',' order by codigo) from public.microlotes_acopio where boleta_id = :'bc')
  = 'ML-003003-1:liberado,ML-003003-2:retenido,ML-003003-3:pendiente_laboratorio', 'uno liberado, uno retenido (15 > 10 ppb) y uno pendiente');
select pg_temp.como(:'adm');
set role authenticated;
select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'bc'), 'moneda', 'BOB')) as p0 \gset
select pg_temp.verificar(:'p0'::jsonb -> 'bloqueos' = '["ML-003003-2 está retenido por aflatoxina: espera la decisión de gerencia.", "ML-003003-3 espera su resultado de laboratorio."]',
  'retenido y pendiente de laboratorio no se liquidan');
select public.decidir_microlote_acopio(:'m7', 'rechazar', 'Aflatoxina fuera de límite') \g /dev/null
select public.guardar_reglas_liquidacion_acopio('{"pendiente_bloquea":false,"motivo":"Se paga sin esperar el laboratorio"}') \g /dev/null
-- Rosa en bolivianos, con el tipo de cambio del día (6,96):
--   ML-003003-1 C1 50 kg, conteo 40 → conforme: 50 × 1,20 = 60 USD × 6,96 = 417,60 Bs.
--   ML-003003-2 rechazado: 0 (no se paga; sus kg no cuentan).
--   ML-003003-3 C2 99,4 kg, conteo 53 > 52,5 → C3 (0,85); daño menor 5,5 > 5 → −0,05 USD; impurezas críticas 2 > 1 →
--               −0,30 Bs. 99,4 × 0,80 = 79,52 USD × 6,96 = 553,4592 Bs − 29,82 Bs = 523,6392 → 523,64 (bruto 588,05).
--   Total 941,24 Bs; 149,4 kg; ÷ 6,96 = 135,2356… → 135,24 USD.
select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'rosa', 'boletas', jsonb_build_array(:'bc'), 'moneda', 'BOB')) ->> 'id' as l2 \gset
reset role;
select pg_temp.verificar((select numero = 2 and moneda = 'BOB' and tipo_cambio = 6.96 and tipo_cambio_fuente = 'tipos_cambio' and total = 941.24
  and tipo_cambio_fecha = current_date and tipo_cambio_motivo is null and tipo_cambio_aviso is null
  and total_kg = 149.4 and total_otra_moneda = 135.24 from public.liquidaciones_acopio where id = :'l2'),
  'liquidación 2 en bolivianos: 941,24 Bs por 149,4 kg (135,24 USD), con el tipo de cambio del día');
select pg_temp.verificar((select string_agg(estado_microlote || ':' || reclasificacion || ':' || importe_bruto || ':' || importe, ',' order by orden)
  from public.lineas_liquidacion_acopio where liquidacion_id = :'l2') = 'liberado:conforme:417.60:417.60,rechazado:rechazado:0.00:0.00,pendiente_laboratorio:reclasificado:588.05:523.64'
  and (select calculo -> 'notas' ->> 0 like 'Pendiente de laboratorio%' from public.lineas_liquidacion_acopio where liquidacion_id = :'l2' and orden = 3),
  'el rechazado sale en 0 y el pendiente se liquida con nota (la configuración lo permite)');
-- El administrador puede aprobar lo que él mismo preparó.
select pg_temp.como(:'adm');
set role authenticated;
select public.enviar_liquidacion_acopio(:'l2') \g /dev/null
select public.aprobar_liquidacion_acopio(:'l2') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'aprobada' and preparado_por = :'adm' and aprobado_por = :'adm' from public.liquidaciones_acopio where id = :'l2'),
  'el administrador aprueba aunque la haya preparado');
select pg_temp.verificar((select detalle ->> 'sin_separacion' = 'true' from public.liquidaciones_acopio_eventos where liquidacion_id = :'l2' and evento = 'aprobada'),
  'y su aprobación queda marcada sin separación de funciones');

-- 16 · Reclasificación por distribución de la muestra (otro método configurable).
select pg_temp.como(:'alm');
set role authenticated;
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'bd', 'partes', jsonb_build_array(jsonb_build_object('id', :'m10', 'clase_id', :'c3')))) \g /dev/null
select pg_temp.calidad(:'m10', '{"humedad":7,"dano_mayor":0,"dano_menor":0,"impurezas_criticas":0,"granos_onza":55}', pg_temp.al100(:'c3'));
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_reglas_liquidacion_acopio('{"reclasificacion_metodo":"distribucion","motivo":"Prueba por distribución"}') \g /dev/null
-- ML-003004-1 C2 200,01 kg; muestra C1 10 %, C2 80 %, C3 6 %, C4 4 %: el C2 es 80 % < 95 % → se reparte.
--   C1 20,001 → 20,00 kg (mejor que el declarado: se paga como C2); C2 160,008 → 160,01; C3 12,0006 → 12,00; C4 lo que queda 8,00.
--   C2 180,01 × 1,05 = 189,0105; C3 12 × 0,85 = 10,20; C4 8 × 0,55 = 4,40 → 203,6105 → 203,61.
-- ML-003004-2 C3 99,99 kg al 100 %: 99,99 × 0,85 = 84,9915 → 84,99. Total 288,60.
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as pd \gset
-- Un calibre peor sin límite cargado no se sabe si es mejor o peor: se paga como el declarado (nunca hacia arriba).
--   Sin el límite del C4: C2 188,01 × 1,05 = 197,4105; C3 12 × 0,85 = 10,20 → 207,6105 → 207,61.
select public.guardar_calibre_liquidacion_acopio(:'c4', '{"limite_conteo":"","motivo":"Prueba sin límite del C4"}') \g /dev/null
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as pd2 \gset
select public.guardar_calibre_liquidacion_acopio(:'c4', '{"limite_conteo":80,"motivo":"Vuelve el límite del C4"}') \g /dev/null
select public.guardar_reglas_liquidacion_acopio('{"reclasificacion_metodo":"ninguno","motivo":"Prueba sin reclasificar"}') \g /dev/null
-- Sin reclasificar: 200,01 × 1,05 = 210,0105 → 210,01; total 295,00.
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as pn \gset
select public.guardar_reglas_liquidacion_acopio('{"reclasificacion_metodo":"conteo","motivo":"Vuelve el conteo"}') \g /dev/null
reset role;
select pg_temp.verificar((:'pd'::jsonb ->> 'total')::numeric = 288.60
  and pg_temp.linea(:'pd', 'ML-003004-1') ->> 'reclasificacion' = 'reparto' and pg_temp.linea(:'pd', 'ML-003004-1') ->> 'importe' = '203.61'
  and pg_temp.linea(:'pd', 'ML-003004-1') ->> 'clase_liquidada' = 'C2 + C3 + C4'
  and (select string_agg(t ->> 'codigo' || ':' || (t ->> 'kg'), ',') from jsonb_array_elements(pg_temp.linea(:'pd', 'ML-003004-1') -> 'tramos') t) = 'C2:180.01,C3:12.00,C4:8.00'
  and pg_temp.linea(:'pd', 'ML-003004-2') ->> 'reclasificacion' = 'conforme' and pg_temp.linea(:'pd', 'ML-003004-2') ->> 'importe' = '84.99',
  'por distribución: se reparte por calibre, nunca hacia arriba; 288,60 USD');
select pg_temp.verificar(pg_temp.linea(:'pd2', 'ML-003004-1') ->> 'importe' = '207.61'
  and (select string_agg(t ->> 'codigo' || ':' || (t ->> 'kg'), ',') from jsonb_array_elements(pg_temp.linea(:'pd2', 'ML-003004-1') -> 'tramos') t) = 'C2:188.01,C3:12.00',
  'por distribución, la parte de un calibre no exento sin límite se paga como el declarado');
select pg_temp.verificar((:'pn'::jsonb ->> 'total')::numeric = 295.00 and pg_temp.linea(:'pn', 'ML-003004-1') ->> 'reclasificacion' = 'sin_regla',
  'sin reclasificar: se paga el calibre declarado');

-- 17 · En borrador, quien prepara también anula. La numeración no se reutiliza.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) ->> 'id' as l3 \gset
select public.anular_liquidacion_acopio(:'l3', 'Faltaba otra boleta') \g /dev/null
reset role;
select pg_temp.verificar((select numero = 3 and estado = 'anulada' and estado_al_anular = 'borrador' from public.liquidaciones_acopio where id = :'l3')
  and (select siguiente_liquidacion from public.acopio_configuracion) = 4, 'la anulada en borrador conserva su número');

-- 17b · Tipo de cambio: uno escrito a mano pide motivo y guarda el oficial al lado (aunque sea igual al del día); el de
-- la tabla guarda su fecha y avisa si es viejo (más de tipo_cambio_max_dias días, 7 por omisión).
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L), 'tipo_cambio', '6.96'))$$, :'maria', :'bd'))
  = 'P0001 Escriba por qué se usa un tipo de cambio escrito a mano (al menos 5 letras), por ejemplo «Tipo de cambio pactado con el productor».',
  'un tipo de cambio escrito a mano pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L), 'tipo_cambio_fuente', 'manual', 'tipo_cambio_motivo', 'Prueba 435'))$$, :'maria', :'bd'))
  = 'P0001 Escriba el tipo de cambio de esta liquidación (bolivianos por dólar).', 'manual sin número: se pide el número');
select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'), 'tipo_cambio_fuente', 'tipos_cambio', 'tipo_cambio', '7.5')) as ptc \gset
select pg_temp.verificar((:'ptc'::jsonb ->> 'tipo_cambio')::numeric = 6.96 and :'ptc'::jsonb ->> 'tipo_cambio_fuente' = 'tipos_cambio'
  and (:'ptc'::jsonb ->> 'tipo_cambio_fecha')::date = current_date and :'ptc'::jsonb -> 'tipo_cambio_aviso' = 'null',
  'con la fuente «del día» vale el de la tabla (con su fecha), aunque llegue un número escrito');
select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'), 'tipo_cambio_fuente', 'manual', 'tipo_cambio', '6.96')) as ptc \gset
select pg_temp.verificar(:'ptc'::jsonb ->> 'tipo_cambio_fuente' = 'manual' and (:'ptc'::jsonb ->> 'tipo_cambio_oficial')::numeric = 6.96,
  'uno escrito a mano igual al del día sigue siendo manual (con el oficial al lado)');
reset role;
begin;
-- Un tipo de cambio de hace 10 días: aviso con 7 días; sin aviso si gerencia sube el máximo a 15 (se deshace al final).
delete from public.tipos_cambio where fecha > current_date - 10;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 10, 6.95) on conflict (fecha) do update set bs_por_usd = excluded.bs_por_usd;
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as ptc \gset
reset role;
select pg_temp.verificar((:'ptc'::jsonb ->> 'tipo_cambio')::numeric = 6.95
  and :'ptc'::jsonb ->> 'tipo_cambio_aviso' = 'El tipo de cambio cargado es del ' || to_char(current_date - 10, 'DD/MM/YYYY') || ' (10 días antes de la liquidación; más de 7 sin actualizar).',
  'un tipo de cambio de la tabla con más de 7 días lleva aviso');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"tipo_cambio_max_dias":0,"motivo":"Prueba 435"}')$$)
  = 'P0001 Los días que puede tener el tipo de cambio sin aviso van de 1 a 90.', 'el máximo de días va de 1 a 90');
select public.guardar_reglas_liquidacion_acopio('{"tipo_cambio_max_dias":15,"motivo":"Se actualiza cada quincena"}') \g /dev/null
select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) as ptc \gset
reset role;
select pg_temp.verificar(:'ptc'::jsonb -> 'tipo_cambio_aviso' = 'null', 'con un máximo de 15 días, sin aviso');
rollback;

-- 17c · Precio pactado de una boleta: gerencia o el administrador, con motivo; vale solo para lo que se paga al calibre
-- declarado (una línea reclasificada se paga con la tabla de precios).
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_pactado_acopio(%L, '{"precio_kg":1.5,"moneda":"USD","motivo":"Prueba 435"}')$$, :'ba'))
  like '42501 El precio pactado de una boleta lo ponen gerencia o el administrador.%', 'producción no pone precio pactado');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_pactado_acopio(%L, '{"precio_kg":1.5,"moneda":"USD"}')$$, :'ba'))
  like 'P0001 Escriba el motivo del precio pactado%', 'el precio pactado pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_pactado_acopio(%L, '{"precio_kg":1.5,"moneda":"EUR","motivo":"Prueba 435"}')$$, :'ba'))
  = 'P0001 Elija la moneda del precio pactado (USD o BOB).', 'en USD o BOB');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_precio_pactado_acopio(%L, '{"precio_kg":1.5,"moneda":"USD","motivo":"Prueba 435"}')$$, :'bc'))
  = 'P0001 La boleta 3003 está en la liquidación aprobada 2: su precio pactado ya no cambia (se anula la liquidación y se rehace).',
  'una boleta ya liquidada y aprobada no cambia su precio pactado');
select pg_temp.verificar(public.guardar_precio_pactado_acopio(:'ba', '{"precio_kg":"1.50","moneda":"USD","motivo":"Precio acordado con María"}'), 'gerencia pacta 1,50 USD/kg');
select pg_temp.verificar(not public.guardar_precio_pactado_acopio(:'ba', '{"precio_kg":1.5,"moneda":"USD"}'), 'sin cambios no pide motivo');
-- ML-003001-1 C1 conforme, sin descuentos: 500 × 1,50 = 750,00. ML-003001-2 baja a C3: tabla, 397,60. Total 1.147,60.
select public.previsualizar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'ba'))) as ppa \gset
select pg_temp.verificar(public.guardar_precio_pactado_acopio(:'ba', '{"precio_kg":"","motivo":"Se paga con la tabla de precios"}'), 'gerencia quita el precio pactado');
reset role;
select pg_temp.verificar((:'ppa'::jsonb ->> 'total')::numeric = 1147.60
  and (pg_temp.linea(:'ppa', 'ML-003001-1') ->> 'importe')::numeric = 750.00
  and pg_temp.linea(:'ppa', 'ML-003001-1') -> 'tramos' -> 0 @> '{"pactado":true,"precio_kg":1.5,"moneda":"USD","precio_id":null}'
  and pg_temp.linea(:'ppa', 'ML-003001-1') -> 'precio_ids' = '[]'
  and pg_temp.linea(:'ppa', 'ML-003001-1') -> 'notas' ->> 0 = 'Precio pactado de la boleta: 1,5 USD/kg.'
  and (pg_temp.linea(:'ppa', 'ML-003001-2') ->> 'importe')::numeric = 397.60 and pg_temp.linea(:'ppa', 'ML-003001-2') -> 'tramos' -> 0 ->> 'precio_id' = :'p_c3'
  and pg_temp.linea(:'ppa', 'ML-003001-2') -> 'notas' ->> 0 = 'La boleta tiene precio pactado, pero este microlote se reclasificó: se paga con la tabla de precios.',
  'el precio pactado se paga en la línea conforme; la reclasificada se paga con la tabla');
select pg_temp.verificar((select count(*) from public.acopio_precios_pactados) = 0
  and (select string_agg(coalesce((despues ->> 'precio_kg')::numeric::float8::text, '-'), ',' order by id) from public.acopio_liquidacion_cambios where tipo = 'precio_pactado') = '1.5,-',
  'el precio pactado y su retiro quedan en la historia');

-- 17d · Separación de funciones y avisos: liquidación 4 (boleta 3004, método por conteo).
--   ML-003004-1 C2 200,01 kg, conteo 50 → conforme: 210,0105 → 210,01. ML-003004-2 C3 99,99 kg: 84,99. Total 295,00.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) ->> 'id' as l4 \gset
reset role;
select pg_temp.como(:'ge2');
set role authenticated;
select public.enviar_liquidacion_acopio(:'l4') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l4'))
  like '42501 Quien preparó, recalculó o envió a revisión la liquidación no la aprueba%', 'quien la envió a revisión no la aprueba');
reset role;
-- En revisión, gerencia rechaza un microlote: el laboratorio no se bloquea, la liquidación queda con un aviso.
select pg_temp.como(:'ger');
set role authenticated;
select public.decidir_microlote_acopio(:'m10', 'rechazar', 'Hongos visibles en la pila') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l4'))
  = 'P0001 La liquidación 4 tiene avisos sin resolver (Microlote ML-003004-2 cambió a rechazado después de enviar a revisión.): devuélvala a borrador y recalcúlela, o gerencia resuelve el aviso con motivo.',
  'con un aviso sin resolver no se aprueba');
reset role;
select pg_temp.verificar((select estado = 'rechazado' from public.microlotes_acopio where id = :'m10')
  and (select count(*) = 1 and bool_and(estado_liquidacion = 'en_revision' and estado_liquidado = 'liberado' and estado_nuevo = 'rechazado' and resuelta_en is null)
       from public.liquidaciones_acopio_alertas where liquidacion_id = :'l4')
  and exists (select 1 from public.liquidaciones_acopio_eventos where liquidacion_id = :'l4' and evento = 'alerta'
              and motivo = 'Microlote ML-003004-2 cambió a rechazado después de enviar a revisión.'),
  'el rechazo se registró y la liquidación tiene su aviso (y en la historia)');
-- Se devuelve y se recalcula (el aviso queda resuelto): ML-003004-2 rechazado sale en 0. Total 210,01.
select pg_temp.como(:'pro');
set role authenticated;
select public.devolver_liquidacion_acopio(:'l4', 'Rechazaron un microlote') \g /dev/null
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('id', :'l4', 'proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bd'))) \g /dev/null
select public.enviar_liquidacion_acopio(:'l4') \g /dev/null
reset role;
select pg_temp.verificar((select total = 210.01 from public.liquidaciones_acopio where id = :'l4')
  and not exists (select 1 from public.liquidaciones_acopio_alertas where liquidacion_id = :'l4' and resuelta_en is null)
  and (select resuelta_motivo like 'Recalculada en borrador%' from public.liquidaciones_acopio_alertas where liquidacion_id = :'l4'),
  'recalculada en borrador: el aviso queda resuelto y el rechazado sale en 0');
-- Bloqueos al aprobar (prueba secuencial: la concurrencia la garantiza el choque de bloqueos). Dentro de la misma
-- transacción, después de aprobar, la sesión tiene SHARE sobre acopio_precios (choca con el SHARE ROW EXCLUSIVE de
-- guardar_precio_acopio y cerrar_precio_acopio, que esperan a que la aprobación termine y entonces ven el precio ya
-- usado), sobre los precios pactados y sobre los límites de calibre. Las filas de configuración, descuentos, boletas
-- y microlotes van FOR SHARE (no se ven en pg_locks: viven en la fila).
begin;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_liquidacion_acopio(:'l4') \g /dev/null
reset role;
select pg_temp.verificar((select count(*) from pg_locks where pid = pg_backend_pid() and granted and mode = 'ShareLock' and locktype = 'relation'
    and relation in ('public.acopio_precios'::regclass, 'public.acopio_precios_pactados'::regclass, 'public.acopio_calibres_liquidacion'::regclass,
                     'public.acopio_descuentos_pactados'::regclass)) = 4,
  'aprobar bloquea precios, precios pactados, descuentos pactados y límites de calibre mientras recalcula');
commit;
select pg_temp.verificar((select estado = 'aprobada' and aprobado_por = :'ger' and enviado_por = :'pro' from public.liquidaciones_acopio where id = :'l4')
  and (select detalle ->> 'sin_separacion' = 'false' from public.liquidaciones_acopio_eventos where liquidacion_id = :'l4' and evento = 'aprobada'),
  'otra persona de gerencia la aprueba');
-- Después de aprobar: gerencia rechaza el otro microlote (se puede) y queda el aviso «… después de aprobar».
select pg_temp.como(:'ge2');
set role authenticated;
select public.decidir_microlote_acopio(:'m9', 'rechazar', 'Aflatoxina en la contramuestra') \g /dev/null
reset role;
select pg_temp.verificar((select estado = 'aprobada' and total = 210.01 from public.liquidaciones_acopio where id = :'l4')
  and (select texto = 'Microlote ML-003004-1 cambió a rechazado después de aprobar.' and estado_liquidacion = 'aprobada'
       from public.liquidaciones_acopio_alertas where liquidacion_id = :'l4' and resuelta_en is null),
  'aprobada: el rechazo posterior no la cambia, pero queda el aviso');
select id as alerta from public.liquidaciones_acopio_alertas where liquidacion_id = :'l4' and resuelta_en is null \gset
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.resolver_alerta_liquidacion_acopio(%s, 'Prueba 435')$$, :'alerta'))
  like '42501 Los avisos de una liquidación los resuelven gerencia o el administrador.%', 'producción no resuelve avisos');
reset role;
select pg_temp.como(:'ge2');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.resolver_alerta_liquidacion_acopio(%s, '')$$, :'alerta'))
  like 'P0001 Escriba cómo se resolvió el aviso%', 'resolver pide motivo');
select public.resolver_alerta_liquidacion_acopio(:'alerta', 'Se descuenta en la próxima liquidación') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.resolver_alerta_liquidacion_acopio(%s, 'Otra vez')$$, :'alerta'))
  = 'P0001 El aviso ya está resuelto.', 'no se resuelve dos veces');
reset role;
select pg_temp.verificar((select resuelta_por = :'ge2' and resuelta_motivo = 'Se descuenta en la próxima liquidación' from public.liquidaciones_acopio_alertas where id = :'alerta')
  and exists (select 1 from public.liquidaciones_acopio_eventos where liquidacion_id = :'l4' and evento = 'alerta_resuelta' and estado = 'aprobada'),
  'aviso resuelto con motivo, en la historia');

-- 17e · Un resultado de laboratorio tardío en una liquidación aprobada (Rosa, liquidación 2): no se bloquea, avisa.
select pg_temp.como(:'alm');
set role authenticated;
-- ML-003003-3 se liquidó pendiente de laboratorio: su resultado (5 ppb ≤ 10) lo libera.
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'m8', 'ppb', 5, 'metodo', 'HPLC')) \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
-- ML-003003-1 (liberado, sin destino): el cambio de destino no cambia su estado (sin aviso); un resultado después, sí.
select public.decidir_microlote_acopio(:'m6', 'cambiar_destino', 'Va a la línea de exportación', :'d435') \g /dev/null
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_aflatoxina_acopio(jsonb_build_object('microlote_id', :'m6', 'ppb', 4, 'metodo', 'Tira rápida')) \g /dev/null
reset role;
select pg_temp.verificar((select string_agg(texto, ' | ' order by id) from public.liquidaciones_acopio_alertas where liquidacion_id = :'l2')
  = 'Microlote ML-003003-3 cambió a liberado después de aprobar. | Microlote ML-003003-1 recibió un resultado de laboratorio (4 ppb, dentro del límite) después de aprobar; sigue liberado.',
  'resultados de laboratorio tardíos: avisos en la liquidación aprobada (el laboratorio sigue su curso)');

-- 17f · Descuentos como porcentaje de los kilos por cada punto sobre el umbral, y descuentos pactados con un productor
-- (20271209000100). Todo dentro de una transacción que se deshace al final: lo de arriba y lo de abajo no cambia.
--   Reglas: daño mayor «1 % desde 1 %», daño menor «0,5 % desde 5 %» (porcentaje); impurezas críticas > 1 → 0,30 Bs/kg.
--   Boleta nueva de María: ML-a 500 kg C1 (conteo 40, conforme, 1,20 USD/kg = 600,00) y ML-b 497 kg C2 (1,05 = 521,85).
begin;
select gen_random_uuid() as ma \gset
select gen_random_uuid() as mb \gset
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_mayor', '{"forma":"pct_kg_por_punto","umbral":1,"pct_por_punto":1,"motivo":"Prueba 435"}')$$)
  like '42501 Los descuentos los cambian gerencia o el administrador.%', 'producción no cambia la forma de un descuento');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'activo', false, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'maria'))
  like '42501 Los descuentos pactados con un productor los ponen gerencia o el administrador.%', 'producción no pacta descuentos');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_mayor', '{"forma":"pct_kg_por_punto","motivo":"Prueba 435"}')$$)
  = 'P0001 Para aplicar el descuento por daño mayor escriba el rubro, el umbral y el porcentaje de kilos por cada punto.',
  'un descuento por porcentaje prendido necesita su porcentaje por punto');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_mayor', '{"forma":"otra","motivo":"Prueba 435"}')$$)
  = 'P0001 Elija la forma del descuento: porcentaje de kilos por cada punto o monto fijo por kg.', 'solo las dos formas');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_mayor', '{"forma":"pct_kg_por_punto","pct_por_punto":101,"motivo":"Prueba 435"}')$$)
  = 'P0001 El porcentaje por punto va de más de 0 a 100 %.', 'porcentaje por punto hasta 100');
select pg_temp.verificar(public.guardar_descuento_acopio('dano_mayor', '{"forma":"pct_kg_por_punto","umbral":"1","pct_por_punto":"1","motivo":"Campaña 2027: 1 % desde 1 %"}')
  and public.guardar_descuento_acopio('dano_menor', '{"forma":"pct_kg_por_punto","umbral":5,"pct_por_punto":"0.5","motivo":"Campaña 2027: 0,5 % desde 5 %"}'),
  'gerencia pasa daño mayor y daño menor a porcentaje de los kilos por punto');
reset role;
select pg_temp.verificar((select string_agg(regla || ':' || forma || ':' || umbral::float8 || ':' || coalesce(pct_por_punto::float8::text, '-') || ':' || coalesce(monto_kg::float8::text, '-'), ',' order by orden)
  from public.acopio_descuentos) = 'dano_mayor:pct_kg_por_punto:1:1:0.1,dano_menor:pct_kg_por_punto:5:0.5:0.05,impurezas_criticas:monto_kg:1:-:0.3'
  and (select despues ->> 'forma' = 'pct_kg_por_punto' and antes ->> 'forma' = 'monto_kg' and despues ->> 'pct_por_punto' = '1.000'
       from public.acopio_liquidacion_cambios where tipo = 'descuento' and referencia = 'dano_mayor' order by id desc limit 1)
  and public.acopio_reglas_actuales() -> 'descuentos' -> 0 @> '{"forma":"pct_kg_por_punto","pct_por_punto":1}',
  'la forma y el porcentaje quedan guardados (el monto anterior se conserva) y en la historia');
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_boleta_acopio(jsonb_build_object('proveedor_id', :'maria', 'pesadas', '[{"bruto_kg":1000,"sacos":20}]'::jsonb)) ->> 'id' as bf \gset
select public.crear_microlotes_acopio(jsonb_build_object('boleta_id', :'bf', 'partes', jsonb_build_array(
  jsonb_build_object('id', :'ma', 'kg', 500, 'clase_id', :'c1'), jsonb_build_object('id', :'mb', 'clase_id', :'c2')))) \g /dev/null
select pg_temp.calidad(:'ma', '{"humedad":7,"dano_mayor":4,"dano_menor":7,"impurezas_criticas":1.5,"granos_onza":40}', pg_temp.al100(:'c1'));
select pg_temp.calidad(:'mb', '{"humedad":7,"dano_mayor":80,"dano_menor":50,"impurezas_criticas":2,"granos_onza":50}', pg_temp.al100(:'c2'));
reset role;
select codigo as cma from public.microlotes_acopio where id = :'ma' \gset
select codigo as cmb from public.microlotes_acopio where id = :'mb' \gset
-- ML-a: (4 − 1) × 1 = 3 % + (7 − 5) × 0,5 = 1 % → 4 %: 600 × 0,96 = 576 − 500 × 0,30 Bs / 6,96 (21,5517…) = 554,448… → 554,45.
--       kg descontados 500 × 4 % = 20,00 (15,00 por daño mayor y 5,00 por daño menor); kg pagados 480,00.
-- ML-b: 79 × 1 + 45 × 0,5 = 101,5 % → tope 100 %: 0 − 149,10 Bs → la línea queda en 0; kg descontados 497,00.
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bf'))) as pf \gset
reset role;
select pg_temp.verificar((pg_temp.linea(:'pf', :'cma') ->> 'importe_bruto')::numeric = 600.00 and (pg_temp.linea(:'pf', :'cma') ->> 'importe')::numeric = 554.45
  and (pg_temp.linea(:'pf', :'cma') ->> 'pct_descontado')::numeric = 4 and (pg_temp.linea(:'pf', :'cma') ->> 'kg_descontados')::numeric = 20
  and (pg_temp.linea(:'pf', :'cma') ->> 'kg_pagados')::numeric = 480
  and (select string_agg(d ->> 'regla' || ':' || (d ->> 'forma') || ':' || (d ->> 'pct_aplicado')::numeric::float8 || ':' || (d ->> 'kg_descontados')::numeric::float8 || ':' || (d ->> 'origen'), ',')
       from jsonb_array_elements(pg_temp.linea(:'pf', :'cma') -> 'descuentos') d)
      = 'dano_mayor:pct_kg_por_punto:3:15:general,dano_menor:pct_kg_por_punto:1:5:general,impurezas_criticas:monto_kg:0:0:general',
  'daño mayor 1 % desde 1 % con 4 % descuenta 3 % de los kg; daño menor 0,5 % desde 5 % con 7 %, 1 %; se suman y se resta el monto por kg');
select pg_temp.verificar((pg_temp.linea(:'pf', :'cmb') ->> 'importe_bruto')::numeric = 521.85 and (pg_temp.linea(:'pf', :'cmb') ->> 'importe')::numeric = 0
  and (pg_temp.linea(:'pf', :'cmb') ->> 'pct_descontado')::numeric = 100 and (pg_temp.linea(:'pf', :'cmb') ->> 'kg_descontados')::numeric = 497
  and (pg_temp.linea(:'pf', :'cmb') ->> 'kg_pagados')::numeric = 0
  and (pg_temp.linea(:'pf', :'cmb') -> 'descuentos' -> 1 ->> 'kg_descontados')::numeric = 111.83
  and pg_temp.linea(:'pf', :'cmb') -> 'notas' = '["Los descuentos por porcentaje suman 101,5 %: se descuenta el 100 %.", "Los descuentos superan el precio: la línea queda en 0."]',
  'los porcentajes se topan en 100 % y la línea no queda negativa');

-- Descuentos pactados: María paga daño mayor «0,5 % desde 2 %» y está exenta del daño menor; Rosa, exenta del daño mayor.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'forma', 'pct_kg_por_punto', 'umbral', 2, 'pct_por_punto', 0.5, 'vigente_desde', current_date - 30))$$, :'maria'))
  like 'P0001 Escriba el motivo del descuento pactado%', 'el pactado pide motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'umbral', 2, 'vigente_desde', current_date - 30, 'motivo', 'Prueba 435'))$$, :'maria'))
  = 'P0001 Elija la forma del descuento: porcentaje de kilos por cada punto o monto fijo por kg.', 'el pactado dice su forma');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'forma', 'monto_kg', 'umbral', 2, 'monto_kg', 0.1, 'vigente_desde', current_date - 30, 'motivo', 'Prueba 435'))$$, :'maria'))
  = 'P0001 Elija la moneda del descuento (USD o BOB).', 'un pactado por monto lleva moneda');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'humedad', 'activo', false, 'vigente_desde', current_date, 'motivo', 'Prueba 435'))$$, :'maria'))
  = 'P0001 Elija el descuento (daño mayor, daño menor o impurezas críticas).', 'solo las tres reglas');
select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', :'maria', 'regla', 'dano_mayor', 'forma', 'pct_kg_por_punto', 'umbral', '2',
  'pct_por_punto', '0.5', 'vigente_desde', current_date - 30, 'motivo', 'Acordado con María para la campaña')) as pmay \gset
select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', :'maria', 'regla', 'dano_menor', 'activo', false,
  'vigente_desde', current_date - 30, 'motivo', 'María exenta del daño menor')) as pmen \gset
select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', :'rosa', 'regla', 'dano_mayor', 'activo', 'false',
  'vigente_desde', current_date - 30, 'motivo', 'Rosa exenta del daño mayor')) as pros \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'activo', false, 'vigente_desde', current_date - 40, 'vigente_hasta', current_date - 10, 'motivo', 'Se superpone'))$$, :'maria'))
  like '23P01 El productor ya tiene un descuento pactado de esa regla vigente del %', 'dos pactados del mismo productor y regla no se superponen');
reset role;
-- ML-a con lo pactado: daño mayor (4 − 2) × 0,5 = 1 %; daño menor exento → 600 × 0,99 = 594 − 21,5517… = 572,448… → 572,45.
select pg_temp.como(:'pro');
set role authenticated;
select public.previsualizar_liquidacion_acopio(:'datosA'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bf'))) as pf \gset
reset role;
select pg_temp.verificar((pg_temp.linea(:'pf', :'cma') ->> 'importe')::numeric = 572.45 and (pg_temp.linea(:'pf', :'cma') ->> 'kg_descontados')::numeric = 5
  and pg_temp.linea(:'pf', :'cma') -> 'descuentos' -> 0 @> jsonb_build_object('origen', 'pactado', 'pactado_id', :'pmay', 'umbral', 2, 'pct_por_punto', 0.5, 'pct_aplicado', 1)
  and pg_temp.linea(:'pf', :'cma') -> 'descuentos' -> 1 @> jsonb_build_object('origen', 'pactado', 'pactado_id', :'pmen', 'exento', true, 'aplica', false, 'kg_descontados', 0)
  and pg_temp.linea(:'pf', :'cma') -> 'descuentos' -> 2 @> '{"origen":"general","forma":"monto_kg","aplica":true}'
  and pg_temp.linea(:'pf', :'cma') -> 'notas' = '["Exento del descuento por daño menor (pactado con el productor)."]',
  'el pactado de María manda sobre la regla general; exenta del daño menor; el de Rosa no cuenta para María');
-- Liquidación con lo pactado (ML-b: daño mayor (80 − 2) × 0,5 = 39 %, exento del menor → 521,85 × 0,61 − 149,10 Bs / 6,96
-- = 296,91; total 869,36). Entre calcular y enviar gerencia cierra la exención del daño menor: se pide recalcular.
select pg_temp.como(:'pro');
set role authenticated;
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bf'))) ->> 'id' as lf \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.cerrar_descuento_pactado_acopio(:'pmen', current_date - 1, 'Vuelve el daño menor general') \g /dev/null
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_liquidacion_acopio(%L)$$, :'lf')) like 'P0001 Desde que se calculó la liquidación % cambiaron precios, reglas, calidad o microlotes (total guardado 869,36, ahora 745,94 USD)%',
  'un cambio de un pactado entre calcular y enviar pide recalcular');
-- Recalculada: ML-a 1 % + 1 % = 2 % → 588 − 21,5517… = 566,45; ML-b 39 % + 22,5 % = 61,5 % → 200,91… − 21,42… = 179,49. Total 745,94.
select public.preparar_liquidacion_acopio(:'datosM'::jsonb || jsonb_build_object('id', :'lf', 'proveedor_id', :'maria', 'boletas', jsonb_build_array(:'bf'))) \g /dev/null
select public.enviar_liquidacion_acopio(:'lf') \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.aprobar_liquidacion_acopio(:'lf') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'activo', false, 'vigente_desde', current_date, 'motivo', 'Cambia el pactado'))$$, :'maria'))
  = format('P0001 El descuento pactado anterior ya se usó en liquidaciones aprobadas hasta el %s: el nuevo vale desde el %s.', to_char(current_date, 'DD/MM/YYYY'), to_char(current_date + 1, 'DD/MM/YYYY')),
  'un pactado usado en una liquidación aprobada no se cierra antes de esa boleta (uno nuevo vale desde el día siguiente)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_descuento_pactado_acopio(%L, current_date - 1, 'Prueba 435')$$, :'pmay'))
  = format('P0001 El descuento pactado ya se usó en liquidaciones aprobadas hasta el %s: no se cierra antes.', to_char(current_date, 'DD/MM/YYYY')),
  'ni se cierra antes');
select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', :'maria', 'regla', 'dano_mayor', 'activo', false,
  'vigente_desde', current_date + 1, 'motivo', 'Desde mañana, exenta')) \g /dev/null
reset role;
select pg_temp.verificar((select total = 745.94 and estado = 'aprobada' from public.liquidaciones_acopio where id = :'lf')
  and (select calculo -> 'descuentos' -> 0 ->> 'pactado_id' = :'pmay' and (calculo ->> 'kg_pagados')::numeric = 490 from public.lineas_liquidacion_acopio where liquidacion_id = :'lf' and orden = 1)
  and (select vigente_hasta = current_date from public.acopio_descuentos_pactados where id = :'pmay')
  and public.acopio_liquidacion_cambio(:'lf') is null
  and (select count(*) from public.acopio_liquidacion_cambios where tipo = 'descuento_pactado') = 5
  and (select despues -> 'cierra' ->> 'id' = :'pmay' from public.acopio_liquidacion_cambios where tipo = 'descuento_pactado' order by id desc limit 1),
  'aprobada con lo pactado: congelada; el pactado nuevo cierra el anterior el día de la última boleta; todo en la historia');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_descuentos_pactados) = 0, 'almacén no ve los descuentos pactados');
reset role;
rollback;
select pg_temp.verificar((select count(*) from public.acopio_descuentos_pactados) = 0 and (select bool_and(forma = 'monto_kg') from public.acopio_descuentos)
  and (select count(*) from public.liquidaciones_acopio) = 4, 'lo de la prueba de porcentajes y pactados se deshizo');

-- 18 · Lo que ven los demás perfiles.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 0 and (select count(*) from public.acopio_precios) = 0
  and (select count(*) from public.lineas_liquidacion_acopio) = 0 and (select count(*) from public.acopio_precios_pactados) = 0
  and (select count(*) from public.liquidaciones_acopio_alertas) = 0, 'almacén no ve precios, precios pactados, liquidaciones ni avisos');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 0 and (select count(*) from public.acopio_precios) = 0, 'tesorería tampoco');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'l2')) like '42501%', 'ni aprueba');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio_eventos) = 0, 'comercial tampoco');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 4 and (select count(*) from public.acopio_precios) = 6
  and (select count(*) from public.liquidaciones_acopio_alertas) = 4, 'producción ve las liquidaciones, los precios y los avisos');
reset role;

-- 19 · Apagado otra vez: todo inerte y los datos se conservan.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 0 and (select count(*) from public.acopio_precios) = 0, 'apagado: no se ven');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Prueba apagado')$$, :'l2'))
  like '42501 El acopio no está activo%', 'apagado: no se anula');
reset role;
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 4 and (select count(*) from public.acopio_precios) = 6, 'apagado: los datos se conservan');
