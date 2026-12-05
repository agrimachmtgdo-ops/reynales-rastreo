-- Almacén · Fase D1: metas y turnos del reporte de almacén.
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

insert into auth.users (email) values ('adm140@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('alm140@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

select pg_temp.verificar((select (valor ->> 'puerta_horas')::numeric = 3 and (valor ->> 'a_tiempo_pct')::numeric = 95 from public.configuracion where clave = 'almacen_metas'), 'metas iniciales del plan');
select pg_temp.verificar((select valor ->> 'dia' = '06:00' and valor ->> 'noche' = '18:00' from public.configuracion where clave = 'almacen_turnos'), 'turnos iniciales 06:00 y 18:00');

select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_ajustes_almacen(3, 95, 2, 0, 0, '06:00', '18:00')$$) like '%Solo el administrador%', 'almacén no cambia las metas');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_ajustes_almacen(3, 95, 2, 0, 0, '6:00', '18:00')$$) like '%06:00%', 'hora con dos dígitos');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_ajustes_almacen(3, 95, 2, 0, 0, '19:00', '07:00')$$) like '%antes que el de noche%', 'el día empieza antes que la noche');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_ajustes_almacen(3, 150, 2, 0, 0, '06:00', '18:00')$$) like '%100 %%', 'porcentaje en rango');
select public.fijar_ajustes_almacen(2.5, 90, 1.5, 0, 1, '07:00', '19:00');
select pg_temp.verificar((select (valor ->> 'puerta_horas')::numeric = 2.5 and (valor ->> 'sin_muestra')::int = 1 from public.configuracion where clave = 'almacen_metas'), 'metas guardadas');
select pg_temp.verificar((select valor ->> 'dia' = '07:00' from public.configuracion where clave = 'almacen_turnos'), 'turnos guardados');
select public.fijar_ajustes_almacen(3, 95, 2, 0, 0, '06:00', '18:00');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_ajustes_almacen(3, 95, 2, 0, 0, '06:00', '18:00')$$) is not null, 'anónimo no ejecuta');
reset role;
