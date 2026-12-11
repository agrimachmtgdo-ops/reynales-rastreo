-- Clientes de cualquier país: el cliente acepta CO, AR…; el destino sigue en BO/PE/CL.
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

begin;
insert into public.clientes (razon_social, pais) values ('Cerecol 300', 'CO');
select pg_temp.verificar((select pais from public.clientes where razon_social = 'Cerecol 300') = 'CO',
                         'un cliente de Colombia se guarda');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.clientes (razon_social, pais) values ('X 300', 'AR')$q$) is null,
                         'un cliente de Argentina se guarda');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.clientes (razon_social, pais) values ('X 300b', 'co')$q$) is not null,
                         'el código en minúsculas se rechaza');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.clientes (razon_social, pais) values ('X 300c', 'COL')$q$) is not null,
                         'un código de 3 letras se rechaza');
select pg_temp.verificar(pg_temp.error_de($q$update public.ubicaciones set pais = 'CO' where id = (select id from public.ubicaciones limit 1)$q$) is not null,
                         'los lugares de destino siguen limitados a Bolivia, Perú y Chile');
rollback;
