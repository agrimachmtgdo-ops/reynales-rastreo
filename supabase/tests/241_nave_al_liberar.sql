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

insert into auth.users (email) values ('pro241@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Soya 241', 'terminado', 'SN', 180) returning id as prod \gset
-- Tres lotes en análisis con su certificado: sin nave, con nave y a granel.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
values (:'prod', 'SN-241-01', current_date, current_date + 180, 'saco_50', 'en_analisis', 'produccion', 100, 5000) returning id as sin_nave \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, nave, estado, origen, unidades_producidas, kg_producidos)
values (:'prod', 'SN-241-02', current_date, current_date + 180, 'saco_50', 'Nave 2', 'en_analisis', 'produccion', 100, 5000) returning id as con_nave \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, kg_producidos)
values (:'prod', 'SN-241-03', current_date, current_date + 180, 'granel', 'en_analisis', 'produccion', 8000) returning id as granel \gset
insert into public.analisis_lote (lote_id, tipo, archivos)
select x, 'laboratorio', '{calidad/cert.pdf}' from unnest(array[:'sin_nave', :'con_nave', :'granel']::uuid[]) x;

select pg_temp.verificar(not has_function_privilege('anon', 'public.decidir_lote(uuid, text, text, text)', 'execute'), 'anon no libera');
select pg_temp.verificar(not exists (select 1 from pg_proc where proname = 'decidir_lote' and pronargs = 3), 'queda una sola versión de decidir_lote');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null)', :'sin_nave', 'liberar')) like 'Indique en qué nave%', 'sin nave no se libera');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, %L, null, %L)', :'sin_nave', 'liberar', '   ')) like 'Indique en qué nave%', 'una nave en blanco no cuenta');
select public.decidir_lote(:'sin_nave', 'liberar', null, ' Nave 3 ');
select pg_temp.verificar((select estado = 'liberado' and nave = 'Nave 3' from public.lotes_producidos where id = :'sin_nave'), 'se libera y guarda la nave escrita');
select pg_temp.verificar((select motivo = 'Liberado con certificado · Nave 3' from public.cambios_estado_lote where lote_id = :'sin_nave' and estado_nuevo = 'liberado' order by creado_en desc limit 1), 'el historial dice en qué nave');
select public.decidir_lote(:'con_nave', 'liberar', null);
select pg_temp.verificar((select estado = 'liberado' and nave = 'Nave 2' from public.lotes_producidos where id = :'con_nave'), 'con nave registrada no hace falta escribirla');
select public.decidir_lote(:'granel', 'liberar', null);
select pg_temp.verificar((select estado = 'liberado' and nave is null from public.lotes_producidos where id = :'granel'), 'a granel (silo) no pide nave');
select public.decidir_lote(:'con_nave', 'retener', 'Sacos con humedad visible');
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'con_nave'), 'retener no cambia');
select public.decidir_lote(:'con_nave', 'liberar', 'Humedad revisada, sacos secos', 'Nave 1');
select pg_temp.verificar((select estado = 'liberado' and nave = 'Nave 1' from public.lotes_producidos where id = :'con_nave'), 'al liberar se puede cambiar la nave');
reset role;
select set_config('request.jwt.claims', '', false) \gset

delete from public.cambios_estado_lote where lote_id in (:'sin_nave', :'con_nave', :'granel');
delete from public.analisis_lote where lote_id in (:'sin_nave', :'con_nave', :'granel');
delete from public.lotes_producidos where producto_id = :'prod';
delete from public.productos where id = :'prod';
delete from auth.users where id = :'pro';
