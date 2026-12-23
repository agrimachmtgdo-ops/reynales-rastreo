-- F5 + F6 · Con Calidad obligatoria, Portería dice qué lote falta liberar, no lo autoriza aunque Gerencia haya autorizado lo comercial,
-- y si el camión ya se fue registra la salida como irregular, con su alarma. Solo corre con las dos fases aplicadas.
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
insert into auth.users (email) values ('log581@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro581@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com581@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua581@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm581@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Lucía Log', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Pedro Prod', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Carla Com', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 581', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 581' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 581', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 581', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 581') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 581') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '581PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '581ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 581', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente)
  values (:'ped', 1, 58, current_date, current_date + 3) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-581', :'env') returning id as m1 \gset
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
create or replace function public.seguimiento_app_lista(p_asignacion uuid) returns boolean language sql stable security definer set search_path = public as 'select true';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
  values (:'prod', 'L-581', current_date - 30, (now() at time zone 'America/La_Paz')::date + 5, 'saco_50', 'liberado', 'inventario_inicial', 100, 5000, 'Nave 1') returning id as lote \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'lote', 'inventario_inicial', 100, 5000);
update public.asignaciones set llegada_fabrica = now() - interval '3 hours' where id = :'a1';
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, motivo) values (:'a1', 'documentos', 'Contrato en firma'), (:'a1', 'credito', 'Cliente paga el viernes'), (:'a1', 'peso', 'Se recontaron los sacos');
select pg_temp.como(:'adm');
select public.cargar_lote_producido(:'a1', :'lote', 20) \g /dev/null
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Prueba 581' where id = :'a1';
update public.exi_politica set calidad_obligatoria = true;
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1'), 'lote liberado y vigente: puede salir');
reset role;
-- El camión queda estacionado hasta que el lote vence.
update public.lotes_producidos set vence = (now() at time zone 'America/La_Paz')::date - 1 where id = :'lote';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select not puede_salir and faltantes = array['Calidad: lote L-581 vencido'] from public.porteria_camiones(null) where asignacion_id = :'a1'), 'vencido mientras esperaba: Portería ya no lo muestra en verde, aunque crédito, peso y contrato estén autorizados');
select pg_temp.verificar(pg_temp.error_de(format('select public.porteria_marcar_salida(%L)', :'a1')) like 'Falta: Calidad: lote L-581 vencido%', 'sin motivo no se marca la salida');
savepoint espera;
select pg_temp.verificar(not public.porteria_marcar_salida(:'a1', 'Se fue sin pasar por la garita'), 'si ya se fue, se registra como no autorizada');
reset role;
select pg_temp.verificar((select salida_porteria_autorizada = false and salida_porteria_faltaron = array['Calidad: lote L-581 vencido'] from public.asignaciones where id = :'a1')
  and exists (select 1 from public.exi_eventos where lote_id = :'lote' and accion = 'salida_retenida' and motivo = 'Salió vencido'), 'queda el control incumplido en la salida y en el lote');
select pg_temp.verificar((select detalle like '%Faltó: calidad: lote l-581 vencido' from public.alarmas_fuentes(false) where tipo = 'salida_sin_autorizacion' and ref_id = :'a1'), 'y la alarma lo dice');
rollback to espera;
reset role;
update public.lotes_producidos set vence = (now() at time zone 'America/La_Paz')::date + 5, estado = 'retenido' where id = :'lote';
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select faltantes = array['Calidad: lote L-581 retenido'] from public.porteria_camiones(null) where asignacion_id = :'a1'), 'retenido después de cargar');
reset role; update public.exi_politica set calidad_obligatoria = false;
select pg_temp.como(:'gua'); set role authenticated;
select pg_temp.verificar((select puede_salir from public.porteria_camiones(null) where asignacion_id = :'a1') and public.porteria_marcar_salida(:'a1'), 'con Calidad en aviso Portería no se detiene');
reset role;
select pg_temp.verificar(exists (select 1 from public.exi_eventos where lote_id = :'lote' and accion = 'salida_retenida' and motivo = 'Salió retenido'), 'pero queda el aviso');
rollback;
