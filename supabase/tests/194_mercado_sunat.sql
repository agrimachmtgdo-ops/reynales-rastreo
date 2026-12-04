-- Precios → Mercado (M1): tablas de importaciones de la SUNAT, permisos y funciones de la lectura.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm194@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger194@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com194@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm194@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

-- Parámetros iniciales.
set role service_role;
select public.mercado_parametros() as p \gset
reset role;
select pg_temp.verificar((:'p'::jsonb -> 'subpartidas') = '["1208100000","1201900000"]'::jsonb, 'vigila harina de soya y soya en grano');
select pg_temp.verificar((:'p'::jsonb -> 'aduanas') = '["262"]'::jsonb, 'solo la aduana de Desaguadero');
select pg_temp.verificar((:'p'::jsonb -> 'leidos') = '[]'::jsonb, 'al inicio no hay archivos leídos');

-- Guardar declaraciones e ítems (como la función).
set role service_role;
select public.mercado_guardar_importaciones('ma23291126.zip', '[
  {"aduana":"262","anio":"26","numero":"012345","serie":1,"fecha_numeracion":"2026-11-26","fecha_llegada":"2026-11-26",
   "importador_ruc":"20609017121","importador":"ALIMENTOS Y INDUSTRIAS APAZA","pais_origen":"BO","pais_adquisicion":"BO",
   "subpartida":"1208100000","desc_comercial":"HARINA DE SOYA","desc_otros":"HARINA INTEGRAL EXTRUSADA DE SOYA",
   "fob_usd":56840,"flete_usd":1160,"seguro_usd":710.5,"peso_neto_kg":116000,"peso_bruto_kg":116500,"cantidad":116,"unidad":"TM","bultos":2320},
  {"aduana":"262","anio":"26","numero":"012346","serie":1,"fecha_numeracion":"2026-11-27","subpartida":"1201900000",
   "fob_usd":40000,"peso_neto_kg":100000}]'::jsonb) as n \gset
select public.mercado_guardar_items('mb23291126.zip', '[
  {"aduana":"262","anio":"26","numero":"012345","sec_proveedor":1,"sec_factura":1,"item":"1","proveedor":"INDUSTRIAS CAICO",
   "subpartida":"1208100000","nombre_comercial":"HARINA INTEGRAL EXTRUSADA DE SOYA","marca":"CAICO","cantidad":116,"unidad":"TM",
   "fob_unitario_usd":490,"incoterm":"FCA","lugar_entrega":"EL ALTO"}]'::jsonb) as ni \gset
select public.mercado_registrar_lectura('23291126', 'ma23291126.zip', 'ma', true, 346204, 2, 16000, null) \g /dev/null
-- Repetir el mismo archivo no duplica: actualiza.
select public.mercado_guardar_importaciones('ma23291126.zip', '[
  {"aduana":"262","anio":"26","numero":"012345","serie":1,"fecha_numeracion":"2026-11-26","subpartida":"1208100000",
   "fob_usd":56000,"flete_usd":1160,"seguro_usd":710.5,"peso_neto_kg":116000}]'::jsonb) \g /dev/null
select public.mercado_parametros() as p2 \gset
reset role;
select pg_temp.verificar(:n = 2 and :ni = 1, 'guarda declaraciones e ítems');
select pg_temp.verificar((select count(*) from public.mercado_importaciones) = 2, 'un archivo repetido no duplica');
select pg_temp.verificar((select fob_usd = 56000 and cif_usd = 57870.5 from public.mercado_importaciones where numero = '012345'),
  'la repetición actualiza y el CIF se calcula (FOB + flete + seguro)');
select pg_temp.verificar((:'p2'::jsonb -> 'leidos') = '["ma23291126.zip"]'::jsonb, 'el archivo leído queda anotado y no se vuelve a leer');

-- Quién lee.
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.mercado_importaciones) = 2, 'comercial ve las importaciones');
select pg_temp.verificar((select count(*) from public.mercado_items) = 1, 'comercial ve los ítems');
select pg_temp.verificar((public.estado_mercado() ->> 'declaraciones')::int = 2, 'comercial ve el estado del mercado');
select pg_temp.verificar(pg_temp.error_de('insert into public.mercado_subpartidas (subpartida, nombre) values (''2304000000'', ''Torta'')') is not null,
  'comercial no puede cambiar las subpartidas');
select pg_temp.verificar(pg_temp.error_de('select public.mercado_guardar_importaciones(''x'', ''[]'')') is not null, 'el personal no puede guardar lecturas');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) from public.mercado_importaciones) = 2, 'gerencia ve las importaciones');
select pg_temp.como(:'adm');
select pg_temp.verificar((select count(*) from public.mercado_lecturas) = 1, 'administración ve la bitácora');
select pg_temp.verificar(pg_temp.error_de('delete from public.mercado_importaciones') is not null
  or (select count(*) from public.mercado_importaciones) = 2, 'ni el administrador borra datos de mercado desde el panel');
select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) from public.mercado_importaciones) = 0, 'almacén no ve el mercado');
select pg_temp.verificar(public.estado_mercado() is null, 'almacén no recibe el estado del mercado');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.mercado_importaciones') is not null, 'sin sesión no hay acceso');
reset role;

-- Aviso: una lectura fallida enciende la alerta; una correcta la apaga.
set role service_role;
select public.mercado_registrar_lectura(null, null, null, false, 0, 0, null, 'Aduanet no respondió') \g /dev/null
reset role;
set role authenticated;
select pg_temp.como(:'adm');
select pg_temp.verificar((public.estado_mercado() ->> 'alerta')::boolean, 'una lectura fallida enciende el aviso');
reset role;
set role service_role;
select public.mercado_registrar_lectura('30061226', 'ma30061226.zip', 'ma', true, 1, 0, 100, null) \g /dev/null
reset role;
set role authenticated;
select pg_temp.como(:'adm');
select pg_temp.verificar(not (public.estado_mercado() ->> 'alerta')::boolean, 'una lectura correcta apaga el aviso');
reset role;

-- Limpieza para las pruebas siguientes.
delete from public.mercado_items;
delete from public.mercado_importaciones;
delete from public.mercado_lecturas;
