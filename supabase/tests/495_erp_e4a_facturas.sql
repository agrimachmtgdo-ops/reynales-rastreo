-- ERP · E4a (20280205000100): facturas de venta, notas de crédito y libro de ventas.
-- Todo dentro de una transacción que se deshace.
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
create function pg_temp.como(usuario uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false);
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

begin;
insert into auth.users (email) values ('tes489@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('ger489@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('ger489b@reynales.test') returning id as ger2 \gset
insert into auth.users (email) values ('com489@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro489@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id in (:'ger', :'ger2');
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');
delete from public.tipos_cambio where fecha >= current_date - 60;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 60, 6.96);
insert into public.clientes (razon_social, pais, comercial_id) values ('Cari 489', 'PE', :'com') returning id as cli \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Towerbank 489', 'USD', '8489') returning id as cta \gset
select id as dst from public.ubicaciones limit 1 \gset

-- 1. Estructura y permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.ventas_recalcular_factura(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.trg_cxc_cuota_factura()', 'execute')
                     and has_function_privilege('authenticated', 'public.registrar_factura_venta(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.registrar_factura_venta(jsonb)', 'execute')
                     and not has_function_privilege('anon', 'public.libro_ventas(date,date)', 'execute')
                     and has_function_privilege('authenticated', 'public.resolver_nota_credito(uuid,boolean,text)', 'execute'),
                         'permisos de E4a');
select pg_temp.verificar((select relrowsecurity from pg_class where oid = 'public.ventas_documentos'::regclass)
                     and (select relrowsecurity from pg_class where oid = 'public.ventas_documento_envios'::regclass), 'RLS en las tablas nuevas');

-- 2. Pedido de 150 t a USD 537, crédito 10 días: una cuota de 80.550 sin factura. Dos envíos: 90 t y 60 t.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Harina 489', :'dst', 'CPT', 'en_ejecucion', 150, current_date + 30, :'com', now() - interval '20 days') returning id as ped \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'ped', 537, 'USD', 'credito', 10, 'transferencia');
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_vigente) values (:'ped', 1, 90, current_date - 5) returning id as env1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_vigente) values (:'ped', 2, 60, current_date) returning id as env2 \gset
select pg_temp.verificar((select count(*) = 1 and sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'ped' and not anulada),
                         'el pedido tiene una cuota de 80.550');

select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select por_facturar = 80550 and cuotas = 1 from public.ventas_por_facturar() where pedido_id = :'ped'),
                         'por facturar: 80.550');
reset role;

-- 3. Controles al registrar.
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A68', 'fecha', current_date - 4, 'monto', 48330))) like 'Las facturas las registran%',
  'otro comercial no registra facturas de este cliente');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A68', 'fecha', current_date + 1, 'monto', 48330))) like 'La fecha de la factura no puede ser futura%',
  'fecha futura: error');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A68', 'fecha', current_date - 4, 'monto', 90000))) like 'La factura pasa lo que falta facturar%',
  'factura por más que el pedido: no se guarda');

-- 4. Factura 68 por 90 t: divide la cuota (48.330 facturada + 32.220 por facturar); vence a los 10 días.
select public.registrar_factura_venta(jsonb_build_object('pedido_id', :'ped', 'numero', 'A68', 'fecha', current_date - 4, 'monto', 48330,
  'envios', jsonb_build_array(:'env1'), 'dex_numero', 'DEX-489', 'dex_fecha', current_date - 3)) as f68 \gset
select pg_temp.verificar((select count(*) = 2 and sum(monto) = 80550 from public.cxc_cuotas where pedido_id = :'ped' and not anulada),
                         'la cuota se dividió y el pedido sigue valiendo 80.550');
select pg_temp.verificar((select monto = 48330 and toneladas = 90 and factura_numero = 'A68' and factura_id = :'f68' and vence_el = current_date + 6
                            from public.cxc_cuotas where pedido_id = :'ped' and numero = 1), 'cuota 1: 90 t, factura 68, vence en 10 días');
select pg_temp.verificar((select monto = 32220 and toneladas = 60 and factura_id is null and vence_el is null
                            from public.cxc_cuotas where pedido_id = :'ped' and numero = 2), 'cuota 2: 60 t por facturar, sin vencimiento');
select pg_temp.verificar((select monto = 48330 and estado = 'vigente' and origen = 'sistema' and dex_numero = 'DEX-489'
                            from public.ventas_documentos where id = :'f68'), 'documento de la factura 68');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A68', 'fecha', current_date - 4, 'monto', 100))) like 'La factura A68 ya está registrada%',
  'número repetido: error');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A70', 'fecha', current_date - 3, 'monto', 32220, 'envios', jsonb_build_array(:'env1'))))
  like 'Uno de los envíos ya está en otra factura%', 'un envío no va en dos facturas');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_factura_venta(%L)',
  jsonb_build_object('pedido_id', :'ped', 'numero', 'A70', 'fecha', current_date - 3, 'monto', 40000))) like 'La factura pasa lo que falta facturar en USD 32%220%',
  'pasa lo que falta facturar: dice cuánto falta');
-- 5. Factura 70 por las 60 t restantes.
select public.registrar_factura_venta(jsonb_build_object('pedido_id', :'ped', 'numero', 'A70', 'fecha', current_date - 3, 'monto', 32220,
  'envios', jsonb_build_array(:'env2'))) as f70 \gset
select pg_temp.verificar((select count(*) = 0 from public.ventas_por_facturar() where pedido_id = :'ped'), 'nada por facturar');
select pg_temp.verificar((select jsonb_array_length(public.facturas_pedido(:'ped') -> 'documentos') = 2
                              and jsonb_array_length(public.facturas_pedido(:'ped') -> 'envios') = 2), 'facturas_pedido: 2 facturas y 2 envíos');
select pg_temp.verificar(pg_temp.error_de(format('select public.completar_factura_venta(%L, %L)', :'f70', '{"dex_fecha":"2026-12-01"}'))
                         like 'Escriba el número del DEX%', 'DEX sin número: error');
select public.completar_factura_venta(:'f70', jsonb_build_object('dex_numero', 'DEX-490', 'dex_fecha', current_date - 2));
select pg_temp.verificar((select dex_numero = 'DEX-490' from public.ventas_documentos where id = :'f70'), 'DEX completado después');
-- El comercial no anula.
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_factura_venta(%L, %L)', :'f70', 'número equivocado de factura'))
                         like 'Anular una factura lo hacen%', 'el comercial no anula');
reset role;

-- 6. El monto de una cuota facturada no cambia por el editor.
select pg_temp.verificar(pg_temp.error_de(format('update public.cxc_cuotas set monto = 30000 where id = (select id from public.cxc_cuotas where factura_id = %L)', :'f70'))
                         like 'La cuota 2 tiene la factura A70%', 'cuota facturada: el monto no cambia');

-- 7. Tesorería anula la 70: la cuota vuelve a «por facturar»; se puede registrar de nuevo.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_factura_venta(%L, %L)', :'f70', 'corto')) like 'Escriba el motivo%', 'anular pide motivo');
select public.anular_factura_venta(:'f70', 'Se emitió con el cliente equivocado');
select pg_temp.verificar((select estado = 'anulada' from public.ventas_documentos where id = :'f70'), 'factura 70 anulada');
select pg_temp.verificar((select factura_id is null and factura_numero is null and vence_el is null from public.cxc_cuotas where pedido_id = :'ped' and numero = 2),
                         'la cuota 2 vuelve a por facturar');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.registrar_factura_venta(jsonb_build_object('pedido_id', :'ped', 'numero', 'A70', 'fecha', current_date - 3, 'monto', 32220,
  'envios', jsonb_build_array(:'env2'))) as f70 \gset
select pg_temp.verificar((select factura_id = :'f70' from public.cxc_cuotas where pedido_id = :'ped' and numero = 2), 'factura 70 registrada de nuevo');

-- 8. El cliente paga la 68 (abono avisado por el comercial).
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date - 1, 'moneda', 'USD',
  'monto', 48330, 'numero_operacion', 'OP-489', 'aplicaciones',
  jsonb_build_array(jsonb_build_object('cuota_id', (select id from public.cxc_cuotas where factura_id = :'f68'), 'monto', 48330)))) as ab \gset

-- 9. Nota de crédito sobre la 68 (ya pagada): por merma, 2 t × 537.
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_nota_credito(%L)',
  jsonb_build_object('factura_id', :'f68', 'numero', 'NC-001', 'fecha', current_date, 'motivo', 'merma', 'monto', 50000)))
  like 'La nota de crédito pasa lo que queda de la factura%', 'la nota no pasa la factura');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_nota_credito(%L)',
  jsonb_build_object('factura_id', :'f68', 'numero', 'NC-001', 'fecha', current_date, 'motivo', 'otro', 'monto', 10)))
  like 'Con motivo «Otro»%', 'motivo «Otro» pide nota');
select public.registrar_nota_credito(jsonb_build_object('factura_id', :'f68', 'numero', 'NC-001', 'fecha', current_date, 'motivo', 'merma',
  'monto', 1074, 'nota', '2 t de merma en Desaguadero')) as nc1 \gset
select pg_temp.verificar((select estado = 'por_aprobar' and ajuste_id is not null from public.ventas_documentos where id = :'nc1'), 'nota por aprobar');
select pg_temp.verificar((select saldo = 0 from public.cuotas_cxc(null, :'ped') where numero = 1), 'sin aprobar no rebaja nada');
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_nota_credito(%L, true)', :'nc1')) like 'Las notas de crédito las aprueba%',
                         'el comercial no aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_ajuste_cxc(%L, true)', (select ajuste_id from public.ventas_documentos where id = :'nc1')))
                         like 'Este ajuste es de una nota de crédito%', 'el ajuste de la nota no se aprueba por la vía general');
select public.resolver_nota_credito(:'nc1', true, 'Acta de recepción revisada');
select pg_temp.verificar((select estado = 'aprobada' and a_favor = 1074 from public.ventas_documentos where id = :'nc1'), 'nota aprobada; 1.074 a favor');
select pg_temp.verificar((select saldo = 0 and ajustes = -1074 and pagado = 47256 from public.cuotas_cxc(null, :'ped') where numero = 1),
                         'cuota 1: 48.330 − 1.074 = 47.256 pagado, saldo 0');
select pg_temp.verificar((select sum(monto) = 47256 from public.cxc_aplicaciones where abono_id = :'ab'), 'el abono quedó con 1.074 sin aplicar (a favor)');
select pg_temp.verificar((select estado = 'aprobado' from public.cxc_ajustes where documento_id = :'nc1'), 'ajuste aprobado');
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_nota_credito(%L, true)', :'nc1')) like 'Esa nota de crédito ya fue resuelta%',
                         'no se aprueba dos veces');

-- 10. Nota sobre la 70 (sin pagar): la registra gerencia; la aprueba otra persona.
select public.registrar_nota_credito(jsonb_build_object('factura_id', :'f70', 'numero', 'NC-002', 'fecha', current_date, 'motivo', 'precio',
  'monto', 500)) as nc2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_nota_credito(%L, true)', :'nc2')) like 'La aprueba otra persona%',
                         'quien registra no aprueba');
reset role;
select pg_temp.como(:'ger2');
set role authenticated;
select public.resolver_nota_credito(:'nc2', true);
select pg_temp.verificar((select saldo = 31720 from public.cuotas_cxc(null, :'ped') where numero = 2), 'cuota 2: 32.220 − 500 = 31.720');
select pg_temp.verificar((select a_favor = 0 from public.ventas_documentos where id = :'nc2'), 'sin pagos: nada a favor');
-- Rechazar pide motivo.
select public.registrar_nota_credito(jsonb_build_object('factura_id', :'f70', 'numero', 'NC-003', 'fecha', current_date, 'motivo', 'calidad',
  'monto', 100)) as nc3 \gset
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_nota_credito(%L, false)', :'nc3')) like 'Escriba por qué la rechaza%',
                         'rechazar pide motivo');
select public.resolver_nota_credito(:'nc3', false, 'Sin respaldo de calidad');
select pg_temp.verificar((select d.estado = 'rechazada' and j.estado = 'rechazado' from public.ventas_documentos d join public.cxc_ajustes j on j.id = d.ajuste_id
                           where d.id = :'nc3'), 'nota y ajuste rechazados');
reset role;

-- 11. Con notas, la factura no se anula; el cuadre del pedido no deshace las notas.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_factura_venta(%L, %L)', :'f70', 'Se emitió con el cliente equivocado'))
                         like 'La factura tiene notas de crédito%', 'factura con notas: no se anula');
reset role;
update public.condiciones_pedido set saldo_dias = 15 where pedido_id = :'ped';
select pg_temp.verificar((select count(*) = 0 from public.cxc_ajustes j join public.cxc_cuotas q on q.id = j.cuota_id
                           where q.pedido_id = :'ped' and j.motivo like 'Automático:%' and j.estado = 'propuesto'),
                         'el cuadre automático no propone deshacer las notas');

-- 12. Libro de ventas.
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select count(*) = 6 from public.libro_ventas(current_date - 10, current_date) where cliente_id = :'cli'),
                         'libro: 68, 70 anulada, 70, NC-001, NC-002, NC-003');
select pg_temp.verificar((select tc = 6.96 and monto_bs = round(48330 * 6.96, 2) and dex_numero = 'DEX-489' and saldo = 0
                            from public.libro_ventas(current_date - 10, current_date) where id = :'f68'), 'libro: factura 68 con T/C, Bs, DEX y saldo 0');
select pg_temp.verificar((select saldo = 31720 and vence_el = current_date + 7 from public.libro_ventas(null, null) where id = :'f70'),
                         'libro: factura 70 con su saldo y vencimiento');
select pg_temp.verificar((select factura_numero = 'A68' and motivo = 'merma' from public.libro_ventas(null, null) where id = :'nc1'),
                         'libro: la nota dice su factura y motivo');
reset role;
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar((select count(*) = 0 from public.libro_ventas(null, null) where cliente_id = :'cli')
                     and public.facturas_pedido(:'ped') is null, 'otro comercial no ve las facturas de este cliente');
reset role;

-- 13. Rutas de antes: anotar el número en una cuota crea el documento; sin cuotas, la factura queda anulada.
select pg_temp.como(:'tes');
set role authenticated;
select public.cargar_saldo_inicial(jsonb_build_object('cliente_id', :'cli', 'monto', 1000, 'factura_numero', '71', 'factura_fecha', current_date - 9)) as s71 \gset
select pg_temp.verificar((select d.origen = 'cuota' and d.monto = 1000 and d.fecha = current_date - 9 from public.ventas_documentos d
                           join public.cxc_cuotas q on q.factura_id = d.id where q.id = :'s71'), 'saldo inicial: documento creado por el disparador');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_factura_venta((select factura_id from public.cxc_cuotas where id = %L), %L)', :'s71',
                           'factura de antes del sistema')) like 'Es una factura de antes del sistema%', 'la factura de un saldo inicial no se anula desde aquí');
reset role;
update public.cxc_cuotas set anulada = true, anulada_motivo = 'prueba' where id = :'s71';
select pg_temp.verificar((select d.estado = 'anulada' from public.ventas_documentos d where d.numero = '71' and d.cliente_id = :'cli'),
                         'sin cuotas, la factura queda anulada');

rollback;
