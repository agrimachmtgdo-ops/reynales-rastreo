-- I6 · Lugar de carga por cotización: obligatorio para emitir, cualquier origen en Bolivia, heredado y llevado al pedido.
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
insert into auth.users (email) values ('com303@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 303', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 303', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m)
  values ('Almacén Santa Cruz 303', 'Santa Cruz de la Sierra', 'BO', 'destino', -17.78, -63.18, 500) returning id as scz \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset

\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');

-- 1 · Sin lugar de carga no se emite, con mensaje claro.
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c1')) like 'LUGAR_CARGA: Falta el lugar de carga%',
  'sin lugar de carga: no se emite y lo explica');

-- 2 · Debe estar en Bolivia y no puede quedar vacío si se envía.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c1', jsonb_build_object('lugar_carga_id', :'pe')))
  like 'El lugar de carga debe estar en Bolivia%', 'un lugar fuera de Bolivia se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c1', '{"lugar_carga_id": ""}'))
  = 'Elija el lugar de carga.', 'el lugar de carga no se deja vacío');

-- 3 · Un lugar de origen que no es planta (Santa Cruz) se acepta; con él se emite.
select public.cotizacion_entrega(:'c1', jsonb_build_object('lugar_carga_id', :'scz'));
select pg_temp.verificar((select lugar_carga_id = :'scz'::uuid from public.cotizaciones where id = :'c1'), 'Santa Cruz queda como lugar de carga');
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'con lugar de carga se emite');

-- 4 · Guardar solo el puerto (sin la clave del lugar de carga) no lo borra.
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c2 \gset
select public.cotizacion_entrega(:'c2', jsonb_build_object('lugar_carga_id', :'planta'));
select public.cotizacion_entrega(:'c2', '{"puerto_embarque_id": null}');
select pg_temp.verificar((select lugar_carga_id = :'planta'::uuid from public.cotizaciones where id = :'c2'), 'sin la clave, el lugar de carga se conserva');

-- 5 · Versión nueva hereda el lugar de carga.
select public.nueva_version_cotizacion(:'c1') as c1v2 \gset
select pg_temp.verificar((select lugar_carga_id = :'scz'::uuid from public.cotizaciones where id = :'c1v2'), 'la versión nueva hereda el lugar de carga');

-- 6 · El pedido que nace de la cotización guarda el lugar de carga.
reset role;
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'c1';
set role authenticated;
select pg_temp.como(:'com');
select public.generar_pedido_cotizacion(:'c1') as ped \gset
select pg_temp.verificar((select lugar_carga_id = :'scz'::uuid and cotizacion_id = :'c1'::uuid from public.pedidos where id = :'ped'),
  'el pedido guarda el lugar de carga de la cotización');
reset role;

-- Limpieza para la ida y vuelta de la reversión.
delete from public.pedidos where cotizacion_id in (select id from public.cotizaciones where cliente_id = :'cli');
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.ubicaciones where id = :'scz';
