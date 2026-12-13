-- Módulo de Producción v2 · P3: categoría de los motivos de parada, equipo obligatorio en fallas y datos de los
-- reportes por turno y de paradas, cuadrados contra el resumen de P1 con los datos de todas las pruebas anteriores.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(p_sql text) returns text language plpgsql as $$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

-- 1. Motivos: los de parada conocidos quedan con categoría y tipo; una merma no puede tener categoría.
select pg_temp.verificar((select categoria = 'mecanica' and parada_tipo = 'no_planificada' from public.motivos_planta
                           where tipo = 'parada' and nombre = 'Falla mecánica' limit 1), 'Falla mecánica: categoría mecánica, no planificada');
select pg_temp.verificar((select categoria = 'externa' and parada_tipo = 'externa' from public.motivos_planta
                           where tipo = 'parada' and lower(nombre) = 'corte de energía' limit 1), 'Corte de energía: externa');
select pg_temp.verificar((select categoria = 'limpieza' and parada_tipo = 'planificada' from public.motivos_planta
                           where tipo = 'parada' and nombre = 'Limpieza' limit 1), 'Limpieza: planificada');
select pg_temp.verificar(pg_temp.error_de($$update public.motivos_planta set categoria = 'mecanica' where tipo = 'merma' and id = (select id from public.motivos_planta where tipo = 'merma' limit 1)$$) is not null,
  'una merma no lleva categoría de parada');
select pg_temp.verificar(pg_temp.error_de($$update public.motivos_planta set categoria = 'otra' where tipo = 'parada' and nombre = 'Otro'$$) is not null,
  'la categoría es una de las seis');

-- 2. Equipo obligatorio: falla mecánica no planificada en una línea con equipos.
select t.id as tq from public.turnos_planta t
 where exists (select 1 from public.equipos_planta q where q.linea_id = t.linea_id and q.activo)
 order by t.abierto_en desc limit 1 \gset
select q.id as eqq from public.equipos_planta q join public.turnos_planta t on t.linea_id = q.linea_id where t.id = :'tq' and q.activo limit 1 \gset
select id as mfalla from public.motivos_planta where tipo = 'parada' and nombre = 'Falla mecánica' limit 1 \gset
select id as mlimp from public.motivos_planta where tipo = 'parada' and nombre = 'Limpieza' limit 1 \gset
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo)
  values (%L, gen_random_uuid(), 'parada', 20, %L, 'no_planificada')$$, :'tq', :'mfalla')) like 'Indique el equipo que falló%',
  'falla mecánica sin equipo se rechaza');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo, equipo_id)
  values (%L, '00000000-0000-0000-0000-000000004681', 'parada', 20, %L, 'no_planificada', %L)$$, :'tq', :'mfalla', :'eqq')) is null,
  'falla mecánica con equipo se registra');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo)
  values (%L, '00000000-0000-0000-0000-000000004682', 'parada', 15, %L, 'planificada')$$, :'tq', :'mlimp')) is null,
  'una limpieza planificada no pide equipo');
select pg_temp.verificar(pg_temp.error_de(format($$insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo)
  values (%L, '00000000-0000-0000-0000-000000004683', 'parada', 15, %L, 'planificada')$$, :'tq', :'mfalla')) is null,
  'mantenimiento planificado de un equipo no pide equipo');
delete from public.eventos_turno where uid in ('00000000-0000-0000-0000-000000004681', '00000000-0000-0000-0000-000000004682', '00000000-0000-0000-0000-000000004683');
-- Una línea sin equipos no puede cumplir: pasa (el reporte la muestra «sin equipo»).
select t.id as tsin from public.turnos_planta t
 where not exists (select 1 from public.equipos_planta q where q.linea_id = t.linea_id and q.activo) limit 1 \gset
select pg_temp.verificar(:'tsin' = '' or pg_temp.error_de(format($$insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, parada_tipo)
  values (%L, '00000000-0000-0000-0000-000000004684', 'parada', 10, %L, 'no_planificada')$$, :'tsin', :'mfalla')) is null,
  'línea sin equipos: la falla se registra sin equipo');
delete from public.eventos_turno where uid = '00000000-0000-0000-0000-000000004684';

-- 3. Reportes: por turno y paradas, cuadrados contra el resumen de P1 (como administrador).
insert into auth.users (email) values ('adm468@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab468@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
select min(fecha) as desde, max(fecha) as hasta from public.turnos_planta where fecha >= (select max(fecha) - 90 from public.turnos_planta) \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
create temp table t468 as select public.turnos_produccion(:'desde', :'hasta') as filas, public.resumen_produccion(:'desde', :'hasta') as res,
                                 public.paradas_produccion(:'desde', :'hasta') as par;
select pg_temp.verificar((select jsonb_array_length(filas) from t468) = (select count(*) from public.turnos_planta where fecha between :'desde' and :'hasta'),
  'una fila por turno del período');
select pg_temp.verificar(not exists (
  select 1 from t468, jsonb_array_elements(res) r
   where abs((r ->> 'envasado_kg')::numeric - (select coalesce(sum((f ->> 'envasado_kg')::numeric), 0) from jsonb_array_elements(filas) f
                                                where f ->> 'linea_id' = r ->> 'linea_id')) > 0.05),
  'la suma de los turnos = envasado del resumen, por línea');
select pg_temp.verificar(not exists (
  select 1 from t468, jsonb_array_elements(filas) f
   where abs((f ->> 'envasado_kg')::numeric - (select coalesce(sum((p ->> 'kg')::numeric), 0) from jsonb_array_elements(f -> 'productos') p)) > 0.05
     and not exists (select 1 from public.eventos_turno e where e.turno_id = (f ->> 'id')::uuid and e.tipo = 'muestra' and e.anulado_en is null)),
  'los productos de cada turno suman su envasado');
select pg_temp.verificar(not exists (select 1 from t468, jsonb_array_elements(filas) f
   where (f ->> 'disponibilidad_pct')::numeric not between 0 and 100 or (f ->> 'marcha_h')::numeric < 0),
  'disponibilidad entre 0 y 100 y horas de marcha no negativas');
select pg_temp.verificar((select jsonb_array_length(par) from t468) = (
  select count(*) from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
   where e.tipo = 'parada' and e.anulado_en is null and t.fecha between :'desde' and :'hasta'), 'una fila por parada no anulada');
select pg_temp.verificar(not exists (select 1 from t468, jsonb_array_elements(par) p
   where p ->> 'tipo' not in ('planificada', 'no_planificada', 'externa') or (p ->> 'minutos')::numeric < 0),
  'cada parada con tipo válido y minutos');
select pg_temp.verificar(pg_temp.error_de($$select public.turnos_produccion(current_date - 100, current_date)$$) like '%93 días%', 'por turno: más de 93 días se rechaza');
select pg_temp.verificar(pg_temp.error_de($$select public.paradas_produccion(current_date, current_date - 1)$$) like 'Elija el período%', 'paradas: período al revés se rechaza');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.turnos_produccion(current_date - 7, current_date)$$) is not null, 'la tableta de planta no ve el reporte por turno');
select pg_temp.verificar(pg_temp.error_de($$select public.paradas_produccion(current_date - 7, current_date)$$) is not null, 'la tableta de planta no ve el reporte de paradas');
reset role;
select pg_temp.verificar(not has_function_privilege('anon', 'public.turnos_produccion(date,date,uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.paradas_produccion(date,date,uuid)', 'execute'), 'anon no ejecuta los reportes');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.exigir_equipo_falla()', 'execute'), 'el disparador no lo ejecutan usuarios');
