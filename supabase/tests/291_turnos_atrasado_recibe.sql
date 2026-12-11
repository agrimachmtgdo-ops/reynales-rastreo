-- Turno atrasado con motivo recién terminado (menos de 2 h): no pide «Leí las novedades y recibo la línea».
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

insert into auth.users (email) values ('adm291@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro291@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';

-- «Anterior» terminó hace 3 h (cerrado, sin recibir); «Recien» terminó hace 30 min; «Actual» está en curso.
select (now() at time zone 'America/La_Paz' - interval '8 hours') as iant \gset
select (now() at time zone 'America/La_Paz' - interval '5 hours 30 minutes') as irec \gset
select (now() at time zone 'America/La_Paz' - interval '1 hour') as iact \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Anterior291', (:'iant'::timestamp)::time, (:'iant'::timestamp + interval '5 hours')::time, 291) returning id as pant \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Recien291', (:'irec'::timestamp)::time, (:'irec'::timestamp + interval '5 hours')::time, 292) returning id as prec \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Actual291', (:'iact'::timestamp)::time, (:'iact'::timestamp + interval '6 hours')::time, 293) returning id as pact \gset
select (:'iant'::timestamp)::date as fant, (:'irec'::timestamp)::date as frec, (:'iact'::timestamp)::date as fact \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 291', 'terminado', 'HY', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_nueve_uno', 'Línea 291', 291, false, :'prod') returning id as lin \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 291', '5291', true) as jefe \gset
reset role;

insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lin', :'fant', :'pant', :'jefe', now() - interval '8 hours', 'cerrado', now() - interval '3 hours', :'jefe') returning id as tant \gset
select pg_temp.verificar((select public.turno_por_recibir(:'lin') = :'tant'), 'el turno anterior queda por recibir');

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
-- Sin motivo, igual que antes: recién terminado se abre como turno normal y pide recibir la línea.
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L)', :'lin', :'prec', :'frec', :'jefe', '5291', '[]'))
  like 'Marque «Leí las novedades y recibo la línea»%', 'sin motivo, el turno recién terminado pide recibir la línea');
-- Un turno en curso con motivo no es atrasado: sigue pidiendo recibir la línea.
select pg_temp.verificar(pg_temp.error_de(format('select public.abrir_turno(%L, %L, %L, %L, %L, %L, false, %L)', :'lin', :'pact', :'fact', :'jefe', '5291', '[]', 'Motivo cualquiera'))
  like 'Marque «Leí las novedades y recibo la línea»%', 'un turno en curso no se vuelve atrasado por traer motivo');
-- Con motivo y ya terminado (hace 30 min): registro tardío sin la casilla.
select public.abrir_turno(:'lin', :'prec', :'frec', :'jefe', '5291', '[]', false, 'FALTA DE DATOS') as r \gset
reset role;
select (:'r'::jsonb ->> 'turno_id') as tr \gset
select pg_temp.verificar((:'r'::jsonb ->> 'tardio')::boolean, 'turno terminado hace 30 min con motivo = registro tardío');
select pg_temp.verificar((select estado = 'cerrado' and registro_tardio and motivo_reapertura = 'Registro tardío: FALTA DE DATOS' from public.turnos_planta where id = :'tr'),
  'queda cerrado, en corrección, con su motivo');
select pg_temp.verificar((select recibido_por is null from public.turnos_planta where id = :'tant'), 'el turno anterior sigue por recibir (lo recibe el turno normal)');
