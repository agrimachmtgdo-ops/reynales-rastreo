-- Plan de producción P1: parámetros de planificación por producto y paradas de planta.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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

select pg_temp.verificar((select se_planifica and capacidad_kg_dia = 145000 and dias_liberacion = 3 and stock_seguridad_kg = 29000
  from public.productos where nombre = 'Harina Integral'), 'Harina Integral queda con los valores iniciales del plan');
insert into public.productos (nombre, presentacion) values ('Producto 143', 'Granel') returning id as p \gset
select pg_temp.verificar((select not se_planifica and capacidad_kg_dia is null and dias_liberacion = 0 and stock_seguridad_kg = 0
  from public.productos where id = :'p'), 'un producto nuevo no se planifica y no tiene límite');
select pg_temp.verificar(pg_temp.error_de(format('update public.productos set capacidad_kg_dia = 0 where id = %L', :'p')) is not null,
  'la capacidad debe ser mayor que cero');
select pg_temp.verificar(pg_temp.error_de(format('update public.productos set dias_liberacion = 40 where id = %L', :'p')) is not null,
  'los días hasta liberar van de 0 a 30');
select pg_temp.verificar(pg_temp.error_de(format('update public.productos set stock_seguridad_kg = -1 where id = %L', :'p')) is not null,
  'el stock de seguridad no puede ser negativo');

insert into auth.users (email) values ('adm143@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger143@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';

select pg_temp.como(:'adm');
set role authenticated;
insert into public.paradas_planta (fecha, motivo) values ('2026-12-13', 'Mantenimiento') returning id as parada \gset
select pg_temp.verificar(pg_temp.error_de($$insert into public.paradas_planta (fecha, motivo) values ('2026-12-13', 'Otra')$$) is not null,
  'un día se marca una sola vez');
select pg_temp.verificar(pg_temp.error_de($$insert into public.paradas_planta (fecha, motivo) values ('2026-12-20', '  ')$$) is not null,
  'la parada lleva motivo');
reset role;
select pg_temp.verificar((select creado_por from public.paradas_planta where id = :'parada') = :'adm', 'la parada guarda quién la marcó');

select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) from public.paradas_planta) >= 1, 'gerencia ve las paradas');
select pg_temp.verificar(pg_temp.error_de($$insert into public.paradas_planta (fecha, motivo) values ('2026-12-27', 'Descanso')$$) is not null,
  'gerencia no marca paradas');
delete from public.paradas_planta where id = :'parada';
reset role;
select pg_temp.verificar(exists (select 1 from public.paradas_planta where id = :'parada'), 'gerencia no borra paradas');

set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.paradas_planta') is not null, 'sin sesión no se leen las paradas');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
delete from public.paradas_planta where id = :'parada';
reset role;
select pg_temp.verificar(not exists (select 1 from public.paradas_planta where id = :'parada'), 'el administrador quita una parada');
delete from public.productos where id = :'p';

select 'ok - 143_plan_produccion';
