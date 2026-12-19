-- Jefe de turno · J2c: devolver al jefe (12 h), lo del supervisor lo aprueba gerencia y alarmas de aprobación.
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

insert into auth.users (email) values ('pro543@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger543@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('jef543@reynales.test') returning id as jefu \gset
insert into auth.users (email) values ('log543@reynales.test') returning id as log \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'jefu';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
select valor as desde_antes from public.configuracion where clave = 'jefe_turno_j2c_desde' \gset
update public.configuracion set valor = to_jsonb(to_char(current_date - 10, 'YYYY-MM-DD')) where clave = 'jefe_turno_j2c_desde';
insert into public.lineas_planta (codigo, nombre, orden) values ('soya_jcuatro', 'Soya 543', 543) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Mañana 543', '07:00', '15:00', 1, :'lin') returning id as pl \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 543', '5431', true) as pin \gset
reset role;

-- t1: lo registró el jefe (perfil planta), cerrado hace 2 días. t2: lo abrió producción (supervisor), cerrado.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, jefe_cierre_id, cerrado_en)
values (:'lin', current_date - 3, :'pl', :'pin', now() - interval '3 days', 'cerrado', :'jefu', '07:00', '15:00', :'pin', now() - interval '2 days')
returning id as t1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, jefe_cierre_id, cerrado_en)
values (:'lin', current_date - 2, :'pl', :'pin', now() - interval '2 days', 'cerrado', :'pro', '07:00', '15:00', :'pin', now() - interval '30 hours')
returning id as t2 \gset
-- t3: anterior a la fecha de inicio de la regla, abierto por producción: no cuenta como «supervisor».
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, jefe_cierre_id, cerrado_en)
values (:'lin', current_date - 12, :'pl', :'pin', now() - interval '12 days', 'cerrado', :'pro', '07:00', '15:00', :'pin', now() - interval '12 days')
returning id as t3 \gset

-- 1. ¿Supervisor?
set role authenticated;
select pg_temp.verificar(not public.turno_por_supervisor(:'t1') and public.turno_por_supervisor(:'t2') and not public.turno_por_supervisor(:'t3'),
  'supervisor: solo el abierto por producción desde la fecha de la regla');

-- 2. Alarmas: sin aprobar a las 24 h (t1 y t2; t3 es anterior a la regla).
reset role;
select pg_temp.verificar((select count(*) from public.turnos_alarmas_fuentes(true) f where f.tipo = 'turno_sin_aprobar' and f.ref_id in (:'t1', :'t2', :'t3')) = 2,
  'turno sin aprobar a las 24 h: avisa (desde la fecha de la regla)');
select pg_temp.verificar((select detalle from public.turnos_alarmas_fuentes(true) f where f.tipo = 'turno_sin_aprobar' and f.ref_id = :'t2') like '%gerencia%',
  'el aviso del turno del supervisor dice que lo aprueba gerencia');

-- 3. Aprobar: producción no aprueba lo del supervisor; gerencia no aprueba lo del jefe.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno(%L, null)$$, :'t2')) like '%lo aprueba gerencia%',
  'producción no aprueba el turno del supervisor');
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno(%L, null)$$, :'t1')) like 'Gerencia aprueba solo%',
  'gerencia no aprueba el turno de un jefe');
select pg_temp.verificar(coalesce(pg_temp.error_de(format($$select public.aprobar_turno(%L, null)$$, :'t2')), '') not like '%gerencia%'
  and coalesce(pg_temp.error_de(format($$select public.aprobar_turno(%L, null)$$, :'t2')), '') not like 'Solo%',
  'gerencia pasa el control de permisos del turno del supervisor');
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno(%L, null)$$, :'t1')) like 'Solo producción%', 'logística no aprueba');

-- 4. Devolver al jefe.
select pg_temp.verificar(pg_temp.error_de(format($$select public.devolver_turno(%L, 'Falta la salida de Carlos')$$, :'t1')) like 'Solo producción%',
  'logística no devuelve');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.devolver_turno(%L, 'corto')$$, :'t1')) like '%al menos 10%', 'observación corta no');
select public.devolver_turno(:'t1', 'Falta registrar la salida de Carlos a las 17:00') as d \gset
reset role;
select pg_temp.verificar((select correccion_hasta between now() + interval '11 hours 59 minutes' and now() + interval '12 hours 1 minute'
                                 and devuelto_por = :'pro' and observacion_devolucion like 'Falta registrar%' from public.turnos_planta where id = :'t1'),
  'devuelto: 12 h para corregir, con quién y la observación');
select pg_temp.verificar(exists (select 1 from public.turnos_historial where turno_id = :'t1' and accion = 'devuelto'), 'queda en el historial');
select pg_temp.verificar(not exists (select 1 from public.turnos_alarmas_fuentes(true) f where f.tipo = 'turno_sin_aprobar' and f.ref_id = :'t1'),
  'en corrección no avisa «sin aprobar»');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.devolver_turno(%L, 'Otra observación larga')$$, :'t1')) like '%ya está en corrección%',
  'no se devuelve dos veces mientras está en corrección');
select set_config('request.jwt.claims', json_build_object('sub', :'jefu', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.devolver_turno(%L, 'Falta la salida de Carlos')$$, :'t2')) like 'Solo producción%',
  'el jefe no devuelve turnos');
reset role;

-- 5. Devuelto y venció el plazo sin terminar la corrección: avisa a producción.
update public.turnos_planta set correccion_hasta = now() - interval '1 minute' where id = :'t1';
select pg_temp.verificar(exists (select 1 from public.turnos_alarmas_fuentes(true) f where f.tipo = 'turno_devuelto_vencido' and f.ref_id like :'t1' || ':%'),
  'devuelto sin corregir en plazo: avisa');
insert into public.turnos_historial (turno_id, accion) values (:'t1', 'terminar_correccion');
select pg_temp.verificar(not exists (select 1 from public.turnos_alarmas_fuentes(true) f where f.tipo = 'turno_devuelto_vencido' and f.ref_id like :'t1' || ':%'),
  'terminó la corrección: no avisa');

-- Limpieza.
update public.configuracion set valor = :'desde_antes'::jsonb where clave = 'jefe_turno_j2c_desde';
delete from public.turnos_historial where turno_id in (:'t1', :'t2', :'t3');
delete from public.turnos_planta where id in (:'t1', :'t2', :'t3');
delete from public.jefes_turno where id = :'pin';
delete from public.turnos_plantilla where id = :'pl';
delete from public.lineas_planta where id = :'lin';
