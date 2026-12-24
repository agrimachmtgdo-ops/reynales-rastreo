-- F01-B. Dos órdenes posibles de registro y una sola transición por salida.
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

begin;
insert into auth.users (email) values ('log605@reynales.test') returning id as log \gset
insert into auth.users (email) values ('pro605@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com605@reynales.test') returning id as com \gset
insert into auth.users (email) values ('gua605@reynales.test') returning id as gua \gset
insert into auth.users (email) values ('adm605@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Logística 605', perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, nombre = 'Producción 605', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Comercial 605', perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, nombre = 'Admin 605', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Guardia 605' where id = :'gua';

insert into public.clientes (razon_social, pais) values ('Cliente 605', 'BO') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.productos (nombre, presentacion) values ('Harina 605', 'Sacos de 50 kg') returning id as prod \gset
insert into public.transportistas (razon_social) values ('Trans 605') returning id as t1 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 605') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '605PFK') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '605ABC') returning id as v2 \gset
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
  values (:'cli', 'Harina 605', :'dest', 'CPT', 'confirmado', 58, current_date + 30) returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado, camiones_necesarios)
  values (:'ped', 1, 58, current_date, current_date + 3, 'pendiente', 2) returning id as env \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura, envio_id)
  values (:'cli', :'fab', :'dest', :'prod', 'F-605', :'env') returning id as m1 \gset
-- Solicitud registrada después de la presentación: presentación hace 5 h, creada hace 4 h.
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, presentacion, tarifa, tarifa_tipo, estado, creado_por, creado_en, respondido_en)
  values (:'env', :'t1', 2, now() - interval '5 hours', 48, 'bolsa', 'confirmado', :'log', now() - interval '4 hours', now() - interval '4 hours' + interval '23 seconds')
  returning id as s1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v1', :'s1') returning id as a1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, solicitud_id)
  values (:'m1', :'t1', :'c1', :'v2', :'s1') returning id as a2 \gset



-- Aislar la preparación de la carga de la inspección. Los eventos probados sí ejecutan todos los controles.
set local session_replication_role = replica;
update public.asignaciones set llegada_fabrica = now() - interval '3 hours',
  inicio_carga = now() - interval '2 hours', toneladas_cargadas = 29
where id in (:'a1', :'a2');
update public.asignaciones set fin_carga = now() - interval '1 hour' where id = :'a1';
set local session_replication_role = origin;
select pg_temp.como(:'adm');
select pg_temp.verificar((select etapa = 'programado' from public.asignaciones where id = :'a1'), 'el cierre solo no despacha');
update public.asignaciones set salida_porteria = now() - interval '20 minutes',
  salida_porteria_por = :'gua', salida_porteria_autorizada = true where id = :'a1';
select pg_temp.verificar((select etapa = 'en_ruta' from public.asignaciones where id = :'a1'), 'la puerta despacha tras el cierre');
update public.asignaciones set salida_porteria = now() - interval '15 minutes',
  salida_porteria_por = :'gua', salida_porteria_autorizada = false, salida_porteria_motivo = 'Sin cierre al salir' where id = :'a2';
select pg_temp.verificar((select etapa = 'programado' from public.asignaciones where id = :'a2'), 'esperar el cierre o la liberación');
update public.asignaciones set liberado_en = now(), liberado_motivo = 'Liberación de prueba' where id = :'a2';
select pg_temp.verificar((select etapa = 'en_ruta' and not salida_porteria_autorizada and salida_porteria_motivo = 'Sin cierre al salir'
  from public.asignaciones where id = :'a2'), 'avanza sin convertir la excepción en autorización');
update public.asignaciones set salida_porteria = salida_porteria where id in (:'a1', :'a2');
select pg_temp.verificar((select count(*) = 2 and count(distinct a.id) = 2 and bool_and(e.ocurrido_en = a.salida_porteria)
  from public.asignaciones a join public.eventos e on e.asignacion_id = a.id
  where a.id in (:'a1', :'a2') and e.tipo = 'cambio_etapa' and e.etapa_nueva = 'en_ruta'), 'un evento por viaje con hora de puerta');
select pg_temp.verificar((select despachado_kg = 58000 and entregado_kg = 0
  from public.erp__ciclo_envios(:'ped') where envio_id = :'env'), 'Comercial cuenta las salidas una vez y no registra entregas');
rollback;
