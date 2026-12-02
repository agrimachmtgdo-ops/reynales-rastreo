-- Almacén · Fase B3: cargar el camión desde el inventario de lotes, saldo, alerta o bloqueo.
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

insert into auth.users (email) values ('alm136@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('com136@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
insert into auth.users (email) values ('adm136@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 136', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 136') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 136') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1360ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-136') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

select pg_temp.como(:'alm');
set role authenticated;
-- Lote liberado (inventario inicial) y lote en producción.
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 600,
  'codigo', 'T136-LIB', 'inicial', true)) as lib \gset
select public.registrar_lote_producido(jsonb_build_object('producto_id', :'har', 'presentacion', 'saco_50', 'unidades', 300,
  'codigo', 'T136-PRO')) as pro \gset
select pg_temp.verificar((select estado = 'liberado' and saldo_unidades = 600 from public.lotes_producidos where id = :'lib'), 'lote liberado con 600 sacos');

-- Carga normal: el saldo baja solo.
select public.cargar_lote_producido(:'a1', :'lib', 400) as c1 \gset
select pg_temp.verificar((select saldo_unidades = 200 and saldo_kg = 10000 from public.lotes_producidos where id = :'lib'), 'cargar 400 sacos deja 200 de saldo');
select pg_temp.verificar((select lote = 'T136-LIB' and unidades = 400 and kg = 20000 and lote_producido_id = :'lib' from public.cargas_lote where id = :'c1'), 'el camión lleva el lote enlazado al inventario');
select pg_temp.verificar((select kg_lotes = 20000 from public.asignaciones where id = :'a1'), 'el total de lotes del camión se actualiza');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cargar_lote_producido('%s', '%s', 201)$$, :'a1', :'lib')) like '%solo quedan 200 sacos%', 'no se carga más que el saldo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cargar_lote_producido('%s', '%s', 2.5)$$, :'a1', :'lib')) like '%enteros%', 'sacos en números enteros');
select public.cargar_lote_producido(:'a1', :'lib', 50);
select pg_temp.verificar((select count(*) = 1 and sum(unidades) = 450 from public.cargas_lote where asignacion_id = :'a1' and lote_producido_id = :'lib'), 'el mismo lote dos veces se suma en una fila');
select pg_temp.verificar((select saldo_unidades = 150 from public.lotes_producidos where id = :'lib'), 'saldo 150 tras la segunda carga');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_lote('%s', '%s', '{"producto_id":"%s","lote":"T136-LIB","presentacion":"saco_50","unidades":10}')$$, :'a1', :'c1', :'har')) like '%quítelo y vuelva a cargarlo%', 'un lote del inventario no se corrige a mano');

-- Lote no liberado: modo alerta carga y deja alerta.
select public.cargar_lote_producido(:'a1', :'pro', 100) as c2 \gset
select pg_temp.verificar((select count(*) = 1 from public.eventos where asignacion_id = :'a1' and tipo = 'incidencia' and detalle ->> 'motivo' = 'lote_no_liberado' and detalle ->> 'lote' = 'T136-PRO'), 'modo alerta: carga y deja alerta en la misión');

-- Quitar devuelve al saldo.
select public.quitar_lote(:'c2');
select pg_temp.verificar((select saldo_unidades = 300 from public.lotes_producidos where id = :'pro'), 'quitar el lote devuelve 100 sacos al saldo');
select pg_temp.verificar((select count(*) = 1 from public.movimientos_lote where lote_id = :'pro' and tipo = 'devolucion' and unidades = 100 and asignacion_id = :'a1'), 'queda el movimiento de devolución');

-- Bloqueo: solo el administrador lo activa.
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_lotes_bloquear_no_liberado(true)$$) like 'Solo el administrador%', 'almacén no cambia el bloqueo');
select pg_temp.como(:'adm');
select public.fijar_lotes_bloquear_no_liberado(true);
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cargar_lote_producido('%s', '%s', 10)$$, :'a1', :'pro')) like '%bloqueo está activo%', 'modo bloqueo: un lote en producción no se carga');
select pg_temp.verificar((select saldo_unidades = 300 from public.lotes_producidos where id = :'pro'), 'el bloqueo no toca el saldo');

-- Permisos
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cargar_lote_producido('%s', '%s', 1)$$, :'a1', :'lib')) like 'Solo almacén%', 'comercial no carga lotes');
select pg_temp.verificar(pg_temp.error_de($$select public.cargar_lote_producido_sumar(gen_random_uuid(), 1, 1)$$) is not null, 'la suma interna no se puede llamar directo');

reset role;
select set_config('request.jwt.claims', '', false);
update public.configuracion set valor = 'false'::jsonb where clave = 'lotes_bloquear_no_liberado';
delete from public.cargas_lote where asignacion_id = :'a1';
delete from public.lotes_producidos where id in (:'lib', :'pro');
