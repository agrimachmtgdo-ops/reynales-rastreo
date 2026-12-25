-- F04. Prueba integral con datos sintéticos.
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

insert into auth.users (email) values ('gg6074@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger6074@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com6074@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm6074@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Exterior 6074', 'PE', :'com', '60740001') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Nacional 6074', 'BO', :'com', '60740002') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 6074', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 6074', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 6074', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 6074', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Contacto'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset

select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'cot')) is not null, 'un borrador no genera pedido');
update public.cotizaciones set estado='enviada', lugar_carga_id=(select id from public.ubicaciones where nombre='Planta 6074'), emitida_en=now(), vence_el=:'hoy'::date+5 where id=:'cot';
insert into public.documentos_comerciales(cotizacion_id,tipo,ruta,sha256,bytes,mime)
 values (:'cot','aceptacion','cotizaciones/6074/aceptacion.pdf',repeat('e',64),1000,'application/pdf');
select count(*) as facturas from public.erp_facturas \gset
select count(*) as cobros from public.erp_cobros \gset

insert into public.wa_conversaciones(telefono,asignado_a) values ('59170607401',:'com') returning id as chat \gset
select public.wa_solicitud_crear(:'chat','pedido',now(),null,'{}','PE','manual') as sol \gset
select pg_temp.verificar((select s.prospecto_id is not null and t.prospecto_id=s.prospecto_id and t.responsable_id=:'com'
  and t.vence_en=s.vence_respuesta from public.wa_solicitudes s join public.tareas_comerciales t on t.id=s.tarea_id
  where s.id=:'sol'),'pedido con prospecto y tarea');
update public.wa_solicitudes set tarea_id=tarea_id where id=:'sol';
update public.wa_conversaciones set cliente_id=:'cli', asignado_a=:'ger' where id=:'chat';
select pg_temp.verificar((select count(*)=1 and bool_and(cliente_id=:'cli' and responsable_id=:'ger')
  from public.tareas_comerciales where conversacion_id=:'chat'),'vincular y pasar sin duplicar');
select public.wa_solicitud_crear(:'chat','informacion',now(),null,'{}','PE','manual') as info \gset
insert into public.cotizacion_envios_wa(cotizacion_id,contacto_nombre,telefono,conversacion_id,modo,wa_id,enviado_por)
 values (:'cot','Contacto','59170607401',:'chat','interactivo','wamid.6074a',:'com');
select pg_temp.verificar((select count(*)=2 from public.wa_solicitudes where conversacion_id=:'chat' and cotizacion_id is null),'sin atribución ambigua');
update public.wa_solicitudes set estado='descartada' where id=:'info';
insert into public.cotizacion_envios_wa(cotizacion_id,contacto_nombre,telefono,conversacion_id,modo,wa_id,enviado_por)
 values (:'cot','Contacto','59170607401',:'chat','interactivo','wamid.6074b',:'com');
select public.aprobar_cotizacion(:'cot','documento',null,now());
select pg_temp.verificar((select s.estado='precio_enviado' and t.estado='hecha' and s.cotizacion_id=:'cot'
 from public.wa_solicitudes s join public.tareas_comerciales t on t.id=s.tarea_id where s.id=:'sol'),'registro pendiente no convierte');
select pg_temp.como(:'gg');
select public.erp_venta_decidir(id,true,null) from public.erp_ventas where cotizacion_id=:'cot';
select pg_temp.verificar((select estado='pedido' from public.wa_solicitudes where id=:'sol') and
 (select count(*)=1 from public.wa_solicitudes_historial where solicitud_id=:'sol' and accion='pedido'),'una conversión por dos líneas');
select public.wa_solicitud_crear(:'chat','precio',now(),null,'{}','PE','manual') as precio \gset
select pg_temp.verificar((select count(*)=1 from public.tareas_comerciales where conversacion_id=:'chat' and tipo='enviar_precio'),'se conserva la tarea de precio');
select pg_temp.verificar((select count(*) from public.erp_facturas)=:facturas and (select count(*) from public.erp_cobros)=:cobros,'sin facturación o cobro');
insert into public.wa_conversaciones(telefono,asignado_a,cliente_id) values ('59170607402',:'alm',:'cli') returning id as otro \gset
select public.wa_solicitud_crear(:'otro','informacion',now(),null,'{}','PE','manual') as nueva \gset
select pg_temp.verificar((select c.asignado_a=:'com' and t.responsable_id=c.asignado_a and s.responsable_id=c.asignado_a
  from public.wa_solicitudes s join public.wa_conversaciones c on c.id=s.conversacion_id
  join public.tareas_comerciales t on t.id=s.tarea_id where s.id=:'nueva'),'responsable habilitado con acceso al chat');
rollback;
