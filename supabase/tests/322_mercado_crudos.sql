-- C0 parte A: archivos crudos de la SUNAT guardados (tabla, almacenamiento privado, semanas aseguradas y alarma).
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

insert into auth.users (email) values ('adm322@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

-- 1. Tabla y almacenamiento.
select pg_temp.verificar((select relrowsecurity from pg_class where oid = 'public.mercado_crudos'::regclass), 'mercado_crudos con RLS');
select pg_temp.verificar((select not public and file_size_limit = 52428800 and allowed_mime_types = array['application/zip']
                            from storage.buckets where id = 'mercado-crudo'), 'almacenamiento «mercado-crudo» privado, 50 MB, solo ZIP');
select pg_temp.verificar(not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                                       and (coalesce(qual, '') || coalesce(with_check, '')) like '%mercado-crudo%'),
                         'ninguna política de almacenamiento abre «mercado-crudo»');
insert into storage.objects (bucket_id, name, owner, owner_id) values ('mercado-crudo', 'SUNAT_PE/2026/23291126/ma23291126.zip', null, null);

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from storage.objects where bucket_id = 'mercado-crudo'), 'un administrador con sesión no ve los crudos en el almacenamiento');
do $$ begin
  insert into storage.objects (bucket_id, name) values ('mercado-crudo', 'SUNAT_PE/2026/x/intruso.zip');
  raise exception 'FALLÓ: un usuario con sesión subió un archivo a mercado-crudo';
exception when insufficient_privilege then null;
end $$;
do $$ begin
  perform public.mercado_crudo_registrar('23291126', 'ma23291126.zip', 'ma', 10, repeat('a', 64), 'SUNAT_PE/2026/23291126/ma23291126.zip');
  raise exception 'FALLÓ: un usuario con sesión pudo registrar un crudo';
exception when insufficient_privilege then null;
end $$;
do $$ begin
  insert into public.mercado_crudos (semana, archivo, tipo, bytes, sha256, ruta) values ('23291126', 'x.zip', 'ma', 1, repeat('b', 64), 'x/x.zip');
  raise exception 'FALLÓ: un usuario con sesión escribió en mercado_crudos';
exception when insufficient_privilege then null;
end $$;
reset role;
set role anon;
select pg_temp.verificar(not exists (select 1 from storage.objects where bucket_id = 'mercado-crudo'), 'anon no ve los crudos');
do $$ begin
  perform 1 from public.mercado_crudos;
  raise exception 'FALLÓ: anon leyó mercado_crudos';
exception when insufficient_privilege then null;
end $$;
reset role;
select set_config('request.jwt.claims', '', false);

-- 2. Registrar: el mismo hash no se guarda dos veces.
set role service_role;
select public.mercado_crudo_registrar('23291126', 'ma23291126.zip', 'ma', 22000000, repeat('a', 64), 'SUNAT_PE/2026/23291126/ma23291126.zip') as c1 \gset
select public.mercado_crudo_registrar('23291126', 'ma23291126.zip', 'ma', 22000000, repeat('A', 64), 'SUNAT_PE/2026/23291126/otra.zip') as c1b \gset
reset role;
select pg_temp.verificar(:c1 = :c1b and (select count(*) from public.mercado_crudos) = 1, 'el mismo hash devuelve el mismo crudo, sin repetir');
select pg_temp.verificar((select procesado_ok is null from public.mercado_crudos where id = :c1), 'recién guardado: sin procesar');
set role service_role;
select public.mercado_crudo_procesado(:c1, false, 'Lectura incompleta: 10 de 20 líneas.');
reset role;
select pg_temp.verificar((select procesado_ok = false and procesado_en is not null and mensaje like 'Lectura incompleta%'
                            from public.mercado_crudos where id = :c1), 'si el procesamiento falla, el crudo queda marcado');
do $$ begin
  insert into public.mercado_crudos (semana, archivo, tipo, bytes, sha256, ruta) values ('23291126', 'ma.zip', 'ma', 1, repeat('c', 64), 'SUNAT_PE/../x.zip');
  raise exception 'FALLÓ: se aceptó una ruta con «..»';
exception when check_violation then null;
end $$;

-- 3. Semanas aseguradas: solo las que tienen ma y mb; la más antigua se ordena por fecha (cruza el año).
set role service_role;
select public.mercado_crudo_registrar('23291126', 'mb23291126.zip', 'mb', 21000000, repeat('d', 64), 'SUNAT_PE/2026/23291126/mb23291126.zip');
select public.mercado_crudo_registrar('28031226', 'ma28031226.zip', 'ma', 21000000, repeat('e', 64), 'SUNAT_PE/2026/28031226/ma28031226.zip');
select public.mercado_crudo_registrar('28031226', 'mb28031226.zip', 'mb', 21000000, repeat('f', 64), 'SUNAT_PE/2026/28031226/mb28031226.zip');
select public.mercado_crudo_registrar('04100127', 'ma04100127.zip', 'ma', 21000000, repeat('0', 64), 'SUNAT_PE/2027/04100127/ma04100127.zip');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.estado_mercado() -> 'crudos' as cr \gset
reset role;
select pg_temp.verificar((:'cr'::jsonb ->> 'semanas')::int = 2 and (:'cr'::jsonb ->> 'parciales')::int = 1,
                         'dos semanas aseguradas (ma y mb) y una a medias');
select pg_temp.verificar(:'cr'::jsonb ->> 'mas_antigua' = '23291126' and :'cr'::jsonb ->> 'mas_reciente' = '28031226',
                         'la más antigua y la más reciente por fecha, no por texto');
select pg_temp.verificar((:'cr'::jsonb ->> 'atrasado')::boolean = false, 'recién guardado: sin atraso');
select pg_temp.verificar(public.mercado_semana_orden('04100127') > public.mercado_semana_orden('28031226'), 'enero 2027 va después de diciembre 2026');
select pg_temp.verificar((select count(*) from public.mercado_crudos) = 5, 'cinco crudos');

-- 4. Atraso y alarma: 9 días sin una semana nueva.
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mercado_crudo_atrasado'), 'sin atraso no hay alarma');
update public.mercado_crudos set guardado_en = now() - interval '10 days';
select pg_temp.verificar((select atrasado and semana = '04100127' from public.mercado_crudo_atraso()), 'la semana más reciente se guardó hace 10 días: atraso');
select pg_temp.verificar((select count(*) = 1 from public.alarmas_fuentes(true) f
                           where f.tipo = 'mercado_crudo_atrasado' and f.ref_id = '04100127' and f.enlace = '/precios/mercado'
                             and f.titulo like '%10 días%' and f.detalle like '%04 al 10/01/2027%'), 'aparece en el centro de alarmas');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'mercado_crudo_atrasado'), 'es una fuente lenta (cada 5 minutos)');
select public.alarmas_sincronizar(true) as n \gset
select pg_temp.verificar(exists (select 1 from public.alarmas where tipo = 'mercado_crudo_atrasado' and estado <> 'resuelta' and area = 'precios'),
                         'la alarma queda abierta para precios');
-- Llega una semana nueva: la alarma se cierra sola.
set role service_role;
select public.mercado_crudo_registrar('11170127', 'ma11170127.zip', 'ma', 21000000, repeat('1', 64), 'SUNAT_PE/2027/11170127/ma11170127.zip');
reset role;
select pg_temp.verificar((select not atrasado and semana = '11170127' from public.mercado_crudo_atraso()), 'semana nueva guardada: sin atraso');
select public.alarmas_sincronizar(true) as n \gset
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'mercado_crudo_atrasado' and estado <> 'resuelta'),
                         'la alarma se cierra sola');
-- Sin ningún crudo, el atraso se cuenta desde que se aplicó la migración.
delete from public.mercado_crudos;
update public.configuracion set valor = to_jsonb(now() - interval '12 days') where clave = 'mercado_crudo_desde';
select pg_temp.verificar((select atrasado and semana is null from public.mercado_crudo_atraso()), 'sin crudos y 12 días desde la migración: atraso');
select pg_temp.verificar(exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mercado_crudo_atrasado' and ref_id = 'sin_crudos'
                                   and detalle like 'Todavía no se guardó ninguna semana.%'), 'alarma sin crudos');
update public.configuracion set valor = to_jsonb(now()) where clave = 'mercado_crudo_desde';
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(true) where tipo = 'mercado_crudo_atrasado'), 'recién aplicada: sin alarma');

-- 5. Las demás fuentes siguen (bloqueos de M3c).
select pg_temp.verificar(position('bloqueo_largo' in pg_get_functiondef('public.alarmas_fuentes(boolean)'::regprocedure)) > 0,
                         'las fuentes de bloqueos siguen');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.mercado_crudo_atraso()', 'execute')
                         and not has_function_privilege('anon', 'public.mercado_crudo_terminar_barrido()', 'execute')
                         and has_function_privilege('service_role', 'public.mercado_crudo_procesado(bigint, boolean, text)', 'execute'),
                         'permisos de las funciones');

-- Limpieza (la reversión se prueba después en run-local.sh).
delete from public.alarma_eventos where alarma_id in (select id from public.alarmas where tipo = 'mercado_crudo_atrasado');
delete from public.alarmas where tipo = 'mercado_crudo_atrasado';
delete from storage.objects where bucket_id = 'mercado-crudo';
