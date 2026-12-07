-- Código de lote con un solo formato: PREFIJO-AAMMDD-NN en recepción, producción y carga manual.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('pro217@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 217', 'materia_prima', 'SX') returning id as mp \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Harina 217', 'terminado', 'HX', 90) returning id as har \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.sugerir_codigo_recepcion(:'mp', date '2026-12-05') as rec \gset
select public.sugerir_codigo_lote(:'har', date '2026-12-05') as man \gset
reset role;
select public.codigo_lote_planta(:'har', date '2026-12-05') as pla \gset
select pg_temp.verificar(:'rec' = 'SX-261205-01', 'recepción: SX-261205-01 (año, mes, día)');
select pg_temp.verificar(:'man' = 'HX-261205-01', 'carga manual: HX-261205-01 (con año)');
select pg_temp.verificar(:'pla' = 'HX-261205-01', 'producción en turno: mismo formato');

-- El número sugerido salta los que ya existen, sean del producto que sean.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos)
values (:'mp', 'HX-261205-01', date '2026-12-05', 'granel', 'liberado', 'materia_prima', 1000);
set role authenticated;
select public.sugerir_codigo_lote(:'har', date '2026-12-05') as man2 \gset
reset role;
select pg_temp.verificar(:'man2' = 'HX-261205-02', 'no repite un número que ya usa otro producto');
