-- Módulo de tipo de cambio (T1): lectura automática del BCB, revisión, manual manda, bitácora y lectura para todos.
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
create function pg_temp.como(usuario uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', usuario, 'role', 'authenticated')::text, false)
$$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text), pg_temp.como(uuid) to authenticated, anon, service_role;

insert into auth.users (email) values ('adm192@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('com192@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select (now() at time zone 'America/La_Paz')::date as hoy \gset

-- Punto de partida limpio: un valor manual hace 3 días (como el 11,80 del 2 de diciembre).
delete from public.tipos_cambio;
delete from public.tipos_cambio_bitacora;
set role authenticated;
select pg_temp.como(:'adm');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_dia(%L, 11.8, %L)', (:'hoy'::date - 3)::text, ' ')) like '%motivo%', 'la carga manual pide motivo');
select public.fijar_tipo_cambio_dia(:'hoy'::date - 3, 11.8, 'Valor indicado por Ronald') \g /dev/null
reset role;
select pg_temp.verificar((select fuente = 'manual' and motivo = 'Valor indicado por Ronald' from public.tipos_cambio where fecha = :'hoy'::date - 3), 'la carga manual queda como manual con su motivo');

-- Comercial ahora lee el tipo de cambio (dato público).
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((select count(*) from public.tipos_cambio) = 1, 'comercial ve los tipos de cambio');
select pg_temp.verificar((public.estado_tipo_cambio() ->> 'valor_hoy')::numeric = 11.8, 'estado del tipo de cambio visible para comercial');
select pg_temp.verificar(pg_temp.error_de('select public.registrar_tipo_cambio_bcb(''[]'', null, null, null)') is not null, 'el personal no puede registrar lecturas del BCB');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_tipo_cambio_dia(%L, 12, %L)', :'hoy', 'prueba')) like '%Solo el administrador%', 'comercial no cambia el tipo de cambio');
reset role;

-- Lectura del BCB: 5 días (hace 4 días hasta mañana). El de hace 3 días es manual y no se pisa.
set role service_role;
select public.registrar_tipo_cambio_bcb(
  jsonb_build_array(
    jsonb_build_object('fecha', :'hoy'::date - 4, 'valor', 11.95),
    jsonb_build_object('fecha', :'hoy'::date - 3, 'valor', 12.00),
    jsonb_build_object('fecha', :'hoy'::date - 2, 'valor', 12.01),
    jsonb_build_object('fecha', :'hoy'::date - 1, 'valor', 12.03),
    jsonb_build_object('fecha', :'hoy'::date,     'valor', 12.07),
    jsonb_build_object('fecha', :'hoy'::date + 1, 'valor', 12.10),
    jsonb_build_object('fecha', :'hoy'::date + 5, 'valor', 12.20),
    jsonb_build_object('fecha', :'hoy'::date - 1, 'valor', 99)),
  :'hoy'::date + 1, :'hoy'::date, 12.10) as r \gset
reset role;
select pg_temp.verificar((:'r'::jsonb ->> 'nuevos')::int = 5, 'guarda los días nuevos del BCB (sin el manual, ni fechas lejanas, ni valores fuera de rango)');
select pg_temp.verificar((:'r'::jsonb ->> 'manuales_distintos')::int = 1, 'avisa que el manual difiere del BCB');
select pg_temp.verificar((select bs_por_usd = 11.8 and valor_bcb = 12 and fuente = 'manual' from public.tipos_cambio where fecha = :'hoy'::date - 3), 'el valor manual manda y anota lo que dijo el BCB');
select pg_temp.verificar(public.tipo_cambio_del_dia(:'hoy') = 12.07, 'hoy usa el valor vigente hoy, no el de mañana');
select pg_temp.verificar((select fecha_corte = :'hoy'::date from public.tipos_cambio where fecha = :'hoy'::date + 1), 'la vigencia de mañana guarda su fecha de corte');
select pg_temp.verificar(not exists (select 1 from public.tipos_cambio where fecha = :'hoy'::date + 5), 'no guarda fechas más allá de mañana');
select pg_temp.verificar((select ok and dias_nuevos = 5 and valor = 12.10 from public.tipos_cambio_lecturas order by id desc limit 1), 'anota la lectura');
select pg_temp.verificar((select count(*) from public.tipos_cambio_bitacora where accion = 'alta' and fuente = 'bcb') = 5, 'la bitácora registra cada alta del BCB');

-- Segunda lectura igual: no duplica nada. El BCB corrige un día: se actualiza y queda en bitácora.
set role service_role;
select public.registrar_tipo_cambio_bcb(
  jsonb_build_array(jsonb_build_object('fecha', :'hoy'::date - 1, 'valor', 12.04), jsonb_build_object('fecha', :'hoy'::date, 'valor', 12.07)),
  :'hoy'::date, :'hoy'::date - 1, 12.07) as r2 \gset
reset role;
select pg_temp.verificar((:'r2'::jsonb ->> 'nuevos')::int = 0 and (:'r2'::jsonb ->> 'actualizados')::int = 1, 'una corrección del BCB actualiza el día');
select pg_temp.verificar((select valor_anterior = 12.03 and valor_nuevo = 12.04 from public.tipos_cambio_bitacora where accion = 'cambio' order by id desc limit 1), 'la corrección queda en la bitácora');

-- Un salto mayor al 3 % queda en revisión y no se usa; un día retenido no arrastra al siguiente.
delete from public.tipos_cambio where fecha = :'hoy'::date + 1;
set role service_role;
select public.registrar_tipo_cambio_bcb(
  jsonb_build_array(jsonb_build_object('fecha', :'hoy'::date, 'valor', 12.07), jsonb_build_object('fecha', :'hoy'::date + 1, 'valor', 13.00)),
  :'hoy'::date + 1, :'hoy'::date, 13.00) as r3 \gset
reset role;
select pg_temp.verificar((:'r3'::jsonb ->> 'revision')::int = 1, 'variación de 7,7 % queda en revisión');
select pg_temp.verificar(not exists (select 1 from public.tipos_cambio where fecha = :'hoy'::date + 1), 'el valor en revisión no se usa');
select pg_temp.verificar((select variacion_pct from public.tipos_cambio_revision where fecha = :'hoy'::date + 1) = 7.71, 'guarda la variación calculada');
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar(pg_temp.error_de(format('select public.confirmar_tipo_cambio_revision(%L)', (:'hoy'::date + 1)::text)) like '%Solo el administrador%', 'comercial no confirma valores en revisión');
select pg_temp.como(:'adm');
select public.confirmar_tipo_cambio_revision(:'hoy'::date + 1) \g /dev/null
reset role;
select pg_temp.verificar((select bs_por_usd = 13 and fuente = 'bcb' from public.tipos_cambio where fecha = :'hoy'::date + 1)
  and not exists (select 1 from public.tipos_cambio_revision), 'el administrador confirma el valor en revisión');

-- Una carga manual reemplaza un valor del BCB y la lectura siguiente no la pisa.
set role authenticated;
select pg_temp.como(:'adm');
select public.fijar_tipo_cambio_dia(:'hoy'::date + 1, 12.12, 'El BCB publicó un dato erróneo') \g /dev/null
-- La pantalla anterior (sin motivo) sigue funcionando hasta T2.
select public.fijar_tipo_cambio_dia(:'hoy'::date - 2, 12.02) \g /dev/null
reset role;
set role service_role;
select public.registrar_tipo_cambio_bcb(jsonb_build_array(jsonb_build_object('fecha', :'hoy'::date + 1, 'valor', 13.00)), :'hoy'::date + 1, :'hoy'::date, 13) \g /dev/null
select public.registrar_lectura_tc_fallida('La web del BCB no respondió') \g /dev/null
reset role;
select pg_temp.verificar((select bs_por_usd = 12.12 and fuente = 'manual' from public.tipos_cambio where fecha = :'hoy'::date + 1), 'la lectura no pisa la corrección manual');
select pg_temp.verificar((select motivo like '%Reportes%' from public.tipos_cambio where fecha = :'hoy'::date - 2), 'la carga sin motivo anota uno fijo');
select pg_temp.verificar((select not ok and mensaje like '%no respondió%' from public.tipos_cambio_lecturas order by id desc limit 1), 'anota la lectura fallida');
set role authenticated;
select pg_temp.como(:'com');
select pg_temp.verificar((public.estado_tipo_cambio() -> 'ultima_lectura' ->> 'ok')::boolean = false, 'el estado muestra la última lectura fallida');
select pg_temp.verificar((public.estado_tipo_cambio() ->> 'tiene_hoy')::boolean, 'hoy tiene valor');
select pg_temp.verificar(pg_temp.error_de('insert into public.tipos_cambio_bitacora (fecha, accion) values (current_date, ''alta'')') is not null, 'nadie escribe la bitácora a mano');
reset role;
select pg_temp.verificar((select count(*) from public.tipos_cambio_bitacora where usuario_id = :'adm') >= 3, 'la bitácora guarda quién hizo cada cambio manual');
select pg_temp.verificar(not has_function_privilege('anon', 'public.estado_tipo_cambio()', 'execute'), 'anónimo no ve el estado');
