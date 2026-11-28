-- Reportes · R1: metas editables.
\set QUIET on
\pset tuples_only on
\pset format unaligned

create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then
    raise exception 'FALLÓ: %', mensaje;
  end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon;

insert into auth.users (email) values ('adm102@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ger102@reynales.test') returning id as ger \gset
insert into auth.users (email) values ('nadie102@reynales.test') returning id as nadie \gset
update public.usuarios set activo = true, rol = 'administrador' where id = :'adm';
update public.usuarios set activo = true, rol = 'gerencia' where id = :'ger';

set role authenticated;

select pg_temp.como(:'ger') \g /dev/null
select pg_temp.verificar((public.metas_reportes() ->> 'puntualidad_pct')::numeric = 90, 'meta de puntualidad por defecto 90 %');
select pg_temp.verificar((public.metas_reportes() ->> 'expedientes_pct')::numeric = 100, 'meta de expedientes por defecto 100 %');
select pg_temp.verificar((public.metas_reportes() ->> 'senal_pct')::numeric = 80, 'meta de señal por defecto 80 %');
select pg_temp.verificar((public.metas_reportes() ->> 'otif_pct')::numeric = (select (valor #>> '{}')::numeric from public.configuracion where clave = 'otif_meta_pct'),
  'la meta de OTIF es la misma que usa cumplimiento');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_reportes(90, 90, 100, 80)') like '%Solo el administrador%', 'gerencia no cambia las metas');

select pg_temp.como(:'nadie') \g /dev/null
select pg_temp.verificar(pg_temp.error_de('select public.metas_reportes()') like '%Solo el personal%', 'una cuenta sin activar no ve las metas');

select pg_temp.como(:'adm') \g /dev/null
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_reportes(40, 90, 100, 80)') like '%OTIF%', 'rechaza meta de OTIF fuera de rango');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_reportes(90, 101, 100, 80)') like '%puntualidad%', 'rechaza meta de puntualidad fuera de rango');
select pg_temp.verificar(pg_temp.error_de('select public.fijar_metas_reportes(90, 90, null, 80)') like '%expedientes%', 'rechaza meta de expedientes vacía');
select public.fijar_metas_reportes(92, 85, 98, 75) \g /dev/null
select pg_temp.verificar(public.metas_reportes() = '{"otif_pct": 92, "puntualidad_pct": 85, "expedientes_pct": 98, "senal_pct": 75}'::jsonb, 'el administrador cambia las cuatro metas');
select pg_temp.verificar((public.ajustes_cumplimiento() ->> 'meta_pct')::numeric = 92, 'cumplimiento ve la nueva meta de OTIF');
select public.fijar_metas_reportes(95, 90, 100, 80) \g /dev/null

reset role;
select set_config('request.jwt.claims', '', false) \g /dev/null
