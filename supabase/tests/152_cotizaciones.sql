-- Flujo comercial V1a: cotizaciones (= proformas), numeración NNN/AA, piso de precio, constancia de aprobación y
-- generación del pedido.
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

insert into auth.users (email) values ('adm152@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('ger152@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('log152@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('com152@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('otro152@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otro';

insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 152', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina de soya 152', 'Bolsa 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
delete from public.tipos_cambio;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 1, 11.8);

-- ---------- Días hábiles ----------
select pg_temp.verificar(public.sumar_dias_habiles('2026-12-24', 2) = '2026-12-29', 'dos días hábiles desde el 24/12 saltan Navidad y el fin de semana');
select pg_temp.verificar(public.sumar_dias_habiles('2027-02-05', 1) = '2027-02-10', 'carnaval no cuenta como día hábil');
select pg_temp.verificar(public.codigo_cotizacion(2026, 138) = '138/26' and public.codigo_cotizacion(2027, 5) = '005/27', 'código NNN/AA');

-- ---------- Configuración ----------
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_config_comercial('{"validez_dias_habiles": 3}')$q$) like '%administrador%',
  'el comercial no cambia la configuración');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_precio_referencia(%L, 420, 380, null, null)', :'prod')) is not null,
  'el comercial no fija precios de referencia');
select pg_temp.verificar((select count(*) from public.feriados) > 0, 'el personal ve los feriados');
select pg_temp.como(:'adm');
select public.fijar_config_comercial(jsonb_build_object('numero_inicial', jsonb_build_object('anio', extract(year from now() at time zone 'America/La_Paz')::int, 'ultimo', 137)));
select pg_temp.verificar(pg_temp.error_de($q$select public.fijar_config_comercial('{"exportador": {"razon_social": ""}}')$q$) like '%razón social%',
  'el exportador necesita razón social');
select public.fijar_config_comercial('{"exportador": {"razon_social": "Industrias Reynales S.R.L.", "nit": "123"}}');
select pg_temp.verificar(public.siguiente_numero_proforma() like '138/%', 'la próxima proforma sería la 138');
select pg_temp.como(:'ger');
select public.fijar_precio_referencia(:'prod', 420, 380, 'FCA', null);
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_precio_referencia(%L, 300, 380, null, null)', :'prod')) like '%piso%',
  'el piso no supera el precio de lista');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.precios_referencia) = 0, 'logística no ve los precios de referencia');
reset role;

-- ---------- Cotización: borrador y descuentos ----------
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cotizacion(null, '{"cliente_id": "%s", "producto_id": "%s", "toneladas": 120, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 400, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', '[]')$q$, :'cli', :'prod', :'dst', current_date + 40)) like '%comercial del cliente%',
  'un comercial ajeno no cotiza al cliente');
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 120, "incoterm": "fca", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 400, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', :'cli', :'prod', :'dst', current_date + 40)::jsonb,
  '[{"concepto": "Humedad sobre 12 %", "tipo": "monto_t", "valor": 10}, {"concepto": "Volumen", "tipo": "pct", "valor": 5}]') as cot \gset
select pg_temp.verificar((select estado = 'borrador' and numero is null and incoterm = 'FCA' and presentacion = 'Bolsa 50 kg' and anticipo_pct = 100
                                 and recargo_pct_semana = 1 and recargo_tope_pct = 10 and validez_dias = 2 and comercial_id = :'com'
                            from public.cotizaciones where id = :'cot'),
  'el borrador toma presentación, recargo y validez de la configuración');
select pg_temp.verificar(public.precio_neto_cotizacion(:'cot') = 370, 'precio neto = 400 − 10 − 5 % de 400 = 370');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cotizacion(%L, '{"cliente_id": "%s", "producto_id": "%s", "toneladas": 120, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 10, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', '[{"concepto": "Mucho", "tipo": "monto_t", "valor": 20}]')$q$, :'cot', :'cli', :'prod', :'dst', current_date + 40)) like '%cero o menos%',
  'los descuentos no dejan el precio en cero');
select pg_temp.verificar(pg_temp.error_de('update public.cotizaciones set precio_base = 1') is not null,
  'nadie cambia la tabla directo');

-- ---------- Emitir bajo el piso: espera a gerencia ----------
select pg_temp.verificar(public.emitir_cotizacion(:'cot') = 'pendiente_aprobacion', 'bajo el piso (370 < 380) el comercial no emite: espera a gerencia');
select pg_temp.verificar(pg_temp.error_de(format('select public.autorizar_cotizacion(%L, true, null)', :'cot')) like '%gerencia%',
  'el comercial no se autoriza a sí mismo');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) from public.cotizaciones where id = :'cot') = 1, 'gerencia ve la cotización');
select public.autorizar_cotizacion(:'cot', true, 'Cliente grande');
select pg_temp.verificar((select estado = 'enviada' and anio = extract(year from now() at time zone 'America/La_Paz')::int and numero = 138
                                 and tipo_cambio = 11.8 and exportador ->> 'razon_social' = 'Industrias Reynales S.R.L.' and precio_piso = 380
                                 and vence_el = public.sumar_dias_habiles((now() at time zone 'America/La_Paz')::date, 2) and autorizada_por = :'ger'
                            from public.cotizaciones where id = :'cot'),
  'al autorizar recibe el 138 (sigue a la 137 manual), congela T/C, exportador y vencimiento');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_emision_cotizacion(%L)', :'cot')) is not null, 'la emisión interna no se llama directo');

-- ---------- Visibilidad ----------
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.cotizaciones) = 0 and (select count(*) from public.cotizacion_descuentos) = 0,
  'logística no ve cotizaciones ni descuentos');
select pg_temp.verificar(public.precio_neto_cotizacion(:'cot') is null, 'logística no obtiene el precio neto');
select pg_temp.como(:'otro');
select pg_temp.verificar((select count(*) from public.cotizaciones) = 0, 'un comercial ajeno no ve la cotización');
select pg_temp.verificar(pg_temp.error_de(format('select public.nueva_version_cotizacion(%L)', :'cot')) is not null, 'un comercial ajeno no crea versiones');

-- ---------- Nueva versión ----------
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_cotizacion(%L, '{"cliente_id": "%s", "producto_id": "%s", "toneladas": 120, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 420, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', '[]')$q$, :'cot', :'cli', :'prod', :'dst', current_date + 40)) like '%nueva versión%',
  'una cotización emitida no se edita');
select public.nueva_version_cotizacion(:'cot') as v2 \gset
select pg_temp.verificar((select numero = 138 and version = 2 and estado = 'borrador' and anterior_id = :'cot' from public.cotizaciones where id = :'v2')
                         and (select count(*) = 2 from public.cotizacion_descuentos where cotizacion_id = :'v2'),
  'la versión 2 mantiene el número y copia los descuentos');
select pg_temp.verificar(pg_temp.error_de(format('select public.nueva_version_cotizacion(%L)', :'cot')) like '%ya tiene%', 'una versión tiene una sola siguiente');
select public.guardar_cotizacion(:'v2', format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 120, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 410, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "saldo_dias": 0, "medio_pago": "transferencia", "tolerancia_pct": 5}', :'cli', :'prod', :'dst', current_date + 40)::jsonb,
  '[{"concepto": "Humedad sobre 12 %", "tipo": "monto_t", "valor": 10}]');
select pg_temp.verificar(public.emitir_cotizacion(:'v2') = 'enviada', 'sobre el piso (400 ≥ 380) el comercial emite directo');
select pg_temp.verificar((select estado from public.cotizaciones where id = :'cot') = 'reemplazada' and (select numero from public.cotizaciones where id = :'v2') = 138,
  'la versión 1 queda reemplazada y la 2 conserva el 138');

-- ---------- Aprobación con constancia ----------
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana')$q$, :'v2')) like '%quién aprobó%',
  'aprobación por teléfono exige nota completa');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'documento', null)$q$, :'v2')) like '%constancia%',
  'aprobación por documento exige el archivo');
reset role;
insert into storage.objects (bucket_id, name) values ('comercial', 'cotizaciones/' || :'v2' || '/acepta.png');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar((select count(*) from storage.objects where bucket_id = 'comercial') = 1, 'el comercial ve el archivo de la cotización');
select public.registrar_documento_cotizacion(:'v2', 'aceptacion', 'WhatsApp 05/12', 'cotizaciones/' || :'v2' || '/acepta.png', repeat('b', 64), 2000, 'image/png') as doc \gset
select public.aprobar_cotizacion(:'v2', 'documento', null);
select pg_temp.verificar((select estado = 'aprobada' and aprobacion_tipo = 'documento' and aprobada_registro = :'com' from public.cotizaciones where id = :'v2'),
  'queda aprobada con su constancia');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from storage.objects where bucket_id = 'comercial') = 0, 'logística no ve el archivo');

-- ---------- Generar el pedido ----------
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'v2') as ped \gset
select pg_temp.verificar((select origen = 'cotizacion' and cotizacion_id = :'v2' and toneladas = 120 and incoterm = 'FCA' and orden_compra like 'Prof. 138/%'
                            from public.pedidos where id = :'ped'),
  'el pedido nace de la cotización');
select pg_temp.verificar((select precio_t = 400 and anticipo_pct = 30 and saldo_dias = 0 and tolerancia_pct = 5 and tipo_cambio = 11.8
                            from public.condiciones_pedido where pedido_id = :'ped'),
  'el pedido lleva el precio neto y las condiciones');
select pg_temp.verificar((select pedido_id = :'ped' from public.documentos_comerciales where id = :'doc'), 'la constancia pasa al pedido');
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'v2')) like '%ya generó%', 'no genera dos pedidos');

-- ---------- Perdida y vencida ----------
select public.guardar_cotizacion(null, format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 30, "incoterm": "CPT", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 430, "terminos_pago": "credito", "saldo_dias": 30, "medio_pago": "transferencia"}', :'cli', :'prod', :'dst', current_date + 40)::jsonb, '[]') as c3 \gset
select public.emitir_cotizacion(:'c3');
select pg_temp.verificar((select numero from public.cotizaciones where id = :'c3') = 139, 'la siguiente cotización recibe el 139');
reset role;
update public.cotizaciones set vence_el = (now() at time zone 'America/La_Paz')::date - 1 where id = :'c3';
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.aprobar_cotizacion(%L, 'telefono', 'Juana Quispe por teléfono 05/12 10:30')$q$, :'c3')) like '%venció%',
  'una cotización vencida no se aprueba');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.perder_cotizacion(%L, 'otro', '')$q$, :'c3')) like '%motivo%', 'perdida por «otro» exige explicación');
select public.perder_cotizacion(:'c3', 'precio', 'Competidor a 390');
select pg_temp.verificar((select estado = 'perdida' and perdida_motivo = 'precio' from public.cotizaciones where id = :'c3'), 'queda perdida con su motivo');
reset role;

-- Para la ida y vuelta de la reversión.
delete from public.documentos_comerciales;
delete from public.historial_condiciones_pedido;
delete from public.condiciones_pedido;
delete from public.pedidos where origen = 'cotizacion';
delete from public.cotizacion_descuentos;
delete from public.cotizaciones;
delete from public.proforma_numeros;
delete from storage.objects where bucket_id = 'comercial';
