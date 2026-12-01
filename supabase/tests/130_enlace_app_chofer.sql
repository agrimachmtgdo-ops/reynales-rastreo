-- Enlace público de descarga de la app de choferes.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm130@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log130@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

-- Sin enlace guardado: anon recibe null.
set role anon;
select pg_temp.verificar((select enlace from public.enlace_app_chofer()) is null, 'sin enlace: anon recibe null');
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_enlace_app_chofer('https://x.test/a.apk')$q$) is not null, 'anon no puede fijar el enlace');
select pg_temp.verificar(pg_temp.error_de($q$select * from public.configuracion$q$) is not null
  or (select count(*) from public.configuracion) = 0, 'anon sigue sin leer configuracion');
reset role;

-- Logística no puede cambiarlo.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_enlace_app_chofer('https://x.test/a.apk')$q$) like 'Solo el administrador%', 'logística no fija el enlace');
reset role;

-- El administrador lo guarda; se rechazan enlaces no https o con espacios.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_enlace_app_chofer('http://x.test/a.apk')$q$) like 'El enlace debe%', 'rechaza http');
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_enlace_app_chofer('https://x.test/a b.apk')$q$) like 'El enlace debe%', 'rechaza espacios');
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_enlace_app_chofer('javascript:alert(1)')$q$) like 'El enlace debe%', 'rechaza javascript:');
select public.fijar_enlace_app_chofer('  https://expo.dev/artifacts/eas/prueba.apk  ');
reset role;

set role anon;
select pg_temp.verificar((select enlace from public.enlace_app_chofer()) = 'https://expo.dev/artifacts/eas/prueba.apk', 'anon lee el enlace guardado (sin espacios)');
reset role;

-- Vacío quita el enlace.
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_enlace_app_chofer('');
select pg_temp.verificar((select enlace from public.enlace_app_chofer()) is null, 'vacío quita el enlace');
reset role;

delete from auth.users where email in ('adm130@reynales.test', 'log130@reynales.test');
