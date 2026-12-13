-- Etapa 1 · PR 1: equivalencias de marcas y participación por exportador (20271012000100).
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
-- Una serie de declaración y su ítem (ítem = serie), como la función de lectura de la SUNAT.
create function pg_temp.serie(p_numero text, p_serie integer, p_fecha date, p_ruc text, p_nombre text, p_t numeric,
                              p_fob_t numeric, p_marca text, p_inc text default 'FCA', p_lugar text default 'SANTA CRUZ',
                              p_cantidad numeric default null)
returns void language sql as $$
  select public.mercado_guardar_importaciones('ma440.zip', jsonb_build_array(jsonb_build_object(
    'aduana', '262', 'anio', '26', 'numero', p_numero, 'serie', p_serie, 'fecha_numeracion', p_fecha,
    'importador_ruc', p_ruc, 'importador', p_nombre, 'pais_origen', 'BO', 'subpartida', '1208100000',
    'fob_usd', p_t * p_fob_t, 'flete_usd', p_t * 5, 'seguro_usd', p_t * 2, 'peso_neto_kg', p_t * 1000)));
  select public.mercado_guardar_items('mb440.zip', jsonb_build_array(jsonb_build_object(
    'aduana', '262', 'anio', '26', 'numero', p_numero, 'sec_proveedor', 1, 'sec_factura', 1, 'item', p_serie::text,
    'fecha_numeracion', p_fecha, 'subpartida', '1208100000', 'marca', p_marca, 'pais_origen', 'BO',
    'cantidad', coalesce(p_cantidad, p_t), 'unidad', 'TM', 'fob_item_usd', p_t * p_fob_t, 'incoterm', p_inc, 'lugar_entrega', p_lugar)));
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;
grant execute on function pg_temp.serie(text, integer, date, text, text, numeric, numeric, text, text, text, numeric) to service_role;

insert into auth.users (email) values ('adm440@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger440@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com440@reynales.test') returning id as com \gset
insert into auth.users (email) values ('log440@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.configuracion (clave, valor) values ('mercado_marcas_propias', '["REYNALES"]')
on conflict (clave) do update set valor = excluded.valor;

delete from public.mercado_items;
delete from public.mercado_importaciones;

-- Carga inicial: 29 filas, 9 confirmadas (exportador definido) y 20 por confirmar.
select pg_temp.verificar((select count(*) from public.mercado_marcas) = 29
                         and (select count(*) from public.mercado_marcas where confirmada) = 9
                         and not exists (select 1 from public.mercado_marcas where tipo = 'por_confirmar' and confirmada)
                         and (select tipo from public.mercado_marcas where marca_norm = 'REYNALES') = 'propia',
                         'carga inicial: confirmadas las de exportador definido, el resto por confirmar');

set role service_role;
-- Noviembre: CAINSA escrita de tres formas, en tres declaraciones.
select pg_temp.serie('440001', 1, '2026-11-03', '20111111440', 'MOLINO UNO SAC', 29, 480, 'CAINSA SRL');
select pg_temp.serie('440002', 1, '2026-11-05', '20111111440', 'MOLINO UNO SAC', 29, 482, 'CAINSA  SRL');
select pg_temp.serie('440003', 1, '2026-11-10', '20222222440', 'MOLINO DOS SAC', 29, 484, 'CAINSA');
-- Una declaración de dos series (Gran Alimento 30 t + Reynales 28 t). La cantidad del ítem de Reynales está mal
-- (850 en vez de 28, como el caso Puratos): la participación usa el peso neto de la serie.
select pg_temp.serie('440004', 1, '2026-11-12', '20111111440', 'MOLINO UNO SAC', 30, 500, 'GRAN ALIMENTO');
select pg_temp.serie('440004', 2, '2026-11-12', '20111111440', 'MOLINO UNO SAC', 28, 483, 'REYNALES', 'FCA', 'SANTA CRUZ', 850);
-- R Trading entregada CPT en Lima: cuenta en toneladas, no en el FOB de frontera.
select pg_temp.serie('440005', 1, '2026-11-15', '20333333440', 'R. TRADING S.A.', 40, 410, 'R.TRADING', 'CPT', 'LIMA');
-- Reynales CPT Desaguadero: sí es comparable.
select pg_temp.serie('440006', 1, '2026-11-20', '20222222440', 'MOLINO DOS SAC', 29, 490, 'REYNALES', 'CPT', 'DESAGUADERO');
-- Marca nueva que no está en la tabla, y una serie sin marca.
select pg_temp.serie('440007', 1, '2026-11-22', '20444444440', 'NUEVO SAC', 25, 470, 'SOYA DEL ORIENTE');
select pg_temp.serie('440008', 1, '2026-11-25', '20555555440', 'PILCOMAYO SAC', 20, 440, 'S/M');
-- Diciembre: solo Caico.
select pg_temp.serie('440009', 1, '2026-12-02', '20111111440', 'MOLINO UNO SAC', 29, 495, 'CAICO');
reset role;

-- Como comercial (lee el mercado).
select pg_temp.como(:'com');
set role authenticated;
create temp table p_mes as select * from public.mercado_participacion('1208100000', '2026-11-01', '2026-12-06', 'mes');
create temp table p_com as select * from public.mercado_participacion('1208100000', '2026-11-01', '2026-12-06', 'comprador');
create temp table por_clasificar as select * from public.mercado_marcas_por_clasificar('2026-10-01', '2026-12-06');
select public.mercado_compradores('1208100000', 'desaguadero') as l \gset
reset role;

-- 1. Las tres variantes de CAINSA salen como un solo exportador.
select pg_temp.verificar((select count(*) from p_mes where grupo = '2026-11' and exportador ilike 'cainsa%') = 1
                         and (select toneladas from p_mes where grupo = '2026-11' and exportador = 'Cainsa') = 87,
                         'las tres variantes de CAINSA salen como un solo exportador (87 t)');
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'l'::jsonb -> 'compradores') c,
                                                jsonb_array_elements(c -> 'marcas') m
                           where c ->> 'ruc' = '20111111440' and m ->> 'marca' ilike 'cainsa%') = 1,
                         'en Compradores la columna de marcas también une las variantes de CAINSA');

-- 2. Una declaración de dos series no se cuenta dos veces.
select pg_temp.verificar((select sum(toneladas) from p_mes)
                         = (select sum(peso_neto_kg) / 1000 from public.mercado_importaciones where archivo = 'ma440.zip'),
                         'el total por exportador es igual al peso neto total de las declaraciones');
select pg_temp.verificar((select toneladas from p_mes where grupo = '2026-11' and exportador = 'Gran Alimento') = 30
                         and (select toneladas from p_mes where grupo = '2026-11' and exportador = 'Reynales') = 57,
                         'cada serie va a su exportador con su peso neto (Gran Alimento 30 t, Reynales 28 + 29 t)');
select pg_temp.verificar((select propia from p_mes where grupo = '2026-11' and exportador = 'Reynales')
                         and (select tipo from p_mes where grupo = '2026-11' and exportador = 'Reynales') = 'propia',
                         'Reynales sale marcada como propia');
select pg_temp.verificar((select round(sum(participacion)) from p_mes where grupo = '2026-11') = 100
                         and (select total_grupo from p_mes where grupo = '2026-12' limit 1) = 29,
                         'la participación de cada mes suma 100 %');

-- 3. Una declaración CPT a Lima no entra en el FOB de frontera.
select pg_temp.verificar((select fob_t from p_mes where grupo = '2026-11' and exportador = 'R Trading') is null
                         and (select toneladas from p_mes where grupo = '2026-11' and exportador = 'R Trading') = 40
                         and (select toneladas_fob from p_mes where grupo = '2026-11' and exportador = 'R Trading') = 0,
                         'R Trading CPT Lima cuenta en toneladas pero no en el FOB');
select pg_temp.verificar((select fob_grupo from p_mes where grupo = '2026-11' limit 1)
                         = round((29*480 + 29*482 + 29*484 + 30*500 + 28*483 + 29*490 + 25*470 + 20*440)::numeric
                                 / (29 + 29 + 29 + 30 + 28 + 29 + 25 + 20), 2),
                         'el FOB promedio del mes excluye el CPT a Lima e incluye el CPT a Desaguadero');
select pg_temp.verificar((select fob_t from p_mes where grupo = '2026-11' and exportador = 'Reynales')
                         = round((28*483 + 29*490)::numeric / 57, 2), 'el FOB de Reynales sale del peso neto de sus series');

-- Por comprador.
select pg_temp.verificar((select grupo_nombre from p_com where grupo = '20111111440' limit 1) = 'MOLINO UNO SAC'
                         and (select total_grupo from p_com where grupo = '20111111440' limit 1) = 29 + 29 + 30 + 28 + 29
                         and (select puesto from p_com where grupo = '20111111440' and exportador = 'Cainsa') = 1,
                         'por comprador: cuánto le compra cada importador a cada exportador');
select pg_temp.verificar((select tipo from p_mes where grupo = '2026-11' and exportador = 'Sin marca') = 'sin_marca'
                         and (select toneladas from p_mes where grupo = '2026-11' and exportador = 'Sin marca') = 20,
                         'la serie sin marca sale como «Sin marca»');

-- 4. Una marca que no está en la tabla aparece en «por clasificar»; las de la tabla y sin marca, no.
select pg_temp.verificar((select toneladas from por_clasificar where marca_norm = 'SOYADELORIENTE') = 25
                         and not exists (select 1 from por_clasificar where marca_norm in ('CAINSA', 'CAINSASRL', 'REYNALES'))
                         and (select count(*) from por_clasificar) = 1,
                         'la marca nueva aparece por clasificar y sale tal cual como exportador');
select pg_temp.verificar((select tipo from p_mes where exportador = 'SOYA DEL ORIENTE') = 'sin_clasificar',
                         'una marca nueva se muestra tal cual, sin clasificar');

-- 5. Permisos.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.error_de($$select * from public.mercado_participacion('1208100000', '2026-11-01', '2026-12-06', 'mes')$$) as e_log \gset
select count(*) as n_log from public.mercado_marcas \gset
reset role;
select pg_temp.verificar(:'e_log' like 'Solo administración, gerencia y comercial%', 'un usuario de despacho no puede leer mercado_participacion');
select pg_temp.verificar(:n_log = 0, 'un usuario de despacho no lee la tabla de equivalencias');

select pg_temp.como(:'com');
set role authenticated;
select pg_temp.error_de($$insert into public.mercado_marcas (marca_norm, marca, exportador, tipo) values ('X440', 'X440', 'X', 'exportador')$$) as e_ins \gset
select pg_temp.error_de($$select public.mercado_clasificar_marca('SOYA DEL ORIENTE', 'Soya del Oriente', 'exportador')$$) as e_cla \gset
update public.mercado_marcas set exportador = 'Otro' where marca_norm = 'CAICO';
select count(*) as n_com from public.mercado_marcas \gset
reset role;
select pg_temp.verificar(:'e_ins' like '%row-level security%', 'un usuario comercial no puede escribir en mercado_marcas');
select pg_temp.verificar(:'e_cla' like 'Solo administración y gerencia%', 'un usuario comercial no puede clasificar marcas');
select pg_temp.verificar((select exportador from public.mercado_marcas where marca_norm = 'CAICO') = 'Caico' and :n_com = 29,
                         'el comercial lee la tabla pero su cambio no se guarda');

-- Gerencia clasifica la marca nueva: deja de estar por clasificar y queda con su autor.
select pg_temp.como(:'ger');
set role authenticated;
select public.mercado_clasificar_marca('Soya del Oriente', 'Soya del Oriente', 'exportador') as k \gset
create temp table por_clasificar2 as select * from public.mercado_marcas_por_clasificar('2026-10-01', '2026-12-06');
reset role;
select pg_temp.verificar(:'k' = 'SOYADELORIENTE'
                         and (select confirmada and actualizado_por = :'ger' from public.mercado_marcas where marca_norm = 'SOYADELORIENTE')
                         and not exists (select 1 from por_clasificar2),
                         'gerencia clasifica la marca nueva y sale de «por clasificar»');

-- Sin permisos sueltos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.mercado_participacion(text,date,date,text)', 'execute')
                         and not has_function_privilege('authenticated', 'public.mercado_series_exportador(text,date,date)', 'execute')
                         and not has_table_privilege('anon', 'public.mercado_marcas', 'select'),
                         'anon no ejecuta ni lee; la función de series es interna');

delete from public.mercado_marcas where marca_norm = 'SOYADELORIENTE';
delete from public.mercado_items where archivo = 'mb440.zip';
delete from public.mercado_importaciones where archivo = 'ma440.zip';
