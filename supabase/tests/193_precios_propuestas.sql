-- Módulo Precios · fase 2: el comercial propone, administración o gerencia aprueba o devuelve.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm193@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}', nombre = 'Admin 193' where id = :'adm';
insert into auth.users (email) values ('ger193@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('com193@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}', nombre = 'Juana 193' where id = :'com';
insert into auth.users (email) values ('com193b@reynales.test') returning id as com2 \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com2';
insert into auth.users (email) values ('log193@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.productos (nombre, presentacion) values ('Harina 193', 'Sacos de 50 kg') returning id as p1 \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

set role authenticated;
select pg_temp.como(:'adm');
select public.fijar_precio_referencia(:'p1', 'FCA', 520, 505, (:'hoy'::date - 3), null, 'Lista inicial') as precio0 \gset

-- El comercial propone; administración no propone (carga directo); logística tampoco.
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', 535, 515, %L, null, 'Subió el trigo')$q$, :'p1', :'hoy'::date + 2))
  like '%Solo el comercial%', 'administración no propone: carga directo');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', 535, 515, %L, null, 'Subió el trigo')$q$, :'p1', :'hoy'::date + 2))
  like '%Solo el comercial%', 'logística no propone');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', 535, 515, %L, null, '')$q$, :'p1', :'hoy'::date + 2))
  like '%motivo%', 'el motivo es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', 500, 515, %L, null, 'Piso mal')$q$, :'p1', :'hoy'::date + 2))
  like '%piso no puede%', 'piso mayor que lista');
select public.proponer_precio(:'p1', 'fca', 535, 515, (:'hoy'::date + 2), null, 'Subió el trigo') as prop1 \gset
select pg_temp.verificar((select estado = 'pendiente' and incoterm = 'FCA' and propuesto_por = :'com' from public.precios_propuestas where id = :'prop1'),
  'la propuesta queda pendiente');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.proponer_precio(%L, 'FCA', 540, 520, %L, null, 'Otra')$q$, :'p1', :'hoy'::date + 3))
  like '%Ya hay una propuesta pendiente%', 'una sola pendiente por producto e Incoterm');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_propuesta_precio(%L, null)', :'prop1')) like '%Solo administración o gerencia%',
  'el comercial no aprueba');
-- Otro comercial no ve la propuesta ajena ni la puede retirar.
select pg_temp.como(:'com2');
select pg_temp.verificar((select count(*) = 0 from public.precios_propuestas), 'otro comercial no ve propuestas ajenas');
select pg_temp.verificar(pg_temp.error_de(format('select public.retirar_propuesta_precio(%L)', :'prop1')) like '%Solo quien hizo%',
  'otro comercial no la retira');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) = 0 from public.precios_propuestas), 'logística no ve propuestas');

-- Gerencia aprueba: el precio entra a la lista y el anterior se cierra el día antes.
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) = 1 from public.precios_propuestas), 'gerencia ve las propuestas');
select public.aprobar_propuesta_precio(:'prop1', 'Bien') as precio1 \gset
select pg_temp.verificar((select estado = 'aprobada' and precio_id = :'precio1' and resuelto_por = :'ger' and comentario = 'Bien'
                            from public.precios_propuestas where id = :'prop1'), 'la propuesta queda aprobada con su precio');
select pg_temp.verificar((select precio_lista = 535 and precio_piso = 515 and vigente_desde = :'hoy'::date + 2 and nota like 'Subió el trigo · propuesta de Juana 193'
                            from public.precios_referencia where id = :'precio1'), 'el precio entra a la lista con el motivo y quién propuso');
select pg_temp.verificar((select vigente_hasta = :'hoy'::date + 1 from public.precios_referencia where id = :'precio0'), 'el precio anterior se cierra el día antes');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_propuesta_precio(%L, null)', :'prop1')) like '%ya fue respondida%',
  'no se aprueba dos veces');

-- Devolver exige comentario; retirar solo mientras está pendiente.
select pg_temp.como(:'com');
select public.proponer_precio(:'p1', 'CPT', 560, 545, :'hoy'::date, null, 'Cliente nuevo en Puno') as prop2 \gset
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.devolver_propuesta_precio(%L, '')$q$, :'prop2')) like '%por qué%',
  'devolver pide comentario');
select public.devolver_propuesta_precio(:'prop2', 'No bajamos este mes');
select pg_temp.verificar((select estado = 'devuelta' and comentario = 'No bajamos este mes' from public.precios_propuestas where id = :'prop2'),
  'la propuesta queda devuelta con comentario');
select pg_temp.verificar((select count(*) = 0 from public.precios_referencia where producto_id = :'p1' and incoterm = 'CPT'), 'devuelta no carga precio');
select pg_temp.como(:'com');
select public.proponer_precio(:'p1', 'CPT', 565, 550, :'hoy'::date, null, 'Segundo intento') as prop3 \gset
select public.retirar_propuesta_precio(:'prop3');
select pg_temp.verificar((select estado = 'retirada' from public.precios_propuestas where id = :'prop3'), 'quien propuso la retira');
select pg_temp.verificar((select count(*) = 3 from public.precios_propuestas), 'el comercial ve sus propuestas (también las respondidas)');

-- Una aprobación que choca con otro precio se rechaza y la propuesta sigue pendiente.
select public.proponer_precio(:'p1', 'FCA', 530, 510, :'hoy'::date + 2, null, 'Choca con el aprobado') as prop4 \gset
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_propuesta_precio(%L, null)', :'prop4')) like '%Se cruza%',
  'aprobar respeta los cruces de vigencia');
select pg_temp.verificar((select estado = 'pendiente' from public.precios_propuestas where id = :'prop4'), 'si choca, sigue pendiente');

-- Nadie escribe directo.
select pg_temp.verificar(pg_temp.error_de(format('delete from public.precios_propuestas where id = %L', :'prop4')) like '%permission%',
  'sin escritura directa');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.precios_propuestas') like '%permission%', 'anon no lee propuestas');
reset role;
select 'ok - 193_precios_propuestas';
