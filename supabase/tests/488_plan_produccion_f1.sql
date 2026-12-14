-- Plan de producción · Fase 1: datos_plan_produccion() con capacidad de líneas, existencias por fecha y demanda
-- completa (planificados, sin fecha con su plazo, pedidos sin programar, tolerancia).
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

select pg_temp.verificar(not has_function_privilege('anon', 'public.datos_plan_produccion()', 'execute')
                     and has_function_privilege('authenticated', 'public.datos_plan_produccion()', 'execute'), 'solo usuarios con sesión ejecutan el plan');

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into auth.users (email) values ('adm488@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('cli488@reynales.test') returning id as ext \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';

insert into public.productos (nombre, presentacion, se_planifica, capacidad_kg_dia, dias_liberacion, stock_seguridad_kg)
values ('Producto 488', 'Granel', true, 50000, 1, 10000) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, factor_capacidad)
values ('t_ocho', 'Línea 488', 96, true, :'prod', 2000, 0.7) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D488', '07:00', '19:00', 1, :'lin'), ('N488', '19:00', '07:00', 2, :'lin');

insert into public.clientes (razon_social, pais) values ('Cliente 488', 'BO') returning id as cli \gset
select id as dst from public.ubicaciones limit 1 \gset
-- Pedido A: 300 t confirmado, con 4 envíos: planificado con fecha, dos pendientes sin fecha de carga (cuentan con su entrega
-- vigente como plazo) y uno cancelado. Le quedan 30 t sin programar (fuera de la tolerancia del 3 %).
insert into public.pedidos (cliente_id, producto_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', :'prod', 'Producto 488', :'dst', 'CPT', 'en_ejecucion', 300, date :'hoy' + 40, now()) returning id as pa \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado) values (:'pa', 1, 100, date :'hoy' + 3, date :'hoy' + 6, 'planificado');
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_vigente, estado) values (:'pa', 2, 90, date :'hoy' + 20, 'pendiente');
insert into public.programa_envios (pedido_id, numero, toneladas, entrega_vigente, estado) values (:'pa', 3, 80, date :'hoy' + 40, 'pendiente');
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado) values (:'pa', 4, 50, date :'hoy' + 5, date :'hoy' + 8, 'cancelado');
-- Pedido B: 100 t con 98 t programadas: las 2 t que faltan están dentro de la tolerancia y no cuentan.
insert into public.pedidos (cliente_id, producto_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta, confirmado_en)
values (:'cli', :'prod', 'Producto 488', :'dst', 'CPT', 'en_ejecucion', 100, date :'hoy' + 30, now()) returning id as pb \gset
insert into public.programa_envios (pedido_id, numero, toneladas, fecha_carga_planificada, entrega_vigente, estado) values (:'pb', 1, 98, date :'hoy' + 10, date :'hoy' + 12, 'pendiente');
-- Pedido en borrador: no cuenta.
insert into public.pedidos (cliente_id, producto_id, producto, destino_id, incoterm, estado, toneladas, entrega_hasta)
values (:'cli', :'prod', 'Producto 488', :'dst', 'CPT', 'borrador', 500, date :'hoy' + 10);

-- Existencias: liberado 40 t; en análisis 20 t producidas ayer; vencido no cuenta.
insert into public.lotes_producidos (codigo, producto_id, clase, presentacion, estado, kg_producidos, saldo_kg, fecha_produccion)
values ('L488-A', :'prod', 'terminado', 'granel', 'liberado', 40000, 40000, date :'hoy' - 5),
       ('L488-B', :'prod', 'terminado', 'granel', 'en_analisis', 20000, 20000, date :'hoy' - 1);
insert into public.lotes_producidos (codigo, producto_id, clase, presentacion, estado, kg_producidos, saldo_kg, fecha_produccion, vence)
values ('L488-C', :'prod', 'terminado', 'granel', 'liberado', 7000, 7000, date :'hoy' - 400, date :'hoy' - 1);

set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.datos_plan_produccion()') is not null, 'un visitante no lee el plan');
reset role;
select pg_temp.como(:'ext');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.datos_plan_produccion()') like '%Sin permiso%', 'un usuario sin perfil de personal no lee el plan');
reset role;

select pg_temp.como(:'adm');
set role authenticated;
select public.datos_plan_produccion() as d \gset
reset role;
create temp table dem as
  select (x ->> 'fecha')::date as fecha, (x ->> 'hasta')::date as hasta, x ->> 'origen' as origen, (x ->> 'kg')::numeric as kg
    from jsonb_array_elements((:'d')::jsonb -> 'demanda') x where x ->> 'producto_id' = :'prod';
select pg_temp.verificar(((:'d')::jsonb ->> 'hoy')::date in (date :'hoy', ((now() at time zone 'America/La_Paz') - interval '3 hours')::date), 'el plan trae la fecha de hoy de Bolivia (o el día de planta, desde la fase 2)');
select pg_temp.verificar(exists (select 1 from dem where fecha = date :'hoy' + 3 and kg = 100000 and origen = 'envio'), 'cuenta el envío planificado');
select pg_temp.verificar(exists (select 1 from dem where fecha is null and hasta = date :'hoy' + 20 and kg = 90000), 'envío sin fecha de carga: plazo = entrega vigente');
select pg_temp.verificar(exists (select 1 from dem where fecha is null and hasta = date :'hoy' + 40 and kg = 80000 and origen = 'envio'), 'otro envío sin fecha de carga, con su propio plazo');
select pg_temp.verificar(exists (select 1 from dem where origen = 'pedido' and hasta = date :'hoy' + 40 and kg = 30000), 'toneladas del pedido sin programar en envíos');
select pg_temp.verificar(not exists (select 1 from dem where origen = 'pedido' and hasta = date :'hoy' + 30), 'lo que falta programar dentro de la tolerancia no cuenta');
select pg_temp.verificar(not exists (select 1 from dem where fecha = date :'hoy' + 5), 'el envío cancelado no cuenta');
select pg_temp.verificar((select sum(kg) from dem) = 100000 + 90000 + 80000 + 30000 + 98000, 'el pedido en borrador no cuenta');
select pg_temp.verificar((select (x ->> 'horas_dia')::numeric = 24 and (x ->> 'nominal_kg_dia')::numeric = 33600 and x ->> 'medida_kg_dia' is null
  from jsonb_array_elements((:'d')::jsonb -> 'lineas') x where x ->> 'linea_id' = :'lin'), 'capacidad nominal de la línea: 2.000 kg/h × 0,7 × 24 h');
select pg_temp.verificar((select sum((x ->> 'kg')::numeric) filter (where x ->> 'estado' = 'liberado') = 40000
                            and sum((x ->> 'kg')::numeric) filter (where x ->> 'estado' = 'en_analisis') = 20000
                            and bool_and((x ->> 'fecha_produccion') is not null)
  from jsonb_array_elements((:'d')::jsonb -> 'existencias') x where x ->> 'producto_id' = :'prod'), 'existencias con fecha de producción, sin lo vencido');
select pg_temp.verificar((select (x ->> 'capacidad_kg_dia')::numeric = 50000 from jsonb_array_elements((:'d')::jsonb -> 'productos') x where x ->> 'id' = :'prod'),
  'el producto trae su capacidad del catálogo');

-- Limpieza para la ida y vuelta de la reversión
delete from public.lotes_producidos where codigo like 'L488-%';
delete from public.programa_envios where pedido_id in (select id from public.pedidos where cliente_id = :'cli');
delete from public.pedidos where cliente_id = :'cli';
delete from public.clientes where id = :'cli';
delete from public.turnos_plantilla where linea_id = :'lin';
delete from public.lineas_planta where id = :'lin';
delete from public.productos where id = :'prod';

select 'ok - 488_plan_produccion_f1';
