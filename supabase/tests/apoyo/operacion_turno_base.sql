-- Base inventada común a las pruebas de la operación de turno (633 y 636). Abre la transacción: quien la incluye la deshace.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$ begin execute sql; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.soy(p text) returns text language sql security definer as $$ select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p || '633@ficticio.test'), 'role', 'authenticated')::text, false) $$;
create function pg_temp.uid(p text) returns uuid language sql security definer as $$ select id from auth.users where email = p || '633@ficticio.test' $$;
-- Estas reglas rigen desde el día en que se aplicó su migración, que en una base nueva es hoy. El turno de prueba pudo empezar ayer.
update public.configuracion set valor = to_jsonb(to_char((now() at time zone 'America/La_Paz')::date - 30, 'YYYY-MM-DD')) where clave in ('turnos_fase_b_desde', 'jefe_turno_j3_desde', 'jefe_turno_j2c_desde');
create function pg_temp.hh(h numeric) returns text language sql as $$ select to_char((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz', 'HH24:MI') $$;
create function pg_temp.u(n int) returns text language sql as $$ select '00000000-0000-4000-8000-0000633' || lpad(n::text, 5, '0') $$;
create function pg_temp.foto() returns text language sql security definer as $$
  select md5(coalesce((select string_agg(id::text || kg, ',' order by id) from public.movimientos_lote), '') || coalesce((select string_agg(id::text || saldo_kg || estado, ',' order by id) from public.lotes_producidos), '') || (select count(*) from public.eventos_turno)) $$;
create function pg_temp.nivel(t uuid, k text) returns jsonb language sql security definer as $$ select x from jsonb_array_elements(public.op_turno__controles(t)) x where x ->> 'clave' = k $$;
create function pg_temp.marcha(t uuid, n int, eq uuid, acc text, h numeric, extra jsonb default '{}') returns jsonb language sql as $$
  select public.op_turno_registrar(t, jsonb_build_object('uid', pg_temp.u(n), 'tipo', 'op_marcha', 'equipo_id', eq, 'accion', acc, 'hora_real', pg_temp.hh(h)) || extra) $$;

insert into auth.users (email) select x || '633@ficticio.test' from unnest(array['administrador', 'produccion', 'gerencia', 'planta', 'planta2', 'almacen', 'comercial']) x;
update public.usuarios u set activo = true, nombre = split_part(a.email, '633', 1), perfiles = array[case split_part(a.email, '633', 1) when 'planta2' then 'planta' else split_part(a.email, '633', 1) end] from auth.users a where a.id = u.id and a.email like '%633@ficticio.test';
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 633', 'terminado', 'WH', 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 633', 'materia_prima', 'WS') returning id as soya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Sésamo 633', 'aditivo', 'WE') returning id as ses \gset
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['W-S1', 'W-S4', 'W-G1', 'W-L1']) x;
select id as s1 from public.silos where codigo = 'W-S1' \gset
select id as s4 from public.silos where codigo = 'W-S4' \gset
select id as g1 from public.silos where codigo = 'W-G1' \gset
insert into public.lineas_planta (codigo, nombre, orden, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, materia_prima_id, silo_materia_prima_id, silos_materia_prima, silos_aditivos)
values ('harina_w', 'Harina 633', 633, :'prod', 2000, 'estimado', 0.85, :'soya', :'s1', array[:'s1', :'s4']::uuid[], array[:'g1']::uuid[]) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, registro_produccion, registro_consumo, cierre_dia_desde) values ('leche_w', 'Leche 633', 634, 'pesado', 'dia', date '2026-01-01') returning id as lec \gset
insert into public.silos (codigo, tipo, linea_id, producto_id, capacidad_kg) select 'W-E1', (select tipo from public.silos limit 1), :'lin', :'prod', 90000 returning id as e1 \gset
update public.lineas_planta set silo_llenado_id = :'e1' where id = :'lin';
insert into public.etapas_planta (linea_id, orden, nombre, medicion, en_proceso) select :'lin', n, x, (select medicion from public.etapas_planta limit 1), true from (values (1, 'Mezclado'), (2, 'Extrusado')) z(n, x);
insert into public.etapas_planta (linea_id, orden, nombre, medicion, en_proceso) select :'lec', 1, 'Descascarado', (select medicion from public.etapas_planta limit 1), true returning id as etl \gset
select id as et1 from public.etapas_planta where linea_id = :'lin' and orden = 1 \gset
select id as et2 from public.etapas_planta where linea_id = :'lin' and orden = 2 \gset
insert into public.motivos_planta (tipo, nombre, orden) values ('parada', 'Atasco 633', 990) returning id as mot \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora A633', 1000) returning id as eqa \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora B633', 1000) returning id as eqb \gset
insert into public.equipos_planta (linea_id, nombre) values (:'lec', 'Descascaradora 633') returning id as eql \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Mañana 633', '06:00', '18:00', 1, :'lin') returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Noche 633', '18:00', '06:00', 2, :'lin') returning id as pl2 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Único 633', '06:00', '18:00', 1, :'lec') returning id as pll \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values
  (:'soya', 'WS-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'materia_prima', 90000, :'s1'), (:'ses', 'WE-1', current_date - 9, 'granel', 'liberado', 'recepcion', 'aditivo', 9000, :'g1');
insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo in ('WS-1', 'WE-1') and saldo_kg = 0;
update public.lotes_producidos set creado_en = now() - interval '3 days' where codigo in ('WS-1', 'WE-1');
select pg_temp.soy('administrador') \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe Uno 633', '6331', true) as j1 \gset
select public.guardar_jefe_turno(null, 'Jefe Dos 633', '6332', true) as j2 \gset
reset role;
create function pg_temp.turno(lin uuid, pl uuid, je uuid, h numeric, dur numeric, dia int) returns uuid language plpgsql security definer as $$
declare v uuid;
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio, duracion_unica, factor_capacidad)
  -- El turno lleva la fecha en que empezó: de madrugada es la del día anterior.
  values (lin, ((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz')::date - dia, pl, je, now() - make_interval(mins => (h * 60)::int), 'abierto', pg_temp.uid('planta'), ((now() - make_interval(mins => (h * 60)::int)) at time zone 'America/La_Paz')::time, ((now() + make_interval(mins => ((dur - h) * 60)::int)) at time zone 'America/La_Paz')::time, false, true, 0.85) returning id into v;
  perform set_config('session_replication_role', 'origin', true);
  return v;
end $$;
create function pg_temp.cerrar(t uuid, je uuid) returns void language sql security definer as $$ update public.turnos_planta set estado = 'cerrado', cerrado_en = now(), jefe_cierre_id = je where id = t $$;
create function pg_temp.aprobar(t uuid) returns void language sql security definer as $$ update public.turnos_planta set estado = 'aprobado', aprobado_en = now() where id = t $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.turno(:'lin', :'pl', :'j1', 8, 10, 0) as t \gset
select pg_temp.turno(:'lec', :'pll', :'j1', 8, 10, 0) as tl \gset
select pg_temp.foto() as f0 \gset
