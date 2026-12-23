-- F4 · Compras y Acopio. Casos del plan: A04 (dos lotes sin precio), A05 (precio de una parte) y A08 (anticipo, pago y saldo).
-- Todo dentro de una transacción que se deshace.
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
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select public.erp__hoy() as hoy \gset
create function pg_temp.r(p_id uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.erp_compras_recorrido(current_date - 60, current_date + 1)) x where x ->> 'id' = p_id::text
$$;

insert into auth.users (email) values ('gg572@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('jaf572@reynales.test') returning id as jaf \gset
insert into auth.users (email) values ('con572@reynales.test') returning id as con \gset
insert into auth.users (email) values ('alm572@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'jaf');
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.terceros (nombre, documento) values ('Productor A 572', '5720001') returning id as ta \gset
insert into public.terceros (nombre, documento) values ('Productor B 572', '5720002') returning id as tb \gset
insert into public.terceros (nombre, documento) values ('Taller 572', '5720003') returning id as tc \gset
select id as soya from public.productos where nombre = 'Soya en grano' \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase) values ('Caja 572', 'BOB', 'efectivo', 'caja') returning id as ba \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ba', :'hoy'::date - 30, 1000000, 'aprobado');

insert into public.proveedores (codigo, nombre, tercero_id) values ('P572', 'Productor A 572', :'ta') returning id as prv \gset

-- La báscula y la calidad tienen sus propias pruebas: aquí quedan los camiones cerrados, con su descuento.
set local session_replication_role = replica;
insert into public.erp_lotes_soya (tercero_id, producto_id) values (:'ta', :'soya') returning id as la, numero as nla \gset
insert into public.erp_lotes_soya (tercero_id, producto_id) values (:'tb', :'soya') returning id as lb \gset
create temp table cam as select gen_random_uuid() id, l lote, n, kg from (values ('a', 474640.0), ('b', 808018.0)) t (l, total)
  cross join lateral (select n, case when n < ceil(total / 30000) then 30000 else total - 30000 * (ceil(total / 30000) - 1) end kg from generate_series(1, ceil(total / 30000)::integer) n) g;
insert into public.recepciones_planta (id, fecha, proveedor_id, producto_id, placa, bruto_kg, tara_kg, descuento_kg, humedad_pct, impurezas_pct, humedad_base, impurezas_base, silo_id, lote_id, estado, tipo)
  select id, now() - interval '2 days', :'prv', :'soya', '572' || upper(lote) || n, kg + 15000 + 100, 15000, 100, 12, 1, 13, 1, gen_random_uuid(), gen_random_uuid(), 'cerrada', 'materia_prima' from cam;
insert into public.erp_lote_camiones (recepcion_id, lote_id) select id, case lote when 'a' then :'la'::uuid else :'lb'::uuid end from cam;
set local session_replication_role = origin;
select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') as libro from public.erp_libro t \gset

-- A04 · Lo recibido se ve completo y su valor queda sin determinar.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select sum(kilos) = 1282658 and bool_and(monto is null) from public.erp_soya_lotes() where tercero_id in (:'ta', :'tb')), 'A04: 474.640 + 808.018 = 1.282.658 kg sin precio');
select pg_temp.verificar((select sum(soya_kg_sin_precio) = 1282658 and sum(saldo_bob) = 0 and sum(saldo_usd) = 0 from public.erp_saldos() where tercero_id in (:'ta', :'tb')), 'A04: sin precio no hay deuda');
select pg_temp.verificar((pg_temp.r(:'la') ->> 'recibido_kg')::numeric = 474640 and (pg_temp.r(:'la') ->> 'descuento_kg')::numeric = 1600 and pg_temp.r(:'la') ->> 'importe' is null and pg_temp.r(:'la') ->> 'deuda' is null,
                         'el recorrido muestra lo recibido y el descuento de calidad, sin importe');
-- Una estimación no es deuda.
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_referencia(%L, null, 3000, ''BOB'', '''')', :'la')) like '%de dónde sale%', 'el precio de referencia exige su fuente');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_referencia(%L, %L, null, null, null)', :'la', :'hoy'::date - 1)) like '%pasado%', 'la revisión no queda en el pasado');
select public.erp_soya_referencia(:'la', :'hoy'::date + 7, 3100, 'BOB', 'Precio de la zona');
select pg_temp.verificar((o ->> 'ref_precio_t')::numeric = 3100 and o ->> 'importe' is null and o ->> 'revisar_el' = :'hoy'::date + 7 || '', 'la referencia y la próxima revisión quedan aparte del importe')
  from public.erp_compras_obligacion('soya', :'la') o;
reset role;
select pg_temp.verificar((select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') from public.erp_libro t) = :'libro', 'la estimación no escribe en el libro');

-- A05 · 100.000 kg con precio: esa parte es deuda y el resto sigue pendiente.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 500000, ''BOB'', 3000)', :'la')) like '%Quedan 474%', 'no se valoriza más de lo pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 474640, ''BOB'', 3000)', :'la')) like '%lote completo%', 'todo lo pendiente se registra como el lote completo');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 0, ''BOB'', 3000)', :'la')) like '%kilos%', 'cero kilos no es una parte');
select public.erp_soya_parte_proponer(:'la', 100000, 'BOB', 3000, true, 'Primera parte') as pa \gset
select pg_temp.verificar((select sum(kilos) = 1282658 from public.erp_soya_lotes() where tercero_id in (:'ta', :'tb')) and (select kilos = 374640 and estado = 'abierto' from public.erp_soya_lotes() where id = :'la'),
                         'separar una parte no crea ni pierde kilos y el lote sigue abierto');
select pg_temp.verificar((select sum(saldo_bob) = 0 from public.erp_saldos() where tercero_id = :'ta'), 'el precio propuesto todavía no es deuda');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_decidir_precio(%L, true, null)', :'pa')) like '%Gerente General%', 'quien propone el precio no lo aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 50000, ''BOB'', 3000)', :'pa')) like '%parte rechazada%', 'una parte en aprobación no se cambia');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar((select descripcion like '%100%' and monto = 300000 from public.erp_pendientes() where id = :'pa'), 'la bandeja muestra solo los kilos y el monto de la parte');
select public.erp_soya_decidir_precio(:'pa', false, 'Falta el acuerdo firmado');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_soya_parte_proponer(:'pa', 474640, 'BOB', 3000) as x \gset
select pg_temp.verificar((select kilos = 0 from public.erp_soya_lotes() where id = :'la'), 'una parte rechazada puede corregirse hasta los kilos libres');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_soya_decidir_precio(:'pa', false, 'Son 100 toneladas');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_soya_parte_proponer(:'pa', 100000, 'BOB', 3000, true, 'Primera parte') as x \gset
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_soya_decidir_precio(:'pa', true, null);
select pg_temp.verificar((select saldo_bob = 300000 and soya_kg_sin_precio = 374640 from public.erp_saldos() where tercero_id = :'ta'), 'A05: deuda de Bs 300.000 por 100.000 kg');
select pg_temp.verificar((select sum(soya_kg_sin_precio) = 1182658 from public.erp_saldos() where tercero_id in (:'ta', :'tb')), 'A05: 1.182.658 kg siguen pendientes');
select pg_temp.verificar((pg_temp.r(:'pa') ->> 'deuda')::numeric = 300000 and pg_temp.r(:'pa') ->> 'recibido_kg' is null and pg_temp.r(:'pa') ->> 'detalle' = 'Parte del lote L-' || :'nla' and (pg_temp.r(:'la') ->> 'pendiente_kg')::numeric = 374640,
                         'el recorrido enlaza la parte con su lote, sin contar dos veces lo recibido');
select pg_temp.verificar(jsonb_array_length(o -> 'partes') = 1 and (o -> 'partes' -> 0 ->> 'monto')::numeric = 300000, 'la ficha del lote muestra sus partes') from public.erp_compras_obligacion('soya', :'la') o;
reset role;
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 300000 from public.erp_libro where origen_tipo = 'soya' and origen_id in (:'la', :'pa')), 'un solo asiento por la parte aprobada');

-- El ajuste de la parte no mueve lo pendiente del lote.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_soya_ajuste_registrar(:'pa', 'kilos', -1000, 'Diferencia acordada') as aj \gset
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_soya_ajuste_decidir(:'aj', true, null);
select pg_temp.verificar((select saldo_bob = 297000 and soya_kg_sin_precio = 374640 from public.erp_saldos() where tercero_id = :'ta'), 'el ajuste cambia la deuda de la parte, no los kilos pendientes');
reset role;
-- Un camión anulado después: la parte pendiente de aprobar no pasa de lo recibido.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_soya_parte_proponer(:'la', 370000, 'BOB', 2900) as p2 \gset
reset role;
savepoint anulado;
delete from public.erp_lote_camiones where recepcion_id = (select id from cam where lote = 'a' and n = 1);
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_decidir_precio(%L, true, null)', :'p2')) like '%más que lo recibido%', 'con un camión anulado, la parte que ya no cabe no se aprueba');
rollback to anulado;
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_soya_decidir_precio(:'p2', true, null);
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_soya_proponer_precio(:'la', 'BOB', 2800, true, null, 'Resto del lote');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 10, ''BOB'', 3000)', :'la')) like '%no se separa%', 'con el precio del resto registrado no se separan más partes');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_soya_decidir_precio(:'la', true, null);
select pg_temp.verificar((select kilos = 4640 and monto = 12992 from public.erp_soya_lotes() where id = :'la') and (select soya_kg_sin_precio = 0 and saldo_bob = 297000 + 1073000 + 12992 from public.erp_saldos() where tercero_id = :'ta'),
                         'el resto se aprueba por sus propios kilos y la suma cierra');
reset role;

-- A08 · Compra de Bs 100.000 con anticipo previo de 15.000 y pago de 40.000: saldo 45.000.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":15000,"medio":"efectivo","nota":"Anticipo"}', :'tc')::jsonb) as an \gset
select public.erp_pago_urgente(:'an', 'Prueba 572');
select public.erp_compra_registrar(format('{"tercero_id":"%s","area":"Mantenimiento","moneda":"BOB","forma_pago":"credito","plazo_dias":30,"lineas":[{"descripcion":"Repuestos","cantidad":100,"unidad":"u","precio":1000}]}', :'tc')::jsonb) as co \gset
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_pago_decidir(:'an', true, null); select public.erp_compra_decidir(:'co', true, null);
select public.erp_pago_hacer(:'an', :'ba', 'T-1');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.r(:'co') ->> 'deuda' is null and (pg_temp.r(:'co') ->> 'saldo')::numeric = 0, 'una compra aprobada y no recibida todavía no es deuda');
select public.erp_compra_recibir(:'co', (select jsonb_build_array(jsonb_build_object('linea_id', l ->> 'id', 'cantidad', 40)) from jsonb_array_elements(public.erp_compra_detalle(:'co') -> 'lineas') l), null, null, null) as x \gset
select pg_temp.verificar((pg_temp.r(:'co') ->> 'deuda')::numeric = 40000 and (pg_temp.r(:'co') ->> 'importe')::numeric = 100000, 'la recepción parcial reconoce solo lo recibido');
select public.erp_compra_recibir(:'co', null, null, null, null) as x \gset
reset role;
select public.erp__saldo_cuenta(:'ba', :'hoy') as caja \gset
select pg_temp.como(:'con'); set local role authenticated;
select public.fin_anticipo_aplicar(:'an', :'co', 15000) as ap \gset
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'ba', :'hoy') = :caja, 'A08: aplicar el anticipo no mueve la caja');
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":40000,"medio":"efectivo","origen_tipo":"compra","origen_id":"%s"}', :'tc', :'co')::jsonb) as pg \gset
select public.erp_pago_urgente(:'pg', 'Prueba 572');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_pago_decidir(:'pg', true, null); select public.erp_pago_hacer(:'pg', :'ba', 'T-2');
select pg_temp.verificar((x ->> 'deuda')::numeric = 100000 and (x ->> 'anticipos')::numeric = 15000 and (x ->> 'pagado')::numeric = 40000 and (x ->> 'saldo')::numeric = 45000, 'A08: 100.000 − 15.000 − 40.000 = 45.000') from pg_temp.r(:'co') x;
reset role;
select pg_temp.verificar(public.erp__saldo_cuenta(:'ba', :'hoy') = 1000000 - 15000 - 40000, 'A08: de la caja salieron 55.000');

-- Un pago ligado a la compra no pasa de su saldo, aunque al proveedor se le deba más por otra.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_compra_registrar(format('{"tercero_id":"%s","area":"Mantenimiento","moneda":"BOB","forma_pago":"credito","plazo_dias":30,"lineas":[{"descripcion":"Otros","cantidad":100,"unidad":"u","precio":1000}]}', :'tc')::jsonb) as c2 \gset
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_compra_decidir(:'c2', true, null);
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_compra_recibir(:'c2', null, null, null, null) as x \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_registrar(%L)', format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":45001,"medio":"efectivo","origen_tipo":"compra","origen_id":"%s"}', :'tc', :'co'))) like '%supera el saldo de Compra%', 'no se paga dos veces la misma compra');

-- La factura llega después: se enlaza, muestra su diferencia y no mueve la deuda.
reset role;
select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') as libro from public.erp_libro t \gset
create function pg_temp.doc(numero text, monto numeric, extra jsonb default '{}') returns jsonb language sql as $$
  select jsonb_build_object('tipo', 'factura', 'numero', numero, 'fecha', (now() at time zone 'America/La_Paz')::date, 'moneda', 'BOB', 'monto', monto, 'sin_codigo', 'pendiente') || extra $$;
create function pg_temp.parte(tipo text, id uuid, monto numeric) returns jsonb language sql as $$ select jsonb_build_object('tipo', tipo, 'id', id, 'monto', monto) $$;
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_doc_proveedor_registrar(pg_temp.doc('F-88', 99500), jsonb_build_array(pg_temp.parte('compra', :'co', 99500))) as d1 \gset
select pg_temp.verificar((x ->> 'docs')::int = 1 and (x ->> 'docs_monto')::numeric = 99500 and (x ->> 'deuda')::numeric = 100000, 'la factura posterior respalda la compra y deja ver la diferencia') from pg_temp.r(:'co') x;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(%L, 1), jsonb_build_array(pg_temp.parte(''compra'', %L, 1)))', ' f-88 ', :'c2')) like '%ya está registrado%', 'el mismo documento no se registra otra vez desde otra compra');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(''9'', 1, %L), jsonb_build_array(pg_temp.parte(''compra'', %L, 1)))', jsonb_build_object('fecha', :'hoy'::date + 1), :'co')) like '%hasta hoy%', 'un documento no lleva fecha futura');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(''9'', 1, ''{"sin_codigo":""}''), jsonb_build_array(pg_temp.parte(''compra'', %L, 1)))', :'co')) like '%CUF%', 'una factura lleva CUF, autorización o el motivo de no tenerlos');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_anular(%L, ''x'')', :'d1')) like '%motivo%', 'anular un documento exige motivo');
select public.erp_doc_proveedor_anular(:'d1', 'Número mal anotado');
select public.erp_doc_proveedor_registrar(pg_temp.doc('F-88', 100000), jsonb_build_array(pg_temp.parte('compra', :'co', 100000))) as d3 \gset
select pg_temp.verificar(jsonb_array_length(o -> 'docs') = 2, 'el documento anulado se conserva a la vista') from public.erp_compras_obligacion('compra', :'co') o;
reset role;
select pg_temp.verificar((select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') from public.erp_libro t) = :'libro', 'los documentos no escriben en el libro');

-- Una factura para tres recepciones: Lote 001 Bs 120.000, Lote 002 Bs 100.000 y Lote 003 Bs 80.000; factura única de Bs 300.000.
insert into public.terceros (nombre, documento) values ('Productor D 572', '5720004') returning id as td \gset
set local session_replication_role = replica;
create temp table lt as select gen_random_uuid() id, n, kg, precio from (values (1, 40000.0, 3000), (2, 40000.0, 2500), (3, 32000.0, 2500)) v (n, kg, precio);
create temp table cl as select gen_random_uuid() rec, id lote, n, kg from lt;
insert into public.erp_lotes_soya (id, tercero_id, producto_id, estado) select id, :'td', :'soya', 'en_precio' from lt;
insert into public.recepciones_planta (id, fecha, proveedor_id, producto_id, placa, bruto_kg, tara_kg, descuento_kg, humedad_pct, impurezas_pct, humedad_base, impurezas_base, silo_id, lote_id, estado, tipo)
  select rec, now() - interval '1 day', :'prv', :'soya', '572D' || n, kg + 15000 + 500, 15000, 500, 12, 1, 13, 1, gen_random_uuid(), gen_random_uuid(), 'cerrada', 'materia_prima' from cl;
insert into public.erp_lote_camiones (recepcion_id, lote_id) select rec, lote from cl;
set local session_replication_role = origin;
grant select on lt to authenticated;
select id as l1 from lt where n = 1 \gset
select id as l2 from lt where n = 2 \gset
select id as l3 from lt where n = 3 \gset
select pg_temp.como(:'con'); set local role authenticated;
select count(public.erp_soya_proponer_precio(id, 'BOB', precio, true, null, 'Prueba 572')) as x from lt \gset
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select count(public.erp_soya_decidir_precio(id, true, null)) as x from lt \gset
select pg_temp.verificar((select array_agg(l.monto order by lt.n) = array[120000, 100000, 80000]::numeric[] from public.erp_soya_lotes() l join lt on lt.id = l.id), 'tres obligaciones de 120.000, 100.000 y 80.000, con el descuento de calidad aplicado una sola vez');
select pg_temp.verificar((select saldo_bob = 300000 from public.erp_saldos() where tercero_id = :'td'), 'la deuda del proveedor es Bs 300.000');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_soya_decidir_precio(%L, true, null)', :'l1')) like '%no tiene un precio por aprobar%', 'un lote aprobado no vuelve a generar deuda');
reset role;
select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') as libro from public.erp_libro t \gset
select repeat('A1B2C3D4E5', 6) as cuf \gset
select pg_temp.como(:'con'); set local role authenticated;
-- Distribución parcial: lo que falta queda a la vista.
select public.erp_doc_proveedor_registrar(pg_temp.doc('1001', 300000, jsonb_build_object('cuf', :'cuf')), jsonb_build_array(pg_temp.parte('soya', :'l1', 120000))) as fu \gset
select pg_temp.verificar((v ->> 'asignado')::numeric = 120000 and (v ->> 'pendiente')::numeric = 180000 and jsonb_array_length(v -> 'obligaciones') = 3, 'distribución parcial: 120.000 asignados y 180.000 pendientes') from public.erp_doc_proveedor_ver(:'fu') v;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(''2002'', 5, %L), jsonb_build_array(pg_temp.parte(''compra'', %L, 5)))', jsonb_build_object('cuf', lower(:'cuf')), :'co')) like '%ya está registrado%', 'el mismo CUF no entra dos veces, ni con otro número ni con otro proveedor');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(''1001'', 5), jsonb_build_array(pg_temp.parte(''soya'', %L, 5)))', :'l2')) like '%ya está registrado%', 'el mismo número sin CUF tampoco entra');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(pg_temp.doc(''7'', 5, ''{"cuf":"ABC123"}''), jsonb_build_array(pg_temp.parte(''soya'', %L, 5)))', :'l2')) like '%no está completo%', 'un CUF incompleto se rechaza');
-- Completa.
select public.erp_doc_proveedor_distribuir(:'fu', jsonb_build_array(pg_temp.parte('soya', :'l1', 120000), pg_temp.parte('soya', :'l2', 100000), pg_temp.parte('soya', :'l3', 80000)), null);
select pg_temp.verificar((v ->> 'pendiente')::numeric = 0 and jsonb_array_length(v -> 'cambios') = 3, 'la factura única respalda las tres obligaciones') from public.erp_doc_proveedor_ver(:'fu') v;
select pg_temp.verificar((pg_temp.r(:'l1') ->> 'docs_monto')::numeric = 120000 and (pg_temp.r(:'l2') ->> 'docs_monto')::numeric = 100000 and (pg_temp.r(:'l3') ->> 'docs_monto')::numeric = 80000, 'cada obligación muestra solo su parte');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.erp_docs_proveedor_lista()) x where x ->> 'tercero_id' = :'td'), 'hay un solo documento');
-- Exceso y errores de reparto.
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_distribuir(%L, jsonb_build_array(pg_temp.parte(''soya'', %L, 200000), pg_temp.parte(''soya'', %L, 100001)), ''Prueba de exceso'')', :'fu', :'l1', :'l2')) like '%sobran 1%', 'la distribución no excede el documento');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_distribuir(%L, jsonb_build_array(pg_temp.parte(''soya'', %L, 1), pg_temp.parte(''soya'', %L, 1)), ''Prueba repetida'')', :'fu', :'l1', :'l1')) like '%dos veces%', 'una obligación no se repite en el reparto');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_distribuir(%L, jsonb_build_array(pg_temp.parte(''compra'', %L, 1)), ''Prueba de otro'')', :'fu', :'co')) like '%otro proveedor%', 'no se asigna a otro proveedor');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_distribuir(%L, jsonb_build_array(pg_temp.parte(''soya'', %L, -1)), ''Prueba negativa'')', :'fu', :'l1')) like '%mayor que cero%', 'no hay importes negativos');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_distribuir(%L, ''[]'', null)', :'fu')) like '%motivo%', 'cambiar lo asignado exige motivo');
-- Cambio de reparto y corrección de un dato: todo queda en el historial.
select public.erp_doc_proveedor_distribuir(:'fu', jsonb_build_array(pg_temp.parte('soya', :'l1', 120000), pg_temp.parte('soya', :'l2', 90000), pg_temp.parte('soya', :'l3', 80000)), 'Diferencia por aclarar');
select pg_temp.verificar((v ->> 'pendiente')::numeric = 10000 and jsonb_array_length(v -> 'cambios') = 4 and (select count(*) = 1 from jsonb_array_elements(v -> 'cambios') c where c ->> 'motivo' = 'Diferencia por aclarar' and (c ->> 'monto')::numeric = 100000), 'el cambio de reparto conserva el importe anterior y su motivo') from public.erp_doc_proveedor_ver(:'fu') v;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_corregir(%L, pg_temp.doc(''1001'', 200000, %L), ''Importe mal anotado'')', :'fu', jsonb_build_object('cuf', :'cuf'))) like '%sobran%', 'corregir a un importe menor que lo asignado se rechaza');
select public.erp_doc_proveedor_corregir(:'fu', pg_temp.doc('1010', 300000, jsonb_build_object('cuf', :'cuf')), 'Número mal copiado') as f2 \gset
select pg_temp.verificar(v ->> 'anulado_en' is not null and v ->> 'corregido_en' = :'f2', 'el documento corregido queda anulado y enlazado al nuevo') from public.erp_doc_proveedor_ver(:'fu') v;
select pg_temp.verificar(v ->> 'numero' = '1010' and v ->> 'corrige_a' = :'fu' and (v ->> 'asignado')::numeric = 290000, 'la corrección conserva la distribución') from public.erp_doc_proveedor_ver(:'f2') v;
select public.erp_doc_proveedor_distribuir(:'f2', jsonb_build_array(pg_temp.parte('soya', :'l1', 120000), pg_temp.parte('soya', :'l2', 100000), pg_temp.parte('soya', :'l3', 80000)), 'Diferencia aclarada');
-- Varias facturas para una obligación.
select public.erp_doc_proveedor_registrar(pg_temp.doc('50', 60000, '{"sin_codigo":"manual"}'), jsonb_build_array(pg_temp.parte('compra', :'c2', 60000))) as v1 \gset
select public.erp_doc_proveedor_registrar(pg_temp.doc('51', 40000, '{"autorizacion":"123456789"}'), jsonb_build_array(pg_temp.parte('compra', :'c2', 40000))) as v2 \gset
select pg_temp.verificar((x ->> 'docs')::int = 2 and (x ->> 'docs_monto')::numeric = 100000, 'dos facturas respaldan una misma compra') from pg_temp.r(:'c2') x;
reset role;
select pg_temp.verificar((select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') from public.erp_libro t) = :'libro', 'registrar, repartir y corregir no crea ni cambia deuda');
-- Una compra anulada devuelve su parte a lo pendiente.
savepoint compra_anulada;
update public.erp_compras set estado = 'anulada' where id = :'c2';
select pg_temp.verificar(public.erp__doc_asignado(:'v1') = 0, 'si la obligación se anula, su importe vuelve a quedar por distribuir');
rollback to compra_anulada;

-- Pagos parciales y anticipo sobre las tres obligaciones de la misma factura.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":20000,"medio":"efectivo","nota":"Anticipo"}', :'td')::jsonb) as a2 \gset
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":30000,"medio":"efectivo","origen_tipo":"soya","origen_id":"%s"}', :'td', :'l2')::jsonb) as p2 \gset
select public.erp_pago_urgente(:'a2', 'Prueba 572'); select public.erp_pago_urgente(:'p2', 'Prueba 572');
reset role;
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_pago_decidir(:'a2', true, null); select public.erp_pago_decidir(:'p2', true, null);
select public.erp_pago_hacer(:'a2', :'ba', 'T-3'); select public.erp_pago_hacer(:'p2', :'ba', 'T-4');
reset role;
select pg_temp.como(:'con'); set local role authenticated;
select public.fin_anticipo_aplicar(:'a2', :'l1', 20000) as x \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.fin_anticipo_aplicar(%L, %L, 20000)', :'a2', :'l3')) like '%ya no tiene saldo%', 'el mismo anticipo no se aplica dos veces');
select pg_temp.verificar((pg_temp.r(:'l1') ->> 'saldo')::numeric = 100000 and (pg_temp.r(:'l2') ->> 'saldo')::numeric = 70000 and (pg_temp.r(:'l3') ->> 'saldo')::numeric = 80000, 'cada obligación baja solo por su pago o su anticipo: 100.000, 70.000 y 80.000');
select pg_temp.verificar((select saldo_bob = 250000 from public.erp_saldos() where tercero_id = :'td')  and (select sum((pg_temp.r(id) ->> 'saldo')::numeric) = 250000 from lt), 'quedan Bs 250.000 por pagar');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_registrar(%L)', format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":45000,"medio":"efectivo","origen_tipo":"soya","origen_id":"%s"}', :'td', :'l2'))) is null
  and pg_temp.error_de(format('select public.erp_pago_registrar(%L)', format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":45000,"medio":"efectivo","origen_tipo":"soya","origen_id":"%s"}', :'td', :'l2'))) like '%en trámite%', 'un segundo pago del mismo lote cuenta lo que ya está en trámite');
select public.erp_doc_proveedor_anular(:'f2', 'Factura devuelta al proveedor');
select pg_temp.verificar((pg_temp.r(:'l1') ->> 'docs')::int = 0 and (pg_temp.r(:'l1') ->> 'saldo')::numeric = 100000, 'anular la factura quita el respaldo, no la deuda ni los pagos');
select public.erp_doc_proveedor_registrar(pg_temp.doc('1010', 300000, jsonb_build_object('cuf', :'cuf')), jsonb_build_array(pg_temp.parte('soya', :'l1', 120000))) as f3 \gset
select pg_temp.verificar(:'f3' <> :'f2', 'una factura anulada puede volver a registrarse');
-- Historial del precio de la parte: dos rechazos, sus correcciones y la aprobación.
select pg_temp.verificar((select count(*) filter (where h ->> 'accion' = 'rechazado') = 2 and count(*) filter (where h ->> 'accion' = 'propuesto') = 3 and count(*) filter (where h ->> 'accion' = 'aprobado') = 1
   and bool_or((h ->> 'kilos')::numeric = 474640 and h ->> 'accion' = 'propuesto') from jsonb_array_elements(o -> 'historial') h), 'cada cambio de precio queda con su valor anterior') from public.erp_compras_obligacion('soya', :'pa') o;
reset role;

-- Pagos indebidos. El proveedor tiene otra deuda abierta de 500.000: el control por proveedor no basta, tiene que frenar el de la obligación.
savepoint pagos_indebidos;
insert into public.terceros (nombre, documento) values ('Proveedor E 572', '5720005') returning id as te \gset
insert into public.terceros (nombre, documento) values ('Proveedor F 572', '5720006') returning id as tf \gset
create function pg_temp.compra(p_t uuid, p_mon text, p_total numeric, p_estado text) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.erp_compras (tercero_id, moneda, forma_pago, total, estado) values (p_t, p_mon, 'contado', p_total, p_estado) returning id into v;
  if p_estado = 'recibida' then perform public.erp__asentar(p_t, p_mon, public.erp__hoy(), 'deuda', 'Compra', p_total, 'compra', v); end if;
  return v;
end $$;
create function pg_temp.pagar(p_t uuid, p_tipo text, p_mon text, p_monto numeric, p_ot text, p_oid uuid) returns text language sql as $$
  select pg_temp.error_de(format('select public.erp_pago_registrar(%L)', jsonb_build_object('tipo', p_tipo, 'tercero_id', p_t, 'moneda', p_mon, 'monto', p_monto, 'medio', 'transferencia', 'origen_tipo', p_ot, 'origen_id', p_oid)))
$$;
create function pg_temp.directo(p_t uuid, p_tipo text, p_mon text, p_monto numeric, p_ot text, p_oid uuid) returns text language sql as $$
  select pg_temp.error_de(format('insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, moneda, monto, medio, origen_tipo, origen_id) values (%L, %L, %L, %L, %s, ''efectivo'', %L, %L)', p_tipo, p_t, p_t, p_mon, p_monto, p_ot, p_oid))
$$;
select pg_temp.compra(:'te', 'BOB', 500000, 'recibida') as otra \gset
select pg_temp.compra(:'te', 'BOB', 100000, 'recibida') as eb \gset
select pg_temp.compra(:'te', 'USD', 9000, 'recibida') as eu \gset
select pg_temp.compra(:'te', 'BOB', 100000, 'anulada') as ean \gset
select pg_temp.compra(:'te', 'BOB', 100000, 'rechazada') as er \gset
select pg_temp.compra(:'te', 'BOB', 100000, 'aprobada') as ea \gset
select pg_temp.compra(:'tf', 'BOB', 100000, 'recibida') as fb \gset
insert into public.erp_fletes (tercero_id, modalidad, total, estado) values (:'te', 'viaje', 1000, 'anulada') returning id as fl \gset
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', gen_random_uuid()) like '%no es de este tercero%' and pg_temp.directo(:'te', 'pago', 'BOB', 1000, 'compra', gen_random_uuid()) like '%no existe%'
  and pg_temp.directo(:'te', 'pago', 'BOB', 1000, 'apertura', gen_random_uuid()) like '%no existe%' and pg_temp.directo(:'te', 'anticipo', 'BOB', 1000, 'soya', gen_random_uuid()) like '%no existe%', 'no se paga una obligación inexistente');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', :'ean') like '%anulada o rechazada%' and pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', :'er') like '%anulada o rechazada%'
  and pg_temp.pagar(:'te', 'anticipo', 'BOB', 1000, 'compra', :'ean') like '%anulada o rechazada%' and pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'flete', :'fl') like '%anulada o rechazada%', 'no se paga ni se anticipa una obligación anulada o rechazada');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', :'fb') like '%no es de este tercero%' and pg_temp.directo(:'te', 'pago', 'BOB', 1000, 'compra', :'fb') like '%otro proveedor%', 'no se vincula el pago a la obligación de otro proveedor');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', :'eu') like '%está en USD y el pago en BOB%' and pg_temp.pagar(:'te', 'pago', 'USD', 1000, 'compra', :'eb') like '%está en BOB y el pago en USD%'
  and pg_temp.pagar(:'te', 'anticipo', 'USD', 1000, 'compra', :'ea') like '%está en BOB y el pago en USD%', 'no se paga en una moneda distinta de la obligación');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 1000, 'compra', :'ea') like '%supera el saldo%', 'lo aprobado y no recibido no se paga: solo admite anticipo');
select pg_temp.verificar(pg_temp.pagar(:'te', 'anticipo', 'BOB', 100000.01, 'compra', :'ea') like '%El anticipo supera%' and pg_temp.pagar(:'te', 'anticipo', 'BOB', 60000, 'compra', :'ea') is null
  and pg_temp.pagar(:'te', 'anticipo', 'BOB', 60000, 'compra', :'ea') like '%El anticipo supera%' and pg_temp.pagar(:'te', 'anticipo', 'BOB', 40000, 'compra', :'ea') is null, 'los anticipos de una compra no pasan de su importe ni se duplican');
select pg_temp.verificar(pg_temp.pagar(:'te', 'anticipo', 'BOB', 70000, null, null) is null and pg_temp.pagar(:'te', 'anticipo', 'USD', 5000, null, null) is null and pg_temp.pagar(:'te', 'pago', 'BOB', 1500, null, null) is null, 'un anticipo sin documento y un pago general se registran como siempre');
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 100000, 'compra', :'eb') is null, 'el pago exacto de la obligación entra');
update public.erp_pagos set estado = 'aprobado', aprobado_por = :'gg' where origen_id = :'eb'; update public.erp_pagos set estado = 'pagado' where origen_id = :'eb';
select public.erp__asentar(:'te', 'BOB', public.erp__hoy(), 'pago', 'Pago', -100000, 'pago', id) from public.erp_pagos where origen_id = :'eb';
select pg_temp.verificar(pg_temp.pagar(:'te', 'pago', 'BOB', 0.01, 'compra', :'eb') like '%supera el saldo%' and pg_temp.pagar(:'te', 'anticipo', 'BOB', 0.01, 'compra', :'eb') like '%El anticipo supera%', 'una obligación ya cancelada no admite más pagos ni anticipos');
-- La obligación se anula entre la aprobación y el pago: el pago se detiene.
select pg_temp.verificar(pg_temp.pagar(:'tf', 'pago', 'BOB', 100000, 'compra', :'fb') is null, 'pago registrado');
update public.erp_pagos set estado = 'aprobado', aprobado_por = :'gg' where origen_id = :'fb';
update public.erp_compras set estado = 'anulada' where id = :'fb';
select pg_temp.verificar(pg_temp.error_de(format('update public.erp_pagos set estado = ''pagado'' where origen_id = %L', :'fb')) like '%anulada o rechazada%', 'un pago aprobado no sale si su obligación se anuló después');
-- Saldo inicial de un proveedor: mismo tope.
insert into public.terceros (nombre, documento) values ('Proveedor G 572', '5720007') returning id as tg \gset
select gen_random_uuid() as ap1, gen_random_uuid() as ap2 \gset
select public.erp__asentar(:'tg', 'BOB', public.erp__hoy(), 'deuda', 'Saldo inicial', 5000, 'apertura', :'ap1'), public.erp__asentar(:'tg', 'BOB', public.erp__hoy(), 'deuda', 'Saldo inicial', 8000, 'apertura', :'ap2');
select pg_temp.verificar(pg_temp.pagar(:'tg', 'pago', 'BOB', 5001, 'apertura', :'ap1') like '%supera el saldo%' and pg_temp.pagar(:'tg', 'pago', 'BOB', 5000, 'apertura', :'ap1') is null and pg_temp.pagar(:'tg', 'pago', 'BOB', 1, 'apertura', :'ap1') like '%en trámite%', 'un saldo inicial tampoco se paga de más');
select pg_temp.verificar(pg_temp.pagar(:'tg', 'pago', 'BOB', 8001, null, null) like '%supera lo que se le debe%' and pg_temp.pagar(:'tg', 'pago', 'BOB', 8000, null, null) is null, 'el pago general no pasa de lo que se le debe al proveedor');
rollback to pagos_indebidos;

-- El recorrido dice lo mismo que el saldo por documento de Finanzas.
select pg_temp.verificar(not exists (
  select 1 from public.erp__compras_recorrido() r full join (select p.origen_tipo, p.origen_id, sum(case p.rubro when 'por_pagar' then p.saldo else -p.saldo end) saldo from public.fin__partidas(:'hoy') p
     where p.rubro in ('por_pagar', 'anticipos_proveedores') and p.origen_tipo in ('compra', 'soya', 'flete', 'estiba') group by 1, 2) p on p.origen_tipo = r.tipo and p.origen_id = r.id
   where coalesce(r.saldo, 0) <> coalesce(p.saldo, 0)), 'cada saldo del recorrido es igual al de Finanzas');

-- La parte hereda la planta de su lote, sin asignarla de nuevo.
insert into public.unidades_negocio (nombre, orden) values ('Planta 572', 970) returning id as pla \gset
insert into public.fin_ambitos (origen_tipo, origen_id, unidad_id, motivo) values ('soya', :'la', :'pla', 'Prueba 572');
select pg_temp.verificar(public.fin__unidad('soya', :'pa') = :'pla' and public.fin__unidad('soya_ajuste', :'aj') = :'pla' and public.fin__unidad('soya', :'lb') is null, 'la parte y sus ajustes son de la planta del lote');

-- Accesos.
select pg_temp.como(:'alm'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_compras_recorrido(%L, %L)', :'hoy', :'hoy')) like '42501%' and pg_temp.error_de(format('select public.erp_soya_parte_proponer(%L, 1, ''BOB'', 1)', :'lb')) like '42501%'
  and pg_temp.error_de('select public.erp_doc_proveedor_registrar(''{}'', ''[]'')') like '42501%' and pg_temp.error_de('select public.erp_docs_proveedor_lista()') like '42501%' and pg_temp.error_de(format('select public.erp_compras_obligacion(''soya'', %L)', :'lb')) like '42501%', 'Almacén no ve ni registra importes de compras');
reset role;
update public.erp_cargos set cargo = 'comercial' where usuario_id = :'jaf';
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_compras_recorrido(%L, %L)', :'hoy', :'hoy')) like '42501%' and pg_temp.error_de(format('select public.erp_compras_obligacion(''soya'', %L)', :'l1')) like '42501%' and pg_temp.error_de('select public.erp_docs_proveedor_lista()') like '42501%',
  'el cargo Comercial no ve precios de compra, deudas ni facturas de proveedores');
reset role;
update public.erp_cargos set cargo = 'despacho' where usuario_id = :'jaf';
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar((select bool_and(x ->> 'tipo' in ('flete', 'estiba')) is not false from jsonb_array_elements(public.erp_compras_recorrido(:'hoy'::date - 60, :'hoy')) x) and pg_temp.error_de(format('select public.erp_compras_obligacion(''soya'', %L)', :'l1')) like '42501%',
  'el cargo Despacho solo ve fletes y estiba');
select pg_temp.verificar(pg_temp.error_de('select 1 from public.erp_docs_proveedor') like '42501%' and pg_temp.error_de('select public.erp__soya_kilos(null)') like '42501%', 'la tabla y las funciones internas no se consultan directo');
reset role;
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('erp_soya_parte_proponer', 'erp_soya_referencia', 'erp_doc_proveedor_registrar', 'erp_doc_proveedor_distribuir', 'erp_doc_proveedor_corregir', 'erp_doc_proveedor_anular', 'erp_docs_proveedor_lista', 'erp_doc_proveedor_ver', 'erp_compras_recorrido', 'erp_compras_obligacion')
   and has_function_privilege('anon', p.oid, 'execute')), 'sin sesión no se ejecuta nada de esto');
rollback;
