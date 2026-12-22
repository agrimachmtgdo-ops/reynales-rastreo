-- Control de exportaciones: cadena pedido-proforma-contrato-anticipo-camión, advertencias e historial de excepciones. Solo lectura; se deshace.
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
select (now() at time zone 'America/La_Paz')::date as hoy \gset

insert into auth.users (email) values ('gg573@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger573@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com573@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm573@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id) values ('Exterior 573', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Nacional 573', 'BO', :'com') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 573', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 573', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 573', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 573', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 573') returning id as t \gset
insert into public.conductores (transportista_id, nombre) values (:'t', 'Chofer 573') returning id as ch \gset

-- Un camión del pedido, listo para inspeccionar.
create function pg_temp.camion(p_pedido uuid, p_placa text, p_tramo int default 1) returns uuid language plpgsql as $$
declare v uuid; e uuid; m uuid; a uuid; k uuid := (select cliente_id from public.pedidos where id = p_pedido);
begin
  insert into public.vehiculos (transportista_id, placa) values ((select id from public.transportistas where razon_social = 'Trans 573'), p_placa) returning id into v;
  if p_pedido is not null then
    insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
    values (p_pedido, (select coalesce(max(numero), 0) + 1 from public.programa_envios where pedido_id = p_pedido), 10, current_date, current_date + 5, 'en_curso', 1) returning id into e;
  end if;
  insert into public.misiones (cliente_id, origen_id, destino_id, envio_id)
  values (coalesce(k, (select id from public.clientes where razon_social = 'Exterior 573')), (select id from public.ubicaciones where nombre = 'Planta 573'),
          (select id from public.ubicaciones where nombre = 'Destino 573'), e) returning id into m;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo)
  values (m, (select id from public.transportistas where razon_social = 'Trans 573'), (select id from public.conductores where nombre = 'Chofer 573'), v, p_tramo) returning id into a;
  return a;
end $$;
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Ana'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'cot';
select public.generar_pedido_cotizacion(:'cot') as ped \gset
select tercero_id as ter from public.clientes where id = :'cli' \gset
create function pg_temp.x(a uuid) returns text language sql as $$ select concat_ws(' ', e.alcance, e.contrato, e.anticipo) from public.exportacion__camion(a) e $$;
select pg_temp.camion(:'ped', '5731AAA') as a1 \gset
select pg_temp.camion(null, '5732AAA') as a2 \gset
select pg_temp.camion(:'ped', '5733AAA') as a3 \gset
set local session_replication_role = replica;
update public.asignaciones set tramo = 2 where id = :'a3';
set local session_replication_role = origin;
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, creado_en)
values (:'cli', 'Harina 573', :'dst', 'CPT', 'en_ejecucion', 100, :'hoy'::date + 30, now(), '2026-12-22T15:00:00Z') returning id as viejo \gset
select pg_temp.camion(:'viejo', '5734AAA') as a4 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cbo', 'Harina 573', :'dst', 'FCA', 'confirmado', 100, :'hoy'::date + 30, now()) returning id as nac \gset
select pg_temp.camion(:'nac', '5735AAA') as a5 \gset

select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado falta falta', 'camión de un pedido controlado: falta contrato y anticipo');
select pg_temp.verificar(pg_temp.x(:'a2') = 'sin_envio sin_dato sin_dato', 'exportación sin envío ni pedido: se advierte en vez de quedar fuera en silencio');
select pg_temp.verificar(pg_temp.x(:'a4') = 'anterior falta sin_condiciones', 'pedido anterior al control: se muestra lo que falta, sin decir que está en regla');
select pg_temp.verificar(pg_temp.x(:'a3') is null and pg_temp.x(:'a5') is null, 'el segundo tramo y la venta nacional no son camiones de exportación por cargar');

-- Anticipo: comprobante sin importe, comprobante completo, confirmado por Tesorería en parte y completo.
insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime) values (:'cot', 'anticipo', 'cotizaciones/573/a.pdf', repeat('a', 64), 1000, 'application/pdf') returning id as d \gset
select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado falta presentado_incompleto', 'comprobante sin importe: presentado incompleto');
select public.anticipo_registrar(:'d', 7000, :'hoy');
insert into public.documentos_comerciales (cotizacion_id, tipo, ruta, sha256, bytes, mime) values (:'cot', 'contrato', 'cotizaciones/573/c.pdf', repeat('b', 64), 1000, 'application/pdf');
select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado vigente presentado', 'comprobante completo: presentado, todavía no confirmado');
insert into public.erp_ventas (tipo, documento, tercero_id, cotizacion_id, toneladas, moneda, precio_t, incoterm, forma_pago, anticipo_pct, estado)
values ('exportacion', 'proforma', :'ter', :'cot', 30, 'USD', 466.67, 'CPT', 'anticipo_y_saldo', 50, 'aprobada') returning id as ve \gset
insert into public.erp_cobros (tipo, tercero_id, venta_id, fecha, moneda, tc, recibido, medio, estado) values ('anticipo', :'ter', :'ve', :'hoy', 'USD', 6.96, 5000, 'efectivo', 'registrado') returning id as k1 \gset
select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado vigente presentado', 'un anticipo registrado y sin confirmar no cuenta como confirmado');
update public.erp_cobros set estado = 'confirmado' where id = :'k1';
select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado vigente confirmado_parcial', 'confirmado por menos de lo pactado: parcial');
insert into public.erp_cobros (tipo, tercero_id, venta_id, fecha, moneda, tc, recibido, medio, estado) values ('anticipo', :'ter', :'ve', :'hoy', 'USD', 6.96, 2000, 'efectivo', 'confirmado');
select pg_temp.verificar(pg_temp.x(:'a1') = 'controlado vigente confirmado', 'confirmado completo');
select pg_temp.verificar(public.carga__documentos(:'a2') ->> 'documentos_requiere' = 'false' and public.carga__documentos(:'a4') ->> 'documentos_requiere' = 'false', 'los requisitos de carga vigentes no cambian: solo se advierte');

-- Historial de excepciones y permisos.
select pg_temp.como(:'gg');
select public.erp_despacho_autorizar(:'a2', 'documentos', null, 'Muestra comercial sin pedido');
insert into auth.users (email) values ('ajeno573@reynales.test') returning id as aj \gset
insert into auth.users (email) values ('port573@reynales.test') returning id as por \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'aj';
update public.usuarios set activo = true, perfiles = '{porteria}' where id = :'por';
select pg_temp.verificar((select autorizado_por is not null and autorizado_en is not null and autorizado_motivo = 'Muestra comercial sin pedido' and pedido is null from public.erp_exportaciones_control(30) where placa = '5732AAA'), 'el camión muestra su autorización con motivo, usuario, fecha y hora');
select pg_temp.verificar((select count(*) = 1 from public.erp_excepciones_historial(:'hoy', :'hoy') where placa = '5732AAA' and tipo = 'documentos' and motivo = 'Muestra comercial sin pedido'), 'el historial conserva la excepción');
select pg_temp.verificar(not exists (select 1 from public.erp_excepciones_historial(:'hoy'::date + 1, null) where placa like '573%'), 'el historial filtra por fecha');
set local role authenticated;
select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) = 3 from public.erp_exportaciones_control(30) where placa like '573%') and public.camion_exportacion(:'a2') ->> 'alcance' = 'sin_envio', 'almacén ve los tres camiones y la advertencia');
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) = 3 from public.erp_exportaciones_control(30) where placa like '573%'), 'el comercial ve los de sus clientes');
select pg_temp.como(:'aj');
select pg_temp.verificar(not exists (select 1 from public.erp_exportaciones_control(30) where placa like '573%') and public.camion_exportacion(:'a2') is null and not exists (select 1 from public.erp_excepciones_historial(null, null) where placa like '573%'), 'el comercial de otro cliente no ve nada');
select pg_temp.como(:'por');
select pg_temp.verificar(not exists (select 1 from public.erp_exportaciones_control(30)) and not exists (select 1 from public.erp_excepciones_historial(null, null)), 'Portería no consulta este control');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.exportacion__camion(%L)', :'a1')) like '42501%', 'el cálculo interno no se llama desde el panel');
reset role;
rollback;
