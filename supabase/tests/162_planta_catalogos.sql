-- Control de producción · Fase 1a: catálogos de planta.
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

insert into auth.users (email) values ('pro162p@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com162p@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

-- Valores iniciales
select pg_temp.verificar((select count(*) = 2 from public.lineas_planta), '2 líneas iniciales');
select pg_temp.verificar((select count(*) = 14 from public.etapas_planta), '14 etapas iniciales');
select pg_temp.verificar((select count(*) = 3 from public.turnos_plantilla), '3 turnos iniciales');
select pg_temp.verificar((select count(*) = 20 from public.motivos_planta), '20 motivos iniciales');
select pg_temp.verificar((select bool_and(tipo_material = 'terminado' and alergeno = 'ninguno') from public.productos), 'los productos existentes quedan como terminado y sin alérgeno');

-- Producción crea y corrige
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_catalogo_planta('productores', null, '{"codigo":"PR-001","nombre":"Juan Mamani","zona":"San Julián"}') as p1 \gset
select public.guardar_catalogo_planta('productores', :'p1', '{"telefono":"+59170000001"}') \g /dev/null
select pg_temp.verificar((select nombre = 'Juan Mamani' and telefono = '+59170000001' and activo from public.productores where id = :'p1'), 'corregir cambia solo lo enviado');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('productores', null, '{"codigo":"PR-001","nombre":"Otro"}')$$) like '%duplicate%' or pg_temp.error_de($$select public.guardar_catalogo_planta('productores', null, '{"codigo":"PR-001","nombre":"Otro"}')$$) like '%duplicad%', 'código de productor repetido');
select public.guardar_catalogo_planta('silos', null, '{"codigo":"SL-01","tipo":"silo","capacidad_kg":200000}') as s1 \gset
select pg_temp.verificar((select capacidad_kg = 200000 from public.silos where id = :'s1'), 'silo creado');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('silos', null, '{"codigo":"sl 1"}')$$) is not null, 'código de silo inválido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('usuarios', null, '{"nombre":"x"}')$$) like 'Catálogo desconocido%', 'no escribe otras tablas');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('silos', null, '{"id":"00000000-0000-0000-0000-000000000000"}')$$) like 'No hay datos%', 'no se fija el id');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('motivos_planta', null, '{"tipo":"parada","nombre":"X1","destino":"descarte"}')$$) is not null, 'una parada no lleva destino');
select pg_temp.verificar(pg_temp.error_de($$insert into public.silos (codigo) values ('SL-09')$$) is not null, 'la tabla no se escribe directo');
select pg_temp.verificar((select count(*) = 2 from public.lineas_planta), 'producción lee las líneas');
reset role;

-- Comercial no edita
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_catalogo_planta('silos', null, '{"codigo":"SL-02"}')$$) like 'Solo el administrador%', 'comercial no edita catálogos de planta');
select pg_temp.verificar((select count(*) = 1 from public.productores), 'comercial sí lee');
reset role;

select set_config('request.jwt.claims', '', false) \gset
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.productores$$) is not null, 'un visitante sin sesión no lee productores');
reset role;
delete from public.productores where id = :'p1';
select 'ok - 162_planta_catalogos';
