-- Control de producción · T3b: mantenimiento preventivo por horas de marcha o por días.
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

insert into auth.users (email) values ('adm212@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab212@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro212@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com212@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T3b actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias) values ('Harina 212', 'terminado', 'HM', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_tres_b', 'Línea 212', 99, true, :'prod') returning id as lc \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_tres_otra', 'Línea 212 otra', 98, true, :'prod') returning id as lo \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lc', 'Extrusora 212') returning id as eq \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lo', 'Molino 212') returning id as eq2 \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Mantenimiento 212', 1) returning id as m_par \gset

-- Tareas: producción sí, planta y comercial no.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tarea_mantenimiento(null, %L)', jsonb_build_object('equipo_id', :'eq', 'nombre', 'Cambio de dados', 'cada_horas', 4)))
                         like 'Solo producción%', 'planta no crea tareas');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.mantenimiento_planta()') like 'El mantenimiento lo ven%', 'comercial no ve el mantenimiento');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tarea_mantenimiento(null, %L)', jsonb_build_object('equipo_id', :'eq', 'nombre', 'Cambio de dados')))
                         = 'Escriba cada cuántas horas de marcha o cada cuántos días.', 'falta la frecuencia');
select public.guardar_tarea_mantenimiento(null, jsonb_build_object('equipo_id', :'eq', 'nombre', 'Cambio de dados', 'cada_horas', '3', 'cada_dias', 30)) as t_horas \gset
select public.guardar_tarea_mantenimiento(null, jsonb_build_object('equipo_id', :'eq', 'nombre', 'Engrase', 'cada_dias', 7)) as t_dias \gset
select public.guardar_tarea_mantenimiento(null, jsonb_build_object('equipo_id', :'eq2', 'nombre', 'Revisión', 'cada_dias', 30)) as t_otra \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_tarea_mantenimiento(null, %L)', jsonb_build_object('equipo_id', :'eq', 'nombre', 'engrase', 'cada_dias', 3)))
                         like 'Ese equipo ya tiene la tarea%', 'tarea repetida');
reset role;
-- La tarea de días se creó hace 8 días (vencida); la de horas, hace 10 días.
update public.tareas_mantenimiento set creado_en = now() - interval '8 days' where id = :'t_dias';
update public.tareas_mantenimiento set creado_en = now() - interval '10 days' where id = :'t_horas';

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 212', '2122', true) as jefe \gset
reset role;

-- Turno abierto hace 3 h, con una parada planificada de 30 min: 2,5 h de marcha.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lc', :'pl', :'f_actual', :'jefe', '2122', '[]', true) ->> 'turno_id' as t \gset
reset role;
update public.turnos_planta set abierto_en = now() - interval '3 hours' where id = :'t';
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, parada_inicio, parada_fin)
values (:'t', gen_random_uuid(), 'parada', :'m_par', 'planificada', now() - interval '2 hours', now() - interval '90 minutes') returning id as par \gset
select pg_temp.verificar(abs(public.minutos_marcha_linea(:'lc', now() - interval '1 day') - 150) < 1, 'marcha 150 min (3 h menos 30 min de parada)');
select pg_temp.verificar(abs(public.minutos_marcha_linea(:'lc', now() - interval '1 hour') - 60) < 1, 'desde hace 1 h: solo lo posterior');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.mantenimiento_planta() as m \gset
select pg_temp.verificar((select x ->> 'estado' = 'vencida' and (x ->> 'dias')::int = 8 from jsonb_array_elements(:'m'::jsonb) x where x ->> 'id' = :'t_dias'), 'engrase cada 7 días: vencido a los 8');
select pg_temp.verificar((select x ->> 'estado' in ('semana', 'al_dia') and (x ->> 'horas')::numeric = 2.5 and x ->> 'vence_por' = 'horas'
                                   and (x ->> 'dias_restantes')::int = 2
                            from jsonb_array_elements(:'m'::jsonb) x where x ->> 'id' = :'t_horas'), 'cambio de dados: 2,5 de 3 h, vence por horas en ~2 días');
select pg_temp.verificar(:'m'::jsonb -> 0 ->> 'estado' = 'vencida', 'lo vencido va primero');
select pg_temp.verificar(jsonb_array_length(public.mantenimiento_vencido_linea(:'lc')) = 1, 'aviso del turno: 1 vencido en la línea');
select pg_temp.verificar(jsonb_array_length(public.mantenimiento_vencido_linea(:'lo')) = 0, 'otra línea sin aviso');
select pg_temp.verificar(jsonb_array_length(public.paradas_planificadas_equipo(:'eq')) = 1, 'una parada planificada para elegir');
select pg_temp.verificar(jsonb_array_length(public.paradas_planificadas_equipo(:'eq2')) = 0, 'la parada no es de la otra línea');

-- Registrar: PIN incorrecto, parada de otra línea, sin parada y sin nota.
select pg_temp.verificar(public.registrar_mantenimiento(:'t_dias', jsonb_build_object('uid', gen_random_uuid(), 'parada_id', :'par', 'jefe_id', :'jefe', 'pin', '0000')) ->> 'estado' = 'pin_incorrecto', 'PIN incorrecto');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_mantenimiento(%L, %L)', :'t_otra', jsonb_build_object('uid', gen_random_uuid(), 'parada_id', :'par', 'jefe_id', :'jefe', 'pin', '2122')))
                         = 'La parada es de otra línea.', 'parada de otra línea');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_mantenimiento(%L, %L)', :'t_otra', jsonb_build_object('uid', gen_random_uuid(), 'jefe_id', :'jefe', 'pin', '2122')))
                         like 'Sin parada planificada, escriba en la nota%', 'sin parada pide nota');
-- Engrase hecho en la parada planificada: el contador vuelve a cero.
select gen_random_uuid() as u1 \gset
select pg_temp.verificar(public.registrar_mantenimiento(:'t_dias', jsonb_build_object('uid', :'u1', 'parada_id', :'par', 'jefe_id', :'jefe', 'pin', '2122', 'nota', 'Grasa nueva')) ->> 'estado' = 'ok', 'engrase registrado en la parada');
select pg_temp.verificar(public.registrar_mantenimiento(:'t_dias', jsonb_build_object('uid', :'u1', 'parada_id', :'par', 'jefe_id', :'jefe', 'pin', '2122')) ->> 'estado' = 'repetido', 'el mismo envío no se repite');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_mantenimiento(%L, %L)', :'t_dias', jsonb_build_object('uid', gen_random_uuid(), 'parada_id', :'par', 'jefe_id', :'jefe', 'pin', '2122')))
                         like 'Ya hay un mantenimiento%', 'no dos veces en la misma parada');
select public.mantenimiento_planta() as m \gset
select pg_temp.verificar((select x ->> 'estado' <> 'vencida' and (x ->> 'dias')::int = 0 and (x ->> 'horas')::numeric < 1.6
                            from jsonb_array_elements(:'m'::jsonb) x where x ->> 'id' = :'t_dias'), 'engrase ya no vencido y contador en cero');
select pg_temp.verificar(jsonb_array_length(public.mantenimiento_vencido_linea(:'lc')) = 0, 'el aviso del turno desaparece');
select public.historial_mantenimiento(:'eq') as h \gset
select pg_temp.verificar(jsonb_array_length(:'h'::jsonb) = 1 and :'h'::jsonb -> 0 ->> 'jefe' = 'Jefe 212' and (:'h'::jsonb -> 0 ->> 'en_parada')::boolean
                         and (:'h'::jsonb -> 0 ->> 'dias')::int = 7, 'historial: jefe, en parada, 7 días desde la creación');
-- Fuera de turno con nota.
select pg_temp.verificar(public.registrar_mantenimiento(:'t_otra', jsonb_build_object('uid', gen_random_uuid(), 'jefe_id', :'jefe', 'pin', '2122', 'nota', 'Domingo sin turno')) ->> 'estado' = 'ok', 'fuera de turno con nota');
reset role;

-- Desactivar: deja de aparecer.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_tarea_mantenimiento(:'t_otra', jsonb_build_object('equipo_id', :'eq2', 'nombre', 'Revisión', 'cada_dias', 30, 'activo', false));
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(public.mantenimiento_planta()) x where x ->> 'id' = :'t_otra'), 'tarea inactiva no aparece');
select pg_temp.verificar((select count(*) from public.mantenimientos_hechos) >= 2, 'producción lee el historial');
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.mantenimiento_planta()') like 'permission denied%', 'anon sin acceso');
reset role;
