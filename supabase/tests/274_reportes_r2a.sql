-- Reportes R2a · Una sola definición por indicador (plan R2, 2026-12-09).
-- Escenarios fijos en abril de 2030, dentro de BEGIN … ROLLBACK (no deja datos).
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

select id as admin from public.usuarios where 'administrador' = any(perfiles) and activo limit 1 \gset
select id as fabrica from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1 \gset
select id as destino from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1 \gset
select a.transportista_id as t1, a.vehiculo_id as v1, a.conductor_id as c1 from public.asignaciones a limit 1 \gset

insert into public.clientes (razon_social, pais) values ('QA R2a', 'BO') returning id as cli \gset

create function pg_temp.mision(p_envio uuid, p_etapa text default 'entregado') returns uuid language sql as $$
  insert into public.misiones (cliente_id, origen_id, destino_id, tonelaje_objetivo, entrega_comprometida, envio_id, fuera_programa_motivo, etapa)
  select (select id from public.clientes where razon_social = 'QA R2a'),
         (select id from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1),
         (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1), 29,
         '2030-04-30 23:59-04', p_envio, case when p_envio is null then 'Prueba fuera del Programa' end, p_etapa::public.etapa_envio
  returning id $$;
create function pg_temp.camion(p_mision uuid, p_tn numeric, p_etapa text default 'entregado') returns uuid language sql as $$
  insert into public.asignaciones (mision_id, transportista_id, vehiculo_id, conductor_id, tramo, etapa, toneladas_cargadas)
  select p_mision, a.transportista_id, a.vehiculo_id, a.conductor_id, 1, p_etapa::public.etapa_envio, p_tn from public.asignaciones a limit 1
  returning id $$;
create function pg_temp.evento(p_asig uuid, p_etapa text, p_hora timestamptz) returns void language sql as $$
  insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values (p_asig, 'cambio_etapa', p_etapa::public.etapa_envio, p_hora, 'chofer') $$;

-- ---------------------------------------------------------------- QA-R12 · salida de fábrica
select pg_temp.mision(null) as m1 \gset
select pg_temp.camion(:'m1', 29) as a1 \gset
select pg_temp.evento(:'a1', 'cargado', '2030-04-02 08:00-04');
select pg_temp.evento(:'a1', 'en_ruta', '2030-04-02 10:30-04');
select pg_temp.evento(:'a1', 'entregado', '2030-04-03 15:00-04');
select pg_temp.camion(:'m1', 0) as a1b \gset
select pg_temp.evento(:'a1b', 'cargado', '2030-04-02 09:00-04');
select pg_temp.verificar(public.salida_camion(:'a1') = '2030-04-02 10:30-04', 'QA-R12: la salida es el primer «en ruta», no el «cargado»');
select pg_temp.verificar(public.salida_camion(:'a1b') = '2030-04-02 09:00-04', 'QA-R12: sin «en ruta», la salida es el «cargado»');
delete from public.asignaciones where id = :'a1b';

-- ---------------------------------------------------------------- LOG-R10 · frontera por camión
select pg_temp.evento(:'a1', 'en_frontera', '2030-04-02 20:00-04');
select pg_temp.evento(:'a1', 'cruzo_frontera', '2030-04-03 02:00-04');
select pg_temp.verificar((public.frontera_camion(:'a1') ->> 'llegada')::timestamptz = '2030-04-02 20:00-04'
                         and (public.frontera_camion(:'a1') ->> 'cruce')::timestamptz = '2030-04-03 02:00-04',
  'LOG-R10: frontera del camión por sus etapas cuando no hay paso registrado');

-- ---------------------------------------------------------------- QA-R3 · toneladas comprometidas
-- Pedido A (caso Rosa Blanca): envío 1 baja de 145 a 29 por transporte; el saldo va a un envío con fecha posterior.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 290, '2030-04-30') returning id as ped_a \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_a', 1, 29, '2030-04-05', '2030-04-05', 'cumplido') returning id as e_a1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_a', 2, 145, '2030-04-25', '2030-04-25', 'pendiente') returning id as e_a2 \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso)
values (:'e_a1', 'reprogramado', '2030-04-05', '2030-04-05', 145, 29, 'transporte', false);
select pg_temp.mision(:'e_a1') as m_a1 \gset
select pg_temp.camion(:'m_a1', 29) as x_a1 \gset
select pg_temp.evento(:'x_a1', 'en_ruta', '2030-04-04 08:00-04');
select pg_temp.evento(:'x_a1', 'entregado', '2030-04-05 10:00-04');

-- Pedido B: envío 1 baja de 145 a 29 por transporte y el envío 2, con la MISMA fecha, sube de 29 a 145.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 174, '2030-04-30') returning id as ped_b \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_b', 1, 29, '2030-04-08', '2030-04-08', 'cumplido') returning id as e_b1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_b', 2, 145, '2030-04-08', '2030-04-08', 'pendiente') returning id as e_b2 \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso) values
  (:'e_b1', 'reprogramado', '2030-04-08', '2030-04-08', 145, 29, 'transporte', false),
  (:'e_b2', 'reprogramado', '2030-04-08', '2030-04-08', 29, 145, 'transporte', false);
select pg_temp.mision(:'e_b1') as m_b1 \gset
select pg_temp.camion(:'m_b1', 29) as x_b1 \gset
select pg_temp.evento(:'x_b1', 'en_ruta', '2030-04-07 08:00-04');
select pg_temp.evento(:'x_b1', 'entregado', '2030-04-08 10:00-04');

-- Pedido C: el cliente pidió bajar de 145 a 29.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 29, '2030-04-30') returning id as ped_c \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_c', 1, 29, '2030-04-10', '2030-04-10', 'cumplido') returning id as e_c1 \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso)
values (:'e_c1', 'reprogramado', '2030-04-10', '2030-04-10', 145, 29, 'cliente', true);
select pg_temp.mision(:'e_c1') as m_c1 \gset
select pg_temp.camion(:'m_c1', 29) as x_c1 \gset
select pg_temp.evento(:'x_c1', 'en_ruta', '2030-04-09 08:00-04');
select pg_temp.evento(:'x_c1', 'entregado', '2030-04-10 10:00-04');

-- Pedido D: subió por decisión propia de 29 a 58 y salió con 58 (se mide contra lo vigente).
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 58, '2030-04-30') returning id as ped_d \gset
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado)
values (:'ped_d', 1, 58, '2030-04-12', '2030-04-12', 'cumplido') returning id as e_d1 \gset
insert into public.cambios_compromiso (envio_id, tipo, fecha_anterior, fecha_nueva, toneladas_anterior, toneladas_nueva, causa, mueve_compromiso)
values (:'e_d1', 'reprogramado', '2030-04-12', '2030-04-12', 29, 58, 'produccion', false);
select pg_temp.mision(:'e_d1') as m_d1 \gset
select pg_temp.camion(:'m_d1', 29) as x_d1 \gset
select pg_temp.camion(:'m_d1', 29) as x_d2 \gset
select pg_temp.evento(:'x_d1', 'en_ruta', '2030-04-11 08:00-04');
select pg_temp.evento(:'x_d2', 'en_ruta', '2030-04-11 08:30-04');
select pg_temp.evento(:'x_d1', 'entregado', '2030-04-12 10:00-04');
select pg_temp.evento(:'x_d2', 'entregado', '2030-04-12 11:00-04');

select set_config('request.jwt.claims', json_build_object('sub', :'admin', 'role', 'authenticated')::text, true) \g /dev/null
create temp table cum as select x from jsonb_array_elements(public.reporte_cumplimiento('2030-04-01', '2030-04-30') -> 'envios') x;
select pg_temp.verificar((select (x ->> 'toneladas_comprometidas')::numeric from cum where x ->> 'envio_id' = :'e_a1') = 145
                         and (select (x ->> 'completo')::boolean from cum where x ->> 'envio_id' = :'e_a1') = false,
  'QA-R3: el saldo que pasó a un envío con fecha posterior por transporte sigue comprometido (incompleto)');
select pg_temp.verificar((select (x ->> 'toneladas_comprometidas')::numeric from cum where x ->> 'envio_id' = :'e_b1') = 29
                         and (select (x ->> 'completo')::boolean from cum where x ->> 'envio_id' = :'e_b1'),
  'QA-R3: el saldo que pasó a un envío con la misma fecha no es falla (completo)');
select pg_temp.verificar((select (x ->> 'toneladas_comprometidas')::numeric from cum where x ->> 'envio_id' = :'e_c1') = 29
                         and (select (x ->> 'completo')::boolean from cum where x ->> 'envio_id' = :'e_c1'),
  'QA-R3: la reducción pedida por el cliente mueve el compromiso (completo)');
select pg_temp.verificar((select (x ->> 'toneladas_comprometidas')::numeric from cum where x ->> 'envio_id' = :'e_d1') = 58
                         and (select (x ->> 'completo')::boolean from cum where x ->> 'envio_id' = :'e_d1'),
  'QA-R3: un aumento propio se mide contra las toneladas vigentes (58 t)');

-- ---------------------------------------------------------------- QA-R10, QA-R11 · reporte_entregas
create temp table ent as select x from jsonb_array_elements(public.reporte_entregas('2030-04-01', '2030-04-30')) x;
select pg_temp.verificar((select (x ->> 'fuera_programa')::boolean from ent where x ->> 'id' = :'m1')
                         and not (select (x ->> 'fuera_programa')::boolean from ent where x ->> 'id' = :'m_a1'),
  'QA-R10: reporte_entregas marca la misión fuera del Programa');
select pg_temp.verificar((select (x ->> 'salida')::timestamptz from ent where x ->> 'id' = :'m1') = '2030-04-02 10:30-04',
  'QA-R12: Operación toma la misma salida (primer «en ruta»)');
select pg_temp.verificar((select (x ->> 'docs_completos')::boolean from ent where x ->> 'id' = :'m1')
                         = not exists (select 1 from public.expediente_calcular(:'m1') e where not e.tiene and e.momento in ('salida_fabrica', 'salida_transbordo', 'entrega')),
  'QA-R11: el expediente completo de Operación es el mismo de Documentos');
select pg_temp.verificar((select (c ->> 'llegada')::timestamptz from ent, jsonb_array_elements(x -> 'camiones') c where c ->> 'id' = :'a1') = '2030-04-03 15:00-04'
                         and (select (c ->> 'llega_frontera')::timestamptz from ent, jsonb_array_elements(x -> 'camiones') c where c ->> 'id' = :'a1') = '2030-04-02 20:00-04',
  'reporte_entregas trae la llegada al destino y la frontera de cada camión');

-- ---------------------------------------------------------------- LOG-R8 · costo por fecha de salida
-- Camión que salió el 28/04 y aún no entrega: cuenta en abril. Camión que salió el 30/03 y entregó el 01/04: no.
select pg_temp.mision(null, 'en_ruta') as m_c \gset
select pg_temp.camion(:'m_c', 29, 'en_ruta') as y1 \gset
select pg_temp.evento(:'y1', 'en_ruta', '2030-04-28 08:00-04');
select pg_temp.mision(null) as m_e \gset
select pg_temp.camion(:'m_e', 29) as y2 \gset
select pg_temp.evento(:'y2', 'en_ruta', '2030-03-30 08:00-04');
select pg_temp.evento(:'y2', 'entregado', '2030-04-01 10:00-04');
create temp table cos as select x from jsonb_array_elements(public.reporte_costos('2030-04-01', '2030-04-30') -> 'camiones') x;
select pg_temp.verificar(exists (select 1 from cos where x ->> 'asignacion_id' = :'y1'),
  'LOG-R8: un camión que salió en el período cuenta aunque no haya entregado');
select pg_temp.verificar(not exists (select 1 from cos where x ->> 'asignacion_id' = :'y2'),
  'LOG-R8: un camión que salió el mes anterior no cuenta aunque entregue en el período');
select pg_temp.verificar((select (x ->> 'salida')::timestamptz from cos where x ->> 'asignacion_id' = :'y1') = '2030-04-28 08:00-04',
  'LOG-R8: reporte_costos devuelve la salida de cada camión');

-- ---------------------------------------------------------------- Decisión 3 · llegada estimada al salir
alter table public.asignaciones enable trigger asignaciones_eta_al_salir;
select pg_temp.mision(null, 'cargado') as m_eta \gset
select pg_temp.camion(:'m_eta', 29, 'cargado') as z1 \gset
update public.asignaciones set etapa = 'en_ruta' where id = :'z1';
select pg_temp.verificar((select eta_hasta is not null and eta_desde is not null and eta_desde <= eta_hasta and eta_desde > now()
                            from public.asignaciones where id = :'z1'),
  'Decisión 3: al pasar a «en ruta» se guarda la llegada estimada (desde ≤ hasta)');
select eta_hasta as eta1 from public.asignaciones where id = :'z1' \gset
update public.asignaciones set etapa = 'en_frontera' where id = :'z1';
select pg_temp.verificar((select eta_hasta from public.asignaciones where id = :'z1') = :'eta1'::timestamptz,
  'Decisión 3: la llegada estimada se guarda una sola vez (no cambia en la frontera)');
-- Un camión del tramo 1 con transbordo no recibe estimación (no llega al destino).
insert into public.tramos (mision_id, numero, transportista_id) values (:'m_eta', 2, :'t1');
select pg_temp.camion(:'m_eta', 29, 'cargado') as z2 \gset
update public.asignaciones set etapa = 'en_ruta' where id = :'z2';
select pg_temp.verificar((select eta_hasta is null from public.asignaciones where id = :'z2'),
  'Decisión 3: el camión del tramo 1 con transbordo no recibe llegada estimada al destino');

-- Permisos: las funciones nuevas no se llaman desde el panel ni sin sesión.
select pg_temp.verificar(not has_function_privilege('anon', 'public.salida_camion(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.eta_al_salir(uuid,timestamptz)', 'execute')
                         and has_function_privilege('authenticated', 'public.reporte_costos(date,date)', 'execute')
                         and not has_function_privilege('anon', 'public.reporte_entregas(date,date,uuid,text,uuid)', 'execute'),
  'Permisos: funciones internas sin acceso; reportes solo con sesión');

rollback;
\o
