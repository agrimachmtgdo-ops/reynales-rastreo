-- Reservas una sola vez y pedidos cerrados que no se reabren solos (decisiones 4 y 6 de Gerencia). Datos inventados; se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return ''; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
create function pg_temp.como(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
insert into auth.users (email) values ('adm666@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('alm666@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('ger666@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.configuracion set valor = 'false'::jsonb where clave in ('lotes_bloquear_no_liberado', 'inspeccion_obligatoria');
select pg_temp.como(:'adm');
insert into public.clientes (razon_social, pais, nit_ruc) values ('Cliente 666', 'BO', '6660001') returning id as cli \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 666', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as org \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 666', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 666') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 666') returning id as ch \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Harina 666', 'terminado', 'HU', 180) returning id as hi \gset
create function pg_temp.lote(p_cod text, p_prod uuid, p_sacos int) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos)
  values (p_prod, p_cod, public.erp__hoy(), public.erp__hoy() + 90, 'saco_50', 'liberado', 'inventario_inicial', p_sacos, p_sacos * 50) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_sacos, p_sacos * 50);
  return v;
end $$;
create function pg_temp.pedido(p_cli uuid, p_prod uuid, p_dst uuid, p_sacos numeric, p_tol numeric) returns uuid language sql as $$
  insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, tolerancia_pct, entrega_hasta, confirmado_en, presentacion)
  values (p_cli, 'x', p_prod, p_dst, 'DAP', 'confirmado', p_sacos * 0.05, p_tol, public.erp__hoy() + 5, now(), 'saco_50') returning id $$;
create function pg_temp.camion(p_ped uuid, p_cli uuid, p_org uuid, p_dst uuid, p_tr uuid, p_ch uuid, p_placa text) returns uuid language plpgsql as $$
declare e uuid; m uuid; v uuid; a uuid;
begin
  insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
  values (p_ped, (select coalesce(max(numero), 0) + 1 from public.programa_envios where pedido_id = p_ped), 3.5, public.erp__hoy(), public.erp__hoy() + 3, 'pendiente', 1) returning id into e;
  insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (p_cli, p_org, p_dst, e) returning id into m;
  insert into public.vehiculos (transportista_id, placa) values (p_tr, p_placa) returning id into v;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (m, p_tr, p_ch, v, 1) returning id into a;
  return a;
end $$;
-- Sacos de un lote: reservados/disponibles/en carga.
create function pg_temp.est(p uuid) returns text language sql as $$
  select concat_ws('/', (reservado_kg / 50)::int, (disponible_kg / 50)::int, (en_carga_kg / 50)::int) from public.exi__lotes(array[p]) $$;
create function pg_temp.reservar(p_ped uuid, n int, p_uid text default null, p_lote uuid default null) returns jsonb language sql as $$
  select public.exi_reservar(jsonb_strip_nulls(jsonb_build_object('pedido_id', p_ped, 'cantidad', n, 'uid', p_uid, 'lote_id', p_lote))) $$;
create function pg_temp.cargar(p_asig uuid, p_lote uuid, n int, p_uid text) returns jsonb language sql as $$
  select public.cargar_lotes_camion(p_asig, jsonb_build_array(jsonb_build_object('lote_id', p_lote, 'cantidad', n)), p_uid) $$;

select pg_temp.verificar(not (select proteger_reservas from public.exi_politica), 'la migración deja apagada la protección de reservas');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.exi_solicitudes', 'select') and not has_table_privilege('authenticated', 'public.pedidos_reaperturas', 'select')
  and not has_function_privilege('authenticated', 'public.exi__bloquear_venta(uuid)', 'execute') and not has_function_privilege('anon', 'public.reabrir_pedido(uuid,text)', 'execute'), 'tablas y funciones internas cerradas');

-- ═════ Todo lo de reservas, con la protección apagada y encendida ═════
select pg_temp.lote('HU-666-1', :'hi', 200) as l1 \gset
select pg_temp.lote('HU-666-2', :'hi', 200) as l2 \gset
savepoint inicio;
\set vuelta apagada
\ir apoyo/666_reservas_una_vez.sql
rollback to inicio;
update public.exi_politica set proteger_reservas = true;
\set vuelta encendida
\ir apoyo/666_reservas_una_vez.sql
rollback to inicio;

-- ═════ Pedido cerrado: quitar la carga no revive la reserva ═════
select pg_temp.pedido(:'cli', :'hi', :'dst', 70, 0) as pa \gset
select pg_temp.camion(:'pa', :'cli', :'org', :'dst', :'tr', :'ch', '666AAA') as aa \gset
select pg_temp.como(:'alm');
select pg_temp.reservar(:'pa', 70, 'uid-666-cierre', :'l1') as r \gset
select id as res from public.exi_reservas where pedido_id = :'pa' \gset
select pg_temp.cargar(:'aa', :'l1', 70, 'uid-666-carga-1') as r \gset
select pg_temp.verificar((select estado = 'consumida' from public.exi_reservas where id = :'res') and pg_temp.est(:'l1') = '0/130/70', 'los 70 reservados están en el camión');
-- Pedido abierto: como siempre, quitar la carga devuelve los sacos a su reserva.
savepoint abierto;
select public.quitar_lote((select id from public.cargas_lote where asignacion_id = :'aa'));
select pg_temp.verificar((select estado = 'activa' and consumido_kg = 0 from public.exi_reservas where id = :'res') and pg_temp.est(:'l1') = '70/130/0', 'pedido abierto: quitar la carga devuelve los 70 a su reserva');
rollback to abierto;
-- Cancelado, cumplido sin cierre formal y cerrado: ninguno revive.
create function pg_temp.cierre(p_ped uuid, p_estado text, p_formal boolean) returns void language sql as $$
  update public.pedidos set estado = p_estado, cerrado_en = case when p_formal then now() end, cierre_motivo = case when p_formal then 'otro' end where id = p_ped $$;
create function pg_temp.sin_revivir(p_ped uuid, p_res uuid, p_lote uuid, p_asig uuid) returns boolean language plpgsql as $$
begin
  perform public.quitar_lote((select id from public.cargas_lote where asignacion_id = p_asig));
  -- Tocar después el pedido tampoco cambia nada.
  update public.pedidos set actualizado_en = now() where id = p_ped;
  return (select estado = 'liberada' and consumido_kg = 0 and liberado_kg = 3500 from public.exi_reservas where id = p_res) and pg_temp.est(p_lote) = '0/200/0'
     and (select count(*) = 1 from public.exi_eventos where reserva_id = p_res and accion = 'liberada' and kg = 3500 and motivo like 'Se quitó la carga con la venta cerrada%' and usuario_id is not null)
     and (select sum(kg) = 0 and count(*) = 2 from public.exi_consumos where reserva_id = p_res);
end $$;
savepoint x; select pg_temp.cierre(:'pa', 'cancelado', false); select pg_temp.verificar(pg_temp.sin_revivir(:'pa', :'res', :'l1', :'aa'), 'pedido cancelado: los 70 vuelven a disponible, la reserva no revive y queda anotado quién'); rollback to x;
savepoint x; select pg_temp.cierre(:'pa', 'cumplido', false); select pg_temp.verificar(pg_temp.sin_revivir(:'pa', :'res', :'l1', :'aa'), 'pedido cumplido: la reserva tampoco revive'); rollback to x;
select pg_temp.cierre(:'pa', 'cumplido', true);
select pg_temp.verificar(pg_temp.sin_revivir(:'pa', :'res', :'l1', :'aa'), 'pedido cerrado con lo entregado: la reserva no revive');

-- Reapertura: expresa, con motivo y por quien corresponde. La reserva, aparte.
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_pedido(%L, ''Falta una carga por llevar'')', :'pa')) like '42501%', 'Almacén no reabre un pedido');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_reserva_reabrir(%L, null, ''Vuelve la carga pendiente'')', :'res')) like '%El pedido está cerrado%', 'con el pedido cerrado no se reabre su reserva');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_pedido(%L, ''corto'')', :'pa')) like '%al menos 10 letras%', 'el motivo es obligatorio');
select public.reabrir_pedido(:'pa', 'El cliente pidió completar su carga');
select pg_temp.verificar((select estado = 'confirmado' and cerrado_en is null and cierre_motivo is null from public.pedidos where id = :'pa')
  and (select usuario_id = :'ger' and estado_anterior = 'cumplido' and cerrado_en_anterior is not null and cierre_motivo_anterior = 'otro' from public.pedidos_reaperturas where pedido_id = :'pa' and clase = 'reapertura'),
  'gerencia lo reabre: queda quién, cuándo, por qué y el cierre anterior');
select pg_temp.verificar((select estado = 'liberada' from public.exi_reservas where id = :'res') and pg_temp.est(:'l1') = '0/200/0', 'reabrir el pedido no revive la reserva');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_pedido(%L, ''Otra vez por si acaso'')', :'pa')) like '%ya está abierto%', 'un pedido abierto no se reabre dos veces');
select pg_temp.como(:'alm');
select public.exi_reserva_reabrir(:'res', 40, 'Vuelve la carga pendiente', 'uid-666-reabrir') as v \gset
select public.exi_reserva_reabrir(:'res', 40, 'Vuelve la carga pendiente', 'uid-666-reabrir') as v2 \gset
select pg_temp.verificar((:'v2'::jsonb ->> 'repetida')::boolean and (select estado = 'activa' and liberado_kg = 1500 from public.exi_reservas where id = :'res') and pg_temp.est(:'l1') = '40/160/0', 'la reserva se reabre aparte, en 40, y el reintento no la repite');
select pg_temp.verificar((select count(*) = 1 from public.exi_eventos where reserva_id = :'res' and motivo = 'Reserva reabierta: Vuelve la carga pendiente' and usuario_id = :'alm'), 'queda quién reabrió la reserva y por qué');
select pg_temp.reservar(:'pa', 30, null, :'l2') as r \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_reserva_reabrir(%L, 1, ''Vuelve la carga pendiente'')', :'res')) like '%Solo se pueden reabrir 0 sacos%', 'reabrir la reserva no pasa lo que pide el pedido');
select pg_temp.pedido(:'cli', :'hi', :'dst', 10, 0) as pc \gset
update public.pedidos set estado = 'cancelado' where id = :'pc';
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_pedido(%L, ''El cliente se arrepintió'')', :'pc')) like '%cancelado no se reabre%', 'un pedido cancelado no se reabre: se hace otro');

-- El recálculo automático no reabre un pedido cumplido: deja un aviso, una sola vez.
select pg_temp.pedido(:'cli', :'hi', :'dst', 10, 0) as pd \gset
update public.pedidos set estado = 'cumplido' where id = :'pd';
select public.recalcular_estado_pedido(:'pd'); select public.recalcular_estado_pedido(:'pd');
select pg_temp.verificar((select estado = 'cumplido' from public.pedidos where id = :'pd') and (select count(*) = 1 from public.pedidos_reaperturas where pedido_id = :'pd' and clase = 'aviso'), 'el recálculo no reabre un pedido cumplido y avisa una vez');
select pg_temp.verificar(jsonb_array_length(public.pedido_reaperturas(:'pd') -> 'historial') = 1 and (public.pedido_reaperturas(:'pd') ->> 'puede')::boolean, 'la ficha del pedido lee el aviso y quién puede reabrir');

-- Venta local: anular una nota cargada devuelve los kilos a disponible y su reserva queda liberada.
select tercero_id as ter from public.clientes where id = :'cli' \gset
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.vl_notas (codigo, numero, unidad_id, tercero_id, modalidad, forma_pago, estado, fecha, total_lista, total) values ('NV-666', 666001, :'yac', :'ter', 'retiro', 'contado', 'lista', public.erp__hoy(), 1000, 1000) returning id as nota \gset
insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe) values (:'nota', 1, :'hi', 'saco_50', 50, 20, 50, 50, 0, 1000) returning id as lin \gset
select public.exi_reservar(jsonb_build_object('linea_id', :'lin', 'cantidad', 20, 'lote_id', :'l2', 'uid', 'uid-666-nota')) as r \gset
select public.exi_reservar(jsonb_build_object('linea_id', :'lin', 'cantidad', 20, 'lote_id', :'l2', 'uid', 'uid-666-nota')) as r \gset
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 1000 from public.exi_reservas where linea_id = :'lin'), 'el reintento de una reserva de nota de venta tampoco duplica');
select public.vl_cargar(:'nota', jsonb_build_array(jsonb_build_object('linea_id', :'lin', 'lote_id', :'l2', 'sacos', 20)));
select public.vl_nota_anular(:'nota', 'Compra desistida');
select pg_temp.verificar((select bool_and(estado = 'liberada' and consumido_kg = 0) from public.exi_reservas where linea_id = :'lin') and pg_temp.est(:'l2') = '30/170/0', 'anular la nota devuelve los 20 a disponible y su reserva no queda viva');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_reserva_reabrir((select id from public.exi_reservas where linea_id = %L), null, ''Vuelve el comprador'')', :'lin')) like '%nota de venta no se reabre%', 'la reserva de una nota cerrada no se reabre');

-- ═════ Comprobación antes de encender ═════
select pg_temp.como(:'alm');
select pg_temp.verificar(public.exi_proteccion_revisar() is null, 'la comprobación no se muestra a Almacén');
select pg_temp.lote('HU-666-3', (select id from public.productos where id = :'hi'), 50) as l3 \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias) values ('Torta 666', 'terminado', 'TX', 180) returning id as tx \gset
select pg_temp.lote('TX-666-1', :'tx', 50) as lt \gset
select pg_temp.pedido(:'cli', :'tx', :'dst', 50, 0) as pe \gset
select pg_temp.pedido(:'cli', :'tx', :'dst', 20, 0) as pf \gset
select pg_temp.reservar(:'pe', 40) as r \gset
select pg_temp.camion(:'pf', :'cli', :'org', :'dst', :'tr', :'ch', '666FFF') as af \gset
update public.asignaciones set toneladas_cargadas = 1 where id = :'af';
select pg_temp.como(:'ger');
select public.exi_proteccion_revisar() as v \gset
select pg_temp.verificar((:'v'::jsonb ->> 'protegido')::boolean = false and exists (select 1 from jsonb_array_elements(:'v'::jsonb -> 'cargas') c where c ->> 'placa' = '666FFF' and (c ->> 'por_cargar_kg')::numeric = 1000 and (c ->> 'libre_kg')::numeric = 500 and (c ->> 'de_otros_kg')::numeric = 2000),
  'avisa el camión que chocaría: le faltan 20 sacos, libres hay 10 y 40 son de otra venta');
select pg_temp.como(:'alm'); select public.cargar_lote_producido(:'af', :'lt', 20); select pg_temp.como(:'ger');
select public.exi_proteccion_revisar() as v \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'v'::jsonb -> 'lotes') c where c ->> 'lote' = 'TX-666-1' and (c ->> 'reservado_kg')::numeric = 2000 and (c ->> 'falta_kg')::numeric = 500)
  and not exists (select 1 from jsonb_array_elements(:'v'::jsonb -> 'cargas') c where c ->> 'placa' = '666FFF'), 'avisa el lote sobreasignado: 40 reservados y solo 30 en planta');
select pg_temp.verificar(not (select proteger_reservas from public.exi_politica), 'revisar no enciende la protección');
rollback;
