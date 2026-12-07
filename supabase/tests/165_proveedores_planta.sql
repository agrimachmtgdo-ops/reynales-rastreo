-- Control de producción · Proveedores unificados con tipos editables.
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

select pg_temp.verificar(to_regclass('public.productores') is null and to_regclass('public.proveedores') is not null, 'productores pasa a proveedores');
select pg_temp.verificar((select count(*) = 2 from public.tipos_proveedor where recepcion in ('soya', 'aditivo')), 'tipos iniciales: productor de soya y aditivos');
select pg_temp.verificar((select is_nullable = 'NO' from information_schema.columns where table_name = 'recepciones_planta' and column_name = 'proveedor_id'), 'toda recepción lleva proveedor del catálogo');
select pg_temp.verificar(not exists (select 1 from information_schema.columns where table_name = 'recepciones_planta' and column_name in ('productor_id', 'proveedor')), 'sin productor_id ni proveedor escrito');
select pg_temp.verificar((select relrowsecurity from pg_class where relname = 'tipos_proveedor') and (select relrowsecurity from pg_class where relname = 'proveedores_tipos'), 'RLS en tipos');

insert into auth.users (email) values ('pro165@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com165@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' \gset
insert into public.productos (nombre, tipo_material) values ('Expeller prueba 165', 'aditivo') returning id as adi \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
insert into public.silos (codigo, nombre, tipo, admite_alergeno) values ('ALM-166', 'Almacén 166', 'almacen', true) returning id as silo \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Tipos editables
select public.guardar_catalogo_planta('tipos_proveedor', null, '{"nombre":"Envases","recepcion":"otro","orden":3}') as t_env \gset
select pg_temp.verificar((select recepcion = 'otro' from public.tipos_proveedor where id = :'t_env'), 'producción agrega un tipo');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('productores', null, '{"codigo":"X","nombre":"X"}')$$) like 'Catálogo desconocido%', 'productores ya no es un catálogo');
-- Proveedores con tipos
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_proveedor(null, '{"codigo":"PR-001","nombre":"Sin tipo"}', '{}')$$) like '%al menos un tipo%', 'el proveedor pide al menos un tipo');
select public.guardar_proveedor(null, '{"codigo":"pr-001","nombre":"Juan Mamani","zona":"San Julián"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.guardar_proveedor(null, '{"codigo":"PV-003","nombre":"Aceitera del Oriente","correo":"Ventas@Ejemplo.bo"}', array[:'t_adi', :'t_env']::uuid[]) as p_adi \gset
select pg_temp.verificar((select codigo = 'PR-001' from public.proveedores where id = :'p_soya'), 'código en mayúsculas');
select pg_temp.verificar((select correo = 'ventas@ejemplo.bo' from public.proveedores where id = :'p_adi'), 'correo en minúsculas');
select pg_temp.verificar((select count(*) = 2 from public.proveedores_tipos where proveedor_id = :'p_adi'), 'proveedor con dos tipos');
select public.guardar_proveedor(:'p_adi', '{"codigo":"PV-003","nombre":"Aceitera del Oriente S.A.","correo":"ventas@ejemplo.bo"}', array[:'t_adi']::uuid[]) \g /dev/null
select pg_temp.verificar((select count(*) = 1 from public.proveedores_tipos where proveedor_id = :'p_adi') and (select nombre = 'Aceitera del Oriente S.A.' from public.proveedores where id = :'p_adi'), 'editar cambia datos y quita un tipo');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_proveedor(null, '{"codigo":"PV-009","nombre":"Mal correo","correo":"no-es-correo"}', array[(select id from public.tipos_proveedor where recepcion = 'soya')])$$) is not null, 'correo inválido');
-- Recepción usa el tipo
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":20000,"tara_kg":12000,"humedad_pct":9.8}')$$, :'p_soya', :'adi', :'silo')) like '%proveedor activo de aditivos%', 'un productor de soya no entrega aditivo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":30000,"tara_kg":10000,"humedad_pct":13,"impurezas_pct":1}')$$, :'p_adi', :'mp', :'silo')) like '%proveedor activo de soya%', 'un proveedor de aditivos no entrega soya');
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'adi', 'silo_id', :'silo',
  'placa', '3120-PLK', 'bruto_kg', 20000, 'tara_kg', 12000, 'humedad_pct', 9.8)) as r1 \gset
select pg_temp.verificar((select proveedor_id = :'p_adi' from public.recepciones_planta where id = :'r1'), 'aditivo con proveedor del catálogo');
select public.registrar_recepcion(jsonb_build_object('productor_id', :'p_soya', 'producto_id', :'mp', 'silo_id', :'silo',
  'placa', '2847-KTR', 'bruto_kg', 38420, 'tara_kg', 14180, 'humedad_pct', 14.2, 'impurezas_pct', 1.8)) as r2 \gset
select pg_temp.verificar((select proveedor_id = :'p_soya' and descuento_kg = 528.3 from public.recepciones_planta where id = :'r2'), 'soya sigue igual (acepta productor_id antiguo)');
-- Tipo inactivo deja de habilitar la recepción
select public.guardar_catalogo_planta('tipos_proveedor', :'t_adi', '{"activo":false}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"3120-PLK","bruto_kg":20000,"tara_kg":12000,"humedad_pct":9.8}')$$, :'p_adi', :'adi', :'silo')) like '%proveedor activo de aditivos%', 'tipo inactivo no habilita la recepción');
select public.guardar_catalogo_planta('tipos_proveedor', :'t_adi', '{"activo":true}') \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.proveedores_tipos values ('%s', '%s')$$, :'p_soya', :'t_adi')) is not null, 'nadie escribe directo en los tipos del proveedor');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) >= 2 from public.proveedores) and (select count(*) >= 3 from public.tipos_proveedor), 'comercial lee proveedores y tipos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_proveedor(null, '{"codigo":"PV-010","nombre":"Comercial"}', array['%s']::uuid[])$$, :'t_soya')) like 'Solo el administrador%', 'comercial no edita proveedores');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.tipos_proveedor$$) is not null, 'un visitante no lee los tipos');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_proveedor(null, '{}', '{}')$$) is not null, 'un visitante no guarda proveedores');
reset role;

-- Limpieza para la ida y vuelta de la reversión
delete from public.recepciones_planta;
delete from public.movimientos_lote where lote_id in (select id from public.lotes_producidos where clase <> 'terminado');
delete from public.lotes_producidos where clase <> 'terminado';
delete from public.proveedores_tipos;
delete from public.proveedores;
delete from public.tipos_proveedor where nombre = 'Envases';
delete from public.silos where codigo = 'ALM-166';
delete from public.productos where id = :'adi';
