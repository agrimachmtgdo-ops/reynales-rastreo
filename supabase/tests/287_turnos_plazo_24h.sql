-- Turnos: plazo de registro de 24 h (configurable), turno atrasado con motivo y «Corregir» para producción.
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

insert into auth.users (email) values ('adm287@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro287@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger287@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select pg_temp.verificar((select valor = '24'::jsonb from public.configuracion where clave = 'turnos_plazo_registro_h'), 'plazo de 24 h en configuración');

-- Plantillas según la hora actual de La Paz: terminó hace 5 h, hace 30 h, y la actual.
select (now() at time zone 'America/La_Paz' - interval '10 hours') as i5 \gset
select (now() at time zone 'America/La_Paz' - interval '35 hours') as i30 \gset
select (now() at time zone 'America/La_Paz' - interval '1 hour') as iact \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('A287', (:'i5'::timestamp)::time, (:'i5'::timestamp + interval '5 hours')::time, 287) returning id as pa \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('B287', (:'i5'::timestamp)::time, (:'i5'::timestamp + interval '5 hours')::time, 288) returning id as pb \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('C287', (:'i5'::timestamp)::time, (:'i5'::timestamp + interval '5 hours')::time, 289) returning id as pc \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('V287', (:'i30'::timestamp)::time, (:'i30'::timestamp + interval '5 hours')::time, 290) returning id as pv \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('W287', (:'i30'::timestamp)::time, (:'i30'::timestamp + interval '5 hours')::time, 291) returning id as pw \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('X287', (:'i30'::timestamp)::time, (:'i30'::timestamp + interval '5 hours')::time, 292) returning id as px \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Y287', (:'i30'::timestamp)::time, (:'i30'::timestamp + interval '5 hours')::time, 293) returning id as py \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Ahora287', (:'iact'::timestamp)::time, (:'iact'::timestamp + interval '6 hours')::time, 294) returning id as pn \gset
select (:'i5'::timestamp)::date as f5, (:'i30'::timestamp)::date as f30, (:'iact'::timestamp)::date as fact \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 287', 'terminado', 'HZ', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_ocho_siete', 'Línea 287', 287, false, :'prod') returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_ocho_ocho', 'Línea 287 B', 288, false, :'prod') returning id as lin2 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 287', '5287', true) as jefe \gset
reset role;

-- 1 · Turno atrasado (terminó hace 5 h): producción lo registra con motivo.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lin', :'pa', :'f5', :'jefe', '5287', '[]'))
  like '%regístrelo como turno atrasado y escriba el motivo%', 'un turno que ya terminó pide motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L, false, %L)', :'lin', :'pa', :'f5', :'jefe', '5287', '[]', 'x'))
  like '%turno atrasado%', 'un motivo de menos de 5 letras no alcanza');
select public.abrir_turno(:'lin', :'pa', :'f5', :'jefe', '5287', '[]', false, 'No se abrió a tiempo') as r \gset
reset role;
select (:'r'::jsonb ->> 'turno_id') as ta \gset
select pg_temp.verificar((:'r'::jsonb ->> 'tardio')::boolean, 'la respuesta marca el registro tardío');
select pg_temp.verificar((select estado = 'cerrado' and registro_tardio and jefe_cierre_id = :'jefe' and cerrado_en = public.fin_turno_planta(t)
  and abs(extract(epoch from correccion_hasta - (public.fin_turno_planta(t) + interval '24 hours'))) < 1
  and motivo_reapertura = 'Registro tardío: No se abrió a tiempo' and recibido_por = :'jefe' from public.turnos_planta t where id = :'ta'),
  'queda cerrado, en corrección hasta fin + 24 h y con su motivo');
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial where turno_id = :'ta' and accion = 'corregir' and motivo like 'Registro tardío%'), 'el historial guarda el registro tardío');
select pg_temp.verificar((select public.turno_admite_eventos(t) from public.turnos_planta t where id = :'ta'), 'el turno atrasado acepta registros');

-- 2 · Con un turno abierto en la línea, igual se registra un turno atrasado.
set role authenticated;
select public.abrir_turno(:'lin', :'pn', :'fact', :'jefe', '5287', '[]') ->> 'turno_id' as tn \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lin', :'pa', :'f5', :'jefe', '5287', '[]'))
  is not null, 'el mismo turno no se registra dos veces');
select public.abrir_turno(:'lin', :'pb', :'f5', :'jefe', '5287', '[]', false, 'Faltó cargar el turno B') ->> 'estado' as rb \gset
select pg_temp.verificar(:'rb' = 'ok', 'un turno atrasado no choca con el turno abierto de la línea');
-- Más allá del plazo, producción no lo registra; el administrador sí.
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L, false, %L)', :'lin', :'pv', :'f30', :'jefe', '5287', '[]', 'Muy atrasado'))
  like '%terminó hace más de 24 horas: solo el administrador%', 'producción no registra un turno de hace más de 24 h');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lin', :'pv', :'f30', :'jefe', '5287', '[]', false, 'Registro del administrador') ->> 'estado' as rv \gset
reset role;
select pg_temp.verificar(:'rv' = 'ok', 'el administrador registra un turno atrasado de hasta 7 días');

-- 3 · Un turno abierto acepta registros hasta fin + 24 h (antes 2 h).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en) values (:'lin2', :'f5', :'pc', :'jefe', now() - interval '10 hours') returning id as tc \gset
select pg_temp.verificar((select public.turno_rechaza_eventos(t) is null from public.turnos_planta t where id = :'tc'), 'abierto, terminó hace 5 h: acepta registros');
delete from public.turnos_planta where id = :'tc';
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en) values (:'lin2', :'f30', :'pw', :'jefe', now() - interval '35 hours') returning id as tw \gset
select pg_temp.verificar((select public.turno_rechaza_eventos(t) like 'Este turno terminó a las __:__ y pasó el plazo de registros. Ciérrelo%' from public.turnos_planta t where id = :'tw'), 'abierto, terminó hace 30 h: ya no acepta');
update public.configuracion set valor = '48'::jsonb where clave = 'turnos_plazo_registro_h';
select pg_temp.verificar((select public.turno_rechaza_eventos(t) is null from public.turnos_planta t where id = :'tw'), 'con plazo de 48 h el mismo turno acepta registros');
update public.configuracion set valor = '24'::jsonb where clave = 'turnos_plazo_registro_h';
delete from public.turnos_planta where id = :'tw';

-- 4 · Corregir: producción dentro del plazo, el administrador siempre.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lin', :'f5', :'pc', :'jefe', now() - interval '10 hours', 'cerrado', now() - interval '4 hours', :'jefe') returning id as tcc \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lin', :'f30', :'pw', :'jefe', now() - interval '35 hours', 'cerrado', now() - interval '29 hours', :'jefe') returning id as tvc \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, aprobado_en, aprobado_por)
values (:'lin', :'f30', :'px', :'jefe', now() - interval '35 hours', 'aprobado', now() - interval '29 hours', :'jefe', now() - interval '20 hours', :'adm') returning id as tap \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.reabrir_turno(:'tcc', 'Faltó una merma del turno');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_turno(%L, %L)', :'tvc', 'Faltó una merma'))
  like 'Pasaron más de 24 horas desde el fin del turno: solo el administrador%', 'producción no corrige pasado el plazo');
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_turno(%L, %L)', :'tap', 'Faltó una merma'))
  like '%ya está aprobado: solo el administrador%', 'producción no corrige un turno aprobado');
select public.terminar_correccion(:'tcc');
reset role;
select pg_temp.verificar((select estado = 'cerrado' and reabierto_por = :'pro' and correccion_hasta <= now() from public.turnos_planta where id = :'tcc'), 'producción corrigió y terminó la corrección');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.reabrir_turno(%L, %L)', :'tcc', 'Revisar mermas')) like 'Solo el administrador%', 'gerencia no corrige');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.reabrir_turno(:'tap', 'Corrección del administrador');
reset role;
select pg_temp.verificar((select estado = 'cerrado' and aprobado_en is null from public.turnos_planta where id = :'tap'), 'el administrador corrige un turno aprobado y antiguo');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.abrir_turno(uuid,uuid,date,uuid,text,jsonb,boolean,text)', 'execute')
  and not has_function_privilege('anon', 'public.turnos_plazo_registro()', 'execute'), 'anon no ejecuta las funciones');
select pg_temp.verificar(not exists (select 1 from pg_proc where proname = 'abrir_turno' and pronargs = 7), 'la versión anterior de abrir_turno ya no existe');
