-- Control de producción · RC1: recepción en dos pesadas.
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

insert into auth.users (email) values ('pro196@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger196@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com196@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
insert into public.productos (nombre, codigo, tipo_material, prefijo_lote) values ('Soya 196', 'S-196', 'materia_prima', 'SD') returning id as soya \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('SL-196A', 'Silo 196', 'silo', 100000) returning id as silo \gset
insert into public.silos (codigo, nombre, tipo, capacidad_kg) values ('SL-196B', 'Silo chico 196', 'silo', 12000) returning id as chico \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-196","nombre":"Productor 196"}', array[:'t_soya']::uuid[]) as prov \gset

-- Historial de la placa: dos viajes cerrados con tara de 15.000 kg (en un paso).
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '1960-AAA', 'bruto_kg', 40000, 'tara_kg', 15000, 'humedad_pct', 12, 'impurezas_pct', 1)) as h1 \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '1960-AAA', 'bruto_kg', 41000, 'tara_kg', 15200, 'humedad_pct', 12, 'impurezas_pct', 1)) as h2 \gset
select pg_temp.verificar((select mediana = 15100 and viajes = 2 from public.tara_habitual_placa(' 1960-aaa ')), 'tara habitual: mediana de la placa');

-- 1ª pesada.
select gen_random_uuid() as uid1 \gset
select public.registrar_entrada_recepcion(jsonb_build_object('uid', :'uid1', 'proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '1960-aaa', 'guia', 'G-1', 'ticket', 'T-100', 'bruto_kg', 40500.04, 'humedad_pct', 15, 'impurezas_pct', 2)) as e1 \gset
select public.registrar_entrada_recepcion(jsonb_build_object('uid', :'uid1', 'proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '1960-aaa', 'guia', 'G-1', 'ticket', 'T-100', 'bruto_kg', 40500.04, 'humedad_pct', 15, 'impurezas_pct', 2)) as e1b \gset
reset role;
select pg_temp.verificar(:'e1' = :'e1b', 'el envío repetido de la entrada devuelve la misma');
select pg_temp.verificar((select estado = 'en_planta' and tara_kg is null and lote_id is null and neto_kg is null and bruto_kg = 40500
                                 and placa = '1960-AAA' and ticket_entrada = 'T-100' and entrada_en is not null
                            from public.recepciones_planta where id = :'e1'), 'entrada en planta sin tara ni lote');

set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrada_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1960-AAA","guia":"G-2","ticket":"T-2","bruto_kg":30000,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'prov', :'soya', :'silo')) like '%ya está en planta%', 'la misma placa no entra dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrada_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1960-BBB","ticket":"T-2","bruto_kg":30000,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'prov', :'soya', :'silo')) like '%número de guía%', 'la guía es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_entrada_recepcion('{"proveedor_id":"%s","producto_id":"%s","silo_id":"%s","placa":"1960-BBB","guia":"G-2","bruto_kg":30000,"humedad_pct":12,"impurezas_pct":1}')$$,
  :'prov', :'soya', :'silo')) like '%ticket de la balanza%', 'el ticket es obligatorio');

-- Alertas: tara lejos de la habitual (±10 %) y tara muy baja.
select pg_temp.verificar((select jsonb_array_length(public.alertas_salida_recepcion(:'e1', 15500)) = 0), 'tara dentro del 10 %: sin alertas');
select pg_temp.verificar((select public.alertas_salida_recepcion(:'e1', 18000) @> '[{"tipo":"tara_habitual"}]'), 'tara a +19 %: alerta de tara habitual');
select pg_temp.verificar((select public.alertas_salida_recepcion(:'e1', 15.1) @> '[{"tipo":"tara_baja"}]'), 'tara de 15,1 kg: tara muy baja (¿punto de miles?)');
select pg_temp.verificar((select public.alertas_salida_recepcion(:'e1', 38000) @> '[{"tipo":"neto_fuera"}]'), 'neto de 2,5 t: fuera de rango');

-- 2ª pesada.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":18000,"ticket":"T-101"}')$$, :'e1')) like '%confirme las alertas%', 'con alertas sin confirmar no cierra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":41000,"ticket":"T-101"}')$$, :'e1')) like '%menor que el bruto%', 'tara mayor que el bruto');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000}')$$, :'e1')) like '%ticket de la balanza%', 'la salida pide ticket');
select public.registrar_salida_recepcion(:'e1', '{"tara_kg":18000,"ticket":"T-101","confirmar_alertas":true}') as s1 \gset
select public.registrar_salida_recepcion(:'e1', '{"tara_kg":17000,"ticket":"T-999","confirmar_alertas":true}') as s1b \gset
reset role;
select pg_temp.verificar(:'s1' = :'e1' and :'s1b' = :'e1', 'la salida repetida devuelve la misma recepción');
select pg_temp.verificar((select r.estado = 'cerrada' and r.tara_kg = 18000 and r.neto_kg = 22500 and l.kg_producidos = 22500 and l.saldo_kg = 22500
                                 and r.ticket_salida = 'T-101' and r.salida_en is not null and r.salida_por = :'pro'
                                 and jsonb_array_length(r.alertas_salida) = 1
                            from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'e1'), 'cerrada: lote con el neto y alertas confirmadas guardadas');
-- Descuento sin tabla: humedad (15-13)/(100-13) y impurezas (2-1) % del neto.
select pg_temp.verificar((select descuento_kg = round(22500 * 2 / 87.0 + 22500 * 0.01, 1) from public.recepciones_planta where id = :'e1'), 'descuento con las bases guardadas en la entrada');
select pg_temp.verificar((select l.codigo like 'SD-%-03' from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'e1'), 'código del lote del día de la salida');

-- Silo lleno: alerta.
set role authenticated;
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'chico',
  'placa', '1960-CCC', 'guia', 'G-3', 'ticket', 'T-3', 'bruto_kg', 30000, 'humedad_pct', 12, 'impurezas_pct', 1)) as e2 \gset
select pg_temp.verificar((select public.alertas_salida_recepcion(:'e2', 15000) @> '[{"tipo":"silo_lleno"}]'), 'neto de 15 t no cabe en un silo de 12 t');

-- Anular un camión en planta: no toca inventario y libera la placa.
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
select public.anular_recepcion(:'e2', 'Se fue sin descargar');
reset role;
select pg_temp.verificar((select anulada_en is not null and lote_id is null from public.recepciones_planta where id = :'e2'), 'entrada anulada sin lote');
set role authenticated;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"T-4"}')$$, :'e2')) like '%anulada%', 'no se pesa la salida de una entrada anulada');
select public.registrar_entrada_recepcion(jsonb_build_object('proveedor_id', :'prov', 'producto_id', :'soya', 'silo_id', :'silo',
  'placa', '1960-CCC', 'guia', 'G-4', 'ticket', 'T-4', 'bruto_kg', 30000, 'humedad_pct', 12, 'impurezas_pct', 1)) as e3 \gset
select pg_temp.verificar(:'e3' is not null, 'la placa anulada vuelve a entrar');

-- Ajustes: producción sí, comercial no; rangos.
select public.guardar_ajustes_recepcion(15, 14, 1.5);
select pg_temp.verificar(pg_temp.error_de('select public.guardar_ajustes_recepcion(60, 14, 1.5)') like '%1 a 50%', 'tolerancia fuera de rango');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de('select public.guardar_ajustes_recepcion(10, 13, 1)') like '%Solo el administrador%', 'comercial no cambia los ajustes');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_salida_recepcion(%L, '{"tara_kg":15000,"ticket":"T-5"}')$$, :'e3')) like '%Solo producción%', 'comercial no pesa salidas');
reset role;
select pg_temp.verificar((select valor::text::numeric = 15 from public.configuracion where clave = 'recepcion_tara_tolerancia_pct'), 'tolerancia guardada en 15 %');
select pg_temp.verificar((select valor::text::numeric = 14 from public.configuracion where clave = 'recepcion_humedad_base'), 'humedad base guardada');
update public.configuracion set valor = '10' where clave = 'recepcion_tara_tolerancia_pct';
update public.configuracion set valor = '13' where clave = 'recepcion_humedad_base';
update public.configuracion set valor = '1' where clave = 'recepcion_impurezas_base';

-- Integridad: cerrada sin lote no se puede.
select pg_temp.verificar(pg_temp.error_de(format('update public.recepciones_planta set estado = ''cerrada'' where id = %L', :'e3')) is not null, 'cerrada exige tara y lote');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_entrada_recepcion(jsonb)', 'execute'), 'anon no registra entradas');
select pg_temp.verificar(not has_function_privilege('anon', 'public.registrar_salida_recepcion(uuid, jsonb)', 'execute'), 'anon no registra salidas');
select pg_temp.verificar(not has_function_privilege('anon', 'public.tara_habitual_placa(text, uuid)', 'execute'), 'anon no ve taras');
select pg_temp.verificar(not has_function_privilege('anon', 'public.guardar_ajustes_recepcion(numeric, numeric, numeric)', 'execute'), 'anon no cambia ajustes');
