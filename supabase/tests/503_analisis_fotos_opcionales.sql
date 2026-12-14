-- Lotes · análisis de calidad: fotos opcionales en rojo fenol y control en planta; el certificado del laboratorio sigue obligatorio.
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

insert into auth.users (email) values ('pro503@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select id as har from public.productos where nombre = 'Harina Integral' \gset
select id as soy from public.productos where nombre = 'Soya en grano' \gset
-- Valores dentro de límite para todos los parámetros de planta de la soya (así solo se prueba la foto).
select coalesce(jsonb_object_agg(id::text, case when tipo = 'numero' then to_jsonb(coalesce(minimo, 0)) else to_jsonb(coalesce(aceptado, false)::text) end), '{}')::text as s_vals
  from public.parametros_analisis where producto_id = public.producto_plantilla(:'soy') and momento = 'planta' and activo \gset

set role authenticated;
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 100)) as h1 \gset
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'soy', 'presentacion', 'saco_50', 'unidades', 100)) as s1 \gset

-- Rojo fenol sin foto
select public.registrar_rojo_fenol(:'h1', 'adecuado', '{}', null) as rf1 \gset
select pg_temp.verificar((select cardinality(fotos) = 0 and resultado = 'adecuado' from public.pruebas_rojo_fenol where id = :'rf1'), 'rojo fenol se guarda sin foto');
select public.registrar_rojo_fenol(:'h1', 'revisar', null, 'sin cámara') as rf2 \gset
select pg_temp.verificar((select fotos = '{}' from public.pruebas_rojo_fenol where id = :'rf2'), 'rojo fenol con fotos nulas se guarda como lista vacía');
-- Con foto, se sigue validando
select public.registrar_rojo_fenol(:'h1', 'adecuado', array['calidad/' || :'h1' || '/rf-1.jpg'], null) as rf3 \gset
select pg_temp.verificar((select cardinality(fotos) = 1 from public.pruebas_rojo_fenol where id = :'rf3'), 'rojo fenol con foto sigue funcionando');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_rojo_fenol('%s', 'adecuado', array['calidad/otro/x.jpg'], null)$$, :'h1')) like 'Las fotos no corresponden%', 'foto de otra carpeta rechazada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_rojo_fenol('%s', 'adecuado', array['calidad/%s/1.jpg','calidad/%s/2.jpg','calidad/%s/3.jpg','calidad/%s/4.jpg','calidad/%s/5.jpg'], null)$$, :'h1', :'h1', :'h1', :'h1', :'h1', :'h1')) like 'Máximo 4 fotos%', 'máximo 4 fotos');
-- Un «Crudo» sin foto también retiene el lote
select public.registrar_rojo_fenol(:'h1', 'crudo', '{}', null);
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'h1'), '«Crudo» sin foto retiene el lote');

-- Control en planta sin foto
select public.registrar_analisis(:'s1', 'planta', jsonb_build_object('valores', :'s_vals'::jsonb, 'archivos', '[]'::jsonb)) as f1 \gset
select pg_temp.verificar((select cardinality(archivos) = 0 and tipo = 'planta' from public.analisis_lote where id = :'f1'), 'control en planta se guarda sin foto');
select public.registrar_analisis(:'s1', 'planta', jsonb_build_object('valores', :'s_vals'::jsonb)) as f2 \gset
select pg_temp.verificar(:'f2' is not null, 'control en planta sin la clave «archivos»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":%s, "archivos":["calidad/otro/x.jpg"]}')$$, :'s1', :'s_vals')) like 'Los archivos no corresponden%', 'archivo de otra carpeta rechazado');

-- Laboratorio: el certificado sigue obligatorio
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":{}, "archivos":[]}')$$, :'h1')) like 'Adjunte la foto o el PDF del certificado%', 'el certificado del laboratorio sigue obligatorio');
reset role;
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.analisis_lote (lote_id, tipo, archivos) values ('%s', 'laboratorio', '{}')$$, :'h1')) is not null, 'la tabla no acepta laboratorio sin archivo');

select set_config('request.jwt.claims', '', false);
delete from public.lotes_producidos where id in (:'h1', :'s1');
