-- RR1: metas de los reportes de recepciones (lectura para el personal, cambio solo del administrador).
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
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.como(uuid), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email, raw_user_meta_data) values ('adm236@reynales.test', '{"nombre": "Admin RR1"}') returning id as adm \gset
insert into auth.users (email, raw_user_meta_data) values ('pro236@reynales.test', '{"nombre": "Producción RR1"}') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

select pg_temp.verificar((select count(*) from public.configuracion where clave like 'meta_recepcion_%') = 4, 'cuatro claves de metas de recepción');

set role authenticated;
select pg_temp.como(:'pro');
select pg_temp.verificar((public.metas_recepcion() ->> 'grado')::numeric = 97
  and (public.metas_recepcion() ->> 'rechazos_pct')::numeric = 2
  and (public.metas_recepcion() ->> 'condicion_pct')::numeric = 5
  and (public.metas_recepcion() ->> 'planta_min')::numeric = 45, 'producción lee las metas iniciales 97 / 2 / 5 / 45');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_recepcion(95, 3, 6, 60)') like '%Solo el administrador%', 'producción no cambia las metas');

select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_recepcion(40, 3, 6, 60)') like '%entre 50 y 100%', 'grado fuera de rango se rechaza');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_recepcion(95, 101, 6, 60)') like '%entre 0 y 100%', 'rechazos fuera de rango se rechaza');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_recepcion(95, 3, 6, 2)') like '%entre 5 y 1.440%', 'minutos fuera de rango se rechaza');
select public.fijar_metas_recepcion(95.5, 3, 6, 60);
select pg_temp.verificar((public.metas_recepcion() ->> 'grado')::numeric = 95.5 and (public.metas_recepcion() ->> 'planta_min')::numeric = 60, 'el administrador cambia las metas');
select public.fijar_metas_recepcion(97, 2, 5, 45);
reset role;

set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.metas_recepcion()') like '%permission denied%', 'anon no ve las metas');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.fijar_metas_recepcion(numeric, numeric, numeric, numeric)', 'execute'), 'anon no puede fijar metas');
