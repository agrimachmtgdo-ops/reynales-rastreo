-- Plan de producción P0: producto base (variantes de un producto).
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

insert into public.productos (nombre, presentacion) values ('Soya 142', 'Sacos de 50 kg') returning id as base \gset
insert into public.productos (nombre, presentacion) values ('Soya 142 C-1', 'Sacos de 50 kg') returning id as v1 \gset
insert into public.productos (nombre, presentacion) values ('Soya 142 C-2', 'Sacos de 50 kg') returning id as v2 \gset

update public.productos set producto_base_id = :'base' where id in (:'v1', :'v2');
select pg_temp.verificar((select count(*) from public.productos where producto_base_id = :'base') = 2, 'dos variantes apuntan a su producto base');

select pg_temp.verificar(pg_temp.error_de(format('update public.productos set producto_base_id = %L where id = %L', :'base', :'base')) is not null,
  'un producto no puede ser variante de sí mismo');
select pg_temp.verificar(pg_temp.error_de(format('update public.productos set producto_base_id = %L where id = %L', :'v1', :'v2')) like '%ya es variante%',
  'no se puede elegir como base a una variante (un solo nivel)');
insert into public.productos (nombre, presentacion) values ('Harina 142', 'Sacos de 50 kg') returning id as otro \gset
select pg_temp.verificar(pg_temp.error_de(format('update public.productos set producto_base_id = %L where id = %L', :'otro', :'base')) like '%tiene variantes%',
  'un producto con variantes no puede pasar a ser variante');

delete from public.productos where id = :'base';
select pg_temp.verificar((select count(*) from public.productos where id in (:'v1', :'v2') and producto_base_id is null) = 2,
  'al borrar la base, las variantes quedan como productos sueltos');
delete from public.productos where id in (:'v1', :'v2', :'otro');
