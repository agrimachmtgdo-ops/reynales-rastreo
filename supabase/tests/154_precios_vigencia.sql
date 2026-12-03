-- Lista de precios con vigencia desde/hasta, por producto e Incoterm.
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

insert into auth.users (email) values ('ger154@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('com154@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('log154@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 154', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina de soya 154', 'Bolsa 50 kg') returning id as prod \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.fijar_precio_referencia(%L, 'FCA', 420, 380, %L, null, null)$q$, :'prod', :'hoy')) like '%gerencia%',
  'el comercial no fija precios');

select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.fijar_precio_referencia(%L, 'XYZ', 420, 380, %L, null, null)$q$, :'prod', :'hoy')) like '%Incoterm%',
  'el Incoterm es obligatorio y válido');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.fijar_precio_referencia(%L, 'FCA', 420, 380, %L, %L, null)$q$, :'prod', :'hoy', (:'hoy'::date - 1))) like '%anterior%',
  '«hasta» no es anterior a «desde»');
-- Precio de noviembre (ya cerrado) y uno abierto desde hace 10 días.
select public.fijar_precio_referencia(:'prod', 'FCA', 400, 360, (:'hoy'::date - 40), (:'hoy'::date - 11), 'Noviembre') as p0 \gset
select public.fijar_precio_referencia(:'prod', 'fca', 420, 380, (:'hoy'::date - 10), null, null) as p1 \gset
select pg_temp.verificar((select precio_piso from public.precio_vigente(:'prod', 'FCA', :'hoy')) = 380, 'hoy rige el piso 380');
select pg_temp.verificar((select precio_piso from public.precio_vigente(:'prod', 'FCA', :'hoy'::date - 20)) = 360, 'hace 20 días regía el piso 360');
select pg_temp.verificar(not exists (select 1 from public.precio_vigente(:'prod', 'CPT', :'hoy')), 'otro Incoterm no tiene precio');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.fijar_precio_referencia(%L, 'FCA', 430, 390, %L, %L, null)$q$, :'prod', (:'hoy'::date - 30), (:'hoy'::date - 20))) like '%Se cruza%',
  'no se cruzan dos precios del mismo producto e Incoterm');
-- Precio nuevo dentro de 5 días: cierra solo el abierto.
select public.fijar_precio_referencia(:'prod', 'FCA', 440, 400, (:'hoy'::date + 5), null, 'Enero') as p2 \gset
select pg_temp.verificar((select vigente_hasta from public.precios_referencia where id = :'p1') = :'hoy'::date + 4, 'el precio abierto se cierra el día antes del nuevo');
select pg_temp.verificar((select precio_piso from public.precio_vigente(:'prod', 'FCA', :'hoy'::date + 6)) = 400, 'desde el día 5 rige el piso 400');
select public.fijar_precio_referencia(:'prod', 'CPT', 470, 430, :'hoy', null, null);
select pg_temp.verificar((select count(*) from public.precios_referencia where producto_id = :'prod') = 4, 'cuatro precios con historial');
-- Cerrar y quitar.
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_precio_referencia(%L, null)', :'p1')) like '%cruzaría%',
  'reabrir un precio que choca con el siguiente no se permite');
select pg_temp.verificar(pg_temp.error_de(format('select public.quitar_precio_referencia(%L)', :'p1')) like '%ya rigió%',
  'un precio que ya rigió no se borra');
select public.quitar_precio_referencia(:'p2');
select public.cerrar_precio_referencia(:'p1', null);
select pg_temp.verificar((select vigente_hasta is null from public.precios_referencia where id = :'p1'), 'quitado el futuro, el actual vuelve a quedar abierto');

-- Visibilidad
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.precios_referencia) = 0, 'logística no ve los precios');
select pg_temp.verificar(not exists (select 1 from public.precio_vigente(:'prod', 'FCA', :'hoy')), 'logística no obtiene el precio vigente');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.precios_referencia') is not null, 'anon no lee precios');
reset role;

-- La cotización toma el piso vigente de su Incoterm al emitirse.
set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 30, "incoterm": "CPT", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 420, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', :'cli', :'prod', :'dst', :'hoy'::date + 40)::jsonb, '[]') as c1 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'pendiente_aprobacion', 'CPT 420 bajo el piso CPT 430: espera a gerencia');
select pg_temp.verificar((select precio_piso from public.cotizaciones where id = :'c1') = 430, 'guarda el piso del Incoterm CPT');
select public.guardar_cotizacion(null, format('{"cliente_id": "%s", "producto_id": "%s", "toneladas": 30, "incoterm": "FCA", "lugar_id": "%s", "despacho_hasta": "%s", "precio_base": 420, "terminos_pago": "anticipado", "medio_pago": "transferencia"}', :'cli', :'prod', :'dst', :'hoy'::date + 40)::jsonb, '[]') as c2 \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c2') = 'enviada', 'FCA 420 sobre el piso FCA 380: se emite');
reset role;

delete from public.cotizacion_descuentos;
delete from public.cotizaciones;
delete from public.proforma_numeros;
delete from public.precios_referencia;
