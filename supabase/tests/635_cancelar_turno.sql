-- Cancelar un turno abierto por error (20280813000100): quién puede, con qué motivo, qué lo impide, qué libera y qué deja de contar.
-- Datos ficticios; todo se deshace.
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
create function pg_temp.como(u uuid) returns void language plpgsql as $$ begin perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false); end $$;
grant execute on function pg_temp.como(uuid), pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

begin;
insert into auth.users (email) values ('tab635@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro635@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('ger635@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('adm635@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, nombre = 'Tableta 635', perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, nombre = 'Producción 635', perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, nombre = 'Gerencia 635', perfiles = '{gerencia}' where id = :'ger';
update public.usuarios set activo = true, nombre = 'Administrador 635', perfiles = '{administrador}' where id = :'adm';
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias) values ('Soya 635', 'terminado', 'YC', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, registro_consumo, cierre_dia_desde)
values ('cancelar_prueba', 'Soya 635', 635, false, :'prod', 'dia', current_date + 5) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'lin', 'Medidor 635', true) returning id as eq \gset
insert into public.trabajadores (nombre, linea_id) values ('Operador 635', :'lin') returning id as w1 \gset
select id as motivo from public.motivos_planta where tipo = 'merma' limit 1 \gset
select pg_temp.como(:'adm'); set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 635', '6351', true) as jefe \gset
reset role;

-- El turno en curso empezó hace una hora y dura cuatro; el anterior terminó hace una hora y nadie lo recibió.
select date_trunc('hour', now() at time zone 'America/La_Paz') - interval '1 hour' as ini \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('En curso 635', :'ini'::timestamp::time, (:'ini'::timestamp + interval '4 hours')::time, 2, :'lin') returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Anterior 635', (:'ini'::timestamp - interval '4 hours')::time, :'ini'::timestamp::time, 1, :'lin') returning id as pa \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, abierto_por, estado, cerrado_en, jefe_cierre_id, hora_inicio, hora_fin)
select :'lin', (:'ini'::timestamp - interval '4 hours')::date, :'pa', :'jefe', now() - interval '6 hours', :'tab', 'cerrado', now() - interval '70 minutes', :'jefe', hora_inicio, hora_fin
  from public.turnos_plantilla where id = :'pa' returning id as previo \gset
select :'ini'::timestamp::date as fecha \gset
create function pg_temp.foto() returns text language sql security definer as $$
  select md5(concat_ws('#', (select count(*) || ':' || coalesce(sum(kg), 0) from public.movimientos_lote), (select count(*) || ':' || coalesce(sum(saldo_kg), 0) from public.lotes_producidos))) $$;
grant execute on function pg_temp.foto() to authenticated;
select pg_temp.foto() as foto0 \gset

-- 1. Se abre por error, con personal, lectura de energía y borrador de mermas.
select pg_temp.como(:'tab'); set role authenticated;
select public.abrir_turno(:'lin', :'pl', :'fecha', :'jefe', '6351', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'lectura', 100)), true) ->> 'turno_id' as t \gset
select public.fijar_personal_turno(:'t', null, jsonb_build_array(jsonb_build_object('trabajador', :'w1', 'rol', 'jefe'))) \gset
reset role;
select pg_temp.verificar((select recibido_por = :'jefe' from public.turnos_planta where id = :'previo'), 'al abrir recibió el turno anterior');
insert into public.mermas_borrador_turno (turno_id, motivo_id, unidad, cantidad, registrado_por) values (:'t', :'motivo', 'bolsa', 5, :'tab');

-- 2. Quién y con qué motivo.
select pg_temp.como(:'tab'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', 'Se abrió para practicar')) like 'Solo producción o el administrador%', 'el usuario de planta no cancela');
select pg_temp.verificar((public.turno_cancelar_ver(:'t') ->> 'autorizado')::boolean = false, 'y la pantalla lo sabe');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', 'Se abrió para practicar')) like 'Solo producción o el administrador%', 'gerencia tampoco');
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', '  error   ')) like 'Escriba por qué se cancela%', 'motivo corto: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', repeat('a', 301))) like 'El motivo va hasta 300%', 'motivo muy largo: rechazado');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, null)', :'t')) like 'Escriba por qué se cancela%', 'sin motivo: rechazado');
reset role;

-- 3. Con un registro no se cancela: dice cuál, quién y a qué hora. Anulado, sí.
insert into public.eventos_turno (turno_id, uid, tipo, kg, destino, motivo_id, jefe_id, registrado_por) values (:'t', gen_random_uuid(), 'merma', 12.5, 'descarte', :'motivo', :'jefe', :'tab') returning id as ev \gset
select pg_temp.como(:'pro'); set role authenticated;
select public.turno_cancelar_ver(:'t') as ver \gset
select pg_temp.verificar((:'ver'::jsonb ->> 'autorizado')::boolean and jsonb_array_length(:'ver'::jsonb -> 'registros') = 1 and :'ver'::jsonb #>> '{registros,0,usuario}' = 'Tableta 635'
  and :'ver'::jsonb #>> '{registros,0,texto}' like 'Merma%12,5 kg' and :'ver'::jsonb ->> 'abierto_por' = 'Tableta 635', 'antes de cancelar se ve el registro y quién lo cargó');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', 'Se abrió para practicar')) like 'El turno tiene 1 registro: Merma%Tableta 635 a las %anúlelos primero%', 'con registros no se cancela y lo explica');
select pg_temp.verificar((select estado = 'abierto' from public.turnos_planta where id = :'t'), 'el turno sigue abierto');
select public.anular_evento_turno(:'ev', 'Registro de práctica') \gset
select pg_temp.verificar(public.cancelar_turno(:'t', '  Se abrió   para practicar ') ->> 'estado' = 'ok', 'anulado el registro, se cancela');
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t', 'Se abrió para practicar')) = 'El turno ya está cancelado.', 'doble envío: una sola cancelación');
-- 4. Desaparece de las pantallas y queda en la lista de cancelados.
select pg_temp.verificar(not exists (select 1 from public.turnos_planta where id = :'t'), 'las pantallas ya no lo leen');
select pg_temp.verificar((select count(*) = 1 and bool_and(motivo = 'Se abrió para practicar' and cancelado_por = 'Producción 635' and abierto_por = 'Tableta 635' and turno = 'En curso 635') from public.turnos_cancelados(:'fecha', :'fecha') where id = :'t'),
  'la lista de cancelados dice quién lo abrió, quién lo canceló y por qué');
reset role;
select pg_temp.verificar((select count(*) = 1 from public.turnos_historial where turno_id = :'t' and accion = 'cancelado' and usuario_id = :'pro' and motivo = 'Se abrió para practicar'), 'queda en la historia');
select pg_temp.verificar((select estado = 'cancelado' and cerrado_en is not null and jefe_cierre_id is null and jsonb_array_length(cancelacion_datos -> 'turno_personal') = 1
    and jsonb_array_length(cancelacion_datos -> 'lecturas_energia_turno') = 1 and jsonb_array_length(cancelacion_datos -> 'mermas_borrador_turno') = 1 from public.turnos_planta where id = :'t')
  and not exists (select 1 from public.turno_personal where turno_id = :'t') and not exists (select 1 from public.lecturas_energia_turno where turno_id = :'t'), 'el personal, la lectura y el borrador se guardan y dejan de contar');
select pg_temp.verificar((select recibido_por is null and recibido_en is null and estado = 'cerrado' from public.turnos_planta where id = :'previo'), 'el turno anterior vuelve a quedar por recibir');
select pg_temp.verificar(pg_temp.foto() = :'foto0', 'no movió ninguna existencia');

-- 5. Un turno cancelado no recibe registros ni cambios.
select pg_temp.como(:'pro'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L)', :'t', '{"tipo":"merma","kg":1,"uid":"00000000-0000-4000-8000-000000000635"}')) is not null, 'no admite registros');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_personal_turno(%L, null, %L)', :'t', jsonb_build_array(jsonb_build_object('trabajador', :'w1', 'rol', 'jefe')))) like 'El turno está cancelado%', 'ni personal');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L)', :'t', :'jefe', '6351', '[]')) is not null, 'ni se cierra');
select pg_temp.verificar(pg_temp.error_de(format('select public.devolver_turno(%L, %L)', :'t', 'Revise el envasado de hoy')) like 'El turno está cancelado%', 'ni se devuelve');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('insert into public.eventos_turno (turno_id, uid, tipo, kg, destino) values (%L, gen_random_uuid(), ''merma'', 1, ''descarte'')', :'t')) = 'El turno está cancelado: no admite registros.', 'ni por otra vía');
select pg_temp.verificar(pg_temp.error_de(format('update public.turnos_planta set estado = ''cerrado'' where id = %L', :'t')) like 'El turno está cancelado%', 'ni vuelve atrás');

-- 6. Libera la línea y el horario: el mismo turno se abre de nuevo.
select pg_temp.verificar(public.turno_por_recibir(:'lin') = :'previo', 'el que abre recibe otra vez el turno anterior');
select pg_temp.como(:'tab'); set role authenticated;
select public.abrir_turno(:'lin', :'pl', :'fecha', :'jefe', '6351', '[]', true) ->> 'turno_id' as t2 \gset
select pg_temp.verificar(:'t2' is not null and :'t2' <> :'t', 'el mismo turno se abre de nuevo');
reset role;

-- 7. Lo que cuenta turnos no ve el cancelado.
select pg_temp.como(:'adm'); set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.turnos_planta where linea_id = :'lin' and turno_id = :'pl'), 'un solo turno en la lista');
select pg_temp.verificar((select jsonb_array_length(public.balance_oficial(:'lin', :'fecha') -> 'turnos') = (select count(*) from public.turnos_planta where linea_id = :'lin' and fecha = :'fecha')), 'el balance del día no lo cuenta');
select pg_temp.verificar(public.turnos_produccion(:'fecha', :'fecha', :'lin')::text not like '%' || :'t' || '%' and public.mano_obra_turnos(:'fecha', :'fecha', :'lin')::text not like '%' || :'t' || '%'
  and public.cierre_dia_pesajes(:'lin', :'fecha')::text not like '%' || :'t' || '%' and public.balance_dia(:'fecha')::text not like '%' || :'t' || '%', 'ni el desempeño, la mano de obra o el cierre del día');
reset role;

-- 8. Quién cargó cada envasado y si fue fuera del horario.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, kg_producidos, unidades_producidas) values (:'prod', 'YC-635', :'fecha', 'saco_50', 'en_analisis', 3000, 60) returning id as lote \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, unidades, producto_id, presentacion, lote_id, jefe_id, registrado_por, registrado_en)
select :'t2', gen_random_uuid(), 'envasado', u * 50, u, :'prod', 'saco_50', :'lote', :'jefe', q, :'ini'::timestamp at time zone 'America/La_Paz' + d
  from (values (10, :'tab'::uuid, interval '2 hours'), (20, :'pro', interval '4 hours 29 minutes'), (30, :'pro', interval '9 hours')) x(u, q, d);
insert into public.eventos_turno (turno_id, uid, tipo, kg, destino, motivo_id, registrado_por, registrado_en)
values (:'t2', gen_random_uuid(), 'merma', 3, 'descarte', :'motivo', :'pro', :'ini'::timestamp at time zone 'America/La_Paz' + interval '9 hours');
set session_replication_role = origin;
select pg_temp.como(:'ger'); set role authenticated;
select pg_temp.verificar((select string_agg(usuario || ':' || fuera_de_horario, ',' order by registrado_en, fuera_de_horario desc) from public.turno_quien_registro(array[:'t2'::uuid]))
  = 'Tableta 635:false,Producción 635:false,Producción 635:true,Producción 635:false', 'usuario de cada registro; avisa solo el envasado cargado después del margen');
select pg_temp.verificar(pg_temp.error_de('select * from public.turno_registros_vigentes(gen_random_uuid())') like 'permission denied%', 'las funciones internas no se llaman desde fuera');
reset role;
update public.turnos_planta set registro_tardio = true where id = :'t2';
select pg_temp.como(:'ger'); set role authenticated;
select pg_temp.verificar((select not bool_or(fuera_de_horario) from public.turno_quien_registro(array[:'t2'::uuid])), 'un turno atrasado no se marca: siempre se registra después');
reset role;

-- 9. Un turno cerrado sin registros también se cancela; con el cierre o el parte del día hechos, o aprobado, no.
insert into public.cierres_dia_planta (uid, linea_id, fecha, estado, silo_id, jefe_id, envasado_kg, descarte_kg, his_ext_kg, reproceso_kg, salida_kg, mermas, turnos, lotes)
select gen_random_uuid(), :'lin', fecha, 'registrado', (select id from public.silos limit 1), :'jefe', 1, 0, 0, 0, 1, '[]', jsonb_build_array(id), '[]' from public.turnos_planta where id = :'previo' returning id as cierre \gset
select pg_temp.como(:'adm'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'previo', 'Nadie trabajó ese turno')) like 'El cierre del día % ya cuenta este turno%', 'con el cierre del día hecho no se cancela');
reset role;
delete from public.cierres_dia_planta where id = :'cierre';
insert into public.partes_diarios (fecha, estado, copia) select fecha, 'aprobado', '{}' from public.turnos_planta where id = :'previo' on conflict (fecha) do update set estado = 'aprobado';
select pg_temp.como(:'adm'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'previo', 'Nadie trabajó ese turno')) like 'El parte del % ya está aprobado%', 'con el parte aprobado no se cancela');
reset role;
delete from public.partes_diarios where fecha = (select fecha from public.turnos_planta where id = :'previo');
select pg_temp.como(:'adm'); set role authenticated;
select pg_temp.verificar(public.cancelar_turno(:'previo', 'Nadie trabajó ese turno') ->> 'estado' = 'ok', 'cerrado y sin registros: se cancela');
reset role;
select pg_temp.verificar((select recibido_por is not null and jefe_cierre_id is not null and cerrado_en < cancelado_en from public.turnos_planta where id = :'previo'), 'conserva quién lo cerró y quién lo recibió');
set session_replication_role = replica;
update public.turnos_planta set estado = 'aprobado', cerrado_en = now(), jefe_cierre_id = :'jefe', aprobado_en = now() where id = :'t2';
set session_replication_role = origin;
select pg_temp.como(:'adm'); set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cancelar_turno(%L, %L)', :'t2', 'Nadie trabajó ese turno')) like 'El turno ya está aprobado%', 'aprobado: no se cancela');
reset role;

-- 10. Los datos incompatibles no entran ni a mano.
select pg_temp.verificar(pg_temp.error_de(format('update public.turnos_planta set cancelado_en = now() where id = %L', :'t2')) like '%turnos_planta_cancelado%', 'cancelado_en exige el estado');
select pg_temp.verificar(not has_function_privilege('anon', 'public.cancelar_turno(uuid, text)', 'execute') and not has_function_privilege('anon', 'public.turnos_cancelados(date, date)', 'execute'), 'sin sesión no se llama nada');
rollback;
