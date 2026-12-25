-- F05-B. Datos sintéticos y utilidades de T07.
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
insert into auth.users (email) values ('alm6118@reynales.test') returning id as alm \gset
insert into auth.users (email) values ('ger6118@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com6118@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ote6118@reynales.test') returning id as ote \gset
insert into auth.users (email) values ('con6118@reynales.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'ote');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'con';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'ger', 'gerente_general'), (:'con', 'contadora');
update public.configuracion set valor = 'false'::jsonb where clave in ('lotes_bloquear_no_liberado', 'inspeccion_obligatoria');
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Cliente A 6118', 'BO', :'com', '61180001') returning id as ca, tercero_id as ta \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Cliente B 6118', 'BO', :'ote', '61180002') returning id as cb \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 6118', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as org \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 6118', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 6118') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 6118') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '618AAA') returning id as ve \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 6118', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Torta 6118', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as ex \gset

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


update public.productos set producto_base_id=:'hi' where id=:'ex';
select pg_temp.lote('FB-6118-A', :'ex', 12, current_date+90) as la \gset
select pg_temp.lote('FB-6118-B', :'ex', 8, current_date+91) as lb \gset
select pg_temp.lote('FB-6118-C', :'ex', 6, current_date+92,'en_analisis') as lc \gset
select pg_temp.lote('FB-6118-D', :'hi', 5, current_date+93) as ld \gset
select pg_temp.lote('FB-6118-E', :'hi', 11, current_date+94,'liberado','saco_40') as le \gset
select pg_temp.pedido(:'ca', :'hi', :'dst', 40, 5) as pa \gset
select pg_temp.pedido(:'cb', :'ex', :'dst', 30, 9) as pb \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(not has_function_privilege('authenticated','public.f05b__cobertura()','execute'), 'reparto privado');
select pg_temp.verificar((select disponible_kg=1250 and faltante_kg=750 and por_liberar_kg=300 and por_producir_kg=450
  from public.exi_compromisos() where id=:'pa'), 'base primero, presentación compatible y análisis separado');
select pg_temp.verificar((select disponible_kg=0 and por_liberar_kg=0 and por_producir_kg=1500
  from public.exi_compromisos() where id=:'pb'), 'la variante no reutiliza los lotes');
savepoint silos;
insert into public.lineas_planta (codigo,nombre,orden,base_seca,producto_id,capacidad_kg_h,registro_produccion,factor_capacidad)
values ('harina_fb','Harina FB',6118,true,:'hi',1000,'estimado',1.00) returning id as lin \gset
insert into public.silos (codigo,nombre,capacidad_kg,producto_id,linea_id)
values ('FB-6118-S','Harina FB',10000,:'hi',:'lin') returning id as sil \gset
insert into public.lotes_producidos (producto_id,codigo,fecha_produccion,presentacion,estado,origen,clase,kg_producidos,silo_id)
values (:'hi','FB-6118-G',current_date,'granel','liberado','produccion','terminado',400,:'sil') returning id as gr \gset
insert into public.movimientos_lote (lote_id,tipo,kg) values (:'gr','produccion',400);
select pg_temp.verificar((select disponible_kg=1250 and faltante_kg=350 and por_liberar_kg=300 and por_producir_kg=50
 from public.exi_compromisos() where id=:'pa'), 'granel ya producido, no disponible como sacos');
update public.lotes_producidos set estado='en_produccion' where id=:'gr';
select pg_temp.verificar((select disponible_kg=1250 and faltante_kg=750 and por_liberar_kg=700 and por_producir_kg=50
 from public.exi_compromisos() where id=:'pa'), 'extrusión pendiente de Calidad tampoco se vuelve a fabricar');
rollback to silos;
update public.pedidos set entrega_hasta=public.erp__hoy()+2 where id=:'pb';
select pg_temp.verificar((select disponible_kg=1000 and por_liberar_kg=300 from public.exi_compromisos() where id=:'pb')
  and (select disponible_kg=250 and por_liberar_kg=0 from public.exi_compromisos() where id=:'pa'), 'variante primero, conserva saldo exclusivo');
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*)=1 and max(disponible_kg)=250 from public.exi_compromisos() where id in (:'pa',:'pb')), 'calcular antes de filtrar clientes');
select pg_temp.como(:'alm');
select pg_temp.reservar(:'pa', 4, :'la');
select pg_temp.verificar((select sum(disponible_kg+reservado_kg)=1250 and sum(reservado_kg)=200
  and sum(por_liberar_kg)=300 from public.exi_compromisos() where id in (:'pa',:'pb')), 'reserva propia una vez, ajena fuera del libre');
rollback;
