-- Inventario · cada kilo una sola vez: tolerancia del pedido, conteo con registros tardíos y sacos frente a kilos. Se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.como(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
create function pg_temp.saldo(l uuid) returns text language sql as $$ select concat_ws('/', saldo_unidades, saldo_kg::numeric(12,1)) from public.lotes_producidos where id = l $$;
insert into auth.users (email) values ('adm646@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('alm646@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 646', 'BO', '6460001') returning id as cli \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 646', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as org \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 646', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Harina 646', 'terminado', 'HU', 180) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 646', 'materia_prima', 'SU') returning id as soya \gset
select public.erp__hoy() as hoy \gset

-- ═════ Reservas: la tolerancia del pedido se usa una sola vez ═════
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos) values (:'hi', 'HU-646-1', :'hoy', :'hoy'::date + 90, 'saco_50', 'liberado', 'inventario_inicial', 200, 10000) returning id as l1 \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'l1', 'inventario_inicial', 200, 10000);
insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, tolerancia_pct, entrega_hasta, presentacion) values (:'cli', 'x', :'hi', :'dst', 'DAP', 'confirmado', 3.5, 10, :'hoy'::date + 5, 'saco_50') returning id as pa \gset
select pg_temp.como(:'alm');
create function pg_temp.reserva(p uuid, n int) returns text language sql as $$ select format('select public.exi_reservar(%L)', jsonb_build_object('pedido_id', p, 'cantidad', n)) $$;
select pg_temp.verificar(pg_temp.error_de(pg_temp.reserva(:'pa', 78)) like '%solo le falta reservar 77 sacos%', 'pedido de 70 con 10 % de tolerancia: hasta 77');
select pg_temp.verificar(pg_temp.error_de(pg_temp.reserva(:'pa', 70)) = '' and pg_temp.error_de(pg_temp.reserva(:'pa', 7)) = '', 'se reservan 70 y después los 7 de tolerancia');
select pg_temp.verificar(pg_temp.error_de(pg_temp.reserva(:'pa', 1)) like '%solo le falta reservar 0 sacos%' and (select sum(kg) = 3850 from public.exi_reservas where pedido_id = :'pa'), 'la tolerancia no se vuelve a reservar');

-- ═════ Conteo de un silo de soya: lo ocurrido antes de contar y guardado después ═════
insert into public.silos (codigo, nombre, capacidad_kg) values ('S-646', 'Soya 646', 300000) returning id as s1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'soya', 'SU-646-1', :'hoy'::date - 9, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 100000, :'s1') returning id as ls \gset
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'ls', 'inventario_inicial', 100000, now() - interval '9 days');
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_una_vez', 'Harina 646', 646, true, :'hi', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 646', 'x') returning id as jefe \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T646', '03:00', '15:00', 1, :'lin') returning id as tp \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica, marcha_desde)
values (:'lin', :'hoy', :'tp', :'jefe', now() - interval '6 hours', 'abierto', '03:00', '15:00', false, true, now() - interval '6 hours') returning id as t \gset
-- Un consumo con la hora en que ocurrió y guardado ahora.
create function pg_temp.consumo(p_turno uuid, p_silo uuid, p_lote uuid, p_kg numeric, p_en timestamptz) returns void language plpgsql as $$
declare e uuid;
begin
  insert into public.eventos_turno (turno_id, uid, tipo, clase, kg, silo_id, ocurrido_en) values (p_turno, gen_random_uuid(), 'consumo', 'materia_prima', p_kg, p_silo, p_en) returning id into e;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (p_lote, 'consumo', -p_kg, e);
end $$;
-- Se contaron 90.000 hace una hora: faltaba guardar un consumo de 10.000 de hace tres.
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_por, contado_en) values (public.lunes_de(:'hoy'), :'s1', 100000, 90000, -10, 'por_aprobar', :'alm', now() - interval '1 hour') returning id as cs \gset
select pg_temp.como(:'adm');
savepoint tardio;
select pg_temp.consumo(:'t', :'s1', :'ls', 10000, now() - interval '3 hours');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Faltante del conteo'')', :'cs')) like '%se guardaron -10.000,0 kg que ocurrieron antes del conteo%Pida recontar.' and pg_temp.saldo(:'ls') = '90000.0',
  'C05: el consumo tardío ya explica la diferencia, el ajuste no se aplica encima y el saldo queda en 90.000');
select public.pedir_recontar_silo(:'cs', 'Se guardó un consumo anterior al conteo');
select pg_temp.verificar((select estado = 'recontar' from public.conteos_silo where id = :'cs'), 'C05: el camino que indica el mensaje existe: pedir recontar');
rollback to tardio;
-- Lo que ocurre después de contar no toca la diferencia: el ajuste se aprueba como siempre.
select pg_temp.consumo(:'t', :'s1', :'ls', 5000, now() - interval '10 minutes');
select pg_temp.verificar(public.aprobar_ajuste_silo(:'cs', 'Faltante del conteo') ->> 'estado' = 'aprobado' and pg_temp.saldo(:'ls') = '85000.0', 'C05: un consumo posterior al conteo se descuenta aparte: 100.000 - 5.000 - 10.000');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Otra vez'')', :'cs')) like '%no tiene un ajuste por aprobar%' and pg_temp.saldo(:'ls') = '85000.0', 'C05: el mismo ajuste no se aprueba dos veces');

-- ═════ Sacos y kilos: cómo un lote llega a no ser unidades × peso ═════
-- Un envasado de 40 sacos toma 930 kg del lote viejo del silo y 1.070 del nuevo. Los kilos se reparten exactos; los sacos, enteros.
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-646', 'Harina 646', :'hi', :'lin') returning id as sh \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values (:'hi', 'HU-646-G' || 1, :'hoy'::date - 3, 'granel', 'liberado', 'produccion', 'terminado', 930, :'sh', now() - interval '3 days') returning id as g1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en) values (:'hi', 'HU-646-G' || 2, :'hoy'::date - 2, 'granel', 'liberado', 'produccion', 'terminado', 5000, :'sh', now() - interval '2 days') returning id as g2 \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'g1', 'produccion', 930), (:'g2', 'produccion', 5000);
select public.guardar_jefe_turno(null, 'Jefa 646', '646123', true) as jefa \gset
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'sh', 'producto_id', :'hi', 'presentacion', 'saco_50', 'unidades', 40, 'jefe_id', :'jefa', 'pin', '646123')) as v \gset
select pg_temp.verificar((select sum((x ->> 'unidades')::int) = 40 and sum((x ->> 'kg')::numeric) = 2000 from jsonb_array_elements(:'v'::jsonb -> 'partes') x), 'C11: entre los dos lotes suman 40 sacos y 2.000 kg: no se pierde ni se crea nada');
select (:'v'::jsonb -> 'partes' -> 0 ->> 'lote_id') as p1, (:'v'::jsonb -> 'partes' -> 0 ->> 'unidades')::int as u1 \gset
select pg_temp.verificar(pg_temp.saldo(:'p1') = :'u1' || '/930.0' and :u1 * 50 <> 930, 'C11: el lote con el resto del silo queda con 930 kg y sacos enteros, no con unidades × 50');
select pg_temp.verificar((select peso_origen = 'nominal' from public.envasados_silo where id = (:'v'::jsonb ->> 'id')::uuid), 'C11: el envasado en sacos se guarda como peso nominal');
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'sh', 'producto_id', :'hi', 'presentacion', 'big_bag_1200', 'unidades', 2, 'kg_balanza', 2350, 'jefe_id', :'jefa', 'pin', '646123')) as w \gset
select (:'w'::jsonb -> 'partes' -> 0 ->> 'lote_id') as bb \gset
select pg_temp.verificar((select peso_origen = 'pesado' and kg = 2350 from public.envasados_silo where id = (:'w'::jsonb ->> 'id')::uuid) and pg_temp.saldo(:'bb') = '2/2350.0', 'C11: el big bag pesado guarda su peso de balanza, separado del nominal de 2.400');
-- Lo que hoy pasa al despachar: la carga usa el peso nominal. Los kilos nunca quedan negativos, pero el último bulto no sale (decisión de Gerencia pendiente).
update public.lotes_producidos set estado = 'liberado' where id = :'bb' and estado <> 'liberado';
insert into public.transportistas (razon_social) values ('Trans 646') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 646') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '646AAA') returning id as ve \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'org', :'dst') returning id as m \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'m', :'tr', :'ch', :'ve', 1) returning id as a \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 2)', :'a', :'bb')) <> '' and pg_temp.saldo(:'bb') = '2/2350.0', 'C11: cargar más kilos nominales que los medidos no deja saldo negativo: se rechaza y nada cambia');
rollback;
