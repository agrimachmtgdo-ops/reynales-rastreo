-- El pedido nace con la proforma aceptada; el contrato y el anticipo se exigen antes de cargar. Todo en una transacción que se deshace.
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

insert into auth.users (email) values ('gg570@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger570@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com570@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm570@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id) values ('Exterior 570', 'PE', :'com') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Nacional 570', 'BO', :'com') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 570', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 570', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 570', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 570', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
insert into public.transportistas (razon_social) values ('Trans 570') returning id as t \gset
insert into public.conductores (transportista_id, nombre) values (:'t', 'Chofer 570') returning id as ch \gset

-- Un camión del pedido, listo para inspeccionar.
create function pg_temp.camion(p_pedido uuid, p_placa text, p_tramo int default 1) returns uuid language plpgsql as $$
declare v uuid; e uuid; m uuid; a uuid; k uuid := (select cliente_id from public.pedidos where id = p_pedido);
begin
  insert into public.vehiculos (transportista_id, placa) values ((select id from public.transportistas where razon_social = 'Trans 570'), p_placa) returning id into v;
  if p_pedido is not null then
    insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
    values (p_pedido, (select coalesce(max(numero), 0) + 1 from public.programa_envios where pedido_id = p_pedido), 10, current_date, current_date + 5, 'en_curso', 1) returning id into e;
  end if;
  insert into public.misiones (cliente_id, origen_id, destino_id, envio_id)
  values (coalesce(k, (select id from public.clientes where razon_social = 'Exterior 570')), (select id from public.ubicaciones where nombre = 'Planta 570'),
          (select id from public.ubicaciones where nombre = 'Destino 570'), e) returning id into m;
  insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, tramo)
  values (m, (select id from public.transportistas where razon_social = 'Trans 570'), (select id from public.conductores where nombre = 'Chofer 570'), v, p_tramo) returning id into a;
  return a;
end $$;
-- Almacén aprueba la inspección (es lo que abre la carga). Devuelve el error o null.
create function pg_temp.cargar(p_asignacion uuid) returns text language plpgsql as $$
declare m text := (select mision_id::text from public.asignaciones where id = p_asignacion); r text; antes text := current_setting('request.jwt.claims', true);
begin
  perform pg_temp.como((select id from auth.users where email = 'alm570@reynales.test'));
  r := pg_temp.error_de(format('select public.registrar_inspeccion(%L, %L, null, ''aprobado'', null, %L)', p_asignacion,
    (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), array[m || '/insp-1.jpg', m || '/insp-2.jpg']));
  perform set_config('request.jwt.claims', antes, true);
  return r;
end $$;

-- 1 · Proforma de exportación con dos productos, 50 % de anticipo y un descuento.
select pg_temp.verificar((select valor = 'true' from public.configuracion where clave = 'exigir_contrato_anticipo'), 'la migración deja encendido el control');
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Ana'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset
update public.cotizaciones set estado = 'aprobada', aprobada_en = now() where id = :'cot';
select public.cotizacion_requisitos_pedido(:'cot') as r \gset
select pg_temp.verificar(:'r'::jsonb ->> 'modo' = 'aviso' and :'r'::jsonb -> 'pendientes' = '["contrato", "anticipo"]', 'faltan los dos y no bloquea el pedido');
select pg_temp.verificar((:'r'::jsonb ->> 'anticipo_requerido')::numeric = round((select sum(public.precio_neto_linea(id) * toneladas) from public.cotizacion_lineas where cotizacion_id = :'cot') / 2, 2),
  'el total con descuentos es el mismo que calcula precio_neto_linea');
select public.generar_pedido_cotizacion(:'cot') as ped1 \gset
select pedido_id as ped2 from public.cotizacion_lineas where cotizacion_id = :'cot' and pedido_id <> :'ped1' \gset
select pg_temp.verificar((select con_pendientes from public.cotizacion_eventos where cotizacion_id = :'cot' and tipo = 'pedido_generado'), 'el pedido se genera y queda anotado que faltaban documentos');
select pg_temp.verificar((select count(*) = 2 and bool_and(faltan = '{contrato,anticipo}') from public.pedidos_faltan_carga(array[:'ped1', :'ped2']::uuid[])), 'los dos pedidos quedan marcados');

-- 2 · Se programan camiones; al empezar la carga, la base la detiene.
select pg_temp.camion(:'ped1', '5701AAA') as a1 \gset
select pg_temp.camion(:'ped1', '5702AAA') as a2 \gset
select pg_temp.camion(:'ped2', '5703AAA') as a3 \gset
select pg_temp.verificar(pg_temp.cargar(:'a1') like '%No se puede cargar: falta el contrato firmado y el anticipo.%' and pg_temp.cargar(:'a1') !~ '[0-9]{4}\.', 'sin documentos no se carga; el mensaje no muestra importes');
select pg_temp.verificar((select inicio_carga is null from public.asignaciones where id = :'a1') and not exists (select 1 from public.inspecciones_camion where asignacion_id = :'a1'), 'no queda nada a medias');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg) values (%L, %L, ''L570'', ''saco_50'', 1, 50)', :'a1', :'p1')) is not null, 'tampoco entran lotes');

-- 3 · Excepción: solo el Gerente General, con motivo y por camión.
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_despacho_autorizar(%L, ''documentos'', null, ''Apuro'')', :'a1')) like '%Gerente General%', 'gerencia sin ese cargo no autoriza');
select pg_temp.como(:'gg');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_despacho_autorizar(%L, ''documentos'', null, '' '')', :'a1')) like '%motivo%', 'exige motivo');
select pg_temp.verificar((select (control ->> 'documentos_requiere')::boolean and not (control ->> 'documentos_autorizado')::boolean from public.erp_despachos_control(7) where asignacion_id = :'a1'),
  'el camión que espera aparece en Autorización de salida antes de tener lotes');
select public.erp_despacho_autorizar(:'a1', 'documentos', null, 'Cliente antiguo, paga mañana');
select pg_temp.verificar(pg_temp.cargar(:'a1') is null, 'autorizado: se carga');
select pg_temp.verificar(pg_temp.cargar(:'a2') like '%No se puede cargar%', 'la autorización vale solo para ese camión');

-- 4 · Un documento subido en cualquiera de los pedidos sirve para toda la proforma; el anticipo se compara con lo pactado.
insert into public.documentos_comerciales (pedido_id, tipo, ruta, sha256, bytes, mime) values (:'ped2', 'contrato', 'pedidos/570/contrato.pdf', repeat('a', 64), 1000, 'application/pdf');
insert into public.documentos_comerciales (pedido_id, tipo, ruta, sha256, bytes, mime) values (:'ped2', 'anticipo', 'pedidos/570/anticipo.pdf', repeat('b', 64), 1000, 'application/pdf') returning id as d, cotizacion_id = :'cot' as enlazado \gset
select pg_temp.verificar(:'enlazado', 'el documento subido en el pedido queda también en su proforma');
select pg_temp.verificar((select bool_and(faltan = '{anticipo}') from public.pedidos_faltan_carga(array[:'ped1', :'ped2']::uuid[])), 'comprobante sin monto: sigue faltando el anticipo');
select pg_temp.como(:'com');
select public.anticipo_registrar(:'d', 6999.98, :'hoy');
select pg_temp.verificar(pg_temp.cargar(:'a2') like '%falta el anticipo.%', 'con usuario de almacén también compara el monto: no alcanza por centavos');
select public.anticipo_registrar(:'d', 7000, :'hoy');
select pg_temp.verificar(pg_temp.cargar(:'a2') is null and pg_temp.cargar(:'a3') is null, 'completo: cargan los camiones de los dos pedidos');
select pg_temp.verificar(not exists (select 1 from public.pedidos_faltan_carga(array[:'ped1', :'ped2']::uuid[])), 'los pedidos pierden la marca');

-- 5 · Lo que el control no alcanza.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en, creado_en)
values (:'cli', 'Harina 570', :'dst', 'CPT', 'en_ejecucion', 100, :'hoy'::date + 30, now(), '2026-12-22T15:00:00Z') returning id as viejo \gset
select pg_temp.verificar(pg_temp.cargar(pg_temp.camion(:'viejo', '5704AAA')) is null, 'pedido de exportación anterior al cambio: sigue igual');
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cbo', 'Harina 570', :'dst', 'FCA', 'confirmado', 100, :'hoy'::date + 30, now()) returning id as nac \gset
select pg_temp.verificar(pg_temp.cargar(pg_temp.camion(:'nac', '5705AAA')) is null, 'venta nacional: no se controla');
select pg_temp.verificar(pg_temp.cargar(pg_temp.camion(null, '5706AAA')) is null, 'misión sin pedido: no queda trabada');

-- 6 · Pedido de exportación cargado a mano, sin proforma: tiene salida por documento o por autorización.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', 'Harina 570', :'dst', 'CPT', 'confirmado', 100, :'hoy'::date + 30, now()) returning id as mano \gset
select pg_temp.camion(:'mano', '5707AAA') as m1 \gset
select pg_temp.camion(:'mano', '5708AAA') as m2 \gset
select pg_temp.verificar(pg_temp.cargar(:'m1') like '%falta el contrato firmado.%', 'sin proforma ni condiciones de pago pide solo el contrato');
insert into public.documentos_comerciales (pedido_id, tipo, ruta, sha256, bytes, mime) values (:'mano', 'contrato', 'pedidos/570/mano.pdf', repeat('c', 64), 1000, 'application/pdf') returning id as dm \gset
select pg_temp.verificar(pg_temp.cargar(:'m1') is null, 'con el contrato subido en el pedido, carga');
update public.documentos_comerciales set anulado_en = now(), motivo_anulacion = 'prueba 570' where id = :'dm';

-- 7 · Un camión liberado de la inspección no se salta los documentos, y uno que ya empezó a cargar no se detiene.
update public.asignaciones set liberado_en = now(), liberado_motivo = 'prueba' where id = :'m2';
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set etapa = ''cargado'' where id = %L', :'m2')) like '%No se puede cargar%', 'liberado: no sale sin documentos');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set fin_carga = now() where id = %L', :'m1')) is null, 'el que ya cargaba termina aunque después se anule un documento');
select pg_temp.verificar(pg_temp.error_de(format('update public.asignaciones set etapa = ''cancelado'' where id = %L', :'m2')) is null, 'siempre se puede anular el camión');

-- 8 · Interruptor y permisos.
select pg_temp.camion(:'mano', '5709AAA') as m3 \gset
select pg_temp.como(:'gg');
select public.fijar_exigir_contrato_anticipo(false);
select pg_temp.verificar(not exists (select 1 from public.pedidos_faltan_carga(array[:'mano']::uuid[])) and pg_temp.cargar(:'m3') is null, 'apagado: no marca ni detiene');
select public.fijar_exigir_contrato_anticipo(true);
select pg_temp.como(:'alm');
set local role authenticated;
select pg_temp.verificar(public.cotizacion_requisitos_pedido(:'cot') is null, 'almacén no ve los importes de la proforma');
select pg_temp.verificar(pg_temp.error_de(format('select public.cotizacion__requisitos(%L)', :'cot')) like '42501%', 'el cálculo interno no se llama desde el panel');
select pg_temp.verificar(public.camion_documentos_carga(:'a1') = '{"documentos_faltan": [], "documentos_requiere": false, "documentos_autorizado": true}', 'almacén sí ve qué falta, sin importes');
reset role;
rollback;
