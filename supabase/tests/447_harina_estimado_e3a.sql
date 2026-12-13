-- Turnos · E3a: harina integral estimada por horas de extrusora (solo cálculo, sin mover stock).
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm447@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro447@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab447@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com447@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 447', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h)
values ('harina_estimada_prueba', 'Harina estimada 447', 447, true, :'prod', 2000) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D447', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 1 · 447', 1000) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 2 · 447', 1000) returning id as e2 \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lin', 'Tablero 447 (sin capacidad)');
select id as mot from public.motivos_planta where tipo = 'parada' order by orden limit 1 \gset
insert into public.silos (codigo, nombre) values ('AD-447', 'Aditivos 447') returning id as sad \gset
insert into public.silos (codigo, nombre) values ('SY-447', 'Soya 447') returning id as ssy \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 447', '4471', true) as jefe \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', now() - interval '20 hours', 'cerrado', now() - interval '2 hours', :'jefe', :'tab', '15:00', '03:00')
returning id as t \gset
-- Paradas: 40 min de la extrusora 1, 90 min de la 2 y 30 min de toda la línea (con hora); una anulada no cuenta.
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, parada_tipo, registrado_por) values
  (:'t', gen_random_uuid(), 'parada', 40, :'mot', :'e1', 'no_planificada', :'tab'),
  (:'t', gen_random_uuid(), 'parada', 90, :'mot', :'e2', 'no_planificada', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, parada_inicio, parada_fin, registrado_por)
values (:'t', gen_random_uuid(), 'parada', :'mot', 'planificada',
        ((:'ayer'::date + time '18:00') at time zone 'America/La_Paz'), ((:'ayer'::date + time '18:30') at time zone 'America/La_Paz'), :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, parada_tipo, registrado_por, anulado_en, motivo_anulacion)
values (:'t', gen_random_uuid(), 'parada', 300, :'mot', :'e1', 'no_planificada', :'tab', now(), 'Registro duplicado');
-- Aditivos pesados 2.000 kg y un consumo de soya registrado de 500 kg.
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values
  (:'t', gen_random_uuid(), 'consumo', 2000, 'aditivo', :'sad', :'tab'),
  (:'t', gen_random_uuid(), 'consumo', 500, 'materia_prima', :'ssy', :'tab');
set session_replication_role = origin;

-- La línea todavía registra «pesado»: no aplica.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.estimado_turno(:'t') = '{"aplica": false}'::jsonb, 'línea pesada: no aplica el estimado');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 0.95, 10)', :'lin', 'estimado')) like 'Solo producción o el administrador%', 'la tableta no cambia la estimación');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 2, 10)', :'lin', 'estimado')) = 'El factor de ajuste va de 0,50 a 1,50.', 'factor fuera de rango');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 1, 60)', :'lin', 'estimado')) = 'La proporción de aditivos va de 0 a 50 %.', 'receta fuera de rango');
select public.guardar_estimado_linea(:'lin', 'estimado', 0.95, 10);
select public.estimado_turno(:'t') as e \gset
reset role;

select pg_temp.verificar((:'e'::jsonb ->> 'turno_h')::numeric = 12, 'turno de 12 h según su horario (15:00 a 03:00)');
select pg_temp.verificar(jsonb_array_length(:'e'::jsonb -> 'extrusoras') = 2, 'solo cuentan los equipos con capacidad');
select pg_temp.verificar((select (x ->> 'paradas_min')::numeric = 70 and (x ->> 'kg')::numeric = 10291.7
                            from jsonb_array_elements(:'e'::jsonb -> 'extrusoras') x where x ->> 'id' = :'e1'),
                         'extrusora 1: 40 + 30 min de parada, 10,83 h × 1.000 × 0,95 = 10.291,7 kg');
select pg_temp.verificar((select (x ->> 'paradas_min')::numeric = 120 and (x ->> 'marcha_h')::numeric = 10 and (x ->> 'kg')::numeric = 9500
                            from jsonb_array_elements(:'e'::jsonb -> 'extrusoras') x where x ->> 'id' = :'e2'),
                         'extrusora 2: 90 + 30 min de parada, 10 h × 1.000 × 0,95 = 9.500 kg');
select pg_temp.verificar((:'e'::jsonb ->> 'total_kg')::numeric = 19791.7, 'producción estimada 19.791,7 kg');
select pg_temp.verificar((:'e'::jsonb ->> 'aditivos_kg')::numeric = 2000 and (:'e'::jsonb ->> 'aditivos_pct')::numeric = 10.1
                         and (:'e'::jsonb ->> 'aditivos_receta_pct')::numeric = 10, 'aditivos 2.000 kg = 10,1 % frente a la receta de 10 %');
select pg_temp.verificar((:'e'::jsonb ->> 'materia_prima_kg')::numeric = 18342, 'materia prima = (19.791,7 − 2.000) ÷ 0,97 = 18.342 kg');
select pg_temp.verificar((:'e'::jsonb ->> 'his_ext_kg')::numeric + (:'e'::jsonb ->> 'soya_kg')::numeric = 18342
                         and (:'e'::jsonb ->> 'his_ext_kg')::numeric <= (:'e'::jsonb ->> 'his_ext_saldo_kg')::numeric,
                         'HIS-EXT primero, hasta su saldo; el resto es soya');
select pg_temp.verificar((:'e'::jsonb ->> 'consumo_registrado_kg')::numeric = 500, 'muestra el consumo registrado aparte');

-- Lo lee el mismo personal que lee los turnos (lee_planta); comercial no cambia la estimación.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.estimado_turno(:'t') ->> 'total_kg')::numeric = 19791.7, 'el personal lee el estimado como lee el turno');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_estimado_linea(%L, %L, 1, 10)', :'lin', 'estimado')) like 'Solo producción o el administrador%', 'comercial no cambia la estimación');
reset role;

-- La línea real de harina queda en «estimado»; la soya, en «pesado».
select pg_temp.verificar(coalesce((select registro_produccion = 'estimado' from public.lineas_planta where codigo = 'harina'), true)
                         and coalesce((select registro_produccion = 'pesado' from public.lineas_planta where codigo = 'leche'), true), 'harina estimada, soya pesada');
select pg_temp.verificar(not has_function_privilege('anon', 'public.estimado_turno(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.guardar_estimado_linea(uuid,text,numeric,numeric)', 'execute'), 'anon sin acceso');
