-- Plan de producción · Fase 2: plan aprobado con días congelados, cambios con motivo, cumplimiento por día y turno,
-- paradas por línea y horas, parámetros con historial y día de planta desde las 03:00.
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

-- Día de planta: de 00:00 a 02:59 de La Paz sigue siendo el día anterior.
select pg_temp.verificar(public.dia_planta(timestamptz '2027-01-05 02:59:00-04') = date '2027-01-04'
                     and public.dia_planta(timestamptz '2027-01-05 03:00:00-04') = date '2027-01-05'
                     and public.dia_planta(timestamptz '2027-01-05 23:59:00-04') = date '2027-01-05', 'el día de planta empieza a las 03:00 de La Paz');
select pg_temp.verificar(not has_function_privilege('anon', 'public.aprobar_plan_produccion(jsonb,text)', 'execute')
                     and not has_function_privilege('anon', 'public.cambiar_dia_plan(date,uuid,numeric,text)', 'execute')
                     and not has_function_privilege('anon', 'public.cumplimiento_plan(date,date)', 'execute')
                     and not has_function_privilege('anon', 'public.guardar_parametros_plan(uuid,numeric,integer,numeric,text)', 'execute')
                     and not has_function_privilege('authenticated', 'public.trg_productos_plan_historial()', 'execute'), 'nada del plan aprobado se ejecuta sin sesión');
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.plan_produccion_dias', 'insert')
                     and not has_table_privilege('authenticated', 'public.planes_produccion', 'update')
                     and not has_table_privilege('authenticated', 'public.plan_cambios', 'delete'), 'el plan solo se escribe por sus funciones');

select public.dia_planta(now()) as hoy \gset
insert into auth.users (email) values ('adm489@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro489@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab489@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com489@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ext489@reynales.test') returning id as ext \gset
update public.usuarios set activo = true, perfiles = '{administrador}', nombre = 'Admin 489' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}', nombre = 'Producción 489' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, presentacion, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg)
values ('Producto 489', 'Granel', true, 40000, 1, 10000) returning id as prod \gset
insert into public.productos (nombre, presentacion, producto_base_id) values ('Producto 489 saco', 'Saco', :'prod') returning id as var \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, factor_capacidad)
values ('t_ocho_nueve_a', 'Línea 489 A', 97, true, :'prod', 1000, 1) returning id as la \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, factor_capacidad)
values ('t_ocho_nueve_b', 'Línea 489 B', 98, true, :'prod', 1000, 1) returning id as lb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D489', '07:00', '19:00', 1, :'la') returning id as td \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('N489', '19:00', '07:00', 2, :'la') returning id as tn \gset

-- Plan propuesto: 20 t por línea de hoy a hoy + 9.
select jsonb_agg(jsonb_build_object('fecha', date :'hoy' + g, 'linea_id', l, 'kg', 20000)) as p1
  from generate_series(0, 9) g, unnest(array[:'la'::uuid, :'lb'::uuid]) l \gset
-- Segunda versión: 30 t por línea.
select jsonb_agg(jsonb_build_object('fecha', date :'hoy' + g, 'linea_id', l, 'kg', 30000)) as p2
  from generate_series(0, 9) g, unnest(array[:'la'::uuid, :'lb'::uuid]) l \gset

-- Permisos: visitante, usuario sin perfil, comercial y tableta no aprueban.
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)', :'p1')) is not null, 'un visitante no aprueba el plan');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)', :'p1')) like 'Solo producción%', 'comercial no aprueba el plan');
reset role;
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)', :'p1')) like 'Solo producción%', 'la tableta de planta no aprueba el plan');
select pg_temp.verificar(pg_temp.error_de('select public.cambiar_dia_plan(current_date, gen_random_uuid(), 1, ''prueba'')') like 'Solo producción%', 'la tableta no cambia el plan');
reset role;

-- Validaciones.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.aprobar_plan_produccion(''[]''::jsonb)') like 'El plan no tiene días%', 'un plan vacío no se aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)',
  jsonb_build_array(jsonb_build_object('fecha', date :'hoy' - 1, 'linea_id', :'la', 'kg', 1)))) like 'El plan no tiene días%', 'un plan solo con días pasados no se aprueba');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)',
  jsonb_build_array(jsonb_build_object('fecha', :'hoy', 'linea_id', :'la', 'kg', -5)))) like 'Cada día del plan%', 'no se aprueban kg negativos');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_plan_produccion(%L::jsonb)',
  jsonb_build_array(jsonb_build_object('fecha', :'hoy', 'linea_id', gen_random_uuid(), 'kg', 5)))) like 'El plan nombra una línea%', 'no se aprueba una línea que no existe');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_dia_plan(%L, %L, 1000, ''Falta soya'')', :'hoy', :'la')) like 'Todavía no hay un plan%', 'sin plan aprobado no hay nada que cambiar');

-- Producción aprueba la versión 1.
select public.aprobar_plan_produccion(:'p1'::jsonb, 'Semana acordada') as r1 \gset
reset role;
select pg_temp.verificar((:'r1')::jsonb ->> 'version' = '1' and ((:'r1')::jsonb ->> 'congelados')::int = 0, 'la primera versión no tiene nada que congelar');
select pg_temp.verificar((select count(*) from public.plan_produccion_dias d join public.planes_produccion p on p.id = d.plan_id where p.version = 1) = 20
                     and (select producto_id from public.plan_produccion_dias where linea_id = :'la' limit 1) = :'prod', 'guarda los 20 días-línea con su producto');

-- Versión 2: hoy a hoy + 3 quedan como en la versión 1 (congelados); de hoy + 4 en adelante, lo nuevo.
select pg_temp.como(:'adm');
set role authenticated;
select public.aprobar_plan_produccion(:'p2'::jsonb) as r2 \gset
reset role;
select pg_temp.verificar((:'r2')::jsonb ->> 'version' = '2' and ((:'r2')::jsonb ->> 'congelados')::int = 8
                     and ((:'r2')::jsonb ->> 'congelado_hasta')::date = date :'hoy' + 3, 'la versión 2 copia 4 días × 2 líneas congelados');
select pg_temp.verificar((select count(*) from public.planes_produccion where estado = 'vigente') = 1
                     and (select estado from public.planes_produccion where version = 1) = 'reemplazado', 'una sola versión vigente; la anterior queda reemplazada');
select pg_temp.verificar((select kg from public.plan_dias_vigentes(:'hoy', :'hoy') where linea_id = :'la') = 20000, 'hoy sigue con 20 t (congelado)');
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 3), (date :'hoy' + 3)) where linea_id = :'la') = 20000, 'hoy + 3 sigue congelado');
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 4), (date :'hoy' + 4)) where linea_id = :'la') = 30000, 'hoy + 4 toma la versión nueva');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.planes_produccion (version, desde, hasta) values (99, %L, %L)', :'hoy', :'hoy')) is not null, 'no puede haber dos planes vigentes');

-- Cambio de un día congelado con motivo.
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_dia_plan(%L, %L, 1000, ''x'')', :'hoy', :'la')) like 'Escriba por qué%', 'un cambio sin motivo no se guarda');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_dia_plan(%L, %L, 1000, ''Falta soya'')', date :'hoy' - 1, :'la')) like 'Solo se cambian días%', 'no se cambian días pasados');
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_dia_plan(%L, %L, 1000, ''Falta soya'')', date :'hoy' + 400, :'la')) like 'Solo se cambian días%', 'no se cambian días más allá de 90 días');
select public.cambiar_dia_plan((date :'hoy' + 1), :'la', 12000, 'Falta soya en silo');
reset role;
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 1), (date :'hoy' + 1)) where linea_id = :'la') = 12000, 'el cambio se aplica al día congelado');
select pg_temp.verificar(exists (select 1 from public.plan_cambios where linea_id = :'la' and fecha = date :'hoy' + 1 and kg_antes = 20000 and kg_despues = 12000
                                  and motivo = 'Falta soya en silo' and cambiado_por = :'pro'), 'el cambio queda en el historial con antes, después, motivo y autor');

-- Cumplimiento: dos lotes de hoy por el turno de día de la línea A y uno sin turno (con dos líneas no se asigna).
select pg_temp.como(:'adm');
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 489', '4891', true) as jefe \gset
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'la', :'hoy', :'td', :'jefe', now(), 'abierto', :'tab', '07:00', '19:00') returning id as turno \gset
insert into public.lotes_producidos (codigo, producto_id, clase, presentacion, estado, kg_producidos, saldo_kg, fecha_produccion, turno_id)
values ('L489-A', :'prod', 'terminado', 'granel', 'en_analisis', 6000, 6000, :'hoy', :'turno'),
       ('L489-B', :'prod', 'terminado', 'granel', 'en_analisis', 4000, 4000, :'hoy', :'turno');
insert into public.lotes_producidos (codigo, producto_id, clase, presentacion, estado, kg_producidos, saldo_kg, fecha_produccion)
values ('L489-C', :'var', 'terminado', 'granel', 'en_analisis', 3000, 3000, :'hoy');
select pg_temp.como(:'ext');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cumplimiento_plan(%L, %L)', :'hoy', :'hoy')) like '%Sin permiso%', 'un usuario sin perfil no ve el cumplimiento');
reset role;
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cumplimiento_plan(%L, %L)', :'hoy', date :'hoy' + 200)) like 'Elija un período%', 'el período tiene un tope');
select public.cumplimiento_plan(:'hoy', (date :'hoy' + 1)) as c \gset
reset role;
select pg_temp.verificar(exists (select 1 from jsonb_array_elements((:'c')::jsonb -> 'dias') x
                                  where (x ->> 'linea_id')::uuid = :'la' and (x ->> 'fecha')::date = :'hoy' and (x ->> 'plan_kg')::numeric = 20000 and (x ->> 'real_kg')::numeric = 10000),
                         'cumplimiento de hoy en la línea A: 10 t de 20 t (lo del turno)');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements((:'c')::jsonb -> 'dias') x
                                  where (x ->> 'linea_id')::uuid = :'lb' and (x ->> 'fecha')::date = :'hoy' and (x ->> 'real_kg')::numeric = 0),
                         'el lote sin turno de un producto con dos líneas no se carga a ninguna');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements((:'c')::jsonb -> 'turnos') x
                                  where (x ->> 'id')::uuid = :'turno' and (x ->> 'meta_kg')::numeric = 10000 and (x ->> 'real_kg')::numeric = 10000),
                         'meta del turno de 12 h: 20 t del día × 12 h ÷ 24 h de turnos = 10 t');
select pg_temp.verificar(jsonb_array_length((:'c')::jsonb -> 'cambios') = 1, 'el cumplimiento trae el cambio del período');

-- Paradas por línea y por horas: una por línea y día, otra de toda la planta el mismo día.
insert into public.paradas_planta (fecha, motivo, linea_id, horas, creado_por) values ((date :'hoy' + 5), 'Mantenimiento 489', :'la', 8, :'pro');
insert into public.paradas_planta (fecha, motivo) values ((date :'hoy' + 5), 'Feriado 489');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.paradas_planta (fecha, motivo, linea_id) values (%L, ''otra'', %L)', date :'hoy' + 5, :'la')) like '%paradas_planta_dia_linea%', 'una sola parada por línea y día');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.paradas_planta (fecha, motivo) values (%L, ''otra'')', date :'hoy' + 5)) like '%paradas_planta_dia_linea%', 'una sola parada de toda la planta por día');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.paradas_planta (fecha, motivo, horas) values (%L, ''otra'', 30)', date :'hoy' + 6)) is not null, 'las horas van hasta 24');

-- datos_plan_produccion trae el plan vigente y las paradas con su línea, horas y quién las marcó.
select pg_temp.como(:'tab');
set role authenticated;
select public.datos_plan_produccion() as d \gset
reset role;
select pg_temp.verificar(((:'d')::jsonb ->> 'hoy')::date = :'hoy', 'el plan usa el día de planta');
select pg_temp.verificar(((:'d')::jsonb -> 'plan' ->> 'version')::int = 2 and ((:'d')::jsonb -> 'plan' ->> 'congelado_hasta')::date = date :'hoy' + 3
                     and (:'d')::jsonb -> 'plan' ->> 'aprobado_por' = 'Admin 489', 'trae la versión vigente, quién la aprobó y hasta cuándo está congelada');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements((:'d')::jsonb -> 'plan' -> 'dias') x
                                  where (x ->> 'linea_id')::uuid = :'la' and (x ->> 'fecha')::date = date :'hoy' + 1 and (x ->> 'kg')::numeric = 12000 and (x ->> 'congelado')::boolean)
                     and exists (select 1 from jsonb_array_elements((:'d')::jsonb -> 'plan' -> 'dias') x
                                  where (x ->> 'fecha')::date = date :'hoy' + 4 and not (x ->> 'congelado')::boolean), 'trae los días del plan marcando los congelados');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements((:'d')::jsonb -> 'paradas') x
                                  where x ->> 'motivo' = 'Mantenimiento 489' and x ->> 'linea' = 'Línea 489 A' and (x ->> 'horas')::numeric = 8 and x ->> 'creado_por' = 'Producción 489'),
                         'la parada trae línea, horas y quién la marcó');

-- Versión 3 con solo la línea A: la línea B queda en 0 desde hoy + 4 (no sigue la versión vieja) y el plan nuevo no
-- pisa un día congelado aunque lo nombre; un día que ya pasó (el cambio de las 03:00) se ignora.
select jsonb_agg(jsonb_build_object('fecha', date :'hoy' + g, 'linea_id', :'la', 'kg', 1000)) as p3 from generate_series(-1, 9) g \gset
select (:'p3')::jsonb || jsonb_build_array(jsonb_build_object('fecha', date :'hoy' + 1, 'linea_id', :'lb', 'kg', 9999)) as p3 \gset
select pg_temp.como(:'pro');
set role authenticated;
select public.aprobar_plan_produccion(:'p3'::jsonb) as r3 \gset
reset role;
select pg_temp.verificar((:'r3')::jsonb ->> 'version' = '3', 'la versión 3 se aprueba aunque traiga un día que ya pasó');
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 1), (date :'hoy' + 1)) where linea_id = :'lb') = 20000, 'el plan nuevo no cambia un día congelado');
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 1), (date :'hoy' + 1)) where linea_id = :'la') = 12000, 'el cambio con motivo del día congelado sigue');
select pg_temp.verificar((select kg from public.plan_dias_vigentes((date :'hoy' + 5), (date :'hoy' + 5)) where linea_id = :'lb') = 0
                     and (select kg from public.plan_dias_vigentes((date :'hoy' + 5), (date :'hoy' + 5)) where linea_id = :'la') = 1000, 'la línea que el plan nuevo no nombra queda en 0');
select pg_temp.verificar(not exists (select 1 from public.plan_produccion_dias d join public.planes_produccion p on p.id = d.plan_id
                                      where p.version = 3 and d.fecha < date :'hoy'), 'el día que ya pasó no se guarda');

-- Quien carga una parada queda como su autor.
select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.paradas_planta (fecha, motivo, creado_por) values (%L, ''Falso 489'', %L)', date :'hoy' + 7, :'pro')) is not null,
                         'no se carga una parada a nombre de otro');
insert into public.paradas_planta (fecha, motivo) values ((date :'hoy' + 7), 'Propia 489');
reset role;
select pg_temp.verificar((select creado_por from public.paradas_planta where motivo = 'Propia 489') = :'adm', 'la parada queda a nombre de quien la cargó');

-- Parámetros con motivo e historial.
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_parametros_plan(%L, 30000, 1, 5000, ''Línea medida'')', :'prod')) like 'Solo producción%', 'comercial no cambia los parámetros');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_parametros_plan(%L, 30000, 1, 5000, ''x'')', :'prod')) like 'Escriba por qué%', 'sin motivo no se cambian los parámetros');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_parametros_plan(%L, 30000, 1, 5000, ''Línea medida'')', :'var')) like '%presentación%', 'una presentación se cambia en su producto base');
select public.guardar_parametros_plan(:'prod', 30000, 2, 5000, 'Línea medida');
reset role;
select pg_temp.verificar((select (capacidad_kg_dia, dias_liberacion, stock_seguridad_kg) = (30000::numeric, 2::smallint, 5000::numeric) from public.productos where id = :'prod'), 'producción cambia capacidad, días y seguridad');
select pg_temp.verificar(exists (select 1 from public.productos_plan_historial where producto_id = :'prod' and motivo = 'Línea medida' and cambiado_por = :'pro'
                                  and capacidad_kg_dia = 30000 and (antes ->> 'capacidad_kg_dia')::numeric = 40000), 'el cambio queda en el historial con los valores de antes y el motivo');
update public.productos set nombre = 'Producto 489 renombrado' where id = :'prod';
select pg_temp.verificar((select count(*) from public.productos_plan_historial where producto_id = :'prod') = 1, 'cambiar otro dato del producto no ensucia el historial');
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar((select count(*) from public.planes_produccion) >= 2 and (select count(*) from public.plan_cambios) >= 1, 'la tableta de planta lee el plan y sus cambios');
reset role;
select pg_temp.como(:'ext');
set role authenticated;
select pg_temp.verificar((select count(*) from public.planes_produccion) = 0 and (select count(*) from public.productos_plan_historial) = 0, 'un usuario sin perfil no lee el plan ni el historial');
reset role;

-- Limpieza (la reversión exige que no quede ningún plan, parada por línea u horas, ni historial).
delete from public.plan_cambios;
delete from public.plan_produccion_dias;
delete from public.planes_produccion;
delete from public.paradas_planta where motivo like '%489%';
delete from public.lotes_producidos where codigo like 'L489-%';
delete from public.turnos_planta where id = :'turno';
delete from public.jefes_turno where id = :'jefe';
delete from public.turnos_plantilla where linea_id in (:'la', :'lb');
delete from public.lineas_planta where id in (:'la', :'lb');
delete from public.productos where id in (:'var', :'prod');
reset role;
