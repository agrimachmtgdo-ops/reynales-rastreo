-- Reportes R3b · eventos y liquidación de transportistas (plan R3, 2026-12-09).
-- Escenarios fijos en junio de 2030, dentro de BEGIN … ROLLBACK (no deja datos).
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
create function pg_temp.falla(p_sql text, p_texto text) returns boolean language plpgsql as $$
begin
  execute p_sql;
  return false;
exception when others then
  return position(p_texto in sqlerrm) > 0;
end $$;

alter table public.misiones disable trigger user;
alter table public.asignaciones disable trigger user;
alter table public.pruebas_entrega disable trigger user;
alter table public.recepciones_transbordo disable trigger user;
alter table public.eventos disable trigger user;

select id as admin from public.usuarios where 'administrador' = any(perfiles) and activo limit 1 \gset
select id as destino from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1 \gset
select a.transportista_id as tr from public.asignaciones a limit 1 \gset
insert into public.clientes (razon_social, pais) values ('QA R3b', 'BO') returning id as cli \gset

-- Pedido con precio USD 400/t al tipo de cambio 7 y su envío del 10 de junio.
insert into public.pedidos (cliente_id, producto, destino_id, incoterm, hito, estado, toneladas, entrega_hasta)
values (:'cli', 'Torta de soya', :'destino', 'CPT', 'entrega', 'en_ejecucion', 116, '2030-06-30') returning id as ped \gset
insert into public.condiciones_pedido (pedido_id, precio_t, moneda, tipo_cambio, terminos_pago, medio_pago)
values (:'ped', 400, 'USD', 7, 'anticipado', 'transferencia');
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_comprometida, entrega_vigente, estado, fecha_carga_planificada)
values (:'ped', 1, 116, '2030-06-12', '2030-06-12', 'cumplido', '2030-06-10') returning id as env \gset
insert into public.solicitudes_camiones (envio_id, transportista_id, camiones_pedidos, camiones_confirmados, presentacion, estado)
values (:'env', :'tr', 4, 4, '2030-06-10 07:00-04', 'confirmado') returning id as sol \gset

create function pg_temp.mision() returns uuid language sql as $$
  insert into public.misiones (cliente_id, origen_id, destino_id, tonelaje_objetivo, entrega_comprometida, envio_id, etapa)
  select (select id from public.clientes where razon_social = 'QA R3b'),
         (select id from public.ubicaciones where tipo = 'fabrica' and punto is not null limit 1),
         (select id from public.ubicaciones where tipo = 'destino' and pais = 'BO' and punto is not null limit 1), 29,
         '2030-06-12 23:59-04', (select e.id from public.programa_envios e join public.pedidos p on p.id = e.pedido_id
                                  join public.clientes c on c.id = p.cliente_id where c.razon_social = 'QA R3b'), 'entregado'
  returning id $$;
create function pg_temp.camion(p_mision uuid) returns uuid language sql as $$
  insert into public.asignaciones (mision_id, transportista_id, vehiculo_id, conductor_id, tramo, etapa, toneladas_cargadas, solicitud_id)
  select p_mision, a.transportista_id, a.vehiculo_id, a.conductor_id, 1, 'entregado', 29,
         (select s.id from public.solicitudes_camiones s join public.programa_envios e on e.id = s.envio_id
            join public.pedidos p on p.id = e.pedido_id join public.clientes c on c.id = p.cliente_id where c.razon_social = 'QA R3b')
    from public.asignaciones a limit 1
  returning id $$;
create function pg_temp.salida(p_asig uuid, p_hora timestamptz) returns void language sql as $$
  insert into public.eventos (asignacion_id, tipo, etapa_nueva, ocurrido_en, origen) values (p_asig, 'cambio_etapa', 'en_ruta', p_hora, 'chofer') $$;

select pg_temp.mision() as m \gset
-- a1: llega 3 h tarde a fábrica; a2: llega 1 h tarde (dentro de 2 h); a3: no se presentó;
-- a4: llega 9 h después de lo estimado (4 h en un bloqueo) y con faltante de 1 %; a5: llega 4 h después, sin faltante.
select pg_temp.camion(:'m') as a1 \gset
select pg_temp.camion(:'m') as a2 \gset
select pg_temp.camion(:'m') as a3 \gset
select pg_temp.camion(:'m') as a4 \gset
select pg_temp.camion(:'m') as a5 \gset
update public.asignaciones set llegada_fabrica = '2030-06-10 10:00-04' where id = :'a1';
update public.asignaciones set llegada_fabrica = '2030-06-10 08:00-04' where id = :'a2';
update public.asignaciones set ausencia_causa = 'No aceptó el precio', etapa = 'cancelado' where id = :'a3';
update public.asignaciones set eta_hasta = '2030-06-11 10:00-04', llegada_destino = '2030-06-11 19:00-04' where id = :'a4';
update public.asignaciones set eta_hasta = '2030-06-11 10:00-04', llegada_destino = '2030-06-11 14:00-04' where id = :'a5';
select pg_temp.salida(:'a1', '2030-06-10 12:00-04');
select pg_temp.salida(:'a2', '2030-06-10 12:00-04');
select pg_temp.salida(:'a4', '2030-06-10 12:00-04');
select pg_temp.salida(:'a5', '2030-06-10 12:00-04');
insert into public.pruebas_entrega (asignacion_id, recibido_por, kg_recibidos, kg_despachados, novedad, origen, registrada_en)
values (:'a4', 'QA Cliente', 28710, 29000, 'sin_novedad', 'logistica', '2030-06-11 19:30-04'),
       (:'a5', 'QA Cliente', 29000, 29000, 'sin_novedad', 'logistica', '2030-06-11 14:30-04');
-- Desvío de ruta y precinto roto (alerta) del camión a5.
insert into public.eventos (asignacion_id, tipo, ocurrido_en, origen, detalle) values
  (:'a5', 'incidencia', '2030-06-10 18:00-04', 'sistema', '{"motivo": "desvio_ruta"}'),
  (:'a5', 'incidencia', '2030-06-10 19:00-04', 'sistema', '{"motivo": "desvio_ruta"}'),
  (:'a5', 'incidencia', '2030-06-11 14:30-04', 'sistema', '{"motivo": "precinto_entrega"}');

select set_config('request.jwt.claims', json_build_object('sub', :'admin', 'role', 'authenticated')::text, true) \g /dev/null
create function pg_temp.ev(p_tipo text, p_asig uuid) returns jsonb language sql as $$
  select x from jsonb_array_elements(public.eventos_transportistas('2030-06-01', '2030-06-30') -> 'eventos') x
   where x ->> 'clave' = p_tipo || ':' || p_asig $$;

-- ---------------------------------------------------------------- 1. Detección
select pg_temp.verificar(pg_temp.ev('tarde_fabrica', :'a1') ->> 'estado' = 'por_revisar' and (pg_temp.ev('tarde_fabrica', :'a1') #>> '{datos,minutos}')::int = 180,
  'Llegada a fábrica 3 h tarde: evento por revisar con 180 minutos');
select pg_temp.verificar(pg_temp.ev('tarde_fabrica', :'a2') is null, 'Llegada 1 h tarde (dentro de las 2 h): no es evento');
select pg_temp.verificar(pg_temp.ev('ausencia', :'a3') #>> '{datos,causa}' = 'No aceptó el precio'
                         and (pg_temp.ev('ausencia', :'a3') ->> 'fecha')::timestamptz = '2030-06-10 00:00-04',
  'Ausencia: se fecha por el día de carga del envío y lleva la causa anotada');
select pg_temp.verificar(pg_temp.ev('retraso_transito', :'a4') is not null and pg_temp.ev('retraso_transito', :'a5') is null,
  'Retraso de 9 h en tránsito es evento; 4 h no (umbral 6 h)');
select pg_temp.verificar(pg_temp.ev('faltante', :'a4') is not null and (pg_temp.ev('faltante', :'a4') #>> '{datos,kg}')::numeric = 290
                         and pg_temp.ev('faltante', :'a5') is null,
  'Faltante de 290 kg (1 %) sobre la tolerancia: evento a cargo del transportista');
select pg_temp.verificar((pg_temp.ev('faltante', :'a4') ->> 'monto')::numeric = 812.00 and pg_temp.ev('faltante', :'a4') ->> 'modo' = 'valor',
  'Faltante valorizado: 0,29 t × USD 400 × 7 = Bs 812');
select pg_temp.verificar(pg_temp.ev('desvio', :'a5') is not null
                         and (select count(*) from jsonb_array_elements(public.eventos_transportistas('2030-06-01', '2030-06-30') -> 'eventos') x
                               where x ->> 'clave' = 'desvio:' || :'a5') = 1,
  'Desvío de ruta: un solo evento por camión aunque haya varias alertas');
select pg_temp.verificar(pg_temp.ev('precinto', :'a5') is not null, 'Alerta de precinto en la entrega: evento');
select pg_temp.verificar(pg_temp.ev('tarde_fabrica', :'a1') ->> 'monto' is null and pg_temp.ev('tarde_fabrica', :'a1') ->> 'modo' = 'sin_monto',
  'Sin monto fijado, el evento se cuenta sin monto');
select pg_temp.verificar((select (x ->> 'viajes')::int from jsonb_array_elements(public.eventos_transportistas('2030-06-01', '2030-06-30') -> 'viajes') x
                           where x ->> 'transportista_id' = :'tr') >= 4,
  'Viajes del transportista: camiones que salieron en el período (el ausente no cuenta)');

-- ---------------------------------------------------------------- 2. Bloqueo descuenta horas
insert into public.bloqueos (lugar, causa, lat, lon, inicio) values ('QA Caracollo', 'social', -17.6, -67.2, '2030-06-10 20:00-04') returning id as bl \gset
insert into public.bloqueo_camiones (bloqueo_id, asignacion_id, desde, hasta) values (:'bl', :'a4', '2030-06-10 20:00-04', '2030-06-11 00:00-04');
select pg_temp.verificar(pg_temp.ev('retraso_transito', :'a4') is null,
  'Con 4 h detenido en un bloqueo, el retraso de 9 h queda en 5 h: ya no es evento');

-- ---------------------------------------------------------------- 3. Reglas con vigencia
select public.fijar_regla_liquidacion('tarde_fabrica', 'fijo', 200, 120, '2030-06-01');
select public.fijar_regla_liquidacion('tarde_fabrica', 'fijo', 250, 120, '2030-07-01');
select pg_temp.verificar((pg_temp.ev('tarde_fabrica', :'a1') ->> 'monto')::numeric = 200,
  'El evento usa la regla vigente en su fecha (Bs 200), no una posterior');
select pg_temp.verificar(pg_temp.falla('select public.fijar_regla_liquidacion(''desvio'', ''valor'', null, null, ''2030-06-01'')', 'Modo no válido'),
  'Solo el faltante se valoriza por el valor de lo faltante');
select pg_temp.verificar(pg_temp.falla('select public.fijar_regla_liquidacion(''ausencia'', ''fijo'', null, null, ''2030-06-01'')', 'Escriba el monto'),
  'Monto fijo sin monto no se acepta');
select public.fijar_regla_liquidacion('tarde_fabrica', 'fijo', 210, 120, '2030-06-01');
select pg_temp.verificar((select count(*) from public.reglas_liquidacion where tipo = 'tarde_fabrica' and vigente_desde = '2030-06-01') = 1
                         and (pg_temp.ev('tarde_fabrica', :'a1') ->> 'monto')::numeric = 210,
  'Fijar de nuevo la misma fecha corrige la regla (no duplica)');

-- ---------------------------------------------------------------- 4. Revisión
select pg_temp.verificar(pg_temp.falla(format('select public.revisar_evento_liquidacion(%L, %L, %L, %L)', 'tarde_fabrica:' || :'a1', 'justificar', 'bloqueo', 'no'), 'al menos 5'),
  'Justificar sin nota de 5 letras no se acepta');
select pg_temp.verificar(pg_temp.falla(format('select public.revisar_evento_liquidacion(%L, %L)', 'tarde_fabrica:' || :'a1', 'justificar'), 'Elija el motivo'),
  'Justificar sin motivo no se acepta');
select public.revisar_evento_liquidacion('tarde_fabrica:' || :'a1', 'justificar', 'fabrica', 'La balanza estaba ocupada');
select pg_temp.verificar(pg_temp.ev('tarde_fabrica', :'a1') ->> 'estado' = 'justificado' and pg_temp.ev('tarde_fabrica', :'a1') ->> 'motivo' = 'fabrica',
  'Evento justificado con motivo y nota');
select public.revisar_evento_liquidacion('tarde_fabrica:' || :'a1', 'reabrir');
select pg_temp.verificar(pg_temp.ev('tarde_fabrica', :'a1') ->> 'estado' = 'por_revisar', 'Reabrir lo devuelve a «Por revisar»');
select public.revisar_evento_liquidacion('faltante:' || :'a4', 'confirmar');
select pg_temp.verificar(pg_temp.ev('faltante', :'a4') ->> 'estado' = 'confirmado'
                         and (select count(*) from public.cambios_evento_liquidacion where clave like '%' || :'a1' or clave like '%' || :'a4') = 3,
  'Confirmar y el historial guarda justificación, reapertura y confirmación');
select pg_temp.verificar(pg_temp.falla(format('select public.revisar_evento_liquidacion(%L, %L)', 'faltante:' || gen_random_uuid(), 'confirmar'), 'No existe'),
  'No se revisa un evento de un camión que no existe');
select pg_temp.verificar(pg_temp.falla('select public.revisar_evento_liquidacion(''pago:x'', ''confirmar'')', 'no válido'),
  'Clave de evento no válida');

-- ---------------------------------------------------------------- 5. Permisos
select set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true) \g /dev/null
select pg_temp.verificar(pg_temp.falla('select public.eventos_transportistas(''2030-06-01'', ''2030-06-30'')', 'Solo logística'),
  'Sin perfil no se ven los eventos');
select pg_temp.verificar(pg_temp.falla(format('select public.revisar_evento_liquidacion(%L, %L)', 'faltante:' || :'a4', 'reabrir'), 'Solo logística'),
  'Sin perfil no se revisan eventos');
select pg_temp.verificar(pg_temp.falla('select public.fijar_regla_liquidacion(''ausencia'', ''fijo'', 400, null, ''2030-06-01'')', 'Solo el administrador'),
  'Solo el administrador fija montos');
select pg_temp.verificar(not has_function_privilege('anon', 'public.eventos_transportistas(date,date)', 'execute')
                         and not has_function_privilege('anon', 'public.revisar_evento_liquidacion(text,text,text,text)', 'execute')
                         and not has_function_privilege('anon', 'public.fijar_regla_liquidacion(text,text,numeric,numeric,date)', 'execute')
                         and not has_function_privilege('authenticated', 'public.regla_liquidacion(text,date)', 'execute')
                         and not has_table_privilege('authenticated', 'public.eventos_liquidacion', 'insert')
                         and not has_table_privilege('authenticated', 'public.reglas_liquidacion', 'update')
                         and not has_table_privilege('anon', 'public.cambios_evento_liquidacion', 'select'),
  'Permisos: funciones solo con sesión; las tablas se escriben solo por las funciones');

rollback;
\o
