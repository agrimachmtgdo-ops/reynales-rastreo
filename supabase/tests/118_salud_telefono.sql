-- App de choferes A1: estado del teléfono (versión, batería, GPS, permiso) junto al lote.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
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
create function pg_temp.como_chofer(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated', 'is_anonymous', true)::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.como_chofer(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm118@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('log118@reynales.test') returning id as log \gset
insert into auth.users (is_anonymous) values (true) returning id as chofer \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';

insert into public.clientes (razon_social, pais) values ('Cliente 118', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 118') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 118') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1180ABC') returning id as v1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, factura)
  values (:'cli', :'fab', :'dest', 'F-118') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id)
  values (:'m1', :'t1', :'c1', :'v1') returning id as a1 \gset

-- Viaje iniciado con la política vigente aceptada.
select pg_temp.como(:'adm');
set role authenticated;
select codigo as codigo from public.crear_invitacion(:'a1') \gset
reset role;
select version as pol from public.politicas_rastreo where vigente \gset
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.activar_invitacion(:'codigo', 'android-118') \g /dev/null
select public.aceptar_politica(:'a1', :'pol') \g /dev/null

-- Antes de iniciar: no se guarda nada (tampoco el estado del teléfono).
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb, '{"v":"0.2.0","bat":80}'::jsonb) as r0 \gset
select pg_temp.verificar(not (:'r0'::jsonb ->> 'rastrear')::boolean and (:'r0'::jsonb ->> 'version_minima') = '0.1.9'
  and not (:'r0'::jsonb ->> 'actualizacion_critica')::boolean, 'antes de iniciar no rastrea y responde versión mínima y actualización crítica');
reset role;
select pg_temp.verificar((select tel_estado_en is null from public.asignaciones where id = :'a1'), 'sin viaje iniciado no guarda el estado del teléfono');

select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.marcar_etapa_chofer(:'a1', 'cargado') \g /dev/null
select extract(epoch from now())::bigint + 2 as t \gset
select public.registrar_posiciones_v2(:'a1', jsonb_build_array(jsonb_build_array(:t, -1902000, -6526000, 60, 10, 0)),
  '{"v":"0.2.0+ab12cd34","bat":37.6,"carga":false,"gps":true,"perm":true}'::jsonb) as r1 \gset
select pg_temp.verificar((:'r1'::jsonb ->> 'nuevas')::int = 1 and (:'r1'::jsonb ->> 'rastrear')::boolean, 'guarda el punto como la función original');
reset role;
select pg_temp.verificar((select tel_version = '0.2.0+ab12cd34' and tel_bateria = 38 and not tel_cargando and tel_gps and tel_permiso and tel_estado_en is not null
  from public.asignaciones where id = :'a1'), 'guarda versión, batería redondeada, carga, GPS y permiso');

-- Datos raros: se ignoran sin perder el lote.
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb, '{"bat":250,"gps":"si"}'::jsonb) \g /dev/null
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb, '"texto"'::jsonb) \g /dev/null
select public.registrar_posiciones_v2(:'a1', '[]'::jsonb) \g /dev/null
reset role;
select pg_temp.verificar((select tel_bateria = 38 and tel_gps from public.asignaciones where id = :'a1'), 'valores fuera de rango no pisan el último estado');

-- Otro usuario sin acceso: error igual que la función original.
insert into auth.users (is_anonymous) values (true) returning id as intruso \gset
select pg_temp.como_chofer(:'intruso');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_posiciones_v2(%L, '[]'::jsonb, '{"bat":5}'::jsonb)$$, :'a1')) like 'Sin acceso%', 'sin acceso no guarda nada');
reset role;
select pg_temp.verificar((select tel_bateria = 38 from public.asignaciones where id = :'a1'), 'el intruso no cambió el estado');

-- Actualización crítica configurable.
update public.configuracion set valor = 'true'::jsonb where clave = 'app_chofer_actualizacion_critica';
select pg_temp.como_chofer(:'chofer');
set role authenticated;
select pg_temp.verificar((public.registrar_posiciones_v2(:'a1', '[]'::jsonb) ->> 'actualizacion_critica')::boolean, 'avisa la actualización crítica');
reset role;
update public.configuracion set valor = 'false'::jsonb where clave = 'app_chofer_actualizacion_critica';
