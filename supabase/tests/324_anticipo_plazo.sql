-- F3 · Anticipo con plazo, punto de partida y medio propio: obligatorio con anticipo y saldo, errores claros, datos antiguos iguales, herencia y copia al pedido.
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
insert into auth.users (email) values ('com324@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 324', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 324', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select pg_temp.verificar((select count(*) from public.cotizaciones where anticipo_vence is not null or anticipo_medio is not null or saldo_medio is not null) = 0
  and (select count(*) from public.condiciones_pedido where anticipo_vence is not null or anticipo_medio is not null or saldo_medio is not null) = 0,
  'las cotizaciones y pedidos existentes quedan sin plazo del anticipo (se ven igual)');

select format('{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 0, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}',
  :'cli', :'pe', :'hoy', (:'hoy'::date + 20)) as base \gset
select format('[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]', :'p1') as lineas \gset

set role authenticated;
select pg_temp.como(:'com');

-- 0 · Sin la clave nueva (panel anterior): igual que siempre.
select public.guardar_cotizacion(null, (:'base')::jsonb, '[]', :'lineas'::jsonb) as c0 \gset
select pg_temp.verificar((select anticipo_pct = 40 and anticipo_vence is null from public.cotizaciones where id = :'c0'), 'sin la clave nueva se guarda como antes');

-- 1 · Con la clave: obligatorio y con errores claros.
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"anticipo_vence": ""}', '[]', :'lineas')) like 'Elija cuándo se paga el anticipo%',
  'anticipo sin plazo: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"anticipo_vence": "dias_desde", "anticipo_plazo_dias": 0, "anticipo_desde": "firma_contrato"}', '[]', :'lineas')) like 'Anote en cuántos días hábiles%',
  'plazo 0 días: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"anticipo_vence": "dias_desde", "anticipo_plazo_dias": 5}', '[]', :'lineas')) like 'Elija desde cuándo corre el plazo del anticipo%',
  'plazo sin punto de partida: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || jsonb_build_object('anticipo_vence', 'fecha', 'anticipo_fecha', :'hoy'::date - 1), '[]', :'lineas')) = 'La fecha del anticipo no puede ser anterior a hoy.',
  'fecha pasada: error claro');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_cotizacion(%L, %L, %L, %L)', :'c0', (:'base')::jsonb || '{"anticipo_vence": "antes_despacho", "anticipo_medio": "bitcoin"}', '[]', :'lineas')) like 'Elija el medio de pago del anticipo%',
  'medio fuera de la lista: error claro');

-- 2 · Los tres casos se guardan.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"anticipo_vence": "antes_despacho", "anticipo_medio": "transferencia", "saldo_medio": "carta_credito"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select anticipo_vence = 'antes_despacho' and anticipo_plazo_dias is null and anticipo_medio = 'transferencia' and saldo_medio = 'carta_credito' from public.cotizaciones where id = :'c0'),
  'antes del despacho, con medio propio de cada parte');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || jsonb_build_object('anticipo_vence', 'fecha', 'anticipo_fecha', :'hoy'::date + 3), '[]', :'lineas'::jsonb);
select pg_temp.verificar((select anticipo_vence = 'fecha' and anticipo_fecha = :'hoy'::date + 3 and anticipo_medio is null from public.cotizaciones where id = :'c0'), 'fecha fija');
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"anticipo_vence": "dias_desde", "anticipo_plazo_dias": 5, "anticipo_desde": "firma_contrato", "anticipo_fecha": "2099-01-01"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select anticipo_vence = 'dias_desde' and anticipo_plazo_dias = 5 and anticipo_desde = 'firma_contrato' and anticipo_fecha is null from public.cotizaciones where id = :'c0'),
  '5 días hábiles desde la firma del contrato (la fecha suelta no se guarda)');

-- 3 · Con otros términos se vacía.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"terminos_pago": "anticipado", "anticipo_vence": "fecha", "anticipo_fecha": "2099-01-01"}', '[]', :'lineas'::jsonb);
select pg_temp.verificar((select anticipo_vence is null and anticipo_plazo_dias is null and anticipo_desde is null from public.cotizaciones where id = :'c0'), 'adelantado: sin plazo del anticipo');

-- 4 · Se emite, la versión nueva lo hereda y el pedido lo copia.
select public.guardar_cotizacion(:'c0', (:'base')::jsonb || '{"anticipo_vence": "dias_desde", "anticipo_plazo_dias": 5, "anticipo_desde": "emision_proforma", "saldo_medio": "cheque"}', '[]', :'lineas'::jsonb);
select public.cotizacion_entrega(:'c0', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c0') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c0') as c0v2 \gset
select pg_temp.verificar((select anticipo_vence = 'dias_desde' and anticipo_plazo_dias = 5 and anticipo_desde = 'emision_proforma' and saldo_medio = 'cheque' from public.cotizaciones where id = :'c0v2'),
  'la versión nueva lo hereda');
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c0';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c0') as ped \gset
select pg_temp.verificar((select anticipo_vence = 'dias_desde' and anticipo_plazo_dias = 5 and saldo_medio = 'cheque' from public.condiciones_pedido where pedido_id = :'ped'),
  'el pedido lo copia de su cotización');

-- 5 · Condiciones del pedido: se cambia con la clave; sin la clave se conserva.
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 500, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 0, "medio_pago": "transferencia", "anticipo_vence": "antes_despacho"}');
select pg_temp.verificar((select anticipo_vence = 'antes_despacho' and anticipo_plazo_dias is null and saldo_medio is null from public.condiciones_pedido where pedido_id = :'ped'), 'pedido: antes del despacho');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 510, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 40, "saldo_dias": 0, "medio_pago": "transferencia"}');
select pg_temp.verificar((select precio_t = 510 and anticipo_vence = 'antes_despacho' from public.condiciones_pedido where pedido_id = :'ped'), 'pedido: sin la clave nueva se conserva');
reset role;

select pg_temp.verificar(not has_function_privilege('authenticated', 'public.pago_anticipo_campos(text,jsonb)', 'execute')
  and not has_function_privilege('anon', 'public.pago_anticipo_campos(text,jsonb)', 'execute'),
  'función interna sin acceso para anon ni authenticated');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.historial_condiciones_pedido where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.cotizaciones where cliente_id = :'cli';
