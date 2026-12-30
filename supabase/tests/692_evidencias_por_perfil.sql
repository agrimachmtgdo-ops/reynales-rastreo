-- Quién lee cada carpeta de evidencias del depósito «erp». Datos inventados; se deshace todo.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(c boolean, m text) returns void language plpgsql as $$ begin if not coalesce(c, false) then raise exception 'FALLÓ: %', m; end if; raise notice 'ok - %', m; end $$;
create temp table gente (quien text primary key, id uuid); grant select on gente to authenticated;
create function pg_temp.persona(p text, p_perfiles text[], p_cargo text default null) returns void language plpgsql as $$
declare v uuid;
begin
  insert into auth.users (email) values (p || '@evidencias692.test') returning id into v;
  update public.usuarios set activo = true, nombre = 'Persona ' || p, perfiles = p_perfiles where id = v;
  if p_cargo is not null then insert into public.erp_cargos (usuario_id, cargo) values (v, p_cargo); end if;
  insert into gente values (p, v);
end $$;
delete from public.erp_cargos where cargo = 'gerente_general';
select pg_temp.persona('contadora', '{tesoreria}', 'contadora'), pg_temp.persona('auxiliar', '{tesoreria}', 'auxiliar_adm'), pg_temp.persona('porteria', '{porteria}'), pg_temp.persona('almacen', '{almacen}'),
       pg_temp.persona('gerencia', '{gerencia}', 'gerente_general'), pg_temp.persona('admin', '{administrador}'), pg_temp.persona('comercial', '{comercial}') \g /dev/null
insert into storage.objects (bucket_id, name) select 'erp', c || '/692.pdf' from unnest('{salidas,excepciones-calidad,evidencias-turno,turnos-excepcion,recepciones,extractos,facturas}'::text[]) c;
create function pg_temp.ve(p text) returns text language plpgsql as $$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', (select id from gente where quien = p), 'role', 'authenticated')::text, true);
  set local role authenticated;
  select string_agg(split_part(name, '/', 1), ',' order by name) into v from storage.objects where bucket_id = 'erp' and name like '%/692.pdf';
  reset role;
  return coalesce(v, '');
end $$;
select pg_temp.verificar(pg_temp.ve('contadora') = 'extractos,facturas,recepciones,turnos-excepcion', 'la contadora conserva lo de Finanzas y no lee evidencias de Portería, Calidad ni del turno: ' || pg_temp.ve('contadora'));
select pg_temp.verificar(pg_temp.ve('auxiliar') = pg_temp.ve('contadora'), 'el auxiliar administrativo, igual');
select pg_temp.verificar(pg_temp.ve('porteria') = 'salidas', 'Portería lee solo las salidas: ' || pg_temp.ve('porteria'));
select pg_temp.verificar(pg_temp.ve('almacen') like '%excepciones-calidad%salidas%' and pg_temp.ve('almacen') not like '%extractos%', 'Almacén lee salidas y excepciones, no extractos: ' || pg_temp.ve('almacen'));
select pg_temp.verificar(pg_temp.ve('gerencia') = 'evidencias-turno,excepciones-calidad,extractos,facturas,recepciones,salidas,turnos-excepcion', 'Gerencia lee todas: ' || pg_temp.ve('gerencia'));
select pg_temp.verificar(pg_temp.ve('admin') like '%evidencias-turno,excepciones-calidad,extractos,facturas,recepciones,salidas%', 'el administrador también: ' || pg_temp.ve('admin'));
select pg_temp.verificar(pg_temp.ve('comercial') = '', 'Comercial no lee ninguna: ' || pg_temp.ve('comercial'));
rollback;
