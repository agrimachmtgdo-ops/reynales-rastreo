-- O2 · Saldo con fecha de referencia: valores válidos, solo con saldo en días, heredado por la versión nueva.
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
insert into auth.users (email) values ('com309@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 309', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 309', 'Sacos de 50 kg') returning id as p1 \gset
select id as planta from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
select pg_temp.verificar((select count(*) from public.cotizaciones where saldo_desde is not null) = 0, 'las cotizaciones existentes quedan sin fecha de referencia');

\set datos '{"cliente_id": "%s", "incoterm": "CPT", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "%s", "anticipo_pct": 30, "saldo_dias": %s, "medio_pago": "transferencia", "validez_dias": 10, "contacto": "Juana"}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

set role authenticated;
select pg_temp.como(:'com');

-- 1 · Anticipo y saldo a 30 días: se guarda «desde la fecha del B/L o documento de transporte».
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20, 'anticipo_y_saldo', 30)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c1 \gset
select public.cotizacion_saldo_desde(:'c1', 'documento_transporte');
select pg_temp.verificar((select saldo_desde = 'documento_transporte' from public.cotizaciones where id = :'c1'), 'anticipo y saldo a 30 días: guarda la fecha de referencia');

-- 2 · Un valor que no está en la lista se rechaza con mensaje claro.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_saldo_desde(%L, %L)', :'c1', 'embarque')) like 'Elija desde cuándo corre el saldo%',
  'un valor fuera de la lista se rechaza');

-- 3 · Vacío se permite (el panel avisa antes de emitir) y la cotización se emite igual.
select public.cotizacion_saldo_desde(:'c1', '');
select pg_temp.verificar((select saldo_desde is null from public.cotizaciones where id = :'c1'), 'vacío se guarda como sin indicar');
select public.cotizacion_entrega(:'c1', jsonb_build_object('lugar_carga_id', :'planta'));
select public.cotizacion_saldo_desde(:'c1', 'factura');
select pg_temp.verificar(public.emitir_cotizacion(:'c1') = 'enviada', 'se emite con la fecha de referencia');

-- 4 · Emitida: no se cambia. Versión nueva: la hereda.
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion_saldo_desde(%L, %L)', :'c1', 'llegada_destino')) like 'Solo un borrador se cambia%',
  'emitida: no se cambia');
select public.nueva_version_cotizacion(:'c1') as c1v2 \gset
select pg_temp.verificar((select saldo_desde = 'factura' from public.cotizaciones where id = :'c1v2'), 'la versión nueva hereda la fecha de referencia');

-- 5 · Saldo antes de cada embarque (0 días) o pago anticipado: no hay días que contar, queda vacío.
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20, 'anticipo_y_saldo', 0)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c2 \gset
select public.cotizacion_saldo_desde(:'c2', 'factura');
select pg_temp.verificar((select saldo_desde is null from public.cotizaciones where id = :'c2'), 'saldo antes de cada embarque: queda vacío');
select public.guardar_cotizacion(null, format(:'datos', :'cli', :'pe', :'hoy', :'hoy'::date + 20, 'credito', 45)::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as c3 \gset
select public.cotizacion_saldo_desde(:'c3', 'llegada_destino');
select pg_temp.verificar((select saldo_desde = 'llegada_destino' from public.cotizaciones where id = :'c3'), 'crédito a 45 días: guarda la fecha de referencia');

-- 6 · anon no la usa.
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.cotizacion_saldo_desde(uuid,text)', 'execute'), 'anon no la usa');

-- Limpieza para la ida y vuelta de la reversión.
delete from public.cotizaciones where cliente_id = :'cli';
