-- O4 · Frontera de salida: opcional, solo pasos fronterizos, heredada por la versión nueva y llevada al pedido.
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

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com311@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 311', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 311', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Paso fronterizo 311', 'Desaguadero', 'BO', 'frontera', -16.56, -69.04, 1500) returning id as frontera \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select pg_temp.verificar((select count(*) from public.pedidos where frontera_salida_id is not null) = 0
                         and (select count(*) from public.cotizaciones where frontera_salida_id is not null) = 0,
  'las cotizaciones y pedidos existentes quedan sin frontera de salida');

\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c1 \gset
select public.cotizacion_entrega(:'c1', jsonb_build_object('lugar_carga_id', :'planta'));

-- 1 · Solo un paso fronterizo: un destino o una planta se rechazan con mensaje claro.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_frontera_salida(%L, %L)', :'c1', :'planta'))
  like 'La frontera de salida debe ser un paso fronterizo%', 'una planta no es frontera de salida');

-- 2 · Es opcional: sin frontera se emite; con frontera queda guardada.
select public.cotizacion_frontera_salida(:'c1', null);
select public.cotizacion_frontera_salida(:'c1', :'frontera');
select pg_temp.verificar((select frontera_salida_id = :'frontera'::uuid from public.cotizaciones where id = :'c1'), 'la frontera de salida queda guardada');
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'se emite');

-- 3 · Emitida: no se cambia. Versión nueva: la hereda.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_frontera_salida(%L, null)', :'c1')) like 'Solo un borrador se cambia%',
  'emitida: no se cambia');
select public.nueva_version_cotizacion(:'c1') as c1v2 \gset
select pg_temp.verificar((select frontera_salida_id = :'frontera'::uuid from public.cotizaciones where id = :'c1v2'), 'la versión nueva hereda la frontera');

-- 4 · El pedido que nace de la cotización guarda la frontera y el lugar de carga.
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c1') as ped \gset
reset role;
select pg_temp.verificar((select frontera_salida_id = :'frontera'::uuid and lugar_carga_id = :'planta'::uuid from public.pedidos where id = :'ped'),
  'el pedido guarda la frontera de salida (y sigue guardando el lugar de carga)');

-- 5 · Sin frontera, el pedido queda sin frontera.
set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c2 \gset
select public.cotizacion_entrega(:'c2', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c2') = 'enviada', 'sin frontera también se emite');
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c2';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c2') as ped2 \gset
reset role;
select pg_temp.verificar((select frontera_salida_id is null from public.pedidos where id = :'ped2'), 'sin frontera, el pedido queda sin frontera');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_frontera_salida(uuid,uuid)', 'execute'), 'anon no la usa');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.pedidos where cotizacion_id in (select id from public.cotizaciones where cliente_id = :'cli');
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.ubicaciones where id = :'frontera';
