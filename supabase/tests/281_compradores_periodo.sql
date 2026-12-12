-- Compradores: el periodo son semanas completas hasta la última lectura de la SUNAT y la tendencia queda dentro
-- del periodo (caso Nutrisumaq: 58 t el 8-oct + 29 t el 3-nov se veían como 29 t con tendencia contra 87 t).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm281@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

delete from public.mercado_items;
delete from public.mercado_importaciones;
set role service_role;
select public.mercado_guardar_importaciones('ma281.zip', jsonb_build_array(
  -- Grano: dos compras, la primera en la primera semana leída.
  jsonb_build_object('aduana', '262', 'anio', '27', 'numero', '810001', 'serie', 1, 'fecha_numeracion', '2027-01-07',
    'importador_ruc', '20615007472', 'importador', 'NUTRI SAC', 'pais_origen', 'BO', 'subpartida', '1201900000',
    'desc_comercial', 'GRANO DE SOYA', 'fob_usd', 34046, 'cif_usd', 34800, 'peso_neto_kg', 58000),
  jsonb_build_object('aduana', '262', 'anio', '27', 'numero', '810002', 'serie', 1, 'fecha_numeracion', '2027-02-02',
    'importador_ruc', '20615007472', 'importador', 'NUTRI SAC', 'pais_origen', 'BO', 'subpartida', '1201900000',
    'desc_comercial', 'GRANO DE SOYA', 'fob_usd', 17023, 'cif_usd', 17400, 'peso_neto_kg', 29000),
  -- Harina: la última lectura de la SUNAT es del sábado 6-mar.
  jsonb_build_object('aduana', '262', 'anio', '27', 'numero', '810003', 'serie', 1, 'fecha_numeracion', '2027-03-06',
    'importador_ruc', '20111111111', 'importador', 'OTRO SAC', 'pais_origen', 'BO', 'subpartida', '1208100000',
    'desc_comercial', 'HARINA DE SOYA', 'fob_usd', 14500, 'cif_usd', 14800, 'peso_neto_kg', 29000))) as n \gset
reset role;
select pg_temp.verificar(:n = 3, 'datos de prueba guardados');

select pg_temp.como(:'adm');
set role authenticated;
select public.mercado_compradores('1201900000', 'desaguadero') as l \gset
select public.mercado_comprador('20615007472', '1201900000') as f \gset
select public.mercado_compradores('1202420000', 'desaguadero') as v \gset
reset role;

select pg_temp.verificar((:'l'::jsonb ->> 'hasta') = '2027-03-06', 'el periodo llega a la última lectura de la SUNAT, no a la última compra de grano');
select pg_temp.verificar((:'l'::jsonb -> 'compradores' -> 0 ->> 'toneladas')::numeric = 87
                         and (:'l'::jsonb -> 'compradores' -> 0 ->> 'declaraciones')::int = 2,
                         'las 9 semanas por omisión incluyen la compra de la primera semana (87 t, 2 compras)');
select pg_temp.verificar((:'l'::jsonb -> 'compradores' -> 0 ->> 't_30')::numeric + (:'l'::jsonb -> 'compradores' -> 0 ->> 't_30_previos')::numeric
                         <= (:'l'::jsonb -> 'compradores' -> 0 ->> 'toneladas')::numeric, 'la tendencia no suma más que el total');
select pg_temp.verificar((:'f'::jsonb ->> 'toneladas')::numeric = 87, 'la ficha muestra las mismas 87 t');
select pg_temp.verificar((:'v'::jsonb ->> 'hay_datos')::boolean is false, 'un producto sin compras sigue diciendo que no hay datos');

delete from public.mercado_importaciones where archivo = 'ma281.zip';
