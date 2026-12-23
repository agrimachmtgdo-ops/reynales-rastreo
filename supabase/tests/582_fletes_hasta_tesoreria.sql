-- F6 (T18, A07) · Un viaje y una carga de estiba, desde lo pendiente hasta el pago: cada importe es el mismo en Despacho, Cuentas por pagar y Tesorería.
-- Las consultas de pendientes se reducen a datos propios: aquí se prueba el recorrido del importe, no el cálculo del costo. Todo se deshace al final.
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
-- Lo que se debe a un tercero según el libro de Cuentas por pagar.
create function pg_temp.debe(t uuid) returns numeric language sql as $$ select coalesce(sum(monto), 0) from public.erp_libro where tercero_id = t and moneda = 'BOB' $$;
select public.erp__hoy() as hoy \gset

insert into auth.users (email) values ('gg582@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('jaf582@prueba.test') returning id as jaf \gset
insert into auth.users (email) values ('con582@prueba.test') returning id as con \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'jaf');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'jaf', 'jefe_adm_financiero'), (:'con', 'contadora');
insert into public.terceros (nombre, documento) values ('Transporte 582', '5820001') returning id as tr \gset
insert into public.terceros (nombre, documento) values ('Cuadrilla 582', '5820002') returning id as te \gset
insert into public.cuadrillas (nombre, jefe, tercero_id) values ('Cuadrilla 582', 'Jefe 582', :'te') returning id as cu \gset
insert into public.cuentas_bancarias (banco, moneda, tipo, clase) values ('Caja 582', 'BOB', 'efectivo', 'caja') returning id as caja \gset
insert into public.erp_saldos_iniciales (cuenta_id, fecha, monto, estado) values (:'caja', :'hoy'::date - 30, 10000, 'aprobado');
create table public.prueba_582 as select a.id asignacion_id, row_number() over (order by a.id) n from public.asignaciones a
 where not exists (select 1 from public.erp_flete_viajes v where v.asignacion_id = a.id) and not exists (select 1 from public.erp_estiba_cargas x where x.asignacion_id = a.id) order by a.id limit 2;
create or replace function public.erp_fletes_pendientes() returns table (asignacion_id uuid, tercero_id uuid, transportista text, mision text, placa text, conductor text, fecha date, toneladas numeric, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select p.asignacion_id, (select id from public.terceros where documento = '5820001'), null::text, null::text, null::text, null::text, public.erp__hoy(), 29::numeric, 1000 * p.n::numeric from public.prueba_582 p
   where not exists (select 1 from public.erp_flete_viajes v join public.erp_fletes f on f.id = v.liquidacion_id where v.asignacion_id = p.asignacion_id and f.estado in ('registrada', 'aprobada')) $$;
create or replace function public.erp_estiba_pendientes() returns table (asignacion_id uuid, cuadrilla_id uuid, tercero_id uuid, cuadrilla text, fecha date, mision text, placa text, monto_bs numeric)
language sql stable security definer set search_path = public as $$
  select p.asignacion_id, c.id, c.tercero_id, c.nombre, public.erp__hoy(), null::text, null::text, 406::numeric from public.prueba_582 p join public.cuadrillas c on c.nombre = 'Cuadrilla 582'
   where p.n = 1 and not exists (select 1 from public.erp_estiba_cargas x join public.erp_estiba e on e.id = x.liquidacion_id
     where x.asignacion_id = p.asignacion_id and x.cuadrilla_id = c.id and e.estado in ('registrada', 'aprobada')) $$;
select asignacion_id as v1 from public.prueba_582 where n = 1 \gset
select asignacion_id as v2 from public.prueba_582 where n = 2 \gset

-- Pendiente → liquidación → Cuentas por pagar.
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select sum(monto_bs) = 3000 from public.erp_fletes_pendientes()) , 'dos viajes por liquidar: Bs 1.000 y Bs 2.000');
select public.erp_flete_liquidar('quincena', array[:'v1', :'v2']::uuid[], 'Prueba 582') as f0 \gset
select pg_temp.verificar((select count(*) = 0 from public.erp_fletes_pendientes()), 'liquidados, dejan de estar pendientes');
reset role;
select pg_temp.verificar(pg_temp.debe(:'tr') = 0, 'una liquidación sin aprobar todavía no es deuda');

-- Rechazo: queda el registro con motivo y los viajes vuelven a pendientes.
select pg_temp.como(:'jaf'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_flete_decidir(%L, false, null)', :'f0')) like '%motivo%', 'rechazar exige motivo');
select public.erp_flete_decidir(:'f0', false, 'Falta la guía del segundo viaje');
reset role;
select pg_temp.verificar((select estado = 'rechazada' and motivo = 'Falta la guía del segundo viaje' and aprobado_por = :'jaf' and aprobado_en is not null from public.erp_fletes where id = :'f0')
  and (select count(*) = 2 from public.erp_flete_viajes where liquidacion_id = :'f0') and pg_temp.debe(:'tr') = 0, 'la liquidación rechazada conserva sus viajes, quién, cuándo y por qué, y no deja deuda');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((select sum(monto_bs) = 3000 from public.erp_fletes_pendientes()), 'los viajes rechazados vuelven a estar por liquidar');
select public.erp_flete_liquidar('viaje', array[:'v1']::uuid[], null) as f1 \gset
select public.erp_estiba_liquidar('dia', jsonb_build_array(jsonb_build_object('asignacion_id', :'v1', 'cuadrilla_id', :'cu')), null) as e1 \gset
select pg_temp.como(:'jaf');
select public.erp_flete_decidir(:'f1', true, null); select public.erp_estiba_decidir(:'e1', true, null);
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_flete_decidir(%L, true, null)', :'f1')) like '%ya fue decidida%', 'aprobar otra vez no repite la deuda');
reset role;
select pg_temp.verificar(pg_temp.debe(:'tr') = 1000 and pg_temp.debe(:'te') = 406, 'Cuentas por pagar: Bs 1.000 del flete y Bs 406 de la estiba, lo mismo que se liquidó');
select pg_temp.verificar((select count(*) = 1 from public.erp_libro where origen_tipo = 'flete' and origen_id = :'f1') and (select count(*) = 1 from public.erp_libro where origen_tipo = 'estiba' and origen_id = :'e1'), 'un solo asiento por liquidación');

-- Cuentas por pagar → Tesorería. Primero un pago anulado: no mueve la deuda ni la caja.
select pg_temp.como(:'con'); set local role authenticated;
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":1000,"medio":"efectivo","origen_tipo":"flete","origen_id":"%s"}', :'tr', :'f1')::jsonb) as p0 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_registrar(%L)', format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":1000,"medio":"efectivo","origen_tipo":"flete","origen_id":"%s"}', :'tr', :'f1'))) is not null, 'el mismo flete no se paga dos veces');
select public.erp_pago_anular(:'p0', 'Se registró con otro medio');
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":1000,"medio":"efectivo","origen_tipo":"flete","origen_id":"%s"}', :'tr', :'f1')::jsonb) as p1 \gset
select public.erp_pago_registrar(format('{"tipo":"pago","tercero_id":"%s","moneda":"BOB","monto":400,"medio":"efectivo","origen_tipo":"estiba","origen_id":"%s"}', :'te', :'e1')::jsonb) as p2 \gset
select public.erp_pago_urgente(:'p1', 'Prueba 582'); select public.erp_pago_urgente(:'p2', 'Prueba 582');
reset role;
select pg_temp.verificar((select estado = 'anulado' and motivo = 'Se registró con otro medio' from public.erp_pagos where id = :'p0') and pg_temp.debe(:'tr') = 1000 and public.erp__saldo_cuenta(:'caja', :'hoy') = 10000, 'el pago anulado se conserva con su motivo y no toca deuda ni caja');
select pg_temp.como(:'gg'); set local role authenticated;
select public.erp_pago_decidir(:'p1', true, null); select public.erp_pago_decidir(:'p2', true, null);
select pg_temp.como(:'jaf');
select public.erp_pago_hacer(:'p1', :'caja', 'R-1'); select public.erp_pago_hacer(:'p2', :'caja', 'R-2');
select pg_temp.verificar(pg_temp.error_de(format('select public.erp_pago_hacer(%L, %L, %L)', :'p1', :'caja', 'R-1')) is not null, 'un pago ejecutado no se ejecuta otra vez');
reset role;
select pg_temp.verificar(pg_temp.debe(:'tr') = 0 and pg_temp.debe(:'te') = 6, 'pagado el flete completo y la estiba en parte: quedan Bs 0 y Bs 6');
select pg_temp.verificar(public.erp__saldo_cuenta(:'caja', :'hoy') = 8600, 'la caja baja Bs 1.400, lo mismo que bajó la deuda');
select pg_temp.verificar((select count(*) = 1 and sum(monto_bs) = 2000 from public.erp_fletes_pendientes()), 'el segundo viaje sigue por liquidar, una sola vez');
rollback;
