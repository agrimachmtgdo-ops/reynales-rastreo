-- Fletes solo en Bs y tipo de cambio diario: el $us de referencia usa el tipo de cambio del día de cada viaje.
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

insert into auth.users (email) values ('adm148@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log148@reynales.test') returning id as log \gset
insert into auth.users (email) values ('com148@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select (now() at time zone 'America/La_Paz')::date as hoy \gset

select pg_temp.verificar((select count(*) from public.tipos_cambio) = 1, 'el valor vigente pasa a ser el tipo de cambio de hoy');

-- Solo el administrador carga el tipo de cambio del día.
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_dia(%L, 7)', :'hoy')) like '%Solo el administrador%', 'logística no cambia el tipo de cambio');
select pg_temp.verificar((select count(*) from public.tipos_cambio) = 1, 'logística ve los tipos de cambio');
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.tipos_cambio) = 0, 'comercial no ve los tipos de cambio');
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_dia(%L, 60)', :'hoy')) like '%entre 1 y 50%', 'valor fuera de rango');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_dia(%L, 9)', (:'hoy'::date + 5)::text)) like '%fecha válida%', 'no se cargan fechas futuras');
select public.fijar_tipo_cambio_dia((:'hoy'::date - 10), 10) \g /dev/null
select public.fijar_tipo_cambio_dia(:'hoy', 12.5) \g /dev/null
select pg_temp.verificar(public.tipo_cambio_del_dia(:'hoy'::date - 5) = 10, 'un día sin dato usa el último anterior');
select pg_temp.verificar(public.tipo_cambio_del_dia(:'hoy'::date - 400) = 10, 'antes del primer dato usa el primero');
select pg_temp.verificar(public.tipo_cambio_usd() = 12.5, 'tipo_cambio_usd devuelve el de hoy');
select public.fijar_tipo_cambio_usd(12.6) \g /dev/null
select pg_temp.verificar(public.tipo_cambio_del_dia(:'hoy') = 12.6, 'fijar_tipo_cambio_usd corrige el de hoy');
reset role;

-- Fletes solo en bolivianos.
select pg_temp.verificar((select count(*) from pg_constraint where conname in ('solicitudes_camiones_solo_bs', 'costos_viaje_solo_bs', 'costos_ajuste_solo_bs', 'tarifas_ruta_solo_bs') and convalidated) = 4, 'solicitudes, costos, ajustes y tarifario solo en Bs');

-- Un camión de hace 10 días: su $us usa el tipo de cambio de ese día (10), no el de hoy (12,6).
insert into public.clientes (razon_social, pais) values ('Cliente 148', 'BO') returning id as cli \gset
insert into public.transportistas (razon_social) values ('Trans 148') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 148') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1480AAA') returning id as v1 \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as puno from public.ubicaciones where nombre = 'Puno' \gset
insert into public.misiones (cliente_id, origen_id, destino_id) values (:'cli', :'fab', :'puno') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, toneladas_cargadas, creado_en)
values (:'m1', :'t1', :'c1', :'v1', 29, now() - interval '10 days') returning id as a1 \gset
set role authenticated;
select pg_temp.como(:'log');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_costo_viaje(%L, 100, %L, %L)', :'a1', 'viaje', 'USD')) is not null, 'no se anota un costo en dólares');
select public.fijar_costo_viaje(:'a1', 5000, 'viaje', 'BOB') \g /dev/null
reset role;
select pg_temp.verificar((select costo_bs = 5000 and costo_usd = 500 and tipo_cambio = 10 and fecha_cambio = :'hoy'::date - 10
                            from public.costos_camiones(null) where asignacion_id = :'a1'), 'Bs tal cual y $us al tipo de cambio del día del viaje');
-- Cambiar el tipo de cambio de hoy no cambia ese viaje.
set role authenticated;
select pg_temp.como(:'adm');
select public.fijar_tipo_cambio_dia(:'hoy', 7) \g /dev/null
reset role;
select pg_temp.verificar((select costo_usd = 500 from public.costos_camiones(null) where asignacion_id = :'a1'), 'el tipo de cambio de hoy no reescribe viajes pasados');
