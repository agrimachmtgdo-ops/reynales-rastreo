-- Portería avisa que un lote cargado no está liberado, sin impedir la salida, y no pierde de vista al camión (C02, C01, T09, A18).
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
insert into auth.users (email) values ('log651@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro651@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com651@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua651@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm651@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 651', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 651' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 651', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 651', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 651') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 651') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '651PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '651ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 651', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-651', :'env') returning id as m1 \gset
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
  values (:'prod', 'L-651', current_date - 30, (now() at time zone 'America/La_Paz')::date + 5, 'saco_50', 'liberado', 'inventario_inicial', 100, 5000, 'Nave 1') returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 100, 5000);
update public.asignaciones set llegada_fabrica = now() - interval '3 hours' where id = :'a1';

-- El caso: Calidad en aviso (apagada), lote en análisis y carga cerrada.
update public.configuracion set valor = 'false' where clave = 'erp_control_despacho';
update public.exi_politica set calidad_obligatoria = false;
update public.lotes_producidos set estado = 'en_analisis' where id = :'lote';
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a1', 'documentos', 'Contrato en firma');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'lote', 20) \g /dev/null
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 651' where id = :'a1';
select id as salidas from (select count(*) as id from public.exi_eventos where accion = 'salida_retenida') x \gset
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select puede_salir and faltantes = '{}' from public.porteria_camiones(null) where asignacion_id = :'a1'), 'el control apagado sigue sin impedir la salida');
select pg_temp.verificar((select calidad = array['lote L-651 en análisis'] and puerta is null and viaje is null and not viaje_sin_puerta from public.porteria_avisos(array[:'a1'::uuid])), 'Portería recibe el aviso antes de dar salida');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria__avisos_calidad(%L)', :'a1')) like 'permission denied%', 'la consulta interna no se llama desde fuera');
reset role;
select pg_temp.como(:'com'); set role authenticated;
select pg_temp.verificar((select calidad = array['lote L-651 en análisis'] from public.porteria_avisos(array[:'a1'::uuid])), 'el personal del panel también lo ve en despacho');
reset role;
select set_config('request.jwt.claims', '{}', false) \g /dev/null
select pg_temp.verificar(pg_temp.error_de(format('select * from public.porteria_avisos(array[%L::uuid])', :'a1')) like 'Esta consulta es de portería%', 'sin sesión no responde');
select pg_temp.verificar(not has_function_privilege('anon', 'public.porteria_avisos(uuid[])', 'execute'), 'el público no puede llamarla');

savepoint antes;
-- La salida se registra autorizada, como hoy, y guarda el aviso.
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar(public.porteria_marcar_salida(:'a1'), 'la salida no pide motivo ni se impide');
reset role;
select pg_temp.verificar((select salida_porteria_autorizada and salida_porteria_faltaron is null and salida_porteria_datos = '{"calidad": ["lote L-651 en análisis"]}'::jsonb from public.asignaciones where id = :'a1'), 'queda constancia del aviso y no se inventa un faltante');
select pg_temp.verificar((select count(*) = :salidas + 1 from public.exi_eventos where accion = 'salida_retenida'), 'el lote conserva un solo evento de salida');
select pg_temp.verificar(not exists (select 1 from public.erp_despacho_autorizaciones where asignacion_id = :'a1' and tipo <> 'documentos'), 'no se crea ninguna autorización ficticia');
update public.lotes_producidos set estado = 'liberado' where id = :'lote';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select calidad = array['lote L-651 en análisis'] and puerta is not null and viaje is null and not viaje_sin_puerta from public.porteria_avisos(array[:'a1'::uuid])), 'liberarlo después no borra el aviso con que salió, y la marca de puerta no se cuenta como señal de viaje');
select pg_temp.verificar((select count(*) = 0 from public.porteria_irregulares(30) where asignacion_id = :'a1'), 'no aparece como salida sin autorización');
reset role;
rollback to antes; reset role;

-- Salida irregular con aviso: conserva placa, conductor y pedido, y además el aviso.
update public.asignaciones set liberado_en = null, liberado_motivo = null where id = :'a1';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar(not public.porteria_marcar_salida(:'a1', 'Salió durante el relevo'), 'irregular: con motivo');
reset role;
select pg_temp.verificar((select salida_porteria_datos ->> 'placa' = '651PFK' and salida_porteria_datos ->> 'conductor' = 'Chofer 651' and salida_porteria_datos -> 'calidad' = '["lote L-651 en análisis"]' from public.asignaciones where id = :'a1'), 'el expediente irregular suma el aviso');
rollback to antes; reset role;

-- Lote liberado: ni aviso ni dato nuevo.
update public.lotes_producidos set estado = 'liberado' where id = :'lote';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select calidad = '{}' from public.porteria_avisos(array[:'a1'::uuid])) and public.porteria_marcar_salida(:'a1'), 'liberado: sale sin aviso');
reset role;
select pg_temp.verificar((select salida_porteria_datos is null from public.asignaciones where id = :'a1'), 'sin aviso el dato queda vacío, como antes');
rollback to antes; reset role;

-- C02: el chofer inicia el viaje dentro de la planta y nadie marca la puerta.
select public.aplicar_etapa(:'a1', 'cargado', 'chofer', now() - interval '20 minutes', '{}') \g /dev/null
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select salida is null from public.porteria_camiones(null) where asignacion_id = :'a1'), '«cargado» sin marca de puerta sigue en la lista de Portería');
select pg_temp.verificar((select count(*) = 1 from public.porteria_camiones('651-PFK')), 'y se encuentra por placa');
select pg_temp.verificar((select viaje_sin_puerta and viaje is not null and puerta is null and calidad = array['lote L-651 en análisis'] from public.porteria_avisos(array[:'a1'::uuid])), 'el viaje, la puerta y el aviso se informan por separado');
reset role; savepoint viaje;
select public.aplicar_etapa(:'a1', 'en_ruta', 'sistema', now() - interval '10 minutes', '{}') \g /dev/null
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar(exists (select 1 from public.porteria_camiones(null) where asignacion_id = :'a1'), 'en ruta sin marca física: la discrepancia sigue a la vista');
select pg_temp.verificar(public.porteria_marcar_salida(:'a1'), 'el guardia todavía puede marcar la puerta');
select pg_temp.verificar((select count(*) = 1 and bool_and(salida is not null) from public.porteria_camiones(null) where asignacion_id = :'a1'), 'pasa a «Salieron hoy», una sola vez');
select pg_temp.verificar((select viaje < puerta and not viaje_sin_puerta from public.porteria_avisos(array[:'a1'::uuid])), 'cada hora se conserva: marcar la puerta no cambia la del viaje');
reset role;
rollback to viaje; reset role;
update public.eventos set ocurrido_en = now() - interval '4 days' where asignacion_id = :'a1' and etapa_nueva = 'cargado';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.porteria_camiones(null) where asignacion_id = :'a1'), 'pasados tres días deja la lista diaria');
reset role;
-- Un viaje activo sin ningún evento (falta la hora) también se muestra.
set local session_replication_role = replica;
delete from public.eventos where asignacion_id = :'a1';
set local session_replication_role = origin;
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar(exists (select 1 from public.porteria_camiones(null) where asignacion_id = :'a1'), 'sin hora de viaje, la discrepancia se muestra igual');
reset role;
rollback to antes; reset role;

-- Carga cerrada, sin llegada anotada y con la presentación de hace cinco días: antes desaparecía.
update public.solicitudes_camiones set presentacion = now() - interval '5 days' where id = :'s1';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.porteria_camiones(null) where asignacion_id in (:'a1', :'a2') and asignacion_id = :'a1')
  and not exists (select 1 from public.porteria_camiones(null) where asignacion_id = :'a2'), 'el camión con la carga cerrada no se pierde; el que nunca cargó sale de la lista');
reset role;
rollback;
