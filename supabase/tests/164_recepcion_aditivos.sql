-- Control de producción · Fase 1c: aditivos en cuarentena y lotes de apertura.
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

insert into auth.users (email) values ('pro164@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('alm164@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

insert into public.productos (nombre, tipo_material, alergeno) values ('Expeller de maní prueba', 'aditivo', 'mani') returning id as adi \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
insert into public.productores (codigo, nombre) values ('PR-164', 'Productor 164') returning id as prod \gset
insert into public.silos (codigo, nombre, tipo) values ('ALM-164', 'Almacén sin alérgeno', 'almacen') returning id as sin_al \gset
insert into public.silos (codigo, nombre, tipo, admite_alergeno) values ('ALM-165', 'Almacén alérgenos', 'almacen', true) returning id as con_al \gset

select set_config('request.jwt.claims', json_build_object('sub', :'alm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","proveedor":"Aceitera El Sol","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":20000,"tara_kg":12000,"humedad_pct":9.8}')$$, :'adi', :'sin_al')) like '%alérgeno%', 'un aditivo con maní no va a un silo sin alérgenos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":20000,"tara_kg":12000,"humedad_pct":9.8}')$$, :'adi', :'con_al')) like '%proveedor%', 'el aditivo pide proveedor');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","proveedor":"X SA","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":20000,"tara_kg":12000,"humedad_pct":9.8}')$$, :'mp', :'con_al')) like '%aditivo activo%', 'el aditivo debe ser un producto de tipo aditivo');
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor', 'Aceitera El Sol', 'producto_id', :'adi', 'silo_id', :'con_al',
  'placa', '3120-plk', 'guia', '7781', 'bruto_kg', 20000, 'tara_kg', 12000, 'humedad_pct', 9.8)) as r1 \gset
select l.id as lote1 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1' \gset
select pg_temp.verificar((select l.codigo like 'RA-%' and l.clase = 'aditivo' and l.estado = 'en_analisis' and l.saldo_kg = 8000
  and r.descuento_kg = 0 and r.impurezas_pct is null and r.productor_id is null
  from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'aditivo RA en cuarentena con 8.000 kg y sin descuento');
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor', 'Otro', 'producto_id', :'adi', 'silo_id', :'con_al',
  'placa', 'AAA111', 'bruto_kg', 5000, 'tara_kg', 3000, 'humedad_pct', 9)) as r2 \gset
select pg_temp.verificar((select count(distinct l.codigo) = 2 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id in (:'r1', :'r2')), 'los aditivos del día tienen números distintos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.rechazar_aditivo('%s', 'aflatoxinas altas')$$, :'lote1')) like 'Solo producción%', 'almacén no rechaza');
reset role;

-- Producción rechaza; el lote queda fijo
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.rechazar_aditivo('%s', 'no')$$, :'lote1')) like '%por qué%', 'rechazar pide motivo');
select public.rechazar_aditivo(:'lote1', 'Aflatoxinas sobre el límite') \g /dev/null
select pg_temp.verificar((select estado = 'rechazado' from public.lotes_producidos where id = :'lote1'), 'aditivo rechazado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.decidir_lote('%s', 'liberar', 'liberar igual por favor')$$, :'lote1')) is not null and (select estado = 'rechazado' from public.lotes_producidos where id = :'lote1'), 'un aditivo rechazado no se libera');
-- Soya sigue funcionando con la nueva versión
select public.registrar_recepcion(jsonb_build_object('productor_id', :'prod', 'producto_id', :'mp', 'silo_id', :'con_al',
  'placa', '2847-KTR', 'bruto_kg', 38420, 'tara_kg', 14180, 'humedad_pct', 14.2, 'impurezas_pct', 1.8)) as r3 \gset
select pg_temp.verificar((select descuento_kg = 528.3 and impurezas_pct = 1.8 from public.recepciones_planta where id = :'r3'), 'la soya sigue con su descuento');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"productor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"AAA1","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13}')$$, :'prod', :'mp', :'con_al')) like '%impurezas%', 'la soya pide impurezas');

-- Lotes de apertura
select public.registrar_lote_apertura(jsonb_build_object('producto_id', :'mp', 'silo_id', :'con_al', 'kg', 120000, 'fecha', '2026-12-01')) as ap1 \gset
select pg_temp.verificar((select codigo = 'AP-0112-01' and clase = 'materia_prima' and origen = 'inventario_inicial' and estado = 'liberado' and saldo_kg = 120000
  from public.lotes_producidos where id = :'ap1'), 'lote de apertura de materia prima AP-0112-01');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_apertura('{"producto_id":"%s","silo_id":"%s","kg":1000}')$$, :'adi', :'sin_al')) like '%alérgeno%', 'apertura de aditivo respeta alérgenos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_apertura('{"producto_id":"%s","silo_id":"%s","kg":1000}')$$,
  (select id from public.productos where tipo_material = 'terminado' limit 1), :'con_al')) like '%materia prima o un aditivo%', 'apertura solo de materia prima o aditivo');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'alm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_lote_apertura('{"producto_id":"%s","silo_id":"%s","kg":1000}')$$, :'mp', :'con_al')) like 'Solo producción%', 'almacén no carga aperturas');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select public.registrar_lote_apertura('{}')$$) is not null, 'un visitante no carga aperturas');
reset role;

-- Limpieza: la ida y vuelta de la reversión exige que no queden aditivos ni aperturas
delete from public.cambios_estado_lote where lote_id in (select id from public.lotes_producidos where clase <> 'terminado');
delete from public.recepciones_planta;
delete from public.lotes_producidos where clase <> 'terminado';
delete from public.silos where codigo in ('ALM-164', 'ALM-165');
delete from public.productores where codigo = 'PR-164';
delete from public.productos where nombre = 'Expeller de maní prueba';
