-- Control de producción · RC0: correcciones de la recepción de planta.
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

insert into auth.users (email) values ('pro195@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger195@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 195', 'S-195', 'materia_prima', 'SN') returning id as soya \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya otra 195', 'SO-195', 'materia_prima', 'SO') returning id as soya2 \gset
insert into public.productos (nombre, codigo, tipo_material, alergeno) values ('Sésamo 195', 'SE-195', 'aditivo', 'sesamo') returning id as ses \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-195A', 'Libre 195', 'silo') returning id as libre \gset
insert into public.silos (codigo, nombre, tipo, admite_alergeno) values ('SL-195B', 'Granel alérgeno 195', 'silo', true) returning id as granel_al \gset
insert into public.silos (codigo, nombre, tipo, admite_alergeno) values ('ALM-195', 'Almacén alérgeno 195', 'almacen', true) returning id as alm_al \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-195","nombre":"Productor 195"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.guardar_proveedor(null, '{"codigo":"AD-195","nombre":"Aditivos 195"}', array[:'t_adi']::uuid[]) as p_adi \gset

-- 10. Historial de la tabla: cada guardado es una versión.
select public.guardar_descuentos_recepcion(:'soya', '{"humedad":[{"desde":13.1,"pct":1}]}');
select public.guardar_descuentos_recepcion(:'soya', '{"humedad":[{"desde":13.1,"pct":100}],"impurezas":[{"desde":0,"pct":100}]}');
select pg_temp.verificar((select count(*) = 2 and max(version) = 2 from public.descuentos_recepcion_versiones where producto_id = :'soya'), 'dos versiones de la tabla');
select pg_temp.verificar((select datos -> 'humedad' -> 0 ->> 'pct' = '1.00' from public.descuentos_recepcion_versiones where producto_id = :'soya' and version = 1), 'la versión 1 guarda la tabla de entonces');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.descuentos_recepcion_versiones (producto_id, version, datos) values (%L, 9, ''{}'')', :'soya')) is not null, 'nadie escribe las versiones directo');

-- 2, 6, 8, 3. Pesos con decimales, descuento tope en el neto, código con año, doble envío.
select gen_random_uuid() as uid1 \gset
select public.registrar_recepcion(jsonb_build_object('uid', :'uid1', 'proveedor_id', :'p_soya', 'producto_id', :'soya', 'silo_id', :'libre',
  'placa', '1950-AAA', 'bruto_kg', 25000.46, 'tara_kg', 15000.04, 'humedad_pct', 20, 'impurezas_pct', 5)) as r1 \gset
select public.registrar_recepcion(jsonb_build_object('uid', :'uid1', 'proveedor_id', :'p_soya', 'producto_id', :'soya', 'silo_id', :'libre',
  'placa', '1950-AAA', 'bruto_kg', 25000.46, 'tara_kg', 15000.04, 'humedad_pct', 20, 'impurezas_pct', 5)) as r1b \gset
reset role;
select pg_temp.verificar(:'r1' = :'r1b', 'el mismo envío repetido devuelve la misma recepción');
select pg_temp.verificar((select count(*) = 1 from public.recepciones_planta where uid = :'uid1'), 'el doble envío no crea otra recepción');
select pg_temp.verificar((select r.neto_kg = l.kg_producidos and l.saldo_kg = r.neto_kg and r.neto_kg = 10000.5
                            from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'lote y recepción con el mismo neto redondeado');
select pg_temp.verificar((select descuento_kg = neto_kg from public.recepciones_planta where id = :'r1'), 'el descuento no pasa del neto (100 % + 100 %)');
select pg_temp.verificar((select l.codigo = 'SN-' || to_char(r.fecha at time zone 'America/La_Paz', 'DDMMYY') || '-01'
                            from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'código con año SN-DDMMAA-01');
select pg_temp.verificar((select r.descuentos_version_id = v.id from public.recepciones_planta r
                            join public.descuentos_recepcion_versiones v on v.producto_id = r.producto_id and v.version = 2 where r.id = :'r1'), 'la recepción guarda la versión que aplicó');

set role authenticated;
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'soya', 'silo_id', :'libre',
  'placa', '1950-BBB', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 12, 'impurezas_pct', 1)) as r2 \gset
select pg_temp.verificar((select l.codigo like 'SN-%-02' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r2'), 'segundo camión del día: -02');

-- 5. Un silo libre con saldo de un tipo no recibe otro tipo.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1950-CCC","bruto_kg":30000,"tara_kg":10000,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'p_soya', :'soya2', :'libre')) like '%todavía tiene Soya 195%', 'silo libre con soya no recibe otro tipo');
-- 9. Límites por tipo.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1950-DDD","bruto_kg":600,"tara_kg":100,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'p_soya', :'soya', :'libre')) like '%entre 1.000 y 60.000%', 'soya: bruto desde 1.000 kg');
-- 1. Aditivo en cuarentena: almacén de sacos sí; silo granel con producto, no.
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'ses', 'silo_id', :'granel_al',
  'placa', '1950-EEE', 'bruto_kg', 600, 'tara_kg', 100, 'humedad_pct', 4.5)) as a1 \gset
select pg_temp.verificar((select neto_kg = 500 and humedad_pct = 4.5 from public.recepciones_planta where id = :'a1'), 'aditivo de 600 kg con 4,5 % de humedad');
select pg_temp.verificar((select l.codigo like 'RA-%-01' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'a1'), 'aditivo sin prefijo: RA con año');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_recepcion('{"tipo":"aditivo","proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1950-FFF","bruto_kg":600,"tara_kg":100,"humedad_pct":5}')$$,
  :'p_adi', :'ses', :'granel_al')) like '%silo vacío%', 'aditivo en cuarentena no se mezcla en un silo granel con producto');
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'ses', 'silo_id', :'alm_al',
  'placa', '1950-GGG', 'bruto_kg', 600, 'tara_kg', 100, 'humedad_pct', 5)) as a2 \gset
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'p_adi', 'producto_id', :'ses', 'silo_id', :'alm_al',
  'placa', '1950-HHH', 'bruto_kg', 700, 'tara_kg', 100, 'humedad_pct', 5)) as a3 \gset
select pg_temp.verificar(:'a3' is not null, 'en un almacén de sacos sí comparte lugar');
reset role;

-- 5. Un silo con saldo no cambia de tipo ni deja de admitir alérgenos.
select pg_temp.verificar(pg_temp.error_de(format('update public.silos set producto_id = %L where id = %L', :'soya2', :'libre')) like '%vacíelo%', 'silo con soya no cambia de tipo');
select pg_temp.verificar(pg_temp.error_de(format('update public.silos set admite_alergeno = false where id = %L', :'alm_al')) like '%Admite alérgeno%', 'con sésamo dentro no deja de admitir alérgenos');
update public.silos set producto_id = :'soya' where id = :'libre';
select pg_temp.verificar((select producto_id = :'soya' from public.silos where id = :'libre'), 'sí se le asigna el tipo que ya tiene');

-- 4. Rechazar aditivo: saldo en 0.
set role authenticated;
select public.rechazar_aditivo((select lote_id from public.recepciones_planta where id = :'a2'), 'Olor rancio al abrir');
reset role;
select pg_temp.verificar((select l.estado = 'rechazado' and l.saldo_kg = 0 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'a2'), 'aditivo rechazado con saldo 0');
select pg_temp.verificar((select count(*) = 1 from public.movimientos_lote m join public.recepciones_planta r on r.lote_id = m.lote_id where r.id = :'a2' and m.tipo = 'rechazo' and m.kg = -500), 'movimiento de rechazo');

-- 7. Anular: con consumo y ajuste que dejan el saldo igual, no se puede.
insert into public.movimientos_lote (lote_id, tipo, kg, motivo, motivo_tipo)
select lote_id, 'ajuste', -1000, 'prueba', 'conteo' from public.recepciones_planta where id = :'r2';
insert into public.movimientos_lote (lote_id, tipo, kg, motivo, motivo_tipo)
select lote_id, 'ajuste', 1000, 'prueba', 'conteo' from public.recepciones_planta where id = :'r2';
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_recepcion(%L, ''error de placa'')', :'r2')) like '%ya tuvo movimientos%', 'no se anula un lote que ya se movió');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_recepcion(%L, ''prueba'')', :'a2')) like '%ya está rechazado%', 'no se anula un aditivo rechazado');
select public.anular_recepcion(:'r1', 'Pesos con decimales de prueba');
reset role;
select pg_temp.verificar((select l.saldo_kg = 0 from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r1'), 'la recepción con decimales sí se anula');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.sugerir_codigo_recepcion(uuid, date)', 'execute'), 'anon no sugiere códigos');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.silo_rechaza_producto(public.silos, public.productos, boolean)', 'execute'), 'la regla de silos es interna');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.foto_descuentos(uuid)', 'execute'), 'la foto de la tabla es interna');
