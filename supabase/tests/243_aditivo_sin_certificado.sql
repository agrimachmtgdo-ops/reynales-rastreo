\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated;

insert into auth.users (email) values ('pro243@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 243', 'aditivo', 'RA') returning id as adi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Harina 243', 'terminado', 'HQ', 180) returning id as ter \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, kg_producidos, clase)
values (:'adi', 'RA-243-01', current_date, 'granel', 'en_analisis', 'recepcion', 3000, 'aditivo') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos)
values (:'ter', 'HQ-243-01', current_date, current_date + 180, 'saco_50', 'Nave 1', 'en_analisis', 'produccion', 10, 500) returning id as lt \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select bool_and(cumple) and count(*) = 1 from public.requisitos_liberar(:'la')), 'el aditivo no pide certificado');
select public.decidir_lote(:'la', 'liberar', null);
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'la'), 'el aditivo se libera con un clic');
select pg_temp.verificar((select not cumple from public.requisitos_liberar(:'lt') where requisito like 'Certificado%'), 'el producto terminado sigue pidiendo certificado');
reset role;
select set_config('request.jwt.claims', '', false) \gset

delete from public.cambios_estado_lote where lote_id in (:'la', :'lt');
delete from public.lotes_producidos where id in (:'la', :'lt');
delete from public.productos where id in (:'adi', :'ter');
delete from auth.users where id = :'pro';
