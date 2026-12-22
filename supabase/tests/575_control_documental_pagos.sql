-- Control documental de los pagos: niveles, excepción, regularización, anticipos y vigencia. Todo se deshace.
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
create function pg_temp.b(p uuid) returns jsonb language sql as $$ select to_jsonb(x) from public.erp_regularizacion_lista() x where x.pago_id = p $$;
create function pg_temp.d(p uuid) returns jsonb language sql as $$ select to_jsonb(x) from public.erp_pagos_documental() x where x.id = p $$;

insert into auth.users (email) values ('gg575@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('jaf575@reynales.test') returning id as jaf \gset
insert into auth.users (email) values ('con575@reynales.test') returning id as con \gset
insert into auth.users (email) values ('alm575@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'jaf');
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.terceros (nombre, documento) values ('Repuestos 575', '5750001') returning id as t \gset
insert into public.terceros (nombre, documento) values ('Productor 575', '5750002') returning id as tp \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase) values ('Caja 575', 'BOB', 'efectivo', 'caja') returning id as ba \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'ba', public.erp__hoy() - 30, 1000000, 'aprobado');
insert into public.equipos_planta (linea_id, nombre) select id, 'Extrusora 575' from public.lineas_planta where codigo = 'harina' returning id as eq \gset
select id as cc from public.centros_costo where codigo = 'MAN-001' \gset

-- Registrar, aprobar y pagar como lo hace cada cargo.
create function pg_temp.comprar(p_t uuid, p_total numeric, p jsonb default '{}') returns uuid language sql as $$
  select public.erp_compra_registrar(jsonb_build_object('tercero_id', p_t, 'moneda', 'BOB', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('descripcion', 'Rodamiento', 'cantidad', 1, 'precio', p_total))) || p)
$$;
create function pg_temp.pagar(p_t uuid, p_monto numeric, p_compra uuid, p_tipo text default 'pago') returns uuid language sql as $$
  select public.erp_pago_registrar(jsonb_strip_nulls(jsonb_build_object('tipo', p_tipo, 'tercero_id', p_t, 'moneda', 'BOB', 'monto', p_monto, 'medio', 'efectivo', 'origen_tipo', case when p_compra is not null then 'compra' end, 'origen_id', p_compra)))
$$;
create temp table u as select :'gg'::uuid gg, :'jaf'::uuid jaf, :'con'::uuid con, :'ba'::uuid ba;
grant select on u to authenticated;
create function pg_temp.firmar(p uuid) returns void language plpgsql as $$
begin
  perform pg_temp.como((select con from u)); perform public.erp_pago_urgente(p, 'Prueba 575');
  perform pg_temp.como((select gg from u)); perform public.erp_pago_decidir(p, true, null);
end $$;

select pg_temp.como(:'alm'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select * from public.erp_regularizacion_lista()') like '42501%' and pg_temp.error_de('select public.erp_doc_politica_ver()') like '42501%'
  and pg_temp.error_de('select * from public.erp_pagos_documental()') like '42501%' and pg_temp.error_de('select * from public.erp_doc_requisitos') like '42501%', 'Almacén no ve el control documental');
select pg_temp.como(:'con');
select pg_temp.verificar(p ->> 'vigente_desde' is null and (p ->> 'compra_menor_bs')::numeric = 500 and (p ->> 'dias_habiles')::int = 5 and (p ->> 'horas_urgente')::int = 48, 'nace sin vigencia y con los parámetros de Gerencia'),
       pg_temp.verificar((select count(*) from jsonb_array_elements(p -> 'categorias') c where c ->> 'codigo' not in ('anticipos', 'sin_operacion')) = 19, 'están las 19 categorías'),
       pg_temp.verificar((select bool_and(c -> 'requisitos' = '[]') from jsonb_array_elements(p -> 'categorias') c where c ->> 'fuente' is null), 'una categoría sin fuente no pide nada todavía')
  from public.erp_doc_politica_ver() p;

-- Repuesto sin clasificar por completo, pagado sin factura: se paga igual y queda en la bandeja.
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.comprar(%L, 10, ''{"categoria":"sueldos"}'')', :'t')) like '%todavía no se registra%', 'una categoría sin fuente no se elige'),
       pg_temp.verificar(pg_temp.error_de(format('select pg_temp.comprar(%L, 10, ''{"categoria":"repuestos","urgente":true}'')', :'t')) like '%por qué es urgente%', 'la compra urgente lleva su motivo');
select pg_temp.comprar(:'t', 1000, jsonb_build_object('categoria', 'repuestos', 'area', 'Mantenimiento')) as c1 \gset
select pg_temp.como(:'gg'); select public.erp_compra_decidir(:'c1', true, null);
select pg_temp.como(:'con'); select public.erp_compra_recibir(:'c1', null, null, null, null) as x \gset
select pg_temp.pagar(:'t', 1000, :'c1') as p1 \gset
select pg_temp.verificar(x ->> 'nivel' = 'condicionado' and x ->> 'categoria' = 'Repuestos' and x -> 'faltan' @> '["Equipo o maquinaria","Centro de costo","Factura, o recibo con retención"]' and jsonb_array_length(x -> 'faltan') = 3, 'el pago dice qué le falta') from pg_temp.d(:'p1') x;
select public.erp_compra_clasificar(:'c1', jsonb_build_object('categoria', 'repuestos', 'equipo_id', :'eq', 'centro_costo_id', :'cc', 'orden_mantenimiento', 'OM-1'));
select pg_temp.verificar(x -> 'faltan' = '["Factura, o recibo con retención"]', 'al completar el equipo y el centro de costo solo falta el respaldo') from pg_temp.d(:'p1') x;
select pg_temp.firmar(:'p1');
select pg_temp.verificar(pg_temp.error_de(format('update public.erp_pagos set monto = 1 where id = %L', :'p1')) like '42501%', 'nadie cambia un pago desde el panel');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.erp_pagos set monto = 1 where id = %L', :'p1')) like '%no se modifica%' and pg_temp.error_de(format('update public.erp_pagos set beneficiario_id = %L where id = %L', :'tp', :'p1')) like '%no se modifica%'
  and pg_temp.error_de(format('update public.erp_compras set total = 1 where id = %L', :'c1')) like '%no cambia de proveedor%', 'lo aprobado no se altera, ni por debajo del panel');
set local role authenticated;
select public.erp_pago_hacer(:'p1', :'ba', null);
reset role;
select pg_temp.verificar(public.erp_saldo(:'t', 'BOB') = 0, 'sin vigencia, el pago se hace y la deuda baja como siempre');
set local role authenticated;
select pg_temp.verificar(x ->> 'estado' = 'pendiente' and x ->> 'codigo' like 'P-%' and jsonb_array_length(x -> 'pendientes') = 2 and (x ->> 'monto')::numeric = 1000 and x ->> 'operacion' like 'Compra %', 'la bandeja lo muestra con lo pendiente: respaldo y comprobante'),
       pg_temp.verificar((x ->> 'limite')::timestamptz between now() + interval '47 hours' and now() + interval '49 hours' and (x ->> 'urgente')::boolean, 'un pago urgente se regulariza en 48 horas') from pg_temp.b(:'p1') x;

-- Asignar no es autorizar: la excepción es del Gerente General.
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_regularizacion_guardar(%L, ''Proveedor sin factura'', %L, true)', :'p1', :'con')) like '%autoriza el Gerente General%', 'Contabilidad no autoriza excepciones');
select public.erp_regularizacion_guardar(:'p1', 'Proveedor factura el lunes', :'con', false);
select pg_temp.verificar(x ->> 'responsable_id' = :'con' and x ->> 'autorizo' is null, 'administración asigna quién regulariza') from pg_temp.b(:'p1') x;
select pg_temp.como(:'gg'); select public.erp_regularizacion_guardar(:'p1', 'Parada de línea', :'con', true);
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_regularizacion_guardar(%L, ''Otro motivo'', %L, false)', :'p1', :'jaf')) like '%solo el Gerente General%', 'una excepción autorizada solo la cambia quien autoriza');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_cumplir(%L, ''respaldo_fiscal'', ''F-1'')', :'p1')) like '%su propia pantalla%', 'la factura no se anota a mano: usa el registro único por CUF');
select public.erp_doc_cumplir(:'p1', 'comprobante', 'Recibo de caja 15');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_doc_cumplir(%L, ''comprobante'', ''Otro'')', :'p1')) like '%ya está registrado%', 'el comprobante no se registra dos veces');
select public.erp_doc_descumplir(:'p1', 'comprobante', 'Era de otro pago'); select public.erp_doc_cumplir(:'p1', 'comprobante', 'Recibo de caja 16');
select public.erp_doc_proveedor_registrar(jsonb_build_object('tipo', 'recibo', 'numero', 'R-1', 'fecha', (now() at time zone 'America/La_Paz')::date, 'moneda', 'BOB', 'monto', 1000), jsonb_build_array(jsonb_build_object('tipo', 'compra', 'id', :'c1', 'monto', 1000))) as d1 \gset
select pg_temp.verificar(x -> 'pendientes' -> 0 ->> 'codigo' = 'respaldo_fiscal', 'el recibo solo no alcanza: falta la retención que indica la matriz') from pg_temp.b(:'p1') x;
select public.erp_doc_proveedor_registrar(jsonb_build_object('tipo', 'retencion', 'numero', 'RT-1', 'fecha', (now() at time zone 'America/La_Paz')::date, 'moneda', 'BOB', 'monto', 1), jsonb_build_array(jsonb_build_object('tipo', 'compra', 'id', :'c1', 'monto', 1))) as d2 \gset
select pg_temp.verificar(x ->> 'estado' = 'regularizado' and jsonb_array_length(x -> 'historial') = 5 and x ->> 'autorizo' is not null, 'completo: queda regularizado con todo su historial') from pg_temp.b(:'p1') x;
reset role;
select pg_temp.verificar(pg_temp.error_de('update public.erp_doc_eventos set detalle = ''x''') like '%no se cambia ni se borra%' and pg_temp.error_de('delete from public.erp_doc_eventos') like '%no se cambia ni se borra%', 'el historial no se altera');
set local role authenticated;

-- Compra menor y fraccionamiento.
select pg_temp.como(:'con');
select pg_temp.comprar(:'tp', 400) as m1 \gset
reset role; select pg_temp.verificar(public.erp__compra_menor(:'m1') = 'menor', 'Bs 400 es compra menor'); set local role authenticated;
select pg_temp.comprar(:'tp', 300) as m2 \gset
reset role; select pg_temp.verificar(public.erp__compra_menor(:'m1') = 'fraccionada' and public.erp__compra_menor(:'m2') = 'fraccionada' and public.erp__compra_menor(:'c1') is null, 'dos compras seguidas que juntas pasan Bs 500 avisan fraccionamiento'); set local role authenticated;

-- Anticipo: sin comprobante antes del desembolso; el segundo muestra el primero sin aplicar.
select pg_temp.pagar(:'t', 200, null, 'anticipo') as a1 \gset
select pg_temp.verificar(x ->> 'nivel' = 'condicionado' and not x -> 'faltan' @> '["Comprobante del pago"]' and (x ->> 'otros_anticipos')::numeric = 0, 'a un anticipo no se le pide el comprobante antes de pagarlo') from pg_temp.d(:'a1') x;
select pg_temp.firmar(:'a1'); select public.erp_pago_hacer(:'a1', :'ba', null);
select pg_temp.como(:'con');
select pg_temp.verificar(x -> 'pendientes' @> '[{"codigo":"comprobante"}]' and not x -> 'pendientes' @> '[{"codigo":"aplicacion"}]', 'pagado, pide el comprobante; la aplicación se sigue aparte') from pg_temp.b(:'a1') x;
select pg_temp.verificar(count(*) = 1 and sum(saldo) = 200, 'el anticipo figura por aplicar') from public.erp_anticipos_pendientes(:'t');
select pg_temp.pagar(:'t', 100, null, 'anticipo') as a2 \gset
select pg_temp.verificar((x ->> 'otros_anticipos')::numeric = 200 and x -> 'faltan' @> '["Sin otro anticipo por aplicar"]', 'antes de autorizar otro anticipo se ve el que falta aplicar') from pg_temp.d(:'a2') x;

-- Vigencia: dos firmas distintas y nunca hacia atrás.
select pg_temp.comprar(:'t', 900, jsonb_build_object('categoria', 'insumos')) as c3 \gset
select pg_temp.comprar(:'t', 800, jsonb_build_object('categoria', 'insumos')) as c4 \gset
select pg_temp.como(:'gg'); select public.erp_compra_decidir(:'c3', true, null); select public.erp_compra_decidir(:'c4', true, null);
select pg_temp.como(:'con'); select public.erp_compra_recibir(:'c3', null, null, null, null) as x \gset
select public.erp_compra_recibir(:'c4', null, null, null, null) as x \gset
select pg_temp.pagar(:'t', 100, :'c3') as antes \gset
select pg_temp.como(:'jaf'); select pg_temp.verificar(pg_temp.error_de('select public.erp_doc_politica_firmar()') like '42501%', 'el Jefe financiero no firma la política');
select pg_temp.como(:'gg'); select public.erp_doc_politica_firmar();
select pg_temp.verificar(pg_temp.error_de('select public.erp_doc_politica_vigencia(true)') like '%Primero firman%', 'con una sola firma no entra en vigencia');
select pg_temp.como(:'con'); select public.erp_doc_politica_firmar();
select pg_temp.verificar(pg_temp.error_de('select public.erp_doc_politica_vigencia(true)') like '42501%', 'la vigencia la decide el Gerente General');
select public.erp_doc_politica_guardar(500, 6, 48, 7);
select pg_temp.verificar(p ->> 'gerencia_en' is null and p ->> 'contabilidad_en' is null, 'cambiar un parámetro anula las firmas') from public.erp_doc_politica_ver() p;
select public.erp_doc_politica_guardar(500, 5, 48, 7); select public.erp_doc_politica_firmar();
select pg_temp.como(:'gg'); select public.erp_doc_politica_firmar(); select public.erp_doc_politica_vigencia(true);
reset role; update public.erp_doc_politica set vigente_desde = now() where id; update public.erp_pagos set registrado_en = now() - interval '1 hour' where id = :'antes'; set local role authenticated;
select pg_temp.firmar(:'antes'); select public.erp_pago_hacer(:'antes', :'ba', null);
select pg_temp.verificar(true, 'un pago registrado antes de la vigencia no se frena');
select pg_temp.como(:'con'); select pg_temp.pagar(:'t', 800, :'c4') as p4 \gset
select pg_temp.firmar(:'p4');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_hacer(%L, %L, null)', :'p4', :'ba')) like '%autorización excepcional%respaldo%' or pg_temp.error_de(format('select public.erp_pago_hacer(%L, %L, null)', :'p4', :'ba')) like '%autorización excepcional%factura%', 'vigente: condicionado no se ejecuta sin la excepción');
reset role;
select pg_temp.verificar(public.erp_saldo(:'t', 'BOB') = 900 - 100 + 800 - 200, 'la deuda sigue a la vista aunque el pago esté detenido');
set local role authenticated;
select public.erp_regularizacion_guardar(:'p4', 'Factura en camino', :'con', true);
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_registrar(%L)', jsonb_build_object('tipo', 'pago', 'tercero_id', :'t', 'moneda', 'BOB', 'monto', 1, 'medio', 'efectivo', 'origen_tipo', 'compra', 'origen_id', :'c4'))) like '%supera el saldo%', 'la excepción documental no salta el tope del saldo');
reset role; savepoint critica;
update public.erp_doc_requisitos set si_falta = 'bloqueado' where categoria = 'insumos' and codigo = 'respaldo_fiscal';
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_hacer(%L, %L, null)', :'p4', :'ba')) like '%Pago bloqueado%', 'un documento crítico bloquea aunque haya excepción'),
       pg_temp.verificar(pg_temp.error_de(format('select public.erp_regularizacion_guardar(%L, ''Otra vez'', %L, true)', :'p4', :'con')) like '%no lo reemplaza%', 'una excepción no reemplaza un documento crítico');
reset role; rollback to critica; set local role authenticated;
select public.erp_pago_hacer(:'p4', :'ba', null);
select pg_temp.verificar(x ->> 'estado' = 'pendiente' and x ->> 'autorizo' is not null, 'con la excepción se paga y queda por regularizar') from pg_temp.b(:'p4') x;
reset role; update public.erp_pagos set urgente = false, urgente_motivo = null, pagado_en = now() - interval '20 days' where id = :'p4'; set local role authenticated;
select pg_temp.verificar(x ->> 'estado' = 'vencido' and (x ->> 'atraso')::int between 8 and 15, 'pasados los días hábiles queda vencido con su atraso') from pg_temp.b(:'p4') x;
select public.erp_doc_politica_vigencia(false);
select pg_temp.verificar(p ->> 'vigente_desde' is null and p ->> 'gerencia_en' is not null, 'Gerencia puede volver a solo advertir') from public.erp_doc_politica_ver() p;

-- Soya: sale de la báscula, la calidad y el precio ya registrados.
reset role;
insert into public.proveedores (codigo, nombre, tercero_id) values ('P575', 'Productor 575', :'tp') returning id as prv \gset
select id as soya from public.productos where nombre = 'Soya en grano' \gset
set local session_replication_role = replica;
insert into public.erp_lotes_soya (tercero_id, producto_id, estado, moneda, precio_t, kilos, monto, aprobado_por, aprobado_en) values (:'tp', :'soya', 'aprobado', 'BOB', 2000, 10000, 20000, :'gg', now()) returning id as l1 \gset
insert into public.recepciones_planta (fecha, proveedor_id, producto_id, placa, bruto_kg, tara_kg, descuento_kg, humedad_pct, impurezas_pct, humedad_base, impurezas_base, silo_id, lote_id, estado, tipo, ticket_entrada, castigos)
  values (now(), :'prv', :'soya', '575A', 25000, 15000, 0, 12, 1, 13, 1, gen_random_uuid(), gen_random_uuid(), 'cerrada', 'materia_prima', 'B-1', '{}') returning id as r1 \gset
insert into public.erp_lote_camiones (recepcion_id, lote_id) values (:'r1', :'l1');
set local session_replication_role = origin;
select pg_temp.verificar(public.erp__doc_hechos('soya', :'l1') @> array['boleta', 'pesaje', 'calidad', 'descuentos', 'peso_liquidable', 'precio_aprobado', 'liquidacion_aprobada'], 'soya: boleta, pesaje, calidad, descuentos, peso, precio y liquidación salen de lo registrado');
set local session_replication_role = replica; update public.recepciones_planta set ticket_entrada = null where id = :'r1'; set local session_replication_role = origin;
select pg_temp.verificar(not public.erp__doc_hechos('soya', :'l1') @> array['boleta'], 'soya: sin boleta, falta la boleta');
rollback;
