-- Mermas M1: tres grupos fijos por motivo, nombres nuevos, HIS-EXT en lugar de alimento animal.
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

-- 1 · Catálogo de motivos.
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Sobre medida') = 'reproceso', 'Sobre medida → reproceso');
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo') = 'his_ext', 'Granillo → HIS-EXT');
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Grano partido') = 'partido', 'Grano partido → partido');
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Rechazo electrónica') = 'his_ext', 'Rechazo electrónica → HIS-EXT');
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Cascarilla') = 'descarte', 'Cascarilla → descarte');
select pg_temp.verificar((select destino from public.motivos_planta where tipo = 'merma' and nombre = 'Barrido sucio') = 'descarte', 'Barrido sucio sigue en descarte');
select pg_temp.verificar(not exists (select 1 from public.motivos_planta where tipo = 'merma' and nombre in ('Polvo', 'Otro', 'Barrido limpio', 'Grano quebrado no apto', 'Tierra, piedras y palos')), 'ya no quedan los nombres anteriores');
select pg_temp.verificar(not exists (select 1 from public.motivos_planta where tipo = 'merma' and destino is null), 'todo motivo de merma tiene grupo');
select pg_temp.verificar(not exists (select 1 from public.eventos_turno where destino = 'alimento_animal'), 'no queda alimento_animal en los registros');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.motivos_planta (tipo, nombre, destino) values ('merma', 'Sin grupo 288', null)$q$) is not null, 'un motivo de merma sin grupo se rechaza');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.motivos_planta (tipo, nombre, destino) values ('merma', 'Viejo 288', 'alimento_animal')$q$) is not null, 'alimento_animal ya no se acepta');
select pg_temp.verificar(pg_temp.error_de($q$insert into public.motivos_planta (tipo, nombre, destino) values ('parada', 'Parada 288', null)$q$) is null, 'una parada sigue sin grupo');

-- 2 · Registrar: el grupo sale del motivo aunque la pantalla mande otro.
insert into auth.users (email) values ('adm288@reynales.test') returning id as adm \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
select (now() at time zone 'America/La_Paz' - interval '1 hour') as iact \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden) values ('Ahora288', (:'iact'::timestamp)::time, (:'iact'::timestamp + interval '6 hours')::time, 295) returning id as pn \gset
select (:'iact'::timestamp)::date as fact \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 288', 'terminado', 'HY', true, 90) returning id as prod \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_dos_ocho_nueve', 'Línea 288', 298, false, :'prod') returning id as lin \gset
select id as granillo from public.motivos_planta where tipo = 'merma' and nombre = 'Granillo' \gset
select id as partido from public.motivos_planta where tipo = 'merma' and nombre = 'Grano partido' \gset
select id as cascarilla from public.motivos_planta where tipo = 'merma' and nombre = 'Cascarilla' \gset
select id as sobre from public.motivos_planta where tipo = 'merma' and nombre = 'Sobre medida' \gset

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 288', '5288', true) as jefe \gset
select public.abrir_turno(:'lin', :'pn', :'fact', :'jefe', '5288', '[]') ->> 'turno_id' as t \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 100, 'motivo_id', :'granillo', 'destino', 'descarte')) ->> 'evento_id' as e1 \gset
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 200, 'motivo_id', :'partido'));
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 30, 'motivo_id', :'cascarilla', 'destino', 'alimento_animal'));
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 50, 'motivo_id', :'sobre'));
reset role;
select pg_temp.verificar((select destino from public.eventos_turno where id = :'e1') = 'his_ext', 'Granillo se guarda como HIS-EXT aunque la pantalla diga descarte');
select pg_temp.verificar((select destino from public.eventos_turno where turno_id = :'t' and motivo_id = :'cascarilla') = 'descarte', 'un destino viejo de la pantalla se ignora');

-- 3 · Balance: aprovechado = HIS-EXT + partido; cifras separadas.
select public.calcular_balance_planta(:'lin', array[:'t'::uuid], 'turno') -> 'merma_destino' as md \gset
select pg_temp.verificar((:'md'::jsonb ->> 'descarte_kg')::numeric = 30, 'descarte 30 kg');
select pg_temp.verificar((:'md'::jsonb ->> 'his_ext_kg')::numeric = 100, 'HIS-EXT 100 kg');
select pg_temp.verificar((:'md'::jsonb ->> 'partido_kg')::numeric = 200, 'partido 200 kg');
select pg_temp.verificar((:'md'::jsonb ->> 'recuperado_kg')::numeric = 300, 'aprovechado 300 kg (HIS-EXT + partido)');
select pg_temp.verificar((:'md'::jsonb ->> 'reproceso_kg')::numeric = 50, 'reproceso 50 kg aparte');

-- 4 · El respaldo no se ve desde el panel.
select pg_temp.verificar(not has_table_privilege('authenticated', 'public.mermas_m1_respaldo', 'select'), 'el respaldo no es legible por usuarios');
select pg_temp.verificar(not has_table_privilege('anon', 'public.mermas_m1_respaldo', 'select'), 'ni por anon');

delete from public.motivos_planta where nombre = 'Parada 288';
