-- Programa · Entrega 1: filtro del comercial (C1), permisos de camiones (A7), cierre con peso real (A6)
-- y misión del envío cancelado (M3).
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
insert into auth.users (email) values ('adm251@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, rol = 'administrador', perfiles = array['administrador'] where id = :'adm';
insert into auth.users (email) values ('ger251@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, rol = 'gerencia', perfiles = array['gerencia'] where id = :'ger';
insert into auth.users (email) values ('log251@reynales.test') returning id as log \gset
update public.usuarios set activo = true, rol = 'despacho', perfiles = array['logistica'] where id = :'log';
insert into auth.users (email) values ('com251a@reynales.test') returning id as coma \gset
insert into auth.users (email) values ('com251b@reynales.test') returning id as comb \gset
select pg_temp.como(:'adm');
set role authenticated;
select public.registrar_personal('com251a@reynales.test', 'Comercial A 251', 'comercial') \g /dev/null
select public.registrar_personal('com251b@reynales.test', 'Comercial B 251', 'comercial') \g /dev/null
reset role;
update public.usuarios set perfiles = array['comercial'] where id in (:'coma', :'comb');

insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente A 251', 'PE', :'coma') returning id as cla \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente B 251', 'BO', :'comb') returning id as clb \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 251') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 251a', '25101', '+59170025101') returning id as c1 \gset
insert into public.conductores (transportista_id, nombre, ci, telefono) values (:'t1', 'Chofer 251b', '25102', '+59170025102') returning id as c2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '251AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '251BBB') returning id as v2 \gset

-- Pedido de cada cliente: 58 t en un envío de 2 camiones (A) y 29 t en un envío (B).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'cla', 'orden_compra', 'OC-251A', 'producto', 'Maní',
  'toneladas', 58, 'entrega_hasta', '2027-01-31', 'destino_id', :'puno', 'incoterm', 'CPT')) as pa \gset
select public.guardar_pedido(null, jsonb_build_object('cliente_id', :'clb', 'orden_compra', 'OC-251B', 'producto', 'Maní',
  'toneladas', 29, 'entrega_hasta', '2027-01-31', 'destino_id', :'puno', 'incoterm', 'CPT')) as pb \gset
select public.confirmar_pedido(:'pa') \g /dev/null
select public.confirmar_pedido(:'pb') \g /dev/null
select public.guardar_programa(:'pa', '[{"toneladas": 58, "entrega": "2027-01-15", "carga": "2027-01-12"}]'::jsonb) \g /dev/null
select public.guardar_programa(:'pb', '[{"toneladas": 29, "entrega": "2027-01-20", "carga": "2027-01-17"}]'::jsonb) \g /dev/null
select public.confirmar_programa(:'pa') \g /dev/null
select public.confirmar_programa(:'pb') \g /dev/null
reset role;
select id as ea from public.programa_envios where pedido_id = :'pa' \gset
select id as eb from public.programa_envios where pedido_id = :'pb' \gset

-- ---------- C1: el comercial ve solo sus clientes en el Programa ----------
select pg_temp.como(:'coma');
set role authenticated;
select pg_temp.verificar((select count(*) from public.resumen_programa('2027-01-01', '2027-01-31') where pedido_id = :'pa') = 1,
  'el comercial A ve el envío de su cliente');
select pg_temp.verificar((select count(*) from public.resumen_programa('2027-01-01', '2027-01-31') where pedido_id = :'pb') = 0,
  'el comercial A NO ve el envío del cliente de B');
select pg_temp.verificar((select count(*) from public.resumen_programa(null, null, :'eb')) = 0,
  'el comercial A tampoco abre la ficha del envío ajeno');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar((select count(*) from public.resumen_programa('2027-01-01', '2027-01-31') where pedido_id in (:'pa', :'pb')) = 2,
  'logística sigue viendo todos los envíos');
reset role;

-- ---------- Misión del envío A con 2 camiones ----------
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_requerimiento(:'ea', 2, '2027-01-12 07:00-04') \g /dev/null
select public.pedir_camiones(:'ea', :'t1', 2) as s1 \gset
select public.responder_solicitud(:'s1', 2) \g /dev/null
select public.crear_mision_envio(:'ea', :'fab') as m1 \gset
select public.agregar_camion_solicitud(:'s1', :'c1', :'v1') as a1 \gset
select public.agregar_camion_solicitud(:'s1', :'c2', :'v2') as a2 \gset

-- ---------- A7: sin UPDATE directo del peso ----------
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set toneladas_cargadas = 31 where id = %L', :'a1')) like 'permission denied%',
  'logística no escribe toneladas_cargadas directo (debe usar la balanza)');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set etapa = %L where id = %L', 'entregado', :'a1')) like 'permission denied%',
  'logística no cambia la etapa directo');
select pg_temp.verificar(coalesce(pg_temp.error_de(format('update public.asignaciones set toneladas_declaradas = 29 where id = %L', :'a1')), '') not like 'permission denied%',
  'toneladas_declaradas (tramo 2) sigue con permiso de edición desde el panel (la regla del tramo la valida)');
-- Camión 1 pesado en balanza; camión 2 con peso previsto (sin ticket).
select public.registrar_balanza(:'a1', 'TK-251', null, null, 29) \g /dev/null
reset role;
update public.asignaciones set toneladas_cargadas = 29 where id = :'a2';  -- previsto, como en «Nueva misión»
do $$
declare a uuid;
begin
  for a in select id from public.asignaciones where mision_id = (select id from public.misiones where envio_id = (select id from public.programa_envios where numero = 1 and pedido_id = (select id from public.pedidos where orden_compra = 'OC-251A'))) loop
    perform public.aplicar_etapa(a, 'cargado', 'chofer', now());
    perform public.aplicar_etapa(a, 'en_ruta', 'chofer', now());
    perform public.aplicar_etapa(a, 'entregado', 'chofer', now());
  end loop;
end $$;

-- ---------- A6: el peso previsto no cierra el envío ----------
select pg_temp.verificar((select etapa from public.misiones where id = :'m1') = 'entregado', 'la misión llegó');
select pg_temp.verificar((select estado from public.programa_envios where id = :'ea') = 'en_curso',
  'un camión sin ticket deja el envío «en curso» (no cumplido)');
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'en_ejecucion', 'el pedido no se cierra');

-- Cerrar con peso previsto: solo administrador o gerencia, con causa.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_envio_peso_previsto(%L, %L)', :'ea', 'balanza rota')) like 'Solo el administrador o gerencia%',
  'logística no cierra con peso previsto');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_envio_peso_previsto(%L, %L)', :'ea', ' ')) like 'Escriba la causa%',
  'la causa es obligatoria');
reset role;

-- Registrar la balanza del camión 2 cierra el envío y el pedido.
begin;  -- se deshace al final: el mismo caso sigue abajo con el cierre de gerencia
select pg_temp.como(:'log');
set role authenticated;
select public.registrar_balanza(:'a2', 'TK-252', null, null, 28.9) \g /dev/null
reset role;
select pg_temp.verificar((select estado from public.programa_envios where id = :'ea') = 'cumplido',
  'con los dos tickets el envío queda «cumplido»');
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'cumplido',
  'el pedido queda «cumplido» con 57,9 t pesadas de 58 (tolerancia 3 %)');
rollback;

-- O gerencia lo cierra con peso previsto.
select pg_temp.como(:'ger');
set role authenticated;
select public.cerrar_envio_peso_previsto(:'ea', 'La balanza no funcionó ese día') \g /dev/null
reset role;
select pg_temp.verificar((select estado from public.programa_envios where id = :'ea') = 'cumplido',
  'gerencia cierra el envío con peso previsto');
select pg_temp.verificar((select cierre_previsto_causa is not null and cierre_previsto_por = :'ger' from public.programa_envios where id = :'ea'),
  'queda registrado quién y por qué');
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'cumplido', 'el pedido se cierra con lo previsto');
select pg_temp.verificar(public.toneladas_despachadas_envio(:'ea') = 58, 'despachadas = 29 pesadas + 29 previstas');

-- ---------- M3: cancelar el envío B cancela su misión sin camiones ----------
select pg_temp.como(:'log');
set role authenticated;
select public.guardar_requerimiento(:'eb', 1, '2027-01-17 07:00-04') \g /dev/null
select public.crear_mision_envio(:'eb', :'fab') as mb \gset
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select public.cancelar_envio(:'eb', 'cliente', 'El cliente lo anuló') \g /dev/null
reset role;
select pg_temp.verificar((select estado from public.programa_envios where id = :'eb') = 'cancelado', 'el envío B quedó cancelado');
select pg_temp.verificar((select etapa from public.misiones where id = :'mb') = 'cancelado', 'su misión sin camiones también se canceló');
select pg_temp.verificar(public.mision_de_envio(:'eb') is null, 'el envío cancelado ya no tiene misión viva');
