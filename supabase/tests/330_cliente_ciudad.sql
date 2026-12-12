-- Ficha del cliente con ciudad: columna nueva vacía, y la ciudad cuenta para el contrato (campo propio o regla de la coma).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;

select pg_temp.verificar((select count(*) from public.clientes where ciudad is not null) = 0, 'los clientes existentes quedan sin ciudad (no cambia datos)');
insert into public.clientes (razon_social, pais, nit_ruc, direccion) values ('Cliente 330', 'CO', '900-330', 'Avenida de las Américas, galpón 3') returning id as coma \gset
insert into public.clientes (razon_social, pais, nit_ruc, direccion) values ('Cliente 330 b', 'CO', '900-331', 'Calle 1 # 2-3') returning id as sin \gset
insert into public.clientes_contactos (cliente_id, nombre, puede_firmar) values (:'coma', 'Firma 330', true), (:'sin', 'Firma 331', true);

select pg_temp.verificar(public.cliente_faltantes_contrato(:'coma') = '{}', 'con la ciudad tras una coma (como antes) no falta nada');
select pg_temp.verificar(public.cliente_faltantes_contrato(:'sin') = '{"la ciudad"}', 'sin coma ni campo ciudad: falta «la ciudad»');
update public.clientes set ciudad = 'Pereira, Risaralda' where id = :'sin';
select pg_temp.verificar(public.cliente_faltantes_contrato(:'sin') = '{}', 'con el campo Ciudad completo ya no falta');
update public.clientes set direccion = null where id = :'sin';
select pg_temp.verificar(public.cliente_faltantes_contrato(:'sin') = '{"dirección"}', 'sin dirección: falta «dirección» aunque tenga ciudad');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cliente_faltantes_contrato(uuid)', 'execute'), 'anon no ejecuta cliente_faltantes_contrato');

delete from public.clientes_contactos where cliente_id in (:'coma', :'sin');
delete from public.clientes where id in (:'coma', :'sin');
