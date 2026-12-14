-- Plan de producción · Fase 3: arribos de materia prima, materia prima y rechazo por línea, plan nivelado y lote mínimo
-- con historial, y datos_plan_produccion() con materia prima, arribos y lo producido en 60 días.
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

select pg_temp.verificar(not has_function_privilege('anon', 'public.guardar_modo_plan(uuid,boolean,numeric,text)', 'execute')
                     and not has_function_privilege('anon', 'public.guardar_materia_prima_linea(uuid,uuid,numeric,numeric,uuid)', 'execute')
                     and not has_table_privilege('anon', 'public.arribos_mp_programados', 'select')
                     and not has_column_privilege('authenticated', 'public.arribos_mp_programados', 'creado_por', 'update'), 'nada de la fase 3 se usa sin sesión y el autor de un arribo no se cambia');

select public.dia_planta(now()) as hoy \gset
insert into auth.users (email) values ('pro490@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab490@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com490@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ext490@reynales.test') returning id as ext \gset
update public.usuarios set activo = true, perfiles = '{produccion}', nombre = 'Producción 490' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, presentacion, se_planifica, capacidad_kg_dia, dias_liberacion)
values ('Harina 490', 'Granel', true, 30000, 1) returning id as harina \gset
insert into public.productos (nombre, presentacion, se_planifica, capacidad_kg_dia, dias_liberacion)
values ('Soya 490', 'Granel', true, 30000, 1) returning id as soya \gset
insert into public.productos (nombre, presentacion, producto_base_id) values ('Soya 490 C-1', 'Granel', :'soya') returning id as c1 \gset
insert into public.productos (nombre, presentacion) values ('Grano industria 490', 'Granel') returning id as mp \gset
insert into public.productos (nombre, presentacion) values ('Grano blanco 490', 'Granel') returning id as mp2 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, rendimiento_min_pct, rendimiento_max_pct)
values ('t_cuatro_noventa_h', 'Línea 490 harina', 97, true, :'harina', 1400, 85, 98) returning id as lh \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h)
values ('t_cuatro_noventa_s', 'Línea 490 soya', 98, true, :'soya', 1250) returning id as ls \gset

-- Materia prima por línea: permisos y validaciones.
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_materia_prima_linea(%L, %L, 90, null, null)', :'lh', :'mp')) like 'Solo producción%', 'la tableta no cambia la materia prima de una línea');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_materia_prima_linea(%L, %L, 90, 5, null)', :'ls', :'mp2')) = 'Diga a qué línea va el rechazo.', 'un rechazo sin línea de destino se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_materia_prima_linea(%L, %L, 90, 5, %L)', :'ls', :'mp2', :'ls')) = 'El rechazo tiene que ir a otra línea.', 'el rechazo no vuelve a la misma línea');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_materia_prima_linea(%L, %L, 96, 8, %L)', :'ls', :'mp2', :'lh')) like 'Rendimiento más rechazo no pueden pasar 100 %', 'rendimiento más rechazo no pasan del 100 %');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_materia_prima_linea(%L, %L, null, 8, %L)', :'ls', :'mp2', :'lh')) = 'Cargue el rendimiento de la línea antes del rechazo.', 'sin rendimiento no se carga rechazo (no se inventan kilos)');
select public.guardar_materia_prima_linea(:'lh', :'mp', null, null, null);
select public.guardar_materia_prima_linea(:'ls', :'mp2', 92, 6, :'lh');
reset role;
select pg_temp.verificar((select materia_prima_id = :'mp' and rendimiento_plan_pct is null from public.lineas_planta where id = :'lh')
                     and (select materia_prima_id = :'mp2' and rendimiento_plan_pct = 92 and rechazo_pct = 6 and rechazo_a_linea_id = :'lh' from public.lineas_planta where id = :'ls'),
                     'producción fija materia prima, rendimiento y rechazo de cada línea');
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_materia_prima_linea(:'ls', :'mp2', 92, 0, :'lh');
reset role;
select pg_temp.verificar((select rechazo_pct is null and rechazo_a_linea_id is null from public.lineas_planta where id = :'ls'), 'rechazo en cero deja la línea sin destino');
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_materia_prima_linea(:'ls', :'mp2', 92, 6, :'lh');
reset role;

-- Arribos programados: producción los carga, la tableta los lee, comercial y un usuario sin perfil no.
select pg_temp.como(:'pro');
set role authenticated;
insert into public.arribos_mp_programados (producto_id, fecha, kg, proveedor) values (:'mp', date :'hoy' + 3, 60000, 'Proveedor 490') returning id as arr \gset
insert into public.arribos_mp_programados (producto_id, fecha, kg) values (:'mp', date :'hoy' + 10, 30000);
insert into public.arribos_mp_programados (producto_id, fecha, kg, estado) values (:'mp', date :'hoy' + 5, 99000, 'cancelado');
update public.arribos_mp_programados set kg = 50000 where id = :'arr';
select pg_temp.verificar(pg_temp.error_de(format('update public.arribos_mp_programados set creado_por = null where id = %L', :'arr')) like '%permission denied%', 'nadie cambia quién cargó un arribo');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.arribos_mp_programados (producto_id, fecha, kg) values (%L, current_date, 0)', :'mp')) like '%check%', 'un arribo sin kilos se rechaza');
reset role;
select pg_temp.verificar((select kg = 50000 and creado_por = :'pro' from public.arribos_mp_programados where id = :'arr'), 'el arribo guarda quién lo cargó y se corrige');
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar((select count(*) from public.arribos_mp_programados) >= 3, 'la tableta de planta lee los arribos');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.arribos_mp_programados (producto_id, fecha, kg) values (%L, current_date, 1000)', :'mp')) like '%row-level security%', 'la tableta no carga arribos');
reset role;
select pg_temp.como(:'com');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.arribos_mp_programados (producto_id, fecha, kg) values (%L, current_date, 1000)', :'mp')) like '%row-level security%', 'comercial no carga arribos');
reset role;
select pg_temp.como(:'ext');
set role authenticated;
select pg_temp.verificar((select count(*) from public.arribos_mp_programados) = 0, 'un usuario sin perfil no ve los arribos');
reset role;

-- Modo del plan: nivelado y lote mínimo, con historial.
select pg_temp.como(:'tab');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_modo_plan(%L, true, 10000, ''prueba'')', :'harina')) like 'Solo producción%', 'la tableta no cambia el modo del plan');
reset role;
select pg_temp.como(:'pro');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_modo_plan(%L, true, 10000, '' '')', :'harina')) = 'Escriba por qué cambia el modo del plan.', 'el cambio de modo pide motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_modo_plan(%L, true, 10000, ''prueba'')', :'c1')) like 'El producto no existe o es una presentación%', 'el modo se cambia en el producto base');
select public.guardar_modo_plan(:'harina', true, 12000, 'Turnos parejos');
reset role;
select pg_temp.verificar((select plan_nivelado and lote_minimo_kg = 12000 from public.productos where id = :'harina'), 'el producto queda con plan nivelado y lote mínimo');
select pg_temp.verificar(exists (select 1 from public.productos_plan_historial where producto_id = :'harina' and motivo = 'Turnos parejos' and plan_nivelado
                                  and lote_minimo_kg = 12000 and (antes ->> 'plan_nivelado')::boolean = false and antes ? 'lote_minimo_kg'), 'el cambio de modo queda en el historial con el valor de antes');
select pg_temp.como(:'pro');
set role authenticated;
select public.guardar_modo_plan(:'harina', true, 0, 'Sin lote mínimo');
reset role;
select pg_temp.verificar((select lote_minimo_kg is null from public.productos where id = :'harina'), 'lote mínimo en cero lo quita');

-- Lotes: materia prima en stock y lo producido en 60 días por clase.
insert into public.lotes_producidos (codigo, producto_id, clase, presentacion, estado, kg_producidos, saldo_kg, fecha_produccion, origen)
values ('L490-MP1', :'mp', 'materia_prima', 'granel', 'liberado', 80000, 80000, date :'hoy' - 5, 'recepcion'),
       ('L490-MP2', :'mp', 'materia_prima', 'granel', 'en_analisis', 20000, 20000, date :'hoy' - 1, 'recepcion'),
       ('L490-MP3', :'mp2', 'materia_prima', 'granel', 'liberado', 40000, 40000, date :'hoy' - 3, 'recepcion'),
       ('L490-C1', :'c1', 'terminado', 'granel', 'liberado', 25000, 5000, date :'hoy' - 10, 'produccion'),
       ('L490-VIEJO', :'c1', 'terminado', 'granel', 'liberado', 9000, 0, date :'hoy' - 90, 'produccion');

select pg_temp.como(:'tab');
set role authenticated;
select public.datos_plan_produccion() as d \gset
reset role;
select pg_temp.verificar((select (x ->> 'kg')::numeric = 80000 from jsonb_array_elements(:'d'::jsonb -> 'materias') x where x ->> 'producto_id' = :'mp' and x ->> 'estado' = 'liberado')
                     and (select (x ->> 'kg')::numeric = 20000 from jsonb_array_elements(:'d'::jsonb -> 'materias') x where x ->> 'producto_id' = :'mp' and x ->> 'estado' = 'en_analisis'),
                     'el plan lee la materia prima en stock por estado');
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'d'::jsonb -> 'arribos') x where x ->> 'producto_id' = :'mp') = 2
                     and (select x ->> 'proveedor' = 'Proveedor 490' and (x ->> 'kg')::numeric = 50000 and x ->> 'creado_por' = 'Producción 490'
                            from jsonb_array_elements(:'d'::jsonb -> 'arribos') x where x ->> 'id' = :'arr'),
                     'el plan lee los arribos programados (no los cancelados)');
select pg_temp.verificar((select (x ->> 'kg')::numeric = 25000 from jsonb_array_elements(:'d'::jsonb -> 'producido') x where x ->> 'producto_id' = :'c1'),
                     'lo producido en 60 días suma por clase (sin lo de hace 90 días)');
select pg_temp.verificar((select x ->> 'materia_prima_id' = :'mp2' and (x ->> 'rendimiento_plan_pct')::numeric = 92 and (x ->> 'rechazo_pct')::numeric = 6
                                 and x ->> 'rechazo_a_linea_id' = :'lh' from jsonb_array_elements(:'d'::jsonb -> 'lineas') x where x ->> 'linea_id' = :'ls')
                     and (select (x ->> 'rendimiento_min_pct')::numeric = 85 and (x ->> 'rendimiento_max_pct')::numeric = 98
                            from jsonb_array_elements(:'d'::jsonb -> 'lineas') x where x ->> 'linea_id' = :'lh'),
                     'el plan lee materia prima, rendimientos y rechazo de cada línea');
select pg_temp.verificar((select (x ->> 'plan_nivelado')::boolean and x ? 'lote_minimo_kg' from jsonb_array_elements(:'d'::jsonb -> 'productos') x where x ->> 'id' = :'harina')
                     and :'d'::jsonb ? 'plan' and :'d'::jsonb ? 'paradas', 'el plan lee el modo de cada producto y sigue trayendo plan y paradas');
select pg_temp.como(:'ext');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.datos_plan_produccion()') = 'Sin permiso.', 'un usuario sin perfil no lee los datos del plan');
reset role;

-- Limpieza (la reversión exige que no queden arribos, líneas con materia prima ni productos con modo).
delete from public.arribos_mp_programados;
delete from public.lotes_producidos where codigo like 'L490-%';
delete from public.lineas_planta where id in (:'ls', :'lh');
delete from public.productos where id in (:'c1', :'soya', :'harina', :'mp', :'mp2');
reset role;
