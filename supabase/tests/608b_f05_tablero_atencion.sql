-- F05 · Proforma de dos líneas para comprobar conversiones por consulta.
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

insert into auth.users (email) values ('gg6085@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('ger6085@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('com6085@reynales.test') returning id as com \gset
insert into auth.users (email) values ('alm6085@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general');

insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Exterior 6085', 'PE', :'com', '60850001') returning id as cli \gset
insert into public.clientes (razon_social, pais, comercial_id, nit_ruc) values ('Nacional 6085', 'BO', :'com', '60850002') returning id as cbo \gset
insert into public.productos (nombre, presentacion) values ('Harina 6085', 'Sacos de 50 kg') returning id as p1 \gset
insert into public.productos (nombre, presentacion) values ('Grano 6085', 'Sacos de 50 kg') returning id as p2 \gset
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Planta 6085', 'Yacuiba', 'BO', 'fabrica', -22.0, -63.7, 300);
insert into public.ubicaciones (nombre, ciudad, pais, tipo, lat, lon, radio_m) values ('Destino 6085', 'Puno', 'PE', 'destino', -16.5, -69.0, 300) returning id as dst \gset
select pg_temp.como(:'com');
select public.guardar_cotizacion(null, jsonb_build_object('cliente_id', :'cli', 'incoterm', 'CPT', 'lugar_id', :'dst', 'moneda', 'USD', 'despacho_desde', :'hoy', 'despacho_hasta', :'hoy'::date + 20,
  'terminos_pago', 'anticipo_y_saldo', 'anticipo_pct', 50, 'saldo_dias', 30, 'medio_pago', 'transferencia', 'validez_dias', 10, 'contacto', 'Contacto'), '[]',
  jsonb_build_array(jsonb_build_object('producto_id', :'p1', 'toneladas', 20, 'tolerancia_pct', 5, 'precio_base', 510, 'descuentos', jsonb_build_array(jsonb_build_object('concepto', 'volumen', 'tipo', 'monto_t', 'valor', 10))),
                    jsonb_build_object('producto_id', :'p2', 'toneladas', 10, 'tolerancia_pct', 5, 'precio_base', 400, 'descuentos', '[]'::jsonb))) as cot \gset

select pg_temp.verificar(pg_temp.error_de(format('select public.generar_pedido_cotizacion(%L)', :'cot')) is not null, 'un borrador no genera pedido');
update public.cotizaciones set estado='enviada', lugar_carga_id=(select id from public.ubicaciones where nombre='Planta 6085'), emitida_en=now(), vence_el=:'hoy'::date+5 where id=:'cot';
insert into public.documentos_comerciales(cotizacion_id,tipo,ruta,sha256,bytes,mime)
 values (:'cot','aceptacion','cotizaciones/6085/aceptacion.pdf',repeat('e',64),1000,'application/pdf');
select count(*) as facturas from public.erp_facturas \gset
select count(*) as cobros from public.erp_cobros \gset

insert into public.wa_conversaciones(telefono,asignado_a) values ('59170608501',:'com') returning id as chat \gset
select public.wa_solicitud_crear(:'chat','pedido',now(),null,'{}','PE','manual') as sol \gset

update public.wa_conversaciones set cliente_id=:'cli' where id=:'chat';
select pg_temp.verificar(pg_temp.error_de(format('select * from public.wa_conversion_atencion(%L,%L)',:'hoy',:'hoy')) like '42501%', 'Comercial no recibe totales del equipo');
select pg_temp.verificar(not has_function_privilege('anon','public.wa_conversion_atencion(date,date)','execute'),'sin acceso anónimo');
insert into public.cotizacion_envios_wa(cotizacion_id,contacto_nombre,telefono,conversacion_id,modo,wa_id,enviado_por)
 values (:'cot','Contacto','59170608501',:'chat','interactivo','wamid.6085',:'com');
select public.aprobar_cotizacion(:'cot','documento',null,now());
select pg_temp.como(:'ger');
select pg_temp.verificar((select consultas=1 and en_negociacion=1 and convertidas=0 and conversion=0
 from public.wa_conversion_atencion(:'hoy',:'hoy') where responsable_id=:'com'),'registrada no equivale a venta aprobada');
select pg_temp.como(:'gg');
select public.erp_venta_decidir(id,true,null) from public.erp_ventas where cotizacion_id=:'cot';
select public.wa_solicitud_crear(:'chat','informacion',now(),null,'{}','PE','manual') as info \gset
update public.wa_solicitudes set vence_respuesta=now()-interval '1 minute' where id=:'info';
select public.wa_solicitud_crear(:'chat','precio',now(),null,'{}','PE','manual') as precio \gset
update public.wa_solicitudes set estado='descartada' where id=:'precio';
select pg_temp.verificar((select consultas=2 and abiertas=1 and vencidas=1 and sin_respuesta=1 and utiles=1
 and en_negociacion=0 and convertidas=1 and conversion=50
 from public.wa_conversion_atencion(:'hoy',:'hoy') where responsable_id=:'com'),'una consulta convertida de dos con dos ventas y un descarte');
select pg_temp.verificar((select consultas=0 and conversion is null from public.wa_conversion_atencion('1900-01-01','1900-01-02') where equipo),'sin base no hay porcentaje');
select pg_temp.verificar((with r as (select * from public.wa_conversion_atencion(:'hoy',:'hoy'))
 select (select consultas from r where equipo)=(select sum(consultas) from r where not equipo)
 and (select convertidas from r where equipo)=(select sum(convertidas) from r where not equipo)),'totales reconciliados');
rollback;
