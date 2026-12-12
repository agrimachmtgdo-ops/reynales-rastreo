-- F4 · Carta de crédito como forma de pago: datos obligatorios, errores claros, datos antiguos iguales, herencia, copia al pedido y cuota de cobro.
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
insert into auth.users (email) values ('com326@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 326', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 326', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select pg_temp.verificar((select count(*) from public.cotizaciones where lc_plazo is not null or terminos_pago = 'carta_credito') = 0
  and (select count(*) from public.condiciones_pedido where lc_plazo is not null or terminos_pago = 'carta_credito') = 0,
  'las cotizaciones y pedidos existentes quedan sin carta de crédito (se ven igual)');

select format('{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'cli', :'pe', :'hoy', (:'hoy'::date + 20)) as base \gset
select format('[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]', :'p1') as lineas \gset
select jsonb_build_object('terminos_pago', 'carta_credito', 'medio_pago', 'carta_credito', 'lc_plazo', 'a_la_vista', 'lc_banco_emisor', 'BCP Lima',
  'lc_banco_confirmador', '', 'lc_apertura_hasta', :'hoy'::date + 7)::text as lc \gset

set role authenticated;
select pg_temp.como(:'com');

-- 0 · Sin la clave nueva (panel anterior): igual que siempre.
select public.guardar_cotizacion(null, (:'base')::jsonb, '[]', :'lineas'::jsonb) as c0 \gset
select pg_temp.verificar((select terminos_pago = 'anticipado' and anticipo_pct = 100 and lc_plazo is null from public.cotizaciones where id = :'c0'), 'sin la clave nueva se guarda como antes');

-- 1 · Carta de crédito: datos obligatorios con errores claros.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"terminos_pago": "carta_credito"}', '[]', :'lineas')) like 'Elija si la carta de crédito es a la vista o a días%',
  'carta de crédito sin datos: error claro (aunque falte la clave)');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"lc_plazo": "dias", "lc_dias": 0}', '[]', :'lineas')) like 'Anote a cuántos días es la carta de crédito%',
  'carta a 0 días: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"lc_banco_emisor": " "}', '[]', :'lineas')) = 'Anote el banco emisor de la carta de crédito.',
  'sin banco emisor: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"lc_apertura_hasta": ""}', '[]', :'lineas')) like 'Anote hasta qué fecha el comprador debe abrir%',
  'sin fecha de apertura: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || (:'lc')::jsonb || jsonb_build_object('lc_apertura_hasta', :'hoy'::date - 1), '[]', :'lineas')) = 'La fecha para abrir la carta de crédito no puede ser anterior a hoy.',
  'fecha de apertura pasada: error claro');

-- 2 · A la vista y a días se guardan; el confirmador es opcional.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'lc')::jsonb, '[]', :'lineas'::jsonb);
select pg_temp.verificar((select terminos_pago = 'carta_credito' and anticipo_pct is null and saldo_dias is null and lc_plazo = 'a_la_vista' and lc_dias is null
    and lc_banco_emisor = 'BCP Lima' and lc_banco_confirmador is null and lc_apertura_hasta = :'hoy'::date + 7 from public.cotizaciones where id = :'c0'),
  'a la vista, sin confirmador');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"lc_plazo": "dias", "lc_dias": 60, "lc_banco_confirmador": "Banco Mercantil Santa Cruz"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select lc_plazo = 'dias' and lc_dias = 60 and lc_banco_confirmador = 'Banco Mercantil Santa Cruz' from public.cotizaciones where id = :'c0'),
  'a 60 días, confirmada');

-- 3 · Con otros términos se vacía.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"terminos_pago": "anticipado"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select lc_plazo is null and lc_banco_emisor is null and lc_apertura_hasta is null from public.cotizaciones where id = :'c0'), 'adelantado: sin datos de carta');

-- 4 · Se emite, la versión nueva lo hereda y el pedido lo copia, con su cuota de cobro.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || (:'lc')::jsonb || '{"lc_plazo": "dias", "lc_dias": 30}', '[]', :'lineas'::jsonb);
select public.cotizacion_entrega(:'c0', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c0') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c0') as c0v2 \gset
select pg_temp.verificar((select terminos_pago = 'carta_credito' and lc_plazo = 'dias' and lc_dias = 30 and lc_banco_emisor = 'BCP Lima' from public.cotizaciones where id = :'c0v2'),
  'la versión nueva lo hereda');
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c0';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c0') as ped \gset
select pg_temp.verificar((select terminos_pago = 'carta_credito' and lc_plazo = 'dias' and lc_dias = 30 and lc_apertura_hasta = :'hoy'::date + 7 from public.condiciones_pedido where pedido_id = :'ped'),
  'el pedido lo copia de su cotización');
reset role;
update public.pedidos set estado = 'confirmado', confirmado_en = now() where id = :'ped';
select public.cxc_crear_cuotas_pedido(:'ped');
select pg_temp.verificar((select count(*) = 1 and bool_and(termino = 'otro' and vence_regla = 'hecho' and vence_dias = 30
    and vence_hecho = 'carta de crédito: 30 días desde la presentación de documentos al banco') from public.cxc_cuotas where pedido_id = :'ped' and not anulada),
  'cuota de cobro: 30 días desde la presentación de documentos al banco');
set role authenticated;
select pg_temp.como(:'com');

-- 5 · Condiciones del pedido: se cambia a la vista; sin la clave y con otros términos se conserva lo de antes.
select public.guardar_condiciones_pedido(:'ped', (:'lc')::jsonb || '{"precio_t": 500}');
select pg_temp.verificar((select lc_plazo = 'a_la_vista' and lc_dias is null from public.condiciones_pedido where pedido_id = :'ped'), 'pedido: a la vista');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_condiciones_pedido(%L, %L)', :'ped', '{"precio_t": 500, "terminos_pago": "carta_credito", "medio_pago": "carta_credito"}')) like 'Elija si la carta de crédito es a la vista o a días%',
  'pedido con carta de crédito sin datos: error claro');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 510, "terminos_pago": "anticipado", "medio_pago": "transferencia"}');
select pg_temp.verificar((select precio_t = 510 and terminos_pago = 'anticipado' from public.condiciones_pedido where pedido_id = :'ped'), 'pedido: cambia a adelantado sin la clave');
reset role;

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.pago_lc_campos(text,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.cxc_cuotas_carta_credito(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.cxc_cuotas_carta_credito(uuid)', 'execute'),
  'funciones internas sin acceso para anon ni authenticated');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cxc_bitacora where cliente_id = :'cli';
delete from public.cxc_ajustes where cuota_id in (select id from public.cxc_cuotas where cliente_id = :'cli');
delete from public.cxc_cuotas where cliente_id = :'cli';
delete from public.condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.historial_condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.cotizaciones where cliente_id = :'cli';
