-- Regularización histórica de pedidos: reconoce entrega, venta local, cobro y factura anteriores sin repetir ninguno. Todo se deshace.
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
insert into auth.users (email) values ('gg587@ficticio.test') returning id as gg \gset
insert into auth.users (email) values ('adm587@ficticio.test') returning id as adm \gset
insert into auth.users (email) values ('com587@ficticio.test') returning id as com \gset
insert into auth.users (email) values ('ote587@ficticio.test') returning id as ote \gset
update public.usuarios set activo = true, nombre = 'Gerencia 587', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Administración 587', perfiles = '{tesoreria}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id in (:'com', :'ote');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'adm', 'jefe_adm_financiero');
update public.configuracion set valor = 'false'::jsonb where clave = 'inspeccion_obligatoria';
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Cliente 587', 'BO', :'com', '5870001') returning id as cli, tercero_id as ter \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Otro 587', 'BO', :'ote', '5870002') returning id as cli2, tercero_id as ter2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 587', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300) returning id as org \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 587', 'Tarija', 'BO', 'destino', -21.5, -64.7, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 587') returning id as tr \gset
insert into public.conductores (transportista_id, nombre) values (:'tr', 'Chofer 587') returning id as ch \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '587AAA') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '587BBB') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'tr', '587CCC') returning id as v3 \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina 587', 'terminado', 'HI', 'Sacos de 50 kg', 180) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Torta 587', 'terminado', 'EX', 'Sacos de 40 kg', 180) returning id as ex \gset
select public.erp__hoy() as hoy \gset
create function pg_temp.pedido(p_cli uuid, p_prod uuid, p_dst uuid, p_t numeric) returns uuid language sql as $$
  insert into public.pedidos (cliente_id, producto, producto_id, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, presentacion)
  values (p_cli, 'x', p_prod, p_dst, 'DAP', 'confirmado', p_t, public.erp__hoy() + 5, now(), 'saco_50') returning id
$$;
create function pg_temp.cuota(p_ped uuid, p_mon text, p_monto numeric) returns uuid language sql as $$
  insert into public.cxc_cuotas (cliente_id, pedido_id, moneda, monto, termino, vence_regla, vence_el) select cliente_id, id, p_mon, p_monto, 'saldo', 'fecha', public.erp__hoy() - 3 from public.pedidos where id = p_ped returning id
$$;
create function pg_temp.nota(p_ter uuid, p_prod uuid, p_sacos int, p_estado text, p_num bigint) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado)
  select id, p_num, 'NV-T587-' || p_num, public.erp__hoy(), p_ter, 'retiro', 'contado', p_sacos * 100, p_sacos * 100, p_estado from public.unidades_negocio where nombre = 'Yacuiba' returning id into v;
  insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe) values (v, 1, p_prod, 'saco_50', 50, p_sacos, 100, 100, 0, p_sacos * 100);
  return v;
end $$;
-- Todo lo que una regularización no puede mover: existencias, bancos, facturas, ventas locales y camiones.
create function pg_temp.huella() returns text language sql as $$
  select md5(concat_ws('|', (select count(*) || ':' || coalesce(sum(kg), 0) from public.movimientos_lote), (select count(*) from public.tesoreria_movimientos), (select count(*) from public.tesoreria_operaciones),
    (select count(*) from public.erp_libro), (select count(*) from public.erp_cobros), (select count(*) from public.erp_facturas), (select count(*) from public.ventas_documentos), (select string_agg(id::text || estado || total, ',' order by id) from public.vl_notas),
    (select string_agg(id::text || etapa || coalesce(toneladas_cargadas, 0), ',' order by id) from public.asignaciones), (select count(*) from public.pruebas_entrega)))
$$;
create function pg_temp.sit(p uuid, k text) returns text language sql as $$ select public.pedido_situacion(p) ->> k $$;
create function pg_temp.prop(p uuid, d jsonb) returns uuid language sql as $$
  select public.reg_pedido_proponer(p, '{"motivo":"Pedido anterior al sistema","respaldo":"Guías y acta del cliente"}'::jsonb || d)
$$;

select pg_temp.verificar(not has_table_privilege('anon', 'public.regularizaciones_pedido', 'select') and not has_table_privilege('authenticated', 'public.regularizaciones_pedido', 'insert')
  and not has_function_privilege('authenticated', 'public.reg__validar(uuid)', 'execute') and not has_function_privilege('anon', 'public.reg_pedido_decidir(uuid,boolean,text)', 'execute'), 'tablas de solo lectura y funciones internas cerradas');

-- A · Dos camiones entregados en el tramo 1 con transbordo previsto que nadie registró.
select pg_temp.pedido(:'cli', :'hi', :'dst', 60) as pa \gset
select pg_temp.cuota(:'pa', 'USD', 30000) as ca \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (:'pa', 1, 60, :'hoy', :'hoy', 'pendiente', 2) returning id as ea \gset
insert into public.misiones (cliente_id, origen_id, destino_id, envio_id) values (:'cli', :'org', :'dst', :'ea') returning id as ma \gset
insert into public.tramos (mision_id, numero, lugar_inicio) values (:'ma', 2, 'Transbordo');
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_cargadas, ticket_balanza) values (:'ma', :'tr', :'ch', :'v1', 1, 30, 'T1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo, toneladas_cargadas, ticket_balanza) values (:'ma', :'tr', :'ch', :'v2', 1, 30.1, 'T2') returning id as a2 \gset
alter table public.asignaciones disable trigger asignaciones_erp_control_despacho;
alter table public.asignaciones disable trigger asignaciones_salida_carga_cerrada;
alter table public.asignaciones disable trigger asignaciones_carga_documentos;
update public.asignaciones set etapa = 'entregado' where id = :'a1';
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', jsonb_build_object('entrega', true, 'entrega_fecha', :'hoy'))) like '%no terminaron su viaje%', 'no se reconoce la entrega si un camión no terminó');
update public.asignaciones set etapa = 'entregado' where id = :'a2';
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'en_ejecucion' and public.ultimo_tramo_envio(:'ea') = 2, 'punto de partida: en ejecución, esperando el transbordo');
select pg_temp.verificar(pg_temp.sit(:'pa', 'logistica') = 'en_camino' and pg_temp.sit(:'pa', 'facturacion') = 'por_facturar' and pg_temp.sit(:'pa', 'financiera') = 'vencido' and pg_temp.sit(:'pa', 'comercial') = 'abierto', 'cuatro situaciones independientes');
insert into storage.objects (bucket_id, name) values ('erp', 'regularizaciones/00000000-0000-4000-8000-000000000587.pdf');
select jsonb_build_object('entrega', true, 'entrega_fecha', :'hoy', 'cobro_monto', 30000, 'cobro_moneda', 'USD', 'cobro_fecha', :'hoy', 'cobro_cuenta', 'Banco anterior', 'cobro_operacion', 'OP-587',
  'factura_numero', 'F-587', 'factura_fecha', :'hoy', 'archivo', 'regularizaciones/00000000-0000-4000-8000-000000000587.pdf') as da \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da'::jsonb - 'archivo')) like '%comprobante adjunto%', 'el cobro exige comprobante');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da'::jsonb || '{"cobro_monto": 30001}')) like '%supera lo que debe%', 'el cobro no supera la deuda');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da'::jsonb || '{"archivo": "regularizaciones/00000000-0000-4000-8000-000000000000.pdf"}')) like '%no terminó de subirse%', 'el respaldo tiene que existir');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', '{}')) like '%al menos un hecho%', 'una regularización vacía no se acepta');
select pg_temp.huella() as h0 \gset
select pg_temp.prop(:'pa', :'da') as ra \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da')) like '%ya tiene una regularización%', 'una sola regularización viva por pedido');
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'en_ejecucion' and public.cxc_pagado_cuota(:'ca') = 0 and public.ultimo_tramo_envio(:'ea') = 2, 'proponer no cambia nada');
select pg_temp.verificar(pg_temp.error_de(format('select public.reg_pedido_decidir(%L, true)', :'ra')) like '42501%', 'Administración no aplica');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.reg_pedido_ver(%L)', :'pa')) like '42501%' and pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da')) like '42501%', 'Comercial no ve ni propone');
select pg_temp.como(:'ote');
select pg_temp.verificar(public.pedido_situacion(:'pa') is null, 'otro comercial no ve la situación del pedido');
select pg_temp.como(:'gg');
select public.reg_pedido_decidir(:'ra', true);
select pg_temp.verificar((select estado from public.programa_envios where id = :'ea') = 'cumplido' and (select estado from public.pedidos where id = :'pa') = 'cumplido' and (select etapa from public.misiones where id = :'ma') = 'entregado', 'aplicada: misión entregada, envío y pedido cumplidos');
select pg_temp.verificar((select count(*) = 1 and bool_and(origen = 'saldo_inicial' and cuenta_id is null and fecha_valor = :'hoy') from public.cxc_abonos where cliente_id = :'cli') and public.cxc_pagado_cuota(:'ca') = 30000, 'un solo abono, sin cuenta bancaria, que salda la cuota');
select pg_temp.verificar(pg_temp.huella() = :'h0', 'no mueve existencias, bancos, facturas, notas ni camiones');
select pg_temp.verificar(pg_temp.sit(:'pa', 'logistica') = 'entregado' and pg_temp.sit(:'pa', 'facturacion') = 'anterior' and pg_temp.sit(:'pa', 'financiera') = 'pagado' and pg_temp.sit(:'pa', 'comercial') = 'cumplido', 'las cuatro situaciones quedan resueltas');
select pg_temp.verificar((select por_facturar_kg = 0 and entregado_sin_factura_kg = 0 and entregado_kg = 60100 from public.erp__ciclo(:'pa')), 'no pide facturar lo ya facturado');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.erp_factura_camiones (factura_id, asignacion_id) values (gen_random_uuid(), %L)', :'a1')) like '%No se factura dos veces%', 'el camión no se factura otra vez');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo) values (%L, %L, %L, %L, 2)', :'ma', :'tr', :'ch', :'v3')) like '%ya está cumplido%', 'el envío reconocido no admite camiones de transbordo');
select pg_temp.verificar(pg_temp.error_de(format('select public.reg_pedido_decidir(%L, true)', :'ra')) like '%ya fue decidida%', 'no se aplica dos veces');
select public.reg_pedido_anular(:'ra', 'Prueba de anulación');
select pg_temp.verificar((select estado from public.pedidos where id = :'pa') = 'en_ejecucion' and (select estado from public.programa_envios where id = :'ea') = 'en_curso' and public.cxc_pagado_cuota(:'ca') = 0
  and public.ultimo_tramo_envio(:'ea') = 2 and pg_temp.sit(:'pa', 'financiera') = 'vencido' and pg_temp.huella() = :'h0', 'anular devuelve todo a como estaba');
select pg_temp.prop(:'pa', :'da') as rb \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.reg_pedido_decidir(%L, false)', :'rb')) like '%motivo del rechazo%', 'rechazar exige motivo');
update public.asignaciones set toneladas_cargadas = 29 where id = :'a2';
select pg_temp.verificar(pg_temp.error_de(format('select public.reg_pedido_decidir(%L, true)', :'rb')) like '%pesos cambiaron%', 'si cambian los pesos, la propuesta no se aplica');
select public.reg_pedido_decidir(:'rb', false, 'Cambió el peso');
insert into public.cxc_abonos (cliente_id, fecha_valor, moneda, monto, tipo_cambio, origen, estado) values (:'cli', :'hoy', 'USD', 30000, 10, 'saldo_inicial', 'confirmado');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pa', :'da')) like '23505%', 'un cobro ya registrado no se repite');

-- B · Pedido cubierto con notas de venta local.
select pg_temp.pedido(:'cli', :'hi', :'dst', 1) as pb \gset
select pg_temp.cuota(:'pb', 'BOB', 4000) as cb \gset
select pg_temp.nota(:'ter', :'hi', 12, 'salio', 900001) as n1 \gset
select pg_temp.nota(:'ter', :'hi', 8, 'cargada', 900002) as n2 \gset
select pg_temp.nota(:'ter', :'hi', 1, 'lista', 900003) as n3 \gset
select pg_temp.nota(:'ter2', :'hi', 5, 'salio', 900004) as n4 \gset
select pg_temp.nota(:'ter', :'ex', 5, 'salio', 900005) as n5 \gset
select pg_temp.huella() as h1 \gset
select pg_temp.verificar(jsonb_array_length(public.reg_pedido_ver(:'pb') -> 'notas') = 2, 'solo se ofrecen notas cargadas, del mismo cliente y producto');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pb', jsonb_build_object('notas', jsonb_build_array(:'n1', :'n3')))) like '%no llegó a cargarse%', 'una nota sin cargar no cubre');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pb', jsonb_build_object('notas', jsonb_build_array(:'n4')))) like '%de otro cliente%', 'ni la de otro cliente');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pb', jsonb_build_object('notas', jsonb_build_array(:'n5')))) like '%no es del producto%', 'ni la de otro producto');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pb', jsonb_build_object('notas', jsonb_build_array(:'n1')))) like '%Explique la diferencia%', 'si faltan kilos hay que explicarlo');
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios) values (:'pb', 1, 1, :'hoy', :'hoy', 'pendiente', 1) returning id as eb \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pb', jsonb_build_object('notas', jsonb_build_array(:'n1', :'n2')))) like '%tiene un envío vigente%', 'con un envío vigente se avisa para no restar dos veces');
update public.programa_envios set estado = 'cancelado' where id = :'eb';
select pg_temp.prop(:'pb', jsonb_build_object('notas', jsonb_build_array(:'n1', :'n2'))) as rc \gset
select public.reg_pedido_decidir(:'rc', true);
select pg_temp.verificar((select estado from public.pedidos where id = :'pb') = 'cumplido' and (select anulada from public.cxc_cuotas where id = :'cb') and pg_temp.sit(:'pb', 'logistica') = 'venta_local' and pg_temp.sit(:'pb', 'financiera') = 'venta_local', 'pedido cumplido por venta local, sin deuda doble');
select pg_temp.verificar((select despachado_kg = 1000 and entregado_kg = 1000 and por_facturar_kg = 0 from public.erp__ciclo(:'pb')) and pg_temp.huella() = :'h1', 'suma en el ciclo y no mueve existencias ni caja');
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.cuota(%L, %L, 10)', :'pb', 'BOB')) like '%notas de venta local%', 'no se le vuelven a crear cuotas');
select pg_temp.verificar(pg_temp.error_de(format('update public.vl_notas set estado = %L where id = %L', 'anulada', :'n1')) like '%cubre un pedido regularizado%', 'su nota no se anula por debajo');
select pg_temp.pedido(:'cli', :'hi', :'dst', 0.6) as pc \gset
select pg_temp.verificar(pg_temp.error_de(format('select pg_temp.prop(%L, %L)', :'pc', jsonb_build_object('notas', jsonb_build_array(:'n1')))) like '%ya cubre otro pedido%', 'una nota no cubre dos pedidos');
select public.reg_pedido_anular(:'rc', 'Prueba de anulación');
select pg_temp.verificar((select estado from public.pedidos where id = :'pb') = 'confirmado' and not (select anulada from public.cxc_cuotas where id = :'cb') and pg_temp.huella() = :'h1', 'anular restituye la cuota y el estado');
select pg_temp.verificar(jsonb_array_length(public.reg_pedido_ver(:'pa') -> 'historial') = 2, 'el historial conserva propuestas, rechazos y anulaciones');
set local role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.regularizaciones_pedido) = 0 and (select count(*) from public.regularizacion_envios where envio_id = :'ea') = 2, 'Comercial no lee importes; sí el avance de su envío');
select pg_temp.como(:'ote');
select pg_temp.verificar((select count(*) from public.regularizacion_envios where envio_id = :'ea') = 0, 'otro comercial tampoco ve el envío');
rollback;
