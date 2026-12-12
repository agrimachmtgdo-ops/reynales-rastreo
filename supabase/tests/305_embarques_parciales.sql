-- I7 · Embarques parciales por cotización.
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
insert into auth.users (email) values ('com305@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 305', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 305', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

-- 0 · Las cotizaciones anteriores quedan sin dato (su proforma sigue diciendo «permitidos»).
select pg_temp.verificar(not exists (select 1 from public.cotizaciones where emitida_en is not null and embarques_parciales is not null),
  'las cotizaciones emitidas antes quedan sin dato');

set role authenticated;
select pg_temp.como(:'com');
-- 1 · Una nueva empieza en «no permitidos».
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c1 \gset
select pg_temp.verificar((select embarques_parciales = false from public.cotizaciones where id = :'c1'), 'nueva: no permitidos por defecto');

-- 2 · Se guardan con su detalle; el detalle se recorta y admite hasta 80 caracteres.
select public.cotizacion_entrega(:'c1', jsonb_build_object('lugar_carga_id', :'planta', 'embarques_parciales', true, 'embarques_parciales_detalle', '  hasta 3 embarques  '));
select pg_temp.verificar((select embarques_parciales and embarques_parciales_detalle = 'hasta 3 embarques' from public.cotizaciones where id = :'c1'),
  'permitidos con detalle');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c1', jsonb_build_object('embarques_parciales_detalle', repeat('x', 81))))
  like '%hasta 80 caracteres%', 'detalle de más de 80 caracteres se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c1', '{"embarques_parciales": "si"}'))
  = 'Indique si se permiten embarques parciales.', 'un valor que no es sí/no se rechaza');

-- 3 · Sin las claves, se conservan (guardar solo el puerto no los borra).
select public.cotizacion_entrega(:'c1', '{"puerto_embarque_id": null}');
select pg_temp.verificar((select embarques_parciales and embarques_parciales_detalle = 'hasta 3 embarques' and lugar_carga_id = :'planta'::uuid
                            from public.cotizaciones where id = :'c1'), 'sin las claves, se conservan');

-- 4 · Emitida y versión nueva: hereda el dato.
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'se emite');
select public.nueva_version_cotizacion(:'c1') as c2 \gset
select pg_temp.verificar((select embarques_parciales and embarques_parciales_detalle = 'hasta 3 embarques' from public.cotizaciones where id = :'c2'),
  'la versión nueva hereda los embarques parciales');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_entrega(%L, %L)', :'c1', '{"embarques_parciales": false}'))
  like 'Solo un borrador se cambia%', 'emitida: no se cambia');
reset role;

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cotizaciones where cliente_id = :'cli';
