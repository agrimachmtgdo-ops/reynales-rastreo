-- Nombre del producto en documentos: columna opcional con largo 3–120.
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
insert into public.productos (nombre, presentacion) values ('Producto 162', 'Sacos de 50 kg') returning id as prod \gset
select pg_temp.verificar((select nombre_documentos is null from public.productos where id = :'prod'), 'vacío por omisión');
select pg_temp.verificar(pg_temp.error_de(format($q$update public.productos set nombre_documentos = 'ab' where id = %L$q$, :'prod')) is not null, 'mínimo 3 letras');
update public.productos set nombre_documentos = 'Harina integral de soya (Glycine max)' where id = :'prod';
select pg_temp.verificar((select nombre_documentos = 'Harina integral de soya (Glycine max)' from public.productos where id = :'prod'), 'guarda el nombre completo');
delete from public.productos where id = :'prod';
