-- Fase 1 · E · En una base como la de Yacuiba (módulo «acopio» apagado) los reportes del acopio, el tablero, las opciones
-- de los filtros y la tabla de permisos no muestran nada: acopio_permisos() da todo en false y las demás se niegan,
-- también para el administrador. Sin sesión no se ejecuta ninguna.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin
  execute sql;
  return null;
exception when others then
  return sqlstate || ' ' || sqlerrm;
end $$;
create function pg_temp.como(u uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false)
$$;
-- Claves en true de la tabla de permisos (con las de reportes como «reportes.x»), en orden alfabético.
create function pg_temp.en_true(j jsonb) returns text language sql as $$
  select coalesce(string_agg(k, ',' order by k), '') from (
    select key as k from jsonb_each(j) where jsonb_typeof(value) = 'boolean' and value = 'true'
    union all
    select 'reportes.' || key from jsonb_each(j -> 'reportes') where value = 'true') x
$$;

insert into auth.users (email) values ('adm438@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
insert into auth.users (email) values ('tes438@reynales.test') returning id as tes \gset
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = :'tes';

select pg_temp.verificar(not public.acopio_activo(), 'el módulo «acopio» sigue apagado');

select pg_temp.como(:'adm');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = ''
  and (select count(*) from jsonb_object_keys(public.acopio_permisos())) = 19
  and (select count(*) from jsonb_object_keys(public.acopio_permisos() -> 'reportes')) = 6,
  'apagado: la tabla de permisos tiene sus 19 claves (6 reportes) y todo en false, también para el administrador');
select pg_temp.verificar(pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date - 30, current_date)$$) like '42501 El acopio no está activo en esta base.%'
  and pg_temp.error_de($$select * from public.reporte_acopio_calidad(current_date - 30, current_date)$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.reporte_acopio_microlotes(current_date - 30, current_date)$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.reporte_acopio_liquidaciones(current_date - 30, current_date)$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.reporte_acopio_pagos(current_date - 30, current_date)$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.reporte_acopio_saldos()$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select public.resumen_reporte_acopio('recepcion', current_date - 30, current_date)$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select public.resumen_reporte_acopio('saldos')$$) like '42501 El acopio no está activo%',
  'apagado: los seis reportes y su resumen se niegan al administrador');
select pg_temp.verificar(pg_temp.error_de($$select public.tablero_acopio()$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select public.opciones_reportes_acopio()$$) like '42501 El acopio no está activo%',
  'apagado: el tablero y las opciones de los filtros se niegan');
reset role;
select pg_temp.como(:'tes');
set role authenticated;
select pg_temp.verificar(pg_temp.en_true(public.acopio_permisos()) = ''
  and pg_temp.error_de($$select * from public.reporte_acopio_saldos()$$) like '42501 El acopio no está activo%'
  and pg_temp.error_de($$select * from public.reporte_acopio_pagos(current_date - 30, current_date)$$) like '42501 El acopio no está activo%',
  'apagado: tesorería tampoco ve saldos ni pagos');
reset role;

-- Las funciones internas no se llaman desde la API.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_ve_reporte('saldos')$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_exigir_reporte('saldos', null, null)$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_zona_normal('x')$$) like '42501%'
  and pg_temp.error_de($$select * from public.acopio_filas_recepcion(current_date, current_date, null, null, null)$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_filas_json('saldos', null, null, null, null, null, 10)$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_reporte_completo('saldos', null, null, null, null, null)$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_resumen_saldos(null, null)$$) like '42501%'
  and pg_temp.error_de($$select public.acopio_max_filas_reporte()$$) like '42501%',
  'las ayudas internas de los reportes no se ejecutan desde la API');
reset role;

-- Sin sesión, nada.
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select public.acopio_permisos()$$) like '42501%'
  and pg_temp.error_de($$select public.tablero_acopio()$$) like '42501%'
  and pg_temp.error_de($$select public.opciones_reportes_acopio()$$) like '42501%'
  and pg_temp.error_de($$select * from public.reporte_acopio_recepcion(current_date, current_date)$$) like '42501%'
  and pg_temp.error_de($$select * from public.reporte_acopio_saldos()$$) like '42501%'
  and pg_temp.error_de($$select public.resumen_reporte_acopio('saldos')$$) like '42501%',
  'anon no ejecuta la tabla de permisos, el tablero, las opciones, los reportes ni su resumen');
reset role;
