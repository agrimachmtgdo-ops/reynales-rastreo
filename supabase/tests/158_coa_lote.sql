-- Ficha técnica de la soya · Fase 3: número correlativo del Certificado de análisis (COA) al liberar.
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

insert into auth.users (email) values ('pro158@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select id as har from public.productos where nombre = 'Harina Integral' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset

set role authenticated;
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 10, 'codigo', 'COA-T1')) as l1 \gset
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 10, 'codigo', 'COA-T2')) as l2 \gset
reset role;

select coalesce(max(correlativo), 0) as previo from public.coa_lotes
 where anio = extract(year from now() at time zone 'America/La_Paz')::int \gset

select pg_temp.verificar(not exists (select 1 from public.coa_lotes where lote_id = :'l1'), 'sin liberar no hay número');
select public.cambiar_estado_lote(:'l1', 'liberado', 'Prueba', false);
select pg_temp.verificar((select numero ~ '^COA-20[0-9]{2}-[0-9]{4}$' and correlativo = :previo + 1 from public.coa_lotes where lote_id = :'l1'), 'al liberar recibe COA-AAAA-NNNN');
select numero as n1 from public.coa_lotes where lote_id = :'l1' \gset
select public.cambiar_estado_lote(:'l1', 'retenido', 'Prueba', false);
select public.cambiar_estado_lote(:'l1', 'liberado', 'Prueba', false);
select pg_temp.verificar((select count(*) = 1 and min(numero) = :'n1' from public.coa_lotes where lote_id = :'l1'), 'retener y liberar de nuevo conserva el número');
select public.cambiar_estado_lote(:'l2', 'liberado', 'Prueba', false);
select pg_temp.verificar((select correlativo = :previo + 2 from public.coa_lotes where lote_id = :'l2'), 'el siguiente lote recibe el número siguiente');

set role authenticated;
select pg_temp.verificar((select count(*) from public.coa_lotes where lote_id in (:'l1', :'l2')) = 2, 'el personal ve los números');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.coa_lotes (lote_id, anio, correlativo) values ('%s', 2026, 9999)$$, :'l2')) is not null, 'el panel no escribe números a mano');
select pg_temp.verificar(pg_temp.error_de(format($$select public.asignar_coa('%s')$$, :'l2')) is not null, 'asignar_coa no se llama desde el panel');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select 1 from public.coa_lotes') is not null, 'anónimo no ve los COA');
reset role;
