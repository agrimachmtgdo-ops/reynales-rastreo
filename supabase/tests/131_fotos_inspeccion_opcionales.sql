-- Fotos de la inspección opcionales.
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

insert into auth.users (email) values ('alm131@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into public.clientes (razon_social, pais) values ('Cliente 131', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 131') returning id as t1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 131', 'Sacos de 50 kg') returning id as prod \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 131') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1310ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'prod', 'F-131') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a2 \gset
select jsonb_object_agg(k, true) as todo_bien from jsonb_object_keys(public.puntos_inspeccion()) k \gset

select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_inspeccion(%L, %L, null, 'aprobado', null, '{}')$$, :'a1', :'todo_bien')) is null, 'se aprueba sin fotos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_inspeccion(%L, %L, null, 'aprobado', null, null)$$, :'a2', :'todo_bien')) is null, 'fotos nulas también');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_inspeccion(%L, %L, null, 'aprobado', null, '{otra/insp-1.jpg}')$$, :'a2', :'todo_bien')) like 'Fotos no válidas%', 'las fotos que se suben se siguen validando');
reset role;
select pg_temp.verificar((select count(*) from public.inspecciones_camion where asignacion_id in (:'a1', :'a2') and fotos = '{}') = 2, 'quedan guardadas con lista de fotos vacía');

delete from public.inspecciones_camion where asignacion_id in (:'a1', :'a2');
delete from public.eventos where asignacion_id in (:'a1', :'a2');
delete from public.asignaciones where mision_id = :'m1';
delete from public.misiones where id = :'m1';
delete from public.conductores where id = :'c1';
delete from public.vehiculos where id = :'v1';
delete from public.transportistas where id = :'t1';
delete from public.productos where id = :'prod';
delete from public.clientes where id = :'cli';
delete from auth.users where email = 'alm131@reynales.test';
