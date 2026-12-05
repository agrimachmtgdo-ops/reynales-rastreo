-- Ficha técnica de la soya · Fase 2b: composición por tamaño del lote, requisito al liberar y reclasificación.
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

insert into auth.users (email) values ('pro160@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
insert into auth.users (email) values ('com160@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as soy from public.productos where nombre = 'Soya en grano' \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.productos (nombre, codigo, presentacion, producto_base_id, prefijo_lote, vida_util_dias, control_fisico)
values ('Soya en grano C-1', 'SG-T160A', 'Sacos de 50 kg', :'soy', 'TA', 180, true) returning id as c1 \gset
insert into public.productos (nombre, codigo, presentacion, producto_base_id, prefijo_lote, vida_util_dias, control_fisico)
values ('Soya en grano c-1:c-2', 'SG-T160B', 'Sacos de 50 kg', :'soy', 'TB', 180, true) returning id as c12 \gset
insert into public.productos (nombre, codigo, presentacion, producto_base_id, prefijo_lote, vida_util_dias, control_fisico)
values ('Soya en grano C-2:C-3', 'SG-T160C', 'Sacos de 50 kg', :'soy', 'TC', 180, true) returning id as c23 \gset

-- La migración se aplica después de crear las variantes para comprobar que les pone la clase.
\ir ../migrations/20270220000100_composicion_tamano.sql
\set QUIET on

select pg_temp.verificar((select clase_tamano from public.productos where id = :'c1') = 'C-1', 'la variante C-1 recibe su clase');
select pg_temp.verificar((select clase_tamano from public.productos where id = :'c12') = 'C-1:C-2', 'la mezcla recibe su clase (sin importar mayúsculas)');
select pg_temp.verificar((select clase_tamano from public.productos where nombre = 'Soya en grano C-1 prueba') is null, 'un nombre que no termina en la clase queda sin clase');
select pg_temp.verificar((select clase_tamano from public.productos where id = :'soy') is null, 'el producto base no tiene clase');
select pg_temp.verificar((select count(*) from public.parametros_analisis where producto_id = :'soy' and clase_tamano is not null and activo and obligatorio and not retiene and momento = 'planta') = 3,
  'la plantilla de la soya tiene los 3 % de composición (obligatorios, sin retener)');

-- Reglas
select pg_temp.verificar(public.clases_tamano(85, 10, 0) = array['C-1', 'C-1:C-2'], 'C-1 85 %: cumple C-1 y C-1:C-2');
select pg_temp.verificar(public.clases_tamano(58, 27, 9) = array['C-1:C-2'], '58/27/9: solo C-1:C-2');
select pg_temp.verificar(public.clases_tamano(30, 45, 15) = array['C-2:C-1'], '30/45/15: C-2:C-1');
select pg_temp.verificar(public.clases_tamano(20, 55, 25) = array['C-2:C-1', 'C-2:C-3'], '20/55/25: C-2:C-1 y C-2:C-3');
select pg_temp.verificar(public.clases_tamano(5, 50, 35) = '{}'::text[], 'C-3 35 %: ninguna (C-2:C-3 admite hasta 30 % de C-3)');
select pg_temp.verificar(public.clases_tamano(35, 35, 20) = array['C-1:C-2'], 'empate C-1 = C-2: C-1:C-2');

select id as p1 from public.parametros_analisis where producto_id = :'soy' and clase_tamano = 'C-1' \gset
select id as p2 from public.parametros_analisis where producto_id = :'soy' and clase_tamano = 'C-2' \gset
select id as p3 from public.parametros_analisis where producto_id = :'soy' and clase_tamano = 'C-3' \gset
select string_agg(format('"%s": %s', id, case when tipo = 'si_no' then (coalesce(aceptado, false))::text when minimo is not null then minimo::text else '0' end), ', ')
  as base from public.parametros_analisis where producto_id = :'soy' and momento = 'planta' and activo and clase_tamano is null \gset

set role authenticated;
select pg_temp.como(:'pro');
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'c1', 'presentacion', 'saco_50', 'unidades', 100, 'codigo', 'T160-1')) as l1 \gset

select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":{%s}, "archivos":["calidad/%s/fis-1.jpg"]}')$$, :'l1', :'base', :'l1'))
  like 'Faltan valores obligatorios: Grano C-1%', 'el control en planta pide la composición');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":{%s, "%s": 60, "%s": 35, "%s": 6}, "archivos":["calidad/%s/fis-1.jpg"]}')$$,
  :'l1', :'base', :'p1', :'p2', :'p3', :'l1')) like 'La composición por tamaño suma 101%', 'la composición no pasa de 100 %');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_analisis('%s', 'planta', '{"valores":{%s, "%s": -1, "%s": 35, "%s": 6}, "archivos":["calidad/%s/fis-1.jpg"]}')$$,
  :'l1', :'base', :'p1', :'p2', :'p3', :'l1')) like '«Grano C-1» debe estar entre 0 y 100%', 'no admite valores negativos');
select public.registrar_analisis(:'l1', 'planta', format('{"valores":{%s, "%s": 58, "%s": 27, "%s": 9}, "archivos":["calidad/%s/fis-1.jpg"]}', :'base', :'p1', :'p2', :'p3', :'l1')::jsonb) \gset

select pg_temp.verificar((select not cumple and exige_motivo from public.requisitos_liberar(:'l1') where requisito = 'Composición por tamaño corresponde a C-1'),
  'C-1 con 58/27/9 no corresponde: se libera solo con motivo');

-- Reclasificar
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'har')) like 'Elija una clase de tamaño%', 'no pasa a otra familia');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'soy')) like 'Elija una clase de tamaño%', 'no pasa al producto base (sin clase)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'c1')) like 'El lote ya es%', 'no reclasifica a la misma clase');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'c12')) like 'Solo producción%', 'comercial no reclasifica');
select pg_temp.como(:'pro');
select public.reclasificar_lote(:'l1', :'c12', null);
select pg_temp.verificar((select producto_id from public.lotes_producidos where id = :'l1') = :'c12', 'el lote pasa a C-1:C-2 y conserva el número');
select pg_temp.verificar((select count(*) = 1 and bool_and(producto_anterior_id = :'c1' and producto_nuevo_id = :'c12' and estado_anterior = estado_nuevo
                                and motivo = 'Según la composición por tamaño')
                            from public.cambios_estado_lote where lote_id = :'l1' and tipo = 'reclasificacion'), 'queda en el historial');
select pg_temp.verificar((select cumple from public.requisitos_liberar(:'l1') where requisito = 'Composición por tamaño corresponde a C-1:C-2'), 'ahora la composición corresponde');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null, true)$$, :'l1', :'c1')) like 'No se cumple: Composición por tamaño corresponde a C-1%'
  or pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null, true)$$, :'l1', :'c1')) like 'Para liberar falta%', 'reclasificar y liberar respeta los requisitos (y no deja nada a medias)');
select pg_temp.verificar((select producto_id from public.lotes_producidos where id = :'l1') = :'c12', 'si liberar falla, la reclasificación tampoco queda');
reset role;

-- Liberado o ya cargado: no se reclasifica
select public.cambiar_estado_lote(:'l1', 'liberado', 'Prueba', false);
set role authenticated;
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'c23')) like 'El lote ya está liberado%', 'un lote liberado no se reclasifica');
select pg_temp.verificar(pg_temp.error_de('select public.composicion_lote(gen_random_uuid())') is not null, 'composicion_lote no se llama desde el panel');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'c23')) is not null, 'anónimo no reclasifica');
reset role;

-- Ya cargó un camión: se simula una carga del lote.
select a.id as asig from public.asignaciones a limit 1 \gset
select public.cambiar_estado_lote(:'l1', 'en_analisis', 'Prueba', false);
alter table public.cargas_lote disable trigger user;
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg, lote_producido_id)
values (:'asig', :'c12', 'T160-1', 'saco_50', 1, 50, :'l1');
alter table public.cargas_lote enable trigger user;
set role authenticated;
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reclasificar_lote('%s', '%s', null)$$, :'l1', :'c23')) like 'El lote ya cargó algún camión%', 'un lote que ya cargó no se reclasifica');
reset role;
delete from public.cargas_lote where lote_producido_id = :'l1';
delete from public.cambios_estado_lote where lote_id = :'l1' and tipo = 'reclasificacion';
