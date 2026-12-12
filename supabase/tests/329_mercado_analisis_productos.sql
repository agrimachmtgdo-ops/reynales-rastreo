-- C0 parte B: el análisis de la IA cubre todos los productos (resumen por producto en todas las aduanas,
-- nuestras ventas aparte, parte de soya intacta, costo estimado, análisis revisado y límite de comparaciones).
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

insert into auth.users (email) values ('com329@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm329@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';

-- Productos del análisis: la marca nueva en_analisis_productos; en_analisis (parte de soya) no cambia.
select pg_temp.verificar((select count(*) from public.mercado_subpartidas where en_analisis_productos) = 7,
  'siete productos con sección propia (soya: harina y grano; Monteagudo: maní, ajonjolí y tres porotos)');
select pg_temp.verificar((select bool_and(en_analisis_productos) and not bool_or(en_analisis) from public.mercado_subpartidas
  where subpartida in ('1202420000', '1207409000', '0713319000', '0713339100', '0713339900')),
  'maní, ajonjolí y porotos tienen sección propia pero no entran a la parte de soya (en_analisis)');
select pg_temp.verificar((select array_agg(subpartida order by subpartida) from public.mercado_subpartidas where en_analisis)
  = '{1201900000,1208100000}', 'la parte de soya sigue solo con harina y grano');
select pg_temp.verificar((select not bool_or(en_analisis_productos) from public.mercado_subpartidas
  where subpartida in ('2304000000', '1507100000', '1507909000', '1207999900')), 'torta, aceites y chía siguen fuera');
select pg_temp.verificar(not exists (select 1 from public.mercado_subpartidas
  where subpartida in ('2305000000', '2008110000', '1202410000', '1515500000') or subpartida like '1905%'),
  'las subpartidas sin confirmar no se agregan');

-- Marca propia (mismo criterio que mercado_resumen) y un cliente registrado.
insert into public.configuracion (clave, valor) values ('mercado_marcas_propias', '["REYNALES"]')
on conflict (clave) do update set valor = excluded.valor;
insert into public.clientes (razon_social, pais, nit_ruc, comercial_id) values ('Beta 329', 'PE', '20-222222222', :'com') returning id as cli \gset

-- Maní en varias aduanas y orígenes (fechas lejanas para no mezclarse con otras pruebas).
insert into public.mercado_importaciones (aduana, anio, numero, serie, fecha_numeracion, importador_ruc, importador, pais_origen,
  subpartida, fob_usd, flete_usd, seguro_usd, peso_neto_kg, archivo) values
  ('262', '2033', '329001', 1, '2033-06-09', '20111', 'ALFA SAC', 'BO', '1202420000', 24000, 500, 100, 20000, 'p329'),
  ('262', '2033', '329002', 1, '2033-06-02', '20222222222', 'BETA SAC', 'BO', '1202420000', 13000, 200, 50, 10000, 'p329'),
  ('118', '2033', '329003', 1, '2033-06-05', '20111', 'Alfa S.A.C.', 'AR', '1202420000', 33000, 1800, 200, 30000, 'p329'),
  ('118', '2033', '329004', 1, '2033-06-06', '20333', 'GAMA', 'CN', '1202420000', 100, 0, 0, 5000, 'p329'),
  ('262', '2033', '329005', 1, '2033-05-01', '20111', 'ALFA SAC', 'BO', '1202420000', 11000, 0, 0, 10000, 'p329'),
  ('172', '2033', '329006', 1, '2033-06-08', '20444', 'DELTA', 'PE', '1207409000', 15000, 0, 0, 10000, 'p329'),
  -- Nuestra propia venta (marca REYNALES en el ítem).
  ('262', '2033', '329007', 1, '2033-06-08', '20555', 'EPSILON SAC', 'BO', '1202420000', 12000, 0, 0, 10000, 'p329');
insert into public.mercado_items (aduana, anio, numero, sec_proveedor, sec_factura, item, fecha_numeracion, subpartida, fob_item_usd,
  marca, cantidad, unidad, pais_origen, incoterm, lugar_entrega, archivo) values
  ('262', '2033', '329007', 1, 1, '1', '2033-06-08', '1202420000', 12000, 'Reynales', 10000, 'KG', 'BO', 'FCA', 'MONTEAGUDO', 'p329'),
  ('262', '2033', '329001', 1, 1, '1', '2033-06-09', '1202420000', 24000, 'OTRA', 20000, 'KG', 'BO', 'FCA', 'SANTA CRUZ', 'p329');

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
select public.mercado_resumen_productos(4, '2033-06-05') as r5 \gset
-- La parte de soya de Desaguadero (lo que la IA usa: p_todas = false) no recibe los productos nuevos.
select public.mercado_resumen(8) as soya \gset
select public.mercado_resumen(8, true) as todas \gset
select public.mercado_resumen(8, false, '2033-06-05') as soya5 \gset
reset role;

select pg_temp.verificar((:'soya'::jsonb ->> 'hasta') = '2033-06-09', 'la parte de soya lee la aduana 262 hasta el último dato');
select pg_temp.verificar((select array_agg(x ->> 'subpartida' order by x ->> 'subpartida') from jsonb_array_elements(:'soya'::jsonb -> 'subpartidas') x)
  = '{1201900000,1208100000}', 'la parte de soya solo lista harina y grano de soya');
select pg_temp.verificar(not exists (
    select 1 from jsonb_each(:'soya'::jsonb) k, jsonb_array_elements(case when jsonb_typeof(k.value) = 'array' then k.value else '[]' end) x
     where jsonb_typeof(x) = 'object' and x ? 'subpartida' and x ->> 'subpartida' not in ('1208100000', '1201900000')),
  'estadísticas, semanas, marcas, importadores, tendencia, comparación, lecturas y confianza: solo soya');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'todas'::jsonb -> 'estadisticas') x where x ->> 'subpartida' = '1202420000'),
  'control: con p_todas = true el maní de la aduana 262 sí aparece (la prueba anterior no es vacía)');
select pg_temp.verificar((:'soya5'::jsonb ->> 'hasta') = '2033-06-02' and (:'soya5'::jsonb #>> '{parametros,hasta_pedido}') = '2033-06-05',
  'con p_hasta la parte de soya termina en el último dato hasta esa fecha');

select pg_temp.verificar((:'r'::jsonb ->> 'hay_datos')::boolean and (:'r'::jsonb ->> 'hasta') = '2033-06-09', 'comercial ve el resumen hasta el último dato');
select pg_temp.verificar(jsonb_array_length(:'r'::jsonb -> 'productos') = 7, 'una sección por producto del análisis');
select pg_temp.verificar((:'r5'::jsonb ->> 'hasta') = '2033-06-05', 'con p_hasta la ventana por producto termina en esa fecha');
select pg_temp.verificar((select (p #>> '{actual,toneladas}')::numeric = 40 from jsonb_array_elements(:'r5'::jsonb -> 'productos') p
  where p ->> 'subpartida' = '1202420000'), 'con p_hasta no entra lo posterior (40 t de maní hasta el 5 de junio)');

create temp table mani as select p as j from jsonb_array_elements(:'r'::jsonb -> 'productos') p where p ->> 'subpartida' = '1202420000';
grant select on mani to authenticated, service_role;
select pg_temp.verificar((select j ->> 'producto' = 'Maní' and j ->> 'planta' = 'Monteagudo' from mani), 'maní es de Monteagudo');
select pg_temp.verificar((select (j #>> '{actual,toneladas}')::numeric = 75 and (j #>> '{actual,declaraciones}')::int = 5 from mani),
  'volumen importado por el Perú: 75 t en 5 declaraciones de todas las aduanas (con nuestra venta)');
select pg_temp.verificar((select (j #>> '{actual,fob_t}')::numeric = 1171 and (j #>> '{actual,cif_t}')::numeric = 1212 from mani),
  'precio implícito FOB 1.171 y CIF 1.212 USD/t, sin la serie dudosa');
select pg_temp.verificar((select (j #>> '{actual,series_dudosas}')::int = 1 from mani), 'la serie con precio increíble se cuenta aparte');
select pg_temp.verificar((select (j #>> '{nuestras,toneladas}')::numeric = 10 and (j #>> '{nuestras,fob_t}')::numeric = 1200 from mani),
  'nuestras ventas se separan: 10 t a 1.200 USD/t');
select pg_temp.verificar((select (j #>> '{sin_nuestras,toneladas}')::numeric = 65 and (j #>> '{sin_nuestras,fob_t}')::numeric = 1167
    and (j #>> '{sin_nuestras,cif_t}')::numeric = 1214 from mani), 'el mercado sin nuestras ventas: 65 t, FOB 1.167, CIF 1.214');
select pg_temp.verificar((select (j #>> '{anterior,toneladas}')::numeric = 10 and (j #>> '{anterior,fob_t}')::numeric = 1100 from mani),
  'las semanas anteriores para comparar');
select pg_temp.verificar((select (j #>> '{bolivia,aparece}')::boolean and (j #>> '{bolivia,toneladas}')::numeric = 40
    and (j #>> '{bolivia,toneladas_nuestras}')::numeric = 10 and (j #>> '{bolivia,importadores}')::int = 3 from mani),
  'Bolivia con nuestras ventas: 40 t (10 nuestras), 3 importadores');
select pg_temp.verificar((select (j #>> '{bolivia_sin_nuestras,aparece}')::boolean and (j #>> '{bolivia_sin_nuestras,toneladas}')::numeric = 30
    and (j #>> '{bolivia_sin_nuestras,participacion_pct}')::numeric = 40.0 and (j #>> '{bolivia_sin_nuestras,fob_t}')::numeric = 1233
    and (j #>> '{bolivia_sin_nuestras,importadores}')::int = 2 from mani),
  'Bolivia sin nuestras ventas: 30 t, 40 % del total, 1.233 USD/t FOB, 2 importadores');
select pg_temp.verificar((select j #>> '{importadores,0,nombre}' in ('ALFA SAC', 'Alfa S.A.C.') and (j #>> '{importadores,0,toneladas}')::numeric = 50
    and (j #> '{importadores,0,origenes}') @> '["AR","BO"]' and not (j #>> '{importadores,0,es_cliente}')::boolean from mani),
  'el importador se agrupa por RUC: ALFA con 50 t de Argentina y Bolivia, no es cliente');
select pg_temp.verificar((select bool_and((i ->> 'es_cliente')::boolean) from mani, jsonb_array_elements(j -> 'importadores') i
    where i ->> 'nombre' in ('EPSILON SAC', 'BETA SAC')),
  'cliente: el que nos compró (EPSILON) y el registrado en clientes por RUC (BETA)');
select pg_temp.verificar((select (i ->> 'toneladas_nuestras')::numeric = 10 and i -> 'fob_t' = 'null'::jsonb
    from mani, jsonb_array_elements(j -> 'importadores') i where i ->> 'nombre' = 'EPSILON SAC'),
  'el precio del importador no cuenta nuestras ventas');
select pg_temp.verificar((select jsonb_array_length(j -> 'paises_origen') = 3 and j #>> '{paises_origen,0,pais}' = 'BO'
    and (j #>> '{paises_origen,0,fob_t}')::numeric = 1233 and j #>> '{paises_origen,2,pais}' = 'CN' from mani),
  'países de origen ordenados por toneladas; el precio de Bolivia sin nuestras ventas');
select pg_temp.verificar((select j #>> '{punto_comparacion,aduana}' = '262' and j #>> '{punto_comparacion,nombre}' = 'Desaguadero'
    and (j #>> '{punto_comparacion,fob_t}')::numeric = 1233 and j #>> '{punto_comparacion,motivo}' like '%sin contar nuestras ventas%' from mani),
  'punto de comparación: la aduana por donde entra lo boliviano, con precio sin nuestras ventas');
select pg_temp.verificar((select jsonb_array_length(j -> 'aduanas') = 2 and j #>> '{aduanas,0,codigo}' = '262'
    and (j #>> '{aduanas,0,toneladas_nuestras}')::numeric = 10 from mani),
  'aduanas ordenadas por toneladas, con nuestras toneladas aparte');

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
  'productos', '[{"subpartida":"1202420000","texto":"Maní"}]'::jsonb, 'costo_usd', 0.1234, 'costo_completo', true,
  'costo_detalle', '{"completo":true}'::jsonb, 'tokens_entrada', 1000, 'tokens_salida', 200)) as v3 \gset
select gen_random_uuid() as grupo \gset
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-09', 'version', 3, 'prueba', true,
  'modelo', 'modelo-actual', 'prueba_grupo', :'grupo', 'costo_usd', 0.12, 'costo_completo', true)) as p1 \gset
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-09', 'version', 3, 'prueba', true,
  'modelo', 'modelo-alternativo', 'prueba_grupo', :'grupo', 'costo_usd', null, 'costo_completo', false)) as p2 \gset
reset role;
select pg_temp.verificar((select estado = 'borrador' and version = 3 and productos @> '[{"subpartida":"1202420000"}]' and costo_usd = 0.1234
    and costo_completo and costo_detalle ->> 'completo' = 'true' from public.mercado_analisis where id = :'v3'), 'guarda secciones por producto y costo');
select pg_temp.verificar((select count(*) from public.mercado_analisis where prueba_grupo = :'grupo' and estado = 'prueba') = 2,
  'la comparación de modelos guarda los dos resultados con el mismo grupo');
select pg_temp.verificar((select costo_usd is null and costo_completo = false from public.mercado_analisis where id = :'p2'),
  'con un modelo sin precio el costo queda vacío y marcado incompleto');
select pg_temp.verificar((select estado from public.mercado_analisis where id = :'v3') = 'borrador', 'las pruebas no reemplazan al vigente');
select pg_temp.verificar(pg_temp.error_de($$select public.mercado_guardar_analisis('{"semana_hasta":"2033-06-09","costo_usd":-1}')$$) is not null,
  'un costo negativo se rechaza');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de($$set role authenticated; select public.mercado_guardar_analisis('{"semana_hasta":"2033-06-09"}')$$) is not null,
  'comercial no puede guardar análisis');
reset role;

-- Un análisis revisado no se pisa, tampoco con una versión mayor.
select set_config('request.jwt.claims', '{"role":"service_role"}', false) \g /dev/null
set role service_role;
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-16', 'version', 2, 'modelo', 'modelo-actual',
  'resumen', 'Análisis de la versión 2 que una persona revisó.', 'tendencia', 'estable', 'confianza', 'media')) as rev2 \gset
reset role;
update public.mercado_analisis set estado = 'revisado', revisado_en = now() where id = :'rev2';
set role service_role;
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-16', 'version', 3, 'modelo', 'modelo-actual',
  'resumen', 'Análisis de la versión 3 que llegó después.', 'tendencia', 'sube', 'confianza', 'alta')) as rev3 \gset
reset role;
select pg_temp.verificar(:'rev3' = :'rev2', 'devuelve el análisis revisado');
select pg_temp.verificar((select estado = 'revisado' and version = 2 and resumen like '%versión 2%' from public.mercado_analisis where id = :'rev2')
    and (select count(*) from public.mercado_analisis where semana_hasta = '2033-06-16') = 1,
  'el revisado queda igual y no se marca reemplazado');
-- Un borrador de versión menor sí se reemplaza.
set role service_role;
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-23', 'version', 2, 'modelo', 'modelo-actual',
  'resumen', 'Borrador de la versión 2 sin revisar.', 'tendencia', 'estable', 'confianza', 'media')) as bor2 \gset
select public.mercado_guardar_analisis(jsonb_build_object('semana_hasta', '2033-06-23', 'version', 3, 'modelo', 'modelo-actual',
  'resumen', 'Borrador de la versión 3 que lo reemplaza.', 'tendencia', 'estable', 'confianza', 'media')) as bor3 \gset
reset role;
select pg_temp.verificar((select estado from public.mercado_analisis where id = :'bor2') = 'reemplazado'
    and (select estado = 'borrador' and version = 3 from public.mercado_analisis where id = :'bor3'),
  'un borrador sin revisar de una versión menor se marca reemplazado');

-- Límite diario de comparaciones de modelos.
set role service_role;
select public.mercado_reservar_comparacion('modelo-a', 'servicio', 2) as c1 \gset
select public.mercado_reservar_comparacion('modelo-a', 'servicio', 2) as c2 \gset
select public.mercado_reservar_comparacion('modelo-a', 'servicio', 2) is null as c3 \gset
reset role;
select pg_temp.verificar(:'c1' <> :'c2' and :'c3'::boolean, 'el límite diario de comparaciones se respeta (2 y la tercera no)');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de($$set role authenticated; select public.mercado_reservar_comparacion('x', 'y', 5)$$) is not null,
  'solo la clave de servicio reserva comparaciones');
reset role;

-- Limpieza.
reset role;
delete from public.mercado_analisis where semana_hasta in ('2033-06-09', '2033-06-16', '2033-06-23');
delete from public.mercado_comparaciones_modelos where id in (:'c1', :'c2');
delete from public.mercado_importaciones where archivo = 'p329';
delete from public.mercado_items where archivo = 'p329';
delete from public.clientes where id = :'cli';
delete from public.usuarios where id in (:'com', :'alm');
delete from auth.users where id in (:'com', :'alm');
select set_config('request.jwt.claims', '', false) \g /dev/null
