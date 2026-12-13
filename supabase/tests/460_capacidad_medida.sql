-- Etapa 3: capacidad medida por línea (últimos 10 turnos aprobados; envasado + transferencia ÷ horas efectivas).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.codigo_error(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.codigo_error(text) to authenticated, anon;

insert into auth.users (email) values ('adm460@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com460@reynales.test') returning id as com \gset
insert into auth.users (email) values ('tab460@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 460', 'terminado', 'HV', true, 180) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h)
values ('harina_prueba_cap', 'Harina 460', 460, false, :'prod', 2500) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D460', '08:00', '16:00', 1, :'lin') returning id as pd \gset
insert into public.silos (codigo, nombre, tipo, producto_id) values ('SC-460', 'Silo 460', 'silo', :'prod') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas)
values (:'prod', 'HV-460', :'hoy', 'saco_50', 'liberado', 50000, 1000) returning id as lote \gset
select id as mparada from public.motivos_planta where tipo = 'parada' limit 1 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 460', '4601', true) as jefe \gset
reset role;

-- Nueve turnos aprobados de 8 h, cada uno con 16.000 kg envasados y 60 min de parada (7 h efectivas).
set session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, aprobado_en, aprobado_por)
select :'lin', :'hoy'::date - k, :'pd', :'jefe', now() - make_interval(days => k, hours => 8), 'aprobado', now() - make_interval(days => k), :'jefe', :'tab', now(), :'adm'
  from generate_series(2, 10) k;
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
select t.id, gen_random_uuid(), 'envasado', 16000, :'prod', 'saco_50', 320, :'lote', :'jefe', :'tab'
  from public.turnos_planta t where t.linea_id = :'lin';
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo, registrado_por)
select t.id, gen_random_uuid(), 'parada', 60, :'mparada', 'no_planificada', :'tab'
  from public.turnos_planta t where t.linea_id = :'lin';
-- Un envasado anulado no cuenta.
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por, anulado_en, motivo_anulacion)
select t.id, gen_random_uuid(), 'envasado', 50000, :'prod', 'saco_50', 1000, :'lote', :'jefe', :'tab', now(), 'Prueba 460'
  from public.turnos_planta t where t.linea_id = :'lin' and t.fecha = :'hoy'::date - 2;
-- Un turno cerrado sin aprobar (el más reciente) no cuenta.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por)
values (:'lin', :'hoy', :'pd', :'jefe', now() - interval '8 hours', 'cerrado', now(), :'jefe', :'tab') returning id as cerrado \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
values (:'cerrado', gen_random_uuid(), 'envasado', 99000, :'prod', 'saco_50', 1980, :'lote', :'jefe', :'tab');
set session_replication_role = origin;

-- Comercial la lee (solo kg, horas y kg/h).
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select turnos = 9 and not medida and kg_producidos = 144000 and horas_efectivas = 63 and kg_h_medido = 2285.7 and capacidad_kg_h = 2500 and producto_id = :'prod'
                            from public.capacidad_medida_lineas() where linea_id = :'lin'),
  'comercial: 9 turnos aprobados, 144.000 kg en 63 h = 2.285,7 kg/h; sin medir (menos de 10); lo anulado y lo no aprobado no cuentan');
reset role;

-- El décimo turno aprobado (con transferencia al silo) completa la medida; un turno aprobado más viejo queda fuera de los 10.
set session_replication_role = replica;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, aprobado_en, aprobado_por)
values (:'lin', :'hoy'::date - 1, :'pd', :'jefe', now() - interval '32 hours', 'aprobado', now() - interval '24 hours', :'jefe', :'tab', now(), :'adm') returning id as t10 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, silo_id, lote_id, clase, registrado_por)
values (:'t10', gen_random_uuid(), 'transferencia', 16000, :'prod', :'silo', :'lote', 'subproducto', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo, registrado_por)
values (:'t10', gen_random_uuid(), 'parada', 60, :'mparada', 'no_planificada', :'tab');
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por, aprobado_en, aprobado_por)
values (:'lin', :'hoy'::date - 40, :'pd', :'jefe', now() - interval '40 days', 'aprobado', now() - interval '40 days', :'jefe', :'tab', now(), :'adm') returning id as viejo \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, registrado_por)
values (:'viejo', gen_random_uuid(), 'envasado', 90000, :'prod', 'saco_50', 1800, :'lote', :'jefe', :'tab');
set session_replication_role = origin;

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select turnos = 10 and medida and kg_producidos = 160000 and horas_efectivas = 70 and kg_h_medido = 2285.7
                            from public.capacidad_medida_lineas() where linea_id = :'lin'),
  'tableta de planta: 10 turnos aprobados (con transferencia) = medida; el turno 11 más viejo no entra');
reset role;

-- Una línea inactiva no aparece.
update public.lineas_planta set activo = false where id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.capacidad_medida_lineas() where linea_id = :'lin'), 'una línea inactiva no aparece');
reset role;
update public.lineas_planta set activo = true where id = :'lin';

-- Un usuario inactivo no la lee.
insert into auth.users (email) values ('ina460@reynales.test') returning id as ina \gset
update public.usuarios set activo = false, perfiles = '{comercial}' where id = :'ina';
select set_config('request.jwt.claims', json_build_object('sub', :'ina', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.codigo_error('select * from public.capacidad_medida_lineas()') = '42501 Sin permiso.', 'usuario inactivo: 42501');
reset role;

-- anon no la ejecuta.
set role anon;
select pg_temp.verificar(pg_temp.codigo_error('select * from public.capacidad_medida_lineas()') like '42501 %', 'anon: rechazado (42501)');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.capacidad_medida_lineas()', 'execute')
                         and has_function_privilege('authenticated', 'public.capacidad_medida_lineas()', 'execute'),
  'execute solo para authenticated');
-- Sin columnas de costo ni de personas.
select pg_temp.verificar((select not exists (select 1 from unnest(proargnames) a where a ~ '(costo|precio|monto|consumo|silo|jefe|nombre|usuario|aprobado_por)')
                            from pg_proc where proname = 'capacidad_medida_lineas'),
  'no expone costos, consumos por silo ni personas');
