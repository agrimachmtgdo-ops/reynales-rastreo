-- Pago a cuadrillas P1b: tarifas con fecha («vigente desde») y trabajos adicionales por camión.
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

insert into auth.users (email) values ('alm146@reynales.test') returning id as alm \gset
update public.usuarios set activo = true, perfiles = '{almacen}' where id = :'alm';
insert into auth.users (email) values ('log146@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into auth.users (email) values ('ger146@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
insert into auth.users (email) values ('adm146@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into public.clientes (razon_social, pais) values ('Cliente 146', 'BO') returning id as cli \gset
select id as fab from public.ubicaciones where tipo = 'fabrica' order by nombre limit 1 \gset
select id as dst from public.ubicaciones where nombre = 'Puno' \gset
insert into public.transportistas (razon_social) values ('Trans 146') returning id as t1 \gset
select id as har from public.productos where nombre = 'Harina Integral' \gset
insert into public.conductores (transportista_id, nombre) values (:'t1', 'Chofer 146') returning id as c1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1460ABC') returning id as v1 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1461ABC') returning id as v2 \gset
insert into public.vehiculos (transportista_id, placa) values (:'t1', '1462ABC') returning id as v3 \gset
insert into public.misiones (cliente_id, origen_id, destino_id, producto_id, factura)
  values (:'cli', :'fab', :'dst', :'har', 'F-146') returning id as m1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v1') returning id as b1 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v2') returning id as b2 \gset
insert into public.asignaciones (mision_id, transportista_id, conductor_id, vehiculo_id) values (:'m1', :'t1', :'c1', :'v3') returning id as b3 \gset
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, unidades, kg)
values (:'b1', :'har', 'L146-A', 'saco_50', 600, 30000), (:'b2', :'har', 'L146-B', 'saco_50', 400, 20000);
insert into public.cargas_lote (asignacion_id, producto_id, lote, presentacion, kg) values (:'b3', :'har', 'L146-G', 'granel', 26000);
select pg_temp.como(:'alm');
select public.registrar_inspeccion(x, (select jsonb_object_agg(k, true) from jsonb_object_keys(public.puntos_inspeccion()) k), null, 'aprobado', null, '{}')
  from unnest(array[:'b1', :'b2', :'b3']::uuid[]) x;
-- Semana anterior (ya terminada): se paga en esta prueba.
select public.semana_estiba(now()) - 7 as sem \gset

-- Cuadrillas: planta (no cobra) y externa
select pg_temp.como(:'alm');
set role authenticated;
select public.guardar_cuadrilla(null, 'Planta 146', 'Edwin', null, true, 'planta') as qp \gset
select public.guardar_cuadrilla(null, 'Valientes 146', 'Robin', null, true, 'externa') as qe \gset
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_trabajo_estiba(null, 'Etiquetado', 'saco', true)$$) like '%Solo el administrador%', 'almacén no crea trabajos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tarifa_estiba_desde('saco_50', null, 1, '%s')$$, :'sem')) like '%Solo el administrador%', 'almacén no carga tarifas');
reset role;

-- Administrador: tarifas con fecha y catálogo de trabajos
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.70, :'sem');
select public.guardar_trabajo_estiba(null, 'Etiquetado', 'saco', true) as et \gset
select public.guardar_trabajo_estiba(null, 'Paletizado', 'camion', true) as pa \gset
select public.guardar_trabajo_estiba(null, 'Cosido', 'saco', false) as co \gset
select public.fijar_tarifa_estiba_desde(null, :'et', 0.20, :'sem');
select public.fijar_tarifa_estiba_desde(null, :'pa', 15, :'sem');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_trabajo_estiba(null, ' etiquetado ', 'saco', true)$$) like '%Ya hay un trabajo%', 'nombre de trabajo repetido');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_trabajo_estiba(null, 'Raro', 'kilo', true)$$) like '%por saco o por camión%', 'unidad del trabajo: saco o camión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tarifa_estiba_desde('saco_50', '%s', 1, '%s')$$, :'et', :'sem')) like '%presentación o el trabajo%', 'presentación o trabajo, no ambos');
select pg_temp.verificar(pg_temp.error_de($$select public.fijar_tarifa_estiba_desde('saco_50', null, 1, null)$$) like '%desde qué fecha%', 'la fecha es obligatoria');
select pg_temp.verificar((select count(*) = 1 from public.tarifas_estiba where presentacion = 'saco_50' and monto_bs = 0.70), 'tarifas_estiba sigue con la tarifa vigente hoy');
reset role;

-- Almacén: cierre con relevo y trabajos (b1), sin cuadrilla con trabajos (b2), granel (b3)
select pg_temp.como(:'alm');
set role authenticated;
select public.registrar_conteo_sacos(:'b1', 600, 0, null);
select public.asignar_cuadrilla(:'b1', :'qp');
select public.registrar_relevo_estiba(:'b1', :'qe', 300, null);
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":601}]')$$, :'b1', :'et')) like '%van de 1 a 600%', 'sacos del trabajo hasta el total contado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":10}]')$$, :'b1', :'co')) like '%inactivo%', 'trabajo inactivo no se marca');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":10},{"trabajo_id":"%s","cantidad":5}]')$$, :'b1', :'et', :'et')) like '%dos veces%', 'un trabajo una vez por camión');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":10,"cuadrilla_id":"%s"}]')$$, :'b1', :'et', :'b2')) like '%cuadrillas que cargaron%', 'el trabajo va a una cuadrilla del camión');
select public.guardar_trabajos_camion(:'b1', format('[{"trabajo_id":"%s","cantidad":600},{"trabajo_id":"%s"}]', :'et', :'pa')::jsonb);
select public.cerrar_carga(:'b1', '[{"numero":"S146-1"}]', 'MT-146-1');
select public.registrar_conteo_sacos(:'b2', 400, 0, null);
select public.guardar_trabajos_camion(:'b2', format('[{"trabajo_id":"%s","cantidad":400}]', :'et')::jsonb);
select public.cerrar_carga(:'b2', '[{"numero":"S146-2"}]', 'MT-146-2');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[{"trabajo_id":"%s","cantidad":1}]')$$, :'b3', :'et')) like '%no lleva sacos%', 'granel: sin trabajos por saco');
select public.guardar_trabajos_camion(:'b3', format('[{"trabajo_id":"%s"}]', :'pa')::jsonb);
select pg_temp.verificar((select cantidad = 1 from public.trabajos_camion where asignacion_id = :'b3'), 'trabajo por camión cuenta 1');
select pg_temp.verificar((select count(*) = 0 from public.tarifas_estiba_vigencia), 'almacén no ve el historial de tarifas');
select pg_temp.verificar(public.tarifas_estiba_en(null) is null, 'almacén no recibe tarifas');
select pg_temp.verificar((select count(*) = 2 from public.trabajos_camion where asignacion_id = :'b1'), 'almacén ve los trabajos del camión');
reset role;
select pg_temp.verificar((select count(*) = 3 from public.eventos where detalle ->> 'accion' = 'trabajos_estiba' and asignacion_id in (:'b1', :'b2', :'b3')), 'queda una nota por cada cambio de trabajos');
select public.guardar_trabajos_camion(:'b1', format('[{"trabajo_id":"%s","cantidad":600},{"trabajo_id":"%s"}]', :'et', :'pa')::jsonb) from (select pg_temp.como(:'alm')) x;
select pg_temp.verificar((select count(*) = 1 from public.eventos where detalle ->> 'accion' = 'trabajos_estiba' and asignacion_id = :'b1'), 'sin cambios no se anota');

-- b1 cerrado el martes y b2 el jueves de la semana anterior
update public.asignaciones set fin_carga = ((:'sem'::date + 1)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'b1';
update public.asignaciones set fin_carga = ((:'sem'::date + 3)::timestamp + interval '10 hours') at time zone 'America/La_Paz' where id = :'b2';

select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'sem') as liq \gset
select pg_temp.verificar((pg_temp.cua(:'liq', 'Valientes 146') ->> 'total')::numeric = 345, 'relevo: 300 × 0,70 + etiquetado 600 × 0,20 + paletizado 15 = 345 (trabajos a la que cerró)');
select pg_temp.verificar((pg_temp.cua(:'liq', 'Valientes 146') ->> 'monto_trabajos')::numeric = 135, 'monto de trabajos de la cuadrilla');
select pg_temp.verificar((pg_temp.cua(:'liq', 'Planta 146') ->> 'total')::numeric = 0, 'la planta no cobra');
select pg_temp.verificar((select jsonb_array_length(d -> 'trabajos') = 2 and (d ->> 'base')::numeric = 210 and (d ->> 'monto_trabajos')::numeric = 135
  from jsonb_array_elements(pg_temp.cua(:'liq', 'Valientes 146') -> 'detalle') d), 'detalle del camión: base y trabajos');
select pg_temp.verificar((select (x ->> 'monto')::numeric = 360 and jsonb_array_length(x -> 'trabajos') = 1
  from jsonb_array_elements(:'liq'::jsonb -> 'sin_cuadrilla') x where x ->> 'asignacion_id' = :'b2'), 'sin cuadrilla: estimado 400 × 0,70 + 80 = 360');
select pg_temp.verificar((:'liq'::jsonb ->> 'tarifa_cambia')::boolean = false, 'sin cambio de tarifa en la semana');
reset role;

-- Con relevo, el trabajo se puede dar a la primera cuadrilla (aquí la planta: Bs 0)
select pg_temp.como(:'alm');
set role authenticated;
select public.guardar_trabajos_camion(:'b1', format('[{"trabajo_id":"%s","cantidad":600,"cuadrilla_id":"%s"},{"trabajo_id":"%s"}]', :'et', :'qp', :'pa')::jsonb);
select public.liquidacion_estiba(:'sem') as liq_alm \gset
select pg_temp.verificar((select bool_and(t ->> 'monto' is null) from jsonb_array_elements(pg_temp.cua(:'liq_alm', 'Planta 146') -> 'detalle' -> 0 -> 'trabajos') t), 'almacén ve los trabajos sin monto');
reset role;
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'sem') as liq2 \gset
select pg_temp.verificar((pg_temp.cua(:'liq2', 'Valientes 146') ->> 'total')::numeric = 225, 'etiquetado a la planta: Valientes 210 + 15 = 225');
select pg_temp.verificar((pg_temp.cua(:'liq2', 'Planta 146') ->> 'total')::numeric = 0 and jsonb_array_length(pg_temp.cua(:'liq2', 'Planta 146') -> 'detalle' -> 0 -> 'trabajos') = 1, 'la planta lleva el trabajo en Bs 0');
reset role;

-- Tarifa nueva a mitad de semana: rige para b2 (jueves), no para b1 (martes)
select pg_temp.como(:'adm');
set role authenticated;
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.80, (:'sem'::date + 2)) as t080 \gset
select pg_temp.verificar((select count(*) = 1 from public.tarifas_estiba where presentacion = 'saco_50' and monto_bs = 0.80), 'tarifas_estiba toma la tarifa vigente hoy');
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.85, (:'sem'::date + 2));
select pg_temp.verificar((select count(*) = 1 and max(monto_bs) = 0.85 from public.tarifas_estiba_vigencia where presentacion = 'saco_50' and vigente_desde = :'sem'::date + 2), 'misma fecha: se corrige, no se duplica');
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.80, (:'sem'::date + 2));
reset role;
select pg_temp.como(:'log');
set role authenticated;
select public.liquidacion_estiba(:'sem') as liq3 \gset
select pg_temp.verificar((pg_temp.cua(:'liq3', 'Valientes 146') ->> 'total')::numeric = 225, 'b1 (martes) sigue a 0,70');
select pg_temp.verificar((select (x ->> 'monto')::numeric = 400 from jsonb_array_elements(:'liq3'::jsonb -> 'sin_cuadrilla') x where x ->> 'asignacion_id' = :'b2'), 'b2 (jueves) a 0,80: 320 + 80 = 400');
select pg_temp.verificar((:'liq3'::jsonb ->> 'tarifa_cambia')::boolean and (:'liq3'::jsonb -> 'tarifas' ->> 'saco_50')::numeric = 0.80, 'aviso de tarifa cambiada y tarifas al cierre de la semana');
select pg_temp.verificar((public.tarifas_estiba_en(:'sem'::date + 1) -> 'presentaciones' ->> 'saco_50')::numeric = 0.70
  and (public.tarifas_estiba_en(:'sem'::date + 1) -> 'trabajos' ->> :'et')::numeric = 0.20, 'tarifas vigentes en una fecha');
reset role;

-- Pago: después ya no cambian tarifas de esa semana ni los trabajos del camión
select pg_temp.como(:'ger');
set role authenticated;
select public.pagar_estiba(:'sem', :'qe');
select pg_temp.verificar((select total_bs = 225 and jsonb_array_length(detalle -> 'detalle' -> 0 -> 'trabajos') = 1 from public.pagos_estiba where semana = :'sem' and cuadrilla_id = :'qe'), 'el pago guarda los trabajos');
reset role;
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_tarifa_estiba_desde('saco_50', null, 0.9, '%s')$$, :'sem'::date + 5)) like '%ya se pagó%', 'no rige desde una semana pagada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.quitar_tarifa_estiba('%s')$$, :'t080')) like '%semanas ya pagadas%', 'no se quita una tarifa usada en semana pagada');
select public.fijar_tarifa_estiba_desde('saco_50', null, 0.9, (:'sem'::date + 7)) as t090 \gset
select public.quitar_tarifa_estiba(:'t090');
select pg_temp.verificar((select monto_bs = 0.80 from public.tarifas_estiba where presentacion = 'saco_50'), 'al quitar vuelve la tarifa anterior');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajo_estiba('%s', 'Etiquetado', 'camion', true)$$, :'et')) like '%ya se usó%', 'un trabajo usado no cambia de unidad');
select public.guardar_trabajo_estiba(:'et', 'Etiquetado y sellado', 'saco', true);
-- Compatibilidad con el panel anterior: fijar_tarifa_estiba registra desde hoy
select public.fijar_tarifa_estiba('saco_40', 1);
select pg_temp.verificar((select count(*) = 1 from public.tarifas_estiba_vigencia where presentacion = 'saco_40' and vigente_desde = public.fecha_estiba(now()))
  and (select monto_bs = 1 from public.tarifas_estiba where presentacion = 'saco_40'), 'fijar_tarifa_estiba (anterior) registra desde hoy');
reset role;
select pg_temp.como(:'alm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[]')$$, :'b1')) like '%ya se pagó%', 'semana pagada: los trabajos no cambian');
select public.guardar_trabajos_camion(:'b1', format('[{"trabajo_id":"%s","cantidad":600,"cuadrilla_id":"%s"},{"trabajo_id":"%s"}]', :'et', :'qp', :'pa')::jsonb);
select pg_temp.verificar(true, 'semana pagada: guardar lo mismo no falla');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajos_camion('%s', '[]')$$, :'b3')) is not null, 'anónimo no ejecuta');
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.trabajos_estiba$$) is not null, 'anónimo no lee trabajos');
reset role;
