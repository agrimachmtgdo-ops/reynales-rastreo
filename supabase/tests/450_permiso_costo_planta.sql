-- Permiso de los datos de costo de planta: administrador y gerencia; logística no (sigue viendo tarifas).
-- Usa los datos de la prueba 446 (turno N446 y lote HZ-446).
\set QUIET on
\pset tuples_only on
\pset format unaligned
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

insert into auth.users (email) values ('log450@reynales.test') returning id as log \gset
insert into auth.users (email) values ('adm450@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger450@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
select pg_temp.verificar((select rol = 'despacho' from public.usuarios where id = :'log'), 'el usuario de logística tiene rol despacho');

select t.id as turno from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id where p.nombre = 'N446' \gset
select id as lote from public.lotes_producidos where codigo = 'HZ-446' \gset
-- Una tarifa por ruta para comprobar que logística la sigue leyendo.
insert into public.tarifas_ruta (hasta_id, tarifa, tarifa_tipo)
select (select id from public.ubicaciones limit 1), 1450, (select clave from public.tipos_tarifa limit 1) returning id as tarifa \gset

select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.puede_ver_costos() and not public.puede_ver_costo_planta(), 'logística ve costos (flete) pero no los de planta');
select pg_temp.verificar(pg_temp.codigo_error(format('select public.turno_datos_costo(%L)', :'turno')) = '42501 Los datos para el costo los ven administración y gerencia.', 'logística: turno_datos_costo da 42501');
select pg_temp.verificar(pg_temp.codigo_error(format('select public.lote_datos_costo(%L)', :'lote')) = '42501 Los datos para el costo los ven administración y gerencia.', 'logística: lote_datos_costo da 42501');
select pg_temp.verificar(exists (select 1 from public.tarifas_ruta where id = :'tarifa'), 'logística sigue leyendo tarifas_ruta (puede_ver_costos no cambió)');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.turno_datos_costo(:'turno') ->> 'consumo_kg')::numeric = 10500 and (public.lote_datos_costo(:'lote') -> 'lote' ->> 'codigo') = 'HZ-446', 'administrador ve los datos del turno y del lote');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.turno_datos_costo(:'turno') ->> 'consumo_kg')::numeric = 10500 and (public.lote_datos_costo(:'lote') -> 'lote' ->> 'codigo') = 'HZ-446', 'gerencia ve los datos del turno y del lote');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.puede_ver_costo_planta()', 'execute') and has_function_privilege('authenticated', 'public.puede_ver_costo_planta()', 'execute'), 'puede_ver_costo_planta: sin anon, con sesión sí');
delete from public.tarifas_ruta where id = :'tarifa';
