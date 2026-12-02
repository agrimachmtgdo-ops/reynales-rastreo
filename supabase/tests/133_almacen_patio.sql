-- Almacén · Fase A1: llegada registrada por almacén y semáforo ajustable.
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

insert into auth.users (email) values ('alm133@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('com133@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm133@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 133', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 133') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 133') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1330ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dst', 'F-133') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

select pg_temp.verificar((select (valor #>> '{}')::int from public.configuracion where clave = 'almacen_espera_amarilla_min') = 120, 'semáforo amarillo por defecto: 120 min');
select pg_temp.verificar((select (valor #>> '{}')::int from public.configuracion where clave = 'almacen_espera_roja_min') = 240, 'semáforo rojo por defecto: 240 min');

select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L, now() - interval ''30 minutes'')', :'a1')) is null, 'almacén registra la llegada');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L, now() + interval ''2 hours'')', :'a1')) is null, 'una hora futura se guarda como ahora');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L, now() - interval ''4 days'')', :'a1')) like 'La hora de llegada no puede%', 'no acepta una hora de hace más de 3 días');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_espera_almacen(60, 180)') like 'Solo el administrador%', 'almacén no cambia el semáforo');
reset role;
select pg_temp.verificar((select llegada_fabrica between now() - interval '1 minute' and now() from public.asignaciones where id = :'a1'), 'la llegada quedó en la hora actual (corrección)');

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L, now())', :'a1')) like 'Solo almacén, logística%', 'comercial no registra llegadas');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.fijar_espera_almacen(200, 100)') like 'Use minutos%', 'el rojo debe ser mayor que el amarillo');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_espera_almacen(90, 180)') is null, 'el administrador cambia el semáforo');
reset role;
select pg_temp.verificar((select (valor #>> '{}')::int from public.configuracion where clave = 'almacen_espera_roja_min') = 180, 'el rojo quedó en 180 min');

update public.asignaciones set etapa = 'en_ruta' where id = :'a1';
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_llegada(%L, now())', :'a1')) like 'El camión ya salió%', 'no se cambia la llegada de un camión que ya salió');
reset role;

-- deja el semáforo como estaba
update public.configuracion set valor = '240' where clave = 'almacen_espera_roja_min';
update public.configuracion set valor = '120' where clave = 'almacen_espera_amarilla_min';
delete from public.eventos where asignacion_id = :'a1';
delete from public.asignaciones where mision_id = :'m1';
delete from public.misiones where id = :'m1';
delete from public.conductores where id = :'c1';
delete from public.vehiculos where id = :'v1';
delete from public.transportistas where id = :'t1';
delete from public.clientes where id = :'cli';
delete from auth.users where email in ('alm133@reynales.test', 'com133@reynales.test', 'adm133@reynales.test');
