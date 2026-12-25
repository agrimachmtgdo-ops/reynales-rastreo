-- Estibaje de ventas locales (20280603120000). Los 20 casos que pidió Gerencia, con datos ficticios; todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
insert into auth.users (email) values ('ven610@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('ger610@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jaf610@reynales.test') returning id as jaf \gset
insert into auth.users (email) values ('con610@reynales.test') returning id as con \gset
insert into auth.users (email) values ('alm610@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('adm610@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('por610@reynales.test') returning id as por \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'ger', :'jaf', :'con');
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{porteria}' where id = :'por';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
select public.erp__hoy() as hoy \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente ficticio 610', 'BO', '6100001') returning id as cli, tercero_id as ter \gset
insert into public.clientes (razon_social, pais, nit_ruc) values ('Importador ficticio 610', 'PE', '6100002') returning id as clx \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto A 610', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as pa \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Producto B 610', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as pb \gset
create function pg_temp.lote(p_cod text, p_prod uuid, p_sacos int, p_pres text default 'saco_50') returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
  values (p_prod, p_cod, public.erp__hoy() - 60, public.erp__hoy() + 90, p_pres, 'liberado', 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres), 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres));
  return v;
end $$;
create function pg_temp.nota(p_ven uuid, p_unidad uuid, p_ter uuid, p_lineas jsonb) returns uuid language plpgsql as $$
declare v uuid;
begin
  perform pg_temp.como(p_ven);
  v := public.vl_nota_registrar(jsonb_build_object('unidad_id', p_unidad, 'tercero_id', p_ter, 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', p_lineas));
  update public.vl_notas set estado = 'lista' where id = v;
  return v;
end $$;
create function pg_temp.una(p_ven uuid, p_unidad uuid, p_ter uuid, p_prod uuid, p_sacos int) returns uuid language sql as $$
  select pg_temp.nota(p_ven, p_unidad, p_ter, jsonb_build_array(jsonb_build_object('producto_id', p_prod, 'sacos', p_sacos))) $$;
create function pg_temp.linea(p_nota uuid, p_prod uuid) returns uuid language sql as $$ select id from public.vl_lineas where nota_id = p_nota and producto_id = p_prod order by orden limit 1 $$;
create function pg_temp.c(p_linea uuid, variadic p text[]) returns jsonb language sql as $$
  select jsonb_agg(jsonb_build_object('linea_id', p_linea, 'lote_id', p[i], 'sacos', p[i + 1]::int) order by i) from generate_series(1, cardinality(p), 2) i $$;
-- Participaciones de un producto en sacos de 50: ternas modalidad, cuadrilla (o texto del responsable o método), sacos.
create function pg_temp.p(p_prod uuid, variadic p text[]) returns jsonb language sql as $$
  select jsonb_build_object('participaciones', jsonb_agg(jsonb_build_object('producto_id', p_prod, 'presentacion', 'saco_50', 'modalidad', p[i],
           'cuadrilla_id', case when p[i] = 'cuadrilla' then p[i + 1] end, 'responsable', case when p[i] = 'planta' then p[i + 1] end, 'metodo', case when p[i] = 'mecanizada' then p[i + 1] end,
           'cantidad', p[i + 2]::int) order by i)) from generate_series(1, cardinality(p), 3) i $$;
create function pg_temp.cargar(p_nota uuid, p jsonb, e jsonb) returns text language sql as $$ select pg_temp.falla(format('select public.vl_cargar_estiba(%L, %L, %L)', p_nota, p, e)) $$;
create function pg_temp.paga(p_nota uuid) returns numeric language sql as $$ select coalesce(sum(importe), 0) from public.estiba_labores where nota_id = p_nota and anulada_en is null $$;
create function pg_temp.pend(p_cua uuid) returns numeric language sql as $$ select coalesce(sum(monto_bs), 0) from public.erp_estiba_pendientes() where cuadrilla_id = p_cua $$;
create function pg_temp.labor(p_nota uuid, p_cua uuid) returns uuid language sql as $$ select id from public.estiba_labores where nota_id = p_nota and cuadrilla_id = p_cua and trabajo_id is null and anulada_en is null $$;
create function pg_temp.j(p_labor uuid) returns jsonb language sql as $$ select jsonb_build_object('labor_id', p_labor) $$;

select pg_temp.como(:'ger');
select public.vl_precio_fijar(:'yac', :'pa', 210, null); select public.vl_precio_fijar(:'yac', :'pb', 100, null);
delete from public.tarifas_estiba_vigencia where presentacion is not null;
select pg_temp.como(:'adm');
select public.guardar_cuadrilla(null, 'Cuadrilla A 610', 'Jefe A', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Cuadrilla B 610', 'Jefe B', null, true, 'externa') as qb \gset
select public.guardar_cuadrilla(null, 'Planta 610', 'Jefe planta', null, true, 'planta') as qp \gset
update public.terceros set documento = '610' || right(id::text, 4), tipo_documento = 'ci' where id in (select tercero_id from public.cuadrillas where id in (:'qa', :'qb'));
select tercero_id as ta from public.cuadrillas where id = :'qa' \gset
select tercero_id as tb from public.cuadrillas where id = :'qb' \gset
-- Directo a la tabla: en la corrida completa otra prueba ya pagó semanas anteriores y la función no deja cambiar esas fechas.
insert into public.tarifas_estiba_vigencia (presentacion, monto_bs, vigente_desde) values ('saco_50', 0.70, :'hoy'::date - 30);
select public.guardar_trabajo_estiba(null, 'Descarga 610', 'saco', true) as td \gset
select public.guardar_trabajo_estiba(null, 'Reenvasado 610', 'saco', true) as tr \gset
select public.guardar_trabajo_estiba(null, 'Maniobra 610', 'camion', true) as tm \gset
insert into public.tarifas_estiba_vigencia (trabajo_id, monto_bs, vigente_desde) values (:'td', 0.50, :'hoy'::date - 30);
insert into public.tarifas_estiba_vigencia (trabajo_id, monto_bs, vigente_desde) values (:'tm', 20, :'hoy'::date - 30);

-- Permisos y secreto de los montos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.vl_cargar_estiba(uuid, jsonb, jsonb)', 'execute') and not has_function_privilege('authenticated', 'public.estiba__trabajos(date, date)', 'execute')
  and not has_function_privilege('authenticated', 'public.estiba__registrar(uuid, jsonb, boolean)', 'execute') and not has_table_privilege('authenticated', 'public.estiba_labores', 'insert'), 'las piezas internas y la escritura directa están cerradas');
select pg_temp.como(:'alm');
select pg_temp.verificar(public.estiba_opciones()::text not like '%0.70%' and (public.estiba_opciones() ->> 've_montos') = 'false' and (public.estiba_opciones() -> 'presentaciones' -> 'saco_50' ->> 'con_tarifa') = 'true', 'Almacén sabe si hay tarifa, pero no cuánto es');
select pg_temp.como(:'por');
select pg_temp.verificar(pg_temp.falla('select public.estiba_trabajos_lista(current_date, current_date)') like '%Sin permiso%', 'Portería no lee los trabajos de estiba');

-- 1 y 2. 460 sacos en seis lotes, una sola cuadrilla.
select pg_temp.lote('A610-' || i, :'pa', s) as x from unnest(array[100, 75, 60, 50, 95, 80]) with ordinality u(s, i) \g /dev/null
select jsonb_agg(jsonb_build_object('lote', id, 'n', saldo_unidades) order by codigo) as lotes from public.lotes_producidos where codigo like 'A610-%' \gset
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 460) as n1 \gset
select jsonb_agg(jsonb_build_object('linea_id', pg_temp.linea(:'n1', :'pa'), 'lote_id', x ->> 'lote', 'sacos', x -> 'n')) as c1 from jsonb_array_elements(:'lotes') x \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n1', :'c1', '{}') like '%quién hizo la carga%', 'sin estibaje no se registra la carga');
select pg_temp.verificar(pg_temp.cargar(:'n1', :'c1', pg_temp.p(:'pa', 'cuadrilla', :'qa', '459')) like '%459 de 460%' and pg_temp.cargar(:'n1', :'c1', pg_temp.p(:'pa', 'cuadrilla', :'qa', '461')) like '%461 de 460%'
  and pg_temp.cargar(:'n1', :'c1', pg_temp.p(:'pa', 'cuadrilla', :'qa', '-460')) like '%Escriba los sacos%', 'ni faltantes, ni de más, ni negativos');
select pg_temp.verificar((select estado = 'lista' from public.vl_notas where id = :'n1') and not exists (select 1 from public.vl_cargas where nota_id = :'n1') and not exists (select 1 from public.estiba_labores where nota_id = :'n1')
  and (select sum(saldo_unidades) = 460 from public.lotes_producidos where codigo like 'A610-%'), 'si el estibaje está mal no queda la carga ni el descuento de sacos');
select pg_temp.verificar(pg_temp.cargar(:'n1', :'c1', pg_temp.p(:'pa', 'cuadrilla', :'qa', '460')) is null, '1 y 2 · 460 sacos en seis lotes con una cuadrilla, en un solo registro');
select pg_temp.verificar((select count(*) = 1 and sum(cantidad) = 460 and sum(importe) = 322 and min(tarifa) = 0.70 from public.estiba_labores where nota_id = :'n1') and (select count(*) = 6 from public.vl_cargas where nota_id = :'n1'),
  'seis lotes no multiplican el pago: 460 × 0,70 = Bs 322');
select pg_temp.verificar(pg_temp.cargar(:'n1', :'c1', pg_temp.p(:'pa', 'cuadrilla', :'qa', '460')) like '%ya fue cargada%' and (select count(*) = 1 from public.estiba_labores where nota_id = :'n1'), '17 · el segundo envío se rechaza sin otro estibaje ni otro descuento');
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_nota_registrar(%L, %L)', :'n1', pg_temp.p(:'pa', 'cuadrilla', :'qb', '460'))) like '%920 de 460%', 'no se puede pagar otra vez la misma carga');
select pg_temp.verificar((select total = (select sum(importe) from public.vl_lineas where nota_id = :'n1') from public.vl_notas where id = :'n1') and (select count(*) = 0 from public.erp_libro where tercero_id = :'ta'), 'el estibaje no cambia la nota ni mueve dinero');

-- 3 y 4. Relevo y personal propio: el ejemplo de Gerencia (200 + 180 + 80).
select pg_temp.lote('B610-1', :'pa', 5000) as lg \gset
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 460) as n2 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(pg_temp.linea(:'n2', :'pa'), :'lg', '460'), pg_temp.p(:'pa', 'cuadrilla', :'qa', '200', 'cuadrilla', :'qa', '260')) like '%dos veces%', 'la misma cuadrilla no va en dos filas');
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(pg_temp.linea(:'n2', :'pa'), :'lg', '460'), pg_temp.p(:'pa', 'cuadrilla', :'qp', '460')) like '%personal de planta%', 'la cuadrilla de planta no entra como externa');
select pg_temp.verificar(pg_temp.cargar(:'n2', pg_temp.c(pg_temp.linea(:'n2', :'pa'), :'lg', '460'), pg_temp.p(:'pa', 'cuadrilla', :'qa', '200', 'cuadrilla', :'qb', '180', 'planta', 'Encargado ficticio', '80')) is null, '3 y 4 · dos cuadrillas con relevo y personal propio');
select pg_temp.verificar((select sum(cantidad) = 460 and sum(cantidad) filter (where paga) = 380 and sum(importe) = 266 from public.estiba_labores where nota_id = :'n2'), 'físicos 460, remunerados 380, Bs 266; el personal propio no genera pago');

-- 5 y 6. Comprador y máquina.
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 50) as n3 \gset
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 40) as n4 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n3', pg_temp.c(pg_temp.linea(:'n3', :'pa'), :'lg', '50'), pg_temp.p(:'pa', 'comprador', '', '50')) is null and pg_temp.paga(:'n3') = 0, '5 · personal del comprador: queda anotado, sin obligación');
select pg_temp.verificar(pg_temp.cargar(:'n4', pg_temp.c(pg_temp.linea(:'n4', :'pa'), :'lg', '40'), pg_temp.p(:'pa', 'mecanizada', '', '40')) like '%método%', 'la carga mecanizada pide el método');
select pg_temp.verificar(pg_temp.cargar(:'n4', pg_temp.c(pg_temp.linea(:'n4', :'pa'), :'lg', '40'), pg_temp.p(:'pa', 'mecanizada', 'Montacargas', '40')) is null and pg_temp.paga(:'n4') = 0, '6 · carga mecanizada: sin pago de estiba manual');

-- 7, 8 y 9. Dos productos y presentaciones, trabajo adicional y tarifa que falta.
select pg_temp.lote('C610-1', :'pb', 500, 'saco_40') as lb \gset
select pg_temp.nota(:'ven', :'yac', :'ter', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 30), jsonb_build_object('producto_id', :'pb', 'sacos', 20), jsonb_build_object('producto_id', :'pa', 'sacos', 10))) as n5 \gset
select id as i51 from public.vl_lineas where nota_id = :'n5' order by orden limit 1 \gset
select id as i53 from public.vl_lineas where nota_id = :'n5' order by orden offset 2 limit 1 \gset
select pg_temp.c(:'i51', :'lg', '30') || pg_temp.c(pg_temp.linea(:'n5', :'pb'), :'lb', '20') || pg_temp.c(:'i53', :'lg', '10') as c5 \gset
select jsonb_build_object('participaciones', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'presentacion', 'saco_50', 'modalidad', 'cuadrilla', 'cuadrilla_id', :'qa', 'cantidad', 40),
         jsonb_build_object('producto_id', :'pb', 'presentacion', 'saco_40', 'modalidad', 'cuadrilla', 'cuadrilla_id', :'qa', 'cantidad', 20)),
       'trabajos', jsonb_build_array(jsonb_build_object('trabajo_id', :'td', 'cuadrilla_id', :'qb', 'cantidad', 25), jsonb_build_object('trabajo_id', :'tr', 'cuadrilla_id', :'qb', 'cantidad', 5), jsonb_build_object('trabajo_id', :'tm', 'cuadrilla_id', :'qb'))) as e5 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n5', :'c5', jsonb_set(:'e5', '{trabajos,0,cantidad}', '61')) like '%van de 1 a 60%', 'un trabajo por saco no pasa de los sacos de la nota');
select pg_temp.verificar(pg_temp.cargar(:'n5', :'c5', :'e5') is null, '7 y 8 · dos productos, dos presentaciones y trabajos adicionales');
select pg_temp.verificar((select importe = 28 from public.estiba_labores where nota_id = :'n5' and presentacion = 'saco_50') and (select importe is null and tarifa is null and paga from public.estiba_labores where nota_id = :'n5' and presentacion = 'saco_40')
  and (select importe = 12.50 from public.estiba_labores where nota_id = :'n5' and trabajo_id = :'td') and (select importe = 20 and cantidad = 1 from public.estiba_labores where nota_id = :'n5' and trabajo_id = :'tm'), '9 · sin tarifa el trabajo queda registrado y sin valor: nunca cero');
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_nota_registrar(%L, %L)', :'n5', jsonb_build_object('trabajos', jsonb_build_array(jsonb_build_object('trabajo_id', :'td', 'cuadrilla_id', :'qa', 'cantidad', 40))))) like '%ya hay 25 registrados%', 'el mismo trabajo no se paga dos veces por los mismos sacos');
select pg_temp.como(:'con');
select id as l40 from public.estiba_labores where nota_id = :'n5' and presentacion = 'saco_40' \gset
select pg_temp.verificar((select sin_tarifa from public.erp_estiba_pendientes() where labor_id = :'l40') and pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L, null)', 'acumulada', jsonb_build_array(pg_temp.j(:'l40')))) like '%Falta la tarifa%', 'sin tarifa no se liquida');
select pg_temp.como(:'ger');
select pg_temp.verificar(exists (select 1 from public.integridad_operaciones() where regla = 'estiba_sin_tarifa' and referencia = (select codigo from public.vl_notas where id = :'n5')), 'el panel avisa el trabajo sin tarifa');
select pg_temp.como(:'adm');
select public.fijar_tarifa_estiba_desde('saco_40', null, 0.90, :'hoy'::date - 5);
select pg_temp.verificar((select tarifa = 0.90 and importe = 18 from public.estiba_labores where id = :'l40'), 'al cargar la tarifa, el trabajo pendiente se valora solo');

-- 10. Tarifa según la fecha del trabajo.
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 100) as n6 \gset
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 100) as n7 \gset
update public.vl_notas set fecha = :'hoy'::date - 3 where id in (:'n6', :'n7');
select pg_temp.como(:'adm');
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.60, :'hoy'::date - 1); select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'hoy'::date);
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n6', pg_temp.c(pg_temp.linea(:'n6', :'pa'), :'lg', '100'), pg_temp.p(:'pa', 'cuadrilla', :'qb', '100') || jsonb_build_object('efectiva', now() - interval '1 day')) is null
  and pg_temp.cargar(:'n7', pg_temp.c(pg_temp.linea(:'n7', :'pa'), :'lg', '100'), pg_temp.p(:'pa', 'cuadrilla', :'qb', '100')) is null and pg_temp.paga(:'n6') = 60 and pg_temp.paga(:'n7') = 70, '10 · ayer rige 0,60 y hoy 0,70');
select pg_temp.verificar(pg_temp.cargar(:'n6', '[]', pg_temp.p(:'pa', 'cuadrilla', :'qb', '100') || jsonb_build_object('efectiva', now() + interval '2 hours')) is not null, 'la hora futura no se acepta');

-- Estiba semanal: camión y venta local en la misma cuenta; el camión se calcula igual que siempre.
insert into public.transportistas (razon_social) values ('Transporte 610') returning id as tra \gset
insert into public.conductores (transportista_id, nombre) values (:'tra', 'Chofer 610') returning id as cho \gset
insert into public.vehiculos (transportista_id, placa) values (:'tra', '610XYZ') returning id as veh \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 610', 'Puno', 'PE', 'destino', -15.8, -70.0, 300) returning id as dst \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Fábrica 610', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as fab \gset
set local session_replication_role = replica;
insert into public.misiones (codigo, cliente_id, origen_id, destino_id, producto_id) values ('MIS-610', :'clx', :'fab', :'dst', :'pa') returning id as mis \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, cuadrilla_id, fin_carga, sacos_contados, tramo) values (:'mis', :'tra', :'cho', :'veh', :'qa', now(), 600, 1) returning id as asi \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg) values (:'asi', :'pa', 'L610', 'saco_50', 600, 30000);
set local session_replication_role = origin;
select public.semana_estiba(now()) as sem \gset
select pg_temp.como(:'ger');
select e as wa from jsonb_array_elements(public.liquidacion_estiba(:'sem') -> 'cuadrillas') e where e ->> 'cuadrilla_id' = :'qa' \gset
select pg_temp.verificar((:'wa'::jsonb ->> 'camiones')::int = 1 and (:'wa'::jsonb ->> 'locales')::int = 3 and (select sum((d ->> 'monto')::numeric) = (:'wa'::jsonb ->> 'monto')::numeric from jsonb_array_elements(:'wa'::jsonb -> 'detalle') d)
  and (select (d ->> 'monto')::numeric = 420 from jsonb_array_elements(:'wa'::jsonb -> 'detalle') d where d ->> 'asignacion_id' = :'asi'), 'la semana de la cuadrilla suma 1 camión y 3 ventas locales; el camión sigue en 600 × 0,70');
select pg_temp.verificar(public.monto_vivo_estiba(:'asi', :'qa') = (select monto_bs from public.erp_estiba_pendientes() where asignacion_id = :'asi'), 'el camión vale lo mismo en la semana y en la liquidación');
select pg_temp.verificar((select array_agg(distinct origen order by origen) @> array['exportacion', 'venta_local'] from public.estiba_trabajos_lista(:'hoy'::date - 6, :'hoy')), 'se distingue exportación de venta local');
select pg_temp.como(:'alm');
select pg_temp.verificar((select bool_and(tarifa is null and importe is null) and count(*) > 5 from public.estiba_trabajos_lista(:'hoy'::date - 6, :'hoy')), 'Almacén ve los trabajos sin montos');
select pg_temp.verificar((select labores::text not like '%importe%' and faltan is null from public.vl_estiba_notas(:'yac') where nota_id = :'n2'), 'la carga muestra quién la hizo, sin montos');

-- Trabajo interno, sin venta ni camión.
select public.estiba_trabajo_interno(jsonb_build_object('trabajo_id', :'td', 'cuadrilla_id', :'qb', 'cantidad', 10, 'referencia', 'Nave 1 a Nave 2')) as ti \gset
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_trabajo_interno(%L)', jsonb_build_object('trabajo_id', :'td', 'cuadrilla_id', :'qb', 'cantidad', 10, 'referencia', 'nave 1 a nave 2'))) like '%ya está registrado%', 'el mismo trabajo interno no entra dos veces');

-- 11, 12 y 13. Liquidación parcial, acumulada y con anticipo.
select pg_temp.como(:'con');
select pg_temp.pend(:'qa') as antes \gset
select public.erp_estiba_liquidar('dia', jsonb_build_array(pg_temp.j(pg_temp.labor(:'n1', :'qa'))), 'A pedido del jefe') as e1 \gset
select pg_temp.verificar((select total = 322 from public.erp_estiba where id = :'e1') and pg_temp.pend(:'qa') = :'antes'::numeric - 322, '11 · se liquida un trabajo y los demás siguen disponibles');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L, null)', 'dia', jsonb_build_array(pg_temp.j(pg_temp.labor(:'n1', :'qa'))))) like '%ya está liquidada%', 'lo liquidado no se liquida otra vez');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_decidir(%L, true, null)', :'e1')) like '%nadie aprueba lo que registró%', 'quien liquida no aprueba');
select pg_temp.como(:'jaf'); select public.erp_estiba_decidir(:'e1', true, null);
select pg_temp.verificar(public.erp_saldo(:'ta', 'BOB') = 322 and (select count(*) = 1 from public.erp_libro where origen_id = :'e1'), 'aprobada: una sola obligación de Bs 322');
-- Anticipo de Bs 100 pagado por Tesorería.
insert into public.cuentas_bancarias (banco, moneda, ultimos4, uso) values ('Banco 610', 'BOB', '6100', 'pagos') returning id as ban \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ban', date_trunc('month', public.erp__hoy())::date, 5000, 'aprobado');
update public.erp_doc_requisitos set activo = false;
select pg_temp.como(:'con');
select public.erp_pago_registrar(jsonb_build_object('tipo', 'anticipo', 'tercero_id', :'ta', 'moneda', 'BOB', 'monto', 100, 'medio', 'cheque', 'nota', 'Anticipo 610')) as an \gset
select public.erp_pago_urgente(:'an', 'Prueba 610');
select pg_temp.como(:'jaf'); select public.erp_pago_decidir(:'an', true, null);
select public.erp_pago_hacer(:'an', :'ban', 'T-1');
select pg_temp.como(:'con');
select pg_temp.verificar((select saldo_anterior = 322 and anticipos = 100 and por_aprobar = 0 from public.erp_estiba_resumen() where cuadrilla_id = :'qa'), '13 · el resumen muestra saldo anterior 322 y anticipo 100 por aplicar');
-- Un descuento autorizado y el resto acumulado: camión, dos ventas y el ajuste en una sola liquidación.
select pg_temp.como(:'ger'); select public.agregar_ajuste_estiba(:'sem', :'qa', 10, 'Sacos rotos 610', 'sacos_rotos') as aj \gset
select pg_temp.como(:'con');
select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('asignacion_id', asignacion_id, 'cuadrilla_id', cuadrilla_id, 'labor_id', labor_id, 'ajuste_id', ajuste_id))) as todo, sum(monto_bs) as suma from public.erp_estiba_pendientes() where cuadrilla_id = :'qa' \gset
select public.erp_estiba_liquidar('acumulada', :'todo', null) as e2 \gset
select pg_temp.verificar(:'suma'::numeric = 420 + 140 + 28 + 18 - 10 and (select total = :'suma'::numeric from public.erp_estiba where id = :'e2') and pg_temp.pend(:'qa') = 0, '12 · el acumulado reúne camión, ventas locales y el descuento: Bs 596');
select pg_temp.como(:'ger'); select public.erp_estiba_decidir(:'e2', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.quitar_ajuste_estiba(%L)', :'aj')) like '%ya está en una liquidación%', 'el descuento liquidado no se quita');
select public.fin_anticipo_aplicar(:'an', :'e1', 100) as ap \gset
select pg_temp.verificar((select saldo_anterior = 322 - 100 + 596 and anticipos = 0 from public.erp_estiba_resumen() where cuadrilla_id = :'qa'), 'el anticipo aplicado se descuenta una sola vez');

-- 14. Pago y conciliación.
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(%L)', jsonb_build_object('tipo', 'pago', 'tercero_id', :'ta', 'moneda', 'BOB', 'monto', 322, 'medio', 'cheque', 'origen_tipo', 'estiba', 'origen_id', :'e1'))) like '%supera%', 'no se paga lo que ya cubrió el anticipo');
select public.erp_pago_registrar(jsonb_build_object('tipo', 'pago', 'tercero_id', :'ta', 'moneda', 'BOB', 'monto', 222, 'medio', 'cheque', 'origen_tipo', 'estiba', 'origen_id', :'e1', 'nota', 'Pago 610')) as pg \gset
select public.erp_pago_urgente(:'pg', 'Prueba 610');
select pg_temp.como(:'jaf'); select public.erp_pago_decidir(:'pg', true, null);
select pg_temp.verificar((select estado = 'por_pagar' from public.estiba_trabajos_lista(:'hoy'::date - 6, :'hoy') where labor_id = pg_temp.labor(:'n1', :'qa')), 'antes de que salga el dinero el trabajo no figura pagado');
select public.erp_pago_hacer(:'pg', :'ban', 'T-2');
select pg_temp.como(:'con');
select pg_temp.verificar((select estado = 'pagado' and liquidacion is not null from public.estiba_trabajos_lista(:'hoy'::date - 6, :'hoy') where labor_id = pg_temp.labor(:'n1', :'qa')) and (select saldo = 0 from public.erp_estiba_lista() where id = :'e1'), 'pagada: el trabajo figura pagado');
select public.erp_conciliacion_abrir(:'ban', public.erp__hoy()) as k \gset
select array_agg(origen_tipo || '|' || origen_id) as marcas from public.erp_movimientos_cuenta(:'ban', null, null) \gset
insert into storage.objects (bucket_id, name) values ('erp', 'extractos/610.pdf');
select public.erp_conciliacion_guardar(:'k', 4678, :'marcas'); select public.erp_conciliacion_cerrar(:'k', null, 'extractos/610.pdf');
select pg_temp.verificar(public.erp__conciliado('pago', :'pg'), '14 · el pago sale una vez y se concilia con el banco');

-- 10 (sigue). Una tarifa corregida no toca lo liquidado o pagado.
select pg_temp.como(:'adm'); select public.fijar_tarifa_estiba_desde('saco_50', null, 0.65, :'hoy'::date - 1); select public.fijar_tarifa_estiba_desde('saco_50', null, 0.85, :'hoy'::date);
select pg_temp.verificar((select tarifa = 0.70 and importe = 322 from public.estiba_labores where id = pg_temp.labor(:'n1', :'qa')) and (select monto = 322 from public.erp_estiba_cargas where liquidacion_id = :'e1')
  and pg_temp.paga(:'n6') = 65 and pg_temp.paga(:'n7') = 85, 'cambia solo lo que no se liquidó');
select pg_temp.verificar(pg_temp.falla(format('update public.estiba_labores set importe = 1 where id = %L', pg_temp.labor(:'n1', :'qa'))) like '%no se cambia directamente%' and pg_temp.falla(format('delete from public.estiba_labores where id = %L', :'ti')) like '%no se borra%', 'lo liquidado está protegido y nada se borra');

-- 15. Anulación antes de liquidar: el trabajo hecho no desaparece; sin trabajo físico se corrige con aprobación.
select pg_temp.como(:'ger'); select public.vl_nota_anular(:'n7', 'Prueba 610');
select pg_temp.verificar(pg_temp.paga(:'n7') = 85 and exists (select 1 from public.integridad_operaciones() where regla = 'estiba_carga_anulada' and referencia = (select codigo from public.vl_notas where id = :'n7')), '15 · la nota anulada conserva la estiba hecha y el panel la muestra');
select pg_temp.como(:'alm');
select public.estiba_correccion_proponer(pg_temp.labor(:'n7', :'qb'), 0, 'No se llegó a cargar') as k1 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_correccion_decidir(%L, true, null)', :'k1')) like '%Jefe administrativo%', 'quien propone no aprueba');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L, null)', 'dia', jsonb_build_array(pg_temp.j(pg_temp.labor(:'n7', :'qb'))))) like '%corrección por aprobar%', 'con una corrección pendiente no se liquida');
select pg_temp.como(:'jaf'); select public.estiba_correccion_decidir(:'k1', true, null);
select pg_temp.verificar(pg_temp.paga(:'n7') = 0 and (select count(*) = 1 from public.estiba_labores where nota_id = :'n7' and anulada_en is not null) and (select estado = 'aprobada' and cantidad_antes = 100 from public.estiba_correcciones where id = :'k1'), 'aprobada: el trabajo queda anulado y su historia se conserva');

-- 16. Corrección después de pagar: lo pagado no cambia; la diferencia va a la cuenta de la cuadrilla.
select pg_temp.como(:'alm'); select public.estiba_correccion_proponer(pg_temp.labor(:'n1', :'qa'), 450, 'Se contaron 450 sacos') as k2 \gset
select pg_temp.como(:'ger'); select public.estiba_correccion_decidir(:'k2', true, null);
select pg_temp.verificar((select importe = 322 and cantidad = 460 and cantidad_real = 450 from public.estiba_labores where id = pg_temp.labor(:'n1', :'qa')) and (select total = 322 from public.erp_estiba where id = :'e1')
  and (select monto_bs = -7 from public.erp_estiba_pendientes() where ajuste_id = (select ajuste_id from public.estiba_correcciones where id = :'k2')), '16 · lo pagado queda igual y se descuentan Bs 7 en la próxima liquidación');
select pg_temp.verificar(exists (select 1 from public.integridad_operaciones() where regla = 'estiba_sacos_distintos' and referencia = (select codigo from public.vl_notas where id = :'n1')), 'el panel avisa que faltan identificar 10 sacos');
select pg_temp.como(:'alm'); select public.estiba_nota_registrar(:'n1', pg_temp.p(:'pa', 'planta', 'Encargado ficticio', '10'));
select pg_temp.verificar((select faltan is null from public.vl_estiba_notas(:'yac') where nota_id = :'n1'), 'los 10 sacos se identifican y la nota cuadra');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_estiba_liquidar(%L, %L, null)', 'acumulada', (select jsonb_agg(jsonb_build_object('ajuste_id', ajuste_id)) from public.erp_estiba_pendientes() where cuadrilla_id = :'qa'))) like '%descuentos superan%', 'una liquidación no sale en cero ni en contra');

-- 18. Calidad retiene después de la carga: la estiba hecha no cambia.
select pg_temp.paga(:'n2') as p18 \gset
select pg_temp.como(:'alm'); select public.exi_retener(:'lg', 100, 'Análisis por repetir') as ret \gset
select pg_temp.verificar(pg_temp.paga(:'n2') = :'p18'::numeric and (select estado = 'cargada' from public.vl_notas where id = :'n2'), '18 · retener el lote no borra ni duplica la estiba; la salida la decide Portería con Calidad');

-- 19 y 20. Contado cobrado y crédito autorizado, por su camino real.
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, unidad_id) values ('Caja 610', 'BOB', 'efectivo', 'caja', :'yac') returning id as caj \gset
select pg_temp.como(:'adm'); select public.vl_planta_guardar(:'yac', jsonb_build_object('caja_id', :'caj'));
select pg_temp.como(:'ven');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ter', 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 10)))) as n8 \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n8', pg_temp.c(pg_temp.linea(:'n8', :'pa'), :'lg', '10'), pg_temp.p(:'pa', 'cuadrilla', :'qb', '10')) like '%no está cobrada%' and not exists (select 1 from public.estiba_labores where nota_id = :'n8'), 'sin cobrar no hay carga ni estiba');
select pg_temp.como(:'con'); select public.vl_cobrar(:'n8', '{"medio":"efectivo"}') as cob \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n8', pg_temp.c(pg_temp.linea(:'n8', :'pa'), :'lg', '10'), pg_temp.p(:'pa', 'cuadrilla', :'qb', '10')) is null, '19 · venta al contado cobrada');
select pg_temp.como(:'ger'); select public.erp_credito_fijar(:'ter', 'BOB', 5000, 30);
select pg_temp.como(:'ven');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ter', 'modalidad', 'retiro', 'forma_pago', 'credito', 'plazo_dias', 30, 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'pa', 'sacos', 10)))) as n9 \gset
select public.erp__saldo_factura(factura_id) as debe from public.vl_notas where id = :'n9' \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.cargar(:'n9', pg_temp.c(pg_temp.linea(:'n9', :'pa'), :'lg', '10'), pg_temp.p(:'pa', 'cuadrilla', :'qb', '10')) is null and (select public.erp__saldo_factura(factura_id) = :'debe'::numeric from public.vl_notas where id = :'n9'), '20 · venta a crédito autorizada: la estiba no aumenta la deuda del cliente');

-- Histórico: nada automático; de días anteriores solo administración, con su respaldo.
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 12) as n10 \gset
select pg_temp.como(:'alm'); select public.vl_cargar(:'n10', pg_temp.c(pg_temp.linea(:'n10', :'pa'), :'lg', '12'));
update public.vl_notas set fecha = :'hoy'::date - 9, cargada_en = now() - interval '8 days' where id = :'n10';
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_nota_registrar(%L, %L)', :'n10', pg_temp.p(:'pa', 'cuadrilla', :'qb', '12'))) like '%lo regulariza administración%', 'Almacén no regulariza cargas de días anteriores');
select pg_temp.como(:'ger');
select pg_temp.verificar(exists (select 1 from public.integridad_operaciones() where regla = 'estiba_por_regularizar' and referencia = (select codigo from public.vl_notas where id = :'n10')), 'la carga anterior al control sale como «por regularizar»');
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_nota_registrar(%L, %L)', :'n10', pg_temp.p(:'pa', 'cuadrilla', :'qb', '12'))) like '%respalda%', 'la regularización pide el respaldo');
select public.estiba_nota_registrar(:'n10', pg_temp.p(:'pa', 'cuadrilla', :'qb', '12') || '{"observaciones":"Confirmado con el jefe B"}');
select pg_temp.verificar((select regularizada and tarifa = 0.70 and public.fecha_estiba(ejecutado_en) = :'hoy'::date - 8 from public.estiba_labores where nota_id = :'n10'), 'regularizada con la tarifa del día en que se cargó');

-- La semana anterior se cierra con la venta local y un cambio posterior pasa como diferencia.
select public.semana_estiba(now() - interval '8 days') as sa \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.pendientes_estiba() -> 'semanas') s, jsonb_array_elements(s -> 'por_cerrar') c where s ->> 'semana' = :'sa' and c ->> 'cuadrilla_id' = :'qb'), 'la semana con solo ventas locales figura por cerrar');
select public.cerrar_estiba(:'sa', :'qb') as ls \gset
select pg_temp.verificar((select total_bs = 8.40 and camiones = 0 from public.liquidaciones_estiba where id = :'ls') and (select origen = 'venta_local' and origen_id = :'n10' and mision = (select codigo from public.vl_notas where id = :'n10') from public.lineas_estiba where liquidacion_id = :'ls'), 'la semana cerrada guarda la venta local en su detalle');
select pg_temp.verificar(pg_temp.falla(format('select public.estiba_nota_registrar(%L, %L)', :'n10', jsonb_build_object('observaciones', 'Trabajo tardío', 'efectiva', now() - interval '8 days', 'trabajos', jsonb_build_array(jsonb_build_object('trabajo_id', :'td', 'cuadrilla_id', :'qb', 'cantidad', 2))))) like '%ya está cerrada%', 'una semana cerrada no recibe trabajos nuevos');
select pg_temp.como(:'alm'); select public.estiba_correccion_proponer(pg_temp.labor(:'n10', :'qb'), 10, 'Eran 10 sacos') as k3 \gset
select pg_temp.como(:'ger'); select public.estiba_correccion_decidir(:'k3', true, null);
select pg_temp.verificar((select sum(monto) = -1.40 from public.diferencias_pendientes_estiba(:'qb', :'sem') where semana_origen = :'sa') and (public.liquidacion_congelada_estiba(:'ls') ->> 'cambios_despues')::numeric = -1.40, 'el cambio posterior al cierre pasa como diferencia');

-- Costos: por fecha de trabajo, separados del pago.
select pg_temp.verificar((select sum(importe) = 315 and sum(kg) = 23000 from public.estiba_costos(:'hoy'::date - 6, :'hoy') where nota_id = :'n1') and (select sum(importe) = 420 and min(origen) = 'exportacion' from public.estiba_costos(:'hoy'::date - 6, :'hoy') where asignacion_id = :'asi'), 'el costo de estiba sale por venta y por camión');
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.falla('select public.estiba_costos(current_date, current_date)') like '%gerencia%', 'Almacén no ve el costo');
rollback;
