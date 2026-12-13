-- Fase 1 · C · En una base como la de Yacuiba (módulo «acopio» apagado) los precios de compra y las liquidaciones no
-- hacen nada: las tablas no muestran filas, todas las funciones nuevas se niegan y las reglas vienen neutras (sin
-- precios, sin límites de calibre, sin rubro de conteo; solo el descuento por daño mayor de la regla del libro Excel).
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

insert into auth.users (email) values ('adm434@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('ger434@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('pro434@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

-- 1 · Apagado y reglas neutras.
select pg_temp.verificar(not public.acopio_activo(), 'el módulo «acopio» sigue apagado');
select pg_temp.verificar((select reclasificacion_metodo = 'conteo' and reclasificacion_tolerancia_pct = 5 and conteo_rubro is null and pendiente_bloquea
  and liquidacion_moneda = 'USD' and siguiente_liquidacion = 1 and tipo_cambio_max_dias = 7 from public.acopio_configuracion),
  'reglas por omisión: reclasificación por conteo con 5 % de tolerancia pero sin rubro de conteo (no reclasifica), pendiente bloquea, tipo de cambio con aviso pasados 7 días');
select pg_temp.verificar((select count(*) from public.acopio_precios) = 0 and (select count(*) from public.acopio_calibres_liquidacion) = 0,
  'no viene ningún precio ni límite de calibre');
select pg_temp.verificar((select string_agg(regla || ':' || activo || ':' || coalesce(umbral::text, '-') || ':' || coalesce(monto_kg::text, '-'), ',' order by orden)
  from public.acopio_descuentos) = 'dano_mayor:true:8.000:0.1000,dano_menor:false:-:-,impurezas_criticas:false:-:-',
  'descuentos: daño mayor > 8 % → 0,10 USD/kg (regla del libro); daño menor e impurezas críticas apagados y sin valores');
select pg_temp.verificar(not public.acopio_ve_liquidacion(), 'nadie ve liquidaciones con el módulo apagado');

-- 2 · Datos puestos a mano: no se ven con el módulo apagado.
insert into public.productos (nombre, codigo, tipo_material) values ('Maní 434', 'M-434', 'materia_prima') returning id as mani \gset
insert into public.proveedores (codigo, nombre, documento) values ('PR-434', 'Productor 434', '434434') returning id as prov \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (99434, current_date, :'prov', :'mani', 2, 100, 0.2, 0.2, 0.4) returning id as bol \gset
insert into public.microlotes_acopio (codigo, boleta_id, numero, proveedor_id, kg, estado, requiere_laboratorio)
values ('ML-099434-1', :'bol', 1, :'prov', 99.6, 'liberado', false) returning id as ml \gset
insert into public.acopio_precios (producto_id, moneda, precio_kg, vigente_desde, motivo) values (:'mani', 'USD', 1, current_date, 'Prueba 434') returning id as precio \gset
insert into public.liquidaciones_acopio (numero, proveedor_id, fecha, estado, moneda, tipo_cambio, tipo_cambio_fuente, tipo_cambio_motivo, total)
values (99434, :'prov', current_date, 'borrador', 'USD', 6.96, 'manual', 'Prueba 434', 99.6) returning id as liq \gset
insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote, reclasificacion, importe_bruto, importe, calculo)
values (:'liq', 1, :'ml', :'bol', 99.6, 'liberado', 'sin_regla', 99.6, 99.6, '{}');
insert into public.liquidaciones_acopio_eventos (liquidacion_id, evento, estado) values (:'liq', 'preparada', 'borrador');
insert into public.acopio_liquidacion_cambios (tipo, despues, motivo) values ('reglas', '{}', 'Prueba 434');
insert into public.liquidaciones_acopio_alertas (liquidacion_id, microlote_id, evento_microlote, estado_liquidado, estado_nuevo, estado_liquidacion, texto)
values (:'liq', :'ml', 'rechazado', 'liberado', 'rechazado', 'aprobada', 'Prueba 434') returning id as alerta \gset
insert into public.acopio_precios_pactados (boleta_id, precio_kg, moneda, motivo) values (:'bol', 1.5, 'USD', 'Prueba 434');

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_precios) = 0, 'el administrador no ve precios con el módulo apagado');
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio) = 0 and (select count(*) from public.lineas_liquidacion_acopio) = 0
  and (select count(*) from public.liquidaciones_acopio_eventos) = 0, 'ni liquidaciones, ni sus líneas, ni su historia');
select pg_temp.verificar((select count(*) from public.acopio_descuentos) = 0 and (select count(*) from public.acopio_calibres_liquidacion) = 0
  and (select count(*) from public.acopio_liquidacion_cambios) = 0, 'ni las reglas, ni los límites de calibre, ni la historia de cambios');
select pg_temp.verificar((select count(*) from public.liquidaciones_acopio_alertas) = 0 and (select count(*) from public.acopio_precios_pactados) = 0,
  'ni los avisos de las liquidaciones, ni los precios pactados de las boletas');
select pg_temp.verificar(pg_temp.error_de(format($$update public.liquidaciones_acopio set total = 1 where id = %L$$, :'liq')) like '42501%'
  and pg_temp.error_de($$delete from public.acopio_precios$$) like '42501%'
  and pg_temp.error_de($$update public.acopio_descuentos set activo = false$$) like '42501%',
  'authenticated solo lee: no escribe en las tablas nuevas');

-- 3 · Todas las funciones nuevas se niegan.
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_precio_acopio('{"moneda":"USD","precio_kg":1,"vigente_desde":"2027-01-01","motivo":"Prueba 434"}')$$)
  like '42501 El acopio no está activo en esta base.%', 'guardar un precio se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_precio_acopio(%L, current_date, 'Prueba 434')$$, :'precio'))
  like '42501 El acopio no está activo%', 'cerrar un precio se niega');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_reglas_liquidacion_acopio('{"pendiente_bloquea":false,"motivo":"Prueba 434"}')$$)
  like '42501 El acopio no está activo%', 'cambiar las reglas se niega');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_descuento_acopio('dano_mayor', '{"activo":false,"motivo":"Prueba 434"}')$$)
  like '42501 El acopio no está activo%', 'cambiar un descuento se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_calibre_liquidacion_acopio(%L, '{"limite_conteo":40,"motivo":"Prueba 434"}')$$, gen_random_uuid()))
  like '42501 El acopio no está activo%', 'cambiar un límite de calibre se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.previsualizar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'prov', :'bol'))
  like '42501 El acopio no está activo%', 'la vista previa se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.preparar_liquidacion_acopio(jsonb_build_object('proveedor_id', %L, 'boletas', jsonb_build_array(%L)))$$, :'prov', :'bol'))
  like '42501 El acopio no está activo%', 'preparar una liquidación se niega');
select pg_temp.verificar(pg_temp.error_de(format($$select public.enviar_liquidacion_acopio(%L)$$, :'liq')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.devolver_liquidacion_acopio(%L, 'Prueba 434')$$, :'liq')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.aprobar_liquidacion_acopio(%L)$$, :'liq')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.anular_liquidacion_acopio(%L, 'Prueba 434')$$, :'liq')) like '42501 El acopio no está activo%',
  'enviar, devolver, aprobar y anular se niegan');
select pg_temp.verificar(pg_temp.error_de(format($$select public.resolver_alerta_liquidacion_acopio(%s, 'Prueba 434')$$, :'alerta')) like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.guardar_precio_pactado_acopio(%L, '{"precio_kg":2,"moneda":"USD","motivo":"Prueba 434"}')$$, :'bol')) like '42501 El acopio no está activo%',
  'resolver un aviso y poner un precio pactado se niegan');
reset role;
select pg_temp.verificar((select estado = 'borrador' and total = 99.6 from public.liquidaciones_acopio where id = :'liq')
  and (select vigente_hasta is null from public.acopio_precios where id = :'precio'), 'la liquidación y el precio no se tocaron');

-- 4 · Nada se lee ni se ejecuta sin sesión.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_precios') like '42501%', 'anon no lee precios');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.liquidaciones_acopio') like '42501%', 'anon no lee liquidaciones');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.lineas_liquidacion_acopio') like '42501%', 'anon no lee líneas');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_descuentos') like '42501%', 'anon no lee descuentos');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_precios_pactados') like '42501%'
  and pg_temp.error_de('select count(*) from public.liquidaciones_acopio_alertas') like '42501%', 'anon no lee precios pactados ni avisos');
select pg_temp.verificar(pg_temp.error_de($$select public.preparar_liquidacion_acopio('{}')$$) like '42501%', 'anon no prepara liquidaciones');
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_ve_liquidacion()$$) like '42501%', 'anon no ejecuta ni la pregunta de permisos');
reset role;

-- 5 · Las reglas de la tabla valen también con el módulo apagado.
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.acopio_precios (producto_id, moneda, precio_kg, vigente_desde, vigente_hasta, motivo)
  values (%L, 'USD', 2, current_date - 10, current_date + 10, 'Se superpone')$$, :'mani')) like '23P01 Ya hay un precio de ese calibre vigente%',
  'dos precios del mismo calibre no se superponen (también escribiendo directo en la tabla)');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.acopio_precios (producto_id, moneda, precio_kg, vigente_desde, vigente_hasta, motivo)
  values (%L, 'EUR', 2, current_date - 10, current_date - 5, 'Otra moneda')$$, :'mani')) like '23514%', 'solo USD o BOB');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.lineas_liquidacion_acopio (liquidacion_id, orden, microlote_id, boleta_id, kg, estado_microlote,
  reclasificacion, importe_bruto, importe, calculo) values (%L, 2, %L, %L, 1, 'liberado', 'conforme', 1, 1, '{}')$$, :'liq', :'ml', :'bol')) like '23505%',
  'un microlote no va dos veces en una liquidación');
select pg_temp.verificar(pg_temp.error_de(format($$update public.liquidaciones_acopio set estado = 'anulada' where id = %L$$, :'liq'))
  like '23514 %liquidaciones_acopio_anulada%', 'una liquidación anulada lleva cuándo y motivo');
select pg_temp.verificar(pg_temp.error_de($$update public.acopio_descuentos set activo = true where regla = 'dano_menor'$$)
  like '23514 %acopio_descuentos_completo%', 'un descuento prendido tiene rubro, umbral y monto');
select pg_temp.verificar(pg_temp.error_de(format($$update public.liquidaciones_acopio set tipo_cambio_motivo = null where id = %L$$, :'liq'))
  like '23514 %liquidaciones_acopio_tipo_cambio%', 'un tipo de cambio escrito a mano lleva motivo');
select pg_temp.verificar(pg_temp.error_de(format($$update public.liquidaciones_acopio set tipo_cambio_fuente = 'tipos_cambio', tipo_cambio_motivo = null where id = %L$$, :'liq'))
  like '23514 %liquidaciones_acopio_tipo_cambio%', 'uno de la tabla de tipos de cambio lleva su fecha');

-- 6 · Descuentos por porcentaje de los kilos y pactados con un productor (20271209000100), con el módulo apagado.
select pg_temp.verificar((select bool_and(forma = 'monto_kg' and pct_por_punto is null) from public.acopio_descuentos),
  'los descuentos que ya estaban siguen como monto fijo por kg (no cambia nada)');
insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, vigente_desde, motivo)
values (:'prov', 'dano_menor', false, current_date, 'Prueba 434') returning id as dpac \gset
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.acopio_descuentos_pactados) = 0, 'el administrador no ve los descuentos pactados con el módulo apagado');
select pg_temp.verificar(pg_temp.error_de($$delete from public.acopio_descuentos_pactados$$) like '42501%', 'authenticated no escribe en los pactados');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio(jsonb_build_object('proveedor_id', %L, 'regla', 'dano_mayor', 'activo', false, 'vigente_desde', current_date, 'motivo', 'Prueba 434'))$$, :'prov'))
  like '42501 El acopio no está activo%'
  and pg_temp.error_de(format($$select public.cerrar_descuento_pactado_acopio(%L, current_date, 'Prueba 434')$$, :'dpac')) like '42501 El acopio no está activo%',
  'poner y cerrar un descuento pactado se niegan');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_descuentos_pactados') like '42501%'
  and pg_temp.error_de(format($$select public.guardar_descuento_pactado_acopio('{}')$$)) like '42501%', 'anon no lee ni pone descuentos pactados');
reset role;
select pg_temp.verificar(pg_temp.error_de($$update public.acopio_descuentos set forma = 'pct_kg_por_punto' where regla = 'dano_mayor'$$)
  like '23514 %acopio_descuentos_completo%', 'un descuento prendido como porcentaje lleva su porcentaje por punto');
select pg_temp.verificar(pg_temp.error_de($$update public.acopio_descuentos set forma = 'otra' where regla = 'dano_menor'$$) like '23514%'
  and pg_temp.error_de($$update public.acopio_descuentos set pct_por_punto = 0 where regla = 'dano_menor'$$) like '23514%'
  and pg_temp.error_de($$update public.acopio_descuentos set pct_por_punto = 100.001 where regla = 'dano_menor'$$) like '23514%',
  'forma conocida y porcentaje por punto de más de 0 a 100');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, vigente_desde, motivo)
  values (%L, 'dano_menor', false, current_date + 5, 'Se superpone')$$, :'prov')) like '23P01 El productor ya tiene un descuento pactado de esa regla vigente%',
  'dos pactados del mismo productor y regla no se superponen (también escribiendo directo en la tabla)');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, forma, umbral, vigente_desde, motivo)
  values (%L, 'dano_mayor', true, 'pct_kg_por_punto', 1, current_date, 'Sin porcentaje')$$, :'prov')) like '23514 %acopio_descuentos_pactados_completo%'
  and pg_temp.error_de(format($$insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, forma, umbral, pct_por_punto, vigente_desde, motivo)
  values (%L, 'dano_mayor', false, 'pct_kg_por_punto', 1, 1, current_date, 'Exento con valores')$$, :'prov')) like '23514 %acopio_descuentos_pactados_completo%'
  and pg_temp.error_de(format($$insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, forma, umbral, monto_kg, vigente_desde, motivo)
  values (%L, 'dano_mayor', true, 'monto_kg', 1, 0.1, current_date, 'Sin moneda')$$, :'prov')) like '23514 %acopio_descuentos_pactados_completo%',
  'un pactado lleva los valores de su forma, y uno exento no lleva valores');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.acopio_descuentos_pactados (proveedor_id, regla, activo, vigente_desde, motivo)
  values (%L, 'humedad', false, current_date, 'Otra regla')$$, :'prov')) like '23503%', 'solo las tres reglas de descuento');
select pg_temp.verificar(pg_temp.error_de($$insert into public.acopio_liquidacion_cambios (tipo, despues, motivo) values ('otra', '{}', 'Prueba 434')$$) like '23514%'
  and pg_temp.error_de($$insert into public.acopio_liquidacion_cambios (tipo, despues, motivo) values ('descuento_pactado', '{}', 'Prueba 434')$$) is null,
  'la historia acepta los cambios de descuentos pactados');
-- La cuenta en enteros (como redondeoLineaPct del panel): 1.000 kg × 1,20 USD con 3 % → 1.164,00; con 0 % igual que antes;
-- 10,005 con 0,000001 % da 10,004999… → 10,00 (sin redondear antes: un redondeo intermedio daría 10,01).
select pg_temp.verificar(public.acopio_redondeo_linea_pct(1200, 0, 0, 0, 3, 'USD', 6.96) = 1164.00
  and public.acopio_redondeo_linea_pct(55, -30, 0, 0, 0, 'USD', 6.96) = public.acopio_redondeo_linea(55, -30, 'USD', 6.96)
  and public.acopio_redondeo_linea_pct(10.005, 0, 0, 0, 0.000001, 'USD', 6.96) = 10.00
  and public.acopio_redondeo_linea_pct(100, 0, 0, 0, 100, 'USD', 6.96) = 0
  and public.acopio_redondeo_linea_pct(100, 0, 50, 0, 60, 'USD', 6.96) = 0
  and public.acopio_redondeo_linea_pct(0, 10000, 0, 30, 2.5, 'USD', 6.96) = 1396.55,
  'redondeo con porcentaje: una sola vez, en enteros, nunca menos de 0');

-- Limpieza: lo puesto a mano se quita (la prueba 435 trabaja con el módulo prendido).
delete from public.liquidaciones_acopio where id = :'liq';
delete from public.acopio_liquidacion_cambios;
delete from public.acopio_descuentos_pactados where proveedor_id = :'prov';
delete from public.acopio_precios where id = :'precio';
delete from public.acopio_precios_pactados where boleta_id = :'bol';
delete from public.microlotes_acopio where id = :'ml';
delete from public.boletas_acopio where id = :'bol';
delete from public.proveedores where id = :'prov';
delete from public.productos where id = :'mani';
