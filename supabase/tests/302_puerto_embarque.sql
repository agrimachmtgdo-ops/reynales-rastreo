-- I1 · Puerto de embarque: obligatorio para emitir en FAS, FOB, CFR y CIF; en las demás reglas no se usa.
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
insert into auth.users (email) values ('adm302@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('com302@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 302', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 302', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Buenaventura 302', 'Buenaventura', 'CO', 'destino', 3.88, -77.03, 2000) returning id as buenaventura \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Puerto de Arica 302', 'Arica', 'CL', 'destino', -18.47, -70.32, 2000) returning id as arica \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset

\set datos '{"cliente_id": "%s", "incoterm": "%s", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');

-- 1 · CFR sin puerto: no se emite, con mensaje claro, y sigue en borrador sin número.
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CFR', :'buenaventura', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_cfr \gset
select pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_cfr')) as msg \gset
select pg_temp.verificar(:'msg' like 'PUERTO_EMBARQUE: En CFR falta el puerto de embarque%', 'CFR sin puerto: no se emite y lo explica');
select pg_temp.verificar((select estado = 'borrador' and numero is null from public.cotizaciones where id = :'c_cfr'), 'CFR sin puerto: sigue en borrador sin número');

-- 2 · Con puerto se emite y el puerto queda guardado.
select public.cotizacion_entrega(:'c_cfr', jsonb_build_object('puerto_embarque_id', :'arica'));
select pg_temp.verificar(public.emitir_cotizacion(:'c_cfr') = 'enviada', 'CFR con puerto: se emite');
select pg_temp.verificar((select puerto_embarque_id = :'arica'::uuid and numero is not null from public.cotizaciones where id = :'c_cfr'),
  'CFR emitida con su puerto de embarque');

-- 3 · Emitida: el puerto ya no se cambia.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c_cfr', jsonb_build_object('puerto_embarque_id', :'pe')))
  like 'Solo un borrador se cambia%', 'emitida: el puerto no se cambia');

-- 4 · Versión nueva: hereda el puerto.
select public.nueva_version_cotizacion(:'c_cfr') as c_v2 \gset
select pg_temp.verificar((select puerto_embarque_id = :'arica'::uuid from public.cotizaciones where id = :'c_v2'), 'la versión nueva hereda el puerto');

-- 5 · FOB, FAS y CIF también lo exigen; CPT no y guarda el puerto vacío aunque se envíe.
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'FOB', :'arica', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_fob \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_fob')) like 'PUERTO_EMBARQUE: En FOB%', 'FOB sin puerto: no se emite');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CIF', :'buenaventura', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_cif \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_cif')) like 'PUERTO_EMBARQUE: En CIF%', 'CIF sin puerto: no se emite');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'FAS', :'arica', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_fas \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_fas')) like 'PUERTO_EMBARQUE: En FAS%', 'FAS sin puerto: no se emite');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CPT', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_cpt \gset
select public.cotizacion_entrega(:'c_cpt', jsonb_build_object('puerto_embarque_id', :'arica'));
select pg_temp.verificar((select puerto_embarque_id is null from public.cotizaciones where id = :'c_cpt'), 'CPT: el puerto se guarda vacío');
select pg_temp.verificar(public.emitir_cotizacion(:'c_cpt') = 'enviada', 'CPT sin puerto: se emite como antes');

-- 6 · Bajo el piso tampoco pasa a «Espera a gerencia» sin puerto.
select pg_temp.como(:'adm');
select public.fijar_precio_referencia(:'p1', 'CFR', :'buenaventura'::uuid, 600, 550, :'hoy'::date, null, null) \gset
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CFR', :'buenaventura', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1')::jsonb) as c_bajo \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_bajo')) like 'PUERTO_EMBARQUE:%',
  'bajo el piso y sin puerto: no pasa a espera de gerencia');

-- 7 · Un puerto que no existe se rechaza; anon no puede usar la función.
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c_fob', jsonb_build_object('puerto_embarque_id', gen_random_uuid())))
  = 'El puerto de embarque elegido no existe.', 'un puerto inexistente se rechaza');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_entrega(uuid,jsonb)', 'execute'), 'anon no guarda puertos');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.precios_referencia where producto_id = :'p1';
delete from public.ubicaciones where id in (:'arica', :'buenaventura');
