-- Etapa 1 · PR 2: panel «Mercado» en la conversación de WhatsApp (20271013000100).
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
create function pg_temp.serie(p_numero text, p_serie integer, p_fecha date, p_ruc text, p_nombre text, p_t numeric,
                              p_fob_t numeric, p_marca text, p_inc text default 'FCA', p_lugar text default 'SANTA CRUZ')
returns void language sql as $$
  select public.mercado_guardar_importaciones('ma441.zip', jsonb_build_array(jsonb_build_object(
    'aduana', '262', 'anio', '26', 'numero', p_numero, 'serie', p_serie, 'fecha_numeracion', p_fecha,
    'importador_ruc', p_ruc, 'importador', p_nombre, 'pais_origen', 'BO', 'subpartida', '1208100000',
    'fob_usd', p_t * p_fob_t, 'flete_usd', p_t * 5, 'seguro_usd', p_t * 2, 'peso_neto_kg', p_t * 1000)));
  select public.mercado_guardar_items('mb441.zip', jsonb_build_array(jsonb_build_object(
    'aduana', '262', 'anio', '26', 'numero', p_numero, 'sec_proveedor', 1, 'sec_factura', 1, 'item', p_serie::text,
    'fecha_numeracion', p_fecha, 'subpartida', '1208100000', 'marca', p_marca, 'pais_origen', 'BO',
    'cantidad', p_t, 'unidad', 'TM', 'fob_item_usd', p_t * p_fob_t, 'incoterm', p_inc, 'lugar_entrega', p_lugar)));
$$;
create function pg_temp.analisis(p_conv uuid, p_producto text, p_pais text) returns void language sql as $$
  insert into public.wa_analisis (conversacion_id, desde_momento, hasta_momento, estado, intencion, pais, datos, analizado_en)
  values (p_conv, now() - interval '2 hours', now() - interval '1 hour', 'hecho', 'cotizar', p_pais,
          jsonb_build_object('producto', p_producto, 'destino', 'Desaguadero'), now() - interval '1 hour');
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;
grant execute on function pg_temp.serie(text, integer, date, text, text, numeric, numeric, text, text, text) to service_role;

insert into auth.users (email) values ('adm441@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log441@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

delete from public.mercado_items;
delete from public.mercado_importaciones;

-- Producto, lista y mínimo.
select id as pe from public.ubicaciones where pais = 'PE' and nombre = 'Desaguadero (Perú)' \gset
insert into public.productos (nombre, presentacion) values ('Harina 441', 'Sacos de 50 kg') returning id as prod \gset
update public.mercado_subpartidas set producto_id = :'prod' where subpartida = '1208100000';
insert into public.precios_referencia (producto_id, incoterm, lugar_id, precio_lista, precio_piso, vigente_desde)
values (:'prod', 'CPT', :'pe', 500, 490, current_date - 10);

-- SUNAT: Molino Norte compra a Gran Alimento y a Reynales; Alimentos Liz compra a Caico.
set role service_role;
select pg_temp.serie('441001', 1, '2026-11-20', '20607784441', 'MOLINO NORTE TRADING S.A.C.', 29, 560, 'GRAN ALIMENTO');
select pg_temp.serie('441002', 1, '2026-11-26', '20607784441', 'MOLINO NORTE TRADING S.A.C.', 29, 483, 'REYNALES', 'CPT', 'DESAGUADERO');
select pg_temp.serie('441003', 1, '2026-12-01', '20999999441', 'ALIMENTOS LIZ E.I.R.L.', 30, 495, 'CAICO');
select pg_temp.serie('441004', 1, '2026-12-05', '20888888441', 'R. TRADING S.A.', 40, 410, 'R TRADING', 'CPT', 'LIMA');
reset role;

-- Conversaciones: una de cliente con RUC, una sin RUC con perfil parecido a un importador, una de un producto
-- sin subpartida y una de Bolivia.
insert into public.clientes (razon_social, pais, nit_ruc) values ('Molino Norte 441', 'PE', '20607784441') returning id as cli \gset
insert into public.wa_conversaciones (telefono, nombre_perfil, cliente_id, ultimo_entrante_en)
values ('51900441001', 'Cecilia', :'cli', now() - interval '1 hour') returning id as c_cli \gset
insert into public.wa_conversaciones (telefono, nombre_perfil, ultimo_entrante_en)
values ('51900441002', 'Liz Alimentos', now() - interval '1 hour') returning id as c_liz \gset
insert into public.wa_conversaciones (telefono, nombre_perfil, ultimo_entrante_en)
values ('51900441003', 'Comprador ajonjolí', now() - interval '1 hour') returning id as c_otro \gset
insert into public.wa_conversaciones (telefono, nombre_perfil, ultimo_entrante_en)
values ('59170441004', 'Cliente Bolivia', now() - interval '1 hour') returning id as c_bo \gset
select pg_temp.analisis(:'c_cli', 'harina integral de soya', 'Perú');
select pg_temp.analisis(:'c_liz', 'harina integral de soya', 'Perú');
select pg_temp.analisis(:'c_otro', 'semilla de girasol', 'Perú');
select pg_temp.analisis(:'c_bo', 'harina integral de soya', 'Bolivia');

select pg_temp.como(:'adm');
set role authenticated;
select public.mercado_contexto_conversacion(:'c_cli') as k_cli \gset
select public.mercado_contexto_conversacion(:'c_liz') as k_liz \gset
select public.mercado_contexto_conversacion(:'c_otro') as k_otro \gset
select public.mercado_contexto_conversacion(:'c_bo') as k_bo \gset
reset role;

-- 1. Conversación con cliente y RUC: trae el bloque comprador.
select pg_temp.verificar((:'k_cli'::jsonb ->> 'disponible')::boolean and :'k_cli'::jsonb ->> 'subpartida' = '1208100000'
                         and :'k_cli'::jsonb -> 'comprador' ->> 'ruc' = '20607784441'
                         and :'k_cli'::jsonb -> 'comprador' ->> 'origen' = 'cliente'
                         and (:'k_cli'::jsonb -> 'comprador' ->> 'toneladas')::numeric = 58
                         and :'k_cli'::jsonb -> 'comprador' ->> 'ultima_compra' = '2026-11-26'
                         and (:'k_cli'::jsonb -> 'comprador' ->> 'propia_pct')::numeric = 50
                         and jsonb_array_length(:'k_cli'::jsonb -> 'comprador' -> 'exportadores') = 2,
                         'con cliente y RUC trae el bloque comprador (58 t, 50 % Reynales, 2 exportadores)');
select pg_temp.verificar((:'k_cli'::jsonb -> 'mercado' ->> 'toneladas')::numeric = 128
                         and (:'k_cli'::jsonb -> 'mercado' ->> 'importadores')::int = 3
                         and (:'k_cli'::jsonb -> 'mercado' ->> 'toneladas_comparables')::numeric = 88
                         and (:'k_cli'::jsonb -> 'mercado' ->> 'fob_minimo')::numeric = 483
                         and (:'k_cli'::jsonb -> 'mercado' ->> 'fob_maximo')::numeric = 560
                         and (:'k_cli'::jsonb -> 'mercado' -> 'reynales' ->> 'puesto')::int = 4
                         and :'k_cli'::jsonb -> 'mercado' ->> 'semana_leida' = '2026-11-30',
                         'bloque mercado: 30 días en frontera, FOB solo comparable (sin el CPT a Lima), puesto de Reynales');
select pg_temp.verificar((:'k_cli'::jsonb -> 'precios' -> 0 ->> 'lista')::numeric = 500
                         and (:'k_cli'::jsonb -> 'precios' -> 0 ->> 'minimo')::numeric = 490
                         and (:'k_cli'::jsonb -> 'precios' -> 0 ->> 'principal')::boolean,
                         'trae la lista vigente y el mínimo autorizado');

-- 2. Sin RUC con perfil parecido a un importador: lo sugiere.
select pg_temp.verificar(:'k_liz'::jsonb -> 'comprador' = 'null'::jsonb
                         and :'k_liz'::jsonb -> 'sugeridos' -> 0 ->> 'ruc' = '20999999441'
                         and jsonb_array_length(:'k_liz'::jsonb -> 'sugeridos') between 1 and 3,
                         'sin RUC sugiere al importador de nombre parecido');

-- 3. Producto sin subpartida y país distinto del Perú: no disponible.
select pg_temp.verificar((:'k_otro'::jsonb ->> 'disponible')::boolean is false and :'k_otro'::jsonb ? 'motivo',
                         'un producto sin subpartida devuelve disponible:false con motivo');
select pg_temp.verificar((:'k_bo'::jsonb ->> 'disponible')::boolean is false, 'una consulta de Bolivia devuelve disponible:false');

-- 4. El jsonb no tiene ningún campo de costo.
select pg_temp.verificar(not exists (select 1 from regexp_matches(:'k_cli'::text || :'k_liz'::text, '"[a-z_]*costo[a-z_]*"\s*:', 'gi')),
                         'el panel no trae ningún campo de costo');

-- 5. Un usuario sin permiso de mercado recibe error.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.error_de(format('select public.mercado_contexto_conversacion(%L)', :'c_cli')) as e_log \gset
select pg_temp.error_de(format('select public.mercado_unir_importador(%L, %L)', :'c_liz', '20999999441')) as e_log2 \gset
reset role;
select pg_temp.verificar(:'e_log' like 'Solo administración, gerencia y comercial%' and :'e_log2' like 'Solo administración, gerencia y comercial%',
                         'un usuario sin permiso de mercado recibe error');

-- 6. Unir el importador no cambia wa_solicitudes ni wa_conversaciones.
select md5(coalesce(string_agg(s::text, '|' order by s.id), '')) as h_sol from public.wa_solicitudes s \gset
select md5(coalesce(string_agg(w::text, '|' order by w.id), '')) as h_conv from public.wa_conversaciones w \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.mercado_unir_importador(:'c_liz', '20999999441') as pros \gset
select pg_temp.error_de(format('select public.mercado_unir_importador(%L, %L)', :'c_cli', '20607784441')) as e_cli \gset
select pg_temp.error_de(format('select public.mercado_unir_importador(%L, %L)', :'c_otro', '20111000441')) as e_ruc \gset
select public.mercado_contexto_conversacion(:'c_liz') as k_liz2 \gset
reset role;
select pg_temp.verificar((select md5(coalesce(string_agg(s::text, '|' order by s.id), '')) from public.wa_solicitudes s) = :'h_sol'
                         and (select md5(coalesce(string_agg(w::text, '|' order by w.id), '')) from public.wa_conversaciones w) = :'h_conv',
                         'unirImportador no cambia wa_solicitudes ni wa_conversaciones');
select pg_temp.verificar((select nit = '20999999441' and empresa = 'Alimentos Liz E.I.R.L.' and conversacion_id = :'c_liz' and pais = 'Perú'
                            from public.prospectos where id = :'pros'),
                         'crea el prospecto con el RUC y la razón social de la SUNAT');
select pg_temp.verificar(:'k_liz2'::jsonb -> 'comprador' ->> 'origen' = 'prospecto'
                         and (:'k_liz2'::jsonb -> 'comprador' ->> 'toneladas')::numeric = 30,
                         'después de unir, la conversación trae el bloque comprador por el prospecto');
select pg_temp.verificar(:'e_cli' like 'La conversación ya es de un cliente%' and :'e_ruc' like 'Este RUC no aparece%',
                         'no une una conversación de cliente ni un RUC que no está en la SUNAT');

select pg_temp.verificar(not has_function_privilege('anon', 'public.mercado_contexto_conversacion(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.mercado_unir_importador(uuid,text)', 'execute'),
                         'anon no ejecuta las funciones del panel');

-- Limpieza.
delete from public.prospectos where id = :'pros';
delete from public.wa_conversaciones where telefono like '51900441%' or telefono = '59170441004';
delete from public.clientes where id = :'cli';
delete from public.precios_referencia where producto_id = :'prod';
update public.mercado_subpartidas set producto_id = null where subpartida = '1208100000' and producto_id = :'prod';
delete from public.mercado_items where archivo = 'mb441.zip';
delete from public.mercado_importaciones where archivo = 'ma441.zip';
