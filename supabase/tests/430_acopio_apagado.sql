-- Fase 1 · A · En una base como la de Yacuiba el acopio queda APAGADO y no hace nada: el módulo está apagado, las
-- tablas no muestran filas, todas las funciones nuevas se niegan y los proveedores se guardan como siempre.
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

insert into auth.users (email) values ('adm430@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('pro430@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('ger430@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

-- 1 · El módulo está apagado; los demás quedan como estaban.
select pg_temp.verificar((select not activo from public.configuracion_modulos where modulo = 'acopio'), 'el módulo «acopio» queda apagado');
select pg_temp.verificar((select count(*) from public.configuracion_modulos where activo and modulo <> 'acopio')
  = (select count(*) from public.configuracion_modulos where modulo <> 'acopio'), 'los demás módulos siguen prendidos');
select pg_temp.verificar(not public.acopio_activo(), 'acopio_activo() dice que está apagado');
select pg_temp.verificar((select tipo_proveedor_id is null and producto_id is null and tara_saco_kg is null and siguiente_numero = 1
  from public.acopio_configuracion), 'la configuración del acopio viene vacía (sin datos inventados)');

-- 2 · Una boleta que existiera (puesta a mano) no se ve con el módulo apagado.
insert into public.productos (nombre, codigo, tipo_material) values ('Maní 430', 'M-430', 'materia_prima') returning id as mani \gset
insert into public.proveedores (codigo, nombre, documento) values ('PR-430', 'Productor 430', '430430') returning id as prov \gset
insert into public.boletas_acopio (numero, fecha, proveedor_id, producto_id, sacos, bruto_kg, tara_saco_kg, tara_saco_config_kg, tara_kg)
values (430, current_date, :'prov', :'mani', 2, 100, 0.2, 0.2, 0.4) returning id as bol \gset
insert into public.pesadas_boleta_acopio (boleta_id, numero, bruto_kg, sacos) values (:'bol', 1, 100, 2);

select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar((select count(*) from public.boletas_acopio) = 0, 'el personal no ve boletas con el módulo apagado');
select pg_temp.verificar((select count(*) from public.pesadas_boleta_acopio) = 0, 'ni sus pesadas');
select pg_temp.verificar((select count(*) from public.acopio_configuracion) = 0, 'ni la configuración del acopio');

-- 3 · Todas las funciones nuevas se niegan.
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_boleta_acopio('{}')$$) like '42501 El acopio no está activo en esta base.%',
  'registrar una boleta se niega');
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_revisar_productores('[{"nombre":"X","documento":"123"}]')$$) like '42501 El acopio no está activo%',
  'revisar una planilla de productores se niega');
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_importar_productores('[{"nombre":"X","documento":"123"}]')$$) like '42501 El acopio no está activo%',
  'importar productores se niega');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_boleta_acopio(%L, 'Prueba de anulación')$$, :'bol')) like '42501 El acopio no está activo%',
  'anular una boleta se niega');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_configuracion_acopio('{"tara_saco_kg":0.2}')$$) like '42501 El acopio no está activo%',
  'guardar la configuración del acopio se niega');
reset role;
select pg_temp.verificar((select anulada_en is null from public.boletas_acopio where id = :'bol'), 'la boleta no se tocó');
select pg_temp.verificar((select siguiente_numero = 1 and tara_saco_kg is null from public.acopio_configuracion), 'la configuración no se tocó');
select pg_temp.verificar((select count(*) from public.proveedores where documento = '123') = 0, 'no se creó ningún productor');

-- 4 · Proveedores como siempre: sin municipio, guardar_proveedor hace lo de antes.
select id as t_mp from public.tipos_proveedor where recepcion = 'materia_prima' order by nombre limit 1 \gset
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-431","nombre":"Proveedor 430","documento":"1.234.567","zona":"San Julián","telefono":"70000000"}',
  array[:'t_mp']::uuid[]) as p2 \gset
select public.guardar_proveedor(:'p2', '{"codigo":"PR-431","nombre":"Proveedor 430 bis","documento":"1.234.567","zona":"San Julián","telefono":"70000000"}',
  array[:'t_mp']::uuid[]) \g /dev/null
reset role;
select pg_temp.verificar((select nombre = 'Proveedor 430 bis' and municipio is null and documento = '1.234.567' and zona = 'San Julián'
  from public.proveedores where id = :'p2'), 'guardar_proveedor sin municipio guarda como antes');

-- 5 · Nada se lee sin sesión.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.boletas_acopio') like '42501%', 'anon no lee boletas');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.pesadas_boleta_acopio') like '42501%', 'anon no lee pesadas');
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.acopio_configuracion') like '42501%', 'anon no lee la configuración');
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_boleta_acopio('{}')$$) like '42501%', 'anon no registra boletas');
reset role;

select pg_temp.verificar(public.documento_normal(' 5.499.272-1a ') = '54992721A' and public.documento_normal(' - ') is null,
  'el CI o NIT se compara solo con letras y números');
select pg_temp.verificar(exists (select 1 from pg_indexes where schemaname = 'public' and tablename = 'proveedores'
  and indexname = 'proveedores_documento_normal_idx' and indexdef like '%documento_normal(documento)%'), 'índice del CI o NIT normalizado');
select pg_temp.verificar((select provolatile = 'i' from pg_proc where oid = 'public.documento_normal(text)'::regprocedure), 'documento_normal es inmutable (sirve para el índice)');
select pg_temp.verificar(not public.ve_acopio(), 'apagado: nadie ve el acopio');

-- Limpieza: la boleta puesta a mano se quita (la prueba 431 trabaja con el módulo prendido).
delete from public.boletas_acopio where id = :'bol';
delete from public.proveedores where id in (:'prov', :'p2');
delete from public.productos where id = :'mani';
