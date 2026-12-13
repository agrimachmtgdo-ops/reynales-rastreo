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
\set todos 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,configura,decide_microlotes,libera_fuera_limite,prepara_liquidaciones,registra_boletas,registra_calidad,registra_pagos,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos'
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = :'todos', 'administrador: todo');
select pg_temp.verificar(pg_temp.reportes_que_ve() = 'recepcion,calidad,microlotes,liquidaciones,pagos,saldos', 'administrador: los seis reportes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos())
  = 'activo,anula_boletas,anula_pagos,aprueba_liquidaciones,cambia_precios,carga_productores,decide_microlotes,prepara_liquidaciones,reportes.calidad,reportes.liquidaciones,reportes.microlotes,reportes.pagos,reportes.recepcion,reportes.saldos,retiene_microlotes,ve_acopio,ve_liquidaciones,ve_pagos',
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
create temp table r_rec as select * from public.reporte_acopio_recepcion(current_date - 30, current_date) where codigo_productor like 'PE-439%';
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
select pg_temp.verificar((select count(*) = 2 and sum(neto_kg) = 1507.5 from public.reporte_acopio_recepcion(current_date - 30, current_date, :'juan')),
  'filtro de productor: Juan, 2 boletas y 1.507,5 kg');
select pg_temp.verificar((select count(*) = 2 and sum(neto_kg) = 300 from public.reporte_acopio_recepcion(current_date - 30, current_date, null, 'ZONA E439 sur')),
  'filtro de zona (sin importar mayúsculas ni espacios): Sur, la boleta válida y la anulada de Ana');
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from public.reporte_acopio_recepcion(current_date - 30, current_date, null, null, :'c2')
   where codigo_productor like 'PE-439%') = '943901,943903',
  'filtro de calibre C2: solo las boletas con un microlote C2 sin anular');
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from public.reporte_acopio_recepcion(current_date - 5, current_date - 1)
   where codigo_productor like 'PE-439%') = '943902,943904', 'rango de fechas: solo ayer (la válida y la anulada)');
select pg_temp.verificar(pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date, current_date - 1)$$) = 'P0001 La fecha «desde» es posterior a «hasta».'
  and pg_temp.error_de($$select * from public.reporte_acopio_recepcion(null, current_date)$$) = 'P0001 Elija el rango de fechas del reporte (desde y hasta).'
  and pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date - 900, current_date)$$) = 'P0001 El rango del reporte va hasta 800 días: acórtelo.',
  'el rango de fechas se valida');
reset role;

-- 6 · Microlotes y aflatoxina.
select pg_temp.como(:'pro');
set role authenticated;
create temp table r_ml as select * from public.reporte_acopio_microlotes(current_date - 30, current_date) where codigo_productor like 'PE-439%';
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
create temp table r_cal as select * from public.reporte_acopio_calidad(current_date - 30, current_date) where codigo_productor like 'PE-439%';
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
select pg_temp.verificar((select count(*) = 2 and bool_and(microlote = 'ML-943901-2') from public.reporte_acopio_calidad(current_date - 30, current_date, null, null, :'c2')
   where codigo_productor = 'PE-439A'), 'calidad con filtro de calibre C2: solo el microlote C2 de Juan');
reset role;

-- 8 · Liquidaciones por período y estado.
select pg_temp.como(:'pro');
set role authenticated;
create temp table r_liq as select * from public.reporte_acopio_liquidaciones(current_date - 30, current_date) where codigo_productor like 'PE-439%';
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
select pg_temp.verificar((select string_agg(numero::text, ',' order by numero) from public.reporte_acopio_liquidaciones(current_date - 30, current_date, null, null, :'c1')
   where codigo_productor like 'PE-439%') = '943901'
  and (select string_agg(numero::text, ',' order by numero) from public.reporte_acopio_liquidaciones(current_date - 30, current_date, null, 'zona e439 sur')
   where codigo_productor like 'PE-439%') = '943902,943903'
  and (select count(*) from public.reporte_acopio_liquidaciones(current_date - 1, current_date) where codigo_productor like 'PE-439%') = 1,
  'filtros de liquidaciones: calibre C1 → L1; zona Sur → L2 y L3; desde ayer → solo L1');
reset role;

-- 9 · Pagos por período y medio (tesorería).
select pg_temp.como(:'tes');
set role authenticated;
create temp table r_pag as select * from public.reporte_acopio_pagos(current_date - 30, current_date) where codigo_productor like 'PE-439%';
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
create temp table r_sal as select * from public.reporte_acopio_saldos() where codigo_productor like 'PE-439%';
reset role;
select pg_temp.verificar((select string_agg(tipo || ':' || numero || ':' || moneda || ':' || saldo_cts || ':' || dias_antiguedad || ':' || coalesce(dias_vencida::text, '-'), ' '
    order by tipo, numero) from r_sal) = 'a_favor:943902:BOB:69600:0:- cuenta:943901:USD:20000:20:5',
  'saldos: L-943901 debe 200,00 USD, aprobada hace 20 días y vencida hace 5; anticipo de 696,00 Bs a favor de la empresa (L2 sin aprobar y el pago anulado no cuentan)');
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) from public.reporte_acopio_saldos(:'ana')) = 0
  and (select count(*) from public.reporte_acopio_saldos(null, 'Zona E439 Norte')) = 2, 'filtros de saldos: Ana sin saldo; zona Norte, las 2 filas de Juan');
reset role;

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

-- 14 · Apagado otra vez: todo se niega y la tabla de permisos queda en false.
select pg_temp.como(:'adm');
set role authenticated;
select public.cambiar_modulo('acopio', false) \g /dev/null
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = '' and pg_temp.reportes_que_ve() = ''
  and pg_temp.error_de($$select public.tablero_acopio()$$) like '42501 El acopio no está activo%', 'apagado: nada se ve');
reset role;
