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

-- La factura llega después: se enlaza, muestra su diferencia y no mueve la deuda.
select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') as libro from public.erp_libro t \gset
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_doc_proveedor_registrar('compra', :'co', jsonb_build_object('tipo', 'factura', 'numero', 'F-88', 'fecha', :'hoy', 'moneda', 'BOB', 'monto', 99500)) as d1 \gset
select pg_temp.verificar((x ->> 'docs')::int = 1 and (x ->> 'docs_monto')::numeric = 99500 and (x ->> 'deuda')::numeric = 100000, 'la factura posterior respalda la compra y deja ver la diferencia') from pg_temp.r(:'co') x;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(''compra'', %L, %L)', :'co', jsonb_build_object('tipo', 'factura', 'numero', ' f-88 ', 'fecha', :'hoy', 'moneda', 'BOB', 'monto', 1))) like '%ya está registrado%', 'el mismo documento no se registra dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(''compra'', %L, %L)', :'co', jsonb_build_object('tipo', 'factura', 'numero', '9', 'fecha', :'hoy'::date + 1, 'moneda', 'BOB', 'monto', 1))) like '%hasta hoy%', 'un documento no lleva fecha futura');
select public.erp_doc_proveedor_registrar('soya', :'pa', jsonb_build_object('tipo', 'liquidacion', 'numero', '88', 'fecha', :'hoy', 'moneda', 'BOB', 'monto', 297000)) as d2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_proveedor_anular(%L, ''x'')', :'d1')) like '%motivo%', 'anular un documento exige motivo');
select public.erp_doc_proveedor_anular(:'d1', 'Número mal anotado');
select public.erp_doc_proveedor_registrar('compra', :'co', jsonb_build_object('tipo', 'factura', 'numero', 'F-88', 'fecha', :'hoy', 'moneda', 'BOB', 'monto', 100000)) as d3 \gset
select pg_temp.verificar(jsonb_array_length(o -> 'docs') = 2, 'el documento anulado se conserva a la vista') from public.erp_compras_obligacion('compra', :'co') o;
reset role;
select pg_temp.verificar((select coalesce(md5(string_agg(t::text, '|' order by t::text)), '') from public.erp_libro t) = :'libro', 'los documentos no escriben en el libro');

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
  and pg_temp.error_de(format('select public.erp_doc_proveedor_registrar(''soya'', %L, ''{}'')', :'lb')) like '42501%' and pg_temp.error_de(format('select public.erp_compras_obligacion(''soya'', %L)', :'lb')) like '42501%', 'Almacén no ve ni registra importes de compras');
select pg_temp.verificar(pg_temp.error_de('select 1 from public.erp_docs_proveedor') like '42501%' and pg_temp.error_de('select public.erp__soya_kilos(null)') like '42501%', 'la tabla y las funciones internas no se consultan directo');
reset role;
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('erp_soya_parte_proponer', 'erp_soya_referencia', 'erp_doc_proveedor_registrar', 'erp_doc_proveedor_anular', 'erp_compras_recorrido', 'erp_compras_obligacion')
   and has_function_privilege('anon', p.oid, 'execute')), 'sin sesión no se ejecuta nada de esto');
rollback;
