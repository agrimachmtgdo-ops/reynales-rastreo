-- Reportes R1 · Seguridad y cifras falsas (revisión de reportes de misiones, 2026-12-07).
-- Escenarios fijos en marzo de 2030, dentro de BEGIN … ROLLBACK (no deja datos).
\set ON_ERROR_STOP 1
\set QUIET on
\pset tuples_only on
\pset format unaligned
\o /dev/null
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;

alter table public.misiones disable trigger user;
alter table public.asignaciones disable trigger user;
alter table public.tramos disable trigger user;
alter table public.programa_envios disable trigger user;
alter table public.pruebas_entrega disable trigger user;

-- Actores tomados de la semilla.
select id as admin from public.usuarios where 'administrador' = any(perfiles) and activo limit 1 \gset
select id as com_a from public.usuarios where perfiles = array['comercial']::text[] and activo order by id limit 1 \gset
select id as com_b from public.usuarios where perfiles = array['comercial']::text[] and activo and id <> :'com_a' order by id limit 1 \gset
select id as fabrica from public.ubicaciones where tipo = 'fabrica' limit 1 \gset
select id as destino from public.ubicaciones where tipo = 'destino' and pais = 'BO' limit 1 \gset
select a.transportista_id as t1, a.vehiculo_id as v1, a.conductor_id as c1 from public.asignaciones a limit 1 \gset
select a.transportista_id as t2, a.vehiculo_id as v2, a.conductor_id as c2 from public.asignaciones a where a.transportista_id <> :'t1' limit 1 \gset

-- Clientes de prueba: X (de la comercial B, sin ventana) y Y (con ventana 08:00–12:00).
insert into public.clientes (razon_social, pais, comercial_id) values ('QA Cliente X', 'BO', :'com_b') returning id as cli_x \gset
insert into public.clientes (razon_social, pais, ventana_desde, ventana_hasta) values ('QA Cliente Y', 'BO', '08:00', '12:00') returning id as cli_y \gset

-- Pedido con hito «entrega» y cuatro envíos comprometidos en marzo de 2030 (lejos de la semilla).
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli_x', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 300, '2030-04-30') returning id as ped \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped', 1, 29, '2030-03-31', '2030-03-31', 'cumplido') returning id as env1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped', 2, 29, '2030-03-20', '2030-03-20', 'cumplido') returning id as env2 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped', 3, 29, '2030-03-10', '2030-03-10', 'cumplido') returning id as env3 \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso)
values (:'env3', 'reprogramado', '2030-03-10', '2030-03-10', 145, 29, 'transporte', false);
-- Pedido del cliente Y (ventana horaria).
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli_y', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 29, '2030-04-30') returning id as ped_y \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_y', 1, 29, '2030-03-15', '2030-03-15', 'cumplido') returning id as env_y \gset

-- Fábrica de misiones: (envío, cliente, comprometida) → misión entregada con camión(es) y eventos.
create function pg_temp.mision(p_cliente uuid, p_envio uuid, p_comp timestamptz, p_motivo text) returns uuid language sql as $$
  insert into public.misiones (cliente_id, origen_id, destino_id, tonelaje_objetivo, entrega_comprometida, envio_id, fuera_programa_motivo, etapa)
  select p_cliente, (select id from public.ubicaciones where tipo = 'fabrica' limit 1),
         (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' limit 1), 29, p_comp, p_envio, p_motivo, 'entregado'
  returning id $$;
create function pg_temp.camion(p_mision uuid, p_tramo int, p_t uuid, p_v uuid, p_c uuid, p_tn numeric, p_salida timestamptz, p_entrega timestamptz,
                               p_origen_entrega public.origen_evento default 'chofer') returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.asignaciones (mision_id, transportista_id, vehiculo_id, conductor_id, tramo, etapa, toneladas_cargadas, toneladas_declaradas)
  values (p_mision, p_t, p_v, p_c, p_tramo, 'entregado', case when p_tramo = 1 then p_tn end, case when p_tramo > 1 then p_tn end) returning id into v;
  insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values
    (v, 'cambio_etapa', 'en_ruta', p_salida, 'chofer'),
    (v, 'cambio_etapa', 'entregado', p_entrega, p_origen_entrega);
  return v;
end $$;

-- E1 · Cruce de medianoche: entregado 31/03/2030 23:30 La Paz (= 01/04 03:30 UTC), comprometido el 31/03.
select pg_temp.mision(:'cli_x', :'env1', '2030-03-31 23:59-04', null) as m1 \gset
select pg_temp.camion(:'m1', 1, :'t1', :'v1', :'c1', 29, '2030-03-30 08:00-04', '2030-03-31 23:30-04') as a1 \gset

-- E2 · Transbordo: tramo 1 llega al transbordo 18/03 10:00, la recepción (que cierra el tramo 1) se registra 19/03 09:00;
--      tramo 2 sale 19/03 12:00 y entrega 20/03 10:00. 29 t pesadas en fábrica, 29 t declaradas en el tramo 2.
select pg_temp.mision(:'cli_x', :'env2', '2030-03-20 23:59-04', null) as m2 \gset
insert into public.tramos (mision_id, numero, transportista_id) values (:'m2', 2, :'t2');
select pg_temp.camion(:'m2', 1, :'t1', :'v1', :'c1', 29, '2030-03-17 08:00-04', '2030-03-19 09:00-04', 'sistema') as a2t1 \gset
update public.asignaciones set llegada_transbordo = '2030-03-18 10:00-04' where id = :'a2t1';
select pg_temp.camion(:'m2', 2, :'t2', :'v2', :'c2', 29, '2030-03-19 12:00-04', '2030-03-20 10:00-04') as a2t2 \gset

-- E3 · Envío redistribuido (145 → 29 por causa propia) y entregado completo y a tiempo.
select pg_temp.mision(:'cli_x', :'env3', '2030-03-10 23:59-04', null) as m3 \gset
select pg_temp.camion(:'m3', 1, :'t1', :'v1', :'c1', 29, '2030-03-09 08:00-04', '2030-03-10 10:00-04') as a3 \gset

-- E4 · Fuera de programa (sin envío) entregada a mano por despacho, sin prueba de entrega.
select pg_temp.mision(:'cli_x', null, '2030-03-12 23:59-04', 'Viaje urgente pedido por teléfono') as m4 \gset
select pg_temp.camion(:'m4', 1, :'t1', :'v1', :'c1', 25, '2030-03-11 08:00-04', '2030-03-12 10:00-04', 'despacho') as a4 \gset

-- E5 · Cliente con ventana 08–12: llega 15/03 18:00 (fuera de ventana, mismo día).
select pg_temp.mision(:'cli_y', :'env_y', '2030-03-15 23:59-04', null) as m5 \gset
select pg_temp.camion(:'m5', 1, :'t1', :'v1', :'c1', 29, '2030-03-14 08:00-04', '2030-03-15 18:30-04') as a5 \gset
update public.asignaciones set llegada_destino = '2030-03-15 18:00-04' where id = :'a5';

-- E6 · Camión «reemplazado» (simulación de M3b como cancelado con peso): no debe sumar.
select pg_temp.camion(:'m3', 1, :'t2', :'v2', :'c2', 29, '2030-03-09 07:00-04', '2030-03-09 09:00-04') as a6 \gset
update public.asignaciones set etapa = 'cancelado' where id = :'a6';


-- QA-R4 · Envío EN CURSO cuya única misión ya se entregó (faltan camiones): no se mide todavía.
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped', 4, 90, '2030-03-25', '2030-03-25', 'en_curso') returning id as env4 \gset
select pg_temp.mision(:'cli_x', :'env4', '2030-03-25 23:59-04', null) as m6 \gset
select pg_temp.camion(:'m6', 1, :'t1', :'v1', :'c1', 30, '2030-03-24 08:00-04', '2030-03-25 10:00-04') as a7 \gset

-- Prueba de entrega del cliente X (para mermas_entrega).
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, kg_despachados, origen, registrada_en)
values (:'a1', 'Almacén X', 28900, 29000, 'logistica', '2030-03-31 23:40-04');

-- Lectura como administración.
select set_config('request.jwt.claims', json_build_object('sub', :'admin', 'role', 'authenticated')::text, true) \g /dev/null
create temp table ent as select x from jsonb_array_elements(public.reporte_entregas('2030-03-01', '2030-03-31')) x;
create temp table cum as select x from jsonb_array_elements(public.reporte_cumplimiento('2030-03-01', '2030-03-31') -> 'envios') x;

select pg_temp.verificar((select (x ->> 'llegada_transbordo')::timestamptz from ent where x ->> 'id' = :'m2') = '2030-03-18 10:00-04',
  'QA-R5: la llegada al transbordo es la llegada real, no la hora de la recepción');
select pg_temp.verificar((select (c ->> 'fin')::timestamptz from ent, jsonb_array_elements(x -> 'camiones') c where c ->> 'id' = :'a2t1') = '2030-03-18 10:00-04',
  'QA-R5: el viaje del camión del tramo 1 termina al llegar al transbordo');
select pg_temp.verificar((select (c ->> 'fin')::timestamptz from ent, jsonb_array_elements(x -> 'camiones') c where c ->> 'id' = :'a2t2') = '2030-03-20 10:00-04',
  'QA-R5: el camión del último tramo sigue terminando en su entrega');
select pg_temp.verificar((select (x ->> 'toneladas')::numeric from ent where x ->> 'id' = :'m2') = 29,
  'Transbordo: la misión suma solo el tramo 1 (29 t)');
select pg_temp.verificar(not exists (select 1 from cum where x ->> 'envio_id' = :'env4'),
  'QA-R4: un envío en curso con su primera misión entregada no se mide antes de vencer');
select pg_temp.verificar((select x ->> 'medicion' from cum where x ->> 'envio_id' = :'env1') = 'medido'
                         and (select (x ->> 'a_tiempo')::boolean from cum where x ->> 'envio_id' = :'env1'),
  'QA-R4: un envío cumplido se sigue midiendo (31/03, a tiempo)');
select pg_temp.verificar((select (x ->> 'llegada')::timestamptz from cum where x ->> 'envio_id' = :'env_y') = '2030-03-15 18:00-04',
  'Ventana horaria: la llegada a destino antes de la entrega es la que cuenta');
update public.asignaciones set llegada_destino = '2030-03-16 09:00-04' where id = :'a5';
select pg_temp.verificar((select (x ->> 'llegada')::timestamptz from jsonb_array_elements(public.reporte_cumplimiento('2030-03-01', '2030-03-31') -> 'envios') x
                           where x ->> 'envio_id' = :'env_y') = '2030-03-15 18:30-04',
  'QA-R13: una llegada registrada después de la entrega no cuenta (se usa la entrega)');
select pg_temp.verificar(exists (select 1 from ent where x ->> 'cliente_id' = :'cli_x'),
  'La administración ve las entregas del cliente X');
select pg_temp.verificar(exists (select 1 from public.mermas_entrega('2030-03-01', '2030-03-31')),
  'La administración ve las mermas');

-- La comercial A no ve al cliente X (de la comercial B).
select set_config('request.jwt.claims', json_build_object('sub', :'com_a', 'role', 'authenticated')::text, true) \g /dev/null
select pg_temp.verificar(public.solo_clientes_propios(), 'La comercial A ve solo sus clientes');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(public.reporte_entregas('2030-03-01', '2030-03-31')) x where x ->> 'cliente_id' = :'cli_x'),
  'QA-R1: reporte_entregas no muestra a la comercial A las entregas de un cliente de la comercial B');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.reporte_entregas('2030-03-01', '2030-03-31')) x where x ->> 'cliente_id' = :'cli_y'),
  'QA-R1: la comercial A sí ve un cliente sin comercial asignado');
select pg_temp.verificar(not exists (select 1 from public.mermas_entrega('2030-03-01', '2030-03-31')),
  'QA-R1: mermas_entrega no muestra a la comercial A las entregas del cliente de la comercial B');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(public.reporte_cumplimiento('2030-03-01', '2030-03-31') -> 'envios') x where x ->> 'cliente_id' = :'cli_x'),
  'reporte_cumplimiento sigue sin mostrar a la comercial A el cliente de la comercial B');

rollback;
\o
