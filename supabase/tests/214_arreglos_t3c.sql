-- Control de producción · T3c: tolerancia por etapa fuera, retenido al anular y aviso de PIN desbloqueado.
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

-- 1. La columna ya no está y sus valores quedaron respaldados.
select pg_temp.verificar(not exists (select 1 from information_schema.columns where table_name = 'etapas_planta' and column_name = 'tolerancia_pct'), 'etapas_planta sin tolerancia_pct');
select pg_temp.verificar((select count(*) from public.respaldo_tolerancia_etapas) > 0, 'valores respaldados');

insert into auth.users (email) values ('adm213@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab213@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro213@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}', nombre = 'Admin 213' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}', nombre = 'Producción 213' where id = :'pro';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T3c actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 99) returning id as pl \gset
insert into public.productos (nombre, tipo_material, se_planifica, vida_util_dias) values ('Base 213', 'terminado', true, 90) returning id as base \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, alergeno, vida_util_dias)
values ('Expeller de maní 213', 'terminado', 'EN', :'base', 'mani', 90) returning id as mani \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, producto_base_id, vida_util_dias)
values ('Harina integral 213', 'terminado', 'HJ', :'base', 90) returning id as harina \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_tres_c', 'Línea 213', 99, true, :'base') returning id as lg \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 213', '2133', true) as jefe \gset
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'lg', :'pl', :'f_actual', :'jefe', '2133', '[]', true) ->> 'turno_id' as t \gset
-- 3. Sin desbloqueo, no hay aviso.
select pg_temp.verificar(public.pin_desbloqueado_turno(:'t') is null, 'sin desbloqueo no hay aviso');
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'mani', 'presentacion', 'saco_50',
  'unidades', 4, 'jefe_id', :'jefe', 'pin', '2133'));
select array_to_json(array_agg(id order by orden))::text as pasos from public.pasos_limpieza_alergeno where activo \gset
select public.registrar_limpieza_alergeno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'pasos', :'pasos'::jsonb, 'kg_purga', 0,
  'jefe_id', :'jefe', 'pin', '2133')) ->> 'estado' as lim \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '2133')) as r1 \gset
reset role;
select pg_temp.verificar(:'lim' = 'ok' and (:'r1'::jsonb ->> 'retenido')::boolean, '6 sacos al lote retenido');
select id as ev1 from public.eventos_turno where turno_id = :'t' and tipo = 'envasado' and unidades = 6 \gset
select id as limp from public.limpiezas_alergeno where turno_id = :'t' order by registrado_en desc limit 1 \gset

-- 2. Anular esos 6: los retenidos vuelven a 0 y la limpieza sigue juntando sacos.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_evento_turno(:'ev1', 'Cantidad mal escrita');
reset role;
select pg_temp.verificar((select unidades_retenidas = 0 and not completa from public.limpiezas_alergeno where id = :'limp'), 'anular descuenta los retenidos (6 → 0)');

-- 6 + 6: completa con 12; al anular 6 vuelve a 6 y se reabre para juntar los que faltan.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 6, 'jefe_id', :'jefe', 'pin', '2133')) ->> 'retenido' as r2 \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 7, 'jefe_id', :'jefe', 'pin', '2133')) ->> 'retenido' as r3 \gset
reset role;
select pg_temp.verificar(:'r2' = 'true' and :'r3' = 'true', 'vuelve a juntar al lote retenido');
select pg_temp.verificar((select unidades_retenidas = 13 and completa from public.limpiezas_alergeno where id = :'limp'), 'completa con 13');
select id as ev3 from public.eventos_turno where turno_id = :'t' and tipo = 'envasado' and unidades = 7 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_evento_turno(:'ev3', 'Se contó dos veces');
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'harina', 'presentacion', 'saco_50',
  'unidades', 4, 'jefe_id', :'jefe', 'pin', '2133')) ->> 'retenido' as r4 \gset
reset role;
select pg_temp.verificar(:'r4' = 'true', 'tras anular, los sacos siguientes completan el retenido');
select pg_temp.verificar((select unidades_retenidas = 10 and completa from public.limpiezas_alergeno where id = :'limp'), 'retenidos 10 de 10 y completa');

-- 3. Producción desbloquea el PIN: el turno lo avisa.
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.desbloquear_pin_jefe(:'jefe');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.pin_desbloqueado_turno(:'t') as av \gset
reset role;
select pg_temp.verificar(:'av'::jsonb ->> 'jefe' = 'Jefe 213' and :'av'::jsonb ->> 'por' = 'Producción 213', 'aviso: jefe y quién desbloqueó');
update public.jefes_turno set pin_desbloqueado_en = now() - interval '25 hours' where id = :'jefe';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(public.pin_desbloqueado_turno(:'t') is null, 'después de 24 h ya no avisa');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de(format('select public.pin_desbloqueado_turno(%L)', :'t')) like 'permission denied%', 'anon sin acceso');
reset role;
create table public._prueba_t3c as select :'t'::uuid as turno;
