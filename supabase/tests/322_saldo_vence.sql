-- F1 · «¿Cuándo paga el saldo?»: cuatro casos, errores claros, datos antiguos iguales, herencia y copia al pedido.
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

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com322@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 322', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 322', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset

select pg_temp.verificar((select count(*) from public.cotizaciones where saldo_vence is not null or saldo_fecha is not null) = 0
  and (select count(*) from public.condiciones_pedido where saldo_vence is not null or saldo_desde is not null or saldo_fecha is not null) = 0,
  'las cotizaciones y pedidos existentes quedan sin «cuándo paga el saldo» (se leen como antes)');

-- Datos base; cada caso agrega o cambia claves con ||.
select format('{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'cli', :'pe', :'hoy', (:'hoy'::date + 20)) as base \gset
select format('[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]', :'p1') as lineas \gset

set role authenticated;
select pg_temp.como(:'com');

-- 0 · Sin la clave nueva (panel anterior): igual que siempre.
select public.guardar_cotizacion(null, (:'base')::jsonb || '{"saldo_dias": 30}', '[]', :'lineas'::jsonb) as c0 \gset
select pg_temp.verificar((select saldo_dias = 30 and saldo_vence is null from public.cotizaciones where id = :'c0'), 'sin la clave nueva se guarda como antes');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb, '[]', :'lineas')) like 'Anote en cuántos días%',
  'sin la clave nueva sigue pidiendo los días');

-- 1 · Antes de cargar: saldo_dias 0.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"saldo_vence": "antes_embarque", "saldo_desde": "factura"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select saldo_vence = 'antes_embarque' and saldo_dias = 0 and saldo_desde is null and saldo_fecha is null from public.cotizaciones where id = :'c0'),
  'antes de cargar: 0 días y sin fecha de referencia');

-- 2 · A días: días y «desde» obligatorios.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"saldo_vence": "dias_desde", "saldo_dias": 30}', '[]', :'lineas')) = 'Elija desde cuándo corren los días del saldo.',
  'a días sin «desde»: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"saldo_vence": "dias_desde", "saldo_dias": 0, "saldo_desde": "factura"}', '[]', :'lineas')) like 'Anote en cuántos días se paga el saldo (1 a 365)%',
  'a días con 0 días: error claro');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"saldo_vence": "dias_desde", "saldo_dias": 30, "saldo_desde": "documento_transporte"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select saldo_vence = 'dias_desde' and saldo_dias = 30 and saldo_desde = 'documento_transporte' from public.cotizaciones where id = :'c0'),
  'a 30 días desde el documento de transporte');

-- 3 · Contra documentos: sin días.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"saldo_vence": "contra_documentos", "saldo_dias": 30, "saldo_desde": "factura"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select saldo_vence = 'contra_documentos' and saldo_dias is null and saldo_desde is null from public.cotizaciones where id = :'c0'),
  'contra documentos: sin días ni fecha de referencia');

-- 4 · Fecha fija: obligatoria y no anterior a hoy.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"saldo_vence": "fecha"}', '[]', :'lineas')) = 'Anote la fecha en que se paga el saldo.',
  'fecha fija vacía: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || jsonb_build_object('saldo_vence', 'fecha', 'saldo_fecha', :'hoy'::date - 1), '[]', :'lineas')) = 'La fecha del saldo no puede ser anterior a hoy.',
  'fecha fija pasada: error claro');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || jsonb_build_object('saldo_vence', 'fecha', 'saldo_fecha', :'hoy'::date + 45), '[]', :'lineas'::jsonb);
select pg_temp.verificar((select saldo_vence = 'fecha' and saldo_dias is null and saldo_fecha = :'hoy'::date + 45 from public.cotizaciones where id = :'c0'),
  'fecha fija guardada');

-- 5 · Crédito: solo a días o fecha fija. Valor fuera de la lista: error.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"terminos_pago": "credito", "saldo_vence": "contra_documentos"}', '[]', :'lineas')) = 'Con crédito, el saldo se paga a días o en una fecha fija.',
  'crédito contra documentos: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"saldo_vence": "embarque"}', '[]', :'lineas')) like 'Elija cuándo se paga el saldo%',
  'valor fuera de la lista: error claro');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || jsonb_build_object('terminos_pago', 'credito', 'saldo_vence', 'fecha', 'saldo_fecha', :'hoy'::date + 60), '[]', :'lineas'::jsonb);
select pg_temp.verificar((select terminos_pago = 'credito' and saldo_vence = 'fecha' and saldo_dias is null and saldo_fecha = :'hoy'::date + 60 from public.cotizaciones where id = :'c0'),
  'crédito con fecha fija');

-- 6 · Adelantado: los datos del saldo se vacían.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"terminos_pago": "anticipado", "saldo_vence": "fecha", "saldo_fecha": "2099-01-01"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select saldo_vence is null and saldo_fecha is null and saldo_dias is null from public.cotizaciones where id = :'c0'),
  'adelantado: sin datos de saldo');

-- 7 · Contra documentos → se emite, la versión nueva lo hereda y el pedido lo copia.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"saldo_vence": "contra_documentos"}', '[]', :'lineas'::jsonb);
select public.cotizacion_entrega(:'c0', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c0') = 'enviada', 'contra documentos: se emite');
select public.nueva_version_cotizacion(:'c0') as c0v2 \gset
select pg_temp.verificar((select saldo_vence = 'contra_documentos' and saldo_dias is null from public.cotizaciones where id = :'c0v2'),
  'la versión nueva hereda «contra documentos»');
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c0';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c0') as ped \gset
select pg_temp.verificar((select saldo_vence = 'contra_documentos' and saldo_dias is null from public.condiciones_pedido where pedido_id = :'ped'),
  'el pedido copia «contra documentos» de su cotización');

-- 8 · Condiciones del pedido: mismos casos al editarlas; sin la clave nueva quedan como estaban.
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 500, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_vence": "dias_desde", "saldo_dias": 15, "saldo_desde": "llegada_destino", "medio_pago": "transferencia"}');
select pg_temp.verificar((select saldo_vence = 'dias_desde' and saldo_dias = 15 and saldo_desde = 'llegada_destino' from public.condiciones_pedido where pedido_id = :'ped'),
  'pedido: a 15 días desde la llegada');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_condiciones_pedido(%L, %L)', :'ped', '{"precio_t": 500, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_vence": "fecha", "medio_pago": "transferencia"}')) = 'Anote la fecha en que se paga el saldo.',
  'pedido: fecha fija vacía, error claro');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 510, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 15, "medio_pago": "transferencia"}');
select pg_temp.verificar((select precio_t = 510 and saldo_vence = 'dias_desde' and saldo_desde = 'llegada_destino' from public.condiciones_pedido where pedido_id = :'ped'),
  'pedido: sin la clave nueva se conserva «cuándo paga el saldo»');
reset role;

-- 9 · Un pedido con términos distintos a su cotización no copia el dato.
insert into public.pedidos (cliente_id, producto_id, toneladas, incoterm, destino_id, entrega_hasta, cotizacion_id)
  select cliente_id, producto_id, toneladas, incoterm, lugar_id, despacho_hasta, :'c0v2' from public.cotizaciones where id = :'c0v2' returning id as ped2 \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, terminos_pago, anticipo_pct, saldo_dias, medio_pago)
  values (:'ped2', 500, 'USD', 'credito', null, 30, 'transferencia');
select pg_temp.verificar((select saldo_vence is null and saldo_desde is null from public.condiciones_pedido where pedido_id = :'ped2'),
  'términos distintos a la cotización: no se copia');

-- 10 · Funciones internas sin acceso desde el navegador.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.pago_saldo_dias(text,integer,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.pago_saldo_campos(text,jsonb)', 'execute'),
  'funciones internas sin acceso para anon ni authenticated');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.historial_condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.cotizaciones where cliente_id = :'cli';
