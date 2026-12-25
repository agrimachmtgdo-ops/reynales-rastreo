-- F06 · Recuperación sin efectos externos ni duplicados.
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

insert into auth.users (email) values ('gg6096@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger6096@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com6096@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm6096@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Exterior 6096', 'PE', :'com', '60960001') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Nacional 6096', 'BO', :'com', '60960002') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 6096', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 6096', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 6096', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 6096', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Contacto'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset

select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'cot')) is not null, 'un borrador no genera pedido');
update public.cotizaciones set estado='enviada', lugar_carga_id=(select id from public.ubicaciones where nombre='Planta 6096'), emitida_en=now(), vence_el=:'hoy'::date+5 where id=:'cot';
insert into public.documentos_comerciales(cotizacion_id,tipo,ruta,sha256,bytes,mime)
 values (:'cot','aceptacion','cotizaciones/6096/aceptacion.pdf',repeat('e',64),1000,'application/pdf');
select count(*) as facturas from public.erp_facturas \gset
select count(*) as cobros from public.erp_cobros \gset

insert into public.wa_conversaciones(telefono,asignado_a) values ('59170609601',:'com') returning id as chat \gset
select public.wa_solicitud_crear(:'chat','pedido',now(),null,'{}','PE','manual') as sol \gset

update public.wa_conversaciones set cliente_id=:'cli' where id=:'chat';

select pg_temp.verificar(not has_function_privilege('authenticated','public.f06__pendientes()','execute')
  and not has_function_privilege('anon','public.comercial_recuperacion()','execute'),'sin acceso directo a la cartera completa');
update public.configuracion set valor=(select jsonb_object_agg(d::text,'[["00:00","23:59"]]'::jsonb) from generate_series(1,7) d) where clave='whatsapp_horario';
update public.alarma_tipos set plazo_min=30 where tipo='recuperacion_comercial';
select tarea_id as tar from public.wa_solicitudes where id=:'sol' \gset
update public.tareas_comerciales set vence_en=now()-interval '2 minutes' where id=:'tar';
select pg_temp.verificar(exists(select from public.comercial_recuperacion() where tarea=:'tar' and alerta='Seguimiento')
 and not exists(select from public.f06__avisos() where ref_id=:'com'),'aviso al responsable antes de escalar');
update public.tareas_comerciales set vence_en=now()-interval '2 hours' where id=:'tar';
select pg_temp.como(:'alm');
select pg_temp.verificar(not exists(select from public.comercial_recuperacion() where tarea=:'tar'),'sin acceso de almacén');
select pg_temp.como(:'ger');
select pg_temp.verificar(exists(select from public.comercial_recuperacion() where tarea=:'tar' and alerta='Revisión gerencial'),'Gerencia identifica la consulta vencida');
update public.wa_solicitudes set estado='esperando_dato',pausada_desde=now() where id=:'sol';
select pg_temp.verificar(not exists(select from public.comercial_recuperacion() where tarea=:'tar'),'la pausa detiene el aviso');
update public.wa_solicitudes set estado='abierta',pausada_desde=null where id=:'sol';
select public.cotizacion_seguimiento_por_defecto(:'cot');
update public.tareas_comerciales set vence_en=now()-interval '3 hours' where cotizacion_id=:'cot' and origen='cotizacion' and estado='pendiente';
select pg_temp.verificar((select count(*)=1 from public.comercial_recuperacion() where proforma=:'cot'),'un solo recordatorio de la proforma enviada');
select pg_temp.verificar((select count(*)=1 and max((datos->>'pendientes')::int)=2 from public.alarmas_fuentes(true)
  where tipo='recuperacion_comercial' and ref_id=:'com'),'una escalada para dos pendientes del mismo responsable');
insert into public.alarmas(tipo,ref_id,nivel,area,titulo,desde,datos) values('whatsapp_escalada',:'chat','escalada','comercial','Consulta de prueba',now(),'{}');
select pg_temp.verificar((select (datos->>'pendientes')::int=1 from public.f06__avisos() where ref_id=:'com'),'la alerta de WhatsApp se respeta');
update public.tareas_comerciales set vence_en=now()+interval '1 day' where cotizacion_id=:'cot' and origen='cotizacion' and estado='pendiente';
select pg_temp.verificar(not exists(select from public.f06__avisos() where ref_id=:'com'),'la reprogramación retira la escalada');
update public.wa_solicitudes set estado='descartada' where id=:'sol';
select pg_temp.verificar(not exists(select from public.comercial_recuperacion() where tarea=:'tar'),'la consulta cerrada sale de recuperación');
rollback;
