-- Producción · horas efectivas de cada extrusora anotadas en el turno: la producción estimada sale de esas horas
-- y no del horario supuesto (Ronald, 16-dic).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

insert into auth.users (email) values ('adm518@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab518@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com518@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 518', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 518', 'materia_prima', 'SZ') returning id as psoya \gset
create temp table his_activos_518 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_518);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 518', '5181', true) as jefe \gset
reset role;

-- Dos extrusoras de 1.000 kg/h, factor 1,00: 24.000 kg por turno de 12 h con el horario.
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_horas_efectivas', 'Harina 518', 518, true, :'prod', 2000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 518 · A', 1000) returning id as ea \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 518 · B', 1000) returning id as eb \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('HEF-01', 'Harina 518', 200000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre) values ('SZ-518', 'Soya 518') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'ya', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-518-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z518', '06:00', '18:00', 1, :'lin') returning id as pl \gset

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
values (:'lin', current_date - 1, :'pl', :'jefe', ((current_date - 1) + time '06:00') at time zone 'America/La_Paz',
        'abierto', :'tab', '06:00', '18:00', true) returning id as t1 \gset

-- 1. Sin horas anotadas: se usa el horario, como antes.
select pg_temp.verificar((public.calcular_estimado_turno(:'t1') ->> 'total_kg')::numeric = 24000,
  'sin horas anotadas el estimado sigue saliendo del horario (24.000 kg)');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '5181', null, '[]'::jsonb) as c1 \gset
reset role;
select pg_temp.verificar(public.saldo_silo(:'ya') = 24000, 'al cerrar entran 24.000 kg al silo');
select public.saldo_silo(:'ssy') as soya_antes \gset

-- 2. Se anotan las horas reales en el turno cerrado: 10 h y 8,5 h. El estimado y el silo se rehacen.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t1', jsonb_build_array(
  jsonb_build_object('equipo_id', :'ea', 'horas', '10'), jsonb_build_object('equipo_id', :'eb', 'horas', '8,5'))) as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'anotadas')::int = 2, 'se anotan las horas de las dos extrusoras');
select pg_temp.verificar((public.calcular_estimado_turno(:'t1') ->> 'total_kg')::numeric = 18500,
  'con 10 h y 8,5 h el estimado es 18.500 kg');
select pg_temp.verificar((select bool_and(x ->> 'fuente' = 'manual') from jsonb_array_elements(public.calcular_estimado_turno(:'t1') -> 'extrusoras') x),
  'cada extrusora dice que sus horas se anotaron a mano');
select pg_temp.verificar(public.saldo_silo(:'ya') = 18500, 'el silo queda con 18.500 kg');
select pg_temp.verificar(public.saldo_silo(:'ssy') > :'soya_antes'::numeric,
  'la soya que sobraba vuelve al stock al bajar la producción');

-- 3. Borrar las horas de una extrusora la devuelve al horario (12 h): 10.000 + 12.000.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t1', jsonb_build_array(jsonb_build_object('equipo_id', :'eb', 'horas', ''))) as r3 \gset
reset role;
select pg_temp.verificar((public.calcular_estimado_turno(:'t1') ->> 'total_kg')::numeric = 22000 and public.saldo_silo(:'ya') = 22000,
  'sin horas anotadas en B, vuelve al horario: 22.000 kg');

-- 4. Horas que pasan la duración del turno, o un perfil sin permiso: no se guardan.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$
declare v_ok boolean := false;
begin
  begin
    perform public.fijar_horas_efectivas_turno((select id from public.turnos_planta where hora_inicio = '06:00' and linea_id =
              (select id from public.lineas_planta where codigo = 'harina_horas_efectivas')),
             jsonb_build_array(jsonb_build_object('equipo_id', (select id from public.equipos_planta where nombre = 'Extrusora 518 · A'), 'horas', 13)));
  exception when others then v_ok := sqlerrm like '%pasan la duración del turno%';
  end;
  if not v_ok then raise exception 'FALLÓ: 13 h en un turno de 12 h debía rechazarse'; end if;
  raise notice 'ok - 13 h en un turno de 12 h se rechaza';
end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$
declare v_ok boolean := false;
begin
  begin
    perform public.fijar_horas_efectivas_turno((select id from public.turnos_planta where hora_inicio = '06:00' and linea_id =
              (select id from public.lineas_planta where codigo = 'harina_horas_efectivas')), '[]');
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'FALLÓ: un perfil comercial no debía anotar horas'; end if;
  raise notice 'ok - un perfil sin permiso de planta no anota horas';
end $$;
reset role;

-- 5. La tabla queda cerrada para escribir desde la app y la función no está abierta a anon.
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.horas_efectivas_turno', 'insert')
                         and not has_table_privilege('anon', 'public.horas_efectivas_turno', 'select')
                         and not has_function_privilege('anon', 'public.fijar_horas_efectivas_turno(uuid, jsonb)', 'execute'),
  'tabla y función cerradas para escribir fuera de la función');

update public.motivos_planta set activo = true where id in (select id from his_activos_518);
select set_config('request.jwt.claims', '', false) \gset
