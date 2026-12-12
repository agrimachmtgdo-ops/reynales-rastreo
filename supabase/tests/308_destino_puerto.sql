-- O1 · Destino del camión: en FAS, FOB, CFR y CIF el pedido va al puerto de embarque y guarda el lugar Incoterm aparte; en las demás reglas no cambia.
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
insert into auth.users (email) values ('com308@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 308', 'CO', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 308', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Buenaventura 308', 'Buenaventura', 'CO', 'destino', 3.88, -77.03, 2000) returning id as buenaventura \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Puerto de Arica 308', 'Arica', 'CL', 'destino', -18.47, -70.32, 2000) returning id as arica \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select count(*) as antes, count(*) filter (where lugar_incoterm_id is not null) as antes_lugar from public.pedidos \gset
select pg_temp.verificar(:'antes_lugar'::int = 0, 'los pedidos existentes no tienen lugar Incoterm');

\set datos '{"cliente_id": "%s", "incoterm": "%s", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');

-- 1 · CFR Buenaventura con embarque en Arica: el pedido va a Arica y guarda Buenaventura como lugar Incoterm.
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CFR', :'buenaventura', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c_cfr \gset
select public.cotizacion_entrega(:'c_cfr', jsonb_build_object('lugar_carga_id', :'planta', 'puerto_embarque_id', :'arica'));
select public.cotizacion_regla_mantener(:'c_cfr', true);
select pg_temp.verificar(public.emitir_cotizacion(:'c_cfr') = 'enviada', 'CFR: se emite');

-- 2 · CPT Desaguadero: el pedido va al lugar Incoterm, como antes, sin lugar Incoterm aparte.
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CPT', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c_cpt \gset
select public.cotizacion_entrega(:'c_cpt', jsonb_build_object('lugar_carga_id', :'planta'));
select pg_temp.verificar(public.emitir_cotizacion(:'c_cpt') = 'enviada', 'CPT: se emite');

reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id in (:'c_cfr', :'c_cpt');
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c_cfr') as ped_cfr \gset
select public.generar_pedido_cotizacion(:'c_cpt') as ped_cpt \gset
reset role;

select pg_temp.verificar((select destino_id = :'arica'::uuid and lugar_incoterm_id = :'buenaventura'::uuid and incoterm = 'CFR'
                            from public.pedidos where id = :'ped_cfr'),
  'CFR: el pedido va al puerto de embarque (Arica) y guarda el lugar Incoterm (Buenaventura)');
select pg_temp.verificar((select destino_id = :'pe'::uuid and lugar_incoterm_id is null and incoterm = 'CPT'
                            from public.pedidos where id = :'ped_cpt'),
  'CPT: el pedido va al lugar Incoterm y no guarda lugar Incoterm aparte');
select pg_temp.verificar((select count(*) filter (where lugar_incoterm_id is not null) from public.pedidos where id not in (:'ped_cfr', :'ped_cpt')) = 0,
  'los pedidos existentes no cambian');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.pedidos where cotizacion_id in (select id from public.cotizaciones where cliente_id = :'cli');
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.ubicaciones where id in (:'buenaventura', :'arica');
