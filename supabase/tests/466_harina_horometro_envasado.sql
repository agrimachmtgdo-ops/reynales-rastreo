-- Harina integral: horómetro, energía por potencia, aditivos pesados (sin receta), envasado desde silo y factor 0,30.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Ejecuta una sentencia y devuelve el mensaje de error (null si no falló).
create function pg_temp.error_de(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm466@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab466@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 466', 'terminado', 'HZ', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 466', 'materia_prima', 'SZ') returning id as psoya \gset

create temp table his_activos_466 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_466);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 466', '4661', true) as jefe \gset
reset role;

-- Línea de harina: extrusora 1.000 kg/h de 75 kW con horómetro, molino de 30 kW, zaranda sin potencia y un medidor.
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, aditivos_receta_pct)
values ('harina_horometro_prueba', 'Harina horómetro 466', 466, false, :'prod', 1000, 'estimado', 0.40, 20) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora · 466', 1000, 75, true) returning id as ext \gset
insert into public.equipos_planta (linea_id, nombre, potencia_kw) values (:'lin', 'Molino · 466', 30) returning id as mol \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lin', 'Zaranda · 466');
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'lin', 'Tablero · 466', true);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D466', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-466-1', 'Harina 466 uno', :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre) values ('SZ-466', 'Soya 466') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-466-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);

-- ===========================================================================
-- 5 · Factor mínimo 0,30.
-- ===========================================================================
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 0.30, 20)', :'lin', 'estimado')) is null,
                         'el factor 0,30 se acepta');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 0.29, 20)', :'lin', 'estimado')) like 'El factor de ajuste va de 0,30%',
                         'menos de 0,30 se rechaza');
select public.guardar_estimado_linea(:'lin', 'estimado', 0.40, 20);
reset role;

-- ===========================================================================
-- 1 · Horómetro al cerrar (turno de anteayer, 15:00 a 03:00, 12 h).
-- ===========================================================================
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer'::date - 1, :'pl', :'jefe', (((:'ayer'::date - 1) + time '15:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00')
returning id as t1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t1', :'jefe', '4661', '[]')) like 'Falta la lectura del horómetro de Extrusora%',
                         'sin lectura del horómetro no cierra');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t1', :'jefe', '4661',
                           jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'horometro', 110)))) like 'Escriba también la lectura del horómetro de Extrusora%al abrir%',
                         'primer turno con horómetro: pide la lectura al abrir');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t1', :'jefe', '4661',
                           jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'horometro', 120, 'horometro_apertura', 100)))) like 'Revise el horómetro de Extrusora%',
                         'más horas que el turno se rechaza');
select public.cerrar_turno(:'t1', :'jefe', '4661', null,
         jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'horometro', 110, 'horometro_apertura', 100))) as c1 \gset
reset role;
select pg_temp.verificar(:'c1'::jsonb ->> 'estado' = 'ok', 'cierra con el horómetro y sin lectura del medidor (opcional)');
select pg_temp.verificar((:'c1'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 4000,
                         'asienta 10 h de horómetro × 1.000 kg/h × 0,40 = 4.000 kg (no las 12 h del horario)');
select public.calcular_estimado_turno(:'t1') as e1 \gset
select pg_temp.verificar(:'e1'::jsonb -> 'extrusoras' -> 0 ->> 'fuente' = 'horometro'
                         and (:'e1'::jsonb -> 'extrusoras' -> 0 ->> 'marcha_h')::numeric = 10
                         and (:'e1'::jsonb -> 'extrusoras' -> 0 ->> 'horario_h')::numeric = 12
                         and (:'e1'::jsonb -> 'extrusoras' -> 0 ->> 'diferencia_min')::numeric = -120,
                         'el estimado dice de dónde salen las horas y la diferencia con el horario');

-- 2 · Energía: extrusora 75 kW × 10 h + molino 30 kW × 12 h = 1.110 kWh; la zaranda sin potencia se cuenta aparte.
select public.energia_turno_interna(:'t1') as en1 \gset
select pg_temp.verificar((:'en1'::jsonb ->> 'kwh')::numeric = 1110 and (:'en1'::jsonb ->> 'equipos_sin_potencia')::integer = 2,
                         'energía calculada 1.110 kWh; 2 equipos sin potencia (zaranda y tablero)');

-- Segundo turno: la lectura de apertura sale del cierre anterior (110). Aditivos pesados: 400 kg.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', ((:'ayer'::date + time '15:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00')
returning id as t2 \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values (:'t2', gen_random_uuid(), 'consumo', 400, 'aditivo', :'ssy', :'tab');
set session_replication_role = origin;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t2', :'jefe', '4661',
                           jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'horometro', 105)))) like 'El horómetro de Extrusora%es menor que al abrir%',
                         'horómetro menor que al abrir se rechaza');
select public.cerrar_turno(:'t2', :'jefe', '4661', null, jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'horometro', 121))) as c2 \gset
reset role;
select pg_temp.verificar((select apertura = 110 and cierre = 121 from public.lecturas_horometro_turno where turno_id = :'t2'),
                         'la apertura del segundo turno es el cierre del primero');
select public.calcular_estimado_turno(:'t2') as e2 \gset
select pg_temp.verificar((:'e2'::jsonb ->> 'total_kg')::numeric = 4400 and (:'e2'::jsonb ->> 'aditivos_por_receta_kg')::numeric = 0
                         and (:'e2'::jsonb ->> 'materia_prima_kg')::numeric = 4000,
                         '3: con 400 kg de aditivos pesados la soya es (4.400 − 400) ÷ 1,000 y nada sale por receta');
select pg_temp.verificar((:'e2'::jsonb ->> 'aditivos_fuera_receta')::boolean,
                         '3: 9,1 % de aditivos frente a la receta de 20 % se avisa');
select pg_temp.verificar((select coalesce(sum(kg), 0) = 0 from public.eventos_turno where turno_id = :'t2' and tipo = 'consumo' and clase = 'aditivo' and asiento_estimado),
                         '3: el asiento no descuenta aditivos por receta');

-- 2 · Factor de carga, energía del período, balance y costo usan la energía calculada.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.energia_turno(:'t2') as en2 \gset
select pg_temp.verificar((:'en2'::jsonb ->> 'kwh')::numeric = 1185, 'segundo turno: 75 × 11 + 30 × 12 = 1.185 kWh');
select public.fijar_factor_carga(0.5);
select public.energia_periodo(:'ayer'::date - 1, :'ayer'::date) as per \gset
select pg_temp.verificar((:'per'::jsonb ->> 'factor_actual')::numeric = 0.5
                         and (:'per'::jsonb ->> 'kwh_calculado')::numeric >= 1147.5,
                         'factor de carga 0,50: la energía del período baja a la mitad');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_factor_carga(3)') like 'El factor de carga va de%', 'factor de carga fuera de rango se rechaza');
reset role;
select public.calcular_balance_planta(:'lin', array[:'t1', :'t2']::uuid[], 'turno') as b \gset
select pg_temp.verificar((:'b'::jsonb ->> 'kwh')::numeric = 1147.5, 'el balance toma la energía calculada (555 + 592,5)');
select pg_temp.verificar((public.datos_costo_turnos(array[:'t1', :'t2']::uuid[]) ->> 'kwh')::numeric = 1147.5,
                         'los datos de costo toman la energía calculada');
update public.configuracion set valor = '{"factor": 1.00}' where clave = 'factor_carga_energia';

-- ===========================================================================
-- 4 · Envasado desde silo (sin turno): 100 sacos de 50 kg salen del lote más antiguo primero.
-- ===========================================================================
select pg_temp.verificar((select count(*) = 2 and sum(saldo_kg) = 8400 from public.lotes_producidos where silo_id = :'x1' and clase = 'terminado'),
                         'el silo tiene dos lotes del día (4.000 y 4.400 kg)');
select gen_random_uuid() as u1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.envasar_desde_silo(%L::jsonb)',
                           jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'ssy', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                              'unidades', 10, 'jefe_id', :'jefe', 'pin', '4661'))) like 'El envasado desde silo es para%',
                         'un silo que no es de producto de una línea estimada se rechaza');
select public.envasar_desde_silo(jsonb_build_object('uid', :'u1', 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 100, 'jefe_id', :'jefe', 'pin', '4661', 'destino', 'Almacén')) as v1 \gset
select public.envasar_desde_silo(jsonb_build_object('uid', :'u1', 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 100, 'jefe_id', :'jefe', 'pin', '4661')) as v1b \gset
reset role;
select pg_temp.verificar(:'v1'::jsonb ->> 'estado' = 'ok' and jsonb_array_length(:'v1'::jsonb -> 'partes') = 2,
                         'el envasado sale de los dos lotes del silo');
select pg_temp.verificar((:'v1'::jsonb -> 'partes' -> 0 ->> 'kg')::numeric = 4000 and (:'v1'::jsonb -> 'partes' -> 0 ->> 'unidades')::integer = 80
                         and (:'v1'::jsonb -> 'partes' -> 1 ->> 'kg')::numeric = 1000 and (:'v1'::jsonb -> 'partes' -> 1 ->> 'unidades')::integer = 20,
                         'primero el lote más antiguo: 80 sacos de 4.000 kg y luego 20 sacos de 1.000 kg');
select pg_temp.verificar((select bool_and(l.fecha_produccion = (p ->> 'fecha_produccion')::date and l.turno_id is null and l.saldo_kg = (p ->> 'kg')::numeric)
                            from jsonb_array_elements(:'v1'::jsonb -> 'partes') p join public.lotes_producidos l on l.id = (p ->> 'lote_id')::uuid),
                         'cada lote de sacos lleva la fecha de producción de su día y no tiene turno');
select pg_temp.verificar((select sum(saldo_kg) = 3400 from public.lotes_producidos where silo_id = :'x1' and clase = 'terminado'),
                         'el silo baja a 3.400 kg');
select pg_temp.verificar(:'v1b'::jsonb ->> 'estado' = 'repetido' and (select count(*) = 1 from public.envasados_silo where uid = :'u1'),
                         'el mismo envío dos veces no se registra dos veces');

-- Más de lo que hay: la diferencia entra como ajuste y el silo queda en 0 (propone cierre de lote).
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'x1', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 80, 'jefe_id', :'jefe', 'pin', '4661')) as v2 \gset
reset role;
select pg_temp.verificar((:'v2'::jsonb ->> 'ajuste_kg')::numeric = 600 and (:'v2'::jsonb ->> 'saldo_silo_kg')::numeric = 0
                         and (:'v2'::jsonb ->> 'propone_cierre_lote')::boolean,
                         'envasar 4.000 kg con 3.400 en el silo: ajuste de 600 kg y propone el cierre de lote');
select pg_temp.verificar((select sum((p ->> 'unidades')::integer) = 80 from jsonb_array_elements(:'v2'::jsonb -> 'partes') p),
                         'los sacos repartidos suman los registrados');

-- Anular: la harina vuelve al silo y se quita el ajuste.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_envasado_silo(%L, %L)', :'v2'::jsonb ->> 'id', 'Error de prueba')) is not null,
                         'la tableta no anula');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_envasado_silo((:'v2'::jsonb ->> 'id')::uuid, 'Error de prueba');
reset role;
select pg_temp.verificar((select sum(saldo_kg) = 3400 from public.lotes_producidos where silo_id = :'x1' and clase = 'terminado'),
                         'al anular, el silo vuelve a 3.400 kg');
select pg_temp.verificar((select l.saldo_kg = 1000 and l.unidades_producidas = 20 from jsonb_array_elements(:'v2'::jsonb -> 'partes') p
                            join public.lotes_producidos l on l.id = (p ->> 'lote_id')::uuid),
                         'al anular, los 80 sacos salen del lote y quedan los 20 del primer envasado');
select pg_temp.verificar((select count(*) = 0 from public.envasados_silo e where e.anulado_en is null and e.id = (:'v2'::jsonb ->> 'id')::uuid),
                         'el envasado queda anulado');

-- Anónimo no envasa ni ve la energía.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.energia_turno(gen_random_uuid())') is not null
                         and pg_temp.error_de('select public.envasar_desde_silo(''{}''::jsonb)') is not null,
                         'anónimo no llega a la energía ni al envasado');
reset role;

update public.motivos_planta set activo = true where id in (select id from his_activos_466);
