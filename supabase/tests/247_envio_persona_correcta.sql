-- Corrección 1 · enviar a la persona correcta (y la corrección única de teléfonos).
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
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

-- Teléfonos al guardar.
select pg_temp.verificar(public.contacto_telefono('73355232') = '59173355232', '8 dígitos → +591');
select pg_temp.verificar(public.contacto_telefono('+591 7335 5232') = '59173355232', 'con +591 se respeta');
select pg_temp.verificar(public.contacto_telefono('+51 955 120 044') = '51955120044', 'con +51 se respeta');
select pg_temp.verificar(pg_temp.error_de($$select public.contacto_telefono('955120044')$$) like 'Parece de Perú%', '9 dígitos con 9 → pide +51');
select pg_temp.verificar(pg_temp.error_de($$select public.contacto_telefono('1234567')$$) like '%código de país%', 'número corto → pide código');
select pg_temp.verificar(public.contacto_telefono('') is null, 'vacío → sin teléfono');

insert into auth.users (email, raw_user_meta_data) values ('ger247@reynales.test', '{"nombre": "Gerente 247"}') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

insert into public.clientes (razon_social, pais, contacto, whatsapp) values ('Cliente 247 A', 'BO', 'Maribel 247', '+59176000247') returning id as a \gset
insert into public.clientes (razon_social, pais) values ('Cliente 247 B', 'BO') returning id as b \gset
select pg_temp.verificar((select count(*) = 1 and bool_and(principal and telefono = '59176000247' and nombre = 'Maribel 247')
                            from public.clientes_contactos where cliente_id = :'a'), 'cliente nuevo: su WhatsApp pasa a ser el contacto principal');

select pg_temp.como(:'ger');
set role authenticated;
select public.cliente_contacto_guardar(:'a', null, 'Saray 247', null, '76000248', null, false) as k_saray \gset
select pg_temp.verificar((select telefono from public.clientes_contactos where id = :'k_saray') = '59176000248', 'contacto guardado con +591');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cliente_contacto_guardar(%L, null, 'Luis', null, '955120044', null, false)$$, :'a'))
                         like 'Parece de Perú%', 'Perú sin código no se guarda');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cliente_contacto_guardar(%L, null, 'Otra', null, '+59176000248', null, false)$$, :'a'))
                         like '%de este cliente%', 'el mismo número dos veces en el cliente, no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cliente_contacto_guardar(%L, null, 'Saray', null, '+59176000248', null, false)$$, :'b'))
                         like 'Ese número ya es contacto de Cliente 247 A%', 'en otro cliente: no se agrega y avisa de cuál');
reset role;

insert into public.wa_conversaciones (telefono, nombre_perfil, ultimo_entrante_en) values ('59176000248', 'Saray Y', now() - interval '25 minutes') returning id as conv_saray \gset
select pg_temp.verificar((select cliente_id from public.wa_conversaciones where id = :'conv_saray') = :'a'::uuid, 'el chat de un contacto se une solo a su cliente');
insert into public.wa_conversaciones (telefono, nombre_perfil) values ('59176000247', 'Mari') returning id as conv_mari \gset
select pg_temp.verificar((select cliente_id from public.wa_conversaciones where id = :'conv_mari') = :'a'::uuid, 'número de un cliente: se une solo');

-- Unir crea el contacto con el nombre del perfil; si ya es de otro cliente, no (se pregunta).
insert into public.wa_conversaciones (telefono, nombre_perfil, ultimo_entrante_en) values ('59176000249', 'Pepe Apodo', now()) returning id as conv_pepe \gset
select pg_temp.como(:'ger');
set role authenticated;
select public.wa_unir_cliente(:'conv_pepe', :'a') \g /dev/null
select pg_temp.verificar((select nombre = 'Pepe Apodo' and origen = 'whatsapp' and not principal from public.clientes_contactos
                           where cliente_id = :'a' and telefono = '59176000249'), 'unir: el número queda como contacto con el nombre del perfil');
select pg_temp.verificar((public.wa_contacto_conversacion(:'conv_pepe') ->> 'contacto_nombre') = 'Pepe Apodo', 'la bandeja ve el contacto creado');
select public.wa_contacto_agregar(:'conv_pepe', 'José Pérez') \g /dev/null
select pg_temp.verificar((select nombre from public.clientes_contactos where cliente_id = :'a' and telefono = '59176000249') = 'José Pérez', 'el nombre se corrige');
select public.wa_unir_cliente(:'conv_pepe', :'b') \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.clientes_contactos where cliente_id = :'b' and telefono = '59176000249'),
                         'unir a otro cliente: no lo agrega solo');
select pg_temp.verificar((public.wa_contacto_conversacion(:'conv_pepe') -> 'otros') = '["Cliente 247 A"]'::jsonb, 'avisa que es contacto de otro cliente');
select pg_temp.verificar(pg_temp.error_de(format($$select public.wa_contacto_agregar(%L, 'José')$$, :'conv_pepe')) like 'Ese número ya es contacto de Cliente 247 A%',
                         'tampoco se agrega a mano: un número, un cliente');
reset role;

-- El cliente muestra el contacto principal.
update public.clientes_contactos set principal = false where cliente_id = :'a';
update public.clientes_contactos set principal = true where id = :'k_saray';
select pg_temp.verificar((select contacto = 'Saray 247' and whatsapp = '+59176000248' from public.clientes where id = :'a'),
                         'el WhatsApp suelto del cliente = contacto principal');

-- Quién pidió la cotización.
select id as cot from public.cotizaciones where numero is not null order by creado_en limit 1 \gset
update public.cotizaciones set cliente_id = :'a', contacto = 'Saray', contacto_id = null where id = :'cot';
select pg_temp.verificar((select contacto_id from public.cotizaciones where id = :'cot') = :'k_saray'::uuid, '«Saray» → el único contacto que coincide');
update public.cotizaciones set contacto = 'Nadie conocido' where id = :'cot';
select pg_temp.verificar((select contacto_id is null from public.cotizaciones where id = :'cot'), 'sin coincidencia: nadie');
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar((select count(*) filter (where pidio) = 0 from public.cotizacion_contactos_whatsapp(:'cot')), 'sin saber quién pidió: nadie marcado');
select public.cotizacion_desde_chat(:'cot', :'conv_saray') \g /dev/null
select pg_temp.verificar((select pidio and ventana_abierta from public.cotizacion_contactos_whatsapp(:'cot') where contacto_id = :'k_saray'),
                         'desde el chat: Saray marcada, con 24 h abierta');
select pg_temp.verificar((select count(*) filter (where pidio) = 1 and count(*) filter (where acepto) = 0 from public.cotizacion_contactos_whatsapp(:'cot')),
                         'una sola persona marcada; nadie aceptó todavía');
reset role;
select pg_temp.verificar((select conversacion_id from public.cotizaciones where id = :'cot') = :'conv_saray'::uuid, 'la cotización recuerda el chat');

-- anon sin acceso.
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.wa_contacto_conversacion(%L)', :'conv_pepe')) like '%permission denied%', 'anon sin acceso');
reset role;

-- Corrección única de teléfonos: 8 dígitos se corrigen; lo dudoso queda para revisar.
alter table public.clientes_contactos disable trigger clientes_contactos_principal;
insert into public.clientes_contactos (cliente_id, nombre, telefono) values (:'b', 'Sin código 247', '76000250'), (:'b', 'Perú 247', '955000247'),
  (:'b', 'Raro 247', '55000247');
alter table public.clientes_contactos enable trigger clientes_contactos_principal;
