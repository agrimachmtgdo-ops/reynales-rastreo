-- F8 · Costos y presupuesto. Casos del plan: A22 (95 t y Bs 380.000 → Bs 4.000/t), A23 (orden de 10.000, ejecutado 6.000) y T16 (sensor de prueba desconectado con el turno abierto).
-- Además reparto de gastos comunes, materia prima sin precio, división por cero, doble cargo de una compra, permisos y conciliación. Todo se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql; return null;
exception when others then return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true)
$$;
select public.erp__hoy() as hoy, date_trunc('month', public.erp__hoy())::date as mes \gset

insert into auth.users (email) values ('gg585@prueba.test') returning id as gg \gset
insert into auth.users (email) values ('con585@prueba.test') returning id as con \gset
insert into auth.users (email) values ('com585@prueba.test') returning id as com \gset
insert into auth.users (email) values ('adm585@prueba.test') returning id as adm \gset
insert into auth.users (email) values ('otra585@prueba.test') returning id as otra \gset
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id in (:'con', :'otra');
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{administrador}', rol = 'administrador' where id = :'adm';
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora'), (:'otra', 'auxiliar_adm');
insert into public.unidades_negocio (nombre, orden) values ('Planta 585', 585) returning id as pa \gset
insert into public.unidades_negocio (nombre, orden) values ('Otra planta 585', 586) returning id as pb \gset
insert into public.fin_usuario_unidades (usuario_id, unidad_id) values (:'otra', :'pb');
insert into public.terceros (nombre, documento) values ('Proveedor 585', '5850001') returning id as prv \gset
insert into public.tipos_cambio (fecha, bs_por_usd) values (:'mes', 7) on conflict (fecha) do update set bs_por_usd = 7;
delete from public.tipos_cambio where fecha > :'mes';
delete from public.erp_meses where mes = :'mes';

-- Línea, centros, productos y un turno aprobado. Los datos de planta se escriben directo: aquí se prueba el costo, no el turno.
set local session_replication_role = replica;
insert into public.lineas_planta (codigo, nombre, orden) values ('pruebaf', 'Línea 585', 585) returning id as li \gset
insert into public.lineas_planta (codigo, nombre, orden) values ('pruebav', 'Línea vacía 585', 586) returning id as lv \gset
insert into public.centros_costo (codigo, nombre, unidad_id, linea_id, orden) values ('PFO-581', 'Centro línea', :'pa', :'li', 1) returning id as ce \gset
insert into public.centros_costo (codigo, nombre, unidad_id, linea_id, orden) values ('PFO-582', 'Centro línea vacía', :'pa', :'lv', 2) returning id as cv \gset
insert into public.centros_costo (codigo, nombre, unidad_id, orden) values ('PFO-583', 'Centro común', :'pa', 3) returning id as cc \gset
insert into public.productos (nombre) values ('Harina 585') returning id as ph \gset
insert into public.productos (nombre) values ('Soya 585') returning id as ps \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, linea_id) values ('T585', '03:00', '15:00', :'li') returning id as tp \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 585', 'x') returning id as je \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, jefe_cierre_id, abierto_en, cerrado_en, aprobado_en) values (:'li', :'mes', :'tp', 'aprobado', :'je', :'je', now() - interval '20 hours', now() - interval '8 hours', now()) returning id as tu \gset
insert into public.lotes_producidos (codigo, producto_id, clase, origen, presentacion, fecha_produccion, estado, kg_producidos, saldo_kg) values ('MPA585', :'ps', 'materia_prima', 'recepcion', 'granel', :'mes', 'liberado', 60000, 0) returning id as ma \gset
insert into public.lotes_producidos (codigo, producto_id, clase, origen, presentacion, fecha_produccion, estado, kg_producidos, saldo_kg) values ('MPB585', :'ps', 'materia_prima', 'recepcion', 'granel', :'mes', 'liberado', 60000, 20000) returning id as mb \gset
insert into public.lotes_producidos (codigo, producto_id, clase, origen, presentacion, fecha_produccion, estado, kg_producidos, saldo_kg) values ('PT585', :'ph', 'terminado', 'produccion', 'granel', :'mes', 'en_analisis', 95000, 35000) returning id as pt \gset
insert into public.lotes_producidos (codigo, producto_id, clase, origen, presentacion, fecha_produccion, estado, unidades_producidas, kg_producidos, saldo_kg, lote_origen_id) values ('SA585', :'ph', 'terminado', 'produccion', 'saco_50', :'mes', 'liberado', 1200, 60000, 60000, :'pt') returning id as sa \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id) values (:'tu', gen_random_uuid(), 'consumo', 100000, 'materia_prima', gen_random_uuid()) returning id as ev \gset
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, creado_en) values (:'ma', 'recepcion', 60000, null, :'mes'::timestamptz + interval '6 hours'), (:'mb', 'recepcion', 60000, null, :'mes'::timestamptz + interval '6 hours'), (:'ma', 'consumo', -60000, :'ev', now()), (:'mb', 'consumo', -40000, :'ev', now()), (:'pt', 'produccion', 95000, :'ev', now());
insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id) values (:'pt', 'consumo', -60000, gen_random_uuid()), (:'sa', 'produccion', 60000, gen_random_uuid());
insert into public.recepciones_planta (producto_id, proveedor_id, fecha, bruto_kg, tara_kg, descuento_kg, humedad_base, impurezas_base, lote_id, placa, silo_id, tipo) select :'ps', :'prv', :'mes'::timestamptz + interval '6 hours', 70000, 10000, 0, 13, 1, l, '585ABC', gen_random_uuid(), 'materia_prima' from unnest(array[:'ma', :'mb']::uuid[]) l;
insert into public.erp_lotes_soya (tercero_id, producto_id, estado) values (:'prv', :'ps', 'abierto') returning id as so \gset
insert into public.erp_lote_camiones (recepcion_id, lote_id) select id, :'so' from public.recepciones_planta where lote_id in (:'ma', :'mb');
set local session_replication_role = origin;
create function pg_temp.linea(l uuid) returns jsonb language sql as $$ select x from jsonb_array_elements(public.cos_mes(null) -> 'lineas') x where x ->> 'id' = l::text $$;
create function pg_temp.fila(c text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.cos_presupuesto_ver(null) -> 'filas') x where x ->> 'centro' like c || '%' and x ->> 'moneda' = 'BOB' $$;

-- ===== Sin precio todavía =====
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'total')::numeric = 0 and public.cos_lote(:'pt') -> 'motivos' ? 'Materia prima sin precio', 'sin precio, el lote avisa y no inventa el costo');
select pg_temp.verificar((pg_temp.linea(:'li') ->> 'kg')::numeric = 95000, 'lo envasado no se suma otra vez: 95 t, no 155 t');
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'liberado')::numeric = 60000, 'liberado: solo las 60 t envasadas y liberadas');
select pg_temp.verificar(public.cos_lote(:'sa') ->> 'codigo' = 'PT585' and public.cos_lote(:'sa') ->> 'pedido' = 'SA585', 'el lote envasado lleva al lote producido');
reset role;
set local session_replication_role = replica;
update public.erp_lotes_soya set ref_precio_t = 400, ref_moneda = 'USD', ref_fuente = 'Prueba' where id = :'so';
set local session_replication_role = origin;
set local role authenticated;
select pg_temp.verificar((public.cos_lote(:'pt') -> 'componentes' ->> 'materia_prima')::numeric = 280000 and public.cos_lote(:'pt') -> 'motivos' ? 'Precio de la soya por confirmar', 'con precio de referencia en dólares: 100 t × 400 × 7, por confirmar');
reset role;
set local session_replication_role = replica;
update public.erp_lotes_soya set estado = 'aprobado', moneda = 'BOB', precio_t = 3000, kilos = 120000, monto = 360000 where id = :'so';
set local session_replication_role = origin;

-- ===== A22 · 95 t y Bs 380.000 =====
set local role authenticated;
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'ce', 'componente', 'energia', 'origen', 'medido', 'detalle', 'Medidor de la línea', 'cantidad', '20000', 'unidad', 'kWh', 'monto', '20000')) as k1 \gset
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'ce', 'componente', 'mano_obra', 'origen', 'documento', 'detalle', 'Planilla 585', 'monto', '30000')) as k2 \gset
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'ce', 'lote_id', :'pt', 'componente', 'envases', 'origen', 'documento', 'detalle', 'Bolsas del lote', 'monto', '10000')) as k3 \gset
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'cc', 'componente', 'indirectos', 'origen', 'documento', 'detalle', 'Alquiler', 'monto', '20000')) as k4 \gset
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'total')::numeric = 360000, 'el gasto común no entra al lote hasta distribuirse');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_repartir(%L, %L, %L)', :'k4', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'monto', 19999)), 'toneladas')) like '%suman%', 'el reparto debe sumar el gasto completo');
select public.cos_cargo_repartir(:'k4', jsonb_build_array(jsonb_build_object('linea_id', :'li', 'monto', 20000)), 'Toneladas del mes');
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'total')::numeric = 380000 and (public.cos_lote(:'pt') ->> 'unitario')::numeric = 4000, 'A22: 380.000 entre 95 t son Bs 4.000 por tonelada');
select pg_temp.verificar((select sum(value::numeric) from jsonb_each_text(public.cos_lote(:'pt') -> 'componentes')) = 380000 and (public.cos_lote(:'pt') -> 'componentes') = '{"materia_prima": 300000, "energia": 20000, "mano_obra": 30000, "envases": 10000, "indirectos": 20000}', 'A22: los componentes concilian con el total');
select pg_temp.verificar((pg_temp.linea(:'li') ->> 'unitario')::numeric = 4000 and (pg_temp.linea(:'li') -> 'balance' ->> 'merma')::numeric = 5000, 'la línea da lo mismo y su balance muestra 5 t de merma');
select pg_temp.verificar((public.cos_lote(:'pt') -> 'motivos') = '["Mes sin cerrar"]', 'con todo cargado solo falta cerrar el mes');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.cos_mes(null) -> 'materias') m where m ->> 'producto' = 'Soya 585' and (m ->> 'ingresos')::numeric = 120000 and (m ->> 'consumo')::numeric = 100000 and (m ->> 'final')::numeric = 20000), 'materia prima: 120 t − 100 t = 20 t');

-- ===== División por cero y estimaciones =====
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'cv', 'componente', 'energia', 'origen', 'estimado', 'detalle', 'Potencia por horas', 'monto', '500')) as k5 \gset
select pg_temp.verificar(pg_temp.linea(:'lv') -> 'unitario' = 'null' and (pg_temp.linea(:'lv') ->> 'sin_lote')::numeric = 500, 'sin producción no hay costo por tonelada y el gasto queda a la vista');
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'ce', 'componente', 'mantenimiento', 'origen', 'estimado', 'detalle', 'Provisión', 'monto', '950')) as k6 \gset
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'unitario')::numeric = 4010 and public.cos_lote(:'pt') -> 'motivos' ? 'Incluye estimaciones', 'una estimación suma y se avisa');
select public.cos_cargo_anular(:'k6', 'Duplicado');
select pg_temp.verificar((public.cos_lote(:'pt') ->> 'unitario')::numeric = 4000, 'al anular vuelve al costo anterior');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_anular(%L, %L)', :'k6', 'Otra vez')) like '%ya está anulado%', 'no se anula dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_registrar(%L)', jsonb_build_object('centro_id', :'ce', 'componente', 'energia', 'origen', 'medido', 'detalle', 'Medidor', 'monto', '5'))) like '%cantidad%', 'una medición sin cantidad no se registra');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_registrar(%L)', jsonb_build_object('centro_id', :'ce', 'lote_id', :'sa', 'componente', 'envases', 'origen', 'documento', 'detalle', 'Bolsas', 'monto', '5'))) like '%lote producido%', 'el cargo va al lote producido, no al envasado');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_registrar(%L)', jsonb_build_object('centro_id', :'ce', 'componente', 'materia_prima', 'origen', 'documento', 'detalle', 'Soya', 'monto', '5'))) like '23514%', 'la materia prima no se carga a mano');

-- ===== A23 · Orden de 10.000 y 6.000 ejecutados =====
select public.cos_presupuesto_proponer(jsonb_build_object('centro_id', :'cc', 'monto', '50000')) as b1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_presupuesto_decidir(%L, true)', :'b1')) like '%Gerente General%', 'quien propone no aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_presupuesto_proponer(%L)', jsonb_build_object('centro_id', :'cc', 'monto', '1'))) like '%esperando aprobación%', 'no hay dos propuestas a la vez');
select pg_temp.como(:'gg');
select public.cos_presupuesto_decidir(:'b1', true);
reset role;
select pg_temp.como(null);
insert into public.erp_compras (tercero_id, fecha, moneda, forma_pago, total, estado, centro_costo_id) values (:'prv', :'hoy', 'BOB', 'contado', 10000, 'parcial', :'cc') returning id as co \gset
select public.erp__asentar(:'prv', 'BOB', :'hoy'::date, 'deuda', 'Compra 585', 6000, 'compra', :'co');
insert into public.erp_compras (tercero_id, fecha, moneda, forma_pago, total, estado, centro_costo_id) values (:'prv', :'hoy', 'BOB', 'contado', 700, 'registrada', :'cc');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar((pg_temp.fila('PFO-583') ->> 'comprometido')::numeric = 4000 and (pg_temp.fila('PFO-583') ->> 'ejecutado')::numeric = 26000, 'A23: 4.000 comprometidos y 6.000 ejecutados, además del alquiler de 20.000');
select pg_temp.verificar((pg_temp.fila('PFO-583') ->> 'disponible')::numeric = 20000 and (pg_temp.fila('PFO-583') ->> 'tramite')::numeric = 700, 'A23: la orden consume 10.000 en total; lo no aprobado se ve aparte');
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'cc', 'compra_id', :'co', 'componente', 'indirectos', 'monto', '6000', 'detalle', 'Compra 585')) as k7 \gset
select pg_temp.verificar((pg_temp.fila('PFO-583') ->> 'ejecutado')::numeric = 26000, 'llevar la compra al costo no la ejecuta dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_registrar(%L)', jsonb_build_object('centro_id', :'cc', 'compra_id', :'co', 'componente', 'indirectos', 'monto', '1', 'detalle', 'Compra 585'))) like '%no queda importe%', 'una compra no va al costo dos veces');
select pg_temp.verificar((pg_temp.fila('PFO-582') ->> 'ejecutado')::numeric = 0 and (pg_temp.fila('PFO-582') ->> 'estimado')::numeric = 500, 'una estimación no consume presupuesto');
select public.cos_presupuesto_proponer(jsonb_build_object('centro_id', :'cc', 'monto', '60000')) as b2 \gset
select pg_temp.como(:'gg');
select public.cos_presupuesto_decidir(:'b2', true);
select pg_temp.verificar((pg_temp.fila('PFO-583') ->> 'presupuesto')::numeric = 60000 and (select count(*) from jsonb_array_elements(public.cos_presupuesto_ver(null) -> 'historial') x where x ->> 'centro' like 'PFO-583%') = 2, 'el presupuesto nuevo reemplaza al anterior y queda el historial');

-- ===== Dólares, mes cerrado y permisos =====
select pg_temp.como(:'con');
select public.cos_cargo_registrar(jsonb_build_object('centro_id', :'cv', 'componente', 'mantenimiento', 'origen', 'documento', 'detalle', 'Repuesto', 'moneda', 'USD', 'monto', '100')) as k8 \gset
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(public.cos_mes(null) -> 'cargos') x where x ->> 'id' = :'k8' and (x ->> 'monto_bs')::numeric = 700 and (x ->> 'tc')::numeric = 7 and x ->> 'tc_fecha' = :'mes'), 'un gasto en dólares guarda su tipo de cambio y su fecha');
select pg_temp.como(:'otra');
select pg_temp.verificar(jsonb_array_length(public.cos_mes(null) -> 'lineas') = 0 and public.cos_lote(:'pt') is null and pg_temp.fila('PFO-583') is null, 'quien tiene otra planta no ve estos costos');
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_registrar(%L)', jsonb_build_object('centro_id', :'ce', 'componente', 'energia', 'origen', 'documento', 'detalle', 'Ajeno', 'monto', '5'))) like '%de su planta%', 'ni carga gastos en ellos');
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de('select public.cos_mes(null)') like '42501%' and pg_temp.error_de('select public.cos_presupuesto_ver(null)') like '42501%' and pg_temp.error_de(format('select public.cos_lote(%L)', :'pt')) like '42501%', 'Comercial no ve costos ni presupuestos');
select pg_temp.verificar(pg_temp.error_de('select * from public.cos_cargos') like '42501%' and pg_temp.error_de('select public.cos__soya()') like '42501%', 'nadie lee las tablas ni las funciones internas');
reset role;
insert into public.erp_meses (mes, estado) values (:'mes', 'cerrado');
select pg_temp.como(:'con'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cos_cargo_anular(%L, %L)', :'k1', 'Tarde')) like '%ya está cerrado%' and pg_temp.error_de(format('select public.cos_presupuesto_proponer(%L)', jsonb_build_object('centro_id', :'ce', 'monto', '1'))) like '%ya está cerrado%', 'un mes cerrado no cambia');
select pg_temp.verificar(public.cos_lote(:'pt') -> 'motivos' = '[]', 'con el mes cerrado y todo cargado, el costo es definitivo');
reset role;

-- ===== T16 · Sensor de prueba desconectado con el turno abierto =====
select pg_temp.como(null);
set local session_replication_role = replica;
insert into public.equipos_planta (linea_id, nombre) values (:'li', 'Extrusora 585') returning id as eq \gset
insert into public.iot_devices (codigo, equipo_id, clave_hash) values ('EXT-585', :'eq', repeat('a', 64)) returning id as di \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, hora_inicio, hora_fin)
select :'li', x::date, :'tp', 'abierto', :'je', now() - interval '4 hours', x::time, (x + interval '12 hours')::time from (select date_trunc('minute', now() - interval '4 hours') at time zone 'America/La_Paz' x) y returning id as ta \gset
insert into public.iot_telemetry_minute (equipo_id, minuto, muestras, muestras_marcha, muestras_falla, cobertura, marcha_s)
select :'eq', date_trunc('minute', now()) - interval '4 hours' + n * interval '1 minute', 12, case when n < 40 then 12 else 0 end, 0, 1, case when n < 40 then 60 else 0 end from generate_series(0, 59) n;
insert into public.iot_paradas (device_id, equipo_id, inicio) values (:'di', :'eq', date_trunc('minute', now()) - interval '200 minutes');
set local session_replication_role = origin;
select pg_temp.como(:'adm'); set local role authenticated;
create function pg_temp.motor(t uuid) returns jsonb language sql as $$ select public.turno_cobertura(t) -> 'motores' -> 0 $$;
select pg_temp.verificar(pg_temp.motor(:'ta') ->> 'ambiente' = 'por_verificar' and pg_temp.motor(:'ta') -> 'horas_paradas' = 'null', 'T16: sin verificar qué mide, no se adjudica ninguna parada a la extrusora');
select public.iot_dispositivo_ambiente(:'di', 'piloto');
select pg_temp.verificar((pg_temp.motor(:'ta') ->> 'sin_senal')::boolean and pg_temp.motor(:'ta') -> 'horas_paradas' = 'null' and (pg_temp.motor(:'ta') ->> 'horas_medidas')::numeric = 1 and (pg_temp.motor(:'ta') ->> 'cobertura')::numeric between 24.5 and 25, 'T16: sensor de prueba desconectado: sin señal, cobertura 25 % y ninguna parada');
select pg_temp.verificar(public.marcha_sensor_turno(:'ta') = '[]', 'T16: ni propone horas de marcha al cerrar');
reset role;
insert into public.iot_paradas (device_id, equipo_id, inicio) values (:'di', :'eq', now() - interval '10 minutes');
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'di') = 1, 'T16: la parada de un sensor de prueba no llega al turno');
set local role authenticated;
select public.iot_dispositivo_ambiente(:'di', 'productivo');
select pg_temp.verificar((pg_temp.motor(:'ta') ->> 'horas_paradas')::numeric = 0.33 and (pg_temp.motor(:'ta') ->> 'horas_marcha')::numeric = 0.67, 'en uno productivo la parada dura lo que se midió, 20 minutos, no las 3 horas sin señal');
select pg_temp.como(:'con');
select pg_temp.verificar(pg_temp.error_de(format('select public.iot_dispositivo_ambiente(%L, %L)', :'di', 'piloto')) like '42501%', 'solo el administrador indica qué mide un dispositivo');
reset role;
rollback;
