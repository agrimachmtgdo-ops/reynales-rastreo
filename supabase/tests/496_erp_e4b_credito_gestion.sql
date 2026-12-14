-- ERP · E4b (20280206000100): límite de crédito, aprobación de gerencia, seguimiento de cobranza y antigüedad.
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
insert into auth.users (email) values ('tes496@reynales.test') returning id as tes \gset
insert into auth.users (email) values ('ger496@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com496@reynales.test') returning id as com \gset
insert into auth.users (email) values ('otro496@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'otro');
delete from public.tipos_cambio where fecha >= current_date - 60;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 60, 6.96);
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 496', 'PE', :'com') returning id as cli \gset
insert into public.cuentas_bancarias (banco, moneda, ultimos4) values ('Banco 496', 'USD', '4960') returning id as cta \gset
select id as dst from public.ubicaciones limit 1 \gset

-- 1. Estructura y permisos.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.cxc_credito(uuid,text,uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_control_pedido(uuid)', 'execute')
                     and not has_function_privilege('authenticated', 'public.cxc_pagado_confirmado(uuid,date)', 'execute')
                     and has_function_privilege('authenticated', 'public.guardar_limite_credito(uuid,text,numeric,text)', 'execute')
                     and not has_function_privilege('anon', 'public.cxc_antiguedad(date,uuid)', 'execute')
                     and has_function_privilege('authenticated', 'public.cxc_antiguedad(date,uuid)', 'execute'), 'permisos de E4b');
select pg_temp.verificar((select bool_and(relrowsecurity) from pg_class
                           where oid in ('public.cxc_limites_credito'::regclass, 'public.cxc_credito_aprobaciones'::regclass, 'public.cxc_gestiones'::regclass)),
                         'RLS en las tablas nuevas');

-- 2. Pedido A ya en ejecución: 100 t × 500 a crédito 10 días = 50.000; factura F1 por 30.000 hace 20 días.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id, confirmado_en)
values (:'cli', 'Harina 496', :'dst', 'CPT', 'en_ejecucion', 100, current_date + 30, :'com', now() - interval '30 days') returning id as pa \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'pa', 500, 'USD', 'credito', 10, 'transferencia');
update public.cxc_cuotas set creado_en = now() - interval '30 days' where pedido_id = :'pa';
select pg_temp.como(:'tes');
set role authenticated;
select public.registrar_factura_venta(jsonb_build_object('pedido_id', :'pa', 'numero', 'F496', 'fecha', current_date - 20, 'monto', 30000)) as f1 \gset
select pg_temp.verificar((select (c ->> 'deuda')::numeric = 30000 and (c ->> 'por_facturar')::numeric = 20000 and c ->> 'limite' is null and c ->> 'libre' is null
                            from jsonb_array_elements(public.credito_cliente(:'cli')) c where c ->> 'moneda' = 'USD'),
                         'deuda 30.000, por facturar 20.000, sin límite');
reset role;

-- 3. Pedido B en borrador: 50 t × 500 a crédito = 25.000. Sin límite: no se confirma.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Harina 496', :'dst', 'CPT', 'borrador', 50, current_date + 30, :'com') returning id as pb \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'pb', 500, 'USD', 'credito', 10, 'transferencia');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_pedido(%L)', :'pb')) like 'El cliente no tiene límite de crédito en USD%',
                         'sin límite: el comercial no confirma un pedido a crédito');
select pg_temp.verificar((select estado = 'borrador' from public.pedidos where id = :'pb'), 'el pedido sigue en borrador');
select pg_temp.verificar((public.control_credito_pedido(:'pb') ->> 'monto_pedido')::numeric = 25000
                     and (public.control_credito_pedido(:'pb') ->> 'sin_limite')::boolean, 'control: 25.000 a crédito, sin límite');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_limite_credito(%L, %L, 80000)', :'cli', 'USD')) like 'El límite de crédito lo fija%',
                         'el comercial no fija el límite');
reset role;

-- 4. Pedido C anticipado: se confirma sin control.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Harina 496', :'dst', 'CPT', 'borrador', 30, current_date + 30, :'com') returning id as pc \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, medio_pago)
values (:'pc', 500, 'USD', 'anticipado', 'transferencia');
select pg_temp.como(:'com');
set role authenticated;
select public.confirmar_pedido(:'pc');
select pg_temp.verificar((select estado = 'confirmado' from public.pedidos where id = :'pc'), 'pedido anticipado: se confirma sin límite');
reset role;

-- 5. Gerencia fija 80.000 USD: libre 30.000; B (25.000) entra.
select pg_temp.como(:'ger');
set role authenticated;
select public.guardar_limite_credito(:'cli', 'USD', 80000, 'Cliente con 3 años de historial');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select (c ->> 'libre')::numeric = 30000 from jsonb_array_elements(public.credito_cliente(:'cli')) c where c ->> 'moneda' = 'USD'),
                         'límite 80.000: libre 30.000 (el anticipado no cuenta)');
select public.confirmar_pedido(:'pb');
select pg_temp.verificar((select estado = 'confirmado' from public.pedidos where id = :'pb'), 'dentro del límite: se confirma');
select pg_temp.verificar((select (c ->> 'libre')::numeric = 5000 from jsonb_array_elements(public.credito_cliente(:'cli')) c where c ->> 'moneda' = 'USD'),
                         'tras confirmar B: libre 5.000');
reset role;

-- 6. Pedido D: 20 t × 500 = 10.000 a crédito, pasa por 5.000 → pedir aprobación.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Harina 496', :'dst', 'CPT', 'borrador', 20, current_date + 30, :'com') returning id as pd \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, saldo_dias, medio_pago)
values (:'pd', 500, 'USD', 'credito', 10, 'transferencia');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_pedido(%L)', :'pd')) like 'El pedido pasa el límite de crédito del cliente en USD%',
                         'pasa el límite: no se confirma');
select pg_temp.verificar((public.control_credito_pedido(:'pd') ->> 'exceso')::numeric = 5000, 'exceso 5.000');
select pg_temp.verificar(pg_temp.error_de(format('select public.solicitar_credito_pedido(%L, %L)', :'pd', 'corto')) like 'Explique%',
                         'la solicitud pide un motivo');
select public.solicitar_credito_pedido(:'pd', 'Paga siempre a tiempo; pedido de temporada') as sol \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.solicitar_credito_pedido(%L, %L)', :'pd', 'Otra vez la misma solicitud')) like 'Ya hay una solicitud%',
                         'una sola solicitud pendiente');
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_credito_pedido(%L, true)', :'sol')) like 'Los pedidos que pasan el límite%',
                         'el comercial no aprueba');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.creditos_por_aprobar() where pedido_id = :'pd'), 'gerencia ve la solicitud');
select pg_temp.verificar(pg_temp.error_de(format('select public.resolver_credito_pedido(%L, false)', :'sol')) like 'Explique%',
                         'rechazar pide motivo');
select public.resolver_credito_pedido(:'sol', true, 'Visto el historial');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.confirmar_pedido(:'pd');
select pg_temp.verificar((select estado = 'confirmado' from public.pedidos where id = :'pd'), 'aprobado por gerencia: se confirma');
reset role;

-- 7. Pedido E anticipo 40 % + saldo: solo el 60 % cuenta. Lo confirma gerencia: queda aprobado con su nombre.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Harina 496', :'dst', 'CPT', 'borrador', 20, current_date + 30, :'com') returning id as pe \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
values (:'pe', 500, 'USD', 'anticipo_y_saldo', 40, 10, 'transferencia');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((public.control_credito_pedido(:'pe') ->> 'monto_pedido')::numeric = 6000, 'anticipo 40 %: cuenta el saldo (6.000)');
reset role;
-- gerencia también puede editar pedidos (la regla del pedido no cambia): se prueba el disparador directamente.
select pg_temp.como(:'ger');
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'pe';
select pg_temp.verificar((select estado = 'aprobada' and resuelto_por = :'ger' from public.cxc_credito_aprobaciones where pedido_id = :'pe'),
                         'confirma gerencia: aprobación con su nombre');

-- 8. Seguimiento de cobranza.
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_gestion_cobranza(%L)',
  jsonb_build_object('cliente_id', :'cli', 'tipo', 'contacto', 'medio', 'llamada', 'detalle', 'Llamé'))) like 'Anotan gestiones%',
  'otro comercial no anota gestiones de este cliente');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_gestion_cobranza(%L)',
  jsonb_build_object('cliente_id', :'cli', 'tipo', 'promesa', 'medio', 'llamada', 'detalle', 'Promete pagar', 'promesa_monto', 30000))) like 'Escriba cuándo%',
  'la promesa pide fecha');
select public.registrar_gestion_cobranza(jsonb_build_object('cliente_id', :'cli', 'tipo', 'promesa', 'medio', 'llamada', 'detalle', 'Sale la nacionalización',
  'promesa_monto', 30000, 'promesa_moneda', 'USD', 'promesa_fecha', current_date + 2)) as g1 \gset
select public.registrar_gestion_cobranza(jsonb_build_object('cliente_id', :'cli', 'tipo', 'contacto', 'medio', 'whatsapp', 'detalle', 'Recordatorio',
  'proxima_accion', 'Llamar', 'proxima_fecha', current_date + 1)) as g2 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_gestion_cobranza(%L, %L)', :'g2', 'cumplida')) like 'Solo una promesa%',
                         'un contacto no se «cumple»');
select public.cerrar_gestion_cobranza(:'g1', 'incumplida', 'No llegó');
select pg_temp.verificar((select count(*) = 2 from public.cxc_gestiones where cliente_id = :'cli')
                     and (select estado = 'incumplida' from public.cxc_gestiones where id = :'g1'), 'gestiones visibles y promesa incumplida');
reset role;

-- 9. Antigüedad a la fecha: F1 vence a los 10 días (hace 10 días).
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar((select monto = 30000 and tramo = 'd8_15' from public.cxc_antiguedad(current_date, :'cli') where moneda = 'USD' and tramo <> 'por_vencer' and monto = 30000),
                         'hoy: 30.000 en 8–15 días');
select pg_temp.verificar((select tramo = 'd1_7' from public.cxc_antiguedad(current_date - 5, :'cli') where monto = 30000),
                         'hace 5 días: 1–7 días');
select pg_temp.verificar((select tramo = 'por_vencer' from public.cxc_antiguedad(current_date - 15, :'cli') where monto = 30000),
                         'hace 15 días: por vencer');
select pg_temp.verificar(not exists (select 1 from public.cxc_antiguedad(current_date - 25, :'cli') where monto = 30000),
                         'antes de la factura: no hay deuda');
-- Un abono confirmado de 5.000 hace 2 días baja la deuda desde esa fecha; un declarado no.
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date - 2, 'moneda', 'USD', 'monto', 5000,
       'numero_operacion', 'OP-496', 'confirmar', true,
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', (select id from public.cxc_cuotas where factura_id = :'f1'), 'monto', 5000))));
reset role;
select pg_temp.como(:'com');
set role authenticated;
select public.registrar_abono(jsonb_build_object('cliente_id', :'cli', 'cuenta_id', :'cta', 'fecha_valor', current_date, 'moneda', 'USD', 'monto', 1000,
       'numero_operacion', 'OP-496b',
       'aplicaciones', jsonb_build_array(jsonb_build_object('cuota_id', (select id from public.cxc_cuotas where factura_id = :'f1'), 'monto', 1000))));
select pg_temp.verificar((select monto = 25000 from public.cxc_antiguedad(current_date, :'cli') where tramo = 'd8_15'), 'hoy: 25.000 (lo declarado no cuenta)');
select pg_temp.verificar((select monto = 30000 from public.cxc_antiguedad(current_date - 3, :'cli') where tramo = 'd1_7'), 'hace 3 días: aún 30.000');
reset role;
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.cxc_antiguedad(current_date, :'cli')), 'otro comercial no ve la antigüedad de este cliente');
select pg_temp.verificar(public.credito_cliente(:'cli') is null, 'ni su crédito');
reset role;

-- 10. Bitácora.
select pg_temp.verificar((select count(*) >= 1 from public.cxc_bitacora where entidad = 'limite' and cliente_id = :'cli')
                     and (select count(*) >= 3 from public.cxc_bitacora where entidad = 'credito' and cliente_id = :'cli')
                     and (select count(*) >= 3 from public.cxc_bitacora where entidad = 'gestion' and cliente_id = :'cli'), 'bitácora de límite, crédito y gestiones');

rollback;
