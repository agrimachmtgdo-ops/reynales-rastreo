-- Fase 1 · E · Con el módulo «acopio» prendido (Planta Monteagudo): la tabla de permisos de cada perfil, qué reporte ve
-- cada uno, las cifras de cada reporte contra un juego de datos hecho a mano, los filtros y el tablero. Los datos son
-- DE PRUEBA (productores «E439», boletas 9439xx): se ponen directo en las tablas porque aquí solo se prueba la lectura.
-- Las cuentas hechas a mano están en los comentarios; las mismas agrupaciones y la antigüedad las prueba el panel en
-- apps/despacho/pruebas/acopioReportes.test.ts.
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
create function pg_temp.en_true(j jsonb) returns text language sql as $$
  select coalesce(string_agg(k, ',' order by k), '') from (
    select key as k from jsonb_each(j) where jsonb_typeof(value) = 'boolean' and value = 'true'
    union all
    select 'reportes.' || key from jsonb_each(j -> 'reportes') where value = 'true') x
$$;
-- Qué reportes ve quien está en sesión: «recepcion,calidad,…» (los que no se niegan con 42501).
create function pg_temp.reportes_que_ve() returns text language plpgsql as $$
declare
  r text;
  v text[] := '{}';
begin
  foreach r in array array['recepcion', 'calidad', 'microlotes', 'liquidaciones', 'pagos', 'saldos'] loop
    if pg_temp.error_de(case when r = 'saldos' then 'select * from public.reporte_acopio_saldos()'
                             else format('select * from public.reporte_acopio_%s(current_date - 30, current_date)', r) end) is null then
      v := v || r;
    end if;
  end loop;
  return array_to_string(v, ',');
end $$;
grant execute on function pg_temp.reportes_que_ve() to authenticated;
-- Los reportes devuelven un arreglo jsonb (una sola fila): estas ayudas lo vuelven filas con las columnas del detalle
-- (el tipo sale de las funciones internas acopio_filas_*, que authenticated no puede llamar).
create temp table t_rec as select * from public.acopio_filas_recepcion(null, null, null, null, null) limit 0;
create temp table t_ml as select * from public.acopio_filas_microlotes(null, null, null, null, null) limit 0;
create temp table t_cal as select * from public.acopio_filas_calidad(null, null, null, null, null) limit 0;
create temp table t_liq as select * from public.acopio_filas_liquidaciones(null, null, null, null, null) limit 0;
create temp table t_pag as select * from public.acopio_filas_pagos(null, null, null, null) limit 0;
create temp table t_sal as select * from public.acopio_filas_saldos(null, null) limit 0;
create function pg_temp.reporte_recepcion(d date, h date, p uuid default null, z text default null, c uuid default null) returns setof pg_temp.t_rec
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_rec, public.reporte_acopio_recepcion(d, h, p, z, c)) $$;
create function pg_temp.reporte_microlotes(d date, h date, p uuid default null, z text default null, c uuid default null) returns setof pg_temp.t_ml
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_ml, public.reporte_acopio_microlotes(d, h, p, z, c)) $$;
create function pg_temp.reporte_calidad(d date, h date, p uuid default null, z text default null, c uuid default null) returns setof pg_temp.t_cal
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_cal, public.reporte_acopio_calidad(d, h, p, z, c)) $$;
create function pg_temp.reporte_liquidaciones(d date, h date, p uuid default null, z text default null, c uuid default null) returns setof pg_temp.t_liq
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_liq, public.reporte_acopio_liquidaciones(d, h, p, z, c)) $$;
create function pg_temp.reporte_pagos(d date, h date, p uuid default null, z text default null, c uuid default null) returns setof pg_temp.t_pag
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_pag, public.reporte_acopio_pagos(d, h, p, z, c)) $$;
create function pg_temp.reporte_saldos(p uuid default null, z text default null) returns setof pg_temp.t_sal
  language sql as $$ select * from jsonb_populate_recordset(null::pg_temp.t_sal, public.reporte_acopio_saldos(p, z)) $$;
grant execute on function pg_temp.reporte_recepcion(date, date, uuid, text, uuid), pg_temp.reporte_microlotes(date, date, uuid, text, uuid),
  pg_temp.reporte_calidad(date, date, uuid, text, uuid), pg_temp.reporte_liquidaciones(date, date, uuid, text, uuid),
  pg_temp.reporte_pagos(date, date, uuid, text, uuid), pg_temp.reporte_saldos(uuid, text) to authenticated;
-- El resumen de un reporte (lo que muestra la pantalla).
create function pg_temp.resumen(r text, d date, h date, p uuid default null, z text default null, c uuid default null, a text default 'dia', n integer default 300)
  returns jsonb language sql as $$ select public.resumen_reporte_acopio(r, d, h, p, z, c, a, n) $$;
grant execute on function pg_temp.resumen(text, date, date, uuid, text, uuid, text, integer) to authenticated;

insert into auth.users (email) values ('adm439@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('ger439@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('pro439@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('alm439@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('tes439@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
insert into auth.users (email) values ('log439@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com439@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('aya439@reynales.test') returning id as aya \gset
update public.usuarios set activo = true, perfiles = '{almacen,tesoreria}' where id = :'aya';

-- 1 · Prender el acopio.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', true) \g /dev/null
reset role;

-- 2 · La tabla de permisos de cada perfil (la misma tabla está en docs/ACOPIO.md y en apps/despacho/pruebas/acopioReportes.test.ts).
\set todos 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,configura,corrige_calidad_liberada,decide_microlotes,libera_fuera_limite,prepara_liquidaciones,registra_boletas,registra_calidad,registra_pagos,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos'
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = :'todos', 'administrador: todo');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes,liquidaciones,pagos,saldos', 'administrador: los seis reportes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos())
  = 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,corrige_calidad_liberada,decide_microlotes,prepara_liquidaciones,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos',
  'gerencia: aprueba, decide, anula y ve todo; no registra boletas, calidad ni pagos; no configura');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes,liquidaciones,pagos,saldos', 'gerencia: los seis reportes');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos())
  = 'activo,carga_productores,prepara_liquidaciones,registra_boletas,registra_calidad,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos',
  'producción: registra, prepara liquidaciones y ve todo; no aprueba, no decide, no paga');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes,liquidaciones,pagos,saldos', 'producción: los seis reportes');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos())
  = 'activo,registra_boletas,registra_calidad,reportes.calidad,reportes.microlotes,reportes.recepcion,retiene_microlotes,ve_acopio',
  'almacén (recepción y calidad): boletas, calidad y microlotes; sin precios, liquidaciones ni pagos');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes', 'almacén: solo los reportes de recepción, calidad y microlotes (sin precios)');
select pg_temp.verificar(pg_temp.error_de($$select * from public.reporte_acopio_liquidaciones(current_date - 30, current_date)$$)
  = '42501 El reporte de liquidaciones lo ven administrador, gerencia y producción.', 'almacén: el reporte de liquidaciones se niega con su mensaje');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = 'activo,registra_pagos,reportes.pagos,reportes.saldos,ve_pagos',
  'tesorería: solo pagos y saldos');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'pagos,saldos', 'tesorería: solo los reportes de pagos y saldos');
select pg_temp.verificar(pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date - 30, current_date)$$)
  like '42501 Los reportes de recepción, calidad y microlotes del acopio los ven administrador, gerencia, almacén y producción.',
  'tesorería: el reporte de recepción se niega con su mensaje');
reset role;
select pg_temp.como(:'aya');
set role authenticated;
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes,pagos,saldos', 'almacén y tesorería a la vez: se suman (sin liquidaciones)');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = 'activo' and pg_temp.reportes_que_ve() = ''
  and pg_temp.error_de($$select public.tablero_acopio()$$) like '42501 El tablero del acopio lo ven%'
  and pg_temp.error_de($$select public.opciones_reportes_acopio()$$) like '42501 Los reportes del acopio los ven%',
  'logística: nada del acopio (ni reportes, ni tablero, ni filtros)');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = 'activo' and pg_temp.reportes_que_ve() = '', 'comercial: nada del acopio');
reset role;

-- 3 · Tablero antes de los datos de prueba (se comparan las diferencias: la base ya tiene datos de las pruebas 431 a 437).
select pg_temp.como(:'adm');
set role authenticated;
select public.tablero_acopio() as antes \gset
reset role;

-- 4 · Datos de prueba. Dos productores de dos zonas; producto y calibres C1 y C2 del maní de la prueba 431.
select id as mani from public.productos where codigo = 'MD-431' \gset
select id as c1 from public.clases_producto where producto_id = :'mani' and codigo = 'C1' \gset
select id as c2 from public.clases_producto where producto_id = :'mani' and codigo = 'C2' \gset
insert into public.proveedores (codigo, nombre, documento, zona, municipio) values ('PE-439A', 'Juan E439', '439001', 'Zona E439 Norte', 'Monteagudo')
  returning id as juan \gset
insert into public.proveedores (codigo, nombre, documento, zona, municipio) values ('PE-439B', 'Ana E439', '439002', ' zona e439  SUR ', 'Huacareta')
  returning id as ana \gset
insert into public.proveedores_tipos (proveedor_id, tipo_id) select p, tipo_proveedor_id from public.acopio_configuracion, unnest(array[:'juan', :'ana']::uuid[]) p;
insert into public.acopio_destinos (nombre, limite_ppb, accion) values ('Destino E439', 10, 'retener') returning id as dest \gset

-- Boletas: hoy 508,5 kg (Juan), ayer 999 kg (Juan), hace 10 días 200 kg (Ana) y ayer 100 kg de Ana ANULADA (no suma).
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (943901, current_date, :'juan', :'mani', 10, 510.0, 0.15, 0.15, 1.5) returning id as b1 \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (943902, current_date - 1, :'juan', :'mani', 20, 1002.0, 0.15, 0.15, 3.0) returning id as b2 \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (943903, current_date - 10, :'ana', :'mani', 4, 200.6, 0.15, 0.15, 0.6) returning id as b3 \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg, anulada_en, anulada_motivo)
values (943904, current_date - 1, :'ana', :'mani', 2, 100.3, 0.15, 0.15, 0.3, now(), 'Prueba 439 anulada') returning id as b4 \gset

-- Microlotes: B1 → M1 300 kg C1 liberado + M2 208,5 kg C2 retenido (25 ppb, límite 10); B2 → M3 999 kg C1 pendiente de
-- laboratorio; B3 → M4 200 kg C2 liberado; y un microlote ANULADO de 50 kg en B3 (no suma).
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, estado, requiere_laboratorio)
values ('ML-943901-1', :'b1', 1, :'juan', 300, :'c1', 'liberado', false) returning id as m1 \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, ubicacion, destino_id, estado, requiere_laboratorio)
values ('ML-943901-2', :'b1', 2, :'juan', 208.5, :'c2', 'Pila 3', :'dest', 'pendiente_laboratorio', true) returning id as m2 \gset
insert into public.resultados_aflatoxina_acopio (microlote_id, muestra, ppb, metodo, laboratorio, certificado, fecha, destino_id, limite_ppb, dictamen, cuenta)
values (:'m2', 1, 25, 'ELISA', 'Lab E439', 'CERT-439', current_date, :'dest', 10, 'fuera_limite', true) returning id as r2 \gset
update public.microlotes_acopio set estado = 'retenido', aflatoxina_resultado_id = :'r2', aflatoxina_ppb = 25, aflatoxina_limite_ppb = 10,
  aflatoxina_dictamen = 'fuera_limite' where id = :'m2';
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, ubicacion, destino_id, estado, requiere_laboratorio)
values ('ML-943902-1', :'b2', 1, :'juan', 999, :'c1', 'Almacén 1', :'dest', 'pendiente_laboratorio', true) returning id as m3 \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, estado, requiere_laboratorio)
values ('ML-943903-1', :'b3', 1, :'ana', 150, :'c2', 'liberado', false) returning id as m4 \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, estado, requiere_laboratorio, anulado_en, anulado_motivo)
values ('ML-943903-2', :'b3', 2, :'ana', 50, :'c1', 'anulado', false, now(), 'Prueba 439 anulado') returning id as m5 \gset

-- Calidad: B1 por boleta (humedad 7, daño mayor 10) y antes otro análisis REEMPLAZADO (humedad 99: no cuenta); M2 por
-- microlote (humedad 9, daño mayor 4); B3 por boleta (humedad 6, daño mayor 2); B2 sin análisis.
insert into public.analisis_calidad_acopio (boleta_id, reemplazado_en) values (:'b1', now()) returning id as a0 \gset
insert into public.analisis_calidad_acopio (boleta_id) values (:'b1') returning id as a1 \gset
insert into public.analisis_calidad_acopio (boleta_id, microlote_id) values (:'b1', :'m2') returning id as a2 \gset
insert into public.analisis_calidad_acopio (boleta_id) values (:'b3') returning id as a3 \gset
insert into public.valores_calidad_acopio (analisis_id, rubro, nombre, unidad, valor, orden) values
  (:'a0', 'humedad', 'Humedad', '%', 99, 1),
  (:'a1', 'humedad', 'Humedad', '%', 7, 1), (:'a1', 'dano_mayor', 'Daño mayor', '%', 10, 2),
  (:'a2', 'humedad', 'Humedad', '%', 9, 1), (:'a2', 'dano_mayor', 'Daño mayor', '%', 4, 2),
  (:'a3', 'humedad', 'Humedad', '%', 6, 1), (:'a3', 'dano_mayor', 'Daño mayor', '%', 2, 2);

-- Liquidaciones: L1 aprobada (Juan, hoy, USD, M1: 300 kg a 1,10 − 0,10 de daño mayor = 300,00); L2 en revisión (Ana, hace
-- 2 días, BOB, M4: 150 kg a 6,96 = 1.044,00); L3 anulada (Ana, hace 3 días, USD 50,00, la línea quedó inactiva).
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total, total_kg, aprobado_en)
values (943901, :'juan', current_date, 'aprobada', 'USD', 6.96, 'manual', 'Prueba 439', 300.00, 300, now() - interval '20 days') returning id as l1 \gset
insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote, clase_declarada, clase_liquidada,
  reclasificacion, importe_bruto, importe, calculo)
values (:'l1', 1, :'m1', :'b1', 300, 'liberado', 'C1', 'C1', 'conforme', 330.00, 300.00, jsonb_build_object(
  'tramos', jsonb_build_array(jsonb_build_object('clase_id', :'c1', 'codigo', 'C1', 'kg', 300, 'precio_id', gen_random_uuid(), 'moneda', 'USD', 'precio_kg', 1.10)),
  'descuentos', jsonb_build_array(jsonb_build_object('regla', 'dano_mayor', 'nombre', 'Daño mayor', 'rubro', 'dano_mayor', 'valor', 10, 'umbral', 8,
                                                     'monto_kg', 0.10, 'moneda', 'USD', 'aplica', true)),
  'calidad', jsonb_build_object('origen', 'boleta', 'valores', jsonb_build_object('humedad', 7, 'dano_mayor', 10)),
  'regla_calibre', jsonb_build_object('metodo', 'conteo', 'conteo', 40, 'limite', 42)));
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total, total_kg)
values (943902, :'ana', current_date - 2, 'en_revision', 'BOB', 6.96, 'manual', 'Prueba 439', 1044.00, 150) returning id as l2 \gset
insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote, clase_declarada, clase_liquidada,
  reclasificacion, importe_bruto, importe, calculo)
values (:'l2', 1, :'m4', :'b3', 150, 'liberado', 'C2', 'C2', 'conforme', 1044.00, 1044.00, jsonb_build_object(
  'tramos', jsonb_build_array(jsonb_build_object('clase_id', :'c2', 'codigo', 'C2', 'kg', 150, 'precio_id', gen_random_uuid(), 'moneda', 'BOB', 'precio_kg', 6.96)),
  'descuentos', '[]'::jsonb, 'calidad', jsonb_build_object('origen', 'boleta', 'valores', jsonb_build_object('humedad', 6, 'dano_mayor', 2))));
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total, total_kg,
  anulada_en, anulada_motivo, estado_al_anular)
values (943903, :'ana', current_date - 3, 'anulada', 'USD', 6.96, 'manual', 'Prueba 439', 50.00, 150, now(), 'Prueba 439 anulada', 'borrador') returning id as l3 \gset
insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote, clase_declarada, clase_liquidada,
  reclasificacion, importe_bruto, importe, calculo, activa)
values (:'l3', 1, :'m4', :'b3', 150, 'liberado', 'C2', 'C2', 'conforme', 50.00, 50.00, '{}'::jsonb, false);

-- Cuenta de L1 (la crea el disparador al aprobar): 300,00 USD, aprobada hace 20 días, vencida hace 5. Pagos: P1 pago de
-- 100,00 USD por transferencia (ayer) aplicado a L1 → saldo 200,00 USD; P2 anticipo de 696,00 Bs en efectivo (hoy), sin
-- aplicar → a favor; P3 pago de 50,00 USD con cheque (hace 2 días) ANULADO (no suma).
select id as k1 from public.cuentas_pagar_acopio where liquidacion_id = :'l1' \gset
update public.cuentas_pagar_acopio set vence_el = current_date - 5 where id = :'k1';
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia)
values (943901, 'pago', :'juan', current_date - 1, 'USD', 10000, 'transferencia', 'TRF-E439-1') returning id as p1 \gset
insert into public.aplicaciones_pago_acopio (pago_id, cuenta_id, monto_pago_cts, monto_cts, al_registrar) values (:'p1', :'k1', 10000, 10000, true);
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio)
values (943902, 'anticipo', :'juan', current_date, 'BOB', 69600, 'efectivo') returning id as p2 \gset
insert into public.pagos_acopio (numero, tipo, proveedor_id, fecha, moneda, monto_cts, medio, referencia, anulado_en, anulado_motivo)
values (943903, 'pago', :'ana', current_date - 2, 'USD', 5000, 'cheque', 'CH-E439', now(), 'Prueba 439 anulado') returning id as p3 \gset

-- 5 · Acopio por período (desde hace 30 días hasta hoy; solo los productores E439).
select pg_temp.como(:'alm');
set role authenticated;
create temp table r_rec as select * from pg_temp.reporte_recepcion(current_date - 30, current_date) where codigo_productor like 'PE-439%';
reset role;
-- Válidas: 508,5 + 999 + 200 = 1.707,5 kg en 3 boletas de 2 productores; la anulada sale marcada.
select pg_temp.verificar((select count(*) from r_rec) = 4 and (select count(*) from r_rec where anulada) = 1
  and (select sum(neto_kg) from r_rec where not anulada) = 1707.5 and (select sum(sacos) from r_rec where not anulada) = 34
  and (select count(distinct proveedor_id) from r_rec where not anulada) = 2,
  'acopio del período: 1.707,5 kg netos en 3 boletas (34 sacos) de 2 productores; la anulada sale marcada y no suma');
select pg_temp.verificar((select string_agg(numero || ':' || neto_kg || ':' || kg_microlotes || ':' || microlotes || ':' || coalesce(calibres, '-'), ' ' order by numero) from r_rec)
  = '943901:508.5:508.50:2:C1, C2 943902:999.0:999.00:1:C1 943903:200.0:150.00:1:C2 943904:100.0:0:0:-',
  'cada boleta con sus kg en microlotes sin anular y sus calibres');
-- Por día: hoy 508,5; ayer 999; hace 10 días 200.
select pg_temp.verificar((select string_agg((current_date - fecha) || ':' || s, ' ' order by fecha desc) from (
    select fecha, sum(neto_kg) s from r_rec where not anulada group by fecha) x) = '0:508.5 1:999.0 10:200.0',
  'por día: hoy 508,5 kg; ayer 999 kg; hace 10 días 200 kg');
-- Por zona (sin mayúsculas ni espacios de más): Norte 1.507,5; Sur 200.
select pg_temp.verificar((select string_agg(z || ':' || s, ' ' order by z) from (
    select lower(btrim(regexp_replace(zona, '\s+', ' ', 'g'))) z, sum(neto_kg) s from r_rec where not anulada group by 1) x)
  = 'zona e439 norte:1507.5 zona e439 sur:200.0', 'por zona: Norte 1.507,5 kg; Sur 200 kg');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and sum(neto_kg) = 1507.5 from pg_temp.reporte_recepcion(current_date - 30, current_date, :'juan')),
  'filtro de productor: Juan, 2 boletas y 1.507,5 kg');
select pg_temp.verificar((select count(*) = 2 and sum(neto_kg) = 300 from pg_temp.reporte_recepcion(current_date - 30, current_date, null, 'ZONA E439 sur')),
  'filtro de zona (sin importar mayúsculas ni espacios): Sur, la boleta válida y la anulada de Ana');
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from pg_temp.reporte_recepcion(current_date - 30, current_date, null, null, :'c2')
   where codigo_productor like 'PE-439%') = '943901,943903',
  'filtro de calibre C2: solo las boletas con un microlote C2 sin anular');
select pg_temp.verificar((select string_agg(numero || ':' || neto_kg || ':' || kg_microlotes || ':' || microlotes || ':' || calibres, ' ' order by numero)
    from pg_temp.reporte_recepcion(current_date - 30, current_date, null, null, :'c2') where codigo_productor like 'PE-439%')
  = '943901:508.5:208.50:1:C2 943903:200.0:150.00:1:C2',
  'filtro de calibre C2: los kg en microlotes cuentan solo los del calibre (208,5 de los 508,5 de la boleta 943901)');
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from pg_temp.reporte_recepcion(current_date - 5, current_date - 1)
   where codigo_productor like 'PE-439%') = '943902,943904', 'rango de fechas: solo ayer (la válida y la anulada)');
select pg_temp.verificar(pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date, current_date - 1)$$) = 'P0001 La fecha «desde» es posterior a «hasta».'
  and pg_temp.error_de($$select * from public.reporte_acopio_recepcion(null, current_date)$$) = 'P0001 Elija el rango de fechas del reporte (desde y hasta).'
  and pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date - 900, current_date)$$) = 'P0001 El rango del reporte va hasta 800 días: acórtelo.',
  'el rango de fechas se valida');
reset role;

-- 6 · Microlotes y aflatoxina.
select pg_temp.como(:'pro');
set role authenticated;
create temp table r_ml as select * from pg_temp.reporte_microlotes(current_date - 30, current_date) where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select string_agg(estado || ':' || n || ':' || kg, ' ' order by estado) from (select estado, count(*) n, sum(kg) kg from r_ml group by estado) x)
  = 'anulado:1:50.00 liberado:2:450.00 pendiente_laboratorio:1:999.00 retenido:1:208.50',
  'microlotes por estado: 2 liberados (450 kg), 1 pendiente de laboratorio (999 kg), 1 retenido (208,5 kg) y 1 anulado (50 kg)');
select pg_temp.verificar((select calibre || ':' || sum(kg) from r_ml where estado <> 'anulado' and calibre = 'C1' group by calibre) = 'C1:1299.00'
  and (select sum(kg) from r_ml where estado <> 'anulado' and calibre = 'C2') = 358.50,
  'kg por calibre sin anulados: C1 1.299 kg (300 + 999); C2 358,5 kg (208,5 + 150)');
select pg_temp.verificar((select aflatoxina_ppb = 25 and limite_ppb = 10 and dictamen = 'fuera_limite' and destino = 'Destino E439' and ubicacion = 'Pila 3'
    and laboratorio = 'Lab E439' and certificado = 'CERT-439' and resultados = 1 and resultado_fecha = current_date from r_ml where codigo = 'ML-943901-2'),
  'el retenido muestra su resultado (25 ppb), el límite de su destino (10), el dictamen, la ubicación y el certificado');

-- 7 · Calidad promedio (ponderada por kg). Juan: M1 300 kg con la calidad de su boleta (7 / 10) y M2 208,5 kg con la suya
-- (9 / 4) → humedad (300×7 + 208,5×9) ÷ 508,5 = 3.976,5 ÷ 508,5 = 7,82; daño mayor (3.000 + 834) ÷ 508,5 = 7,54.
-- M3 (B2) no tiene análisis. Ana: M4 150 kg con la calidad de B3 (6 / 2). El análisis reemplazado (99) no cuenta.
select pg_temp.como(:'alm');
set role authenticated;
create temp table r_cal as select * from pg_temp.reporte_calidad(current_date - 30, current_date) where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select count(*) from r_cal) = 6 and not exists (select 1 from r_cal where valor = 99)
  and (select string_agg(microlote || ':' || origen, ' ' order by microlote) from (select distinct microlote, origen from r_cal) x)
      = 'ML-943901-1:boleta ML-943901-2:microlote ML-943903-1:boleta',
  'calidad: cada microlote con su análisis o el de su boleta; sin el reemplazado ni el microlote sin análisis');
select pg_temp.verificar((select string_agg(productor || '/' || rubro || '=' || round(sum_vk / sum_k, 2), ' ' order by productor, rubro) from (
    select productor, rubro, sum(valor * kg) sum_vk, sum(kg) sum_k from r_cal group by productor, rubro) x)
  = 'Ana E439/dano_mayor=2.00 Ana E439/humedad=6.00 Juan E439/dano_mayor=7.54 Juan E439/humedad=7.82',
  'calidad promedio ponderada por kg: Juan humedad 7,82 % y daño mayor 7,54 %; Ana 6 % y 2 %');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and bool_and(microlote = 'ML-943901-2') from pg_temp.reporte_calidad(current_date - 30, current_date, null, null, :'c2')
   where codigo_productor = 'PE-439A'), 'calidad con filtro de calibre C2: solo el microlote C2 de Juan');
reset role;

-- 8 · Liquidaciones por período y estado.
select pg_temp.como(:'pro');
set role authenticated;
create temp table r_liq as select * from pg_temp.reporte_liquidaciones(current_date - 30, current_date) where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select string_agg(estado || ':' || moneda || ':' || s, ' ' order by estado) from (
    select estado, moneda, sum(importe) s from r_liq group by estado, moneda) x)
  = 'anulada:USD:50.00 aprobada:USD:300.00 en_revision:BOB:1044.00',
  'liquidaciones por estado y moneda: aprobada 300,00 USD; en revisión 1.044,00 Bs; anulada 50,00 USD');
select pg_temp.verificar((select precio_kg = 1.10 and precio_moneda = 'USD' and conteo = 40 and importe_bruto = 330 and importe = 300 and tramos = 1
    and (valores ->> 'dano_mayor')::numeric = 10 and descuentos -> 0 ->> 'regla' = 'dano_mayor' and (descuentos -> 0 ->> 'aplica')::boolean
    and boleta_numero = 943901 and microlote = 'ML-943901-1' and documento = '439001' and avisos = 0
    from r_liq where numero = 943901),
  'la línea de L1: precio 1,10 USD/kg, conteo 40, bruto 330,00, descuento de daño mayor, neto 300,00, boleta y microlote');
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from pg_temp.reporte_liquidaciones(current_date - 30, current_date, null, null, :'c1')
   where codigo_productor like 'PE-439%') = '943901'
  and (select string_agg(numero::text, ',' order by numero) from pg_temp.reporte_liquidaciones(current_date - 30, current_date, null, 'zona e439 sur')
   where codigo_productor like 'PE-439%') = '943902,943903'
  and (select count(*) from pg_temp.reporte_liquidaciones(current_date - 1, current_date) where codigo_productor like 'PE-439%') = 1,
  'filtros de liquidaciones: calibre C1 → L1; zona Sur → L2 y L3; desde ayer → solo L1');
reset role;

-- 9 · Pagos por período y medio (tesorería).
select pg_temp.como(:'tes');
set role authenticated;
create temp table r_pag as select * from pg_temp.reporte_pagos(current_date - 30, current_date) where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select string_agg(numero || ':' || tipo || ':' || medio || ':' || moneda || ':' || monto_cts || ':' || aplicado_cts || ':' || disponible_cts
    || ':' || coalesce(liquidaciones, '-') || ':' || anulado, ' ' order by numero) from r_pag)
  = '943901:pago:transferencia:USD:10000:10000:0:L-943901:false 943902:anticipo:efectivo:BOB:69600:0:69600:-:false 943903:pago:cheque:USD:5000:0:0:-:true',
  'pagos: P1 100,00 USD aplicado a L-943901; P2 anticipo 696,00 Bs a favor; P3 anulado sin aplicado ni disponible');
select pg_temp.verificar((select string_agg(medio || ':' || moneda || ':' || s, ' ' order by medio) from (
    select medio, moneda, sum(monto_cts) s from r_pag where not anulado group by medio, moneda) x) = 'efectivo:BOB:69600 transferencia:USD:10000',
  'pagos vigentes por medio: efectivo 696,00 Bs; transferencia 100,00 USD (el cheque anulado no suma)');

-- 10 · Saldos a pagar y antigüedad (tesorería).
select pg_temp.como(:'tes');
set role authenticated;
create temp table r_sal as select * from pg_temp.reporte_saldos() where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select string_agg(tipo || ':' || numero || ':' || moneda || ':' || saldo_cts || ':' || dias_antiguedad || ':' || coalesce(dias_vencida::text, '-'), ' '
    order by tipo, numero) from r_sal) = 'a_favor:943902:BOB:69600:0:- cuenta:943901:USD:20000:20:5',
  'saldos: L-943901 debe 200,00 USD, aprobada hace 20 días y vencida hace 5; anticipo de 696,00 Bs a favor de la empresa (L2 sin aprobar y el pago anulado no cuentan)');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from pg_temp.reporte_saldos(:'ana')) = 0
  and (select count(*) from pg_temp.reporte_saldos(null, 'Zona E439 Norte')) = 2, 'filtros de saldos: Ana sin saldo; zona Norte, las 2 filas de Juan');
reset role;

-- 10b · Resumen de cada reporte (lo que muestra la pantalla): agrupaciones, promedios y totales calculados en la base.
-- La base tiene datos de otras pruebas en el mismo período: se filtra por productor o por zona, o se mira el grupo de
-- cada productor de prueba.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.resumen('recepcion', current_date - 30, current_date, :'juan') as rj \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, null, null, null, 'zona') as rz \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, null, null, null, 'productor') as rp \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, null, 'zona e439 sur', null, 'municipio') as rm \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, :'juan', null, null, 'semana') as rs \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, :'juan', null, :'c2') as rc \gset
select pg_temp.resumen('recepcion', current_date - 30, current_date, :'juan', null, null, 'dia', 1) as r1 \gset
reset role;
-- Juan por día: ayer 999 kg (66,27 %) y hoy 508,5 kg (33,73 %); 2 boletas, 30 sacos, 1.507,5 kg; kg por calibre de sus
-- microlotes: C1 1.299 kg (86,17 %), C2 208,5 kg (13,83 %).
select pg_temp.verificar((:'rj'::jsonb ->> 'total_filas')::int = 2 and :'rj'::jsonb ->> 'base_kg' = 'neto'
  and (:'rj'::jsonb -> 'totales' ->> 'boletas')::int = 2 and (:'rj'::jsonb -> 'totales' ->> 'sacos')::int = 30
  and (:'rj'::jsonb -> 'totales' ->> 'neto_kg')::numeric = 1507.5 and (:'rj'::jsonb -> 'totales' ->> 'kg')::numeric = 1507.5
  and (select string_agg(g ->> 'etiqueta' || ':' || (g ->> 'kg') || ':' || (g ->> 'pct'), ' ' order by o) from jsonb_array_elements(:'rj'::jsonb -> 'grupos') with ordinality x(g, o))
      = to_char(current_date - 1, 'DD/MM/YYYY') || ':999.00:66.27 ' || to_char(current_date, 'DD/MM/YYYY') || ':508.50:33.73'
  and (select string_agg(g ->> 'calibre' || ':' || (g ->> 'microlotes') || ':' || (g ->> 'kg') || ':' || (g ->> 'pct'), ' ' order by o)
         from jsonb_array_elements(:'rj'::jsonb -> 'por_calibre') with ordinality x(g, o)) = 'C1:2:1299.00:86.17 C2:1:208.50:13.83',
  'resumen del acopio de Juan: por día (66,27 % y 33,73 %), totales y kg por calibre');
select pg_temp.verificar((select g ->> 'etiqueta' || ':' || (g ->> 'kg') || ':' || (g ->> 'boletas') from jsonb_array_elements(:'rz'::jsonb -> 'grupos') g
    where g ->> 'clave' = 'zona e439 norte') = 'Zona E439 Norte:1507.50:2'
  and (select g ->> 'etiqueta' || ':' || (g ->> 'kg') || ':' || (g ->> 'boletas') from jsonb_array_elements(:'rz'::jsonb -> 'grupos') g
    where g ->> 'clave' = 'zona e439 sur') = 'zona e439 SUR:200.00:1'
  and (select g ->> 'etiqueta' || ':' || (g ->> 'kg') from jsonb_array_elements(:'rp'::jsonb -> 'grupos') g where g ->> 'clave' = :'juan') = 'Juan E439 (PE-439A):1507.50'
  and (select string_agg(g ->> 'etiqueta' || ':' || (g ->> 'kg') || ':' || (g ->> 'pct'), ' ') from jsonb_array_elements(:'rm'::jsonb -> 'grupos') g) = 'Huacareta:200.00:100.00'
  and (:'rm'::jsonb -> 'totales' ->> 'anuladas')::int = 1,
  'resumen por zona (sin mayúsculas ni espacios de más: Norte 1.507,5; Sur 200), por productor y por municipio (la anulada aparte)');
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'rs'::jsonb -> 'grupos')) = case when extract(isodow from current_date) = 1 then 2 else 1 end
  and (select bool_and(g ->> 'etiqueta' like 'Semana del __/__/____') and sum((g ->> 'kg')::numeric) = 1507.5 from jsonb_array_elements(:'rs'::jsonb -> 'grupos') g)
  and (select g ->> 'etiqueta' from jsonb_array_elements(:'rs'::jsonb -> 'grupos') g order by g ->> 'clave' desc limit 1)
      = 'Semana del ' || to_char(current_date - (extract(isodow from current_date)::int - 1), 'DD/MM/YYYY'),
  'resumen por semana (de lunes): la de hoy empieza el lunes');
-- Con calibre C2, Juan: la boleta 943901 tiene 208,5 kg de C2 (de 508,5 kg netos): se suman los kg de los microlotes.
select pg_temp.verificar(:'rc'::jsonb ->> 'base_kg' = 'microlotes' and (:'rc'::jsonb -> 'totales' ->> 'kg')::numeric = 208.5
  and (:'rc'::jsonb -> 'totales' ->> 'neto_kg')::numeric = 508.5
  and (select string_agg(g ->> 'kg' || ':' || (g ->> 'pct'), ' ') from jsonb_array_elements(:'rc'::jsonb -> 'grupos') g) = '208.50:100.00'
  and (select string_agg(g ->> 'calibre' || ':' || (g ->> 'kg'), ' ') from jsonb_array_elements(:'rc'::jsonb -> 'por_calibre') g) = 'C2:208.50'
  and (:'rc'::jsonb -> 'filas' -> 0 ->> 'kg_microlotes')::numeric = 208.5,
  'resumen con filtro de calibre: suma los kg del calibre en los microlotes (208,5), no el neto de la boleta (508,5)');
select pg_temp.verificar(jsonb_array_length(:'r1'::jsonb -> 'filas') = 1 and (:'r1'::jsonb ->> 'total_filas')::int = 2
  and (:'r1'::jsonb -> 'filas' -> 0 ->> 'numero')::int = 943902 and (:'r1'::jsonb -> 'totales' ->> 'kg')::numeric = 1507.5,
  'el resumen trae solo las primeras filas del detalle (1 de 2) pero los totales de todas');

-- Calidad de Juan: 2 análisis (el de su boleta y el de M2), 508,5 kg, humedad 7,82 y daño mayor 7,54.
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.resumen('calidad', current_date - 30, current_date, null, 'zona e439 norte') as rq \gset
reset role;
select pg_temp.verificar((select string_agg(r ->> 'rubro', ',' order by o) from jsonb_array_elements(:'rq'::jsonb -> 'rubros') with ordinality x(r, o)) = 'humedad,dano_mayor'
  and (select string_agg(g ->> 'etiqueta' || ':' || (g ->> 'analisis') || ':' || (g ->> 'kg') || ':' || (g -> 'valores' ->> 'humedad') || ':' || (g -> 'valores' ->> 'dano_mayor'), ' ')
         from jsonb_array_elements(:'rq'::jsonb -> 'por_productor') g) = 'Juan E439 (PE-439A):2:508.50:7.82:7.54'
  and (select string_agg(g ->> 'etiqueta', ' ') from jsonb_array_elements(:'rq'::jsonb -> 'por_zona') g) = 'Zona E439 Norte'
  and :'rq'::jsonb -> 'total' ->> 'etiqueta' = 'Total' and (:'rq'::jsonb -> 'total' ->> 'kg')::numeric = 508.5,
  'resumen de calidad: promedio ponderado por kg por productor, zona y total, con los análisis que valen');

-- Microlotes de Juan: 1 pendiente (999 kg), 1 retenido (208,5 kg) y 1 liberado (300 kg), en ese orden; la hoja de retenidos.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.resumen('microlotes', current_date - 30, current_date, :'juan') as rml \gset
select pg_temp.resumen('liquidaciones', current_date - 30, current_date, null, 'zona e439 sur') as rls \gset
reset role;
select pg_temp.verificar((select string_agg(e ->> 'estado' || ':' || (e ->> 'microlotes') || ':' || (e ->> 'kg'), ' ' order by o)
    from jsonb_array_elements(:'rml'::jsonb -> 'por_estado') with ordinality x(e, o)) = 'pendiente_laboratorio:1:999.00 retenido:1:208.50 liberado:1:300.00'
  and (:'rml'::jsonb ->> 'total_retenidos')::int = 1 and :'rml'::jsonb -> 'retenidos' -> 0 ->> 'codigo' = 'ML-943901-2',
  'resumen de microlotes: por estado en el orden del trámite y los retenidos');
select pg_temp.verificar((select string_agg(t ->> 'estado' || ':' || (t ->> 'moneda') || ':' || (t ->> 'liquidaciones') || ':' || (t ->> 'kg') || ':' || (t ->> 'bruto') || ':' || (t ->> 'importe'), ' ' order by o)
    from jsonb_array_elements(:'rls'::jsonb -> 'totales') with ordinality x(t, o)) = 'en_revision:BOB:1:150.00:1044.00:1044.00 anulada:USD:1:150.00:50.00:50.00',
  'resumen de liquidaciones de la zona Sur: por estado y moneda (en revisión 1.044,00 Bs; anulada 50,00 USD)');

-- Saldos y pagos de Juan (tesorería): 200,00 USD en el tramo de 16 a 30 días, vencidos; 696,00 Bs a favor.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.resumen('saldos', null, null, null, 'Zona E439 Norte') as rsa \gset
select pg_temp.resumen('pagos', current_date - 30, current_date, :'juan') as rpj \gset
select pg_temp.resumen('pagos', current_date - 30, current_date, :'ana') as rpa \gset
select pg_temp.verificar(pg_temp.error_de($$select pg_temp.resumen('recepcion', current_date - 30, current_date)$$) like '42501 Los reportes de recepción%'
  and pg_temp.error_de($$select pg_temp.resumen('liquidaciones', current_date - 30, current_date)$$) like '42501 El reporte de liquidaciones%',
  'tesorería: el resumen de recepción y el de liquidaciones se niegan');
reset role;
select pg_temp.verificar((select string_agg(m ->> 'moneda' || ':' || (m ->> 'por_pagar_cts') || ':' || (m ->> 'a_favor_cts') || ':' || (m ->> 'neto_cts') || ':'
      || (m ->> 'vencido_cts') || ':' || (m ->> 'vencidas') || ':' || (m ->> 'vence_semana_cts')
      || ':' || (select string_agg(t ->> 'id' || '=' || (t ->> 'cuentas') || '/' || (t ->> 'saldo_cts'), ',' order by o) from jsonb_array_elements(m -> 'tramos') with ordinality y(t, o)), ' ')
    from jsonb_array_elements(:'rsa'::jsonb -> 'por_moneda') m)
  = 'BOB:0:69600:-69600:0:0:0:0-15=0/0,16-30=0/0,31-60=0/0,61-90=0/0,90+=0/0 USD:20000:0:20000:20000:1:0:0-15=0/0,16-30=1/20000,31-60=0/0,61-90=0/0,90+=0/0'
  and (select string_agg(p ->> 'codigo' || '/' || (p ->> 'moneda') || ':' || (p ->> 'por_pagar_cts') || ':' || (p ->> 'a_favor_cts') || ':' || (p ->> 'neto_cts') || ':'
      || (p ->> 'vencido_cts') || ':' || coalesce(p ->> 'mas_antigua', '-'), ' ' order by o) from jsonb_array_elements(:'rsa'::jsonb -> 'por_productor') with ordinality x(p, o))
    = 'PE-439A/USD:20000:0:20000:20000:20 PE-439A/BOB:0:69600:-69600:0:-',
  'resumen de saldos: por moneda con antigüedad, vencido y a favor; por productor (lo vencido primero)');
select pg_temp.verificar((select string_agg(m ->> 'medio' || ':' || (m ->> 'moneda') || ':' || (m ->> 'pagos') || ':' || (m ->> 'anticipos') || ':' || (m ->> 'monto_cts')
      || ':' || (m ->> 'aplicado_cts') || ':' || (m ->> 'disponible_cts'), ' ' order by o) from jsonb_array_elements(:'rpj'::jsonb -> 'por_medio') with ordinality x(m, o))
    = 'efectivo:BOB:0:1:69600:0:69600 transferencia:USD:1:0:10000:10000:0'
  and jsonb_array_length(:'rpa'::jsonb -> 'por_medio') = 0 and (:'rpa'::jsonb ->> 'total_filas')::int = 1,
  'resumen de pagos por medio: el cheque anulado de Ana no suma (pero sale en el detalle)');
-- Tramos de antigüedad y vencimiento (dias_vencida = hoy − vence_el).
select pg_temp.verificar((select string_agg(public.acopio_tramo_antiguedad(d), ',' order by o) from unnest(array[0, 15, 16, 30, 31, 60, 61, 90, 91, 400]) with ordinality x(d, o))
    = '0-15,0-15,16-30,16-30,31-60,31-60,61-90,61-90,90+,90+'
  and (select string_agg(public.acopio_vencimiento(d), ',' order by o) from unnest(array[null, 5, 1, 0, -6, -7]::int[]) with ordinality x(d, o))
    = 'sin_plazo,vencida,vencida,vence_semana,vence_semana,por_vencer',
  'tramos de antigüedad (0–15, 16–30, 31–60, 61–90, más de 90) y vencimiento de la semana (de hoy a 6 días)');

-- Tope de filas: con un tope de 1, el detalle de Juan (2 boletas) se niega con «acote el período»; el resumen no tiene tope.
create or replace function public.acopio_max_filas_reporte()
returns integer language sql immutable
set search_path = public as $$
  select 1
$$;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reporte_acopio_recepcion(current_date - 30, current_date, %L)', :'juan'))
    = '54000 El reporte tiene más de 1 filas: acote el período o los filtros.'
  and jsonb_array_length(public.reporte_acopio_recepcion(current_date, current_date, :'juan')) = 1
  and (pg_temp.resumen('recepcion', current_date - 30, current_date, :'juan') ->> 'total_filas')::int = 2,
  'tope de filas del detalle: más filas se niegan (54000, acote el período); el resumen sigue');
reset role;
create or replace function public.acopio_max_filas_reporte()
returns integer language sql immutable
set search_path = public as $$
  select 100000
$$;
select pg_temp.verificar(public.acopio_max_filas_reporte() = 100000, 'el tope vuelve a 100.000 filas');

-- 11 · Tablero (diferencias con el de antes): +508,5 kg hoy (1 boleta); +1.507,5 kg en 7 días (2 boletas; la de hace 10 días
-- no entra); +1 pendiente (999 kg); +1 retenido (208,5 kg); +1 liquidación en revisión; USD +200,00 por pagar y +1
-- vencida; BOB +696,00 a favor.
select pg_temp.como(:'adm');
set role authenticated;
select public.tablero_acopio() as despues \gset
reset role;
create function pg_temp.dif(a jsonb, b jsonb, ruta text[]) returns numeric language sql as $$
  select coalesce((b #>> ruta)::numeric, 0) - coalesce((a #>> ruta)::numeric, 0)
$$;
create function pg_temp.moneda(j jsonb, m text, k text) returns numeric language sql as $$
  select coalesce((select (e ->> k)::numeric from jsonb_array_elements(j -> 'pagos' -> 'saldos') e where e ->> 'moneda' = m), 0)
$$;
select pg_temp.verificar(pg_temp.dif(:'antes', :'despues', '{recepcion,kg_hoy}') = 508.5 and pg_temp.dif(:'antes', :'despues', '{recepcion,boletas_hoy}') = 1
  and pg_temp.dif(:'antes', :'despues', '{recepcion,kg_semana}') = 1507.5 and pg_temp.dif(:'antes', :'despues', '{recepcion,boletas_semana}') = 2
  and pg_temp.dif(:'antes', :'despues', '{recepcion,pendientes_laboratorio}') = 1 and pg_temp.dif(:'antes', :'despues', '{recepcion,kg_pendientes}') = 999
  and pg_temp.dif(:'antes', :'despues', '{recepcion,retenidos}') = 1 and pg_temp.dif(:'antes', :'despues', '{recepcion,kg_retenidos}') = 208.5,
  'tablero de recepción: +508,5 kg hoy, +1.507,5 kg en 7 días, +1 pendiente de laboratorio (999 kg) y +1 retenido (208,5 kg)');
select pg_temp.verificar(pg_temp.dif(:'antes', :'despues', '{liquidaciones,en_revision}') = 1
  and pg_temp.moneda(:'despues', 'USD', 'por_pagar_cts') - pg_temp.moneda(:'antes', 'USD', 'por_pagar_cts') = 20000
  and pg_temp.moneda(:'despues', 'USD', 'vencidas') - pg_temp.moneda(:'antes', 'USD', 'vencidas') = 1
  and pg_temp.moneda(:'despues', 'BOB', 'a_favor_cts') - pg_temp.moneda(:'antes', 'BOB', 'a_favor_cts') = 69600,
  'tablero: +1 liquidación en revisión; +200,00 USD por pagar con 1 vencida más; +696,00 Bs a favor');
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar((select string_agg(k, ',' order by k) from jsonb_object_keys(public.tablero_acopio()) k) = 'recepcion', 'almacén: el tablero solo trae la recepción (sin saldos)');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select string_agg(k, ',' order by k) from jsonb_object_keys(public.tablero_acopio()) k) = 'pagos', 'tesorería: el tablero solo trae el saldo a pagar');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select string_agg(k, ',' order by k) from jsonb_object_keys(public.tablero_acopio()) k) = 'liquidaciones,pagos,recepcion', 'producción: las tres partes del tablero');
reset role;

-- 12 · Opciones de los filtros.
select pg_temp.como(:'tes');
set role authenticated;
select public.opciones_reportes_acopio() as op \gset
reset role;
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'op'::jsonb -> 'productores') e where e ->> 'codigo' like 'PE-439%') = 2
  and (select count(*) from jsonb_array_elements_text(:'op'::jsonb -> 'zonas') z where lower(z) like '%e439%') = 2
  and (select string_agg(e ->> 'codigo', ',') from jsonb_array_elements(:'op'::jsonb -> 'calibres') e where e ->> 'codigo' in ('C1', 'C2')) = 'C1,C2',
  'opciones: los 2 productores de prueba, sus 2 zonas (sin repetir) y los calibres del maní');

-- 13 · Nadie escribe con los reportes: siguen siendo lecturas (las tablas no cambiaron).
select pg_temp.verificar((select count(*) from public.boletas_acopio where numero between 943901 and 943904) = 4
  and (select count(*) from public.pagos_acopio where numero between 943901 and 943903) = 3, 'los datos de prueba siguen igual');

-- 13b · Dos microlotes con el análisis de su boleta cuentan UN análisis (Eva, zona propia; después del tablero).
insert into public.proveedores (codigo, nombre, documento, zona, municipio) values ('PE-439C', 'Eva E439', '439003', 'Zona E439 Este', 'Monteagudo')
  returning id as eva \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (943905, current_date, :'eva', :'mani', 6, 300.9, 0.15, 0.15, 0.9) returning id as b5 \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, clase_id, estado, requiere_laboratorio)
values ('ML-943905-1', :'b5', 1, :'eva', 100, :'c1', 'liberado', false), ('ML-943905-2', :'b5', 2, :'eva', 200, :'c1', 'liberado', false);
insert into public.analisis_calidad_acopio (boleta_id) values (:'b5') returning id as a5 \gset
insert into public.valores_calidad_acopio (analisis_id, rubro, nombre, unidad, valor, orden) values (:'a5', 'humedad', 'Humedad', '%', 8, 1);
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.resumen('calidad', current_date - 30, current_date, :'eva') as re \gset
reset role;
select pg_temp.verificar((:'re'::jsonb ->> 'total_filas')::int = 2
  and (select g ->> 'analisis' || ':' || (g ->> 'kg') || ':' || (g -> 'valores' ->> 'humedad') from jsonb_array_elements(:'re'::jsonb -> 'por_productor') g) = '1:300.00:8.00'
  and (:'re'::jsonb -> 'total' ->> 'analisis')::int = 1,
  'calidad: dos microlotes con el análisis de su boleta = 1 análisis y 300 kg');

-- 14 · Apagado otra vez: todo se niega y la tabla de permisos queda en false.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = '' and pg_temp.reportes_que_ve() = ''
  and pg_temp.error_de($$select public.tablero_acopio()$$) like '42501 El acopio no está activo%', 'apagado: nada se ve');
reset role;
