-- Lotes · certificado del laboratorio: archivo opcional; para liberar sigue haciendo falta un informe del laboratorio.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;

insert into auth.users (email) values ('pro504@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select id as har from public.productos where nombre = 'Harina Integral' \gset
-- Valores dentro de límite para todos los parámetros del laboratorio de la harina (así solo se prueba el archivo).
select coalesce(jsonb_object_agg(id::text, case when tipo = 'numero' then to_jsonb(coalesce(minimo, 0)) else to_jsonb(coalesce(aceptado, false)::text) end), '{}')::text as h_vals
  from public.parametros_analisis where producto_id = public.producto_plantilla(:'har') and momento = 'laboratorio' and activo \gset

set role authenticated;
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 100)) as h1 \gset

select pg_temp.verificar((select not cumple from public.requisitos_liberar(:'h1') where requisito = 'Informe del laboratorio'), 'sin informe del laboratorio no cumple');
select public.registrar_analisis(:'h1', 'laboratorio', jsonb_build_object('laboratorio', 'Lab Externo', 'valores', :'h_vals'::jsonb, 'archivos', '[]'::jsonb)) as a1 \gset
select pg_temp.verificar((select cardinality(archivos) = 0 and tipo = 'laboratorio' from public.analisis_lote where id = :'a1'), 'informe del laboratorio se guarda sin archivo');
select pg_temp.verificar((select cumple from public.requisitos_liberar(:'h1') where requisito = 'Informe del laboratorio'), 'informe sin archivo cumple el requisito para liberar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":%s, "archivos":["calidad/otro/x.pdf"]}')$$, :'h1', :'h_vals')) like 'Los archivos no corresponden%', 'archivo de otra carpeta rechazado');
select public.registrar_analisis(:'h1', 'laboratorio', jsonb_build_object('valores', :'h_vals'::jsonb, 'archivos', jsonb_build_array('calidad/' || :'h1' || '/lab-1.pdf'))) as a2 \gset
select pg_temp.verificar((select cardinality(archivos) = 1 from public.analisis_lote where id = :'a2'), 'con archivo sigue funcionando');

reset role;
select set_config('request.jwt.claims', '', false);
delete from public.lotes_producidos where id = :'h1';
