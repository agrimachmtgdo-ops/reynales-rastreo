-- Control de producción · Fase 2a: turno por línea, jefes de turno con PIN y perfil «planta».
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

insert into auth.users (email) values ('adm166@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro166@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab166@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com166@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
select pg_temp.verificar((select perfiles = '{planta}' from public.usuarios where id = :'tab'), 'perfil «planta» válido');

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as leche from public.lineas_planta where codigo = 'leche' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as tarde from public.turnos_plantilla where nombre = 'Tarde' \gset
insert into public.equipos_planta (linea_id, nombre, medidor_energia) values (:'harina', 'Extrusora 166', true) returning id as ext \gset
select (now() at time zone 'America/La_Paz')::date as hoy \gset

-- Admin asigna perfiles: «planta» va solo
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_personal('%s', 'Tableta', array['planta','produccion'], true)$$, :'tab')) like '%va solo%', 'el perfil planta no se combina');
reset role;

-- Producción carga jefes de turno con PIN
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_jefe_turno(null, 'Marco Flores', '12', true)$$) like '%4 a 6%', 'PIN corto rechazado');
select pg_temp.verificar(pg_temp.error_de($$select public.guardar_jefe_turno(null, 'Marco Flores', null, true)$$) like '%PIN%', 'jefe nuevo pide PIN');
select public.guardar_jefe_turno(null, 'Marco Flores', '4821', true) as marco \gset
select public.guardar_jefe_turno(null, 'Luis Vaca', '135790', true) as luis \gset
select pg_temp.verificar(pg_temp.error_de('select pin_hash from public.jefes_turno') is not null, 'nadie lee el PIN cifrado');
select pg_temp.verificar((select count(*) = 2 from public.jefes_turno where nombre in ('Marco Flores', 'Luis Vaca')), 'producción lee los jefes');
reset role;

-- La tableta abre el turno
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(not public.es_personal(), 'la tableta no es personal');
select pg_temp.verificar((select count(*) = 0 from public.clientes) and (select count(*) = 0 from public.productos), 'la tableta no lee clientes ni productos');
select pg_temp.verificar((select count(*) >= 2 from public.lineas_planta) and (select count(*) >= 3 from public.turnos_plantilla) and (select count(*) >= 1 from public.equipos_planta), 'la tableta lee líneas, turnos y equipos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', null, '%s', '4821', '[]')$$, :'harina', :'manana', :'marco')) like '%Falta la lectura%Extrusora 166%', 'abrir pide la lectura de energía');
select pg_temp.verificar((select public.abrir_turno(:'harina', :'manana', null, :'marco', '0000', jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'lectura', 48210))) ->> 'estado') = 'pin_incorrecto', 'PIN incorrecto no abre');
select pg_temp.verificar((select count(*) = 0 from public.turnos_planta), 'no quedó turno con PIN malo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '4821', '[]')$$, :'harina', :'manana', (:'hoy'::date + 1), :'marco')) like '%hoy o de ayer%', 'no abre turnos de mañana');
select public.abrir_turno(:'harina', :'manana', null, :'marco', '4821', jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'lectura', 48210))) ->> 'turno_id' as t1 \gset
select pg_temp.verificar((select estado = 'abierto' and jefe_apertura_id = :'marco' and abierto_por = :'tab' and fecha = :'hoy'::date from public.turnos_planta where id = :'t1'), 'turno abierto por la tableta con el jefe');
select pg_temp.verificar((select lectura = 48210 from public.lecturas_energia_turno where turno_id = :'t1' and momento = 'apertura'), 'lectura de apertura guardada');
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', null, '%s', '135790', '[]')$$, :'harina', :'tarde', :'luis')) like '%ya tiene un turno abierto%', 'un solo turno abierto por línea');
select pg_temp.verificar((select public.abrir_turno(:'leche', :'manana', null, :'luis', '135790', '[]') ->> 'estado') = 'ok', 'otra línea abre su turno (sin medidores)');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'t1')) like 'Solo producción%', 'la tableta no aprueba');
select pg_temp.verificar(pg_temp.error_de($$insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id) select linea_id, fecha, turno_id, jefe_apertura_id from public.turnos_planta limit 1$$) is not null, 'nadie escribe directo en turnos');
-- Bloqueo por PIN: 5 intentos
select public.cerrar_turno(:'t1', :'luis', '1', null, '[]') \g /dev/null
select public.cerrar_turno(:'t1', :'luis', '2', null, '[]') \g /dev/null
select public.cerrar_turno(:'t1', :'luis', '3', null, '[]') \g /dev/null
select public.cerrar_turno(:'t1', :'luis', '4', null, '[]') \g /dev/null
select pg_temp.verificar((select public.cerrar_turno(:'t1', :'luis', '5555', null, '[]') ->> 'estado') = 'bloqueado', 'al quinto PIN malo se bloquea');
select pg_temp.verificar((select public.cerrar_turno(:'t1', :'luis', '135790', null, '[]') ->> 'estado') = 'bloqueado', 'bloqueado aun con el PIN correcto');
-- Cierre por Marco
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno('%s', '%s', '4821', null, '[{"equipo_id":"%s","lectura":40000}]')$$, :'t1', :'marco', :'ext')) like '%menor que la de inicio%', 'lectura final menor que la inicial');
select pg_temp.verificar((select public.cerrar_turno(:'t1', :'marco', '4821', 'Extrusora con ruido', jsonb_build_array(jsonb_build_object('equipo_id', :'ext', 'lectura', 49016))) ->> 'estado') = 'ok', 'cierra con PIN y lectura final');
select pg_temp.verificar((select estado = 'cerrado' and jefe_cierre_id = :'marco' and novedades = 'Extrusora con ruido' from public.turnos_planta where id = :'t1'), 'turno cerrado con novedades');
select pg_temp.verificar(pg_temp.error_de(format($$select public.cerrar_turno('%s', '%s', '4821', null, '[]')$$, :'t1', :'marco')) like '%ya está cerrado%', 'no se cierra dos veces');
reset role;

-- Comercial no ve turnos de planta... sí, es personal y lee; no aprueba
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((select count(*) = 2 from public.turnos_planta), 'el personal lee los turnos');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'t1')) like 'Solo producción%', 'comercial no aprueba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', null, '%s', '4821', '[]')$$, :'harina', :'tarde', :'marco')) like 'Solo la tableta%', 'comercial no abre turnos');
reset role;

-- Producción aprueba; el administrador reabre con motivo
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, (select id from public.turnos_planta where linea_id = :'leche'))) like '%sigue abierto%', 'no se aprueba un turno abierto');
select public.aprobar_turno(:'t1') \g /dev/null
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' from public.turnos_planta where id = :'t1'), 'producción aprueba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_turno('%s', 'faltó una merma')$$, :'t1')) like 'Solo el administrador%', 'producción no reabre');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.reabrir_turno('%s', 'no')$$, :'t1')) like '%por qué%', 'reabrir pide motivo');
select public.reabrir_turno(:'t1', 'Faltó registrar una merma') \g /dev/null
select pg_temp.verificar((select estado = 'abierto' and aprobado_en is null and cerrado_en is null and motivo_reapertura = 'Faltó registrar una merma' from public.turnos_planta where id = :'t1')
  and not exists (select 1 from public.lecturas_energia_turno where turno_id = :'t1' and momento = 'cierre'), 'reabierto sin aprobación ni lectura final');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de($$select count(*) from public.turnos_planta$$) is not null, 'un visitante no lee turnos');
select pg_temp.verificar(pg_temp.error_de($$select public.abrir_turno(null, null, null, null, null, null)$$) is not null, 'un visitante no abre turnos');
reset role;

-- Limpieza para la ida y vuelta de la reversión
delete from public.turnos_planta;
delete from public.jefes_turno;
delete from public.equipos_planta where nombre = 'Extrusora 166';
update public.usuarios set perfiles = '{gerencia}' where id = :'tab';
