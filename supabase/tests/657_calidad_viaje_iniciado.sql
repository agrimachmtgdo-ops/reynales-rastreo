-- Con «Calidad obligatoria» encendida (solo en esta prueba), un camión «cargado» que no pasó por la puerta dice qué lote falta y deja anotar el motivo (T09).
-- Antes: Portería lo mostraba en verde y sin faltantes, la base rechazaba la salida y la pantalla no ofrecía escribir el motivo.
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
insert into auth.users (email) values ('log657@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro657@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com657@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua657@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm657@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 657', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 657' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 657', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 657', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 657') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 657') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '657PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '657ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 657', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-657', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación: presentación hace 5 h, creada hace 4 h.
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
create or replace function public.seguimiento_app_lista(p_asignacion uuid) returns boolean language sql stable security definer set search_path = public as 'select true';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
  values (:'prod', 'L-657', current_date - 30, (now() at time zone 'America/La_Paz')::date + 5, 'saco_50', 'liberado', 'inventario_inicial', 100, 5000, 'Nave 1') returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 100, 5000);
update public.asignaciones set llegada_fabrica = now() - interval '3 hours' where id = :'a1';

select pg_temp.verificar(not public.exi_calidad_obligatoria(), 'el control viene apagado');

-- Un lote en análisis, la carga cerrada y el chofer que ya pulsó «Iniciar viaje» dentro de la planta.
update public.configuracion set valor = 'false' where clave = 'erp_control_despacho';
update public.lotes_producidos set estado = 'en_analisis' where id = :'lote';
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a1', 'documentos', 'Contrato en firma');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'lote', 20) \g /dev/null
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 657' where id = :'a1';
select public.aplicar_etapa(:'a1', 'cargado', 'chofer', now() - interval '20 minutes', '{}') \g /dev/null
select pg_temp.verificar((select etapa = 'cargado' and salida_porteria is null from public.asignaciones where id = :'a1'), 'el camión está «cargado» y sin marca de puerta');
savepoint cargado;

-- Apagado: igual que hoy.
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select puede_salir and faltantes = '{}' from public.porteria_camiones(null) where asignacion_id = :'a1') and public.porteria_marcar_salida(:'a1'), 'con el control apagado sale sin motivo');
reset role;
rollback to cargado; reset role;

-- Encendido.
update public.exi_politica set calidad_obligatoria = true;
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select not puede_salir and faltantes = array['Calidad: lote L-657 en análisis'] from public.porteria_camiones(null) where asignacion_id = :'a1'), 'Portería dice qué falta y no lo muestra en verde');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'Falta: Calidad: lote L-657%escriba el motivo%', 'sin motivo se pide el motivo, no un rechazo sin salida');
select pg_temp.verificar(not public.porteria_marcar_salida(:'a1', 'Se fue sin pasar por la garita'), 'con motivo queda como salida sin autorización');
reset role;
select pg_temp.verificar((select salida_porteria is not null and not salida_porteria_autorizada and salida_porteria_faltaron = array['Calidad: lote L-657 en análisis'] from public.asignaciones where id = :'a1'), 'con lo que faltaba');
rollback to cargado; reset role;

-- Encendido y con el lote liberado: sale en verde.
update public.exi_politica set calidad_obligatoria = true;
update public.lotes_producidos set estado = 'liberado' where id = :'lote';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1') and public.porteria_marcar_salida(:'a1'), 'con el lote liberado sale autorizado');
reset role;
rollback to cargado; reset role;

-- El control de crédito y peso no cambia: sigue viéndose solo antes de iniciar el viaje.
update public.configuracion set valor = 'true' where clave = 'erp_control_despacho';
select pg_temp.verificar(public.porteria__pendientes(:'a1') = '{}', 'crédito y peso no se agregan a un viaje iniciado');
-- En ruta el producto ya no está en planta. Desde 20280820000100, con el control encendido y el lote sin liberar, la puerta pide el motivo: no se da por autorizada.
update public.configuracion set valor = 'false' where clave = 'erp_control_despacho';
update public.exi_politica set calidad_obligatoria = true;
select public.aplicar_etapa(:'a1', 'en_ruta', 'sistema', now() - interval '10 minutes', '{}') \g /dev/null
select pg_temp.como(:'gua'); set role authenticated;
select to_regclass('public.salidas_irregulares') is not null as con_salidas \gset
\if :con_salidas
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'Falta: Calidad: lote L-657%' and not public.porteria_marcar_salida(:'a1', 'Se fue antes de marcar la puerta'), 'en ruta y sin liberar queda sin autorización');
\else
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1') and public.porteria_marcar_salida(:'a1'), 'en ruta no se pide motivo');
\endif
reset role;
rollback;
