-- Varios perfiles por usuario: los permisos se suman y los perfiles de un solo
-- valor siguen funcionando igual que antes.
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

-- ---------- Migración de los usuarios existentes ----------
select pg_temp.verificar(
  not exists (select 1 from public.usuarios where perfiles is distinct from array[public.perfil_de(rol, area)]),
  'cada usuario existente queda con su perfil de antes como único perfil');

-- ---------- Datos ----------
insert into auth.users (email) values ('admin12@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('logcom12@reynales.test') returning id as logcom \gset
insert into auth.users (email) values ('comalm12@reynales.test') returning id as comalm \gset
insert into auth.users (email) values ('solo12@reynales.test') returning id as solo \gset
insert into auth.users (email) values ('viejo12@reynales.test') returning id as viejo \gset

select pg_temp.verificar(
  (select perfiles = '{logistica}' and rol = 'despacho' from public.usuarios where id = :'viejo'),
  'una cuenta nueva sin perfiles queda como antes (logística, inactiva)');

-- Un cambio antiguo por rol/area sigue funcionando.
update public.usuarios set rol = 'gerencia', area = 'almacen' where id = :'viejo';
select pg_temp.verificar(
  (select perfiles = '{almacen}' from public.usuarios where id = :'viejo'),
  'cambiar rol/area por SQL actualiza los perfiles');

-- ---------- Registrar y editar con varios perfiles ----------
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('LogCom12@reynales.test', 'Luis Mixto', array['comercial', 'logistica', 'comercial']) \g /dev/null
select public.registrar_personal('comalm12@reynales.test', 'Ana Comercial', array['almacen', 'comercial']) \g /dev/null
select public.registrar_personal('solo12@reynales.test', 'Sara Comercial', 'comercial') \g /dev/null
reset role;
select pg_temp.verificar(
  (select perfiles = '{logistica,comercial}' and rol = 'despacho' and area = 'comercial' and activo from public.usuarios where id = :'logcom'),
  'logística + comercial: perfiles ordenados y sin repetir; rol despacho');
select pg_temp.verificar(
  (select perfiles = '{comercial,almacen}' and rol = 'gerencia' from public.usuarios where id = :'comalm'),
  'comercial + almacén: rol de solo lectura');
select pg_temp.verificar(
  (select perfiles = '{comercial}' from public.usuarios where id = :'solo'),
  'la versión con un solo perfil sigue funcionando');

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'X', '{}'::text[], true)$$, :'solo')) like 'Elija al menos un perfil%',
  'sin perfiles se rechaza');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'X', array['comercial', 'jefe'], true)$$, :'solo')) like 'Elija un perfil válido%',
  'un perfil inventado se rechaza');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'Yo', array['logistica', 'comercial'], true)$$, :'adm')) like 'No puede quitarse%',
  'el administrador no puede quitarse su propio perfil de administrador');
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'Yo', array['administrador', 'comercial'], true)$$, :'adm')) is null,
  'el administrador puede sumarse el perfil comercial');
select pg_temp.verificar(
  (select perfiles = '{logistica,comercial}' from public.listar_personal() where id = :'logcom'),
  'la lista de usuarios muestra todos los perfiles');
select pg_temp.verificar(
  (select count(*) from public.comerciales() c where c.id in (:'adm', :'logcom', :'comalm', :'solo')) = 4,
  'cualquiera con perfil comercial aparece para asignarle clientes');
reset role;

-- ---------- Los permisos se suman ----------
select pg_temp.como(:'logcom');
set role authenticated;
select pg_temp.verificar(public.puede_editar() and public.es_comercial() and not public.es_almacen(),
  'logística + comercial edita misiones y además es comercial');
select pg_temp.verificar(public.perfiles_actuales() = '{logistica,comercial}' and public.perfil_actual() = 'logistica',
  'perfiles_actuales devuelve todos; perfil_actual el principal');
select pg_temp.verificar(not public.solo_clientes_propios(),
  'comercial combinado con logística ve todos los clientes');
select pg_temp.verificar(
  pg_temp.error_de($$insert into public.clientes (razon_social, pais) values ('Cliente de Luis', 'PE')$$) is null,
  'logística + comercial crea clientes');
reset role;

select pg_temp.como(:'comalm');
set role authenticated;
select pg_temp.verificar(not public.puede_editar() and public.es_comercial() and public.es_almacen() and public.puede_cargar(),
  'comercial + almacén: registra la carga y clientes, pero no edita misiones');
select pg_temp.verificar(public.solo_clientes_propios(), 'comercial + almacén sigue viendo solo sus clientes');
update public.misiones set notas = 'cambio-no-permitido-12';
reset role;
select pg_temp.verificar(not exists (select 1 from public.misiones where notas = 'cambio-no-permitido-12'),
  'comercial + almacén no puede modificar misiones');

select pg_temp.como(:'solo');
set role authenticated;
select pg_temp.verificar(public.solo_clientes_propios() and not public.puede_cargar(),
  'comercial solo: ve solo sus clientes y no registra carga');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(not public.solo_clientes_propios(), 'administrador + comercial ve todo');
-- Sumar gerencia a un comercial le abre todos los clientes.
select public.guardar_personal(:'solo', 'Sara Comercial', array['comercial', 'gerencia'], true) \g /dev/null
reset role;
select pg_temp.como(:'solo');
set role authenticated;
select pg_temp.verificar(not public.solo_clientes_propios(), 'comercial + gerencia ve todos los clientes');
reset role;

-- ---------- Comercial por cliente ----------
select pg_temp.como(:'adm');
set role authenticated;
update public.clientes set comercial_id = :'logcom' where razon_social = 'Cliente de Luis';
select public.guardar_personal(:'logcom', 'Luis Mixto', array['logistica', 'almacen'], true) \g /dev/null
reset role;
select pg_temp.verificar(
  (select comercial_id is null from public.clientes where razon_social = 'Cliente de Luis'),
  'si deja de tener perfil comercial, sus clientes quedan sin asignar');

-- ---------- Seguridad ----------
select pg_temp.verificar(not has_function_privilege('anon', 'public.guardar_personal(uuid, text, text[], boolean)', 'execute'),
  'un visitante sin sesión no puede cambiar perfiles');
select pg_temp.verificar(not has_function_privilege('anon', 'public.perfiles_actuales()', 'execute'),
  'un visitante sin sesión no consulta perfiles');
select pg_temp.como(:'comalm');
set role authenticated;
select pg_temp.verificar(
  pg_temp.error_de(format($$select public.guardar_personal(%L, 'X', array['administrador'], true)$$, :'comalm')) like 'Solo un administrador%',
  'nadie que no sea administrador cambia perfiles');
update public.usuarios set perfiles = '{administrador}' where id = :'comalm';
reset role;
select pg_temp.verificar((select perfiles = '{comercial,almacen}' from public.usuarios where id = :'comalm'),
  'un usuario no puede darse perfiles editando su ficha');
