-- I3 · En CIF y CIP el seguro queda «por cuenta del vendedor»; en las demás reglas se respeta lo elegido.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon;

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('com306@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 306', 'PE', :'com') returning id as cli \gset
insert into public.productos (nombre, presentacion) values ('Harina 306', 'Sacos de 50 kg') returning id as p1 \gset
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
\set datos '{"cliente_id": "%s", "incoterm": "%s", "lugar_id": "%s", "moneda": "USD", "despacho_desde": "%s", "despacho_hasta": "%s", "terminos_pago": "anticipado", "medio_pago": "transferencia", "seguro": "%s", "validez_dias": 10}'
\set lineas '[{"producto_id": "%s", "toneladas": 29, "tolerancia_pct": 5, "precio_base": 500, "descuentos": []}]'

-- Una cotización emitida antes de I3 con CIF y seguro del comprador no cambia.
select id as vieja from public.cotizaciones where estado <> 'borrador' limit 1 \gset
select incoterm as inc_vieja, seguro as seg_vieja from public.cotizaciones where id = :'vieja' \gset
update public.cotizaciones set incoterm = 'CIF', seguro = 'comprador' where id = :'vieja';
select pg_temp.verificar((select seguro = 'comprador' from public.cotizaciones where id = :'vieja'), 'una cotización emitida no cambia');

set role authenticated;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CIP', :'pe', :'hoy', :'hoy'::date + 20, 'comprador')::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as cip \gset
select pg_temp.verificar((select seguro = 'vendedor' from public.cotizaciones where id = :'cip'), 'CIP: el seguro queda por cuenta del vendedor');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CIF', :'pe', :'hoy', :'hoy'::date + 20, 'no_aplica')::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as cif \gset
select pg_temp.verificar((select seguro = 'vendedor' from public.cotizaciones where id = :'cif'), 'CIF: el seguro queda por cuenta del vendedor');
select public.guardar_cotizacion(:'cif', format(:'datos', :'cli', 'CFR', :'pe', :'hoy', :'hoy'::date + 20, 'comprador')::jsonb, '[]', format(:'lineas', :'p1')::jsonb) \g /dev/null
select pg_temp.verificar((select seguro = 'comprador' from public.cotizaciones where id = :'cif'), 'al pasar a CFR se respeta «por cuenta del comprador»');
select public.guardar_cotizacion(null, format(:'datos', :'cli', 'CPT', :'pe', :'hoy', :'hoy'::date + 20, 'vendedor')::jsonb, '[]', format(:'lineas', :'p1')::jsonb) as cpt \gset
select pg_temp.verificar((select seguro = 'vendedor' from public.cotizaciones where id = :'cpt'), 'CPT: se respeta lo elegido');
reset role;

delete from public.cotizaciones where cliente_id = :'cli';
update public.cotizaciones set incoterm = :'inc_vieja', seguro = :'seg_vieja' where id = :'vieja';
