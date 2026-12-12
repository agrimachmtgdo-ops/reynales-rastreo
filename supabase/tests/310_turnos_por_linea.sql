-- Turnos propios por línea (20270815000100_turnos_por_linea).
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

-- Relleno de la migración: cada turno ya registrado quedó con el horario de su plantilla.
select pg_temp.verificar((select count(*) > 0 from public.turnos_planta), 'hay turnos registrados de pruebas anteriores');
select pg_temp.verificar((select count(*) = 0 from public.turnos_planta t join public.turnos_plantilla p on p.id = t.turno_id
                           where t.hora_inicio is distinct from p.hora_inicio or t.hora_fin is distinct from p.hora_fin),
  'el relleno deja los turnos existentes con el horario de su plantilla');

insert into auth.users (email) values ('adm310@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';

insert into public.lineas_planta (codigo, nombre, orden, base_seca) values ('t_tres_diez_a', 'Soya 310', 310, false) returning id as lsoya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca) values ('t_tres_diez_b', 'Harina 310', 311, false) returning id as lharina \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca) values ('t_tres_diez_c', 'Sin turnos 310', 312, false) returning id as lsin \gset

-- El turno de ahora empezó hace menos de una hora (en punto): «h0».
select date_trunc('hour', now() at time zone 'America/La_Paz') as h0 \gset
select (:'h0'::timestamp)::date as d0, (:'h0'::timestamp)::time as t0,
       (:'h0'::timestamp + interval '8 hours')::time as t8, (:'h0'::timestamp + interval '12 hours')::time as t12,
       (:'h0'::timestamp + interval '16 hours')::time as t16 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Soya: 3 turnos de 8 h. Harina: 2 de 12 h. Ambas con un turno llamado «Noche».
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Mañana', 'hora_inicio', :'t0', 'hora_fin', :'t8', 'orden', 1, 'linea_id', :'lsoya')) as s1 \gset
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Tarde', 'hora_inicio', :'t8', 'hora_fin', :'t16', 'orden', 2, 'linea_id', :'lsoya')) as s2 \gset
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Noche', 'hora_inicio', :'t16', 'hora_fin', :'t0', 'orden', 3, 'linea_id', :'lsoya')) as s3 \gset
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Día', 'hora_inicio', :'t0', 'hora_fin', :'t12', 'orden', 1, 'linea_id', :'lharina')) as h1 \gset
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Noche', 'hora_inicio', :'t12', 'hora_fin', :'t0', 'orden', 2, 'linea_id', :'lharina')) as h2 \gset
select public.guardar_jefe_turno(null, 'Jefe 310', '5310', true) as jefe \gset

select pg_temp.verificar((select count(*) = 2 from public.turnos_plantilla where nombre = 'Noche' and linea_id in (:'lsoya', :'lharina')),
  'dos líneas tienen cada una su turno «Noche»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', ' noche ', 'hora_inicio', '01:00', 'hora_fin', '02:00', 'linea_id', :'lsin'))) is null
  and pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', ' noche ', 'hora_inicio', '03:00', 'hora_fin', '04:00', 'linea_id', :'lsin'))) similar to '%(duplicate|duplicad)%',
  'en una misma línea el nombre no se repite (sin importar mayúsculas ni espacios)');
reset role;
delete from public.turnos_plantilla where linea_id = :'lsin';

select pg_temp.verificar((select array_agg(id order by orden) from public.turnos_de_linea(:'lsoya')) = array[:'s1', :'s2', :'s3']::uuid[],
  'turnos_de_linea: Soya tiene sus 3 turnos de 8 h');
select pg_temp.verificar((select array_agg(id order by orden) from public.turnos_de_linea(:'lharina')) = array[:'h1', :'h2']::uuid[],
  'turnos_de_linea: Harina tiene sus 2 turnos de 12 h');
select pg_temp.verificar((select sum(public.turno_minutos(hora_inicio, hora_fin)) = 1440 from public.turnos_de_linea(:'lharina')),
  'los 2 turnos de Harina suman 24 h (el de la noche termina al día siguiente)');
select pg_temp.verificar((select bool_and(linea_id is null) and count(*) = (select count(*) from public.turnos_plantilla where activo and linea_id is null)
                            from public.turnos_de_linea(:'lsin')),
  'una línea sin turnos propios usa los turnos generales');

-- Validación: no se pisan y no pasan de 24 h.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', 'Extra', 'hora_inicio', '05:00', 'hora_fin', '06:00', 'linea_id', :'lharina'))) like 'Los turnos activos de la línea Harina 310 sumarían 25 horas%',
  'Harina ya suma 24 h: otro turno se rechaza con un mensaje claro');
select public.guardar_catalogo_planta('turnos_plantilla', null, jsonb_build_object('nombre', 'Primero', 'hora_inicio', '08:00', 'hora_fin', '16:00', 'linea_id', :'lsin')) as c1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', 'Segundo', 'hora_inicio', '15:00', 'hora_fin', '17:00', 'linea_id', :'lsin')))
  = 'El turno «Segundo» (15:00 a 17:00) se pisa con «Primero» (08:00 a 16:00) en la línea Sin turnos 310. Corrija el horario o desactive uno de los dos.',
  'dos turnos de la misma línea no se pisan');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', 'Trasnoche', 'hora_inicio', '22:00', 'hora_fin', '09:00', 'linea_id', :'lsin'))) like '%se pisa con «Primero»%',
  'un turno que pasa la medianoche también se compara con el día siguiente');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', null, %L)$$,
  jsonb_build_object('nombre', 'Segundo', 'hora_inicio', '16:00', 'hora_fin', '08:00', 'linea_id', :'lsin'))) is null,
  'un turno que empieza justo cuando termina otro se acepta');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', %L, %L)$$,
  :'c1', jsonb_build_object('hora_inicio', '09:00', 'hora_fin', '17:00'))) like '%se pisa con «Segundo»%',
  'al corregir el horario también se valida');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_catalogo_planta('turnos_plantilla', %L, %L)$$,
  :'c1', jsonb_build_object('nombre', 'Primero bis'))) is null, 'cambiar solo el nombre no vuelve a validar el horario');
reset role;
delete from public.turnos_plantilla where linea_id = :'lsin';

-- Abrir turno: solo los turnos de la línea.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lsoya', :'h1', :'d0', :'jefe', '5310', '[]'))
  = 'Ese turno no es de esta línea. Elija uno de los turnos de Soya 310.', 'no se abre en Soya un turno de Harina');
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lsin', :'s1', :'d0', :'jefe', '5310', '[]'))
  = 'Ese turno no es de esta línea. Elija uno de los turnos de Sin turnos 310.', 'una línea sin turnos propios no abre un turno de otra línea');
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lharina',
  (select id from public.turnos_plantilla where activo and linea_id is null limit 1), :'d0', :'jefe', '5310', '[]'))
  like 'Ese turno no es de esta línea.%', 'una línea con turnos propios ya no abre un turno general');
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, null, %L, %L, %L, %L)', :'lsoya', :'d0', :'jefe', '5310', '[]'))
  = 'Elija uno de los turnos de la línea.', 'el mensaje ya no supone tres turnos');
select public.abrir_turno(:'lharina', :'h1', :'d0', :'jefe', '5310', '[]') as r \gset
reset role;
select (:'r'::jsonb ->> 'turno_id') as th \gset
select pg_temp.verificar(:'r'::jsonb ->> 'estado' = 'ok', 'Harina abre su turno de 12 h');
select pg_temp.verificar((select hora_inicio = :'t0'::time and hora_fin = :'t12'::time from public.turnos_planta where id = :'th'),
  'abrir_turno guarda el horario con que se abrió');
select pg_temp.verificar((select public.fin_turno_planta(t) = (:'h0'::timestamp + interval '12 hours') at time zone 'America/La_Paz' from public.turnos_planta t where id = :'th'),
  'el turno de 12 h termina 12 horas después');

-- Una línea sin turnos propios abre un turno general (el que corresponde a esta hora).
select id as gen, (case when hora_inicio <= (now() at time zone 'America/La_Paz')::time then (now() at time zone 'America/La_Paz')::date
                        else (now() at time zone 'America/La_Paz')::date - 1 end) as fgen
  from public.turnos_de_linea(:'lsin')
 where case when hora_inicio < hora_fin then (now() at time zone 'America/La_Paz')::time >= hora_inicio and (now() at time zone 'America/La_Paz')::time < hora_fin
            else (now() at time zone 'America/La_Paz')::time >= hora_inicio or (now() at time zone 'America/La_Paz')::time < hora_fin end
 order by orden limit 1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select coalesce(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lsin', :'gen', :'fgen', :'jefe', '5310', '[]')), '') as err_gen \gset
reset role;
select pg_temp.verificar(:'err_gen' not like 'Ese turno no es de esta línea%', 'una línea sin turnos propios acepta un turno general');

-- Cambiar el horario de una plantilla no mueve los turnos pasados.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lsoya', :'d0'::date - 3, :'s3', :'jefe', now() - interval '3 days', 'cerrado', now() - interval '3 days' + interval '8 hours', :'jefe')
returning id as tpasado \gset
select pg_temp.verificar((select hora_inicio = :'t16'::time and hora_fin = :'t0'::time from public.turnos_planta where id = :'tpasado'),
  'un turno insertado sin horario toma el de su plantilla');
select public.fin_turno_planta(t) as fin_antes from public.turnos_planta t where id = :'tpasado' \gset
select pg_temp.verificar(:'fin_antes'::timestamptz = ((:'d0'::date - 3 + case when :'t0'::time <= :'t16'::time then 1 else 0 end) + :'t0'::time) at time zone 'America/La_Paz',
  'la noche de 8 h termina al día siguiente');
-- Se corrige la plantilla (otro horario) sin tocar el turno registrado.
update public.turnos_plantilla set activo = false where id in (:'s1', :'s2');
update public.turnos_plantilla set hora_inicio = '01:00', hora_fin = '02:00' where id = :'s3';
select pg_temp.verificar((select public.fin_turno_planta(t) = :'fin_antes'::timestamptz from public.turnos_planta t where id = :'tpasado'),
  'después de cambiar el horario de la plantilla, el fin del turno pasado no cambia');
select pg_temp.verificar((select public.turno_rechaza_eventos(t) is not null from public.turnos_planta t where id = :'tpasado'),
  'la ventana de registros del turno pasado sigue con su horario');
-- Turno con horario vacío: la plantilla es el respaldo.
update public.turnos_planta set hora_inicio = null, hora_fin = null where id = :'tpasado';
select pg_temp.verificar((select public.fin_turno_planta(t) = ((:'d0'::date - 3) + time '02:00') at time zone 'America/La_Paz' from public.turnos_planta t where id = :'tpasado'),
  'sin horario guardado, fin_turno_planta usa la plantilla');

-- Una plantilla usada que pasa a otra línea: el turno registrado sigue válido.
update public.turnos_plantilla set linea_id = :'lsin' where id = :'s3';
select pg_temp.verificar((select count(*) = 1 from public.turnos_planta where id = :'tpasado' and turno_id = :'s3' and linea_id = :'lsoya'),
  'un turno histórico sigue válido aunque su plantilla pase a otra línea');

-- balance_oficial muestra el horario guardado del turno.
update public.usuarios set perfiles = '{administrador}' where id = :'adm';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.balance_oficial(:'lharina', :'d0') as bal \gset
reset role;
select pg_temp.verificar((select (x ->> 'hora_fin')::time = :'t12'::time from jsonb_array_elements(:'bal'::jsonb -> 'turnos') x where x ->> 'id' = :'th'),
  'balance_oficial usa el horario guardado del turno');

-- Limpieza: los turnos y plantillas de esta prueba (deja la base como estaba para la reversión).
delete from public.lecturas_energia_turno where turno_id in (select id from public.turnos_planta where linea_id in (:'lsoya', :'lharina', :'lsin'));
delete from public.turnos_historial where turno_id in (select id from public.turnos_planta where linea_id in (:'lsoya', :'lharina', :'lsin'));
delete from public.turnos_planta where linea_id in (:'lsoya', :'lharina', :'lsin');
delete from public.turnos_plantilla where linea_id in (:'lsoya', :'lharina', :'lsin');
