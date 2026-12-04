-- Control de producción · Fase 3b: parte diario.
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

insert into auth.users (email) values ('pro170@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('adm170@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com170@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as tarde from public.turnos_plantilla where nombre = 'Tarde' \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 170', 'x') returning id as jefe \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'harina', '2031-03-10', :'manana', 'cerrado', :'jefe', '2031-03-10 10:00Z', :'jefe', '2031-03-10 18:00Z') returning id as t1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en)
values (:'harina', '2031-03-10', :'tarde', 'abierto', :'jefe', '2031-03-10 18:00Z') returning id as t2 \gset

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.aprobar_parte_diario('2031-03-10', '{}', '{}')$$) like 'Solo producción%', 'comercial no aprueba el parte');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.aprobar_parte_diario('2031-03-10', '{}', '{}')$$) like 'Hay 1 turno abierto%', 'no se aprueba con un turno abierto');
select pg_temp.verificar(pg_temp.error_de($$select public.aprobar_parte_diario('2031-03-11', '{}', '{}')$$) = 'No hay turnos ese día.', 'sin turnos no hay parte');
select pg_temp.verificar(pg_temp.error_de($$select public.aprobar_parte_diario('2031-03-10', array['a','b','c','d'], '{}')$$) = 'Son hasta tres novedades.', 'hasta tres novedades');
reset role;
update public.turnos_planta set estado = 'cerrado', jefe_cierre_id = :'jefe', cerrado_en = '2031-03-11 02:00Z' where id = :'t2';
set role authenticated;
select public.aprobar_parte_diario('2031-03-10', array['Parada por cambio de matriz', '', '  Silo C-02 vacío  '], jsonb_build_object(:'harina', 84000)) as r \gset
select pg_temp.verificar((:'r'::jsonb ->> 'turnos_aprobados')::int = 2, 'aprobar el día aprueba los turnos cerrados');
select pg_temp.verificar((select novedades = array['Parada por cambio de matriz', 'Silo C-02 vacío'] from public.partes_diarios where fecha = '2031-03-10'), 'novedades sin vacíos ni espacios');
select pg_temp.verificar((select jsonb_array_length(copia -> 'lineas') = 1 and (copia -> 'metas' ->> :'harina')::numeric = 84000 and (copia ->> 'turnos')::int = 2
                            from public.partes_diarios where fecha = '2031-03-10'), 'copia con balance y meta');
select pg_temp.verificar((select count(*) = 2 from public.turnos_planta where fecha = '2031-03-10' and estado = 'aprobado' and aprobado_por = :'pro'), 'turnos aprobados por producción');
select pg_temp.verificar(pg_temp.error_de($$select public.aprobar_parte_diario('2031-03-10', '{}', '{}')$$) like '%ya está aprobado%', 'no se aprueba dos veces');
select pg_temp.verificar(pg_temp.error_de($$select public.reabrir_parte_diario('2031-03-10', 'Corregir merma')$$) like 'Solo el administrador%', 'producción no reabre');
select pg_temp.verificar(pg_temp.error_de($$insert into public.partes_diarios (fecha, copia) values ('2031-01-01', '{}')$$) is not null, 'nadie escribe directo');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.reabrir_parte_diario('2031-03-10', 'x')$$) like '%por qué%', 'reabrir pide motivo');
select public.reabrir_parte_diario('2031-03-10', 'Faltó pesar una merma') \g /dev/null
select pg_temp.verificar((select estado = 'reabierto' and jsonb_array_length(historial) = 1 and historial -> 0 ->> 'motivo' = 'Faltó pesar una merma'
                            from public.partes_diarios where fecha = '2031-03-10'), 'reabierto con la copia anterior en el historial');
select public.aprobar_parte_diario('2031-03-10', array['Corregido'], '{}') \g /dev/null
select pg_temp.verificar((select estado = 'aprobado' and novedades = array['Corregido'] and jsonb_array_length(historial) = 1
                            from public.partes_diarios where fecha = '2031-03-10'), 'se vuelve a aprobar y el historial queda');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 1 from public.partes_diarios where fecha = '2031-03-10'), 'el personal lee el parte');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select count(*) from public.partes_diarios') like '%permission denied%', 'visitante sin acceso');
reset role;
