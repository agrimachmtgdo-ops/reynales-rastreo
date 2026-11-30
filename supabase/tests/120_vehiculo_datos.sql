-- Datos del camión: tipo, color y modelo (opcionales y validados).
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

insert into public.transportistas (razon_social) values ('Prueba datos camión') returning id as t \gset
insert into public.vehiculos (transportista_id, placa) values (:'t', 'PRUEBA9X') returning id as v \gset
select pg_temp.verificar((select tipo is null and color is null and modelo is null from public.vehiculos where id = :'v'), 'los datos nuevos son opcionales');
update public.vehiculos set tipo = 'trailer', color = 'Blanco', modelo = '2018' where id = :'v';
select pg_temp.verificar((select tipo = 'trailer' and color = 'Blanco' and modelo = '2018' from public.vehiculos where id = :'v'), 'se guardan tipo, color y modelo');
select pg_temp.verificar(pg_temp.error_de(format($$update public.vehiculos set tipo = 'avion' where id = %L$$, :'v')) like '%vehiculos_tipo_valido%', 'el tipo solo acepta camión, trailer o remolque');
select pg_temp.verificar(pg_temp.error_de(format($$update public.vehiculos set color = repeat('x', 41) where id = %L$$, :'v')) like '%vehiculos_color_largo%', 'el color tiene un largo máximo');
delete from public.vehiculos where id = :'v';
delete from public.transportistas where id = :'t';
