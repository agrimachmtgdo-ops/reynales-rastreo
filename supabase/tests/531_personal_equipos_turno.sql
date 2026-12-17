-- Jefe de turno · J1: personal, equipos de turno y costo por hora.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
-- Ejecuta una sentencia y devuelve el mensaje de error (null si no hubo error).
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm529@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro529@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('log529@reynales.test') returning id as log \gset
insert into auth.users (email) values ('jef529@reynales.test') returning id as jefu \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{logistica}' where id = :'log';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'jefu';
insert into public.lineas_planta (codigo, nombre, orden) values ('soya_jefe_turno', 'Soya 529', 529) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden) values ('harina_jefe_turno', 'Harina 529', 530) returning id as lin2 \gset

-- 1. Producción crea personal.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 529', '5291', true) as pin \gset
select public.guardar_trabajador(null, 'Juan Jefe', '5.290.001 LP', '70000001', 'planta', :'lin', 'Jefe de turno', 'jefe_turno', 'planta', '2024-01-10', true, :'jefu', :'pin', null) as j \gset
select public.guardar_trabajador(null, 'Ana Uno', '5290002', null, 'planta', :'lin', 'Operadora', 'operario', 'planta', null, true, null, null, null) as o1 \gset
select public.guardar_trabajador(null, 'Beto Dos', null, null, 'planta', :'lin', null, 'operario', 'eventual', null, true, null, null, null) as o2 \gset
select public.guardar_trabajador(null, 'Ceci Tres', null, null, 'planta', :'lin', null, 'operario', 'planta', null, true, null, null, null) as o3 \gset
select pg_temp.verificar((select count(*) from public.trabajadores where linea_id = :'lin') = 4, 'producción crea 4 trabajadores y los lee');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajador(null, 'Otro', '5290002', null, 'planta', null, null, 'operario', 'planta', null, true, null, null, null)$$))
                         like '%carnet%', 'no se repite el carnet (normalizado)');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_trabajador(null, 'Sin línea', null, null, 'planta', null, null, 'jefe_turno', 'planta', null, true, null, null, null)$$)
                         like '%línea%', 'un jefe de turno necesita línea');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajador(null, 'Otro', null, null, 'planta', null, null, 'operario', 'planta', null, true, %L, null, null)$$, :'jefu'))
                         like '%usuario%', 'un usuario se enlaza a un solo trabajador');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajador(null, 'Otro', null, null, 'planta', null, null, 'operario', 'planta', null, true, null, %L, null)$$, :'pin'))
                         like '%PIN%', 'un PIN de jefe se enlaza a un solo trabajador');
select pg_temp.verificar(pg_temp.error_de($$insert into public.trabajadores (nombre) values ('Directo')$$) is not null,
  'no se escribe directo en la tabla');

-- 2. Equipos de turno.
select public.guardar_equipo_turno(null, :'lin', 'Equipo A', :'j', array[:'o1', :'o2', :'o3']::uuid[]) as ea \gset
select pg_temp.verificar((select count(*) from public.equipos_turno_integrantes where equipo_id = :'ea') = 3, 'equipo A con 3 operadores');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_equipo_turno(null, %L, 'Equipo B', %L, array[%L]::uuid[])$$, :'lin', :'j', :'o1'))
                         is not null, 'el jefe no tiene dos equipos activos ni un operador dos equipos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_equipo_turno(null, %L, 'Equipo H', %L, '{}')$$, :'lin2', :'j'))
                         like '%misma línea%', 'el jefe debe ser de la misma línea');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_equipo_turno(null, %L, 'Equipo X', %L, '{}')$$, :'lin', :'o1'))
                         like '%jefe de turno%', 'un operario no es jefe');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_equipo_turno(%L, %L, 'Equipo A', %L, array[%L]::uuid[])$$, :'ea', :'lin', :'j', :'j'))
                         like '%ya cuenta%', 'el jefe no se agrega como operador');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_trabajador(%L, 'Juan Jefe', null, null, 'planta', %L, null, 'operario', 'planta', null, true, null, null, null)$$, :'j', :'lin'))
                         like '%equipo de turno activo%', 'el jefe de un equipo activo no deja de ser jefe');
-- Quitar a uno de la lista.
select public.guardar_equipo_turno(:'ea', :'lin', 'Equipo A', :'j', array[:'o1', :'o2']::uuid[]) \gset
select pg_temp.verificar((select count(*) from public.equipos_turno_integrantes where equipo_id = :'ea') = 2, 'la lista nueva reemplaza la anterior');
-- Baja de un operador: sale del equipo.
select public.guardar_trabajador(:'o2', 'Beto Dos', null, null, 'planta', :'lin', null, 'operario', 'eventual', null, false, null, null, null) \gset
select pg_temp.verificar(not exists (select 1 from public.equipos_turno_integrantes where trabajador_id = :'o2'), 'el dado de baja sale de su equipo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_equipo_turno(%L, %L, 'Equipo A', %L, array[%L, %L]::uuid[])$$, :'ea', :'lin', :'j', :'o1', :'o2'))
                         like '%activos%', 'no se agrega a un trabajador de baja');
-- Equipo dado de baja suelta a sus operadores.
select public.guardar_equipo_turno(:'ea', :'lin', 'Equipo A', :'j', array[:'o1']::uuid[], false) \gset
select pg_temp.verificar(not exists (select 1 from public.equipos_turno_integrantes where equipo_id = :'ea'), 'equipo de baja sin operadores');
select public.guardar_equipo_turno(null, :'lin', 'Equipo B', :'j', array[:'o1', :'o3']::uuid[]) as eb \gset
select pg_temp.verificar(:'eb' is not null, 'con el equipo A de baja, el jefe arma otro equipo');

-- 3. Producción no carga ni lee el costo por hora.
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_costo_hora('operario', '2026-12-01', 4000, 240)$$) like '%administrador o gerencia%',
  'producción no carga el costo por hora');
reset role;
insert into public.costos_hora_categoria (categoria, vigente_desde, costo_mensual, horas_mes) values ('otro', '2020-01-01', 100, 100);
set role authenticated;
select pg_temp.verificar((select count(*) from public.costos_hora_categoria) = 0, 'producción no ve el costo por hora');

-- 4. Logística no ve el personal ni lo edita.
select set_config('request.jwt.claims', json_build_object('sub', :'log', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar((select count(*) from public.trabajadores) = 0 and (select count(*) from public.equipos_turno) = 0, 'logística no ve personal ni equipos');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_trabajador(null, 'X', null, null, 'planta', null, null, 'operario', 'planta', null, true, null, null, null)$$)
                         like '%Solo el administrador%', 'logística no crea personal');

-- 5. El administrador carga el costo con vigencia.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select public.guardar_costo_hora('operario', '2026-12-01', 4000, 240, 'Sueldo + cargas') \gset
select public.guardar_costo_hora('operario', '2027-01-01', 4400, 240) \gset
select public.guardar_costo_hora('operario', '2027-01-01', 4800, 240) \gset
select pg_temp.verificar((select count(*) from public.costos_hora_categoria where categoria = 'operario') = 2, 'misma fecha corrige, otra fecha agrega');
select pg_temp.verificar((select costo_hora from public.costos_hora_categoria where categoria = 'operario' and vigente_desde = '2027-01-01') = 20.00, 'costo por hora = mensual ÷ horas');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_costo_hora('operario', '2027-02-01', 4000, 20)$$) like '%40 a 400%', 'horas del mes fuera de rango');
select pg_temp.verificar(pg_temp.error_de($$select public.costo_hora_vigente('operario', '2026-12-15')$$) is not null, 'costo_hora_vigente es interna');
reset role;
select pg_temp.verificar(public.costo_hora_vigente('operario', '2026-12-15') = 16.67
                         and public.costo_hora_vigente('operario', '2027-03-01') = 20.00
                         and public.costo_hora_vigente('operario', '2026-11-30') is null, 'costo vigente según la fecha');

-- 6. anon no ve nada.
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.trabajadores') is not null, 'anon no lee trabajadores');
reset role;

-- Limpieza.
delete from public.costos_hora_categoria;
delete from public.equipos_turno where linea_id in (:'lin', :'lin2');
delete from public.trabajadores where linea_id in (:'lin', :'lin2');
delete from public.lineas_planta where id in (:'lin', :'lin2');
delete from public.jefes_turno where id = :'pin';
