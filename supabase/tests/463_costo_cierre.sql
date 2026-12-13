-- Etapa 2B: costo de cierre mensual (cargar, conciliar, aprobar, versiones), quién lo ve, piso frente al costo
-- y capacidad medida de las líneas estimadas desde el último corte quincenal aprobado.
-- Todo en una transacción que se revierte: no deja datos.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.codigo_error(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.codigo_error(text) to authenticated, anon;

insert into auth.users (email) values ('fin463@reynales.test') returning id as fin \gset
insert into auth.users (email) values ('con463@reynales.test') returning id as con \gset
insert into auth.users (email) values ('ger463@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('log463@reynales.test') returning id as log \gset
insert into auth.users (email) values ('com463@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id in (:'fin', :'con');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
select date_trunc('month', :'hoy'::date)::date as mes \gset
insert into public.ubicaciones (nombre, ciudad, tipo, lat, lon) values ('Planta 463', 'Yacuiba', 'fabrica', -22.0, -63.68) returning id as planta \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 463', 'terminado', 'HT', true, 180) returning id as prod \gset
insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde)
values (:'prod', 'FCA', :'planta', 430, 395, :'hoy'::date - 30);

-- ---------------------------------------------------------------------------
-- Carga (Administración Financiera)
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error(format(
  'select public.cargar_costo_cierre(%L, %L, %L, 300, 20, 30, 15, 10, 5, 1000, 6.96, null)', :'mes', :'planta', :'prod')) like '42501%',
  'logística no carga costos de cierre');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'fin', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error(format(
  'select public.cargar_costo_cierre(%L, %L, %L, 300, 20, 30, 15, 10, 5, null, null, null)', (:'mes'::date + 1), :'planta', :'prod')) like '%día 1%',
  'el mes va con día 1');
select pg_temp.verificar(pg_temp.codigo_error(format(
  'select public.cargar_costo_cierre(%L, %L, %L, -1, 20, 30, 15, 10, 5, null, null, null)', :'mes', :'planta', :'prod')) like '%negativo%',
  'ningún componente negativo');
select pg_temp.verificar(pg_temp.codigo_error(format(
  'select public.cargar_costo_cierre(%L, %L, %L, 0, 0, 0, 0, 0, 0, null, null, null)', :'mes', :'planta', :'prod')) like '%mayor que cero%',
  'el costo debe ser mayor que cero');
select public.cargar_costo_cierre(:'mes', :'planta', :'prod', 300, 20, 30, 15, 10, 5, 1000, 6.96, 'Primera carga') as v1 \gset
-- Corregir el borrador propio no crea otra versión.
select pg_temp.verificar(public.cargar_costo_cierre(:'mes', :'planta', :'prod', 310, 20, 30, 15, 10, 5, 1000, 6.96, 'Corregido') = :'v1',
  'corregir el borrador propio usa la misma fila');
select pg_temp.verificar((select version = 1 and estado = 'borrador' and costo_usd_t = 390 and cargado_por = :'fin'
                            from public.costos_cierre where id = :'v1'),
  'costo_usd_t = suma de los seis componentes (310+20+30+15+10+5 = 390)');
-- Sin insert ni update directo.
select pg_temp.verificar(pg_temp.codigo_error(format('update public.costos_cierre set otros = 0 where id = %L', :'v1')) like '42501%',
  'sin update directo para authenticated');
select pg_temp.verificar(pg_temp.codigo_error(format(
  'insert into public.costos_cierre (mes, lugar_id, producto_id, otros) values (%L, %L, %L, 1)', :'mes', :'planta', :'prod')) like '42501%',
  'sin insert directo para authenticated');
-- Quien cargó no concilia.
select pg_temp.verificar(pg_temp.codigo_error(format('select public.conciliar_costo_cierre(%L, true, null)', :'v1')) like '%Concilia otra persona de administración%',
  'quien cargó no puede conciliar');
reset role;

-- ---------------------------------------------------------------------------
-- Quién lo ve
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_cierre) = 0, 'logística no lee costos_cierre');
select pg_temp.verificar(pg_temp.codigo_error(format('select public.datos_mes_costo(%L, %L, %L)', :'prod', :'planta', :'mes')) like '42501%',
  'logística no recibe los datos del mes');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_cierre) = 0, 'comercial no lee costos_cierre');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.codigo_error('select count(*) from public.costos_cierre') like '42501%', 'anon sin acceso a la tabla');
select pg_temp.verificar(pg_temp.codigo_error(format('select * from public.costo_cierre_vigente(%L, null)', :'prod')) like '42501%',
  'anon no ejecuta costo_cierre_vigente');
reset role;

-- ---------------------------------------------------------------------------
-- Aprobar sin conciliar, conciliar, aprobar
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error(format('select public.aprobar_costo_cierre(%L, true, null)', :'v1')) like '%conciliado%',
  'no se aprueba sin conciliar');
select pg_temp.verificar(pg_temp.codigo_error(format('select public.conciliar_costo_cierre(%L, true, null)', :'v1')) like '42501%',
  'gerencia no concilia (es de administración)');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error(format('select public.conciliar_costo_cierre(%L, false, null)', :'v1')) like '%por qué%',
  'devolver pide comentario');
select public.conciliar_costo_cierre(:'v1', true, null);
select pg_temp.verificar((select estado = 'conciliado' and conciliado_por = :'con' from public.costos_cierre where id = :'v1'),
  'otra persona de administración concilia');
-- Hay gerencia activa: administración no aprueba.
select pg_temp.verificar(pg_temp.codigo_error(format('select public.aprobar_costo_cierre(%L, true, %L)', :'v1', 'sin gerente')) like '42501%',
  'con gerencia activa, administración no aprueba');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_costo_cierre(:'v1', true, null);
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'ger' from public.costos_cierre where id = :'v1'), 'gerencia aprueba la versión 1');
select pg_temp.verificar((select mes = :'mes'::date and version = 1 and costo_usd_t = 390 from public.costo_cierre_vigente(:'prod', :'planta')),
  'costo_cierre_vigente devuelve el aprobado para gerencia');
-- Piso 395 ≥ costo 390: sin aviso.
select pg_temp.verificar((select not debajo and piso_usd_t = 395 and incoterm = 'FCA' from public.piso_frente_costo() where producto_id = :'prod'),
  'piso 395 sobre el costo 390: sin aviso');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.costo_cierre_vigente(:'prod', :'planta')) = 0,
  'logística no recibe costo en costo_cierre_vigente');
select pg_temp.verificar((select count(*) from public.piso_frente_costo()) = 0, 'logística no recibe el aviso de piso frente al costo');
reset role;

-- ---------------------------------------------------------------------------
-- Versión 2: reemplaza a la 1 al aprobarse
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_costo_cierre(:'mes', :'planta', :'prod', 330, 25, 30, 15, 10, 5, 1000, 6.96, 'Factura de energía tardía') as v2 \gset
select pg_temp.verificar((select version = 2 and estado = 'borrador' from public.costos_cierre where id = :'v2'), 'la corrección es la versión 2');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'fin', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error(format(
  'select public.cargar_costo_cierre(%L, %L, %L, 1, 1, 1, 1, 1, 1, null, null, null)', :'mes', :'planta', :'prod')) like '%otra persona%',
  'no se pisa el borrador de otra persona');
select public.conciliar_costo_cierre(:'v2', true, 'Cuadra con facturas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_costo_cierre(:'v2', true, null);
select pg_temp.verificar((select estado from public.costos_cierre where id = :'v1') = 'reemplazado', 'al aprobar la versión 2 la 1 queda reemplazada');
select pg_temp.verificar((select version = 2 and costo_usd_t = 415 from public.costo_cierre_vigente(:'prod', :'planta')), 'el vigente es la versión 2 (415)');
-- Piso 395 < costo 415: aviso; luego gerencia fija un piso nuevo (no cambia solo).
select pg_temp.verificar((select debajo from public.piso_frente_costo() where producto_id = :'prod'), 'piso 395 bajo el costo 415: aviso');
select public.fijar_precio_referencia(:'prod', 'FCA', :'planta', 430, 425, :'hoy'::date, null, 'Costo de cierre prueba');
select pg_temp.verificar((select not debajo and piso_usd_t = 425 from public.piso_frente_costo() where producto_id = :'prod'),
  'con el piso nuevo (425) ya no hay aviso');
reset role;

-- ---------------------------------------------------------------------------
-- Sin gerencia activa: administración aprueba con motivo
-- ---------------------------------------------------------------------------
-- (Se apaga toda gerencia activa de la base, también la de otras pruebas; la transacción se revierte.)
create temp table gerencia_463 as select id from public.usuarios where activo and 'gerencia' = any (perfiles);
update public.usuarios set activo = false where id in (select id from gerencia_463);
select set_config('request.jwt.claims', json_build_object('sub', :'fin', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cargar_costo_cierre((:'mes'::date - interval '1 month')::date, :'planta', :'prod', 300, 20, 30, 15, 10, 5, null, null, null) as v3 \gset
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'con', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.conciliar_costo_cierre(:'v3', true, null);
select pg_temp.verificar(pg_temp.codigo_error(format('select public.aprobar_costo_cierre(%L, true, null)', :'v3')) like '%motivo%',
  'sin gerencia activa, administración aprueba solo con motivo');
select public.aprobar_costo_cierre(:'v3', true, 'Gerente de viaje');
select pg_temp.verificar((select estado = 'aprobado' and motivo_aprobacion = 'Gerente de viaje' from public.costos_cierre where id = :'v3'),
  'aprobado por administración con motivo');
-- El vigente sigue siendo el del mes más reciente.
select pg_temp.verificar((select mes = :'mes'::date from public.costo_cierre_vigente(:'prod', :'planta')), 'vigente = mes más reciente aprobado');
reset role;
update public.usuarios set activo = true where id in (select id from gerencia_463);

-- ---------------------------------------------------------------------------
-- Datos del mes y capacidad medida de la línea estimada (corte quincenal)
-- ---------------------------------------------------------------------------
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion)
values ('harina_costo_prueba', 'Harina 463', 463, false, :'prod', 2500, 'estimado') returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, producto_id, capacidad_kg_h)
values ('pesada_costo_prueba', 'Pesada 463', 464, :'prod', 2000) returning id as lpes \gset

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select not medida and fuente = 'corte' and kg_h_medido is null and turnos = 0
                            from public.capacidad_medida_lineas() where linea_id = :'lin'),
  'línea estimada sin corte aprobado: sin medir, fuente corte');
select pg_temp.verificar((select fuente = 'turnos' and corte_desde is null from public.capacidad_medida_lineas() where linea_id = :'lpes'),
  'línea que pesa: fuente turnos (como antes)');
reset role;

set session_replication_role = replica;
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, horas_extrusora, estimado_kg, real_kg, factor_actual, estado, aprobado_en, aprobado_por)
values (:'lin', :'mes', :'mes'::date + 14, :'mes'::timestamptz, 35, 87500, 80000, 1.00, 'aprobado', now(), :'ger');
-- Un corte más nuevo sin aprobar no cuenta.
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, horas_extrusora, estimado_kg, real_kg, factor_actual)
values (:'lin', :'mes'::date + 15, (:'mes'::date + interval '1 month - 1 day')::date, :'mes'::timestamptz + interval '15 days', 50, 100000, 10000, 1.00);
set session_replication_role = origin;

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select medida and fuente = 'corte' and turnos = 0 and kg_producidos = 80000 and horas_efectivas = 35
                                 and kg_h_medido = 2285.7 and corte_desde = :'mes'::date and capacidad_kg_h = 2500
                            from public.capacidad_medida_lineas() where linea_id = :'lin'),
  'harina integral: 80.000 kg ÷ 35 h del corte aprobado = 2.285,7 kg/h (el corte sin aprobar no cuenta)');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'fin', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select (d ->> 'cortes_kg')::numeric = 80000 and jsonb_array_length(d -> 'cortes') = 1
                                 and (d ->> 'turnos_aprobados')::int = 0 and jsonb_array_length(d -> 'lineas') = 2
                            from (select public.datos_mes_costo(:'prod', :'planta', :'mes') as d) x),
  'datos del mes: toneladas de los cortes aprobados y las líneas del producto');
reset role;

rollback;
