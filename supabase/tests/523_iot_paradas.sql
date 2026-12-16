-- INDREY IoT · paradas del turno: el ESP32 marca la parada (1 minuto o más), el jefe de turno pone el motivo y la
-- parada pasa al turno de su línea; sin duplicar una parada anotada a mano y sin turno queda pendiente con la razón.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Lote del ESP32: p = [[minutos antes de ahora, estado], ...].
create function pg_temp.lote(p jsonb) returns jsonb language sql as $$
  select jsonb_build_object('schema_version', 1, 'firmware', 'prueba-523', 'samples',
           jsonb_agg(jsonb_build_object('message_id', md5(random()::text || clock_timestamp()::text || x.ord),
                                        'captured_at', to_char((now() - make_interval(secs => (x.v ->> 0)::numeric * 60)) at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
                                        'state', x.v ->> 1)))
    from jsonb_array_elements(p) with ordinality as x(v, ord)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.lote(jsonb) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm523@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab523@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com523@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ina523@reynales.test') returning id as ina \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 523', '5231', true) as jefe \gset
reset role;

insert into public.lineas_planta (codigo, nombre, orden) values ('iot_paradas_523', 'Harina 523', 523) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden) values ('iot_paradas_523b', 'Otra 523', 524) returning id as lin2 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin', 'Extrusora 523', 1000, 110) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw) values (:'lin2', 'Extrusora 523 B', 1000, 132) returning id as e2 \gset
insert into public.motivos_planta (tipo, nombre, orden, categoria, parada_tipo) values ('parada', 'Limpieza 523', 523, 'limpieza', 'planificada') returning id as m1 \gset
insert into public.motivos_planta (tipo, nombre, orden, categoria, parada_tipo) values ('parada', 'Silo lleno 523', 524, 'operacion', 'no_planificada') returning id as m2 \gset

-- Turno abierto hace 3 horas en la línea del equipo 1 (horario de 12 horas que cubre ahora).
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z523', ((now() at time zone 'America/La_Paz') - interval '3 hours')::time(0), ((now() at time zone 'America/La_Paz') + interval '9 hours')::time(0), 1, :'lin')
returning id as pl \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
select :'lin', ((now() at time zone 'America/La_Paz') - interval '3 hours')::date, :'pl', :'jefe', now() - interval '3 hours', 'abierto', :'tab',
       hora_inicio, hora_fin, false from public.turnos_plantilla where id = :'pl'
returning id as t1 \gset

set role authenticated;
select public.iot_alta_dispositivo(:'e1', 'T523-1') ->> 'clave' as k1 \gset
select public.iot_alta_dispositivo(:'e2', 'T523-2') ->> 'clave' as k2 \gset
reset role;
select id as d1 from public.iot_devices where codigo = 'T523-1' \gset

-- 1. Marcha, parada de 50 s (no cuenta), parada de 3 min con falla, marcha, parada abierta desde hace 20 min.
set role service_role;
select pg_temp.verificar(jsonb_array_length(public.iot_recibir_lote('T523-1', :'k1', pg_temp.lote(
  '[[50,"RUNNING"],[49,"RUNNING"],[48,"STOPPED"],[47.5,"STOPPED"],[47.1667,"RUNNING"],[40,"STOPPED"],[39,"FAULT"],
    [37,"RUNNING"],[30,"RUNNING"],[20,"STOPPED"],[19,"STOPPED"]]')) -> 'aceptados') = 11, 'el lote de 11 muestras se acepta');
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1') = 2,
  'quedan 2 paradas: la de 50 segundos no cuenta');
select pg_temp.verificar((select round(extract(epoch from fin - inicio)) = 180 and con_falla
                            from public.iot_paradas where device_id = :'d1' and fin is not null),
  'la parada terminada dura 3 minutos y marca la falla');
select pg_temp.verificar((select fin is null and not con_falla from public.iot_paradas where device_id = :'d1' and inicio > now() - interval '21 minutes'),
  'la parada de hace 20 minutos sigue abierta');
select id as p1 from public.iot_paradas where device_id = :'d1' and fin is not null \gset
select id as p2 from public.iot_paradas where device_id = :'d1' and fin is null \gset

-- 2. Un lote atrasado del respaldo trae marcha a los 38 min: la misma parada queda de 2 minutos.
set role service_role;
select public.iot_recibir_lote('T523-1', :'k1', pg_temp.lote('[[38,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select round(extract(epoch from fin - inicio) / 60) = 2 from public.iot_paradas where id = :'p1'),
  'el lote atrasado corrige la misma parada (ahora 2 minutos)');
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d1') = 2, 'no se duplica la parada');

-- 3. Permisos: comercial no pone motivo; nadie de la API rehace paradas; sin perfil no se leen.
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
do $$ begin
  perform public.iot_asignar_motivo_parada((select id from public.iot_paradas order by inicio limit 1), (select id from public.motivos_planta where nombre = 'Limpieza 523'), null);
  raise exception 'FALLÓ: comercial pudo poner el motivo';
exception when insufficient_privilege then null;
end $$;
do $$ begin
  perform public.iot_detectar_paradas(gen_random_uuid(), now());
  raise exception 'FALLÓ: authenticated pudo llamar iot_detectar_paradas';
exception when insufficient_privilege then null;
end $$;
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ina', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) from public.iot_paradas) = 0, 'un usuario sin perfil no ve las paradas');
reset role;

-- 4. El jefe de turno pone el motivo: la parada terminada pasa al turno con su hora, equipo y tipo habitual.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.iot_asignar_motivo_parada(:'p1', :'m1', null) ->> 'en_turno')::boolean, 'con motivo, la parada terminada pasa al turno');
reset role;
select evento_turno_id as ev1 from public.iot_paradas where id = :'p1' \gset
select pg_temp.verificar((select e.turno_id = :'t1' and e.tipo = 'parada' and e.minutos = 2 and e.equipo_id = :'e1' and e.motivo_id = :'m1'
                                 and e.parada_tipo = 'planificada' and e.parada_inicio = p.inicio and e.parada_fin = p.fin and e.registrado_por = :'tab'
                            from public.eventos_turno e join public.iot_paradas p on p.evento_turno_id = e.id where p.id = :'p1'),
  'el evento del turno lleva 2 minutos, el equipo, el motivo, el tipo del motivo y quién lo puso');

-- 5. Ya en el turno, el motivo no se cambia aquí: se anula en el turno y se vuelve a poner.
set role authenticated;
do $$ begin
  perform public.iot_asignar_motivo_parada((select id from public.iot_paradas p where p.evento_turno_id is not null order by inicio limit 1),
                                           (select id from public.motivos_planta where nombre = 'Silo lleno 523'), null);
  raise exception 'FALLÓ: se cambió el motivo de una parada que ya está en el turno';
exception when others then
  if sqlerrm not like 'Esta parada ya está en el turno%' then raise; end if;
end $$;
reset role;
update public.eventos_turno set anulado_en = now(), anulado_por = :'tab', motivo_anulacion = 'Prueba 523: motivo equivocado' where id = :'ev1';
set role service_role;
select public.iot_recibir_lote('T523-1', :'k1', pg_temp.lote('[[38.2,"STOPPED"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select evento_turno_id = :'ev1' and turno_aviso = 'Se anuló en el turno.' from public.iot_paradas where id = :'p1'),
  'anulada en el turno, no se vuelve a crear sola');
set role authenticated;
select public.iot_asignar_motivo_parada(:'p1', :'m2', 'Silo de harina lleno') is not null as x \gset
reset role;
select pg_temp.verificar((select e.motivo_id = :'m2' and e.anulado_en is null and e.nota = 'Silo de harina lleno' and e.parada_tipo = 'no_planificada'
                            and e.id <> :'ev1'
                            from public.eventos_turno e join public.iot_paradas p on p.evento_turno_id = e.id where p.id = :'p1'),
  'con el motivo nuevo pasa otra vez al turno, con su nota');

-- 6. Motivo puesto mientras sigue parada: pasa al turno sola cuando vuelve la marcha.
set role authenticated;
select pg_temp.verificar(not (public.iot_asignar_motivo_parada(:'p2', :'m1', null) ->> 'en_turno')::boolean, 'abierta, todavía no pasa al turno');
reset role;
set role service_role;
select public.iot_recibir_lote('T523-1', :'k1', pg_temp.lote('[[12,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select e.minutos = 8 and e.anulado_en is null from public.eventos_turno e join public.iot_paradas p on p.evento_turno_id = e.id where p.id = :'p2'),
  'al volver la marcha la parada de 8 minutos pasa al turno');

-- 7. Una parada anotada a mano que se cruza: se enlaza con ella, no se duplica.
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, nota, parada_inicio, parada_fin, parada_tipo, registrado_por)
values (:'t1', gen_random_uuid(), 'parada', 4, :'m2', :'e1', 'Anotada a mano', date_trunc('minute', now()) - interval '8 minutes',
        date_trunc('minute', now()) - interval '4 minutes', 'no_planificada', :'tab') returning id as manual \gset
set role service_role;
select public.iot_recibir_lote('T523-1', :'k1', pg_temp.lote('[[11,"RUNNING"],[7,"STOPPED"],[5,"RUNNING"]]')) is not null as x \gset
reset role;
select id as p3 from public.iot_paradas where device_id = :'d1' and inicio > now() - interval '8 minutes' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.iot_asignar_motivo_parada(:'p3', :'m2', null) is not null as x \gset
reset role;
select pg_temp.verificar((select evento_turno_id = :'manual' and not evento_propio from public.iot_paradas where id = :'p3'),
  'la parada que se cruza con una anotada a mano se enlaza con ella');
select pg_temp.verificar((select count(*) from public.eventos_turno where turno_id = :'t1' and tipo = 'parada' and anulado_en is null) = 3,
  'en el turno quedan 3 paradas vigentes, sin duplicar');

-- 8. Sin turno abierto en la línea: queda con la razón; al abrir el turno pasa sola con el lote siguiente.
select id as d2 from public.iot_devices where codigo = 'T523-2' \gset
set role service_role;
select public.iot_recibir_lote('T523-2', :'k2', pg_temp.lote('[[30,"RUNNING"],[25,"STOPPED"],[22,"RUNNING"]]')) is not null as x \gset
reset role;
select id as p4 from public.iot_paradas where device_id = :'d2' \gset
set role authenticated;
select pg_temp.verificar(public.iot_asignar_motivo_parada(:'p4', :'m1', null) ->> 'aviso' like 'No había turno abierto%',
  'sin turno abierto queda la razón a la vista');
reset role;
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z523B', ((now() at time zone 'America/La_Paz') - interval '1 hour')::time(0), ((now() at time zone 'America/La_Paz') + interval '11 hours')::time(0), 1, :'lin2')
returning id as pl2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
select :'lin2', ((now() at time zone 'America/La_Paz') - interval '1 hour')::date, :'pl2', :'jefe', now() - interval '10 minutes', 'abierto', :'tab',
       hora_inicio, hora_fin, false from public.turnos_plantilla where id = :'pl2'
returning id as t2 \gset
set role service_role;
select public.iot_recibir_lote('T523-2', :'k2', pg_temp.lote('[[1,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select e.turno_id = :'t2' and p.turno_aviso is null from public.iot_paradas p join public.eventos_turno e on e.id = p.evento_turno_id where p.id = :'p4'),
  'abierto el turno (con hora de inicio antes de la parada), la parada pasa sola con el lote siguiente');

-- 9. Un parada corta sin motivo que se alarga y vuelve a acortarse no deja rastro.
set role service_role;
select public.iot_recibir_lote('T523-2', :'k2', pg_temp.lote('[[0.9,"STOPPED"]]')) is not null as x \gset
select public.iot_recibir_lote('T523-2', :'k2', pg_temp.lote('[[0.5,"RUNNING"]]')) is not null as x \gset
reset role;
select pg_temp.verificar((select count(*) from public.iot_paradas where device_id = :'d2') = 1, 'la parada de segundos se borra al terminar');

