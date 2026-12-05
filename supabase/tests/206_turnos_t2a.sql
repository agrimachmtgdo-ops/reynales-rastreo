-- Control de producción · T2a: entrega del turno (recibe al abrir), reabrir como corrección de
-- 2 horas, firma vigente de 30 minutos, desbloqueo del PIN y lote con año (hallazgos 20, 29, 31).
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

insert into auth.users (email) values ('adm206@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab206@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro206@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com206@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
select to_char(:'f_actual'::date, 'YYMMDD') as aammdd \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T2a actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 97) returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('T2a previo', '00:00', '06:00', 98) returning id as pl_prev \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 206', 'terminado', 'HZ', true, 90) returning id as prod \gset
insert into public.productos (nombre, tipo_material) values ('Soya 206', 'materia_prima') returning id as soya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_e', 'Línea 206 E', 97, true, :'prod') returning id as le \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_f', 'Línea 206 F', 98, true, :'prod') returning id as lf \gset
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'le', 'Medidor 206', true) returning id as eq \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-206', 'Silo 206', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'soya', 'S206-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 30000, :'silo') returning id as lote_s \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_s', 'recepcion', 30000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 206', '5931', true) as jefe \gset
select public.guardar_jefe_turno(null, 'Jefa 206', '7140', true) as jefa \gset
reset role;

-- Turnos anteriores ya cerrados: E hace 5 horas (se entrega), F hace 30 horas (ya no).
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, novedades)
values (:'le', :'f_actual', :'pl_prev', :'jefe', now() - interval '8 hours', 'cerrado', now() - interval '5 hours', :'jefe', 'Ruido en extrusora 206')
returning id as t_prev \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lf', :'f_actual'::date - 2, :'pl_prev', :'jefe', now() - interval '34 hours', 'cerrado', now() - interval '30 hours', :'jefe');

-- ---------------------------------------------------------------------------
-- 20 · Recibir la línea al abrir
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '7140', '[{"equipo_id":"%s","lectura":1000}]')$$,
  :'le', :'pl', :'f_actual', :'jefa', :'eq')) like 'Marque «Leí las novedades%', 'sin recibir la línea no se abre el turno');
select public.abrir_turno(:'le', :'pl', :'f_actual', :'jefa', '7140', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'lectura', 1000)), true) ->> 'turno_id' as t2 \gset
select public.abrir_turno(:'lf', :'pl', :'f_actual', :'jefe', '5931', '[]') ->> 'estado' as abre_f \gset
reset role;
select pg_temp.verificar((select recibido_por = :'jefa' and recibido_en > now() - interval '1 minute' from public.turnos_planta where id = :'t_prev'),
  'el turno anterior queda «recibido» por la jefa que abrió');
select pg_temp.verificar(:'abre_f' = 'ok', 'un turno cerrado hace más de 24 horas no se recibe');

-- ---------------------------------------------------------------------------
-- 31 · Firma vigente y lote con año
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 10000, 'silo_id', :'silo', 'clase', 'materia_prima'));
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefa', 'pin', '7140')) as r1 \gset
select :'r1'::jsonb ->> 'firma' as firma \gset
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefa', 'firma', :'firma')) ->> 'estado' as r2 \gset
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefa', 'firma', 'no-vale')) ->> 'estado' as r3 \gset
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefe', 'firma', :'firma')) ->> 'estado' as r4 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'ok' and length(:'firma') = 48
  and (:'r1'::jsonb ->> 'vence')::timestamptz between now() + interval '29 minutes' and now() + interval '31 minutes',
  'con el PIN correcto se entrega una firma de 30 minutos');
select pg_temp.verificar(:'r1'::jsonb ->> 'codigo' = 'HZ-' || :'aammdd' || '-01', 'el lote nuevo lleva el año: PREFIJO-AAMMDD-NN');
select pg_temp.verificar(:'r2' = 'ok', 'con la firma vigente se envasa sin PIN');
select pg_temp.verificar(:'r3' = 'firma_vencida', 'una firma falsa sin PIN pide el PIN');
select pg_temp.verificar(:'r4' = 'firma_vencida', 'la firma es del jefe que firmó, no de otro');
select pg_temp.verificar((select pin_intentos = 0 from public.jefes_turno where id = :'jefa'), 'pedir el PIN por firma vencida no cuenta como intento fallido');
select pg_temp.verificar((select count(*) = 0 from public.firmas_jefe where token_hash = :'firma'), 'la firma no se guarda en claro');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefa', 'firma', :'firma')) ->> 'estado' as r5 \gset
select pg_temp.verificar(pg_temp.error_de('select * from public.firmas_jefe') is not null, 'nadie lee la tabla de firmas');
reset role;
select pg_temp.verificar(:'r5' = 'firma_vencida', 'la firma vale solo para el usuario (navegador) que la obtuvo');
update public.firmas_jefe set vence_en = now() - interval '1 minute';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 10, 'jefe_id', :'jefa', 'firma', :'firma')) ->> 'estado' as r6 \gset
reset role;
select pg_temp.verificar(:'r6' = 'firma_vencida', 'pasados los 30 minutos se pide de nuevo el PIN');
select pg_temp.verificar((select count(*) = 2 from public.eventos_turno where turno_id = :'t2' and tipo = 'envasado'), 'solo se registraron los 2 envasados firmados');

-- ---------------------------------------------------------------------------
-- 29 · Reabrir = corrección de 2 horas
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefa', '7140', 'Todo normal', jsonb_build_array(jsonb_build_object('equipo_id', :'eq', 'lectura', 1500))) ->> 'estado' as cierre \gset
reset role;
select pg_temp.verificar(:'cierre' = 'ok', 'el turno se cierra');
-- Cerrado hace 3 horas: ya no admite registros.
update public.turnos_planta set cerrado_en = now() - interval '3 hours' where id = :'t2';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"tarde"}')$$, :'t2', gen_random_uuid()))
  like 'Pasaron más de 2 horas desde el cierre%', 'un turno cerrado hace más de 2 horas no admite registros');
reset role;
-- La línea ya tiene el turno siguiente abierto: aun así se puede reabrir para corregir.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en)
values (:'le', :'f_actual'::date - 1, :'pl_prev', :'jefe', now());

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_turno('%s', 'Faltó un consumo')$$, :'t2')) like 'Solo el administrador o gerencia%',
  'comercial no reabre');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select public.reabrir_turno(:'t2', 'Faltó un consumo del silo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_turno('%s', 'Otra vez')$$, :'t2')) like 'El turno ya está en corrección%',
  'no se reabre dos veces mientras dura la corrección');
reset role;
select pg_temp.verificar((select estado = 'cerrado' and jefe_cierre_id = :'jefa' and correccion_hasta between now() + interval '119 minutes' and now() + interval '121 minutes'
  from public.turnos_planta where id = :'t2'), 'reabrir deja el turno cerrado, con su firma, en corrección por 2 horas');
select pg_temp.verificar((select lectura = 1500 from public.lecturas_energia_turno where turno_id = :'t2' and momento = 'cierre'),
  'la lectura final de energía se conserva');
select pg_temp.verificar((select count(*) = 1 from public.turnos_planta where linea_id = :'le' and estado = 'abierto'),
  'la línea sigue con su turno abierto mientras se corrige el anterior');

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Consumo corregido')) ->> 'estado' as corr \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'t2')) like 'El turno está en corrección%',
  'un turno en corrección no se aprueba');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format($$select public.terminar_correccion('%s')$$, :'t2')) like 'Solo planta%', 'comercial no termina la corrección');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
select public.terminar_correccion(:'t2');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"tarde"}')$$, :'t2', gen_random_uuid()))
  is not null, 'al terminar la corrección ya no admite registros');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select public.aprobar_turno(:'t2');
reset role;
select pg_temp.verificar(:'corr' = 'ok', 'durante la corrección se registra en el turno cerrado');
select pg_temp.verificar((select estado = 'aprobado' from public.turnos_planta where id = :'t2'), 'terminada la corrección, producción aprueba');

-- Reabrir un turno aprobado: vuelve a «por aprobar» en corrección.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.reabrir_turno(:'t2', 'Revisar la humedad');
reset role;
select pg_temp.verificar((select estado = 'cerrado' and aprobado_en is null and correccion_hasta > now() from public.turnos_planta where id = :'t2'),
  'un turno aprobado reabierto vuelve a «por aprobar» en corrección');

-- ---------------------------------------------------------------------------
-- 31 · Desbloquear el PIN
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t2', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 1, 'jefe_id', :'jefe', 'pin', '0000')) ->> 'estado' from generate_series(1, 5);
reset role;
select pg_temp.verificar((select pin_bloqueado_hasta > now() from public.jefes_turno where id = :'jefe'), 'cinco PIN errados bloquean al jefe');
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.desbloquear_pin_jefe('%s')$$, :'jefe')) like 'Solo producción o el administrador%',
  'comercial no desbloquea el PIN');
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
select public.desbloquear_pin_jefe(:'jefe');
reset role;
select pg_temp.verificar((select pin_bloqueado_hasta is null and pin_intentos = 0 and pin_desbloqueado_por = :'pro' and pin_desbloqueado_en > now() - interval '1 minute'
  from public.jefes_turno where id = :'jefe'), 'producción desbloquea y queda quién y cuándo');

-- Permisos
select pg_temp.verificar(not has_function_privilege('anon', 'public.terminar_correccion(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.desbloquear_pin_jefe(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.abrir_turno(uuid, uuid, date, uuid, text, jsonb, boolean)', 'execute')
  and not has_function_privilege('authenticated', 'public.verificar_firma_jefe(uuid, text, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.turno_por_recibir(uuid)', 'execute'), 'anon no entra; la firma y la entrega solo desde funciones');

create table public._prueba_t2a as select :'t2'::uuid as turno, :'t_prev'::uuid as previo;
