-- ERP · Fase 1 · Compras y deudas (20280301000100). Cargos y firmas, terceros (NIT/CI obligatorio, duplicados, cuenta
-- bancaria con aviso y firma anulada), soya por lote (camiones de báscula sin precio, precio y ajustes que aprueba el
-- Gerente General), compras, fletes, estiba, anticipos y pagos parciales, libro de deudas y bandeja de firmas.
-- Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
create function pg_temp.falla(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.falla(text) to authenticated, anon;

begin;
insert into auth.users (email) values ('ger514@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef514@reynales.test') returning id as jef \gset
insert into auth.users (email) values ('aux514@reynales.test') returning id as aux \gset
insert into auth.users (email) values ('des514@reynales.test') returning id as des \gset
insert into auth.users (email) values ('com514@reynales.test') returning id as com \gset
insert into auth.users (email) values ('log514@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id in (:'ger', :'jef', :'aux', :'des', :'log');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general');
delete from public.tipos_cambio where fecha >= current_date - 30;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 1, 6.96);

-- 1. Estructura y permisos.
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class where relnamespace = 'public'::regnamespace and relname like 'erp\_%' and relkind = 'r'),
                         'RLS en todas las tablas erp_');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.erp_libro', 'insert')
                     and not has_table_privilege('authenticated', 'public.erp_pagos', 'update')
                     and not has_function_privilege('anon', 'public.erp_pago_registrar(jsonb)', 'execute')
                     and not has_function_privilege('authenticated', 'public.erp__asentar(uuid,text,date,text,text,numeric,text,uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.erp_saldos()', 'execute'),
                         'solo se escribe por las funciones; el asiento interno no se llama desde fuera');

-- 2. Cargos: solo el Gerente General los asigna.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cargo_asignar(%L, %L)', :'aux', 'jefe_adm_financiero')) like '%Solo el Gerente General%',
                         'un usuario sin cargo no se asigna cargos');
select pg_temp.verificar(not public.erp_acceso() and (select count(*) from public.erp_saldos()) = 0, 'sin cargo no ve el ERP');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_cargo_asignar(:'jef', 'jefe_adm_financiero');
select public.erp_cargo_asignar(:'aux', 'auxiliar_adm');
select public.erp_cargo_asignar(:'des', 'despacho');
select pg_temp.verificar((select count(*) from public.erp_cargos) = 4, 'el Gerente General asigna los cargos');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cargo_asignar(%L, null)', :'ger')) like '%propio cargo%',
                         'el Gerente General no se quita su propio cargo');
reset role;

-- 3. Terceros: Comercial registra; NIT/CI obligatorio; no deja duplicar documento; pide confirmar nombre repetido.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.falla($$select public.erp_tercero_guardar(null, '{"nombre":"Soyero 514"}')$$) like '%NIT o CI es obligatorio%',
                         'sin NIT/CI no se registra');
select public.erp_tercero_guardar(null, '{"nombre":"Soyero 514","documento":"5140001","tipo_documento":"ci","telefono":"70000514","ciudad":"Yacuiba","roles":["proveedor"]}') as soy \gset
select pg_temp.verificar(pg_temp.falla($$select public.erp_tercero_guardar(null, '{"nombre":"Otro nombre","documento":"514-0001"}')$$) like '%Ya existe «Soyero 514»%',
                         'no deja crear otro tercero con el mismo documento');
select pg_temp.verificar(pg_temp.falla($$select public.erp_tercero_guardar(null, '{"nombre":"soyero 514","documento":"5149999"}')$$) like '%confirme%',
                         'nombre repetido: pide confirmar');
select pg_temp.verificar((select roles = '{proveedor}' and telefono = '70000514' from public.erp_terceros('5140001')), 'búsqueda por documento, con roles y contacto');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_cuenta_registrar(%L, ''BNB'', ''1234567'', ''Soyero'', ''BOB'')', :'soy')) like '%Jefe administrativo financiero%',
                         'Comercial no registra cuentas bancarias');
select pg_temp.verificar(not public.erp_acceso() and (select count(*) from public.erp_soya_lotes()) = 0, 'Comercial ve terceros, no el resto del ERP');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_terceros()) = 0, 'sin cargo ni perfil comercial no ve terceros');
reset role;
-- Terceros de apoyo (como administrador de la base).
insert into public.terceros (nombre, documento) values ('Bolsas 514', '5140002') returning id as bol \gset
insert into public.terceros (nombre, documento) values ('Chofer 514', '5140003') returning id as cho \gset
insert into public.terceros (nombre) values ('Sin documento 514') returning id as sindoc \gset

-- 4. Soya por lote: los camiones cerrados en báscula entran solos al lote abierto, por proveedor y producto.
select p.id as prov from public.proveedores p
 where exists (select 1 from public.recepciones_planta r where r.proveedor_id = p.id and r.tipo = 'materia_prima' and r.estado = 'cerrada' and r.anulada_en is null)
 order by (select count(*) from public.recepciones_planta r where r.proveedor_id = p.id) desc limit 1 \gset
update public.proveedores set tercero_id = :'soy' where id = :'prov';
select count(distinct producto_id) as productos, sum(neto_kg - descuento_kg) as kg_esperados, count(*) as camiones from public.recepciones_planta
 where proveedor_id = :'prov' and tipo = 'materia_prima' and estado = 'cerrada' and anulada_en is null \gset
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_soya_sincronizar() >= :camiones as sinc \gset
select pg_temp.verificar(:'sinc', 'los camiones cerrados del proveedor entran a lotes');
select pg_temp.verificar((select count(*) = :productos and sum(kilos) = :kg_esperados and bool_and(estado = 'abierto') from public.erp_soya_lotes() where tercero_id = :'soy'),
                         'un lote abierto por producto, con los kilos netos menos descuento');
select pg_temp.verificar((select soya_kg_sin_precio = :kg_esperados and saldo_bob = 0 from public.erp_saldos() where tercero_id = :'soy'),
                         'el libro muestra la soya recibida sin precio');
select pg_temp.verificar(public.erp_soya_sincronizar() = 0, 'sincronizar de nuevo no duplica camiones');
select id as lote, kilos as lote_kg from public.erp_soya_lotes() where tercero_id = :'soy' order by kilos desc limit 1 \gset
select public.erp_soya_proponer_precio(:'lote', 'USD', 400, true, null, 'Precio conversado');
select pg_temp.verificar((select estado = 'en_precio' from public.erp_soya_lotes() where id = :'lote'), 'con precio propuesto el lote deja de recibir camiones');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_decidir_precio(%L, true, null)', :'lote')) like '%Gerente General%',
                         'quien registró el precio no lo aprueba');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_soya_decidir_precio(%L, true, null)', :'lote')) like '%Gerente General%',
                         'el precio de soya no lo aprueba el Jefe administrativo financiero');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select puedo_aprobar from public.erp_pendientes() where clase = 'soya_precio' and id = :'lote'), 'la bandeja muestra el precio para el Gerente General');
select public.erp_soya_decidir_precio(:'lote', true, null);
select pg_temp.verificar((select saldo_usd = round(:lote_kg / 1000.0 * 400, 2) from public.erp_saldos() where tercero_id = :'soy'),
                         'al aprobar el precio nace la deuda en dólares');
reset role;
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_soya_ajuste_registrar(:'lote', 'kilos', -1000, 'Diferencia de humedad acordada') as aju \gset
select pg_temp.verificar(pg_temp.falla($$select public.erp_soya_ajuste_registrar('$$ || :'lote' || $$', 'precio', 390, '')$$) like '%motivo%',
                         'un ajuste sin motivo no se registra');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_soya_ajuste_decidir(:'aju', true, null);
select pg_temp.verificar((select saldo_usd = round(:lote_kg / 1000.0 * 400, 2) - 400 from public.erp_saldos() where tercero_id = :'soy'),
                         'el ajuste de kilos aprobado baja la deuda');
reset role;

-- 5. Compras: dos niveles de firma, deuda al confirmar la recepción.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format($$select public.erp_compra_registrar('{"tercero_id":"%s","moneda":"BOB","forma_pago":"credito","lineas":[{"descripcion":"Algo","cantidad":1,"precio":10}]}')$$, :'sindoc')) like '%Complete primero el NIT o CI%',
                         'un tercero sin NIT/CI no se usa hasta completar su ficha');
select public.erp_compra_registrar(format('{"tercero_id":"%s","con_oc":true,"area":"Envasado","moneda":"BOB","forma_pago":"credito","plazo_dias":30,"lineas":[{"descripcion":"Bolsas 50 kg","cantidad":1000,"unidad":"u","precio":3.5}]}', :'bol')::jsonb) as oc1 \gset
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"contado","con_factura":true,"factura_numero":"88","lineas":[{"descripcion":"Bolsas grandes","cantidad":10000,"precio":2.5}]}', :'bol')::jsonb) as oc2 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_compra_decidir(:'oc1', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'oc2')) like '%Gerente General%',
                         'desde Bs 20.000 no aprueba el Jefe administrativo financiero');
select public.erp_compra_recibir(:'oc1', 'F-100');
select pg_temp.verificar(public.erp_saldo(:'bol', 'BOB') = 3500, 'la compra recibida suma a la deuda del proveedor');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_compra_decidir(:'oc2', true, null);
select pg_temp.verificar(public.erp_saldo(:'bol', 'BOB') = 3500, 'aprobada pero no recibida: todavía no es deuda');
select pg_temp.verificar((select (c -> 'compra' ->> 'con_oc')::boolean and jsonb_array_length(c -> 'lineas') = 1 from public.erp_compra_detalle(:'oc1') c),
                         'la orden de compra tiene su detalle para imprimir');
-- Lo que registra el Gerente General lo aprueba el Jefe administrativo financiero.
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"anticipo","lineas":[{"descripcion":"Etiquetas","cantidad":1,"precio":25000}]}', :'bol')::jsonb) as oc3 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_decidir(%L, true, null)', :'oc3')) like '%nadie aprueba lo que registró%',
                         'el Gerente General no aprueba lo que él registró');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_compra_decidir(:'oc3', true, null);
select pg_temp.verificar((select estado = 'aprobada' from public.erp_compras where id = :'oc3'), 'lo que registró el Gerente General lo aprueba el Jefe');
reset role;

-- 6. Anticipos y pagos parciales, cuenta bancaria y control de cambio de cuenta.
select pg_temp.como(:'aux');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":5000,"medio":"transferencia"}'')', :'bol')) like '%supera lo que se le debe%',
                         'un pago no supera la deuda (si es adelantado, es anticipo)');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":60000,"medio":"efectivo"}'')', :'bol')) like '%Bs 50.000%',
                         'desde Bs 50.000 no se paga en efectivo');
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_registrar(''{"tipo":"anticipo","tercero_id":"%s","moneda":"BOB","monto":100,"medio":"transferencia","origen_tipo":"compra","origen_id":"%s"}'')', :'soy', :'oc1')) like '%no es de este tercero%',
                         'un pago no se aplica a la compra de otro tercero');
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":1500,"medio":"transferencia","origen_tipo":"compra","origen_id":"%s"}', :'bol', :'oc1')::jsonb) as pg1 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_decidir(%L, true, null)', :'pg1')) like '%no tiene cuenta bancaria%',
                         'transferencia sin cuenta registrada no se aprueba');
select public.erp_cuenta_registrar(:'bol', 'BNB', '1000514', 'Bolsas 514', 'BOB');
select public.erp_pago_decidir(:'pg1', true, null);
select public.erp_cuenta_registrar(:'bol', 'BISA', '2000514', 'Bolsas 514', 'BOB');
select pg_temp.verificar((select estado = 'registrado' and aprobado_por is null from public.erp_pagos where id = :'pg1'),
                         'si cambia la cuenta después de la firma, la firma se anula');
select public.erp_pago_decidir(:'pg1', true, null);
select pg_temp.verificar(pg_temp.falla(format('select public.erp_pago_pagado(%L, null)', :'pg1')) like '%Anote el número%', 'el pago por banco lleva su comprobante');
select public.erp_pago_pagado(:'pg1', 'TRF-1');
select pg_temp.verificar(public.erp_saldo(:'bol', 'BOB') = 2000, 'pago parcial: la deuda baja al marcarlo pagado');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 2 and bool_and(texto like '%cuenta bancaria de Bolsas 514%') from public.erp_avisos_pendientes()),
                         'el Gerente General recibe aviso de cada cuenta registrada o cambiada');
select pg_temp.verificar((select count(*) = 1 from public.erp_avisos_pendientes() where texto like 'Cambió%anuló la firma de 1 pago%'),
                         'el aviso dice que se anuló una firma');
reset role;
-- Anticipo al chofer, a cuenta del proveedor de soya (saldo a favor si supera la deuda).
select pg_temp.como(:'aux');
set role authenticated;
select public.erp_pago_registrar(format('{"tipo":"anticipo","tercero_id":"%s","beneficiario_id":"%s","moneda":"USD","monto":100,"medio":"efectivo","origen_tipo":"soya","origen_id":"%s"}', :'soy', :'cho', :'lote')::jsonb) as an1 \gset
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_pago_decidir(:'an1', true, null);
select public.erp_pago_pagado(:'an1', null);
select pg_temp.verificar((select saldo_usd = round(:lote_kg / 1000.0 * 400, 2) - 500 from public.erp_saldos() where tercero_id = :'soy'),
                         'el anticipo pagado al chofer se descuenta de lo que se debe al proveedor');
select pg_temp.verificar((select pagado = 100 from public.erp_soya_lotes() where id = :'lote'), 'el estado de cuenta del lote muestra lo pagado');
select pg_temp.verificar((select count(*) > 0 and bool_and(saldo is not null) from public.erp_libro_tercero(:'soy')), 'libro del tercero con saldo corrido');
reset role;

-- 7. Fletes: despacho liquida los viajes entregados; firma según monto.
select a.transportista_id as trans from public.costos_camiones(6.96) c join public.asignaciones a on a.id = c.asignacion_id
 where a.etapa = 'entregado' and c.costo_bs > 0 limit 1 \gset
insert into public.terceros (nombre, documento) values ('Transporte 514', '5140004') returning id as tra \gset
update public.transportistas set tercero_id = :'tra' where id = :'trans';
select pg_temp.como(:'des');
set role authenticated;
select array_agg(asignacion_id)::text as viajes, sum(monto_bs) as viajes_bs from public.erp_fletes_pendientes() where tercero_id = :'tra' \gset
select public.erp_flete_liquidar('quincena', :'viajes'::uuid[], 'Primera quincena') as fl1 \gset
select pg_temp.verificar(pg_temp.falla(format('select public.erp_flete_liquidar(''quincena'', %L::uuid[], null)', :'viajes')) like '%ya está liquidado%',
                         'un viaje no se liquida dos veces');
select pg_temp.verificar(not exists (select 1 from public.erp_fletes_pendientes() where tercero_id = :'tra'), 'los viajes liquidados salen de pendientes');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_flete_decidir(:'fl1', true, null);
select pg_temp.verificar(public.erp_saldo(:'tra', 'BOB') = :viajes_bs, 'la liquidación de fletes aprobada es deuda con el transportista');
reset role;

-- 8. Estiba: liquidación por cuadrilla; aprueba el Jefe o el Gerente, sin límite; despacho no la ve.
select pg_temp.como(:'aux');
set role authenticated;
select cuadrilla_id as cua, count(*) as n_cargas from public.erp_estiba_pendientes() group by 1 order by 2 desc limit 1 \gset
reset role;
\if :{?cua}
insert into public.terceros (nombre, documento) values ('Cuadrilla 514', '5140005') returning id as tcu \gset
update public.cuadrillas set tercero_id = :'tcu' where id = :'cua';
select pg_temp.como(:'aux');
set role authenticated;
select jsonb_agg(jsonb_build_object('asignacion_id', asignacion_id, 'cuadrilla_id', cuadrilla_id)) as cargas, sum(monto_bs) as estiba_bs
  from public.erp_estiba_pendientes() where cuadrilla_id = :'cua' \gset
select public.erp_estiba_liquidar('acumulada', :'cargas'::jsonb, null) as es1 \gset
reset role;
select pg_temp.como(:'des');
set role authenticated;
select pg_temp.verificar((select count(*) from public.erp_estiba_lista()) = 0 and (select count(*) from public.erp_estiba) = 0, 'despacho no ve la estiba');
reset role;
select pg_temp.como(:'jef');
set role authenticated;
select public.erp_estiba_decidir(:'es1', true, null);
select pg_temp.verificar(public.erp_saldo(:'tcu', 'BOB') = :estiba_bs, 'la estiba aprobada por el Jefe es deuda con la cuadrilla, sin límite de monto');
reset role;
\else
select pg_temp.verificar(true, 'estiba: sin cargas con monto en la base de prueba (se omite)');
\endif

-- 9. Bandeja: cada quien ve lo suyo por aprobar.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.erp_pendientes() where puedo_aprobar and clase = 'compra' and monto >= 20000),
                         'la bandeja del Jefe no le ofrece aprobar lo que es del Gerente');
reset role;

-- 10. Anulación con motivo de una compra recibida: revierte su deuda.
select pg_temp.como(:'jef');
set role authenticated;
select pg_temp.verificar(pg_temp.falla(format('select public.erp_compra_anular(%L, %L)', :'oc1', 'x')) like '%motivo%', 'anular pide motivo');
select public.erp_compra_registrar(format('{"tercero_id":"%s","moneda":"BOB","forma_pago":"credito","lineas":[{"descripcion":"Cinta","cantidad":2,"precio":50}]}', :'bol')::jsonb) as oc4 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.erp_compra_decidir(:'oc4', true, null);
select public.erp_compra_recibir(:'oc4', null);
select public.erp_compra_anular(:'oc4', 'Llegó mal y se devolvió');
select pg_temp.verificar(public.erp_saldo(:'bol', 'BOB') = 2000, 'la anulación revierte la deuda en el libro');
reset role;
rollback;
