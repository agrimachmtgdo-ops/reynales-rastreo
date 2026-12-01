-- Crear misión en un solo paso: todo o nada.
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

insert into auth.users (email) values ('adm129@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com129@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais) values ('Cliente 129', 'PE') returning id as cli \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as prod from public.productos order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 129') returning id as t1 \gset
insert into public.transportistas (razon_social) values ('Trans 129 B') returning id as t2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 129') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1290AAA') returning id as v1 \gset

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_mision_completa(
  jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod',
                     'factura', 'F-129', 'tonelaje_objetivo', 29.5),
  jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', :'v1', 'toneladas_cargadas', 29.4),
  jsonb_build_object('transportista_id', :'t2', 'lugar_inicio', 'El Alto')) as r \gset
reset role;
select (:'r'::jsonb ->> 'id') as m1 \gset
select pg_temp.verificar((:'r'::jsonb ->> 'codigo') is not null, 'devuelve el código de la misión');
select pg_temp.verificar(
  (select count(*) from public.asignaciones where mision_id = :'m1' and tramo = 1 and toneladas_cargadas = 29.4) = 1
    and (select count(*) from public.tramos where mision_id = :'m1' and numero = 2 and transportista_id = :'t2') = 1
    and (select tonelaje_objetivo from public.misiones where id = :'m1') = 29.5,
  'crea misión, camión y tramo 2 juntos');

-- Si el camión falla (vehículo inexistente), no queda la misión a medias.
select count(*) as antes from public.misiones \gset
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.crear_mision_completa(%L::jsonb, %L::jsonb)$$,
    jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod'),
    jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', gen_random_uuid()))) is not null,
  'un camión inválido da error');
reset role;
select pg_temp.verificar((select count(*) from public.misiones) = :antes, 'y no queda ninguna misión a medias');

-- Las reglas de siempre: el comercial no crea misiones.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.crear_mision_completa(%L::jsonb, %L::jsonb)$$,
    jsonb_build_object('cliente_id', :'cli', 'origen_id', :'fab', 'destino_id', :'puno', 'producto_id', :'prod'),
    jsonb_build_object('transportista_id', :'t1', 'conductor_id', :'c1', 'vehiculo_id', :'v1'))) like '%row-level security%',
  'el comercial no puede crear misiones');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.crear_mision_completa(jsonb, jsonb, jsonb)', 'execute'),
  'un visitante no puede llamarla');
