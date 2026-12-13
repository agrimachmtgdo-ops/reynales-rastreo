-- Turnos · E0: quien registró un turno no lo aprueba, salvo el ADMINISTRADOR con motivo («Aprobación propia»).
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

insert into auth.users (email) values ('adm442@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro442@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('otro442@reynales.test') returning id as otro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id in (:'pro', :'otro');

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Soya 442', 'terminado', 'YQ', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_cuatro_cuatro_dos', 'Línea 442', 442, false, :'prod') returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T442', '00:00', '06:00', 442, :'lin') returning id as pl \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-442', 'Silo 442', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos)
values (:'prod', 'YQ-442', current_date - 1, 'granel', 'liberado', 1000) returning id as lote \gset
select id as motivo from public.motivos_planta where activo limit 1 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 442', '5442', true) as jefe \gset
reset role;

-- Tres turnos cerrados y dentro de la tolerancia (1 %): A lo abrió producción, B y C el administrador.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por)
values (:'lin', current_date - 5, :'pl', :'jefe', now() - interval '128 hours', 'cerrado', now() - interval '122 hours', :'jefe', :'pro') returning id as ta \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por)
values (:'lin', current_date - 4, :'pl', :'jefe', now() - interval '104 hours', 'cerrado', now() - interval '98 hours', :'jefe', :'adm') returning id as tb \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, abierto_por)
values (:'lin', current_date - 3, :'pl', :'jefe', now() - interval '80 hours', 'cerrado', now() - interval '74 hours', :'jefe', :'otro') returning id as tc \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase) values
  (:'ta', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima'),
  (:'tb', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima'),
  (:'tc', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima');
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino) values
  (:'ta', gen_random_uuid(), 'merma', 20, :'motivo', 'descarte'),
  (:'tb', gen_random_uuid(), 'merma', 20, :'motivo', 'descarte'),
  (:'tc', gen_random_uuid(), 'merma', 20, :'motivo', 'descarte');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, lote_id, jefe_id) values
  (:'ta', gen_random_uuid(), 'envasado', 970, :'prod', 'granel', :'lote', :'jefe'),
  (:'tb', gen_random_uuid(), 'envasado', 970, :'prod', 'granel', :'lote', :'jefe'),
  (:'tc', gen_random_uuid(), 'envasado', 970, :'prod', 'granel', :'lote', :'jefe');
-- Cada evento lo anotó quien abrió el turno; en C el administrador también anotó la merma
-- (registrar un evento cuenta como registrar el turno).
update public.eventos_turno e set registrado_por = t.abierto_por from public.turnos_planta t where t.id = e.turno_id and t.id in (:'ta', :'tb', :'tc');
update public.eventos_turno set registrado_por = :'adm' where turno_id = :'tc' and tipo = 'merma';
set session_replication_role = origin;

-- Producción no aprueba lo que registró: el mensaje es el real (no «la sesión venció»).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'ta', 'Lo reviso yo mismo')) like 'Usted registró este turno: lo aprueba otra persona%', 'producción no aprueba su propio turno, ni con motivo');
reset role;
select pg_temp.verificar((select estado = 'cerrado' from public.turnos_planta where id = :'ta'), 'A sigue por aprobar');

-- El administrador aprueba lo que registró, solo con motivo.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tb')) like 'Usted registró este turno: escriba el motivo%', 'el administrador sin motivo no aprueba su propio turno');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'tb', 'ok')) like 'Usted registró este turno: escriba el motivo%', 'un motivo de menos de 5 letras no alcanza');
select public.aprobar_turno(:'tb', 'Jefe de turno ausente: registré con sus datos');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L)', :'tc')) like 'Usted registró este turno%', 'anotar un evento también cuenta como registrar el turno');
select public.aprobar_turno(:'tc', 'Corregí una merma del turno');
-- Un turno ajeno y dentro de la tolerancia se aprueba sin motivo, como antes.
select public.aprobar_turno(:'ta');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'adm' and not aprobado_fuera_tolerancia and motivo_aprobacion = 'Jefe de turno ausente: registré con sus datos' from public.turnos_planta where id = :'tb'), 'B aprobado por el administrador con su motivo');
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial where turno_id = :'tb' and accion = 'aprobado_con_motivo' and motivo = 'Aprobación propia: Jefe de turno ausente: registré con sus datos' and usuario_id = :'adm'), 'el historial dice «Aprobación propia»');
select pg_temp.verificar((select estado = 'aprobado' and motivo_aprobacion is null from public.turnos_planta where id = :'ta'), 'A (ajeno, dentro de la tolerancia) aprobado sin motivo');
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial where turno_id = :'ta' and accion = 'aprobado' and motivo is null), 'el historial de A es una aprobación simple');

-- Permisos.
select pg_temp.verificar(not has_function_privilege('anon', 'public.aprobar_turno(uuid,text)', 'execute') and has_function_privilege('authenticated', 'public.aprobar_turno(uuid,text)', 'execute'), 'anon no aprueba; authenticated sí ejecuta');
