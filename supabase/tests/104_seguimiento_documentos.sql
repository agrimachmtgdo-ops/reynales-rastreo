-- Seguimiento del cliente: documentos solo para ver, con PIN, intentos limitados y pases de 2 minutos.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;
grant select on storage.objects to anon;

insert into auth.users (email) values ('adm104@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger104@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';
insert into public.clientes (razon_social, pais) values ('Cliente 104', 'BO') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id)
  values (:'cli', :'fab', :'dest', (select id from public.productos where nombre = 'Harina Integral')) returning id as m \gset
update public.productos set presentacion = 'Sacos de 50 kg' where nombre = 'Harina Integral';

-- Archivos: factura (visible), CRT (interno) y una factura reemplazada (no visible).
insert into storage.objects (bucket_id, name) values
  ('documentos', :'m' || '/factura-104.pdf'), ('documentos', :'m' || '/crt-104.pdf'), ('documentos', :'m' || '/factura-vieja-104.pdf');
insert into public.documentos (mision_id, tipo, ruta_archivo, nombre_original, tipo_mime)
  values (:'m', 'factura', :'m' || '/factura-104.pdf', 'Factura 104.pdf', 'application/pdf') returning id as fac \gset
insert into public.documentos (mision_id, tipo, ruta_archivo, nombre_original) values (:'m', 'crt', :'m' || '/crt-104.pdf', 'CRT.pdf');
insert into public.documentos (mision_id, tipo, ruta_archivo, nombre_original, reemplazado_por)
  values (:'m', 'factura', :'m' || '/factura-vieja-104.pdf', 'Vieja.pdf', :'fac');

select pg_temp.como(:'adm');
set role authenticated;
select public.crear_enlace_seguimiento(:'m') as token \gset
reset role;

-- Sin PIN: el resumen lo dice y los documentos no se entregan.
set role anon;
select public.seguimiento_documentos_resumen(:'token') as res \gset
select public.seguimiento_documentos_publico(:'token', '123456') as sinpin \gset
reset role;
select pg_temp.verificar(not (:'res'::jsonb ->> 'pin')::boolean and (:'res'::jsonb ->> 'documentos')::int = 1,
  'resumen: sin PIN y 1 documento visible (CRT y reemplazado no cuentan)');
select pg_temp.verificar(:'res'::jsonb ->> 'presentacion' = 'Sacos de 50 kg', 'resumen: muestra la presentación del producto');
select pg_temp.verificar(:'sinpin'::jsonb ->> 'estado' = 'sin_pin', 'sin PIN generado no se muestran documentos');

-- Solo despacho genera el PIN.
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pin_enlace(%L)', :'m')) is not null, 'gerencia no genera PIN');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.generar_pin_enlace(:'m') as pin \gset
reset role;
select pg_temp.verificar(:'pin' ~ '^[0-9]{6}$', 'el PIN tiene 6 dígitos');
select pg_temp.verificar((select pin_hash <> :'pin' from public.enlaces_seguimiento where token = :'token'), 'el PIN se guarda cifrado');

-- Antes de pedir documentos, anon no puede leer el archivo.
set role anon;
select pg_temp.verificar((select count(*) from storage.objects where name = :'m' || '/factura-104.pdf') = 0, 'sin pase, el cliente no ve el archivo');
select public.seguimiento_documentos_publico(:'token', '000000') as malo \gset
reset role;
select pg_temp.verificar(:'malo'::jsonb ->> 'estado' = 'pin_incorrecto' and (:'malo'::jsonb ->> 'restantes')::int = 4 or :'pin' = '000000',
  'PIN incorrecto: avisa los intentos que quedan');

-- PIN correcto: documentos visibles, pases de 2 minutos y lectura del archivo.
set role anon;
select public.seguimiento_documentos_publico(:'token', :'pin') as ok \gset
select pg_temp.verificar((select count(*) from storage.objects where name = :'m' || '/factura-104.pdf') = 1, 'con pase vigente, el cliente puede abrir la factura');
select pg_temp.verificar((select count(*) from storage.objects where name = :'m' || '/crt-104.pdf') = 0, 'el CRT (interno) sigue cerrado');
reset role;
select pg_temp.verificar(:'ok'::jsonb ->> 'estado' = 'ok' and jsonb_array_length(:'ok'::jsonb -> 'documentos') = 1
  and :'ok'::jsonb -> 'documentos' -> 0 ->> 'clave' = 'factura', 'con PIN correcto: solo la factura vigente');
select pg_temp.verificar(not has_table_privilege('anon', 'public.pases_documento', 'select'), 'anon no lee la tabla de pases');

-- El pase vence.
update public.pases_documento set vence_en = now() - interval '1 second';
set role anon;
select pg_temp.verificar((select count(*) from storage.objects where name = :'m' || '/factura-104.pdf') = 0, 'al vencer el pase el archivo se cierra');
reset role;

-- 5 intentos errados bloquean 15 minutos (incluso con el PIN correcto).
set role anon;
select public.seguimiento_documentos_publico(:'token', case when :'pin' = '111111' then '222222' else '111111' end) from generate_series(1, 5) \g /dev/null
select public.seguimiento_documentos_publico(:'token', :'pin') as bloq \gset
reset role;
select pg_temp.verificar(:'bloq'::jsonb ->> 'estado' = 'bloqueado', 'tras 5 PIN errados el enlace se bloquea aunque luego acierte');

-- Enlace anulado: nada.
update public.enlaces_seguimiento set pin_bloqueado_hasta = null where token = :'token';
select pg_temp.como(:'adm');
set role authenticated;
select public.anular_enlace_seguimiento(:'m');
reset role;
set role anon;
select pg_temp.verificar(public.seguimiento_documentos_publico(:'token', :'pin') is null, 'enlace anulado: no hay documentos');
select pg_temp.verificar(public.seguimiento_documentos_resumen(:'token') is null, 'enlace anulado: no hay resumen');
reset role;
