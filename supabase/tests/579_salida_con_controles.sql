-- F6 (T09, T10, A18) · Portería: el crédito y el peso se resuelven por separado; una salida real con algo pendiente se registra
-- con hora, motivo y lo que faltó, no figura como autorizada y deja una alarma abierta con responsable.
-- El cálculo del crédito y de la báscula se prueba en 517; aquí se fija su resultado para probar Portería.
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

begin;
insert into auth.users (email) values ('log579@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro579@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com579@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua579@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm579@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 579', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 579' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 579', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 579', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 579') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 579') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '579PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '579ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 579', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-579', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación (como el 6273PFK): presentación hace 5 h, creada hace 4 h.
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 2, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds')
  returning id as s1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v1', :'s1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v2', :'s1') returning id as a2 \gset
update public.usuarios set perfiles = '{porteria}' where id = :'gua';
insert into public.configuracion (clave, valor) values ('erp_control_despacho', 'true') on conflict (clave) do update set valor = excluded.valor;
insert into public.configuracion (clave, valor) values ('inspeccion_obligatoria', 'false') on conflict (clave) do update set valor = excluded.valor;
create table public.control_579 (credito_requiere boolean, peso_requiere boolean);
insert into public.control_579 values (true, true);
create or replace function public.erp__control(p_asignacion uuid) returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('credito_requiere', c.credito_requiere, 'peso_requiere', c.peso_requiere, 'diferencia_kg', 240, 'margen_kg', 100,
    'credito_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'credito'),
    'peso_autorizado', exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = p_asignacion and tipo = 'peso')) from public.control_579 c $$;
create or replace function public.seguimiento_app_lista(p_asignacion uuid) returns boolean language sql stable security definer set search_path = public as 'select true';
update public.asignaciones set llegada_fabrica = now() - interval '2 hours', liberado_en = now() - interval '1 hour', liberado_motivo = 'Prueba 579' where id in (:'a1', :'a2');
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a1', 'documentos', 'Contrato en firma'), (:'a2', 'documentos', 'Contrato en firma');

-- T10 y A18: autorizar el crédito no resuelve el peso.
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select not puede_salir and faltantes = array['Autorización de crédito', 'Diferencia de peso sin resolver'] from public.porteria_camiones(null) where asignacion_id = :'a1'),
                         'con la carga cerrada, Portería muestra los dos controles pendientes, sin importes');
reset role;
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a1', 'credito', 'Cliente paga el viernes');
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select not puede_salir and faltantes = array['Diferencia de peso sin resolver'] from public.porteria_camiones(null) where asignacion_id = :'a1'),
                         'T10 y A18: con el crédito autorizado, el peso sigue abierto');

-- T09: el camión ya salió. Se registra el hecho, no una aprobación.
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'Falta: Diferencia de peso sin resolver. Si el camión ya salió%', 'sin motivo dice qué falta');
select pg_temp.verificar(not public.porteria_marcar_salida(:'a1', 'El chofer salió durante el relevo'), 'con motivo se registra como no autorizada');
reset role;
select pg_temp.verificar((select salida_porteria is not null and salida_porteria_autorizada = false and salida_porteria_por = :'gua'::uuid and salida_porteria_motivo = 'El chofer salió durante el relevo'
                                 and salida_porteria_faltaron = array['Diferencia de peso sin resolver'] from public.asignaciones where id = :'a1'), 'quedan la hora, el guardia, el motivo y lo que faltó');
select pg_temp.verificar(not exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = :'a1' and tipo = 'peso'), 'no se crea ninguna autorización ficticia');
select pg_temp.verificar((select titulo like 'Salió con controles sin resolver%579PFK' and detalle like '%Faltó: diferencia de peso sin resolver' from public.alarmas_fuentes(false)
                           where tipo = 'salida_sin_autorizacion' and ref_id = :'a1'), 'la excepción queda abierta y dice qué faltó');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set etapa = %L where id = %L', 'en_ruta', :'a1')) like '%báscula difiere 240%', 'la etapa del viaje sigue esperando la decisión sobre el peso');

-- La excepción tiene responsable y se cierra a mano.
select public.alarmas_sincronizar(true) \g /dev/null
select id as al from public.alarmas where tipo = 'salida_sin_autorizacion' and ref_id = :'a1' \gset
select pg_temp.como(:'log');
set role authenticated;
select public.alarma_tomar(:'al') \g /dev/null
select pg_temp.verificar((select tomada_por = :'log'::uuid and tomada_en is not null and resuelta_en is null from public.alarmas where id = :'al'), 'Logística la toma: responsable y hora, todavía abierta');
select public.alarma_resolver(:'al', 'Se repesó en destino y se aceptó') \g /dev/null
select pg_temp.como(:'gua');
select pg_temp.verificar((select salida is not null and registro = 'Guardia 579' and placa = '579PFK' and conductor = 'Chofer 579' and pedido is not null and motivo = 'El chofer salió durante el relevo'
    and faltaron = array['Diferencia de peso sin resolver'] and alarma_id = :'al'::uuid and responsable = 'Lucía Log' and cerrada_en is not null and cerrada_por = 'Lucía Log' and cierre = 'Se repesó en destino y se aceptó'
    from public.porteria_irregulares(30) where asignacion_id = :'a1'), 'la salida irregular conserva hora, guardia, placa, conductor, pedido, motivo, controles, alarma, responsable y cierre');
reset role;
select pg_temp.verificar((select salida_porteria_autorizada = false from public.asignaciones where id = :'a1'), 'cerrar la alarma no convierte la salida en autorizada');
reset role;

-- Al revés: con el peso autorizado, el crédito sigue abierto. Con los dos, sale en verde.
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, accion, motivo) values (:'a2', 'peso', 'recontado', 'Se recontaron los sacos');
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select faltantes = array['Autorización de crédito'] from public.porteria_camiones(null) where asignacion_id = :'a2'), 'con el peso autorizado, el crédito sigue abierto');
reset role;
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a2', 'credito', 'Cliente paga el viernes');
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select puede_salir and faltantes = '{}' from public.porteria_camiones(null) where asignacion_id = :'a2'), 'con los dos resueltos, en verde');
select pg_temp.verificar((select excepciones = array['Contrato o anticipo', 'Crédito', 'Diferencia de peso'] from public.porteria_excepciones(array[:'a2'::uuid])), 'dice qué excepciones autorizó Gerencia, sin importes');
select pg_temp.verificar(public.porteria_marcar_salida(:'a2'), 'salida autorizada, sin motivo');
reset role;
select pg_temp.verificar((select salida_porteria_faltaron is null from public.asignaciones where id = :'a2'), 'la autorizada no anota faltantes');
select pg_temp.verificar((select salida_porteria_excepciones @> array['Crédito'] and salida_porteria_datos is null from public.asignaciones where id = :'a2'), 'salió con excepción de Gerencia: queda anotado y no es irregular');

-- Sin cierre de carga y con un control pendiente: se anotan los dos.
update public.asignaciones set salida_porteria = null, salida_porteria_por = null, salida_porteria_autorizada = null, liberado_en = null, liberado_motivo = null where id = :'a2';
delete from public.erp_despacho_autorizaciones where asignacion_id = :'a2' and tipo = 'peso';
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a2')) like 'El camión no tiene la carga cerrada%', 'sin cierre de carga conserva su mensaje');
select pg_temp.verificar(not public.porteria_marcar_salida(:'a2', 'Salió antes del cierre'), 'se registra con motivo');
reset role;
select pg_temp.verificar((select salida_porteria_faltaron = array['Cierre de carga', 'Diferencia de peso sin resolver'] from public.asignaciones where id = :'a2'), 'anota el cierre y el peso');
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 579' where id = :'a2';

-- Con el control apagado, Portería funciona como antes.
update public.asignaciones set salida_porteria = null, salida_porteria_por = null, salida_porteria_autorizada = null, salida_porteria_motivo = null, salida_porteria_faltaron = null, salida_porteria_excepciones = null, salida_porteria_datos = null where id = :'a2';
delete from public.erp_despacho_autorizaciones where asignacion_id = :'a2' and tipo <> 'documentos';
update public.configuracion set valor = 'false' where clave = 'erp_control_despacho';
select pg_temp.como(:'gua');
set role authenticated;
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a2') and public.porteria_marcar_salida(:'a2'), 'control apagado: sin cambios');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria__pendientes(%L)', :'a2')) like 'permission denied%', 'la consulta interna no se llama desde fuera');
rollback;
