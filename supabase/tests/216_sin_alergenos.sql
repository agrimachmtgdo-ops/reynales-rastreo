-- Control de producción · Sin alérgenos: los productos son para consumo animal; el alérgeno deja de ser restricción.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

-- 1. Columnas, funciones y disparador fuera; valores y tablas respaldados.
select pg_temp.verificar(not exists (select 1 from information_schema.columns where table_schema = 'public'
  and ((table_name = 'productos' and column_name = 'alergeno') or (table_name = 'silos' and column_name = 'admite_alergeno')
    or (table_name = 'lineas_planta' and column_name = 'sacos_retenidos_alergeno'))), 'sin columnas de alérgeno');
select pg_temp.verificar((select count(*) from pg_proc where proname in ('alergeno_pendiente_linea', 'limpieza_alergeno_turno',
  'registrar_limpieza_alergeno', 'guardar_paso_limpieza', 'guardar_sacos_retenidos', 'trg_retenido_al_anular')) = 0, 'sin funciones de limpieza');
select pg_temp.verificar(not exists (select 1 from pg_trigger where tgname = 'eventos_turno_retenido_al_anular'), 'sin disparador de retenido');
select pg_temp.verificar(to_regclass('public.limpiezas_alergeno') is null and to_regclass('public.respaldo_limpiezas_alergeno') is not null
  and to_regclass('public.respaldo_pasos_limpieza_alergeno') is not null, 'tablas de limpieza renombradas a respaldo');
select pg_temp.verificar((select count(*) from public.respaldo_alergenos where tabla = 'productos') > 0, 'alérgenos de productos respaldados');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.respaldo_alergenos', 'select')
  and not has_table_privilege('authenticated', 'public.respaldo_limpiezas_alergeno', 'select')
  and not has_table_privilege('anon', 'public.respaldo_pasos_limpieza_alergeno', 'select'), 'respaldos sin acceso desde la aplicación');
select pg_temp.verificar((select not activo from public.motivos_planta where tipo = 'merma' and nombre = 'Purga de alérgeno'), 'motivo «Purga de alérgeno» desactivado');

insert into auth.users (email) values ('adm216@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab216@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('Sin alérgenos actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset
insert into public.productos (nombre, tipo_material, se_planifica, vida_util_dias) values ('Base 216', 'terminado', true, 90) returning id as base \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, vida_util_dias)
values ('Expeller de maní 216', 'terminado', 'EQ', :'base', 90) returning id as mani \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, vida_util_dias)
values ('Harina integral 216', 'terminado', 'HQ', :'base', 90) returning id as harina \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Maní aditivo 216', 'aditivo', 'MQ') returning id as adi \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('sin_alergeno', 'Línea 216', 99, true, :'base') returning id as lg \gset
insert into public.silos (codigo, nombre, tipo) values ('ALM-216', 'Almacén 216', 'almacen') returning id as alm \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 216', '2166', true) as jefe \gset
select id as t_adi from public.tipos_proveedor where recepcion = 'aditivo' limit 1 \gset
select public.guardar_proveedor(null, '{"codigo":"PV-216","nombre":"Proveedor 216"}', array[:'t_adi']::uuid[]) as prov \gset
-- 2. Un aditivo (antes con alérgeno) entra a cualquier almacén.
select public.registrar_recepcion(jsonb_build_object('tipo', 'aditivo', 'proveedor_id', :'prov', 'producto_id', :'adi', 'silo_id', :'alm',
  'placa', '2160-ABC', 'bruto_kg', 20000, 'tara_kg', 12000, 'humedad_pct', 9)) as rec \gset
-- 3. El silo cambia de tipo con normalidad (el disparador sigue para el tipo).
select public.guardar_catalogo_planta('silos', :'alm', '{"nombre":"Almacén 216 b"}');
reset role;
select pg_temp.verificar(:'rec' is not null, 'el aditivo entra a un almacén común');

-- 4. Envasar maní y luego harina: sin bloqueo ni lote retenido.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lg', :'pl', :'f_actual', :'jefe', '2166', '[]', true) ->> 'turno_id' as t \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'mani', 'presentacion', 'saco_50',
  'unidades', 4, 'jefe_id', :'jefe', 'pin', '2166')) as r1 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '2166')) as r2 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 8, 'jefe_id', :'jefe', 'pin', '2166')) as r3 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and :'r2'::jsonb ->> 'estado' = 'ok', 'de maní a harina se envasa sin pedir limpieza');
select pg_temp.verificar(not (:'r2'::jsonb ? 'retenido'), 'la respuesta ya no habla de lote retenido');
select pg_temp.verificar(:'r2'::jsonb ->> 'lote_id' = :'r3'::jsonb ->> 'lote_id'
  and (select estado = 'en_analisis' and unidades_producidas = 14 from public.lotes_producidos where id = (:'r2'::jsonb ->> 'lote_id')::uuid),
  'la harina va a un solo lote normal (6 + 8 sacos)');
-- 5. Anular un envasado sigue funcionando sin el disparador de retenido.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_evento_turno((:'r3'::jsonb ->> 'evento_id')::uuid, 'Cargado dos veces');
reset role;
select pg_temp.verificar((select anulado_en is not null from public.eventos_turno where id = (:'r3'::jsonb ->> 'evento_id')::uuid), 'anular un envasado sigue igual');
