-- Almacén · Fase C2b: lista de empaque del cliente, con el mismo PIN de los documentos.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm139@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 139', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.transportistas (razon_social) values ('Trans 139') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer Secreto 139') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1390ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1391ABC') returning id as v2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id) values (:'cli', :'fab', :'dst', :'har') returning id as m \gset
-- Camión 1: cerrado, con ticket, 2 lotes y 2 precintos. Camión 2: sin cerrar.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, fin_carga, ticket_balanza, toneladas_cargadas, sacos_contados, muestra_codigo, precinto)
  values (:'m', :'t1', :'c1', :'v1', now(), 'T-SECRETO', 29.04, 580, 'MT-139', 'P139-1,P139-2') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m', :'t1', :'c1', :'v2') returning id as a2 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
  values (:'a1', :'har', 'L139-A', 'saco_50', 400, 20000), (:'a1', :'har', 'L139-B', 'saco_50', 180, 9000),
         (:'a2', :'har', 'L139-C', 'saco_50', 100, 5000);
insert into public.precintos (numero, asignacion_id, posicion) values ('P139-1', :'a1', 'puerta'), ('P139-2', :'a1', 'lona');

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'m') as token \gset
select public.generar_pin_enlace(:'m') as pin \gset
reset role;

set role anon;
select public.seguimiento_documentos_publico(:'token', :'pin') as ok \gset
reset role;
select pg_temp.verificar(:'ok'::jsonb ->> 'estado' = 'ok' and jsonb_array_length(:'ok'::jsonb -> 'empaques') = 1, 'solo el camión con la carga cerrada tiene lista de empaque');
select pg_temp.verificar((:'ok'::jsonb -> 'empaques' -> 0 ->> 'placa') = '1390ABC' and (:'ok'::jsonb -> 'empaques' -> 0 ->> 'neto_kg')::numeric = 29040
  and (:'ok'::jsonb -> 'empaques' -> 0 ->> 'sacos')::int = 580, 'placa, neto de balanza y sacos contados');
select pg_temp.verificar((:'ok'::jsonb -> 'empaques' -> 0 -> 'precintos') = '["P139-1", "P139-2"]'::jsonb, 'precintos del camión');
select pg_temp.verificar(jsonb_array_length(:'ok'::jsonb -> 'empaques' -> 0 -> 'lotes') = 2
  and (:'ok'::jsonb -> 'empaques' -> 0 -> 'lotes' -> 0 ->> 'producto') = 'Harina Integral', 'lotes con su producto');
select pg_temp.verificar(position('Chofer Secreto' in :'ok') = 0 and position('T-SECRETO' in :'ok') = 0 and position('MT-139' in :'ok') = 0,
  'sin chofer, ticket de balanza ni muestra testigo');

-- Sin ticket, el neto es solo previsto: no va.
update public.asignaciones set ticket_balanza = null where id = :'a1';
set role anon;
select public.seguimiento_documentos_publico(:'token', :'pin') as ok2 \gset
reset role;
select pg_temp.verificar(:'ok2'::jsonb -> 'empaques' -> 0 -> 'neto_kg' = 'null'::jsonb, 'sin ticket ni bruto, no muestra neto');

-- PIN incorrecto: nada.
set role anon;
select public.seguimiento_documentos_publico(:'token', case when :'pin' = '111111' then '222222' else '111111' end) as malo \gset
reset role;
select pg_temp.verificar(:'malo'::jsonb -> 'empaques' is null, 'con PIN incorrecto no hay lista de empaque');
