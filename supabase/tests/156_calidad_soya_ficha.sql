-- Ficha técnica de la soya · Fase 1: plantilla del producto base, rechazo/evaluación y aflatoxinas en 3 etapas.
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

insert into auth.users (email) values ('pro170@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

select id as soy from public.productos where nombre = 'Soya en grano' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.productos (nombre, codigo, presentacion, producto_base_id, prefijo_lote, vida_util_dias, control_fisico)
values ('Soya en grano C-1 prueba', 'SG-T1', 'Sacos de 50 kg', :'soy', 'ST', 180, true) returning id as c1 \gset
insert into public.parametros_analisis (producto_id, momento, nombre, maximo) values (:'c1', 'planta', 'Humedad', 13);

-- La migración se aplica después de crear la variante para comprobar que apaga sus parámetros propios.
\ir ../migrations/20270215000100_calidad_soya_ficha.sql
\set QUIET on

select pg_temp.verificar(public.producto_plantilla(:'c1') = :'soy', 'la variante usa la plantilla de su producto base');
select pg_temp.verificar(public.producto_plantilla(:'soy') = :'soy', 'el producto base usa la suya');
select pg_temp.verificar((select muestreo_tres_etapas from public.productos where id = :'soy'), 'la soya lleva 3 muestras de laboratorio');
select pg_temp.verificar(not (select muestreo_tres_etapas from public.productos where id = :'har'), 'la harina no');
select pg_temp.verificar(not exists (select 1 from public.parametros_analisis where producto_id = :'c1' and activo), 'los parámetros propios de la variante quedan inactivos');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'soy' and activo and momento = 'planta') = 12, 'soya: 12 parámetros en planta');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'soy' and activo and momento = 'laboratorio') = 6, 'soya: 6 parámetros de laboratorio');
select pg_temp.verificar((select minimo = 9 and maximo = 13 and retiene and obligatorio from public.parametros_analisis where producto_id = :'soy' and momento = 'planta' and nombre = 'Humedad'), 'humedad 9 a 13 %, rechazo');
select pg_temp.verificar((select not retiene and minimo = 16 from public.parametros_analisis where producto_id = :'soy' and nombre = 'Grasa'), 'grasa mín. 16 %, evaluación');
select pg_temp.verificar(not (select activo from public.parametros_analisis where producto_id = :'soy' and nombre = 'Semillas tóxicas'), 'semillas tóxicas por kg queda inactivo');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'har' and activo) = 6, 'la plantilla de la harina no cambia');

-- Ids de la plantilla
select id as hum from public.parametros_analisis where producto_id = :'soy' and momento = 'planta' and nombre = 'Humedad' \gset
select string_agg(format('"%s": %s', id, case when tipo = 'si_no' then (coalesce(aceptado, false))::text when minimo is not null then minimo::text else '0' end), ', ')
  as planta_ok from public.parametros_analisis where producto_id = :'soy' and momento = 'planta' and activo \gset
select id as b1 from public.parametros_analisis where producto_id = :'soy' and nombre = 'Aflatoxina B1' \gset
select id as tot from public.parametros_analisis where producto_id = :'soy' and nombre = 'Aflatoxinas totales' \gset
select id as gra from public.parametros_analisis where producto_id = :'soy' and nombre = 'Grasa' \gset

set role authenticated;
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 580)) as l1 \gset

-- Control en planta con la plantilla del base
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":{}, "archivos":["calidad/%s/fis-1.jpg"]}')$$, :'l1', :'l1')) like 'Faltan valores obligatorios: Humedad%', 'la variante exige los parámetros del base');
select public.registrar_analisis(:'l1', 'planta', jsonb_build_object('valores', (format('{%s}', :'planta_ok'))::jsonb, 'archivos', jsonb_build_array('calidad/' || :'l1' || '/fis-1.jpg')));
select pg_temp.verificar((select estado = 'en_analisis' from public.lotes_producidos where id = :'l1'), 'control en planta dentro de límite: en análisis');

-- Laboratorio: la etapa es obligatoria
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'laboratorio', '{"valores":{"%s": 2, "%s": 3}, "archivos":["calidad/%s/lab-1.pdf"]}')$$, :'l1', :'b1', :'tot', :'l1')) like 'Elija la etapa%', 'sin etapa no se guarda el certificado');

-- Inicio con B1 fuera de límite: rechazo, queda retenido y no se puede liberar
select public.registrar_analisis(:'l1', 'laboratorio', jsonb_build_object('etapa', 'inicio', 'valores', jsonb_build_object(:'b1', 9, :'tot', 12), 'archivos', jsonb_build_array('calidad/' || :'l1' || '/lab-1.pdf')));
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'l1'), 'aflatoxina B1 fuera de límite retiene el lote');
select pg_temp.verificar((select fuera_rechazo = '{Aflatoxina B1}' from public.analisis_lote where lote_id = :'l1' and etapa = 'inicio'), 'se guarda como rechazo');
select pg_temp.verificar(exists (select 1 from public.requisitos_liberar(:'l1') where requisito = 'Ningún valor de rechazo fuera de límite' and not cumple and not exige_motivo), 'requisito de rechazo no cumplido');
select pg_temp.verificar(exists (select 1 from public.requisitos_liberar(:'l1') where requisito like 'Aflatoxinas: muestras inicio, medio y final (1 de 3)' and not cumple), 'aflatoxinas: 1 de 3');

-- Se repite el inicio y se cargan medio y final; final con grasa baja (evaluación)
select public.registrar_analisis(:'l1', 'laboratorio', jsonb_build_object('etapa', 'inicio', 'valores', jsonb_build_object(:'b1', 2.1, :'tot', 3.4), 'archivos', jsonb_build_array('calidad/' || :'l1' || '/lab-2.pdf')));
select public.registrar_analisis(:'l1', 'laboratorio', jsonb_build_object('etapa', 'medio', 'valores', jsonb_build_object(:'b1', 2.8, :'tot', 4), 'archivos', jsonb_build_array('calidad/' || :'l1' || '/lab-3.pdf')));
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'liberar', 'Cliente acepta')$$, :'l1')) like 'Para liberar falta: Aflatoxinas%', 'con 2 de 3 muestras no se libera');
select public.registrar_analisis(:'l1', 'laboratorio', jsonb_build_object('etapa', 'final', 'valores', jsonb_build_object(:'b1', 3, :'tot', 5, :'gra', 15.6), 'archivos', jsonb_build_array('calidad/' || :'l1' || '/lab-4.pdf')));
select pg_temp.verificar((select fuera_limite = '{Grasa}' and fuera_rechazo = '{}' from public.analisis_lote where lote_id = :'l1' and etapa = 'final'), 'grasa baja es evaluación, no rechazo');
select pg_temp.verificar((select bool_and(cumple or (requisito = 'Valores de evaluación dentro de límite' and exige_motivo)) from public.requisitos_liberar(:'l1')), 'solo queda el aviso de evaluación');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'liberar', null)$$, :'l1')) like 'Hay valores fuera de límite%', 'el aviso de evaluación exige motivo');
select public.decidir_lote(:'l1', 'liberar', 'Cliente acepta grasa sobre 15,5 %');
select pg_temp.verificar((select estado = 'liberado' from public.lotes_producidos where id = :'l1'), 'liberado con motivo');

-- La harina sigue igual: un solo certificado, sin etapa
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 10)) as h1 \gset
select pg_temp.verificar(not exists (select 1 from public.requisitos_liberar(:'h1') where requisito like 'Aflatoxinas%' or requisito like 'Ningún valor de rechazo%'), 'la harina no pide 3 muestras ni requisito de rechazo');
select pg_temp.verificar(exists (select 1 from public.requisitos_liberar(:'h1') where requisito = 'Valores dentro de límite'), 'la harina conserva «Valores dentro de límite»');
reset role;
