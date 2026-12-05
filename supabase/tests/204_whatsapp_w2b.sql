-- W2b WhatsApp: funciones de lectura de la bandeja (equipo, estado del turno y esperas).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
select id as isa from public.usuarios where nombre = 'Isabel Paredes' \gset
select id as ros from public.usuarios where nombre = 'Rosalia Martinez' \gset
select id as log from public.usuarios where nombre = 'Logística 201' \gset

-- Isabel (comercial) ve al equipo con nombres, pero no a logística.
select pg_temp.como(:'isa');
set role authenticated;
create temp table _eq as select * from public.wa_equipo();
create temp table _es as select public.wa_estado_bandeja() as e;
create temp table _esp as select * from public.wa_esperas();
create temp table _ult as select * from public.wa_ultimos_mensajes((select array_agg(id) from public.wa_conversaciones));
reset role;
select pg_temp.verificar((select count(*) >= 3 from _eq), 'el comercial ve al equipo que atiende');
select pg_temp.verificar((select bool_or(nombre = 'Rosalia Martinez') from _eq), 'con nombres');
select pg_temp.verificar(not exists (select 1 from _eq where nombre = 'Logística 201'), 'logística no aparece');
select pg_temp.verificar((select (e ->> 'escalar_min')::numeric = 45 from _es), 'estado: escala a los 45');
select pg_temp.verificar((select e ? 'responsable' and e ? 'yo_ausente' from _es), 'estado: turno y ausencia');
select pg_temp.verificar((select count(*) = (select count(*) from public.wa_conversaciones w
                                               where w.pendiente_desde is not null and not w.archivada
                                                 and (w.asignado_a = :'isa' or w.asignado_a is null))
                              from _esp), 'esperas: solo lo que Isabel puede ver');

select pg_temp.verificar((select count(*) = count(distinct conversacion_id) and count(*) > 0 from _ult), 'un último mensaje por conversación');
select pg_temp.verificar(not exists (select 1 from _ult u join public.wa_conversaciones w on w.id = u.conversacion_id
                                      where w.archivada or w.asignado_a not in (:'isa')), 'últimos: solo lo que Isabel ve');
select pg_temp.verificar((select bool_and(u.momento = (select max(m.momento) from public.wa_mensajes m where m.conversacion_id = u.conversacion_id and m.borrado_en is null)) from _ult u),
                         'es el más reciente');

-- Logística no ve nada.
select pg_temp.como(:'log');
set role authenticated;
select pg_temp.verificar(not exists (select 1 from public.wa_equipo()), 'logística: sin equipo');
select pg_temp.verificar(public.wa_estado_bandeja() is null, 'logística: sin estado');
select pg_temp.verificar(not exists (select 1 from public.wa_esperas()), 'logística: sin esperas');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.wa_equipo()', 'execute'), 'anon no lee el equipo');
drop table _eq, _es, _esp, _ult;
