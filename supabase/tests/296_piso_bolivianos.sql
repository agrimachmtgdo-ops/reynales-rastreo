-- C1 · Precio piso también en bolivianos: el neto en Bs se pasa a USD con el tipo de cambio de la cotización.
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
-- Tipo de cambio de hoy: 7,00 Bs por USD (cuentas redondas). Se guarda el que hubiera para restaurarlo al final.
select coalesce((select bs_por_usd::text from public.tipos_cambio where fecha = :'hoy'), '') as tc_previo \gset
insert into public.tipos_cambio (fecha, bs_por_usd) values (:'hoy', 7) on conflict (fecha) do update set bs_por_usd = 7;
insert into auth.users (email) values ('adm296@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('com296@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}', nombre = 'Juana 296' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 296', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 296', 'Sacos de 50 kg') returning id as p1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset

\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "%s", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "credito", "saldo_dias": 30, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": %s, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'adm');
-- Piso USD 500 por tonelada (= Bs 3.500 a 7,00).
select public.fijar_precio_referencia(:'p1', 'CPT', :'pe'::uuid, 520, 500, :'hoy'::date, null, null) \gset

-- 1 · Comercial, Bs 3.430 (= USD 490) bajo el piso: queda esperando a gerencia, igual que en USD.
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'BOB', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 3430)::jsonb) as c_bajo \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c_bajo') = 'pendiente_aprobacion', 'Bs bajo el piso (comercial): espera a gerencia');
select pg_temp.verificar((select estado = 'pendiente_aprobacion' and numero is null from public.cotizaciones where id = :'c_bajo'),
  'Bs bajo el piso: no recibe número hasta que gerencia autoriza');
select pg_temp.verificar((select tipo_cambio = 7 from public.cotizaciones where id = :'c_bajo'),
  'Bs bajo el piso: guarda el tipo de cambio al pasar a pendiente (quien aprueba ve el detalle del piso)');

-- 2 · Administrador, Bs bajo el piso: pide motivo y el mensaje muestra Bs y, entre paréntesis, USD.
select pg_temp.como(:'adm');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'BOB', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 3430)::jsonb) as c_adm \gset
select pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_adm')) as msg \gset
select pg_temp.verificar(:'msg' like 'BAJO_PISO:%Harina 296 Bs 3%430%00 (USD 490%00), piso Bs 3%500%00 (USD 500%00)%motivo%',
  'Bs bajo el piso (administrador): pide motivo con neto y piso en Bs y en USD');
select pg_temp.verificar(public.emitir_cotizacion(:'c_adm', 'Cliente nuevo, volumen') = 'enviada', 'con motivo se emite');
select pg_temp.verificar((select estado = 'enviada' and tipo_cambio = 7 and autorizacion_origen = 'emision' from public.cotizaciones where id = :'c_adm'),
  'queda emitida con el tipo de cambio congelado y la autorización registrada');

-- 3 · Comercial, Bs 3.570 (= USD 510) sobre el piso: se emite directo y congela el tipo de cambio.
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'BOB', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 3570)::jsonb) as c_sobre \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c_sobre') = 'enviada', 'Bs sobre el piso: se emite');
select pg_temp.verificar((select tipo_cambio = 7 and numero is not null from public.cotizaciones where id = :'c_sobre'),
  'Bs: el tipo de cambio queda congelado en la cotización');

-- 4 · USD sigue igual: USD 490 bajo el piso de USD 500.
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'USD', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 490)::jsonb) as c_usd \gset
select pg_temp.verificar(public.emitir_cotizacion(:'c_usd') = 'pendiente_aprobacion', 'USD bajo el piso: igual que antes');

-- 5 · Sin tipo de cambio cargado: en Bs no se emite; en USD sí (como antes).
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'BOB', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 3570)::jsonb) as c_sintc \gset
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', 'USD', :'hoy', :'hoy'::date + 20)::jsonb, '[]',
  format(:'lineas', :'p1', 510)::jsonb) as c_usd_sintc \gset
reset role;
begin;
create temp table tc_respaldo as select * from public.tipos_cambio;
alter table public.tipos_cambio disable trigger user;
delete from public.tipos_cambio;
set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.emitir_cotizacion(%L)', :'c_sintc')) like 'SIN_TC:%tipo de cambio%',
  'Bs sin tipo de cambio: no se emite y lo explica');
select pg_temp.verificar((select estado = 'borrador' from public.cotizaciones where id = :'c_sintc'), 'sigue en borrador');
select pg_temp.verificar(public.emitir_cotizacion(:'c_usd_sintc') = 'enviada', 'USD sin tipo de cambio: se emite como antes');
rollback;

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cotizaciones where cliente_id = :'cli';
delete from public.precios_referencia where producto_id = :'p1';
-- Se restaura el tipo de cambio de hoy que había antes de la prueba (o se quita si no había).
delete from public.tipos_cambio where fecha = :'hoy' and :'tc_previo' = '';
update public.tipos_cambio set bs_por_usd = nullif(:'tc_previo', '')::numeric where fecha = :'hoy' and :'tc_previo' <> '';
