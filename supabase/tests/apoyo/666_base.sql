-- Personas, cliente, camiones, lotes y pedidos inventados para las pruebas 666 a 669. Abre una transacción que cierra quien la usa.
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
