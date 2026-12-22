-- F0-D · integridad de operaciones: detecta los casos, no escribe nada, una alarma por regla y solo para gerencia.
\set ON_ERROR_STOP on
create function pg_temp.verificar(ok boolean, texto text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FALLÓ: %', texto; end if; raise notice 'ok - %', texto; end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false) $$;
create function pg_temp.reglas(ref text) returns text language sql as $$
  select coalesce(string_agg(regla, ',' order by regla), '') from public.integridad_base() where referencia like '%' || ref || '%' $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid) to authenticated;

begin;
insert into auth.users (email) values ('ger566@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('log566@reynales.test') returning id as log \gset
update public.usuarios set activo = true, nombre = 'Gerente 566', perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, nombre = 'Logística 566', perfiles = '{logistica}' where id = :'log';
insert into public.clientes (razon_social, pais) values ('Cliente 566', 'PE') returning id as cli \gset
select id as dest from public.ubicaciones where nombre = 'Puno' \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
insert into public.transportistas (razon_social) values ('Trans 566') returning id as t1 \gset
insert into public.vehiculos (transportista_id, placa, peso_bruto_max_kg) values (:'t1', '566AAA', 45000) returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa, peso_bruto_max_kg) values (:'t1', '566BBB', 45000) returning id as v2 \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 566') returning id as c1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, codigo, entrega_comprometida, fuera_programa_motivo)
values (:'cli', :'fab', :'dest', 'MSN-566', (now() at time zone 'America/La_Paz')::date - 3, 'Prueba 566') returning id as m1 \gset

-- Los disparadores de la operación no son lo que se prueba: se cargan los hechos ya ocurridos tal como quedaron.
set local session_replication_role = replica;
-- A: entregado, sin lotes, sobre el peso máximo, sin salida en Portería, factura ni constancia.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, fin_carga, peso_bruto_kg, tara_kg)
values (:'m1', :'t1', :'c1', :'v1', 'entregado', 1, now() - interval '1 hour', 46000, 16000) returning id as a1 \gset
-- B: salió por Portería y sigue programado.
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id, etapa, tramo, fin_carga, peso_bruto_kg, tara_kg, salida_porteria, salida_porteria_autorizada)
values (:'m1', :'t1', :'c1', :'v2', 'programado', 1, now() - interval '5 hours', 44000, 16000, now() - interval '4 hours', true) returning id as a2 \gset
set local session_replication_role = origin;

select pg_temp.verificar(pg_temp.reglas('566AAA') = 'entrega_sin_constancia,estiba_sin_liquidar,flete_sin_liquidar,maximo_sin_sustento,salio_sin_lotes,sobrepeso,viaje_sin_salida', 'el camión entregado sin registros aparece en sus siete reglas: ' || pg_temp.reglas('566AAA'));
select pg_temp.verificar(pg_temp.reglas('566BBB') = 'estiba_sin_liquidar,maximo_sin_sustento,salio_y_sigue_programado', 'el que salió y sigue programado: ' || pg_temp.reglas('566BBB'));
select pg_temp.verificar(position('entregado_sin_factura' in pg_temp.reglas('MSN-566')) > 0 and position('mision_fuera_programa' in pg_temp.reglas('MSN-566')) > 0, 'la misión: sin factura y fuera del programa');

-- Estiba: la cuadrilla de planta no cobra, pero su relevo externo sí.
insert into public.cuadrillas (nombre, jefe, tipo) values ('Planta 566', 'Jefe P', 'planta') returning id as q1 \gset
insert into public.cuadrillas (nombre, jefe, tipo) values ('Externa 566', 'Jefe E', 'externa') returning id as q2 \gset
set local session_replication_role = replica;
update public.asignaciones set cuadrilla_id = :'q1' where id = :'a2';
select pg_temp.verificar(pg_temp.reglas('566BBB') not like '%estiba_sin_liquidar%', 'solo cuadrilla de planta: no se liquida');
update public.asignaciones set cuadrilla_relevo_id = :'q2', sacos_antes_relevo = 1, relevo_en = now() where id = :'a2';
select pg_temp.verificar(pg_temp.reglas('566BBB') like '%estiba_sin_liquidar%', 'planta con relevo externo: sí se liquida');
-- Peso máximo: el de sus ejes está bien; uno mayor, no.
update public.vehiculos set configuracion = 'T2S3', peso_bruto_max_kg = 43000 where id = :'v2';
select pg_temp.verificar(pg_temp.reglas('566BBB') not like '%maximo_sin_sustento%' and pg_temp.reglas('566BBB') like '%sobrepeso%', 'con el máximo de sus ejes, los 44.000 kg salen como sobrepeso');
-- Recepción repetida: mismo ticket, placa y bruto.
insert into public.recepciones_planta (tipo, fecha, producto_id, placa, bruto_kg, tara_kg, ticket_entrada, estado, proveedor_id, humedad_base, impurezas_base, lote_id, silo_id)
select 'materia_prima', now(), (select id from public.productos order by nombre limit 1), '566CCC', 60000, x, 'T566', 'cerrada', gen_random_uuid(), 0, 0, gen_random_uuid(), gen_random_uuid() from unnest(array[15000, 17000]) x;
select pg_temp.verificar(pg_temp.reglas('T566') = 'ticket_repetido', 'mismo ticket, placa y bruto: posible duplicado');
-- Lote liberado una hora después de cargarlo.
insert into public.lotes_producidos (producto_id, codigo, kg_producidos, unidades_producidas, saldo_unidades, saldo_kg, fecha_produccion, vence, presentacion, estado, origen)
select id, 'LOT-566', 500, 10, 0, 0, current_date, current_date + 180, 'saco_50', 'liberado', 'produccion' from public.productos order by nombre limit 1 returning id as l1 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg, lote_producido_id, creado_en) values (:'a2', gen_random_uuid(), 'LOT-566', 'saco_50', 10, 500, :'l1', now() - interval '3 hours');
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, creado_en) values (:'l1', 'en_analisis', 'liberado', 'Prueba', false, now() - interval '4 hours') returning id as k1 \gset
select pg_temp.verificar(pg_temp.reglas('LOT-566') = '', 'liberado antes de cargar: sin caso');
update public.cambios_estado_lote set creado_en = now() - interval '2 hours' where id = :'k1';
select pg_temp.verificar(pg_temp.reglas('LOT-566') = 'liberado_despues_de_cargar', 'liberado después de cargar: aparece');
-- Pedido con un camión cargado y sin ninguna cuota.
insert into public.pedidos (cliente_id, codigo, producto, toneladas, estado, destino_id, incoterm, entrega_hasta) values (:'cli', 'PED-566', 'Prueba', 30, 'confirmado', :'dest', 'FCA', current_date + 30) returning id as p1 \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente) values (:'p1', 1, 30, current_date, current_date + 5) returning id as e1 \gset
update public.misiones set envio_id = :'e1' where id = :'m1';
select pg_temp.verificar(pg_temp.reglas('PED-566') like '%pedido_sin_cuenta%', 'pedido cargado sin cuenta por cobrar');
update public.misiones set envio_id = null where id = :'m1';
set local session_replication_role = origin;

-- En viaje, sin señal y con la entrega vencida.
set local session_replication_role = replica;
update public.asignaciones set etapa = 'en_ruta', vehiculo_id = :'v1' where id = :'a2';
update public.asignaciones set etapa = 'cancelado' where id = :'a1';
set local session_replication_role = origin;
select pg_temp.verificar(pg_temp.reglas('566AAA') like '%entrega_vencida%viaje_sin_rastreo%' and pg_temp.reglas('566AAA') not like '%sobrepeso%', 'en viaje sin señal y con entrega vencida; el cancelado ya no cuenta: ' || pg_temp.reglas('566AAA'));
-- Al corregir el registro, el caso desaparece solo.
set local session_replication_role = replica;
update public.asignaciones set ultima_senal = now() where id = :'a2';
set local session_replication_role = origin;
select pg_temp.verificar(pg_temp.reglas('566AAA') not like '%viaje_sin_rastreo%', 'con señal reciente el caso se cierra solo');

-- Alarmas: una por regla, solo en la pasada completa, y sin duplicar.
select public.alarmas_sincronizar(true) \g /dev/null
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar((select count(*) from public.alarmas where tipo = 'integridad' and ref_id = 'entrega_vencida' and estado <> 'resuelta') = 1, 'una sola alarma por regla aunque se sincronice dos veces');
select pg_temp.verificar(not exists (select 1 from public.alarmas_fuentes(false) where tipo = 'integridad'), 'la pasada rápida no la calcula');
select pg_temp.verificar(not exists (select 1 from public.integridad_base() where enlace !~ '^/[A-Za-z0-9/_?=&.%-]*$'), 'todos los enlaces son válidos');
select pg_temp.verificar(not exists (select 1 from public.integridad_base() where regla is null or detalle is null or referencia is null or propuesta is null), 'ningún caso queda sin texto: ' || coalesce((select string_agg(distinct regla, ',') from public.integridad_base() where regla is null or detalle is null or referencia is null or propuesta is null), 'ninguno'));

-- Solo diagnóstico: ninguna de las tres funciones puede escribir (una función «stable» no puede modificar datos).
select pg_temp.verificar((select count(*) from pg_proc where proname like 'integridad\_%' and pronamespace = 'public'::regnamespace and provolatile = 's') = 3, 'las tres funciones son de solo lectura');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.integridad_base()', 'execute')
  and not has_function_privilege('anon', 'public.integridad_operaciones()', 'execute'), 'permisos: la base queda interna y nada para anon');
select pg_temp.como(:'log');
set local role authenticated;
select pg_temp.verificar((select count(*) from public.integridad_operaciones()) = 0, 'logística no ve el diagnóstico con importes');
reset role;
select pg_temp.como(:'ger');
set local role authenticated;
select pg_temp.verificar((select count(*) from public.integridad_operaciones()) > 0, 'gerencia sí');
reset role;
rollback;
