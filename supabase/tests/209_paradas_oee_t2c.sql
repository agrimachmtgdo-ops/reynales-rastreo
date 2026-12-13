-- Control de producción · T2c: paradas con hora y tipo, capacidad de la línea y OEE (hallazgos 17, 29 y 30).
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

insert into auth.users (email) values ('adm209@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab209@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro209@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com209@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T2c actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias) values ('Harina 209', 'terminado', 'HN', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_oee', 'Línea 209', 99, true, :'prod') returning id as lc \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Falla 209', 1) returning id as m_par \gset
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Rechazo 209', 'descarte', 1) returning id as m_mer \gset

-- Capacidad de la línea: producción sí, planta y comercial no.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_capacidad_linea(%L, 1200)', :'lc')) like 'Solo producción%', 'planta no cambia la capacidad');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_capacidad_linea(%L, 0)', :'lc')) like 'La capacidad va%', 'capacidad fuera de rango');
select public.guardar_capacidad_linea(:'lc', 1200);
reset role;
select pg_temp.verificar((select capacidad_kg_h = 1200 from public.lineas_planta where id = :'lc'), 'producción guarda 1.200 kg/h');

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 209', '6403', true) as jefe \gset
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lc', :'pl', :'f_actual', :'jefe', '6403', '[]', true) ->> 'turno_id' as t \gset
reset role;
-- El turno se abrió hace 3 horas.
update public.turnos_planta set abierto_en = now() - interval '3 hours' where id = :'t';

select to_char((now() - interval '200 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h200,
       to_char((now() - interval '150 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h150,
       to_char((now() - interval '140 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h140,
       to_char((now() - interval '120 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h120,
       to_char((now() - interval '100 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h100,
       to_char((now() - interval '90 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h90,
       to_char((now() - interval '85 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h85,
       to_char((now() - interval '75 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h75,
       to_char((now() - interval '60 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h60,
       to_char((now() - interval '30 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h30,
       to_char((now() - interval '20 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h20,
       to_char((now() + interval '30 minutes') at time zone 'America/La_Paz', 'HH24:MI') as hmas30 \gset

set role authenticated;
-- Parada no planificada 150 → 120 min atrás.
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par',
  'parada_tipo', 'no_planificada', 'inicio', :'h150', 'fin', :'h120')) ->> 'evento_id' as p1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h140', :'h100')) like 'Se cruza con la parada «Falla 209»%', 'no se cruza con otra parada');
-- E4 (B6): esta versión de hora_en_turno toma la hora en el día de la apertura; si la apertura (hace 3 h) y la hora
-- de hace 200 min caen en días distintos (entre las 03:00 y las 03:20 La Paz), la hora queda «después de ahora».
-- La migración 20270526000100 cambió esa regla (prueba de inicio libre); aquí solo se verifica cuando no cruza la medianoche.
select ((now() - interval '3 hours') at time zone 'America/La_Paz')::date = ((now() - interval '200 minutes') at time zone 'America/La_Paz')::date as mismo_dia \gset
\if :mismo_dia
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h200', :'h150')) like 'La parada no puede empezar antes%', 'no empieza antes de abrir el turno');
\else
\echo 'omitida: no empieza antes de abrir el turno (la hora cruza la medianoche)'
\endif
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h60', :'hmas30')) like 'La hora de fin es después de ahora%', 'el fin no pasa de ahora');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h90', :'h85')) like 'Se registran paradas de 10 minutos o más%', 'menos de 10 minutos no');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', '25:00'))$$, :'t', :'m_par')) like 'La hora 25:00 no existe%', 'hora inválida');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'parada_tipo', 'otra', 'inicio', %L))$$, :'t', :'m_par', :'h60')) like 'Elija el tipo%', 'tipo inválido');
-- Planificada 90 → 75 y externa abierta desde hace 60 min.
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par',
  'parada_tipo', 'planificada', 'inicio', :'h90', 'fin', :'h75'));
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par',
  'parada_tipo', 'externa', 'inicio', :'h60')) ->> 'evento_id' as p3 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L))$$, :'t', :'m_par', :'h30')) like 'Se cruza%sigue abierta%', 'una sola parada abierta');
-- Registro guardado sin señal por la versión anterior (solo minutos): pasa por las mismas reglas.
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'minutos', 15))$$, :'t', :'m_par')) like 'Se cruza%', 'registro antiguo con minutos también se valida');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'minutos', 5))$$, :'t', :'m_par')) like 'Se registran paradas de 10 minutos%', 'registro antiguo de 5 minutos no');
select pg_temp.verificar(jsonb_array_length(public.paradas_turno(:'t')) = 3, 'el turno tiene 3 paradas');
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(public.paradas_turno(:'t')) x where x ->> 'fin' is null), 'una abierta');
select pg_temp.verificar((select minutos between 29 and 31 from public.eventos_turno where id = :'p1'), 'la parada de 150 a 120 dura 30 min');

-- Envasado de 1.000 kg y merma a descarte de 100 kg.
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 20, 'jefe_id', :'jefe', 'pin', '6403')) ->> 'estado' as e1 \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 100, 'motivo_id', :'m_mer', 'destino', 'descarte'));
select pg_temp.verificar(:'e1' = 'ok', 'envasa 20 sacos');
select pg_temp.verificar(pg_temp.error_de(format('select public.oee_turnos(array[%L]::uuid[])', :'t')) like '%permission denied%', 'el OEE suelto no se llama desde la sesión');
reset role;

-- OEE con la externa todavía abierta: real 180, planificado 165, en marcha 75 (30 no planificada + 60 externa).
select public.oee_turnos(array[:'t']::uuid[]) as o \gset
select pg_temp.verificar((:'o'::jsonb ->> 'planificada_min')::numeric between 14 and 16, 'planificada 15 min no resta disponibilidad');
select pg_temp.verificar((:'o'::jsonb ->> 'externa_min')::numeric between 59 and 61, 'externa abierta cuenta hasta ahora');
select pg_temp.verificar((:'o'::jsonb ->> 'marcha_min')::numeric between 73 and 77, 'en marcha ~75 min');
select pg_temp.verificar((:'o'::jsonb ->> 'disponibilidad_pct')::numeric between 44 and 47, 'disponibilidad ~45,5 %');
select pg_temp.verificar((:'o'::jsonb ->> 'desempeno_pct')::numeric between 64 and 69, 'desempeño ~66,7 % (1.000 de 1.500 kg)');
select pg_temp.verificar((:'o'::jsonb ->> 'calidad_pct')::numeric = 90.9, 'calidad 90,9 % (100 kg a descarte)');
select pg_temp.verificar((:'o'::jsonb ->> 'oee')::numeric between 26 and 29, 'OEE ~27,6 %');
select pg_temp.verificar((:'o'::jsonb ->> 'parada_abierta')::boolean, 'avisa la parada abierta');

-- Sin capacidad: disponibilidad y calidad, sin desempeño ni OEE.
update public.lineas_planta set capacidad_kg_h = null where id = :'lc';
select public.oee_turnos(array[:'t']::uuid[]) as o2 \gset
select pg_temp.verificar(:'o2'::jsonb ->> 'oee' is null and :'o2'::jsonb ->> 'desempeno_pct' is null and :'o2'::jsonb ->> 'disponibilidad_pct' is not null, 'sin capacidad no hay OEE');
update public.lineas_planta set capacidad_kg_h = 1200 where id = :'lc';

set role authenticated;
-- Terminar la externa a una hora escrita, y otra parada terminada «ahora».
select pg_temp.verificar(pg_temp.error_de(format('select public.terminar_parada(%L, %L)', :'p3', :'h75')) like 'La hora de fin debe ser después%', 'el fin va después del inicio');
select (public.terminar_parada(:'p3', :'h20') ->> 'minutos')::integer as m3 \gset
select pg_temp.verificar(:'m3' between 39 and 41, 'la externa queda en 40 min');
select pg_temp.verificar(pg_temp.error_de(format('select public.terminar_parada(%L)', :'p3')) like 'La parada ya está terminada%', 'no se termina dos veces');
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par', 'inicio', :'h20')) ->> 'evento_id' as p4 \gset
select (public.terminar_parada(:'p4') ->> 'minutos')::integer as m4 \gset
select pg_temp.verificar(:'m4' between 19 and 21, 'terminada ahora: 20 min');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.terminar_parada(%L)', :'p4')) like 'Solo la tableta%', 'comercial no termina paradas');
select pg_temp.verificar(pg_temp.error_de(format('select public.balance_turno(%L)', :'t')) like 'El balance de planta lo ven%', 'comercial no ve el balance');
reset role;

-- Balance del turno y balance oficial con OEE.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.balance_turno(:'t') -> 'oee' ->> 'oee' is not null, 'el balance del turno trae el OEE');
select pg_temp.verificar(public.balance_oficial(:'lc', :'f_actual', 'dia') -> 'oee' ->> 'disponibilidad_pct' is not null, 'el balance del día trae el OEE');
select pg_temp.verificar((select (x ->> 'oee') is not null from jsonb_array_elements(public.balance_oficial(:'lc', :'f_actual', 'dia') -> 'turnos') x limit 1), 'cada turno del día trae su OEE');
select pg_temp.verificar((select x -> 'oee' is not null from jsonb_array_elements(public.balance_oficial(:'lc', :'f_actual', 'semana') -> 'dias') x where x ->> 'fecha' = :'f_actual'), 'la semana trae el OEE del día');
select pg_temp.verificar(public.balance_oficial(:'lc', :'f_actual', 'semana') -> 'oee' is not null, 'la semana trae su OEE');
select pg_temp.verificar((select x -> 'oee' ->> 'disponibilidad_pct' is not null from jsonb_array_elements(public.balance_dia(:'f_actual')) x where x ->> 'linea_id' = :'lc'), 'el parte diario trae el OEE de la línea');
reset role;

-- Una parada abierta se termina al cerrar el turno.
update public.eventos_turno set parada_fin = null, minutos = null where id = :'p4';
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'jefe' where id = :'t';
select pg_temp.verificar((select e.parada_fin = t.cerrado_en and e.minutos between 19 and 21 from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id where e.id = :'p4'),
  'al cerrar, la parada abierta termina a la hora del cierre');

-- En corrección (turno cerrado) hay que escribir el fin.
update public.turnos_planta set correccion_hasta = now() + interval '1 hour' where id = :'t';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L))$$, :'t', :'m_par', :'h200')) is not null, 'en corrección una parada sin fin no entra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L))$$, :'t', :'m_par', :'h100')) like 'El turno ya está cerrado%', 'en corrección pide la hora de fin');
reset role;

create table public._prueba_t2c as select :'t'::uuid as turno, :'lc'::uuid as linea;
