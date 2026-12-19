-- Jefe de turno · J2a: equipo, asistencia y horas-hombre de cada turno.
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
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

insert into auth.users (email) values ('pro541@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('jef541@reynales.test') returning id as jefu \gset
insert into auth.users (email) values ('log541@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'jefu';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
insert into public.lineas_planta (codigo, nombre, orden) values ('soya_jdos', 'Soya 541', 541) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Noche 541', '19:00', '03:00', 1, :'lin') returning id as pl \gset

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 541', '5411', true) as pin \gset
select public.guardar_trabajador(null, 'Jefa Uno', null, null, 'planta', :'lin', 'Jefe de turno', 'jefe_turno', 'planta', null, true, :'jefu', :'pin', null) as j \gset
select public.guardar_trabajador(null, 'Ope Uno', null, null, 'planta', :'lin', 'Ayudante', 'operario', 'planta', null, true, null, null, null) as o1 \gset
select public.guardar_trabajador(null, 'Ope Dos', null, null, 'planta', :'lin', 'Ayudante', 'operario', 'planta', null, true, null, null, null) as o2 \gset
select public.guardar_trabajador(null, 'Apoyo Tres', null, null, 'planta', null, 'Aditivos', 'operario', 'planta', null, true, null, null, null) as o3 \gset
select public.guardar_equipo_turno(null, :'lin', 'Grupo 1', :'j', array[:'o1']::uuid[]) as eq \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', current_date, :'pl', :'pin', now(), 'abierto', :'jefu', '19:00', '03:00') returning id as t1 \gset

-- 1. El jefe (perfil planta) ve su equipo precargado y el personal de la línea.
select set_config('request.jwt.claims', json_build_object('sub', :'jefu', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.personal_turno_opciones(:'lin') as op \gset
select pg_temp.verificar((:'op'::jsonb ->> 'mi_equipo') = :'eq', 'el jefe ve su equipo marcado');
select pg_temp.verificar(jsonb_array_length(:'op'::jsonb -> 'equipos') = 1
  and jsonb_array_length(:'op'::jsonb -> 'equipos' -> 0 -> 'integrantes') = 1, 'equipo con su integrante');
select pg_temp.verificar(jsonb_array_length(:'op'::jsonb -> 'personal') = 4, 'personal de la línea y sin línea (apoyo)');
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.trabajadores$$) is not null
  or (select count(*) from public.trabajadores) = 0, 'el perfil planta no lee trabajadores directo');

-- 2. Horas: turno de 8 h que cruza la medianoche.
select pg_temp.verificar(public.horas_hombre_turno(:'t1') = 0, 'sin personal: 0 HH');
select public.fijar_personal_turno(:'t1', :'eq', jsonb_build_array(
  jsonb_build_object('trabajador', :'j', 'rol', 'jefe'),
  jsonb_build_object('trabajador', :'o1', 'rol', 'operador', 'asistencia', 'tarde', 'hora', '20:30'))) as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'horas_hombre')::numeric = 14.5, 'jefe 8 h + llegó 20:30 = 6,5 h → 14,5 HH');
select pg_temp.verificar((select equipo_id from public.turnos_planta where id = :'t1') = :'eq', 'el turno guarda el equipo');

select public.fijar_personal_turno(:'t1', :'eq', jsonb_build_array(
  jsonb_build_object('trabajador', :'j', 'rol', 'jefe', 'asistencia', 'salio_antes', 'hora', '01:00'),
  jsonb_build_object('trabajador', :'o1', 'rol', 'operador', 'asistencia', 'falto'),
  jsonb_build_object('trabajador', :'o2', 'rol', 'reemplazo', 'reemplaza_a', :'o1'),
  jsonb_build_object('trabajador', :'o3', 'rol', 'apoyo', 'asistencia', 'extra', 'horas', 10))) as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'horas_hombre')::numeric = 24 and (:'r'::jsonb ->> 'personas')::int = 3,
  'salió 01:00 = 6 h, faltó 0, reemplazo 8, extra 10 → 24 HH, 3 personas');
select pg_temp.verificar((select count(*) from public.turno_personal where turno_id = :'t1') = 4, 'se reemplaza la lista anterior');
select public.personal_turno(:'t1') as pt \gset
select pg_temp.verificar((:'pt'::jsonb -> 'filas' -> 0 ->> 'rol') = 'jefe'
  and exists (select 1 from jsonb_array_elements(:'pt'::jsonb -> 'filas') f where f ->> 'reemplaza_nombre' = 'Ope Uno'),
  'personal_turno: jefe primero y nombre de a quién reemplaza');

-- 3. Controles.
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o1', 'asistencia', 'tarde', 'hora', '05:00')))) like '%dentro del turno%',
  'la hora de llegada debe estar dentro del turno');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o1', 'asistencia', 'tarde')))) like '%hora%',
  'atraso sin hora no se acepta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2', 'rol', 'reemplazo', 'reemplaza_a', :'o1')))) like '%Faltó%',
  'un reemplazo solo cubre a alguien que faltó');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2', 'asistencia', 'extra', 'horas', 6)))) like '%Horas extra%',
  'horas extra deben superar el turno');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2'), jsonb_build_object('trabajador', :'o2')))) like '%dos veces%',
  'una persona no va dos veces');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2', 'asistencia', 'falto')))) like '%Nadie trabajó%',
  'al menos una persona trabaja');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, '[]')$$, :'t1')) like '%al menos una persona%',
  'lista vacía no se acepta');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.turno_personal (turno_id, trabajador_id, rol, horas) values (%L, %L, 'operador', 8)$$, :'t1', :'o2')) is not null,
  'no se escribe directo en la tabla');
select pg_temp.verificar((select count(*) from public.turno_personal where turno_id = :'t1') = 4, 'un error no borra lo anterior');

-- 4. Permisos: logística no anota ni ve opciones; aprobado no se cambia.
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.personal_turno_opciones(%L)$$, :'lin')) like '%Solo la planta%',
  'logística no ve las opciones del turno');
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2')))) like '%Solo la planta%', 'logística no anota personal');
reset role;
update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = :'pin' where id = :'t1';
select set_config('request.jwt.claims', json_build_object('sub', :'jefu', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2')))) like '%devuelva%', 'cerrado: el jefe no cambia sin corrección');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.fijar_personal_turno(%L, null, %L)$$, :'t1',
  jsonb_build_array(jsonb_build_object('trabajador', :'o2')))) is null, 'cerrado sin aprobar: producción sí corrige');
reset role;

-- Limpieza.
delete from public.turnos_planta where id = :'t1';
delete from public.equipos_turno where linea_id = :'lin';
delete from public.trabajadores where id in (:'j', :'o1', :'o2', :'o3');
delete from public.jefes_turno where id = :'pin';
delete from public.turnos_plantilla where id = :'pl';
delete from public.lineas_planta where id = :'lin';
