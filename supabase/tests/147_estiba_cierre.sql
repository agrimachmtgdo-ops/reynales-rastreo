-- Pago a cuadrillas P2: cerrar, aprobar, reabrir y pagar la semana; detalle congelado y diferencias a la semana siguiente.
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
create function pg_temp.cua(liq jsonb, nombre text) returns jsonb language sql as $$
  select c from jsonb_array_elements(liq -> 'cuadrillas') c where c ->> 'nombre' = nombre
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid), pg_temp.cua(jsonb, text) to authenticated, anon;

-- Aísla esta prueba de los datos que dejaron las anteriores en la misma base local.
delete from public.pagos_estiba;
delete from public.ajustes_estiba;
delete from public.trabajos_camion;
delete from public.tarifas_estiba_vigencia;
update public.asignaciones set fin_carga = fin_carga - interval '400 days' where fin_carga is not null;

insert into auth.users (email) values ('alm147@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log147@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('ger147@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}', nombre = 'Gerente 147' where id = :'ger';
insert into auth.users (email) values ('adm147@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 147', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 147') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 147') returning id as c1 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-147') returning id as m1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1470ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1471ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1472ABC') returning id as v3 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1473ABC') returning id as v4 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as d1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as d2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v3') returning id as d3 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v4') returning id as d4 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'d1', :'har', 'L147-A', 'saco_50', 600, 30000), (:'d2', :'har', 'L147-B', 'saco_50', 400, 20000),
       (:'d3', :'har', 'L147-C', 'saco_50', 500, 25000), (:'d4', :'har', 'L147-D', 'saco_50', 300, 15000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'d1', :'d2', :'d3', :'d4']::uuid[]) x;
select public.semana_estiba(now()) - 14 as s1 \gset
select public.semana_estiba(now()) - 7 as s2 \gset
select public.semana_estiba(now()) as s0 \gset

select pg_temp.como(:'alm');
set role authenticated;
select public.guardar_cuadrilla(null, 'Externa A 147', 'Robin', null, true, 'externa') as qa \gset
select public.guardar_cuadrilla(null, 'Externa B 147', 'Pedro', null, true, 'externa') as qb \gset
select public.guardar_cuadrilla(null, 'Planta 147', 'Edwin', null, true, 'planta') as qp \gset
select public.registrar_conteo_sacos(x, n, 0, null) from (values (:'d1'::uuid, 600), (:'d2'::uuid, 400), (:'d3'::uuid, 500), (:'d4'::uuid, 300)) v(x, n);
select public.asignar_cuadrilla(:'d1', :'qa');
select public.asignar_cuadrilla(:'d2', :'qa');
select public.asignar_cuadrilla(:'d4', :'qb');
select public.cerrar_carga(x, format('[{"numero":"S147-%s"}]', n)::jsonb, format('MT-147-%s', n))
  from (values (:'d1'::uuid, 1), (:'d2'::uuid, 2), (:'d3'::uuid, 3), (:'d4'::uuid, 4)) v(x, n);
reset role;
-- d1 y d4 en la semana s1 (martes); d2 y d3 en s2 (miércoles)
update public.asignaciones set fin_carga = ((:'s1'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id in (:'d1', :'d4');
update public.asignaciones set fin_carga = ((:'s2'::date + 2)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id in (:'d2', :'d3');

select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'s1');
select public.guardar_trabajo_estiba(null, 'Etiquetado 147', 'saco', true) as et \gset
reset role;

-- Permisos y reglas para cerrar
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s1', :'qa')) like '%Solo logística%', 'almacén no cierra');
select public.liquidacion_estiba(:'s1') as liq_alm \gset
select pg_temp.verificar((select bool_and(c ->> 'estado' = 'abierta' and c ->> 'total' is null) from jsonb_array_elements(:'liq_alm'::jsonb -> 'cuadrillas') c), 'almacén ve el estado, sin montos');
select pg_temp.verificar((select count(*) = 0 from public.liquidaciones_estiba), 'almacén no lee las liquidaciones');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s0', :'qa')) like '%no terminó%', 'la semana en curso no se cierra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s2', :'qa')) like '%sin cuadrilla%', 'con camiones sin cuadrilla no se cierra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s1', :'qp')) like '%planta%', 'la planta no se cierra');
select public.cerrar_estiba(:'s1', :'qa');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s1', :'qa')) like '%ya está cerrada%', 'no se cierra dos veces');
select public.liquidacion_estiba(:'s1') as liq1 \gset
select pg_temp.verificar((pg_temp.cua(:'liq1', 'Externa A 147') ->> 'estado') = 'cerrada' and (pg_temp.cua(:'liq1', 'Externa A 147') ->> 'total')::numeric = 420
  and (pg_temp.cua(:'liq1', 'Externa A 147') ->> 'congelada')::boolean and jsonb_array_length(pg_temp.cua(:'liq1', 'Externa A 147') -> 'detalle') = 1,
  'cerrada: 600 × 0,70 = 420 congelado con su camión');
select pg_temp.verificar((pg_temp.cua(:'liq1', 'Externa B 147') ->> 'estado') = 'abierta', 'otra cuadrilla sigue abierta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'s1', :'qa')) like '%falta aprobarla%', 'cerrada sin aprobar no se paga');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_estiba('%s', '%s')$$, :'s1', :'qa')) like '%Solo gerencia%', 'logística no aprueba');
reset role;

-- Con la semana cerrada no cambian cuadrillas, trabajos ni ajustes
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.asignar_cuadrilla('%s', '%s')$$, :'d1', :'qb')) like '%ya está cerrada%', 'cerrada: la cuadrilla no cambia');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":10}]')$$, :'d1', :'et')) like '%ya está cerrada%', 'cerrada: los trabajos no cambian');
select public.guardar_trabajos_camion(:'d1', '[]');
select pg_temp.verificar(true, 'cerrada: guardar la misma lista vacía no falla');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.agregar_ajuste_estiba('%s', '%s', 10, 'Extra')$$, :'s1', :'qa')) like '%ya está cerrada%', 'cerrada: sin ajustes nuevos');
reset role;

-- Quien cierra no aprueba
select pg_temp.como(:'adm');
set role authenticated;
select public.cerrar_estiba(:'s1', :'qb');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_estiba('%s', '%s')$$, :'s1', :'qb')) like '%Quien cerró%', 'quien cerró no aprueba');
select public.liquidacion_estiba(:'s1') as liq1b \gset
select pg_temp.verificar(not (pg_temp.cua(:'liq1b', 'Externa B 147') ->> 'puede_aprobar')::boolean, 'no se le ofrece aprobar a quien cerró');
reset role;
select pg_temp.como(:'ger');
set role authenticated;
select public.liquidacion_estiba(:'s1') as liq1c \gset
select pg_temp.verificar((pg_temp.cua(:'liq1c', 'Externa B 147') ->> 'puede_aprobar')::boolean, 'gerencia puede aprobar');
select public.aprobar_estiba(:'s1', :'qa');
select public.aprobar_estiba(:'s1', :'qb');
select pg_temp.verificar((select estado = 'aprobada' and aprobada_por = :'ger' from public.liquidaciones_estiba where semana = :'s1' and cuadrilla_id = :'qa'), 'aprobada por gerencia');
reset role;

-- Reabrir con motivo
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_estiba('%s', '%s', 'Corregir')$$, :'s1', :'qb')) like '%solo gerencia%', 'aprobada: logística no reabre');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_estiba('%s', '%s', 'no')$$, :'s1', :'qb')) like '%motivo%', 'reabrir pide motivo');
select public.reabrir_estiba(:'s1', :'qb', 'Faltó un camión');
reset role;
select pg_temp.verificar((select count(*) = 0 from public.liquidaciones_estiba where semana = :'s1' and cuadrilla_id = :'qb'), 'reabierta: vuelve a abierta');
select pg_temp.verificar((select count(*) = 1 from public.historial_liquidacion_estiba where cuadrilla_id = :'qb' and accion = 'reabierta' and motivo = 'Faltó un camión'), 'queda el motivo en el historial');

-- Cambio después del cierre: la diferencia pasa sola a la semana siguiente
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_conteo_sacos(:'d1', 620, 0, null);
select public.asignar_cuadrilla(:'d3', :'qb');
reset role;
select pg_temp.verificar((select revisar from public.lineas_estiba where asignacion_id = :'d1'), 'el camión cambiado queda para revisar');
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'s1') as liq1d \gset
select pg_temp.verificar((pg_temp.cua(:'liq1d', 'Externa A 147') ->> 'cambios_despues')::numeric = 14 and (pg_temp.cua(:'liq1d', 'Externa A 147') ->> 'total')::numeric = 420,
  'la semana cerrada no cambia y avisa la diferencia (20 × 0,70 = 14)');
select public.liquidacion_estiba(:'s2') as liq2 \gset
select pg_temp.verificar((pg_temp.cua(:'liq2', 'Externa A 147') ->> 'estado') = 'abierta' and (pg_temp.cua(:'liq2', 'Externa A 147') ->> 'total')::numeric = 294
  and jsonb_array_length(pg_temp.cua(:'liq2', 'Externa A 147') -> 'diferencias') = 1, 'la semana siguiente muestra la diferencia pendiente: 280 + 14 = 294');
select public.cerrar_estiba(:'s2', :'qa');
reset role;
select pg_temp.verificar((select diferencias_bs = 14 and total_bs = 294 from public.liquidaciones_estiba where semana = :'s2' and cuadrilla_id = :'qa'), 'al cerrar, la diferencia entra en la semana siguiente');
select pg_temp.verificar((select not revisar from public.lineas_estiba where asignacion_id = :'d1'), 'la línea ya liquidada deja de estar para revisar');
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'s1') as liq1e \gset
select pg_temp.verificar((pg_temp.cua(:'liq1e', 'Externa A 147') ->> 'cambios_despues')::numeric = 0, 'ya no queda diferencia pendiente');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_estiba('%s', '%s', 'Revisar conteo')$$, :'s1', :'qa')) like '%reabra primero esa semana%', 'no se reabre una semana cuyos cambios ya pasaron a otra');
reset role;

-- Pago: solo aprobada; después no se reabre
select pg_temp.como(:'log');
set role authenticated;
select public.pagar_estiba(:'s1', :'qa');
select pg_temp.verificar((select total_bs = 420 and detalle ->> 'estado' is not null from public.pagos_estiba where semana = :'s1' and cuadrilla_id = :'qa'), 'el pago guarda lo congelado (420)');
select pg_temp.verificar((select estado = 'pagada' and pagada_en is not null from public.liquidaciones_estiba where semana = :'s1' and cuadrilla_id = :'qa'), 'queda pagada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.pagar_estiba('%s', '%s')$$, :'s2', :'qa')) like '%falta aprobarla%', 's2 sin aprobar no se paga');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_estiba('%s', '%s', 'Corregir pago')$$, :'s1', :'qa')) like '%ya está pagada%', 'pagada no se reabre');
-- Tarifa con fecha dentro de una semana cerrada (no pagada): queda como diferencia
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.80, :'s2');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'s2') as liq2b \gset
select pg_temp.verificar((pg_temp.cua(:'liq2b', 'Externa A 147') ->> 'total')::numeric = 294 and (pg_temp.cua(:'liq2b', 'Externa A 147') ->> 'cambios_despues')::numeric = 40,
  'tarifa nueva desde una semana cerrada: 400 × 0,10 = 40 de diferencia pendiente');
select public.liquidacion_estiba(:'s0') as liq0 \gset
select pg_temp.verificar((select (d ->> 'monto')::numeric = 40 from jsonb_array_elements(pg_temp.cua(:'liq0', 'Externa A 147') -> 'diferencias') d), 'la semana en curso ya muestra los 40 pendientes');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_estiba('%s', '%s')$$, :'s2', :'qb')) is not null, 'anónimo no ejecuta');
reset role;
