-- Controles de la cotización: bajo el piso registrado, fechas coherentes, fecha real de aprobación,
-- requisitos para generar el pedido (aviso o bloqueo) y evento al generarlo.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm161@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('com161@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('log161@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 161', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 161', 'Bolsa 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

-- Columnas, tipo «anticipo», interruptor apagado y tabla de eventos.
select pg_temp.verificar((select count(*) from information_schema.columns where table_name = 'cotizaciones'
  and column_name in ('autorizacion_origen', 'aprobada_registrada_en')) = 2, 'columnas nuevas');
select pg_temp.verificar((select pg_get_constraintdef(oid) like '%anticipo%' from pg_constraint where conname = 'documentos_comerciales_tipo_check'),
  'tipo de documento anticipo');
select pg_temp.verificar((select valor = 'false'::jsonb from public.configuracion where clave = 'exigir_contrato_anticipo'), 'interruptor apagado');

set role authenticated;
select pg_temp.como(:'adm');
select public.fijar_precio_referencia(:'prod', 'FCA', 520, 505, :'hoy'::date - 5, null, null);

\set base '{"cliente_id": "%s", "producto_id": "%s", "toneladas": 30, "tolerancia_pct": 5, "incoterm": "FCA", "lugar_id": "%s", "despacho_desde": "%s", "despacho_hasta": "%s", "precio_base": %s, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "saldo_dias": 15, "medio_pago": "transferencia", "validez_dias": 10}'

-- B · Fechas: despacho antes de la emisión no se emite.
select public.guardar_cotizacion(null, format(:'base', :'cli', :'prod', :'dst', :'hoy'::date - 1, :'hoy'::date + 20, 510)::jsonb, '[]') as f1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'f1')) like '%antes de la emisión%',
  'el despacho no empieza antes de la emisión');
select pg_temp.verificar((select estado = 'borrador' and numero is null from public.cotizaciones where id = :'f1'), 'sigue en borrador sin número');

-- B · La validez se corta al último día de despacho.
select public.guardar_cotizacion(:'f1', format(:'base', :'cli', :'prod', :'dst', :'hoy', :'hoy'::date + 3, 510)::jsonb, '[]') as f1 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'f1') = 'enviada', 'sobre el piso se emite sin motivo');
select pg_temp.verificar((select vence_el = :'hoy'::date + 3 and autorizada_en is null from public.cotizaciones where id = :'f1'),
  'la validez (10 días hábiles) se corta al fin del despacho');

-- A · Bajo el piso: el administrador debe anotar el motivo y queda registrado.
select public.guardar_cotizacion(null, format(:'base', :'cli', :'prod', :'dst', :'hoy', :'hoy'::date + 30, 500)::jsonb, '[]') as a1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'a1')) like 'BAJO_PISO:%bajo el piso%',
  'el administrador no emite bajo el piso sin motivo');
select pg_temp.verificar(public.emitir_cotizacion(:'a1', 'Cliente nuevo, primer embarque') = 'enviada', 'con motivo se emite');
select pg_temp.verificar((select autorizada_por = :'adm' and autorizacion_origen = 'emision' and nota_autorizacion = 'Cliente nuevo, primer embarque'
  and autorizada_en is not null and precio_piso = 505 from public.cotizaciones where id = :'a1'), 'queda registrado quién, cuándo y por qué');

-- A · El comercial bajo el piso sigue yendo a gerencia.
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'base', :'cli', :'prod', :'dst', :'hoy', :'hoy'::date + 30, 500)::jsonb, '[]') as a2 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'a2', 'lo que sea') = 'pendiente_aprobacion', 'el comercial pasa a gerencia aunque anote motivo');
select pg_temp.verificar((select autorizada_en is null and numero is null from public.cotizaciones where id = :'a2'), 'sin autorización ni número');

-- B · Aprobación con fecha real.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana Quispe por teléfono', %L)$q$,
  :'a1', now() + interval '2 days')) like '%futura%', 'la fecha de aprobación no puede ser futura');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana Quispe por teléfono', %L)$q$,
  :'a1', now() - interval '3 days')) like '%anterior a la emisión%', 'ni anterior a la emisión');
-- Emitida hace 3 días con validez vencida ayer: la aprobación de anteayer se registra igual; la de hoy no.
reset role;
update public.cotizaciones set emitida_en = now() - interval '3 days', vence_el = :'hoy'::date - 1 where id = :'a1';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana Quispe por teléfono', %L)$q$,
  :'a1', now())) like '%después de la validez%', 'no se aprueba con fecha posterior a la validez');
select public.aprobar_cotizacion(:'a1', 'telefono', 'Juana Quispe por teléfono', now() - interval '2 days');
select pg_temp.verificar((select estado = 'aprobada' and aprobada_en < now() - interval '1 day' and aprobada_registrada_en > now() - interval '1 minute'
  and aprobada_registro = :'com' from public.cotizaciones where id = :'a1'), 'aprobada con la fecha real; el registro guarda el momento de hoy');

-- C · Requisitos: aviso (interruptor apagado).
select pg_temp.verificar((select public.cotizacion_requisitos_pedido(:'a1') = jsonb_build_object('hay_contrato', false, 'anticipo_exigido', true,
  'anticipo_pct', 30.00, 'hay_anticipo', false, 'modo', 'aviso', 'pendientes', '["contrato", "anticipo"]'::jsonb)), 'faltan contrato y anticipo, modo aviso');
select pg_temp.como(:'log');
select pg_temp.verificar(public.cotizacion_requisitos_pedido(:'a1') is null, 'logística no ve los requisitos (sin precios)');

-- C · Bloqueo: solo el administrador enciende el interruptor.
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_exigir_contrato_anticipo(true)') like '%administrador%', 'el comercial no cambia la regla');
select pg_temp.como(:'adm');
select public.fijar_exigir_contrato_anticipo(true);
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'a1')) like '%contrato firmado y el comprobante del anticipo%',
  'con el interruptor encendido no genera el pedido');
reset role;
insert into storage.objects (bucket_id, name) values ('comercial', 'cotizaciones/' || :'a1' || '/contrato.pdf'), ('comercial', 'cotizaciones/' || :'a1' || '/anticipo.pdf');
set role authenticated;
select public.registrar_documento_cotizacion(:'a1', 'contrato', 'Firmado', 'cotizaciones/' || :'a1' || '/contrato.pdf', repeat('c', 64), 2000, 'application/pdf');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'a1')) like '%Falta el comprobante del anticipo%',
  'falta solo el anticipo');
select public.registrar_documento_cotizacion(:'a1', 'anticipo', 'Transferencia 30 %', 'cotizaciones/' || :'a1' || '/anticipo.pdf', repeat('d', 64), 2000, 'application/pdf');
select pg_temp.verificar(public.cotizacion_requisitos_pedido(:'a1') -> 'pendientes' = '[]'::jsonb, 'sin pendientes');
select public.generar_pedido_cotizacion(:'a1') as ped \gset
select pg_temp.verificar((select pedido_id = :'ped' and tipo = 'pedido_generado' and not con_pendientes and detalle ->> 'modo' = 'bloqueo'
  from public.cotizacion_eventos where cotizacion_id = :'a1'), 'queda el evento del pedido generado');

-- C · En modo aviso se genera con pendientes y el evento lo anota (crédito: no exige anticipo).
select pg_temp.como(:'adm');
select public.fijar_exigir_contrato_anticipo(false);
select public.guardar_cotizacion(null, format(replace(:'base', '"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "saldo_dias": 15', '"terminos_pago": "credito", "saldo_dias": 30'),
  :'cli', :'prod', :'dst', :'hoy', :'hoy'::date + 30, 510)::jsonb, '[]') as c2 \gset
select public.emitir_cotizacion(:'c2');
select public.aprobar_cotizacion(:'c2', 'telefono', 'Juana Quispe por teléfono');
select pg_temp.verificar((select public.cotizacion_requisitos_pedido(:'c2') -> 'pendientes' = '["contrato"]'::jsonb), 'a crédito solo falta el contrato');
select public.generar_pedido_cotizacion(:'c2') as ped2 \gset
select pg_temp.verificar((select con_pendientes and detalle -> 'pendientes' = '["contrato"]'::jsonb and creado_por = :'adm'
  from public.cotizacion_eventos where cotizacion_id = :'c2'), 'en modo aviso se genera y queda anotado con pendientes');

-- Eventos: logística y anónimo no los ven; nadie escribe directo.
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.cotizacion_eventos) = 0, 'logística no ve eventos');
select pg_temp.verificar(pg_temp.error_de(format($q$insert into public.cotizacion_eventos (cotizacion_id, tipo) values (%L, 'x_y')$q$, :'a1')) is not null,
  'nadie escribe eventos directo');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.cotizacion_eventos') is not null, 'anónimo sin acceso a eventos');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_requisitos_pedido(%L)', :'a1')) is not null, 'anónimo sin requisitos');
reset role;

-- Limpieza
delete from public.cotizacion_eventos;
delete from public.documentos_comerciales where cotizacion_id in (:'a1', :'a2', :'c2', :'f1');
delete from storage.objects where bucket_id = 'comercial';
update public.cotizaciones set pedido_id = null where id in (:'a1', :'c2');
delete from public.condiciones_pedido where pedido_id in (:'ped', :'ped2');
delete from public.pedidos where id in (:'ped', :'ped2');
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.precios_referencia where producto_id = :'prod';
delete from public.productos where id = :'prod';
delete from public.clientes where id = :'cli';
