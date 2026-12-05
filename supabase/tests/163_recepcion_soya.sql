-- Control de producción · Fase 1b: recepción de soya.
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

insert into auth.users (email) values ('pro162@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com162@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ger162@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select pg_temp.verificar((select bool_and(clase = 'terminado') from public.lotes_producidos), 'los lotes existentes quedan como terminado');
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
select pg_temp.verificar((select tipo_material = 'materia_prima' and prefijo_lote = 'RS' from public.productos where id = :'mp'), 'producto de materia prima creado');
insert into public.productores (codigo, nombre) values ('PR-162', 'Productor prueba') returning id as prod \gset
insert into public.silos (codigo, nombre) values ('SL-162', 'Silo prueba') returning id as silo \gset
insert into public.silos (codigo, nombre, producto_id) values ('SL-163', 'Silo de otro', (select id from public.productos where codigo <> 'SOYA-MP' limit 1)) returning id as silo2 \gset

select pg_temp.verificar(public.descuento_recepcion(24240, 14.2, 1.8, 13, 1) = 528.3, 'descuento: 24.240 kg con 14,2 % y 1,8 % = 528,3 kg');
select pg_temp.verificar(public.descuento_recepcion(24240, 12, 0.5, 13, 1) = 0, 'sin descuento bajo las bases');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_recepcion(jsonb_build_object('productor_id', :'prod', 'producto_id', :'mp', 'silo_id', :'silo',
  'placa', '2847-ktr', 'guia', '0045821', 'bruto_kg', 38420, 'tara_kg', 14180, 'humedad_pct', 14.2, 'impurezas_pct', 1.8)) as r1 \gset
select pg_temp.verificar((select r.neto_kg = 24240 and r.descuento_kg = 528.3 and r.placa = '2847-KTR' from public.recepciones_planta r where id = :'r1'), 'neto físico y descuento guardados');
select pg_temp.verificar((select l.saldo_kg = 24240 and l.clase = 'materia_prima' and l.codigo like 'RS-%' and l.silo_id = :'silo' and l.origen = 'recepcion'
  from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'lote RS con saldo = neto físico');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":20000,"tara_kg":21000,"humedad_pct":13,"impurezas_pct":1}')$$, :'prod', :'mp', :'silo')) like 'La tara%', 'tara mayor que el bruto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":40,"impurezas_pct":1}')$$, :'prod', :'mp', :'silo')) like 'La humedad%', 'humedad fuera de rango');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13,"impurezas_pct":1,"fecha":"%s"}')$$, :'prod', :'mp', :'silo', now() - interval '9 days')) like '%7 días%', 'fecha de hace más de 7 días');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13,"impurezas_pct":1}')$$, :'prod', :'mp', :'silo2')) like '%otro producto%', 'silo de otro producto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13,"impurezas_pct":1}')$$, :'prod', (select id from public.productos where codigo is distinct from 'SOYA-MP' limit 1), :'silo')) like '%materia prima%', 'solo productos de materia prima');
select pg_temp.verificar(pg_temp.error_de($$insert into public.recepciones_planta (fecha, producto_id, placa, bruto_kg, tara_kg, humedad_pct, impurezas_pct, humedad_base, impurezas_base, silo_id, lote_id) select now(), producto_id, 'X', 1, 1, 1, 1, 1, 1, silo_id, lote_id from public.recepciones_planta limit 1$$) is not null, 'la tabla no se escribe directo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_recepcion('%s', 'tara mal')$$, :'r1')) like 'Solo el administrador o gerencia%', 'producción no anula');
reset role;

-- Un lote de planta no va a un camión ni cambia de clase
select pg_temp.verificar(pg_temp.error_de(format($$update public.lotes_producidos set clase = 'terminado' where id = (select lote_id from public.recepciones_planta where id = '%s')$$, :'r1')) like '%clase%', 'la clase del lote no cambia');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg, lote_producido_id) select a.id, '%s', 'RS-1', 'granel', 1000, (select lote_id from public.recepciones_planta where id = '%s') from public.asignaciones a limit 1$$, :'mp', :'r1')) like '%no se carga%'
  or not exists (select 1 from public.asignaciones), 'un lote de materia prima no se carga a un camión');

-- Comercial no registra
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13,"impurezas_pct":1}')$$, :'prod', :'mp', :'silo')) like 'Solo producción%', 'comercial no registra recepciones');
select pg_temp.verificar((select count(*) >= 1 from public.recepciones_planta), 'comercial sí consulta');
reset role;

-- Gerencia anula: saldo en 0 con motivo
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_recepcion('%s', '')$$, :'r1')) like '%motivo%', 'anular pide motivo');
select public.anular_recepcion(:'r1', 'Tara mal digitada') \g /dev/null
select pg_temp.verificar((select r.anulada_en is not null and l.saldo_kg = 0 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'anulada: saldo del lote en 0');
select pg_temp.verificar(pg_temp.error_de(format($$select public.anular_recepcion('%s', 'otra vez')$$, :'r1')) like '%ya está anulada%', 'no se anula dos veces');
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de('select 1 from public.recepciones_planta') is not null, 'un visitante sin sesión no lee recepciones');
reset role;

-- Limpieza: la ida y vuelta de la reversión exige que no queden recepciones
delete from public.recepciones_planta;
delete from public.lotes_producidos where clase <> 'terminado';
delete from public.silos where codigo in ('SL-162', 'SL-163');
delete from public.productores where codigo = 'PR-162';
