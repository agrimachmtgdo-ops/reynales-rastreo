-- Fase 0.1 · Seguridad de datos: el comercial «solo sus clientes» se aplica en la base,
-- edición de clientes con dueño, PIN del cliente con tope diario y funciones internas cerradas.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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

-- ---------- Datos ----------
insert into auth.users (email) values ('adm127@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('coma127@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('comb127@reynales.test') returning id as comb \gset
insert into auth.users (email) values ('logcom127@reynales.test') returning id as logcom \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'coma', :'comb');
update public.usuarios set activo = true, perfiles = '{logistica,comercial}' where id = :'logcom';

insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente A 127', 'PE', :'coma') returning id as cla \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente B 127', 'PE', :'comb') returning id as clb \gset
insert into public.clientes (razon_social, pais) values ('Cliente libre 127', 'PE') returning id as cll \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 127') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 127') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1270AAA') returning id as v1 \gset

insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cla', :'fab', :'puno') returning id as ma \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'clb', :'fab', :'puno') returning id as mb \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'ma', :'t1', :'c1', :'v1') returning id as aa \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'mb', :'t1', :'c1', :'v1') returning id as ab \gset
insert into public.documentos (mision_id, tipo, ruta_archivo, nombre_original) values (:'ma', 'factura', :'ma' || '/a.pdf', 'a.pdf') returning id as da \gset
insert into public.documentos (mision_id, tipo, ruta_archivo, nombre_original) values (:'mb', 'factura', :'mb' || '/b.pdf', 'b.pdf') returning id as db \gset
insert into public.eventos (asignacion_id, tipo, origen) values (:'aa', 'nota', 'despacho'), (:'ab', 'nota', 'despacho');
insert into storage.buckets (id, name) values ('documentos', 'documentos') on conflict do nothing;
insert into storage.objects (bucket_id, name) values ('documentos', :'ma' || '/a.pdf'), ('documentos', :'mb' || '/b.pdf');

-- ---------- 1. Lectura por comercial ----------
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar(
  (select array_agg(razon_social order by razon_social) from public.clientes where razon_social like '% 127')
    = array['Cliente A 127', 'Cliente libre 127'],
  'el comercial ve sus clientes y los que no tienen comercial, no los de otro');
select pg_temp.verificar(
  (select array_agg(id) from public.misiones where id in (:'ma', :'mb')) = array[:'ma'::uuid],
  'el comercial ve solo las misiones de sus clientes');
select pg_temp.verificar(
  (select count(*) from public.asignaciones where id in (:'aa', :'ab')) = 1
    and (select count(*) from public.eventos where asignacion_id in (:'aa', :'ab')) = 1,
  'camiones y eventos siguen a la misión');
select pg_temp.verificar(
  (select array_agg(id) from public.documentos where id in (:'da', :'db')) = array[:'da'::uuid],
  'documentos solo de sus misiones');
select pg_temp.verificar(
  (select array_agg(name) from storage.objects where bucket_id = 'documentos' and name in (:'ma' || '/a.pdf', :'mb' || '/b.pdf'))
    = array[:'ma' || '/a.pdf'],
  'archivos solo de sus misiones');
reset role;

-- Comercial con otro perfil (logística) sigue viendo todo.
select pg_temp.como(:'logcom');
set role authenticated;
select pg_temp.verificar(
  (select count(*) from public.misiones where id in (:'ma', :'mb')) = 2
    and (select count(*) from storage.objects where name in (:'ma' || '/a.pdf', :'mb' || '/b.pdf')) = 2,
  'logística + comercial ve todas las misiones y archivos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar((select count(*) from public.clientes where razon_social like '% 127') = 3, 'el administrador ve todos los clientes');
reset role;

-- ---------- 2. Edición de clientes ----------
select pg_temp.como(:'coma');
set role authenticated;
update public.clientes set contacto = 'Nuevo A' where id = :'cla';
update public.clientes set contacto = 'Nuevo B' where id = :'clb';
update public.clientes set contacto = 'Nuevo libre' where id = :'cll';
select pg_temp.verificar(
  pg_temp.error_de(format('update public.clientes set comercial_id = %L where id = %L', :'coma', :'cll')) like 'Solo un administrador asigna%',
  'el comercial no se asigna clientes');
reset role;
select pg_temp.verificar((select contacto from public.clientes where id = :'cla') = 'Nuevo A', 'el comercial edita su cliente');
select pg_temp.verificar((select contacto from public.clientes where id = :'cll') = 'Nuevo libre', 'el comercial edita un cliente sin comercial');
select pg_temp.verificar((select contacto from public.clientes where id = :'clb') is null, 'el comercial no edita el cliente de otro');

-- ---------- 3. PIN del cliente ----------
select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'ma') as token \gset
select public.generar_pin_enlace(:'ma') as pin \gset
reset role;
select case when :'pin' = '000000' then '111111' else '000000' end as malo \gset

set role anon;
select public.seguimiento_documentos_publico(:'token', :'malo') from generate_series(1, 5) \g /dev/null
select pg_temp.verificar(
  (public.seguimiento_documentos_publico(:'token', :'pin')) ->> 'estado' = 'bloqueado',
  'tras 5 fallos queda bloqueado aunque luego llegue el PIN correcto');
-- Otro fallo durante el bloqueo no lo quita.
select public.seguimiento_documentos_publico(:'token', :'malo') \g /dev/null
reset role;
select pg_temp.verificar(
  (select pin_bloqueado_hasta > now() from public.enlaces_seguimiento where token = :'token'),
  'un fallo no borra el bloqueo vigente');

-- Tope diario: 20 fallos en 24 h bloquean hasta cumplir el día.
update public.enlaces_seguimiento set pin_bloqueado_hasta = now() - interval '1 second', pin_fallos_dia = 19 where token = :'token';
set role anon;
select pg_temp.verificar(
  (public.seguimiento_documentos_publico(:'token', :'malo')) ->> 'estado' = 'bloqueado',
  'el fallo 20 del día bloquea');
reset role;
select pg_temp.verificar(
  (select pin_bloqueado_hasta > now() + interval '23 hours' from public.enlaces_seguimiento where token = :'token'),
  'el bloqueo por tope diario dura hasta cumplir 24 horas');

-- Un PIN nuevo limpia contadores y bloqueos.
select pg_temp.como(:'adm');
set role authenticated;
select public.generar_pin_enlace(:'ma') as pin \gset
reset role;
set role anon;
select pg_temp.verificar(
  (public.seguimiento_documentos_publico(:'token', :'pin')) ->> 'estado' = 'ok',
  'con un PIN nuevo el cliente entra');
reset role;
select pg_temp.verificar(
  (select pin_fallos_dia = 0 and pin_bloqueado_hasta is null from public.enlaces_seguimiento where token = :'token'),
  'el PIN nuevo deja los contadores en cero');

-- ---------- 4. Funciones internas ----------
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format('select public.documentos_vigentes(%L)', :'mb')) like 'permission denied%',
  'documentos_vigentes ya no se llama desde el navegador');
select pg_temp.verificar(
  pg_temp.error_de(format('select public.ultimo_tramo(%L)', :'mb')) like 'permission denied%',
  'ultimo_tramo ya no se llama desde el navegador');
select pg_temp.verificar(
  pg_temp.error_de('select public.recalcular_estado_pedido(gen_random_uuid())') like 'permission denied%',
  'recalcular_estado_pedido ya no se llama desde el navegador');
reset role;

-- ---------- 5. search_path fijo ----------
select pg_temp.verificar(
  not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
               where n.nspname = 'public' and p.prokind = 'f' and p.proconfig is null
                 and p.proname in ('camiones_estimados', 'documento_por_camion', 'documento_visible_cliente',
                   'fin_del_dia_bolivia', 'fotos_transbordo_validas', 'kg_de_conteo', 'kg_por_unidad',
                   'momento_documento', 'puntos_inspeccion', 'ruta_es_google')),
  'las funciones señaladas tienen search_path fijo');

-- ---------- 6. Subida de almacén ----------
insert into auth.users (email) values ('alm127@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format('insert into storage.objects (bucket_id, name) values (''documentos'', %L)', :'ma' || '/insp-1.jpg')) is null,
  'almacén sube dentro de la carpeta de una misión');
select pg_temp.verificar(
  pg_temp.error_de('insert into storage.objects (bucket_id, name) values (''documentos'', ''cualquier/cosa.jpg'')') like '%row-level security%',
  'almacén no sube fuera de una misión');
reset role;
