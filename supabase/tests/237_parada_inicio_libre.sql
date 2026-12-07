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

insert into auth.users (email) values ('adm237@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab237@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro237@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com237@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('P237 actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias) values ('Harina 237', 'terminado', 'HN', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_par_libre', 'Línea 237', 99, true, :'prod') returning id as lc \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Falla 237', 1) returning id as m_par \gset
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Rechazo 237', 'descarte', 1) returning id as m_mer \gset

reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 237', '6437', true) as jefe \gset
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lc', :'pl', :'f_actual', :'jefe', '6437', '[]', true) ->> 'turno_id' as t \gset
reset role;
-- El turno se abrió hace 3 horas.
update public.turnos_planta set abierto_en = now() - interval '3 hours' where id = :'t';

select to_char((now() - interval '20 hours') at time zone 'America/La_Paz', 'HH24:MI') as h20h,
       to_char((now() - interval '19 hours') at time zone 'America/La_Paz', 'HH24:MI') as h19h,
       to_char((now() - interval '5 hours') at time zone 'America/La_Paz', 'HH24:MI') as h5h,
       to_char((now() - interval '4 hours') at time zone 'America/La_Paz', 'HH24:MI') as h4h,
       to_char((now() - interval '60 minutes') at time zone 'America/La_Paz', 'HH24:MI') as h60,
       to_char((now() + interval '30 minutes') at time zone 'America/La_Paz', 'HH24:MI') as hmas30 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Antes de abrir el turno: ahora entra (se anota al final del turno).
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par',
  'parada_tipo', 'no_planificada', 'inicio', :'h5h', 'fin', :'h4h')) ->> 'evento_id' as p1 \gset
-- 20 horas atrás (otro día): la última vez que el reloj marcó esa hora.
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada', 'motivo_id', :'m_par',
  'parada_tipo', 'planificada', 'inicio', :'h20h', 'fin', :'h19h')) ->> 'evento_id' as p2 \gset
-- Una hora apenas por delante de ahora es un error, no «ayer».
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L))$$, :'t', :'m_par', :'hmas30')) like 'La hora % es después de ahora%', 'inicio 30 min en el futuro no entra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h60', :'hmas30')) like '%después de ahora%', 'fin en el futuro no entra');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h5h', :'h60')) like 'Se cruza con la parada%', 'sigue sin cruzarse con otra');
reset role;

select pg_temp.verificar((select parada_inicio between now() - interval '5 hours 2 minutes' and now() - interval '4 hours 58 minutes'
                            and minutos between 59 and 61 from public.eventos_turno where id = :'p1'), 'parada antes de la apertura: hoy, 60 min');
select pg_temp.verificar((select parada_inicio between now() - interval '20 hours 2 minutes' and now() - interval '19 hours 58 minutes'
                            and minutos between 59 and 61 from public.eventos_turno where id = :'p2'), 'parada de hace 20 h: fecha correcta');
-- El OEE cuenta el turno desde la parada más temprana.
select pg_temp.verificar(((public.oee_turnos(array[:'t'::uuid]) ->> 'real_min')::numeric between 1195 and 1202), 'OEE: tiempo real desde la parada más temprana');
select pg_temp.verificar(((public.oee_turnos(array[:'t'::uuid]) ->> 'no_planificada_min')::numeric between 59 and 61), 'OEE: la parada antes de abrir cuenta entera');

-- Turno cerrado (corrección): el tope es el cierre.
update public.turnos_planta set estado = 'cerrado', cerrado_en = now() - interval '2 hours', jefe_cierre_id = :'jefe', correccion_hasta = now() + interval '1 hour' where id = :'t';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno(%L, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', %L, 'inicio', %L, 'fin', %L))$$, :'t', :'m_par', :'h4h', :'h60')) like '%después del cierre del turno%', 'en corrección el fin no pasa del cierre');
reset role;
