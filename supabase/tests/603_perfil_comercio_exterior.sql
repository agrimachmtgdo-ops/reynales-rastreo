-- Usuarios · Perfil «Comercio Exterior». Datos ficticios. Comprueba que va solo, que solo lo da el administrador, que no lee nada fuera de
-- Gestión documental (tabla por tabla y función por función), que ve únicamente las exportaciones que abrió o que se le asignaron, y que los
-- demás perfiles siguen igual. Todo dentro de una transacción que se deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return null; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
create function pg_temp.como(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated;

select pg_temp.verificar(not exists (select 1 from public.usuarios where 'comercio_exterior' = any (perfiles)) and not exists (select 1 from public.configuracion where clave = 'gd_comercio_exterior'), 'la migración no dio el perfil a nadie');
insert into auth.users (email) values ('gg603@reynales.test') returning id as gg \gset
insert into auth.users (email) values ('adm603@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('ven603@reynales.test') returning id as ven \gset
insert into auth.users (email) values ('comex603@reynales.test') returning id as cex \gset
insert into auth.users (email) values ('otrocomex603@reynales.test') returning id as cex2 \gset
insert into auth.users (email) values ('guardia603@reynales.test') returning id as por \gset
insert into auth.users (email) values ('conta603@reynales.test') returning id as con \gset
update public.usuarios set activo = true, nombre = 'Gerencia 603', perfiles = '{gerencia}' where id = :'gg';
update public.usuarios set activo = true, nombre = 'Administrador 603', perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, nombre = 'Vendedora 603', perfiles = '{comercial}' where id = :'ven';
update public.usuarios set activo = true, nombre = 'Guardia 603', perfiles = '{porteria}' where id = :'por';
update public.usuarios set activo = true, nombre = 'Contadora 603', perfiles = '{tesoreria}' where id = :'con';
insert into public.erp_cargos (usuario_id, cargo) values (:'gg', 'gerente_general'), (:'con', 'contadora') on conflict (usuario_id) do update set cargo = excluded.cargo;
update public.configuracion_modulos set activo = true where modulo = 'gestion_documental';

-- 1 · Quién lo da, y que va solo ------------------------------------------------------------------------------------------
select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.registrar_personal(''comex603@reynales.test'', ''Comex 603'', ''{comercio_exterior}''::text[])') like '42501%', 'solo el administrador da el perfil');
reset role; select pg_temp.como(:'adm'); set local role authenticated;
select public.registrar_personal('comex603@reynales.test', 'Comex 603', '{comercio_exterior}'::text[]);
select public.registrar_personal('otrocomex603@reynales.test', 'Otro comex 603', '{comercio_exterior}'::text[]);
reset role;
select pg_temp.verificar((select perfiles = '{comercio_exterior}' and activo from public.usuarios where id = :'cex'), 'el administrador registra una cuenta ficticia con el perfil');
select pg_temp.como(:'adm'); set local role authenticated;
select pg_temp.verificar((select bool_and(pg_temp.error_de(format('select public.guardar_personal(%L, ''Comex 603'', %L::text[], true)', :'cex', array['comercio_exterior', p])) like '%va solo%') from unnest(array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'tesoreria']) p), 'no se combina con ningún otro perfil');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_personal(%L, ''Contadora 603'', ''{comercio_exterior}''::text[], true)', :'con')) like '%cargo del ERP%', 'ni con un cargo del ERP');
reset role;
select pg_temp.verificar(pg_temp.error_de(format('update public.usuarios set perfiles = ''{comercio_exterior,gerencia}'' where id = %L', :'cex')) like '23514%', 'la tabla tampoco admite la combinación, aunque se escriba directo');
create function pg_temp.personal(p_perfil text, p_id uuid) returns boolean language plpgsql as $$
declare r boolean; begin update public.usuarios set perfiles = array[p_perfil] where id = p_id; perform pg_temp.como(p_id); r := public.es_personal(); return r; end $$;
savepoint perfiles;
select pg_temp.verificar((select string_agg(p, ' ' order by p) from unnest(array['administrador', 'logistica', 'comercial', 'almacen', 'produccion', 'gerencia', 'planta', 'tesoreria', 'porteria', 'comercio_exterior']) p where pg_temp.personal(p, :'ven')) = 'administrador almacen comercial gerencia logistica produccion tesoreria', 'los siete perfiles de personal siguen siéndolo; tableta, portería y Comercio Exterior no');
rollback to savepoint perfiles;

-- 2 · Expedientes ficticios: uno suyo, uno asignado, uno de otra persona de Comercio Exterior y uno nacional ---------------------------------------
insert into public.unidades_negocio (nombre, orden) values ('Planta 603', 903) returning id as pl \gset
insert into public.clientes (razon_social, pais, comercial_id) values ('Cliente ficticio 603', 'PE', :'ven') returning id as c1 \gset
select pg_temp.como(:'ven'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Asignado', 'unidad_id', :'pl', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as asi \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Sin asignar', 'unidad_id', :'pl', 'mercado', 'exportacion', 'pais', 'PE', 'cliente_id', :'c1')) as sin \gset
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Nacional', 'unidad_id', :'pl', 'mercado', 'nacional', 'cliente_id', :'c1')) as nac \gset
select public.gd_expediente_cambiar(:'asi', 1, jsonb_build_object('responsable_id', :'cex'), 'Pasa a Comercio Exterior');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_expediente_cambiar(%L, 1, %L, ''Venta local'')', :'nac', jsonb_build_object('responsable_id', :'cex'))) like '%no puede ver%', 'una venta nacional no se le puede asignar');
select pg_temp.verificar((select area = 'comercio_exterior' from public.gd_personas(:'asi') where id = :'cex') and not exists (select 1 from public.gd_personas(:'sin') where id = :'cex'), 'figura como Comercio Exterior solo donde puede ver');
reset role; select pg_temp.como(:'cex2'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'De la otra persona', 'unidad_id', :'pl', 'mercado', 'exportacion', 'pais', 'CL')) as otr \gset
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select public.gd_expediente_abrir(jsonb_build_object('titulo', 'Propio', 'unidad_id', :'pl', 'mercado', 'exportacion', 'pais', 'CO')) as pro \gset
select pg_temp.verificar((select string_agg(titulo, ', ' order by titulo) from public.gd_expedientes) = 'Asignado, Propio' and (public.gd_bandeja('{"estado":"todos"}') ->> 'total')::int = 2, 've solo las exportaciones que abrió o que se le asignaron');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.gd_requisitos_estado(%L)', :'otr')) like '42501%' and pg_temp.error_de(format('select * from public.gd_historial(%L)', :'sin')) like '42501%' and pg_temp.error_de(format('select public.gd_documento_crear(%L)', jsonb_build_object('expediente_id', :'nac', 'tipo', 'guia'))) like '42501%', 'no entra a una ajena, a una sin asignar ni a una nacional, tampoco por su dirección');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_expediente_abrir(%L)', jsonb_build_object('titulo', 'Venta local', 'unidad_id', :'pl', 'mercado', 'nacional'))) like '42501%' and pg_temp.error_de(format('select public.gd_expediente_cambiar(%L, 1, ''{"mercado":"nacional"}'', ''Cambio de mercado'')', :'pro')) like '42501%', 'no abre ventas nacionales ni convierte una exportación en venta nacional');
select pg_temp.verificar(pg_temp.error_de(format('select public.gd_expediente_cambiar(%L, 1, ''{"estado":"cerrado"}'', ''Terminado'')', :'pro')) like '42501%' and pg_temp.error_de('select public.gd_panel()') like '42501%' and pg_temp.error_de('select * from public.gd_comercio_exterior()') like '42501%' and not exists (select 1 from public.gd_requisitos where expediente_id is null)
  and pg_temp.error_de(format('select public.gd_requisito_ajustar((select id from public.gd_requisitos where expediente_id = %L and tipo = ''dex''), ''{"no_aplica":"No hace falta"}'')', :'pro')) like '42501%', 'no cierra, no exceptúa un obligatorio ni ve el panel o las reglas');
reset role; select pg_temp.como(:'gg'); set local role authenticated;
select pg_temp.verificar((select string_agg(nombre, ', ') from public.gd_comercio_exterior()) = 'Comex 603, Otro comex 603', 'la Gerencia ve quiénes llevan Comercio Exterior');

-- 3 · Fuera del módulo no lee nada: tabla por tabla y función por función ------------------------------------------------------------------------------
reset role;
create function pg_temp.lee() returns text[] language plpgsql as $$
declare t record; n bigint; r text[] := '{}';
begin
  for t in select c.oid::regclass as x from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p') and has_table_privilege('authenticated', c.oid, 'select') and c.relname <> 'spatial_ref_sys' and c.relname not in ('geometry_columns', 'geography_columns') order by 1 loop
    begin execute format('select count(*) from (select 1 from %s limit 1) x', t.x) into n; if n > 0 then r := r || t.x::text; end if; exception when others then null; end;
  end loop;
  return r;
end $$;
-- Llama a cada función que se puede llamar sin datos y anota las que contestan algo. Cada llamada se deshace.
create function pg_temp.contesta() returns text[] language plpgsql as $$
declare f record; n bigint; r text[] := '{}'; v text;
begin
  for f in select p.oid, p.proname, p.proretset, t.typname from pg_proc p join pg_type t on t.oid = p.prorettype where p.pronamespace = 'public'::regnamespace and p.prokind = 'f' and p.pronargs = p.pronargdefaults and has_function_privilege('authenticated', p.oid, 'execute')
              and t.typname not in ('trigger', 'event_trigger', 'void') and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e') order by 2 loop
    begin
      execute format('select count(*), left(string_agg(x::text, ''|''), 60) from (select * from public.%I() limit 5) x where x::text not in (''()'', ''(f)'', ''("{}")'', ''([])'')', f.proname) into n, v;
      raise exception 'deshacer %', n using errcode = 'P0DES';
    exception when sqlstate 'P0DES' then if n > 0 then r := r || f.proname::text; end if; when others then null; end;
  end loop;
  return r;
end $$;
grant execute on function pg_temp.lee(), pg_temp.contesta() to authenticated;
select pg_temp.como(:'adm'); set local role authenticated; select array_length(pg_temp.lee(), 1) as nadm \gset
reset role; select pg_temp.como(:'por'); set local role authenticated; select pg_temp.contesta() as fpor \gset
reset role; select pg_temp.como(:'cex'); set local role authenticated; select pg_temp.lee() as tcex, pg_temp.contesta() as fcex \gset
\echo '   tablas con datos que lee el administrador:' :nadm '· Comercio Exterior:' :tcex
\echo '   funciones sin datos que le contestan:' :fcex
select pg_temp.verificar(:nadm > 30 and not exists (select 1 from unnest(:'tcex'::text[]) x where x not like 'gd\_%' and x not in ('usuarios', 'empresa', 'unidades_negocio', 'configuracion_modulos', 'vl_plantas')), 'de las tablas y vistas con datos solo lee las del módulo, su propia cuenta, la empresa y las plantas');
select pg_temp.verificar((select count(*) = 1 and bool_and(id = :'cex') from public.usuarios), 'de los usuarios, solo su propia fila');
select pg_temp.verificar(not exists (select 1 from unnest(:'fcex'::text[]) x where x not like 'gd\_%' and x <> all (:'fpor'::text[])), 'ninguna función del ERP le contesta algo que no le conteste ya a la cuenta de Portería, que está aislada');
select pg_temp.verificar(pg_temp.error_de('insert into public.clientes (razon_social) values (''x'')') is not null and pg_temp.error_de(format('update public.usuarios set perfiles = ''{administrador}'' where id = %L', :'cex')) is distinct from null or (select perfiles = '{comercio_exterior}' from public.usuarios where id = :'cex'), 'no escribe fuera del módulo ni se cambia el perfil');

-- 4 · Desactivada, no ve nada; sin el perfil, tampoco ------------------------------------------------------------------------------------------------
reset role; select pg_temp.como(:'adm'); set local role authenticated; select public.guardar_personal(:'cex', 'Comex 603', '{comercio_exterior}'::text[], false);
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar((select count(*) from public.gd_expedientes) = 0 and pg_temp.error_de('select public.gd_bandeja()') like '42501%', 'cuenta desactivada: no ve ni una exportación');
reset role; select pg_temp.como(:'adm'); set local role authenticated; select public.guardar_personal(:'cex', 'Comex 603', '{porteria}'::text[], true);
reset role; select pg_temp.como(:'cex'); set local role authenticated;
select pg_temp.verificar((select count(*) from public.gd_expedientes) = 0 and not (public.gd_yo() ->> 'comex')::boolean, 'al cambiarle el perfil pierde el acceso, aunque siga como responsable');
reset role; rollback;
