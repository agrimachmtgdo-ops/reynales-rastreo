-- C5 · Tableta de planta sin señal: envasar, transferir y cerrar con el mismo identificador
-- se registran una sola vez aunque la tableta reintente.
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

insert into auth.users (email) values ('adm298@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab298@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date as hoy \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('C5 actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                     ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 89) returning id as pl \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 298', 'terminado', 'HQ', true, 90) returning id as prod \gset
select id as sub from public.productos where codigo = 'SP-PAR' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('c_cinco_a', 'Línea 298 A', 89, true, :'prod') returning id as la \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('c_cinco_b', 'Línea 298 B', 90, true, :'prod') returning id as lb \gset
insert into public.silos (codigo, nombre, tipo) values ('SP-298', 'Subproducto 298', 'silo') returning id as silo_sp \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 298', '2984', true) as jefe \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en)
values (:'la', :'hoy', :'pl', :'jefe', now() - interval '30 minutes') returning id as ta \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en)
values (:'lb', :'hoy', :'pl', :'jefe', now() - interval '30 minutes') returning id as tb \gset

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;

-- Envasar dos veces con el mismo uid (la tableta no supo si llegó): un solo registro.
select gen_random_uuid() as u_env \gset
select public.envasar_turno(:'ta', jsonb_build_object('uid', :'u_env', 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 20, 'jefe_id', :'jefe', 'pin', '2984')) ->> 'estado' as env1 \gset
select public.envasar_turno(:'ta', jsonb_build_object('uid', :'u_env', 'producto_id', :'prod', 'presentacion', 'saco_50',
  'unidades', 20, 'jefe_id', :'jefe', 'pin', '2984')) ->> 'estado' as env2 \gset
select pg_temp.verificar(:'env1' = 'ok' and :'env2' = 'repetido', 'envasar repetido con el mismo uid responde «repetido»');
select pg_temp.verificar((select count(*) = 1 from public.eventos_turno where uid = :'u_env'), 'el envasado repetido queda una sola vez');

-- Transferir dos veces con el mismo uid: un solo registro y el silo suma una vez.
select gen_random_uuid() as u_tr \gset
select public.transferir_subproducto(:'ta', jsonb_build_object('uid', :'u_tr', 'producto_id', :'sub', 'silo_id', :'silo_sp', 'kg', 250)) ->> 'estado' as tr1 \gset
select public.transferir_subproducto(:'ta', jsonb_build_object('uid', :'u_tr', 'producto_id', :'sub', 'silo_id', :'silo_sp', 'kg', 250)) ->> 'estado' as tr2 \gset
select pg_temp.verificar(:'tr1' = 'ok' and :'tr2' = 'repetido', 'transferir repetido con el mismo uid responde «repetido»');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 250 from public.eventos_turno where uid = :'u_tr'), 'la transferencia repetida queda una sola vez (250 kg)');

-- Cerrar con uid; el reintento con el mismo uid responde «ok» sin volver a cerrar.
select gen_random_uuid() as u_cie \gset
reset role;
insert into public.etapas_planta (linea_id, orden, nombre) values (:'la', 1, 'Tolva 298') returning id as et \gset
set role authenticated;
select public.cerrar_turno(:'ta', :'jefe', '2984', 'Todo normal', '[]', :'u_cie',
  jsonb_build_array(jsonb_build_object('etapa_id', :'et', 'kg', 300))) as c1 \gset
reset role;
select cerrado_en as cerrado1 from public.turnos_planta where id = :'ta' \gset
set role authenticated;
select pg_temp.verificar(:'c1'::jsonb ->> 'estado' = 'ok', 'el cierre con uid cierra el turno');
select public.cerrar_turno(:'ta', :'jefe', '2984', 'Todo normal', '[]', :'u_cie') as c2 \gset
select pg_temp.verificar(:'c2'::jsonb ->> 'estado' = 'ok' and (:'c2'::jsonb ->> 'repetido')::boolean, 'el reintento del mismo cierre responde ok (repetido)');
select public.cerrar_turno(:'ta', :'jefe', '', 'Todo normal', '[]', :'u_cie') ->> 'estado' as c3 \gset
select pg_temp.verificar(:'c3' = 'ok', 'el reintento no vuelve a pedir el PIN (ya se verificó)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno('%s', '%s', '2984', null, '[]', '%s')$$, :'ta', :'jefe', gen_random_uuid()))
  = 'El turno ya está cerrado.', 'otro cierre (uid distinto) sigue rechazado');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno('%s', '%s', '2984', null, '[]')$$, :'ta', :'jefe'))
  = 'El turno ya está cerrado.', 'sin uid se comporta como antes');
-- Cierre en cola que llega tarde (otro uid) con otro «en proceso»: se rechaza sin tocar nada.
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno('%s', '%s', '2984', null, '[]', '%s', '[{"etapa_id":"%s","kg":999}]')$$,
  :'ta', :'jefe', gen_random_uuid(), :'et')) = 'El turno ya está cerrado.', 'cierre tardío de otro equipo: rechazado');
reset role;
select pg_temp.verificar((select cerrado_en = :'cerrado1' and cierre_uid = :'u_cie' and novedades = 'Todo normal' from public.turnos_planta where id = :'ta'),
  'el reintento no cambia la hora de cierre');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 300 from public.en_proceso_turno where turno_id = :'ta' and momento = 'cierre'),
  'el «en proceso al cerrar» se guardó con el cierre y el cierre tardío no lo reescribió');

-- PIN equivocado: no cierra ni guarda el uid; luego cierra bien con el mismo uid.
set role authenticated;
select gen_random_uuid() as u_b \gset
select public.cerrar_turno(:'tb', :'jefe', '0000', null, '[]', :'u_b') ->> 'estado' as cb1 \gset
reset role;
select pg_temp.verificar(:'cb1' <> 'ok' and (select estado = 'abierto' and cierre_uid is null from public.turnos_planta where id = :'tb'),
  'con PIN equivocado no se cierra ni queda el uid');
set role authenticated;
select pg_temp.verificar(public.cerrar_turno(:'tb', :'jefe', '2984', null, '[]', :'u_b') ->> 'estado' = 'ok', 'con el PIN correcto cierra con el mismo uid');
reset role;

-- Permisos
select pg_temp.verificar(not has_function_privilege('anon', 'public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)', 'execute'), 'anon no cierra turnos');
select pg_temp.verificar(has_function_privilege('authenticated', 'public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)', 'execute'), 'el personal sí');
select pg_temp.verificar(to_regprocedure('public.cerrar_turno(uuid,uuid,text,text,jsonb)') is null
  and to_regprocedure('public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid)') is null, 'no quedan versiones anteriores (evita ambigüedad)');

