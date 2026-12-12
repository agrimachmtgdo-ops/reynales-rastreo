-- Más productos vigilados en la SUNAT: partidas nuevas, filtro «CHIA», marca «S/M», rango de precio por producto,
-- la IA sigue viendo solo harina y grano.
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

insert into auth.users (email) values ('adm278@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

-- 1. Catálogo.
select pg_temp.verificar((select count(*) from public.mercado_subpartidas
                           where subpartida in ('2304000000','1507100000','1507909000','1202420000','1207409000','1207999900',
                                                '0713319000','0713339100','0713339900')) = 9, 'las 9 partidas nuevas están vigiladas');
select pg_temp.verificar((select array_agg(subpartida order by subpartida) from public.mercado_subpartidas where en_analisis)
                         = array['1201900000','1208100000'], 'la IA sigue solo con harina y grano');
select pg_temp.verificar(public.mercado_precio_valido('1207999900', 2000) and not public.mercado_precio_valido('1208100000', 2000)
                         and public.mercado_precio_valido('1208100000', 500), 'rango de precio por producto');
select pg_temp.verificar(public.mercado_marca_limpia('S/M') is null and public.mercado_marca_limpia(' s/marca ') is null
                         and public.mercado_marca_limpia('SIN MARCA') is null and public.mercado_marca_limpia('CAICO') = 'CAICO',
                         'S/M y parecidos son sin marca');

-- 2. Guardado: en la partida de chía solo entra lo que dice CHIA.
delete from public.mercado_items;
delete from public.mercado_importaciones;
set role service_role;
select public.mercado_guardar_importaciones('ma278.zip', jsonb_build_array(
  jsonb_build_object('aduana', '118', 'anio', '27', 'numero', '780001', 'serie', 1, 'fecha_numeracion', '2027-02-20',
    'importador_ruc', '20777777777', 'importador', 'CHIA PERU SAC', 'pais_origen', 'PY', 'subpartida', '1207999900',
    'desc_comercial', 'CHIA NEGRA, S/M, S/M', 'fob_usd', 52000, 'peso_neto_kg', 26000),
  jsonb_build_object('aduana', '235', 'anio', '27', 'numero', '780002', 'serie', 1, 'fecha_numeracion', '2027-02-20',
    'importador_ruc', '20888888888', 'importador', 'PALMAS SAC', 'pais_origen', 'CO', 'subpartida', '1207999900',
    'desc_comercial', 'SEMILLA GERMINADA, CIRAD', 'fob_usd', 77000, 'peso_neto_kg', 200),
  jsonb_build_object('aduana', '262', 'anio', '27', 'numero', '780003', 'serie', 1, 'fecha_numeracion', '2027-02-20',
    'importador_ruc', '20999999999', 'importador', 'MANI SAC', 'pais_origen', 'BO', 'subpartida', '1202420000',
    'desc_comercial', 'MANI, GRANO SIN CASCARA', 'fob_usd', 23000, 'peso_neto_kg', 25000))) as n \gset
select public.mercado_guardar_items('mb278.zip', jsonb_build_array(
  jsonb_build_object('aduana', '118', 'anio', '27', 'numero', '780001', 'sec_proveedor', 1, 'sec_factura', 1, 'item', '1',
    'fecha_numeracion', '2027-02-20', 'subpartida', '1207999900', 'nombre_comercial', 'GRANO', 'marca', 'S/M',
    'cantidad', 26000, 'unidad', 'KG', 'fob_item_usd', 52000),
  jsonb_build_object('aduana', '235', 'anio', '27', 'numero', '780002', 'sec_proveedor', 1, 'sec_factura', 1, 'item', '1',
    'fecha_numeracion', '2027-02-20', 'subpartida', '1207999900', 'nombre_comercial', 'SEMILLA GERMINADA', 'marca', 'CIRAD',
    'cantidad', 200, 'unidad', 'KG', 'fob_item_usd', 77000),
  jsonb_build_object('aduana', '262', 'anio', '27', 'numero', '780003', 'sec_proveedor', 1, 'sec_factura', 1, 'item', '1',
    'fecha_numeracion', '2027-02-20', 'subpartida', '1202420000', 'nombre_comercial', 'MANI', 'marca', 'S/MARCA',
    'cantidad', 25, 'unidad', 'TM', 'fob_item_usd', 23000))) as ni \gset
reset role;
select pg_temp.verificar(:n = 2, 'se guardan la chía y el maní, no la otra semilla de la partida');
select pg_temp.verificar(not exists (select 1 from public.mercado_importaciones where numero = '780002'), 'la semilla germinada no se guarda');
select pg_temp.verificar(:ni = 2 and not exists (select 1 from public.mercado_items where numero = '780002'),
                         'los ítems siguen a su declaración (chía sin la palabra en el ítem sí entra)');
select pg_temp.verificar((select count(*) from public.mercado_items where numero in ('780001','780003') and marca is null) = 2,
                         'las marcas S/M se guardan como sin marca');

-- 3. Mercado: la IA (sin p_todas) solo ve harina y grano; las pantallas ven todo.
select pg_temp.como(:'adm');
set role authenticated;
select public.mercado_resumen(8) as r1 \gset
select public.mercado_resumen(8, true) as r2 \gset
select public.mercado_compradores('1207999900', 'todas', 8) as l \gset
select public.mercado_compradores('1202420000', 'desaguadero', 8) as m \gset
reset role;
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'r1'::jsonb -> 'subpartidas') x
                                      where x ->> 'subpartida' not in ('1208100000','1201900000')), 'la IA solo recibe harina y grano');
select pg_temp.verificar(jsonb_array_length(:'r2'::jsonb -> 'subpartidas') >= 11, 'las pantallas ven todos los productos');
select pg_temp.verificar((:'l'::jsonb -> 'resumen' ->> 'compradores')::int = 1
                         and (:'l'::jsonb -> 'compradores' -> 0 ->> 'fob_t')::numeric = 2000, 'chía: un comprador con precio de 2.000 USD/t válido');
select pg_temp.verificar((:'m'::jsonb -> 'compradores' -> 0 ->> 'importador') = 'MANI SAC'
                         and (:'m'::jsonb -> 'compradores' -> 0 -> 'marcas' -> 0 ->> 'marca') = 'SIN MARCA', 'maní por Desaguadero, sin marca');

delete from public.mercado_items where archivo = 'mb278.zip';
delete from public.mercado_importaciones where archivo = 'ma278.zip';
