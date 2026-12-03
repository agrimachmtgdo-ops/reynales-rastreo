-- Flujo comercial V0: condiciones y documentos del pedido, visibles solo para administrador, gerencia y el
-- comercial del cliente.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm151@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('ger151@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('log151@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('alm151@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('com151@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('otro151@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'otro';

insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente 151', 'PE', :'com') returning id as cli \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, comercial_id)
values (:'cli', 'Harina 151', :'dst', 'FCA', 'confirmado', 29, current_date + 30, :'com') returning id as ped \gset
delete from public.tipos_cambio;
insert into public.tipos_cambio (fecha, bs_por_usd) values (current_date - 1, 11.8);

-- ---------- Condiciones ----------
select pg_temp.como(:'otro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_condiciones_pedido(%L, '{"precio_t": 395, "terminos_pago": "anticipado", "medio_pago": "transferencia"}')$q$, :'ped')) like '%comercial del cliente%',
  'un comercial ajeno no cambia las condiciones');
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_condiciones_pedido(%L, '{"precio_t": 395, "terminos_pago": "anticipado", "medio_pago": "transferencia"}')$q$, :'ped')) is not null,
  'logística no cambia las condiciones');

select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_condiciones_pedido(%L, '{"precio_t": 395, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 100, "medio_pago": "transferencia"}')$q$, :'ped')) like '%entre 1 %',
  'anticipo y saldo exige un anticipo entre 1 y 99 %');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 395, "terminos_pago": "anticipado", "anticipo_pct": 30, "saldo_dias": 15, "medio_pago": "transferencia", "tolerancia_pct": 5}');
select pg_temp.verificar((select anticipo_pct = 100 and saldo_dias is null and tipo_cambio = 11.8 and moneda = 'USD' and seguro = 'comprador'
                            from public.condiciones_pedido where pedido_id = :'ped'),
  'anticipado fija 100 %, sin saldo, y toma el último tipo de cambio');
select public.guardar_condiciones_pedido(:'ped', '{"precio_t": 400, "terminos_pago": "anticipo_y_saldo", "anticipo_pct": 30, "saldo_dias": 0, "medio_pago": "carta_credito", "seguro": "vendedor"}');
select pg_temp.verificar((select count(*) = 1 and bool_and((anterior ->> 'precio_t')::numeric = 395) from public.historial_condiciones_pedido where pedido_id = :'ped'),
  'el cambio deja el valor anterior en el historial');

select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 1, 'el comercial del cliente ve el precio');
select pg_temp.como(:'otro');
select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 0, 'un comercial ajeno no ve el precio');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 0, 'logística no ve el precio');
select pg_temp.verificar((select count(*) from public.pedidos where id = :'ped') = 1, 'logística sí ve el pedido');
select pg_temp.como(:'alm');
select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 0, 'almacén no ve el precio');
select pg_temp.como(:'ger');
select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 1, 'gerencia ve el precio');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.guardar_condiciones_pedido(%L, '{"precio_t": 1, "terminos_pago": "anticipado", "medio_pago": "transferencia"}')$q$, :'ped')) is not null,
  'gerencia ve pero no cambia');
select pg_temp.como(:'adm');
select pg_temp.verificar((select count(*) from public.condiciones_pedido where pedido_id = :'ped') = 1, 'el administrador ve el precio');
select pg_temp.verificar(pg_temp.error_de(format('update public.condiciones_pedido set precio_t = 1 where pedido_id = %L', :'ped')) is not null,
  'nadie cambia la tabla directo');
reset role;

-- ---------- Documentos ----------
insert into storage.objects (bucket_id, name) values ('comercial', 'pedidos/' || :'ped' || '/oc.pdf');
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_comercial(%L, 'orden_compra', null, 'pedidos/otro/oc.pdf', repeat('a', 64), 1000, 'application/pdf')$q$, :'ped')) like '%no corresponde%',
  'la ruta debe ser del pedido');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.registrar_documento_comercial(%L, 'orden_compra', null, 'pedidos/%s/falta.pdf', repeat('a', 64), 1000, 'application/pdf')$q$, :'ped', :'ped')) like '%No se encontró%',
  'el archivo debe estar subido');
select public.registrar_documento_comercial(:'ped', 'orden_compra', 'OC-1187', 'pedidos/' || :'ped' || '/oc.pdf', repeat('A', 64), 1000, 'application/pdf') as doc \gset
select pg_temp.verificar((select sha256 = repeat('a', 64) and subido_por = :'com' from public.documentos_comerciales where id = :'doc'),
  'registra el documento con su huella y quién lo subió');
select pg_temp.verificar((select count(*) from storage.objects where bucket_id = 'comercial') = 1, 'el comercial ve el archivo');
select pg_temp.como(:'log');
select pg_temp.verificar((select count(*) from public.documentos_comerciales where pedido_id = :'ped') = 0, 'logística no ve los documentos');
select pg_temp.verificar((select count(*) from storage.objects where bucket_id = 'comercial') = 0, 'logística no ve el archivo');
select pg_temp.verificar(pg_temp.error_de(format($q$insert into storage.objects (bucket_id, name) values ('comercial', 'pedidos/%s/x.pdf')$q$, :'ped')) is not null,
  'logística no sube archivos comerciales');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.anular_documento_comercial(%L, 'Por error')$q$, :'doc')) is not null,
  'logística no anula documentos');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($q$select public.anular_documento_comercial(%L, 'no')$q$, :'doc')) like '%motivo%', 'anular exige motivo');
select public.anular_documento_comercial(:'doc', 'Se subió la orden equivocada');
select pg_temp.verificar((select anulado_en is not null and anulado_por = :'com' from public.documentos_comerciales where id = :'doc'),
  'quien lo subió lo anula y queda en el historial');
reset role;

-- Para la ida y vuelta de la reversión.
delete from public.documentos_comerciales;
delete from public.historial_condiciones_pedido;
delete from public.condiciones_pedido;
delete from storage.objects where bucket_id = 'comercial';
