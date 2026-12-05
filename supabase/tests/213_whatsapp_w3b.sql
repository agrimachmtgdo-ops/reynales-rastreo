-- W3b: contactos del cliente, unión automática por número, clasificar y archivar.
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
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as ron from public.usuarios where nombre = 'Ronald' \gset

select pg_temp.verificar((select count(*) >= 1 from public.clientes_contactos where origen = 'catalogo' and principal),
                         'el contacto y WhatsApp del catálogo pasan a contacto principal');
select pg_temp.verificar((select count(*) = 0 from public.wa_conversaciones w join public.clientes_contactos k on public.wa_mismo_numero(k.telefono, w.telefono)
                           where w.cliente_id is null),
                         'las conversaciones con números de contactos quedan unidas a su cliente');

-- Clientes de prueba: uno sin comercial y otro de Rosalia.
insert into public.clientes (razon_social, pais) values ('Cliente W3b libre', 'BO'), ('Cliente W3b de Rosalia', 'PE');
update public.clientes set comercial_id = :'ros' where razon_social = 'Cliente W3b de Rosalia';
select id as libre from public.clientes where razon_social = 'Cliente W3b libre' \gset
select id as derosa from public.clientes where razon_social = 'Cliente W3b de Rosalia' \gset
-- Una conversación que ya existía con un número que después será contacto.
insert into public.wa_conversaciones (telefono, nombre_perfil) values ('59170099887', 'Compras Libre');
-- Isabel solo como comercial durante la prueba (con logística editaría todos los clientes).
create temp table _perfiles as select perfiles from public.usuarios where id = :'isa';
update public.usuarios set perfiles = '{comercial}' where id = :'isa';
create temp table _k (clave text primary key, id uuid);
select set_config('w3b.derosa', :'derosa', false) \g /dev/null
grant select, insert on _k to authenticated;

-- Isabel (comercial) agrega contactos al cliente sin comercial.
select pg_temp.como(:'isa');
set role authenticated;
insert into _k select 'a', public.cliente_contacto_guardar(:'libre', null, 'Ana Rojas', 'Compras', '+591 700 11 223', null, false);
insert into _k select 'b', public.cliente_contacto_guardar(:'libre', null, 'Beto Paz', null, '70099887', null, false);
do $$ begin
  perform public.cliente_contacto_guardar(current_setting('w3b.derosa')::uuid, null, 'X', null, '+51 900 000 001', null, false);
  raise exception 'FALLÓ: comercial cambió contactos de un cliente ajeno';
exception when insufficient_privilege then raise notice 'ok - el comercial no cambia contactos de clientes ajenos';
end $$;
do $$ begin
  perform public.cliente_contacto_guardar((select id from public.clientes where razon_social = 'Cliente W3b libre'), null, 'Repetido', null, '59170011223', null, false);
  raise exception 'FALLÓ: el mismo número en dos contactos';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - un número es contacto de un solo cliente';
end $$;
reset role;
select pg_temp.verificar((select principal and telefono = '59170011223' from public.clientes_contactos where id = (select id from _k where clave = 'a')),
                         'el primer contacto queda como principal y el teléfono solo con dígitos');
select pg_temp.verificar((select cliente_id = :'libre' and tipo_contacto = 'cliente' and unida_por_contacto_en is not null
                            from public.wa_conversaciones where telefono = '59170099887'),
                         'al agregar el contacto se une la conversación que ya existía (número sin código de país)');

-- Escribe un número que ya es contacto: la conversación nueva se une sola y va al comercial del cliente.
insert into public.clientes_contactos (cliente_id, nombre, telefono, principal) values (:'derosa', 'Carla de Rosalia', '51955000111', true);
insert into public.wa_conversaciones (telefono, nombre_perfil) values ('59170011223', 'Ana');
insert into public.wa_conversaciones (telefono, nombre_perfil) values ('51955000111', 'Carla');
select pg_temp.verificar((select cliente_id = :'libre' and tipo_contacto = 'cliente' and unida_por_contacto_en is not null
                            from public.wa_conversaciones where telefono = '59170011223'),
                         'número de un contacto: la conversación nueva se une sola al cliente');
select pg_temp.verificar((select cliente_id = :'derosa' and asignado_a = :'ros' from public.wa_conversaciones where telefono = '51955000111'),
                         'y va al comercial del cliente');

-- Quitar el principal: pasa a otro.
select pg_temp.como(:'isa');
set role authenticated;
select public.cliente_contacto_quitar((select id from _k where clave = 'a'));
reset role;
select pg_temp.verificar((select count(*) = 1 from public.clientes_contactos where cliente_id = :'libre' and principal and nombre = 'Beto Paz'),
                         'al quitar el principal pasa al que queda');

-- Clasificar.
insert into public.wa_conversaciones (telefono, nombre_perfil, asignado_a) values ('59177700001', 'Dueño Molino', :'isa'), ('59177700002', 'Fletes Sur', :'isa'),
  ('59177700003', 'Pendiente', :'isa');
update public.wa_conversaciones set pendiente_desde = now() where telefono = '59177700003';
select pg_temp.como(:'isa');
set role authenticated;
select public.wa_clasificar((select id from public.wa_conversaciones where telefono = '59177700001'), 'cliente', :'libre');
select public.wa_clasificar((select id from public.wa_conversaciones where telefono = '59177700002'), 'proveedor');
do $$ begin
  perform public.wa_clasificar((select id from public.wa_conversaciones where telefono = '59177700002'), 'cliente');
  raise exception 'FALLÓ: cliente sin elegir cuál';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - «cliente» pide elegir el cliente';
end $$;
do $$ begin
  perform public.wa_archivar((select id from public.wa_conversaciones where telefono = '59177700003'));
  raise exception 'FALLÓ: archivó una conversación con mensaje pendiente';
exception when raise_exception then
  if sqlerrm like 'FALLÓ%' then raise; end if;
  raise notice 'ok - no archiva si hay un mensaje sin responder';
end $$;
select public.wa_archivar((select id from public.wa_conversaciones where telefono = '59177700002'));
select pg_temp.verificar((select count(*) = 0 from public.wa_inactivas()), 'el comercial no ve las inactivas para archivar en bloque');
do $$ begin
  perform public.wa_archivar_inactivas();
  raise exception 'FALLÓ: comercial archivó en bloque';
exception when insufficient_privilege then raise notice 'ok - solo administración y gerencia archivan en bloque';
end $$;
reset role;
select pg_temp.verificar((select cliente_id = :'libre' and tipo_contacto = 'cliente' from public.wa_conversaciones where telefono = '59177700001'),
                         'clasificar como cliente une la conversación');
select pg_temp.verificar((select origen = 'whatsapp' and nombre = 'Dueño Molino' from public.clientes_contactos where telefono = '59177700001'),
                         'y guarda el número como contacto del cliente');
select pg_temp.verificar((select tipo_contacto = 'proveedor' and archivada from public.wa_conversaciones where telefono = '59177700002'),
                         'proveedor y archivada');

-- Archivar en bloque las que no tienen mensajes hace más de 6 meses.
insert into public.wa_conversaciones (telefono, nombre_perfil, creado_en) values ('59177700004', 'Viejo', now() - interval '1 year');
update public.wa_conversaciones set archivada = false, pendiente_desde = null where telefono = '59177700004';
select pg_temp.como(:'ron');
set role authenticated;
select pg_temp.verificar((select (select id from public.wa_conversaciones where telefono = '59177700004') in (select public.wa_inactivas())),
                         'la conversación de hace un año aparece entre las inactivas');
select public.wa_archivar_inactivas() as n \gset
reset role;
select pg_temp.verificar(:n >= 1, 'archivar en bloque devuelve cuántas archivó');
select pg_temp.verificar((select archivada from public.wa_conversaciones where telefono = '59177700004'), 'la inactiva queda archivada (no se borra)');

-- «Cotizar» un prospecto: sus contactos pasan al cliente.
select pg_temp.como(:'isa');
set role authenticated;
select public.prospecto_guardar(null, '{"empresa":"Prospecto W3b (prueba)","nit":"777000111","pais":"Bolivia","contacto_nombre":"Eva Lima","contacto_telefono":"+591 711 22 333"}'::jsonb) as pw \gset
select public.prospecto_cotizar(:'pw') as cw \gset
reset role;
select pg_temp.verificar((select cliente_id = :'cw' and origen = 'prospecto' from public.clientes_contactos where telefono = '59171122333'),
                         'al cotizar, los contactos del prospecto pasan al cliente');

-- Permisos: anon sin acceso; nadie escribe directo.
set role anon;
do $$ begin
  perform 1 from public.clientes_contactos;
  raise exception 'FALLÓ: anon leyó contactos';
exception when insufficient_privilege then raise notice 'ok - anon sin acceso';
end $$;
reset role;
select pg_temp.como(:'isa');
set role authenticated;
do $$ begin
  insert into public.clientes_contactos (cliente_id, nombre) values ((select id from public.clientes limit 1), 'Directo');
  raise exception 'FALLÓ: escribió directo';
exception when insufficient_privilege then raise notice 'ok - nadie escribe directo en la tabla';
end $$;
reset role;
update public.usuarios set perfiles = (select perfiles from _perfiles) where id = :'isa';
select set_config('request.jwt.claims', '', false);
