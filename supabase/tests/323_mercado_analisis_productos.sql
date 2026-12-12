-- C0 parte B: el análisis de la IA cubre todos los productos (resumen por producto en todas las aduanas,
-- costo estimado y grupo de prueba de modelos).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;

insert into auth.users (email) values ('com323@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm323@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

-- Productos del análisis.
select pg_temp.verificar((select count(*) from public.mercado_subpartidas where en_analisis) = 7,
  'siete productos en el análisis (soya: harina y grano; Monteagudo: maní, ajonjolí y tres porotos)');
select pg_temp.verificar((select bool_and(en_analisis) from public.mercado_subpartidas
  where subpartida in ('1202420000', '1207409000', '0713319000', '0713339100', '0713339900')), 'maní, ajonjolí y porotos entran');
select pg_temp.verificar((select not bool_or(en_analisis) from public.mercado_subpartidas
  where subpartida in ('2304000000', '1507100000', '1507909000', '1207999900')), 'torta, aceites y chía siguen fuera');
select pg_temp.verificar(not exists (select 1 from public.mercado_subpartidas
  where subpartida in ('2305000000', '2008110000', '1202410000', '1515500000') or subpartida like '1905%'),
  'las subpartidas sin confirmar no se agregan');

-- Maní en varias aduanas y orígenes (fechas lejanas para no mezclarse con otras pruebas).
insert into public.mercado_importaciones (aduana, anio, numero, serie, fecha_numeracion, importador_ruc, importador, pais_origen,
  subpartida, fob_usd, flete_usd, seguro_usd, peso_neto_kg, archivo) values
  ('262', '2033', '323001', 1, '2033-06-09', '20111', 'ALFA SAC', 'BO', '1202420000', 24000, 500, 100, 20000, 'p323'),
  ('262', '2033', '323002', 1, '2033-06-02', '20222', 'BETA SAC', 'BO', '1202420000', 13000, 200, 50, 10000, 'p323'),
  ('118', '2033', '323003', 1, '2033-06-05', '20111', 'Alfa S.A.C.', 'AR', '1202420000', 33000, 1800, 200, 30000, 'p323'),
  ('118', '2033', '323004', 1, '2033-06-06', '20333', 'GAMA', 'CN', '1202420000', 100, 0, 0, 5000, 'p323'),
  ('262', '2033', '323005', 1, '2033-05-01', '20111', 'ALFA SAC', 'BO', '1202420000', 11000, 0, 0, 10000, 'p323'),
  ('172', '2033', '323006', 1, '2033-06-08', '20444', 'DELTA', 'PE', '1207409000', 15000, 0, 0, 10000, 'p323');

-- Permisos.
select pg_temp.verificar(pg_temp.error_de('set role anon; select public.mercado_resumen_productos(); reset role') is not null,
  'anon no puede pedir el resumen');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select public.mercado_resumen_productos() is null as nada \gset
reset role;
select pg_temp.verificar(:'nada'::boolean, 'almacén no ve el resumen por producto');

select pg_temp.como(:'com');
set role authenticated;
select public.mercado_resumen_productos(4) as r \gset
reset role;
select pg_temp.verificar((:'r'::jsonb ->> 'hay_datos')::boolean and (:'r'::jsonb ->> 'hasta') = '2033-06-09', 'comercial ve el resumen hasta el último dato');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'productos') = 7, 'una sección por producto del análisis');

create temp table mani as select p as j from jsonb_array_elements(:'r'::jsonb -> 'productos') p where p ->> 'subpartida' = '1202420000';
grant select on mani to authenticated, service_role;
select pg_temp.verificar((select j ->> 'producto' = 'Maní' and j ->> 'planta' = 'Monteagudo' from mani), 'maní es de Monteagudo');
select pg_temp.verificar((select (j #>> '{actual,toneladas}')::numeric = 65 and (j #>> '{actual,declaraciones}')::int = 4 from mani),
  'volumen: 65 t en 4 declaraciones de todas las aduanas');
select pg_temp.verificar((select (j #>> '{actual,fob_t}')::numeric = 1167 and (j #>> '{actual,cif_t}')::numeric = 1214 from mani),
  'precio implícito FOB 1.167 y CIF 1.214 USD/t, sin la serie dudosa');
select pg_temp.verificar((select (j #>> '{actual,series_dudosas}')::int = 1 from mani), 'la serie con precio increíble se cuenta aparte');
select pg_temp.verificar((select (j #>> '{anterior,toneladas}')::numeric = 10 and (j #>> '{anterior,fob_t}')::numeric = 1100 from mani),
  'las semanas anteriores para comparar');
select pg_temp.verificar((select (j #>> '{bolivia,aparece}')::boolean and (j #>> '{bolivia,toneladas}')::numeric = 30
    and (j #>> '{bolivia,participacion_pct}')::numeric = 46.2 and (j #>> '{bolivia,fob_t}')::numeric = 1233
    and (j #>> '{bolivia,importadores}')::int = 2 from mani), 'Bolivia aparece: 30 t, 46,2 %, 1.233 USD/t FOB, 2 importadores');
select pg_temp.verificar((select j #>> '{importadores,0,nombre}' in ('ALFA SAC', 'Alfa S.A.C.') and (j #>> '{importadores,0,toneladas}')::numeric = 50
    and (j #> '{importadores,0,origenes}') @> '["AR","BO"]' from mani), 'el importador se agrupa por RUC: ALFA con 50 t de Argentina y Bolivia');
select pg_temp.verificar((select jsonb_array_length(j -> 'paises_origen') = 3 and j #>> '{paises_origen,2,pais}' = 'CN' from mani),
  'países de origen ordenados por toneladas');
select pg_temp.verificar((select j #>> '{punto_comparacion,aduana}' = '262' and j #>> '{punto_comparacion,nombre}' = 'Desaguadero'
    and (j #>> '{punto_comparacion,fob_t}')::numeric = 1233 from mani),
  'punto de comparación: la aduana por donde entra lo boliviano (Desaguadero), sale de los datos');
select pg_temp.verificar((select jsonb_array_length(j -> 'aduanas') = 2 and j #>> '{aduanas,0,codigo}' = '118' from mani),
  'aduanas ordenadas por toneladas (Callao primero)');

create temp table ajonjoli as select p as j from jsonb_array_elements(:'r'::jsonb -> 'productos') p where p ->> 'subpartida' = '1207409000';
select pg_temp.verificar((select not (j #>> '{bolivia,aparece}')::boolean and j #>> '{punto_comparacion,aduana}' = '172'
    and j #>> '{punto_comparacion,motivo}' like 'Bolivia no aparece%' from ajonjoli),
  'sin Bolivia, el punto de comparación es la aduana con más toneladas (Tacna)');
select pg_temp.verificar((select (p #>> '{actual,toneladas}')::numeric = 0 and p -> 'punto_comparacion' = 'null'::jsonb
    from jsonb_array_elements(:'r'::jsonb -> 'productos') p where p ->> 'subpartida' = '0713339100'), 'un producto sin datos queda en cero');

-- Guardar el análisis con secciones por producto, costo y grupo de prueba (clave de servicio).
select set_config('request.jwt.claims', '{"role":"service_role"}', false) \g /dev/null
set role service_role;
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-09', 'version', 3, 'modelo', 'modelo-actual',
  'resumen', 'Resumen de prueba suficientemente largo.', 'tendencia', 'estable', 'confianza', 'media',
  'productos', '[{"subpartida":"1202420000","texto":"Maní"}]'::jsonb, 'costo_usd', 0.1234,
  'costo_detalle', '{"completo":true}'::jsonb, 'tokens_entrada', 1000, 'tokens_salida', 200)) as v3 \gset
select gen_random_uuid() as grupo \gset
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-09', 'version', 3, 'prueba', true,
  'modelo', 'modelo-actual', 'prueba_grupo', :'grupo', 'costo_usd', 0.12)) as p1 \gset
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-09', 'version', 3, 'prueba', true,
  'modelo', 'modelo-alternativo', 'prueba_grupo', :'grupo', 'costo_usd', null)) as p2 \gset
reset role;
select pg_temp.verificar((select estado = 'borrador' and version = 3 and productos @> '[{"subpartida":"1202420000"}]' and costo_usd = 0.1234
    and costo_detalle ->> 'completo' = 'true' from public.mercado_analisis where id = :'v3'), 'guarda secciones por producto y costo');
select pg_temp.verificar((select count(*) from public.mercado_analisis where prueba_grupo = :'grupo' and estado = 'prueba') = 2,
  'la comparación de modelos guarda los dos resultados con el mismo grupo');
select pg_temp.verificar((select costo_usd is null from public.mercado_analisis where id = :'p2'), 'sin precio conocido el costo queda vacío');
select pg_temp.verificar((select estado from public.mercado_analisis where id = :'v3') = 'borrador', 'las pruebas no reemplazan al vigente');
select pg_temp.verificar(pg_temp.error_de($$select public.mercado_guardar_analisis('{"semana_hasta":"2033-06-09","costo_usd":-1}')$$) is not null,
  'un costo negativo se rechaza');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de($$set role authenticated; select public.mercado_guardar_analisis('{"semana_hasta":"2033-06-09"}')$$) is not null,
  'comercial no puede guardar análisis');
reset role;

-- Limpieza.
reset role;
delete from public.mercado_analisis where semana_hasta = '2033-06-09';
delete from public.mercado_importaciones where archivo = 'p323';
delete from public.usuarios where id in (:'com', :'alm');
delete from auth.users where id in (:'com', :'alm');
select set_config('request.jwt.claims', '', false) \g /dev/null
