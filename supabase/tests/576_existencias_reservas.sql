-- F5 · Existencias por estado, reservas, liberación parcial, devolución y trazabilidad (T07, T08 y OP-07). Todo se deshace.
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
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
insert into auth.users (email) values ('alm576@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('ger576@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com576@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ote576@reynales.test') returning id as ote \gset
insert into auth.users (email) values ('con576@reynales.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'ote');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora');
update public.configuracion set valor = 'false'::jsonb where clave in ('lotes_bloquear_no_liberado', 'inspeccion_obligatoria');
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Cliente A 576', 'BO', :'com', '5760001') returning id as ca, tercero_id as ta \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Cliente B 576', 'BO', :'ote', '5760002') returning id as cb \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 576', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as org \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 576', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 576') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 576') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '576AAA') returning id as ve \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 576', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Torta 576', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as ex \gset

create function pg_temp.lote(p_cod text, p_prod uuid, p_sacos int, p_vence date, p_estado text default 'liberado', p_pres text default 'saco_50') returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos, nave)
  values (p_prod, p_cod, (now() at time zone 'America/La_Paz')::date, p_vence, p_pres, p_estado, 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres), 'Nave 1') returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (v, 'inventario_inicial', p_sacos, p_sacos * public.kg_por_unidad(p_pres));
  return v;
end $$;
create function pg_temp.pedido(p_cli uuid, p_prod uuid, p_dst uuid, p_sacos numeric, p_dias int) returns uuid language sql as $$
  insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, presentacion)
  values (p_cli, 'x', p_prod, p_dst, 'DAP', 'confirmado', p_sacos * 0.05, (now() at time zone 'America/La_Paz')::date + p_dias, now(), 'saco_50') returning id
$$;
-- Estado de un lote en sacos de 50 kg: físico/retenido/reservado/disponible/en carga.
create function pg_temp.est(p uuid) returns text language sql as $$
  select concat_ws('/', (saldo_kg + en_carga_kg) / 50, retenido_kg / 50, reservado_kg / 50, disponible_kg / 50, en_carga_kg / 50)::text from public.exi__lotes(array[p])
$$;
create function pg_temp.e(p uuid) returns text language sql as $$ select regexp_replace(pg_temp.est(p), '\.0+', '', 'g') $$;
create function pg_temp.reservar(p_ped uuid, p_cant int, p_lote uuid default null) returns jsonb language sql as $$
  select public.exi_reservar(jsonb_strip_nulls(jsonb_build_object('pedido_id', p_ped, 'cantidad', p_cant, 'lote_id', p_lote)))
$$;

select pg_temp.verificar(not has_table_privilege('authenticated', 'public.exi_reservas', 'select') and not has_function_privilege('authenticated', 'public.exi__liberar(uuid,numeric,text)', 'execute')
  and not has_function_privilege('anon', 'public.exi_existencias()', 'execute') and has_function_privilege('authenticated', 'public.exi_reservar(jsonb)', 'execute'), 'tablas cerradas, funciones internas cerradas y sin acceso anónimo');

-- T07 · Dos pedidos de 70 sacos sobre 100 disponibles.
select pg_temp.lote('HI-576-01', :'hi', 100, (now() at time zone 'America/La_Paz')::date + 90) as l1 \gset
select pg_temp.pedido(:'ca', :'hi', :'dst', 70, 5) as pa \gset
select pg_temp.pedido(:'cb', :'hi', :'dst', 70, 9) as pb \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.e(:'l1') = '100/0/0/100/0', 'lote liberado: todo disponible');
select pg_temp.verificar((select faltante_kg = 0 from public.exi_compromisos() where id = :'pa') and (select faltante_kg = 2000 from public.exi_compromisos() where id = :'pb'),
  'compromisos por fecha: el primero alcanza y al segundo le faltan 40 sacos por producir');
select pg_temp.reservar(:'pa', 70) as r1 \gset
select pg_temp.reservar(:'pb', 70) as r2 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'faltante_kg')::numeric = 0 and (:'r2'::jsonb ->> 'reservado_kg')::numeric = 1500 and (:'r2'::jsonb ->> 'faltante_kg')::numeric = 2000,
  'T07: el segundo reserva 30 sacos y se ve su faltante de 40');
select pg_temp.verificar(pg_temp.e(:'l1') = '100/0/100/0/0', 'T07: la reserva total se mantiene en 100');
select pg_temp.verificar((select reservado_kg = 1500 and por_reservar_kg = 2000 and faltante_kg = 2000 from public.exi_compromisos() where id = :'pb'), 'el faltante sigue visible en compromisos');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reservar(%L, 1)', :'pa')) like '%solo le falta reservar 0 sacos%', 'no se reserva más de lo que pide el pedido');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_reservar(%L)', jsonb_build_object('pedido_id', :'pb', 'cantidad', 1.5))) like '%números enteros%', 'sacos enteros');

-- Permisos.
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reservar(%L, 1)', :'pb')) like '42501%', 'Tesorería no reserva');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.reservar(%L, 1)', :'pb')) like '42501%', 'un comercial no reserva para el cliente de otro');
select pg_temp.verificar((select count(*) = 1 and bool_and(id = :'pa') from public.exi_compromisos() where id in (:'pa', :'pb')), 'el comercial solo ve los compromisos de sus clientes');
select pg_temp.verificar((select count(*) filter (where venta = 'Otra venta' and cliente is null and pedido_id is null) = 1 and count(*) = 2 from public.exi_reservas_lista('activa', null, :'l1')), 'la reserva ajena se ve sin cliente ni pedido');

-- Cargar convierte la reserva en salida, con el mismo movimiento.
select pg_temp.como(:'alm');
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (:'pa', 1, 3.5, (now() at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date + 3, 'pendiente', 1) returning id as ea \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'ca', :'org', :'dst', :'ea') returning id as ma \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'ma', :'tr', :'ch', :'ve', 1) returning id as aa \gset
select public.cargar_lote_producido(:'aa', :'l1', 40) as carga \gset
select pg_temp.verificar(pg_temp.e(:'l1') = '100/0/60/0/40', 'cargar 40: pasan de reservados a en carga y el físico no cambia');
select pg_temp.verificar((select consumido_kg = 2000 and estado = 'activa' from public.exi_reservas where pedido_id = :'pa')
  and (select count(*) = 1 and bool_and(m.asignacion_id = :'aa') from public.exi_consumos c join public.movimientos_lote m on m.id = c.movimiento_id where c.kg = 2000), 'la salida lleva la referencia de la reserva');
select public.quitar_lote(:'carga');
select pg_temp.verificar(pg_temp.e(:'l1') = '100/0/100/0/0' and (select consumido_kg = 0 from public.exi_reservas where pedido_id = :'pa'), 'quitar la carga devuelve los sacos a su reserva');
select public.cargar_lote_producido(:'aa', :'l1', 40) as carga \gset
update public.asignaciones set salida_porteria = now(), salida_porteria_por = :'alm', salida_porteria_autorizada = true where id = :'aa';
select pg_temp.verificar(pg_temp.e(:'l1') = '60/0/60/0/0', 'al salir por portería deja de ser físico, una sola vez');

-- Cargar sobre lo reservado para otra venta: avisa; con la protección encendida, no deja.
insert into public.vehiculos (transportista_id, placa) values (:'tr', '576BBB') returning id as ve2 \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cb', :'org', :'dst') returning id as mb \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'mb', :'tr', :'ch', :'ve2', 1) returning id as ab \gset
select pg_temp.verificar(pg_temp.error_de('select public.exi_politica_guardar(true)') like '42501%', 'Almacén no cambia la protección');
select pg_temp.como(:'ger'); select public.exi_politica_guardar(true); select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.cargar_lote_producido(%L, %L, 5)', :'ab', :'l1')) like '%están reservados para otra venta%', 'con la protección encendida no se carga lo reservado para otro');
select pg_temp.como(:'ger'); select public.exi_politica_guardar(false); select pg_temp.como(:'alm');
select public.cargar_lote_producido(:'ab', :'l1', 5) as carga2 \gset
select pg_temp.verificar(pg_temp.e(:'l1') = '60/0/55/0/5' and (select sin_respaldo_kg = 250 from public.exi__lotes(array[:'l1'::uuid])), 'sin protección se carga y las reservas sin respaldo quedan a la vista');
select pg_temp.verificar((select count(*) = 2 from public.exi_vinculos() where lote_id = :'l1' and caso in ('carga_sobre_reserva', 'sin_respaldo')), 'el aviso figura en Vínculos y avisos');
select public.quitar_lote(:'carga2');

-- Cancelar la venta libera solo lo no cargado.
select pg_temp.como(:'com');
select public.exi_reserva_liberar((select id from public.exi_reservas where pedido_id = :'pa'), 10, 'El cliente pide menos');
select pg_temp.verificar(pg_temp.e(:'l1') = '60/0/50/10/0', 'liberar una parte de la reserva');
update public.pedidos set cerrado_en = now(), estado = 'cumplido' where id = :'pa';
select pg_temp.verificar((select consumido_kg = 2000 and liberado_kg = 1500 and estado = 'liberada' from public.exi_reservas where pedido_id = :'pa') and pg_temp.e(:'l1') = '60/0/30/30/0', 'cerrar el pedido libera el resto y conserva los 40 cargados');
select pg_temp.como(:'ote');
select public.cancelar_pedido(:'pb', 'Prueba');
select pg_temp.verificar(pg_temp.e(:'l1') = '60/0/0/60/0', 'cancelar el pedido libera su reserva');

-- T08 · Lote retenido, liberación parcial y devolución.
select pg_temp.como(:'alm');
select pg_temp.lote('HI-576-02', :'hi', 100, (now() at time zone 'America/La_Paz')::date + 30, 'retenido') as l2 \gset
select pg_temp.pedido(:'cb', :'hi', :'dst', 200, 9) as pc \gset
select pg_temp.verificar(pg_temp.e(:'l2') = '100/100/0/0/0', 'T08: el lote retenido no ofrece nada');
select pg_temp.verificar((pg_temp.reservar(:'pc', 10, :'l2') ->> 'reservado_kg')::numeric = 0, 'T08: no se reserva de un lote retenido');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_liberar_parcial(%L, 60, %L)', :'l2', 'Muestra conforme')) like '%Para liberar falta%', 'la liberación parcial pide los mismos requisitos');
insert into public.analisis_lote (lote_id, tipo, archivos) values (:'l2', 'laboratorio', '{}');
insert into public.analisis_lote (lote_id, tipo, archivos) values (:'l2', 'planta', '{}');
select public.exi_liberar_parcial(:'l2', 60, 'Muestra conforme en 60 sacos') as ret \gset
select pg_temp.verificar(pg_temp.e(:'l2') = '100/40/0/60/0', 'T08: se liberan 60 y 40 siguen retenidos');
select pg_temp.reservar(:'pc', 90) as r3 \gset
select pg_temp.verificar((:'r3'::jsonb ->> 'reservado_kg')::numeric = 4500 and pg_temp.e(:'l2') = '100/40/60/0/0' and pg_temp.e(:'l1') = '60/0/30/30/0', 'reserva primero lo que vence antes y completa con el otro lote');
select pg_temp.verificar(public.exi_retencion_decidir(:'ret', 'liberar', 15, 'Segundo análisis conforme') = 'liberada' and pg_temp.e(:'l2') = '100/25/60/15/0', 'Calidad libera 15 más');
select pg_temp.verificar(public.exi_retencion_decidir(:'ret', 'baja', 2, 'Sacos rotos sin arreglo') = 'baja' and pg_temp.e(:'l2') = '98/23/60/15/0', 'dar de baja 2 los descuenta del lote');
select public.exi_retener(:'l2', 10, 'Humedad visible en la estiba') as ret2 \gset
select pg_temp.verificar(pg_temp.e(:'l2') = '98/33/60/5/0', 'retener una parte de un lote liberado');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_retener(%L, 100, %L)', :'l2', 'Demasiado')) like '%Solo se pueden retener 65 sacos%', 'no se retiene más de lo que hay');
-- Una baja sobre el límite espera aprobación y mientras tanto sigue retenida.
select pg_temp.lote('HI-576-03', :'hi', 1000, (now() at time zone 'America/La_Paz')::date + 200) as l3 \gset
select public.exi_retener(:'l3', 100, 'Lote mojado en la nave') as ret3 \gset
select pg_temp.verificar(public.exi_retencion_decidir(:'ret3', 'baja', null, 'Producto perdido por agua') = 'por_aprobar' and pg_temp.e(:'l3') = '1000/100/0/900/0', 'la baja grande espera aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_retencion_decidir(%L, %L, null, %L)', :'ret3', 'liberar', 'Cambio de opinión')) like '%espera aprobación%', 'no se decide dos veces');
select pg_temp.como(:'ger');
select public.aprobar_ajuste_lote((select solicitud_id from public.exi_retenciones where id = :'ret3'));
select pg_temp.verificar(pg_temp.e(:'l3') = '900/0/0/900/0', 'aprobada la baja, sale del lote y de lo retenido');

-- Venta local: reserva por producto de la nota, carga, salida y devolución.
select pg_temp.lote('EX-576-01', :'ex', 50, (now() at time zone 'America/La_Paz')::date + 100, 'liberado', 'saco_40') as l4 \gset
select id as yac from public.unidades_negocio where nombre = 'Yacuiba' \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, uso) values ('Caja 576', 'BOB', 'efectivo', 'caja', 'cobros') returning id as caja \gset
select public.vl_planta_guardar(:'yac', jsonb_build_object('caja_id', :'caja'));
select public.vl_precio_fijar(:'yac', :'ex', 100, null);
select pg_temp.como(:'com');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ta', 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'ex', 'sacos', 20)))) as nv \gset
select id as li from public.vl_lineas where nota_id = :'nv' \gset
select pg_temp.como(:'alm');
select public.exi_reservar(jsonb_build_object('linea_id', :'li', 'cantidad', 20));
select pg_temp.verificar((select reservado_kg = 800 and disponible_kg = 1200 from public.exi__lotes(array[:'l4'::uuid])) and (select unidad_id = :'yac' from public.exi_reservas where linea_id = :'li'), 'la venta local reserva con su planta');
select pg_temp.como(:'con'); select public.vl_cobrar(:'nv', '{"medio":"efectivo"}');
select pg_temp.como(:'alm');
select public.vl_cargar(:'nv', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'lote_id', :'l4', 'sacos', 20)));
select pg_temp.verificar((select en_carga_kg = 800 and reservado_kg = 0 and disponible_kg = 1200 from public.exi__lotes(array[:'l4'::uuid])), 'cargada la nota: en carga, sin salir');
select pg_temp.como(:'ger');
savepoint anular;
select public.vl_nota_anular(:'nv', 'Prueba');
select pg_temp.verificar((select en_carga_kg = 0 and reservado_kg = 0 and disponible_kg = 2000 and retenido_kg = 0 from public.exi__lotes(array[:'l4'::uuid])), 'anular antes de salir: todo vuelve a disponible');
rollback to anular;
select pg_temp.como(:'alm');
select public.vl_salida(:'nv', '2345XYZ', 'Mario Vaca');
select pg_temp.como(:'com');
select public.vl_devolucion_registrar(:'nv', jsonb_build_object('motivo', 'Sacos húmedos', 'cargas', jsonb_build_array(jsonb_build_object('carga_id', (select id from public.vl_cargas where nota_id = :'nv'), 'sacos', 6)))) as dev \gset
select pg_temp.como(:'ger'); select public.vl_devolucion_decidir(:'dev', true, null);
select pg_temp.verificar((select retenido_kg = 240 and disponible_kg = 1200 from public.exi__lotes(array[:'l4'::uuid])) and (select origen = 'devolucion' and nota like 'NV-%' from public.exi_retenciones_lista(:'l4')),
  'T08: la devolución entra identificada y retenida, no disponible');

-- Calidad y reservas son independientes. 1.000 físicos: 200 retenidos, 500 reservados para A y 300 disponibles para B.
select pg_temp.como(:'alm');
select pg_temp.lote('HI-576-10', :'hi', 1000, (now() at time zone 'America/La_Paz')::date + 90) as m1 \gset
select pg_temp.pedido(:'ca', :'hi', :'dst', 500, 3) as qa \gset
select pg_temp.pedido(:'cb', :'hi', :'dst', 1000, 4) as qb \gset
select pg_temp.reservar(:'qa', 500, :'m1');
select public.exi_retener(:'m1', 200, 'Humedad por confirmar') as mret \gset
select pg_temp.verificar(pg_temp.e(:'m1') = '1000/200/500/300/0', 'caso de Gerencia: 1.000 = 200 retenidos + 500 reservados + 300 disponibles');
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (:'qb', 1, 50, (now() at time zone 'America/La_Paz')::date, (now() at time zone 'America/La_Paz')::date + 3, 'pendiente', 1) returning id as eb \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '576CCC') returning id as ve3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cb', :'org', :'dst', :'eb') returning id as mq \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (:'mq', :'tr', :'ch', :'ve3', 1) returning id as aq \gset
-- Carga, mira los avisos y el estado, y lo deshace. Devuelve «no» si se rechaza o «sí · retenidos · de otra venta · estado».
create function pg_temp.intento(p_asig uuid, p_lote uuid, p_sacos int) returns text language plpgsql as $$
declare v text;
begin
  perform public.cargar_lote_producido(p_asig, p_lote, p_sacos);
  select 'sí ' || coalesce(sum(kg) filter (where accion = 'carga_sobre_retenido'), 0)::numeric / 50 || ' ' || coalesce(sum(kg) filter (where accion = 'carga_sobre_reserva'), 0)::numeric / 50 into v
    from public.exi_eventos where lote_id = p_lote and creado_en = now();
  if (select retenido_kg + reservado_kg + disponible_kg + en_carga_kg from public.exi__lotes(array[p_lote])) <> 50000 then v := v || ' NO CUADRA'; end if;
  raise exception using errcode = 'P0099', message = regexp_replace(v, '\.0+', '', 'g');
exception when sqlstate 'P0099' then return sqlerrm;
          when others then return 'no: ' || sqlerrm;
end $$;
create table pg_temp.caso (calidad boolean, protege boolean, sacos int, sale boolean, retenidos int, de_otra int);
insert into pg_temp.caso values
  (false, false, 200, true, 0, 0), (false, false, 300, true, 0, 0), (false, false, 400, true, 0, 100), (false, false, 800, true, 0, 500), (false, false, 900, true, 100, 500), (false, false, 1000, true, 200, 500),
  (false, true, 200, true, 0, 0), (false, true, 300, true, 0, 0), (false, true, 400, false, 0, 100), (false, true, 800, false, 0, 500), (false, true, 900, false, 100, 500), (false, true, 1000, false, 200, 500),
  (true, false, 200, true, 0, 0), (true, false, 300, true, 0, 0), (true, false, 400, true, 0, 100), (true, false, 800, true, 0, 500), (true, false, 900, false, 100, 500), (true, false, 1000, false, 200, 500),
  (true, true, 200, true, 0, 0), (true, true, 300, true, 0, 0), (true, true, 400, false, 0, 100), (true, true, 800, false, 0, 500), (true, true, 900, false, 100, 500), (true, true, 1000, false, 200, 500);
create function pg_temp.matriz(p_asig uuid, p_lote uuid, p_ger uuid, p_alm uuid) returns void language plpgsql as $$
declare c record; v text;
begin
  for c in select * from pg_temp.caso loop
    perform pg_temp.como(p_ger); perform public.exi_politica_guardar(c.protege, c.calidad); perform pg_temp.como(p_alm);
    v := pg_temp.intento(p_asig, p_lote, c.sacos);
    perform pg_temp.verificar(case when c.sale then v = format('sí %s %s', c.retenidos, c.de_otra)
        else v like 'no: Del lote %' and (v like '%retenidos por Calidad%') = (c.retenidos > 0) and (v like '%reservados para otra venta%') = (c.protege and c.de_otra > 0)
             and v like case when c.protege then '%solo se cargan 300 sacos%' else '%solo se cargan 800 sacos%' end end,
      format('%s sacos · Calidad %s · reservas %s → %s', c.sacos, case when c.calidad then 'obligatoria' else 'en aviso' end, case when c.protege then 'protegidas' else 'en aviso' end, v));
  end loop;
end $$;
select pg_temp.matriz(:'aq', :'m1', :'ger', :'alm');
select pg_temp.verificar(pg_temp.e(:'m1') = '1000/200/500/300/0', 'los intentos no dejaron rastro');
select pg_temp.verificar((select libre_kg = 15000 and propio_kg = 0 from public.exi_para_cargar(:'aq') where lote_id = :'m1'), 'la pantalla de carga ofrece solo lo libre para ese camión: 300 de 1.000');

-- Con Calidad obligatoria nada comercial, financiero ni documental la salta, ni a mano, ni en venta local, ni en Portería.
select pg_temp.como(:'ger'); select public.exi_politica_guardar(false, true); select pg_temp.como(:'alm');
select pg_temp.lote('HI-576-11', :'hi', 40, (now() at time zone 'America/La_Paz')::date + 90, 'retenido') as m2 \gset
select pg_temp.lote('EX-576-02', :'ex', 40, (now() at time zone 'America/La_Paz')::date + 90, 'en_analisis', 'saco_40') as m3 \gset
select pg_temp.lote('HI-576-12', :'hi', 40, (now() at time zone 'America/La_Paz')::date - 1) as m4 \gset
select pg_temp.lote('HI-576-13', :'hi', 40, (now() at time zone 'America/La_Paz')::date + 90) as m5 \gset
select pg_temp.verificar(pg_temp.intento(:'aq', :'m2', 5) like 'no: %retenido» y Calidad no lo liberó%' and pg_temp.intento(:'aq', :'m4', 5) like 'no: %vencido%', 'ni el lote retenido ni el vencido se cargan');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg) values (%L, %L, ''hi-576-11'', ''saco_50'', 5, 250)', :'aq', :'hi')) like '%Calidad no lo liberó%', 'escribir a mano el código de un lote retenido tampoco');
select pg_temp.como(:'com');
select public.vl_nota_registrar(jsonb_build_object('unidad_id', :'yac', 'tercero_id', :'ta', 'modalidad', 'retiro', 'forma_pago', 'contado', 'lineas', jsonb_build_array(jsonb_build_object('producto_id', :'ex', 'sacos', 10)))) as nw \gset
select id as lw from public.vl_lineas where nota_id = :'nw' \gset
select pg_temp.como(:'con'); select public.vl_cobrar(:'nw', '{"medio":"efectivo"}'); select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format('select public.vl_cargar(%L, %L)', :'nw', jsonb_build_array(jsonb_build_object('linea_id', :'lw', 'lote_id', :'m3', 'sacos', 10)))) like '%en análisis» y Calidad no lo liberó%', 'una venta cobrada no libera el producto en análisis');
select public.cargar_lote_producido(:'aq', :'m5', 10) as cm5 \gset
-- La salida mira el producto en ese momento, no el día de la carga.
savepoint salida_calidad;
savepoint conforme;
update public.asignaciones set salida_porteria = now(), salida_porteria_por = :'alm', salida_porteria_autorizada = true where id = :'aq';
select pg_temp.verificar(not exists (select 1 from public.exi_eventos where lote_id = :'m5' and accion = 'salida_retenida'), 'liberado y vigente, sale sin aviso');
rollback to conforme;
reset role; update public.lotes_producidos set vence = (now() at time zone 'America/La_Paz')::date where id = :'m5'; select pg_temp.como(:'alm');
select pg_temp.verificar(public.exi__salida_pendientes(:'aq') = '{}', 'el día de su vencimiento todavía puede salir');
update public.lotes_producidos set vence = (now() at time zone 'America/La_Paz')::date - 1 where id = :'m5';
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%HI-576-13 está vencido%', 'cargado vigente y estacionado hasta después de vencer: no sale');
select pg_temp.verificar(public.exi__salida_pendientes(:'aq') = array['Calidad: lote HI-576-13 vencido'], 'Portería recibe el lote y la causa');
insert into public.erp_despacho_autorizaciones (asignacion_id, tipo, accion, motivo, autorizado_por) values (:'aq', 'credito', null, 'Gerencia autoriza el crédito', :'ger'), (:'aq', 'peso', 'repesado', 'Gerencia acepta la diferencia', :'ger');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%está vencido%', 'una autorización comercial o de peso no reemplaza a Calidad');
savepoint irregular;
update public.asignaciones set salida_porteria = now(), salida_porteria_por = :'alm', salida_porteria_autorizada = false, salida_porteria_motivo = 'Salió sin avisar a nadie' where id = :'aq';
select pg_temp.verificar((select motivo = 'Salió vencido' and kg = 500 from public.exi_eventos where lote_id = :'m5' and accion = 'salida_retenida'), 'si ya se fue, la salida irregular se registra y queda señalada con su causa');
rollback to conforme;
select public.decidir_lote(:'m5', 'retener', 'Se revoca la liberación');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%está retenido%', 'liberación revocada después de cargar: no sale');
rollback to conforme;
select public.exi_retener(:'m5', 30, 'Muestra dudosa en el piso') as rp1 \gset
select pg_temp.verificar(public.exi__salida_pendientes(:'aq') = '{}', 'si la parte retenida está en el piso, el camión sale con lo liberado');
select public.exi_retener(:'m5', 4, 'Cuatro sacos del camión en duda') as rp2 \gset
select pg_temp.verificar((select kg = 200 and causa = 'retenido en parte' from public.exi__salida_observada(:'aq', null)), 'la parte retenida que está arriba del camión: 4 sacos');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%retenido en parte%', 'con sacos retenidos arriba, no sale');
select pg_temp.verificar((select fisico_kg = 2000 and fisico_kg = retenido_kg + reservado_kg + disponible_kg + en_carga_kg from public.exi_existencias() where lote_id = :'m5'), 'retener lo cargado no rompe el cuadre de existencias');
select pg_temp.verificar(pg_temp.error_de(format('select public.exi_retener(%L, 7, ''Más de lo que hay'')', :'m5')) like '%Solo se pueden retener 6 sacos%', 'no se retiene más de lo que existe');
select public.exi_retencion_decidir(:'rp2', 'liberar', null, 'Laboratorio conforme con la muestra');
select pg_temp.verificar(public.exi__salida_pendientes(:'aq') = '{}', 'al liberar esa parte, el camión puede salir');
rollback to conforme;
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg) values (:'aq', :'hi', 'SIN-REGISTRO', 'saco_50', 2, 100);
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%SIN-REGISTRO no está en inventario%', 'un lote que no existe en inventario no se da por bueno');
rollback to conforme;
select public.quitar_lote(:'cm5');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%no tiene lotes registrados%', 'un camión sin lotes registrados tampoco');
rollback to conforme;
select pg_temp.verificar(pg_temp.error_de(format('update public.lotes_producidos set estado = ''rechazado'' where id = %L', :'m5')) is not null, 'el producto terminado no se rechaza: se retiene y se da de baja, y retenido no sale');
rollback to salida_calidad;
select public.decidir_lote(:'m5', 'retener', 'Reclamo del laboratorio');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set salida_porteria = now(), salida_porteria_por = %L, salida_porteria_autorizada = true where id = %L', :'alm', :'aq')) like '%No puede salir: el lote HI-576-13%', 'retenido con el camión cargado: Portería no lo deja salir');
select pg_temp.como(:'ger'); select public.exi_politica_guardar(null, false); select pg_temp.como(:'alm');
savepoint sale;
update public.asignaciones set salida_porteria = now(), salida_porteria_por = :'alm', salida_porteria_autorizada = true where id = :'aq';
select pg_temp.verificar((select kg = 500 from public.exi_eventos where lote_id = :'m5' and accion = 'salida_retenida') and exists (select 1 from public.exi_vinculos() where caso = 'salida_retenida' and lote_id = :'m5'), 'en aviso, sale y queda señalado');
select public.quitar_lote(:'cm5');
select pg_temp.verificar((select count(*) = 1 from public.exi_vinculos() where caso = 'vuelve_tras_salida' and lote_id = :'m5' and kg = 500), 'quitar el lote de un camión que ya salió repone el saldo y queda señalado para contarlo');
rollback to sale;
update public.asignaciones set etapa = 'cancelado' where id = :'aq';
select pg_temp.verificar((select en_carga_kg = 500 and fisico_kg = 2000 from public.exi_existencias() where lote_id = :'m5'), 'cancelar el camión en planta no borra existencias: siguen en carga hasta descargarlo');
select public.quitar_lote(:'cm5');
select pg_temp.verificar((select en_carga_kg = 0 and fisico_kg = 2000 from public.exi_existencias() where lote_id = :'m5')
  and not exists (select 1 from public.exi_eventos where lote_id = :'m5' and accion = 'vuelve_tras_salida'), 'al descargarlo, los sacos vuelven al saldo');
rollback to sale;
select public.quitar_lote(:'cm5');
update public.configuracion set valor = 'true'::jsonb where clave = 'lotes_bloquear_no_liberado';
select pg_temp.verificar(public.exi_calidad_obligatoria() and pg_temp.intento(:'aq', :'m1', 900) like 'no: %', 'el interruptor anterior también cubre la parte retenida');
update public.configuracion set valor = 'false'::jsonb where clave = 'lotes_bloquear_no_liberado';
select pg_temp.verificar((select por_liberar_kg + por_producir_kg = faltante_kg and faltante_kg = 0 from public.exi_compromisos() where id = :'qa')
  and (select bool_and(por_liberar_kg + por_producir_kg = faltante_kg and de_otros_kg <= faltante_kg and least(por_liberar_kg, por_producir_kg) >= 0) from public.exi_compromisos()), 'todo faltante se separa en por liberar y por producir');
select public.exi_reserva_liberar((select id from public.exi_reservas where pedido_id = :'qa'), null, 'Fin de la prueba');

-- OP-07 · La trazabilidad une ventas locales, devoluciones y reservas.
select pg_temp.como(:'alm');
select public.exi_lote(:'l4') as tz \gset
select pg_temp.verificar(jsonb_array_length(:'tz'::jsonb -> 'ventas') = 1 and (:'tz'::jsonb #>> '{devoluciones,0,pendiente_kg}')::numeric = 240 and jsonb_array_length(:'tz'::jsonb -> 'historial') = 3
  and (select sum((x ->> 'kg')::numeric) = 1440 from jsonb_array_elements(:'tz'::jsonb -> 'cuadre') x), 'OP-07: reserva, carga y devolución en la ficha, y los kilos cuadran con el saldo');
select pg_temp.verificar((select bool_and(retenido_kg + reservado_kg + disponible_kg = saldo_kg and least(retenido_kg, reservado_kg, disponible_kg, en_carga_kg) >= 0) from public.exi__lotes()), 'en todo lote los estados suman el físico y no se pisan');
select pg_temp.verificar(not exists (select 1 from public.exi_vinculos() v join public.lotes_producidos l on l.id = v.lote_id where v.caso = 'saldo' and l.codigo like '%-576-%'), 'ningún saldo de esta prueba difiere de sus movimientos');
rollback;
