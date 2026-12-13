-- Módulo de Producción v2 · P1: resumen por período y línea. Pruebas de cuadre contra las piezas del Parte diario y
-- del Balance (calcular_balance_planta) y contra los eventos de cada turno, con los datos de todas las pruebas anteriores.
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

create temp table r467 as
  select l.id, l.nombre, l.registro_produccion, public.resumen_produccion_linea(l.id, '2000-01-01', '2100-12-31') as r
    from public.lineas_planta l where exists (select 1 from public.turnos_planta t where t.linea_id = l.id);

select pg_temp.verificar((select count(*) from r467) >= 3, 'hay líneas con turnos para cuadrar');

-- 1. Cada día del resumen = el cálculo del Parte diario (calcular_balance_planta del día).
select pg_temp.verificar(not exists (
  select 1 from r467, jsonb_array_elements(r467.r -> 'dias') d
   where abs(coalesce((d ->> 'envasado_kg')::numeric, 0) - coalesce((public.calcular_balance_planta(r467.id,
           (select array_agg(t.id order by t.abierto_en) from public.turnos_planta t where t.linea_id = r467.id and t.fecha = (d ->> 'fecha')::date), 'dia') ->> 'envasado_kg')::numeric, 0)) > 0.05),
  'cada día del resumen cuadra con el Parte diario');

-- 2. El total es la suma de los días (envasado, llenado, materia prima, mermas).
select pg_temp.verificar(not exists (
  select 1 from r467
   where abs((r ->> 'envasado_kg')::numeric - (select coalesce(sum((d ->> 'envasado_kg')::numeric), 0) from jsonb_array_elements(r -> 'dias') d)) > 0.05
      or abs((r ->> 'llenado_kg')::numeric - (select coalesce(sum((d ->> 'llenado_kg')::numeric), 0) from jsonb_array_elements(r -> 'dias') d)) > 0.05
      or abs((r ->> 'materia_prima_kg')::numeric - (select coalesce(sum((d ->> 'materia_prima_kg')::numeric), 0) from jsonb_array_elements(r -> 'dias') d)) > 0.05
      or abs((r ->> 'descarte_kg')::numeric - (select coalesce(sum((d ->> 'descarte_kg')::numeric), 0) from jsonb_array_elements(r -> 'dias') d)) > 0.05),
  'el total del período es la suma de sus días');

-- 3. Producción de la semana = Balance semanal (calcular_balance_planta con los turnos de la semana).
select pg_temp.verificar(not exists (
  select 1 from r467, lateral (select date_trunc('week', t.fecha)::date as lunes, array_agg(t.id) as turnos
                                 from public.turnos_planta t where t.linea_id = r467.id group by 1) s
   where abs(coalesce((public.calcular_balance_planta(r467.id, s.turnos, 'semana') ->> 'envasado_kg')::numeric, 0)
             - coalesce((public.resumen_produccion_linea(r467.id, s.lunes, s.lunes + 6) ->> 'envasado_kg')::numeric, 0)) > 0.05),
  'cada semana cuadra al kg con el Balance');

-- 4. Sin muestras de peso, lo envasado = suma de los eventos de envasado de sus turnos; y = productos de turno.
select pg_temp.verificar(not exists (
  select 1 from r467
   where not exists (select 1 from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                      where t.linea_id = r467.id and e.tipo = 'muestra' and e.anulado_en is null)
     and abs((r ->> 'envasado_kg')::numeric - (select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                                                where t.linea_id = r467.id and e.tipo = 'envasado' and e.anulado_en is null)) > 0.05),
  'sin muestras, lo envasado es la suma de los eventos');
select pg_temp.verificar(not exists (
  select 1 from r467
   where abs((select coalesce(sum((p ->> 'kg')::numeric), 0) from jsonb_array_elements(r -> 'productos') p where p ->> 'origen' = 'turno')
             - (select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.turnos_planta t on t.id = e.turno_id
                 where t.linea_id = r467.id and e.tipo = 'envasado' and e.anulado_en is null)) > 0.05),
  'los productos envasados en turno suman lo registrado');

-- 5. Lo oficial (solo días aprobados) nunca pasa del total; los provisionales se cuentan.
select pg_temp.verificar(not exists (select 1 from r467 where (r ->> 'envasado_oficial_kg')::numeric > (r ->> 'envasado_kg')::numeric + 0.05),
  'lo oficial no pasa del total');
select pg_temp.verificar(not exists (select 1 from r467 where (r ->> 'turnos')::int <> (r ->> 'aprobados')::int + (r ->> 'provisionales')::int),
  'turnos = aprobados + provisionales');

-- 6. Reparto del cierre del día: las mermas repartidas a los turnos suman exactamente las del cierre.
select pg_temp.verificar(not exists (
  select 1 from public.cierres_dia_planta c
   where c.estado <> 'anulado'
     and abs(coalesce(c.descarte_kg, 0) + coalesce(c.his_ext_kg, 0) + coalesce(c.reproceso_kg, 0)
             - (select coalesce(sum(e.kg), 0) from public.eventos_turno e where e.cierre_dia_id = c.id and e.tipo = 'merma' and e.anulado_en is null)) > 0.05),
  'las mermas repartidas suman el cierre del día');
-- 7. Balance de masa del cierre del día: salida = envasado + descarte + HIS-EXT + reproceso.
select pg_temp.verificar(not exists (
  select 1 from public.cierres_dia_planta c
   where c.estado <> 'anulado'
     and abs(c.salida_kg - (c.envasado_kg + coalesce(c.descarte_kg, 0) + coalesce(c.his_ext_kg, 0) + coalesce(c.reproceso_kg, 0))) > 0.05),
  'materia prima = envasado + mermas en cada cierre del día');

-- 8. Harina estimada: marcada como estimada, sin rendimiento (sería circular), con horas por equipo y silos.
select pg_temp.verificar(not exists (select 1 from r467 where registro_produccion = 'estimado'
   and ((r ->> 'estimado')::boolean is not true or r ->> 'rendimiento_pct' is not null or r -> 'harina' is null
        or (r ->> 'produccion_kg')::numeric <> (r ->> 'llenado_kg')::numeric)),
  'harina: estimada, sin rendimiento circular, producción = llenado');
select pg_temp.verificar(not exists (select 1 from r467 where registro_produccion = 'pesado'
   and ((r ->> 'produccion_kg')::numeric <> (r ->> 'envasado_kg')::numeric or r -> 'harina' <> 'null'::jsonb)),
  'línea pesada: producción = envasado');
select pg_temp.verificar(exists (select 1 from r467 where registro_produccion = 'estimado' and jsonb_array_length(r -> 'horas' -> 'equipos') > 0
                                   and (r -> 'horas' ->> 'disponibilidad_pct')::numeric between 0 and 100),
  'harina: horas de marcha por extrusora y disponibilidad entre 0 y 100');
select pg_temp.verificar(not exists (select 1 from r467 where registro_produccion = 'estimado'
   and abs(((r -> 'harina') ->> 'envasado_real_kg')::numeric - (r ->> 'envasado_kg')::numeric - ((r -> 'harina') ->> 'envasado_silo_kg')::numeric) > 0.05),
  'harina: envasado real = envasado en turno + envasado desde silo');

-- 9. Permisos: anon no entra; la interna no es para usuarios; el administrador sí ve el resumen.
select pg_temp.verificar(not has_function_privilege('anon', 'public.resumen_produccion(date,date,uuid)', 'execute'), 'anon no ejecuta el resumen');
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.resumen_produccion_linea(uuid,date,date)', 'execute'), 'la interna no la ejecutan usuarios');
insert into auth.users (email) values ('adm467@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab467@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.resumen_produccion(current_date - 30, current_date)) >= 1, 'el administrador ve el resumen de las líneas activas');
select pg_temp.verificar(pg_temp.error_de($$select public.resumen_produccion(current_date, current_date - 1)$$) like 'Elija el período%', 'período al revés se rechaza');
select pg_temp.verificar(pg_temp.error_de($$select public.resumen_produccion('2020-01-01', '2026-01-01')$$) like '%400 días%', 'período de más de 400 días se rechaza');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de($$select public.resumen_produccion(current_date - 7, current_date)$$) is not null, 'la tableta de planta no ve el resumen');
reset role;
