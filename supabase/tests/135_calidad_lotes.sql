-- Almacén · Fase B2: plantillas de análisis, rojo fenol, control físico, laboratorio, liberar y retener.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('pro135@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('com135@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm135@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

select id as har from public.productos where nombre = 'Harina Integral' \gset
select id as soy from public.productos where nombre = 'Soya en grano' \gset

select pg_temp.verificar((select control_rojo_fenol and not control_fisico and intervalo_rojo_fenol_min = 120 from public.productos where id = :'har'), 'Harina Integral lleva rojo fenol (aviso a las 2 h)');
select pg_temp.verificar((select control_fisico and not control_rojo_fenol from public.productos where id = :'soy'), 'Soya en grano lleva control físico');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'har' and momento = 'laboratorio') = 6, 'plantilla de laboratorio de la harina: 6 parámetros');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'soy' and momento = 'planta') = 8, 'plantilla física de la soya: 8 parámetros');
select pg_temp.verificar((select minimo = 0.05 and maximo = 0.20 from public.parametros_analisis where producto_id = :'har' and nombre = 'Ureasa (ΔpH)'), 'ureasa 0,05 a 0,20');

select id as p_hum from public.parametros_analisis where producto_id = :'har' and momento = 'laboratorio' and nombre = 'Humedad' \gset
select id as p_pro from public.parametros_analisis where producto_id = :'har' and momento = 'laboratorio' and nombre = 'Proteína' \gset
select id as p_ure from public.parametros_analisis where producto_id = :'har' and nombre = 'Ureasa (ΔpH)' \gset
select id as s_hum from public.parametros_analisis where producto_id = :'soy' and momento = 'planta' and nombre = 'Humedad' \gset
select id as s_ext from public.parametros_analisis where producto_id = :'soy' and nombre = 'Materias extrañas' \gset
select id as s_dan from public.parametros_analisis where producto_id = :'soy' and nombre = 'Granos dañados (total)' \gset
select id as s_ins from public.parametros_analisis where producto_id = :'soy' and nombre = 'Insectos vivos' \gset
select id as s_tox from public.parametros_analisis where producto_id = :'soy' and nombre = 'Semillas tóxicas' \gset

set role authenticated;
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 580)) as h1 \gset
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'soy', 'presentacion', 'saco_50', 'unidades', 640)) as s1 \gset

-- Plantillas: solo logística o el administrador las cambian
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.parametros_analisis (producto_id, momento, nombre) values ('%s', 'planta', 'Color')$$, :'har')) is not null, 'producción no edita plantillas');

-- Archivo en la carpeta del lote
select pg_temp.verificar(pg_temp.error_de(format($$insert into storage.objects (bucket_id, name) values ('documentos', 'calidad/%s/rf-1.jpg')$$, :'h1')) is null, 'producción sube fotos a calidad/<lote>/');
select pg_temp.verificar(pg_temp.error_de($$insert into storage.objects (bucket_id, name) values ('documentos', 'calidad/00000000-0000-0000-0000-000000000000/x.jpg')$$) is not null, 'no sube a la carpeta de un lote que no existe');

-- Rojo fenol
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_rojo_fenol('%s', 'adecuado', '{}', null)$$, :'h1')) like 'Saque la foto%', 'la foto es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_rojo_fenol('%s', 'adecuado', '{calidad/otro/x.jpg}', null)$$, :'h1')) like '%no corresponden%', 'la foto debe ser de este lote');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_rojo_fenol('%s', 'adecuado', '{calidad/%s/x.jpg}', null)$$, :'s1', :'s1')) like 'Este producto no lleva rojo fenol%', 'la soya no lleva rojo fenol');
select public.registrar_rojo_fenol(:'h1', 'adecuado', array['calidad/' || :'h1' || '/rf-1.jpg'], null);
select public.registrar_rojo_fenol(:'h1', 'crudo', array['calidad/' || :'h1' || '/rf-2.jpg'], 'Se subió la temperatura');
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'h1'), '«Crudo» retiene el lote');
select pg_temp.verificar(public.rojo_fenol_pendiente(:'h1'), 'queda un «Crudo» pendiente');
select public.registrar_rojo_fenol(:'h1', 'revisar', array['calidad/' || :'h1' || '/rf-3.jpg'], null);
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'h1'), '«Revisar» no lo libera');
select public.registrar_rojo_fenol(:'h1', 'adecuado', array['calidad/' || :'h1' || '/rf-4.jpg'], null);
select pg_temp.verificar((select estado = 'en_produccion' from public.lotes_producidos where id = :'h1') and not public.rojo_fenol_pendiente(:'h1'),
  '«Adecuado» posterior resuelve el «Crudo» y vuelve a producción');
select pg_temp.verificar((select count(*) from public.cambios_estado_lote where lote_id = :'h1' and automatico) = 2, 'historial: retención y vuelta automáticas');

-- Liberar sin certificado
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'liberar', null)$$, :'h1')) like 'Para liberar falta: Certificado%', 'sin certificado no se libera');

-- Laboratorio
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":{}, "archivos":[]}')$$, :'h1')) like 'Adjunte la foto o el PDF%', 'el certificado es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":{}, "archivos":["calidad/%s/lab-1.pdf"]}')$$, :'h1', :'h1')) like 'Faltan valores obligatorios: Humedad, Proteína, Ureasa%', 'faltan los valores obligatorios');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":{"%s":"once"}, "archivos":["calidad/%s/lab-1.pdf"]}')$$, :'h1', :'p_hum', :'h1')) like '%no es un número%', 'valor no numérico rechazado');
select public.registrar_analisis(:'h1', 'laboratorio', jsonb_build_object(
  'laboratorio', 'Lab Externo', 'numero_informe', 'LAB-4471',
  'valores', jsonb_build_object(:'p_hum', '11,2', :'p_pro', 36.5, :'p_ure', 0.25),
  'archivos', jsonb_build_array('calidad/' || :'h1' || '/lab-1.jpg', 'calidad/' || :'h1' || '/lab-2.jpg'))) as a1 \gset
select pg_temp.verificar((select fuera_limite = '{Ureasa (ΔpH)}' and (valores ->> :'p_hum')::numeric = 11.2 from public.analisis_lote where id = :'a1'), 'ureasa 0,25 queda fuera de límite; la coma decimal se acepta');
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'h1'), 'con informe pasa a «En análisis»');
select pg_temp.verificar((select bool_and(not cumple = (requisito = 'Valores dentro de límite')) from public.requisitos_liberar(:'h1')), 'requisitos: solo falla «valores dentro de límite»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'liberar', null)$$, :'h1')) like 'Hay valores fuera de límite%', 'fuera de límite exige motivo para liberar');
select public.decidir_lote(:'h1', 'liberar', 'Cliente acepta ureasa 0,25 (nota de pedido)');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'h1'), 'liberado con motivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'retener', 'no')$$, :'h1')) like 'Escriba por qué%', 'retener exige motivo');
select public.decidir_lote(:'h1', 'retener', 'Reclamo de cliente por humedad');
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'h1'), 'retenido a mano');
select public.registrar_rojo_fenol(:'h1', 'adecuado', array['calidad/' || :'h1' || '/rf-5.jpg'], null);
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'h1'), 'un «Adecuado» no deshace una retención manual');

-- Soya: control físico
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":{}, "archivos":[]}')$$, :'s1')) like 'Saque la foto de la muestra%', 'control físico con foto');
select public.registrar_analisis(:'s1', 'planta', jsonb_build_object(
  'valores', jsonb_build_object(:'s_hum', 12.8, :'s_ext', 0.6, :'s_dan', 3.4, :'s_ins', 'false', :'s_tox', 0),
  'archivos', jsonb_build_array('calidad/' || :'s1' || '/fis-1.jpg'))) as f1 \gset
select pg_temp.verificar((select fuera_limite = '{Granos dañados (total)}' from public.analisis_lote where id = :'f1')
  and (select estado = 'en_analisis' from public.lotes_producidos where id = :'s1'), 'dañados 3,4 % fuera de límite pero no retiene solo');
select public.registrar_analisis(:'s1', 'planta', jsonb_build_object(
  'valores', jsonb_build_object(:'s_hum', 12.5, :'s_ext', 0.5, :'s_dan', 1.5, :'s_ins', 'sí', :'s_tox', 0),
  'archivos', jsonb_build_array('calidad/' || :'s1' || '/fis-2.jpg')));
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'s1'), 'insectos vivos retienen de inmediato');
select pg_temp.verificar((select motivo from public.cambios_estado_lote where lote_id = :'s1' order by creado_en desc limit 1) = 'Fuera de límite: Insectos vivos', 'motivo automático con el parámetro');
select pg_temp.verificar((select count(*) from public.requisitos_liberar(:'s1')) = 3, 'soya: certificado, control físico y límites');

-- Permisos
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'retener', 'por las dudas')$$, :'s1')) like 'Solo producción%', 'comercial no libera ni retiene');
select pg_temp.verificar((select count(*) from public.pruebas_rojo_fenol where lote_id = :'h1') = 5, 'comercial ve las pruebas');
select pg_temp.verificar(pg_temp.error_de($$delete from public.pruebas_rojo_fenol$$) is not null or (select count(*) from public.pruebas_rojo_fenol where lote_id = :'h1') = 5, 'nadie borra pruebas');

select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.parametros_analisis (producto_id, momento, nombre, unidad, maximo) values ('%s', 'laboratorio', 'Granulometría', 'mm', 2)$$, :'har')) is null, 'el administrador agrega un parámetro');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.parametros_analisis (producto_id, momento, nombre, tipo, maximo) values ('%s', 'planta', 'Olor', 'si_no', 1)$$, :'har')) is not null, 'Sí/No no lleva mínimo ni máximo');

reset role;
select set_config('request.jwt.claims', '', false);
delete from storage.objects where name like 'calidad/%';
delete from public.lotes_producidos where id in (:'h1', :'s1');
delete from public.parametros_analisis where nombre = 'Granulometría';
