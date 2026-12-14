-- Producción · Registro del turno en planta (encargo A, observaciones del 13/12/2026): una sola duración desde la
-- apertura, horómetro imposible bloqueado, paradas recortadas a la apertura, merma con etapa del motivo y por línea.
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
create function pg_temp.hm(p timestamptz) returns text language sql as $$ select to_char(p at time zone 'America/La_Paz', 'HH24:MI') $$;
grant execute on function pg_temp.hm(timestamptz) to authenticated;

-- 0. Controles: los dos que solo impiden datos imposibles nacen encendidos; la etapa obligatoria, apagada.
select pg_temp.verificar((select activo and valor = 30 from public.controles_produccion where clave = 'horometro_dentro_turno'), 'horómetro dentro del turno: encendido, 30 min');
select pg_temp.verificar((select not activo from public.controles_produccion where clave = 'paradas_desde_apertura'), 'paradas desde la apertura: apagado');
select pg_temp.verificar((select not activo from public.controles_produccion where clave = 'merma_etapa_obligatoria'), 'merma con etapa obligatoria: apagado');

insert into auth.users (email) values ('adm489@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab489@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

-- Línea de harina con dos extrusoras de 130 kW (1.000 kg/h) con horómetro; plantilla de todo el día.
-- El turno se abrió hace 21 minutos (como el turno de ejemplo: 21:42 a 22:03).
select now() - interval '21 minutes' as abre \gset
select (:'abre'::timestamptz at time zone 'America/La_Paz')::date as fecha \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 489', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 489', '4891', true) as jefe \gset
reset role;
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_cuatro_ocho_nueve', 'Harina 489', 489, false, :'prod', 2000, 'estimado', 0.7) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora 1 · 489', 1000, 130, true) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, potencia_kw, horometro) values (:'lin', 'Extrusora 2 · 489', 1000, 130, true) returning id as e2 \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('Día 489', '00:00', '23:59', 1, :'lin') returning id as pl \gset
insert into public.etapas_planta (linea_id, nombre, orden) values (:'lin', 'Molienda 489', 1) returning id as et_mol \gset
insert into public.etapas_planta (linea_id, nombre, orden) values (:'lin', 'Extrusado 489', 2) returning id as et_ext \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'fecha', :'pl', :'jefe', :'abre', 'abierto', :'tab', '00:00', '23:59') returning id as t \gset

-- 1. Una sola duración: desde la apertura real, no desde el inicio de la plantilla.
select public.duracion_turno_interna(:'t') as d \gset
select pg_temp.verificar(:'d'::jsonb ->> 'origen' = 'apertura' and (:'d'::jsonb ->> 'minutos')::numeric between 20 and 22,
  'el turno abierto lleva 21 min desde la apertura');
select pg_temp.verificar((public.horas_equipos_turno(:'t') ->> 'turno_h')::numeric between 0.33 and 0.37,
  'las horas de los equipos cuentan desde la apertura (0,35 h), no desde las 00:00');

-- 1b. Un turno anterior a la migración (duracion_unica = false) conserva la cuenta por plantilla.
update public.turnos_planta set duracion_unica = false where id = :'t';
select pg_temp.verificar(public.duracion_turno_interna(:'t') ->> 'origen' = 'plantilla'
  and (public.duracion_turno_interna(:'t') ->> 'desde')::timestamptz = (:'fecha'::date + time '00:00') at time zone 'America/La_Paz',
  'un turno anterior a la duración única sigue contando desde el inicio de su plantilla');
update public.turnos_planta set duracion_unica = true where id = :'t';

-- 2. Parada que empieza antes de abrir: se recorta a la apertura. Una que terminó antes de abrir, se rechaza.
--    El control nace apagado; con el turno abierto tarde en el sistema (sin hora de marcha) no se toca la parada.
update public.controles_produccion set activo = true where clave = 'paradas_desde_apertura';
--    El horario del turno empieza 2 h antes de abrir, para que la prueba no dependa de la hora del día
--    (cerca de la medianoche, una plantilla de las 00:00 haría que el turno pareciera abierto a tiempo).
update public.turnos_planta set fecha = ((:'abre'::timestamptz - interval '2 hours') at time zone 'America/La_Paz')::date,
  hora_inicio = ((:'abre'::timestamptz - interval '2 hours') at time zone 'America/La_Paz')::time where id = :'t';
insert into public.motivos_planta (tipo, nombre, orden, lineas, categoria) values ('parada', 'Espera 489', 489, array[:'lin'::uuid], 'operacion') returning id as mpar \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', :'mpar', 'parada_tipo', 'externa',
  'inicio', pg_temp.hm(:'abre'::timestamptz - interval '50 minutes'), 'fin', pg_temp.hm(:'abre'::timestamptz - interval '30 minutes'))) as p0 \gset
reset role;
select pg_temp.verificar((select parada_inicio = date_trunc('minute', :'abre'::timestamptz - interval '50 minutes')
                            from public.eventos_turno where id = (:'p0'::jsonb ->> 'evento_id')::uuid),
  'turno abierto tarde (plantilla 00:00): la parada anterior a la apertura se acepta tal cual');
update public.eventos_turno set anulado_en = now(), motivo_anulacion = 'prueba 494' where id = (:'p0'::jsonb ->> 'evento_id')::uuid;
-- Plantilla que empieza a la hora de apertura: el turno se abrió a tiempo y la regla se aplica.
update public.turnos_planta set fecha = :'fecha', hora_inicio = (:'abre'::timestamptz at time zone 'America/La_Paz')::time where id = :'t';
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', :'mpar',
  'parada_tipo', 'no_planificada', 'inicio', pg_temp.hm(:'abre'::timestamptz - interval '12 minutes'),
  'fin', pg_temp.hm(:'abre'::timestamptz + interval '3 minutes'))) as p1 \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L::jsonb)', :'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parada',
  'motivo_id', :'mpar', 'parada_tipo', 'externa',
  'inicio', pg_temp.hm(:'abre'::timestamptz - interval '50 minutes'), 'fin', pg_temp.hm(:'abre'::timestamptz - interval '30 minutes'))))
  like '%terminó antes de que se abriera el turno%', 'una parada que terminó antes de abrir se rechaza');
reset role;
select pg_temp.verificar((select parada_inicio = date_trunc('minute', :'abre'::timestamptz) and minutos between 3 and 4
                            from public.eventos_turno where id = (:'p1'::jsonb ->> 'evento_id')::uuid),
  'la parada de 15 min que empezó 12 min antes de abrir queda desde la apertura (3 min)');
update public.controles_produccion set activo = false where clave = 'paradas_desde_apertura';
update public.turnos_planta set hora_inicio = '00:00' where id = :'t';

-- 3. Merma: sin etapa toma la del motivo (si es de la línea); con el control encendido, sin etapa se rechaza.
insert into public.motivos_planta (tipo, nombre, destino, orden, lineas, etapa_id)
values ('merma', 'Purga 489', 'reproceso', 489, array[:'lin']::uuid[], :'et_ext') returning id as mpurga \gset
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Barrido 489', 'reproceso', 490) returning id as mbarr \gset
set role authenticated;
select public.registrar_evento_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 25, 'motivo_id', :'mpurga')) as m1 \gset
reset role;
select pg_temp.verificar((select etapa_id = :'et_ext'::uuid from public.eventos_turno where id = (:'m1'::jsonb ->> 'evento_id')::uuid),
  'la merma sin etapa toma la etapa del motivo (Extrusado)');
update public.controles_produccion set activo = true where clave = 'merma_etapa_obligatoria';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_evento_turno(%L, %L::jsonb)', :'t',
  jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 5, 'motivo_id', :'mbarr'))) like 'Indique la etapa%',
  'con el control encendido, una merma sin etapa se rechaza');
reset role;
update public.controles_produccion set activo = false where clave = 'merma_etapa_obligatoria';

-- 4. Cierre: 1,0 h y 0,7 h de horómetro en un turno abierto 21 min es imposible y no cierra.
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t', :'jefe', '4891',
  jsonb_build_array(jsonb_build_object('equipo_id', :'e1', 'horometro', 1251.0, 'horometro_apertura', 1250.0),
                    jsonb_build_object('equipo_id', :'e2', 'horometro', 980.7, 'horometro_apertura', 980.0))))
  like 'El horómetro de Extrusora 1 · 489 marca 1,00 h de marcha, pero el turno lleva 0,3% h%', 'el cierre del ejemplo (1,0 h en 21 min) queda bloqueado');
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t', :'jefe', '4891',
  jsonb_build_array(jsonb_build_object('equipo_id', :'e1', 'horometro', 1250.5, 'horometro_apertura', 1250.0),
                    jsonb_build_object('equipo_id', :'e2', 'horometro', 980.2, 'horometro_apertura', 980.0))))
  is null, 'dentro de la tolerancia (0,5 h en 21 min + 30 min) sí cierra');
reset role;

-- 5. Turno cerrado: la duración termina en el cierre, no en el fin de la plantilla; la energía sale del horómetro.
select public.duracion_turno_interna(:'t') as d2 \gset
select pg_temp.verificar((:'d2'::jsonb ->> 'hasta')::timestamptz = (select cerrado_en from public.turnos_planta where id = :'t')
                         and (:'d2'::jsonb ->> 'horas')::numeric < 0.4, 'cerrado: la duración va de la apertura al cierre');
select public.energia_turno_interna(:'t') as en \gset
select pg_temp.verificar(abs((:'en'::jsonb ->> 'kwh')::numeric - (130 * least(0.5, (:'d2'::jsonb ->> 'horas')::numeric) + 130 * 0.2)) < 0.2,
  'la energía sale de las horas del horómetro (130 kW × 0,5 h + 130 kW × 0,2 h), no de las horas de la plantilla');

-- 6. Hora de marcha: la hora de la apertura no se guarda (vacío = desde la apertura).
set role authenticated;
select public.fijar_marcha_turno(:'t', (:'abre'::timestamptz at time zone 'America/La_Paz')::time) as fm \gset
reset role;
select pg_temp.verificar((select marcha_desde is null from public.turnos_planta where id = :'t'), 'la marcha desde la apertura queda vacía');

-- 7. Con el control apagado, vuelve la validación contra el horario de la plantilla (+30 min).
update public.controles_produccion set activo = false where clave = 'horometro_dentro_turno';
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'fecha'::date + 1, :'pl', :'jefe', now() - interval '20 minutes', 'abierto', :'tab', '00:00', '23:59') returning id as t2 \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L::jsonb)', :'t2', :'jefe', '4891',
  jsonb_build_array(jsonb_build_object('equipo_id', :'e1', 'horometro', 1252.0), jsonb_build_object('equipo_id', :'e2', 'horometro', 981.0)))) is null,
  'apagado: 1,5 h en un turno de 20 min se acepta como antes');
reset role;
update public.controles_produccion set activo = true where clave = 'horometro_dentro_turno';
update public.motivos_planta set activo = false where id in (:'mpurga', :'mbarr', :'mpar');
