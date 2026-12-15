-- Producción · ajuste de envasado controlado: si el silo no alcanza se toma de los otros silos de la línea y un turno
-- registrado después del envasado no vuelve a sumar lo que ya salió en sacos (auditoría del cárdex de harina, 15-dic).
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

insert into auth.users (email) values ('adm514@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab514@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 514', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 514', 'materia_prima', 'SY') returning id as psoya \gset
create temp table his_activos_514 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_514);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 514', '5141', true) as jefe \gset
reset role;

-- Una extrusora de 1.000 kg/h, factor 1,00: 12.000 kg por turno de 12 h. Tres silos grandes.
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_ajuste_controlado', 'Harina 514', 514, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 514', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('AEC-01', 'Harina 514 uno', 100000, :'prod', :'lin') returning id as ya \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('AEC-02', 'Harina 514 dos', 100000, :'prod', :'lin') returning id as yb \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('AEC-03', 'Harina 514 tres', 100000, :'prod', :'lin') returning id as yc \gset
insert into public.silos (codigo, nombre) values ('SY-514', 'Soya 514') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'ya', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SY-514-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Y514', '06:00', '18:00', 1, :'lin') returning id as pl \gset

-- Turno cargado después de los hechos (registro tardío): cuenta el horario de la plantilla, 12 h.
create function pg_temp.turno(p_linea uuid, p_pl uuid, p_jefe uuid, p_tab uuid, p_dias int) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin, registro_tardio)
  values (p_linea, current_date - p_dias, p_pl, p_jefe, ((current_date - p_dias) + time '06:00') at time zone 'America/La_Paz',
          'abierto', p_tab, '06:00', '18:00', true)
  returning id into v;
  return v;
end $$;
create function pg_temp.envasar(p_silo uuid, p_prod uuid, p_jefe uuid, p_sacos integer, p_en timestamptz) returns jsonb language plpgsql as $$
begin
  return public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', p_silo, 'producto_id', p_prod,
           'presentacion', 'saco_50', 'unidades', p_sacos, 'jefe_id', p_jefe, 'pin', '5141', 'nave', 'Nave 514',
           'envasado_en', coalesce(p_en, now())));
end $$;
grant execute on function pg_temp.envasar(uuid, uuid, uuid, integer, timestamptz) to authenticated;
create function pg_temp.granel_linea(p_linea uuid) returns numeric language sql as $$
  select coalesce(sum(l.saldo_kg), 0) from public.lotes_producidos l join public.silos s on s.id = l.silo_id
   where s.linea_id = p_linea and l.clase = 'terminado' and l.presentacion = 'granel'
$$;

select pg_temp.verificar((select not activo from public.controles_produccion where clave = 'envasado_ajuste_controlado'),
  'el interruptor nace apagado');
update public.controles_produccion set activo = true where clave = 'envasado_ajuste_controlado';

-- 1. Turno normal registrado a tiempo: 12.000 kg a AEC-01.
select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 3) as t1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '5141', null, '[]'::jsonb) as c1 \gset
reset role;
select pg_temp.verificar(public.saldo_silo(:'ya') = 12000, 'turno 1: 12.000 kg en AEC-01');

-- 2. Se envasa desde AEC-02 (vacío en el sistema): sale de AEC-01, sin ajuste.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'yb', :'prod', :'jefe', 200, null) as v2 \gset
reset role;
select pg_temp.verificar((:'v2'::jsonb ->> 'ajuste_kg')::numeric = 0 and (:'v2'::jsonb ->> 'otros_silos_kg')::numeric = 10000,
  'envasar 10.000 kg desde un silo vacío toma de los otros silos de la línea y no crea ajuste');
select pg_temp.verificar(:'v2'::jsonb -> 'partes' -> 0 ->> 'silo' = 'AEC-01' and public.saldo_silo(:'ya') = 2000
                         and public.saldo_silo(:'yb') = 0,
  'la parte dice de qué silo salió y AEC-01 queda con 2.000 kg');
select pg_temp.verificar(not exists (select 1 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                                      join public.silos s on s.id = l.silo_id where s.linea_id = :'lin' and m.tipo = 'ajuste'),
  'ningún ajuste en la línea');

-- 3. Ayer al mediodía se envasaron 8.000 kg desde AEC-01 sin haber registrado el turno de ayer: ajuste de 6.000 pendiente.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'ya', :'prod', :'jefe', 160, ((current_date - 1) + time '12:00') at time zone 'America/La_Paz') as v3 \gset
reset role;
select pg_temp.verificar((:'v3'::jsonb ->> 'ajuste_kg')::numeric = 6000, 'faltan 6.000 kg en toda la línea: ajuste de 6.000');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 6000 from public.ajustes_envasado where linea_id = :'lin'),
  'el ajuste queda anotado como pendiente');
select pg_temp.verificar((select motivo like '%pendiente del turno que falta o de un conteo' from public.movimientos_lote
                           where envasado_silo_id = (:'v3'::jsonb ->> 'id')::uuid and tipo = 'ajuste'),
  'el motivo del ajuste dice que espera el turno o un conteo');

-- 4. Se registra el turno de ayer (06:00 a 18:00): 12.000 kg, de los que 6.000 (hasta el mediodía) ya salieron en sacos.
select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 1) as t2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefe', '5141', null, '[]'::jsonb) as c2 \gset
reset role;
select pg_temp.verificar((select coalesce(sum(kg), 0) = 6000 from public.eventos_turno
                           where turno_id = :'t2' and tipo = 'llenado' and anulado_en is null),
  'el turno registrado tarde llena solo 6.000 kg (no vuelve a sumar lo ya envasado)');
select pg_temp.verificar(pg_temp.granel_linea(:'lin') = 6000, 'a granel en la línea quedan 6.000 kg, lo real');
select pg_temp.verificar((select kg = 6000 from public.ajustes_envasado_absorcion where turno_id = :'t2')
                         and not exists (select 1 from public.ajustes_envasado_absorcion where turno_id = :'t1'),
  'lo descontado queda anotado y el turno ya registrado antes no descuenta nada');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar((select pendiente_kg = 0 and descontado_kg = 6000 from public.ajustes_envasado_pendientes(:'lin')),
  'el ajuste queda explicado por el turno: nada pendiente de conteo');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'sa') = 200000 - 2 * round(12000 * 1000 / 970.0, 1),
  'la soya del turno sale completa (12.000 kg de harina)');

-- 5. Recalcular el turno no duplica.
select public.asentar_estimado_turno(:'t2', false) as r5 \gset
select pg_temp.verificar(pg_temp.granel_linea(:'lin') = 6000
                         and (select count(*) = 1 and sum(kg) = 6000 from public.ajustes_envasado_absorcion where turno_id = :'t2'),
  'un recálculo deja los mismos 6.000 kg');

-- 6. Con el interruptor apagado todo sigue como antes: ajuste en el silo, sin tomar de otros silos ni anotarlo.
update public.controles_produccion set activo = false where clave = 'envasado_ajuste_controlado';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.envasar(:'yc', :'prod', :'jefe', 40, null) as v6 \gset
reset role;
select pg_temp.verificar((:'v6'::jsonb ->> 'ajuste_kg')::numeric = 2000 and (:'v6'::jsonb ->> 'otros_silos_kg')::numeric = 0
                         and (select count(*) = 1 from public.ajustes_envasado where linea_id = :'lin'),
  'apagado: el silo vacío crea su ajuste como antes y no se anota');

-- 7. Las tablas y la función interna quedan cerradas para la app.
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.absorber_ajustes_envasado(uuid, numeric, jsonb)', 'execute')
                         and not has_table_privilege('authenticated', 'public.ajustes_envasado', 'select')
                         and not has_table_privilege('anon', 'public.ajustes_envasado_absorcion', 'select')
                         and not has_function_privilege('anon', 'public.ajustes_envasado_pendientes(uuid)', 'execute'),
  'tablas y función interna cerradas para la app');

update public.motivos_planta set activo = true where id in (select id from his_activos_514);
select set_config('request.jwt.claims', '', false) \gset
