-- Control de producción · R1: tipo de producto en la recepción y descuentos por tabla.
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

insert into auth.users (email) values ('pro171@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com171@reynales.test') returning id as com \gset
insert into auth.users (email) values ('tab171@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as leche from public.lineas_planta where codigo = 'leche' \gset
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya hilum blanco 171', 'SH-171', 'materia_prima', 'SH') returning id as sh \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya industria 171', 'SI-171', 'materia_prima', 'SI') returning id as si \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Poroto mungo 171', 'PM-171', 'aditivo', 'PM') returning id as pm \gset
select id as terminado from public.productos where tipo_material = 'terminado' limit 1 \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SL-171A', 'Hilum 171', 'silo', :'sh') returning id as silo_sh \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SL-171B', 'Industria 171', 'silo', :'si') returning id as silo_si \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SL-171C', 'Poroto 171', 'silo', :'pm') returning id as silo_pm \gset

-- Permisos: comercial no edita tablas; producción sí.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'sh', '{"humedad":[]}')) like 'Solo el administrador%', 'comercial no edita la tabla de descuentos');
select pg_temp.verificar(pg_temp.error_de('insert into public.descuentos_recepcion (producto_id, factor, desde, descuento_pct) select id, ''humedad'', 1, 1 from public.productos limit 1') is not null, 'nadie escribe la tabla directo');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'terminado', '{}')) like '%no es materia prima%', 'solo materia prima o aditivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'sh',
  '{"humedad":[{"desde":14.1,"pct":2},{"desde":13.1,"pct":1.2}]}')) like '%menor a mayor%', 'rangos desordenados se rechazan');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_descuentos_recepcion(%L, %L)', :'sh',
  '{"humedad":[{"desde":13.1,"pct":120}]}')) like '%entre 0 y 100%', 'descuento > 100 % se rechaza');
select public.guardar_descuentos_recepcion(:'sh', jsonb_build_object(
  'humedad_tope', 16, 'impurezas_tope', 4,
  'humedad', jsonb_build_array(jsonb_build_object('desde', 13.1, 'pct', 1.2), jsonb_build_object('desde', 14.1, 'pct', 2), jsonb_build_object('desde', 15.1, 'pct', 3.5)),
  'impurezas', jsonb_build_array(jsonb_build_object('desde', 1.1, 'pct', 0.8), jsonb_build_object('desde', 2.1, 'pct', 2)),
  'lineas', jsonb_build_array(:'leche')));
select public.guardar_descuentos_recepcion(:'pm', jsonb_build_object('humedad', jsonb_build_array(jsonb_build_object('desde', 12, 'pct', 1))));
select public.guardar_proveedor(null, '{"codigo":"PR-171","nombre":"Productor 171"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.guardar_proveedor(null, '{"codigo":"AD-171","nombre":"Aditivos 171"}', array[:'t_adi']::uuid[]) as p_adi \gset

-- Hilum blanco con tabla: 24.240 kg, humedad 14,2 → 2 %, impurezas 1,8 → 0,8 % = 678,7 kg
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'sh', 'silo_id', :'silo_sh',
  'placa', '1717-AAA', 'bruto_kg', 38420, 'tara_kg', 14180, 'humedad_pct', 14.2, 'impurezas_pct', 1.8)) as r1 \gset
-- Industria sin tabla: fórmula de siempre (13 % y 1 %): 20.000 kg, 14 % → 229,9 + 2 % → 200 = 429,9
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'si', 'silo_id', :'silo_si',
  'placa', '1717-BBB', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 14, 'impurezas_pct', 2)) as r2 \gset
-- Hilum bajo el primer rango: sin descuento
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'sh', 'silo_id', :'silo_sh',
  'placa', '1717-CCC', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 12.5, 'impurezas_pct', 0.5)) as r3 \gset
-- Hilum sobre el último rango: aplica el último (3,5 %) aunque pase el tope (solo alerta)
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'sh', 'silo_id', :'silo_sh',
  'placa', '1717-DDD', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 18, 'impurezas_pct', 1)) as r4 \gset
-- Poroto mungo (aditivo) con tabla de humedad: 5.000 kg × 1 % = 50; lote con su prefijo
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'pm', 'silo_id', :'silo_pm',
  'placa', '1717-EEE', 'bruto_kg', 8000, 'tara_kg', 3000, 'humedad_pct', 12.5)) as r5 \gset
-- Silo de otro tipo: no
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_recepcion(%L)', jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'si', 'silo_id', :'silo_sh',
  'placa', '1717-FFF', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 13, 'impurezas_pct', 1))) like '%es para otro producto%', 'un silo guarda un solo tipo');
select public.silos_para_consumo() as silos \gset
reset role;

select pg_temp.verificar((select descuento_kg = 678.7 and descuento_humedad_pct = 2 and descuento_impurezas_pct = 0.8 from public.recepciones_planta where id = :'r1'), 'tabla: 2 % + 0,8 % de 24.240 kg = 678,7 kg');
select pg_temp.verificar((select descuento_kg = 429.9 and descuento_humedad_pct is null and descuento_impurezas_pct is null from public.recepciones_planta where id = :'r2'), 'sin tabla: fórmula sobre la base');
select pg_temp.verificar((select descuento_kg = 0 and descuento_humedad_pct = 0 from public.recepciones_planta where id = :'r3'), 'bajo el primer rango: sin descuento');
select pg_temp.verificar((select descuento_humedad_pct = 3.5 from public.recepciones_planta where id = :'r4'), 'sobre el último rango: último %');
select pg_temp.verificar((select r.descuento_kg = 50 and l.codigo like 'PM-%' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r5'), 'aditivo con tabla y prefijo propio');
select pg_temp.verificar((select l.codigo like 'SH-%' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'lote de hilum con prefijo SH');
select pg_temp.verificar((select recepcion_humedad_tope = 16 and recepcion_impurezas_tope = 4 from public.productos where id = :'sh'), 'topes guardados');
select pg_temp.verificar((select count(*) = 1 from public.lineas_materia_prima where producto_id = :'sh' and linea_id = :'leche'), 'hilum marcado para la línea de leche');
select pg_temp.verificar((select count(*) = 5 from public.descuentos_recepcion where producto_id = :'sh'), '5 rangos de hilum');
select pg_temp.verificar((select bool_or(l ->> 'producto_id' = :'sh' and l -> 'lineas' ? :'leche')
                            from jsonb_array_elements(:'silos'::jsonb) s, jsonb_array_elements(s -> 'lotes') l), 'la tableta recibe las líneas del producto');

-- Guardar de nuevo reemplaza (sin líneas = cualquiera)
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_descuentos_recepcion(:'sh', '{"humedad":[{"desde":13.5,"pct":1}]}');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.descuentos_recepcion where producto_id = :'sh'), 'guardar reemplaza la tabla');
select pg_temp.verificar((select count(*) = 0 from public.lineas_materia_prima where producto_id = :'sh'), 'sin líneas: cualquiera lo usa');
select pg_temp.verificar((select recepcion_humedad_tope is null from public.productos where id = :'sh'), 'tope vacío');

-- Lectura: personal sí, anon no
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.descuentos_recepcion), 'la tableta no lee la tabla de descuentos');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.descuentos_recepcion') is not null, 'anon no lee descuentos');
reset role;
