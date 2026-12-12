-- F2 · Cómo recibe el cliente los documentos: obligatorio contra documentos, datos antiguos iguales, herencia y copia al pedido.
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
insert into auth.users (email) values ('com323@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 323', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 323', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset

select pg_temp.verificar((select count(*) from public.cotizaciones where documentos_modo is not null) = 0
  and (select count(*) from public.condiciones_pedido where documentos_modo is not null) = 0,
  'las cotizaciones y pedidos existentes quedan sin «cómo recibe los documentos» (se ven igual)');

select format('{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "contra_documentos", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'cli', :'pe', :'hoy', (:'hoy'::date + 20)) as base \gset
select format('[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]', :'p1') as lineas \gset

set role authenticated;
select pg_temp.como(:'com');

-- 0 · Sin la clave nueva (panel anterior): igual que siempre, aun contra documentos.
select public.guardar_cotizacion(null, (:'base')::jsonb, '[]', :'lineas'::jsonb) as c0 \gset
select pg_temp.verificar((select terminos_pago = 'contra_documentos' and documentos_modo is null from public.cotizaciones where id = :'c0'),
  'sin la clave nueva se guarda como antes');

-- 1 · Contra documentos con la clave vacía: error claro. Valor fuera de la lista: error claro.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"documentos_modo": ""}', '[]', :'lineas')) like 'Elija cómo recibe el cliente los documentos%',
  'contra documentos sin elegir: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"documentos_modo": "fax"}', '[]', :'lineas')) like 'Elija cómo recibe los documentos:%',
  'valor fuera de la lista: error claro');

-- 2 · Saldo contra documentos (F1): también obligatorio.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 0, "saldo_vence": "contra_documentos", "documentos_modo": null}', '[]', :'lineas')) like 'Elija cómo recibe el cliente los documentos%',
  'saldo contra documentos sin elegir: error claro');

-- 3 · Los tres modos se guardan; con anticipo y saldo antes de cargar es opcional.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"documentos_modo": "originales_banco"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select documentos_modo = 'originales_banco' from public.cotizaciones where id = :'c0'), 'originales por banco');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 0, "documentos_modo": null}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select documentos_modo is null from public.cotizaciones where id = :'c0'), 'opcional fuera de contra documentos');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"documentos_modo": "copias_electronicas"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select documentos_modo = 'copias_electronicas' from public.cotizaciones where id = :'c0'), 'copias electrónicas');

-- 4 · Se emite, la versión nueva lo hereda y el pedido lo copia.
select public.cotizacion_entrega(:'c0', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c0') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c0') as c0v2 \gset
select pg_temp.verificar((select documentos_modo = 'copias_electronicas' from public.cotizaciones where id = :'c0v2'), 'la versión nueva lo hereda');
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c0';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c0') as ped \gset
select pg_temp.verificar((select documentos_modo = 'copias_electronicas' from public.condiciones_pedido where pedido_id = :'ped'), 'el pedido lo copia de su cotización');

-- 5 · Condiciones del pedido: se cambia con la clave; sin la clave se conserva.
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 500, "terminos_pago": "contra_documentos", "medio_pago": "transferencia", "documentos_modo": "originales_courier"}');
select pg_temp.verificar((select documentos_modo = 'originales_courier' from public.condiciones_pedido where pedido_id = :'ped'), 'pedido: originales por courier');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_condiciones_pedido(%L, %L)', :'ped', '{"precio_t": 500, "terminos_pago": "contra_documentos", "medio_pago": "transferencia", "documentos_modo": ""}')) like 'Elija cómo recibe el cliente los documentos%',
  'pedido: contra documentos sin elegir, error claro');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 510, "terminos_pago": "contra_documentos", "medio_pago": "transferencia"}');
select pg_temp.verificar((select precio_t = 510 and documentos_modo = 'originales_courier' from public.condiciones_pedido where pedido_id = :'ped'),
  'pedido: sin la clave nueva se conserva');
reset role;

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.pago_documentos_modo(text,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.pago_documentos_modo(text,jsonb)', 'execute'),
  'función interna sin acceso para anon ni authenticated');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.historial_condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.cotizaciones where cliente_id = :'cli';
