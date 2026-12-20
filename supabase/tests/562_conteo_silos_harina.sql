-- Conteo semanal de los silos de harina: margen propio de 5 % (la soya sigue en 0,5 %) y aviso «Silo de harina sin contar».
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

insert into auth.users (email) values ('adm562@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro562@reynales.test') returning id as pro \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 562', '5621', true) as jefe \gset
reset role;

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 562', 'terminado', 'HC', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 562', 'materia_prima', 'SC') returning id as psoya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_conteo_prueba', 'Harina 562', 562, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-562', 'Harina 562', 60000, :'prod', :'lin') returning id as hx \gset
insert into public.silos (codigo, nombre, capacidad_kg, linea_id) values ('SV-562', 'Soya 562', 60000, :'lin') returning id as sx \gset
update public.lineas_planta set silo_materia_prima_id = :'sx' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HC-562-A', current_date - 3, 'granel', 'liberado', 'inventario_inicial', 'terminado', 40000, :'hx') returning id as lh \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lh', 'inventario_inicial', 40000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SC-562-A', current_date - 3, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'sx') returning id as ls \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'ls', 'inventario_inicial', 40000);

-- 1. Margen de cada silo.
select pg_temp.verificar(public.es_silo_harina(:'hx') and not public.es_silo_harina(:'sx'), 'el silo de producto de la línea es de harina; el de soya no');
select pg_temp.verificar(public.tolerancia_conteo_silo(:'hx') = 5 and public.tolerancia_conteo_silo(:'sx') = 0.5, 'harina acepta 5 %, soya 0,5 %');
select pg_temp.verificar(pg_temp.error_de('select public.tolerancia_conteo_silo(gen_random_uuid())') is null, 'las funciones internas la llaman');

-- 2. Aviso antes de contar (solo desde las 12:00 del lunes de esta semana).
select ((public.lunes_de((now() at time zone 'America/La_Paz')::date) + time '12:00') at time zone 'America/La_Paz') <= now() as pasado_mediodia \gset
select public.lunes_de((now() at time zone 'America/La_Paz')::date) as lunes \gset
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar(not :'pasado_mediodia'::boolean or exists (select 1 from public.alarmas where tipo = 'silo_harina_sin_contar'
                           and ref_id = :'hx' || ':' || :'lunes' and estado <> 'resuelta'), 'silo de harina sin contar: aviso a producción');
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'silo_harina_sin_contar' and ref_id like :'sx' || ':%'),
  'un silo de soya no avisa');
select pg_temp.verificar((select perfiles = '{produccion}' and plazo_min = 240 and nivel = 'resumen' from public.alarma_tipos where tipo = 'silo_harina_sin_contar'),
  'el aviso va a producción y sube a gerencia a las 4 horas laborales');

-- 3. Conteo del jefe: 38.500 kg frente a 40.000 (3,75 %).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_conteo_silo(:'hx', jsonb_build_object('kg', 38500, 'jefe_id', :'jefe', 'pin', '5621')) as ch \gset
select public.registrar_conteo_silo(:'sx', jsonb_build_object('kg', 38500, 'jefe_id', :'jefe', 'pin', '5621')) as cs \gset
select pg_temp.verificar(:'ch'::jsonb ->> 'estado' = 'ok' and (:'ch'::jsonb ->> 'tolerancia_pct')::numeric = 5, 'harina: 3,75 % queda al día (margen 5 %)');
select pg_temp.verificar(:'cs'::jsonb ->> 'estado' = 'por_aprobar', 'soya: 3,75 % queda por aprobar (margen 0,5 %)');
select pg_temp.verificar((select (x ->> 'tolerancia_pct')::numeric = 5 from jsonb_array_elements(public.conteo_silos() -> 'silos') x where x ->> 'id' = :'hx'),
  'la pantalla recibe el margen de cada silo');
select pg_temp.verificar((public.conteo_silos() ->> 'tolerancia_pct')::numeric = 0.5, 'el margen general sigue en 0,5 %');
select pg_temp.verificar(pg_temp.error_de('select * from public.silos_alarmas_fuentes(true)') like '%permission denied%', 'nadie llama directo a la fuente del aviso');
reset role;

-- 4. Contado: el aviso se cierra solo.
select public.alarmas_sincronizar(true) \g /dev/null
select pg_temp.verificar(not exists (select 1 from public.alarmas where tipo = 'silo_harina_sin_contar' and ref_id = :'hx' || ':' || :'lunes' and estado <> 'resuelta'),
  'al registrar el conteo, el aviso se cierra');
select pg_temp.verificar(not exists (select 1 from public.silos_alarmas_fuentes(true) where ref_id = :'hx' || ':' || :'lunes'), 'la fuente ya no lo trae');
