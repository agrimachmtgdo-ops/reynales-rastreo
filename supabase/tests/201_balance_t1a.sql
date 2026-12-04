-- Control de producción · T1a: cálculo honesto del balance (hallazgos 2, 8, 9 y 18).
-- Las horas de los turnos se arman alrededor de la hora actual de La Paz.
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

insert into auth.users (email) values ('adm201@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab201@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('pro201@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('com201@reynales.test') returning id as com \gset
insert into auth.users (email) values ('ger201@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = :'ger';

select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
-- Otras pruebas dejan turnos de hoy abiertos: se corren a otra fecha para que el día sea solo de esta prueba.
update public.turnos_planta set fecha = fecha - 3650 where fecha = :'f_actual';
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T1a actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                      ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 93) returning id as pl \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T1a ayer', '06:00', '14:00', 94) returning id as pl_ayer \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Harina 201', 'terminado', 'HZ', true, 90) returning id as prod \gset
insert into public.productos (nombre, tipo_material) values ('Soya 201', 'materia_prima') returning id as soya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_uno_a', 'Línea 201 A', 93, true, :'prod') returning id as la \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_uno_b', 'Línea 201 B', 94, true, :'prod') returning id as lb \gset
insert into public.etapas_planta (linea_id, orden, nombre, humedad_entrada) values (:'la', 1, 'Alimentación 201', true) returning id as e_ent \gset
insert into public.etapas_planta (linea_id, orden, nombre, humedad_salida) values (:'la', 2, 'Envasado 201', true) returning id as e_sal \gset
insert into public.etapas_planta (linea_id, orden, nombre, humedad_salida) values (:'lb', 1, 'Envasado 201 B', true) returning id as e_sal_b \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-201', 'Silo 201', 'silo') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'soya', 'S201-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 30000, :'silo') returning id as lote_s \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_s', 'recepcion', 30000);
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Polvo 201', 'descarte', 1) returning id as m_desc \gset
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Quebrado 201', 'alimento_animal', 2) returning id as m_alim \gset

-- Columnas nuevas con sus valores iniciales: la tolerancia de 1 % queda para la semana.
select pg_temp.verificar((select tolerancia_turno_pct = 2.5 and tolerancia_dia_pct = 1.5 and tolerancia_balance_pct = 1
                            from public.lineas_planta where id = :'la'), 'tolerancias iniciales: turno 2,5 %, día 1,5 %, semana 1 %');

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 201', '4821', true) as jefe \gset

-- Turno de ayer en la línea B con humedad de salida medida (no debe usarse hoy).
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id)
values (:'lb', :'f_actual'::date - 1, :'pl_ayer', :'jefe', now() - interval '1 day', 'cerrado', now() - interval '20 hours', :'jefe') returning id as t_ayer \gset
insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor) values (:'t_ayer', gen_random_uuid(), 'humedad', :'e_sal_b', 7.5);

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.abrir_turno(:'la', :'pl', :'f_actual', :'jefe', '4821', '[]') ->> 'turno_id' as t1 \gset
select public.abrir_turno(:'lb', :'pl', :'f_actual', :'jefe', '4821', '[]') ->> 'turno_id' as tb \gset

-- 8 · Merma con destino
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 10000, 'silo_id', :'silo', 'clase', 'materia_prima'));
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'e_ent', 'valor', 12));
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 300, 'motivo_id', :'m_desc'));
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 200, 'motivo_id', :'m_desc', 'destino', 'reproceso'));
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'merma', 'kg', 100, 'motivo_id', :'m_alim'));
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"merma","kg":10,"motivo_id":"%s","destino":"basura"}')$$, :'t1', gen_random_uuid(), :'m_desc'))
  like 'Elija a dónde va la merma%', 'un destino que no existe se rechaza');
reset role;
select pg_temp.verificar((select array_agg(destino order by kg) = '{alimento_animal,reproceso,descarte}'
                            from public.eventos_turno where turno_id = :'t1' and tipo = 'merma'),
  'sin destino se toma el del motivo; el elegido se respeta');

-- 18 · Humedad de salida ponderada por kg: 5.000 kg a 8 % y 3.000 kg a 7 % → 7,63 %
set role authenticated;
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'e_sal', 'valor', 8)) ->> 'evento_id' as h1 \gset
select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 100, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'evento_id' as v1 \gset
select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'e_sal', 'valor', 7)) ->> 'evento_id' as h2 \gset
select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 60, 'jefe_id', :'jefe', 'pin', '4821')) ->> 'evento_id' as v2 \gset
reset role;
update public.eventos_turno set registrado_en = now() - interval '50 minutes' where id = :'h1';
update public.eventos_turno set registrado_en = now() - interval '40 minutes' where id = :'v1';
update public.eventos_turno set registrado_en = now() - interval '30 minutes' where id = :'h2';
update public.eventos_turno set registrado_en = now() - interval '20 minutes' where id = :'v2';
select public.calcular_balance_planta(:'la', array[:'t1']::uuid[], 'turno') as b1 \gset
select pg_temp.verificar((:'b1'::jsonb -> 'humedad_salida' ->> 'pct')::numeric = 7.63, 'humedad de salida ponderada por kg: 7,63 %');
select pg_temp.verificar((:'b1'::jsonb -> 'humedad_salida' ->> 'medidas')::int = 2, 'cuenta las 2 medidas de salida');
-- 2 · Humedad de entrada medida en la alimentación de la extrusora
select pg_temp.verificar((:'b1'::jsonb -> 'entradas' ->> 'humedad_pct')::numeric = 12 and :'b1'::jsonb -> 'entradas' ->> 'humedad_origen' = 'medida',
  'humedad de entrada: la medida en la alimentación (12 %)');
-- 8 · El reproceso no es pérdida
select pg_temp.verificar((:'b1'::jsonb ->> 'merma_kg')::numeric = 400
                         and (:'b1'::jsonb -> 'merma_destino' ->> 'reproceso_kg')::numeric = 200
                         and (:'b1'::jsonb -> 'merma_destino' ->> 'recuperado_kg')::numeric = 100
                         and (:'b1'::jsonb -> 'merma_destino' ->> 'descarte_kg')::numeric = 300, 'merma que sale: 400 kg; reproceso 200 kg aparte');
-- Diferencia en materia seca: 8.800 − (400 × 0,88 + 8.000 × 0,9237) = 1.058,6 kg
select pg_temp.verificar(abs((:'b1'::jsonb ->> 'diferencia_ms_kg')::numeric - 1058.6) < 1, 'diferencia en materia seca con humedad ponderada');
-- 9 · Tolerancia según el periodo
select pg_temp.verificar((:'b1'::jsonb ->> 'tolerancia_pct')::numeric = 2.5 and :'b1'::jsonb ->> 'periodo' = 'turno', 'el turno usa la tolerancia de 2,5 %');
select pg_temp.verificar((public.calcular_balance_planta(:'la', array[:'t1']::uuid[], 'dia') ->> 'tolerancia_pct')::numeric = 1.5, 'el día usa 1,5 %');
select pg_temp.verificar((public.calcular_balance_planta(:'la', array[:'t1']::uuid[], 'semana') ->> 'tolerancia_pct')::numeric = 1, 'la semana usa 1 %');

-- 2 · Línea B: envasa sin medir la humedad de salida; la de ayer no se usa → incompleto
set role authenticated;
select public.registrar_evento_turno(:'tb', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'kg', 3000, 'silo_id', :'silo', 'clase', 'materia_prima'));
select public.envasar_turno(:'tb', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 20, 'jefe_id', :'jefe', 'pin', '4821'));
reset role;
select public.calcular_balance_planta(:'lb', array[:'tb']::uuid[], 'turno') as b2 \gset
select pg_temp.verificar(:'b2'::jsonb ->> 'semaforo' = 'incompleto' and :'b2'::jsonb -> 'humedad_salida' = 'null'::jsonb,
  'sin humedad de salida en el turno: incompleto (no toma la de ayer)');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'b2'::jsonb -> 'avisos') a where a ->> 'tipo' = 'sin_humedad_salida'),
  'aviso «sin_humedad_salida»');

-- 9 · Salió más de lo que entró: error de datos (antes que «incompleto»)
set role authenticated;
select public.envasar_turno(:'tb', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 60, 'jefe_id', :'jefe', 'pin', '4821'));
reset role;
select public.calcular_balance_planta(:'lb', array[:'tb']::uuid[], 'turno') as b3 \gset
select pg_temp.verificar(:'b3'::jsonb ->> 'semaforo' = 'error_datos'
  and exists (select 1 from jsonb_array_elements(:'b3'::jsonb -> 'avisos') a where a ->> 'tipo' = 'error_datos' and a ->> 'texto' like '%1000 kg de más%'),
  '4.000 kg envasados con 3.000 kg consumidos: error de datos');

-- Cierre de ambos turnos (la tableta)
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '4821', null, '[]');
reset role;
-- Producción anota una nota en el turno B (así «registró» ese turno).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_evento_turno(:'tb', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'nota', 'nota', 'Revisé la balanza'));
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tb', :'jefe', '4821', null, '[]');

-- Decisión 1 · Quién aprueba
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'t1')) like 'Solo producción o el administrador aprueban%', 'la cuenta de planta no aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'tb')) like 'Usted registró este turno%', 'quien registró el turno no lo aprueba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_parte_diario('%s', '{}', '{}')$$, :'f_actual')) like 'Usted registró Línea 201 B%', 'tampoco aprueba el día que tiene su turno');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_turno('%s')$$, :'tb')) like '%error de datos%', 'un turno con error de datos no se aprueba');
select pg_temp.verificar(pg_temp.error_de(format($$select public.aprobar_parte_diario('%s', '{}', '{}')$$, :'f_actual')) like 'El balance de Línea 201 B tiene un error de datos%', 'un día con error de datos no se aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_turno(:'t1');
reset role;
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' from public.turnos_planta where id = :'t1'), 'producción aprueba un turno que no registró');

-- Gerencia reabre
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.reabrir_turno(:'t1', 'Revisar la humedad');
reset role;
select pg_temp.verificar((select estado = 'abierto' from public.turnos_planta where id = :'t1'), 'gerencia reabre un turno');

-- Decisión 2 · Quién ve el balance
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.balance_turno(:'t1') ->> 'linea') = 'Línea 201 A', 'gerencia ve el balance del turno');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.balance_turno('%s')$$, :'t1')) like 'El balance de planta lo ven%', 'comercial no ve el balance del turno');
select pg_temp.verificar(pg_temp.error_de(format($$select public.balance_dia('%s')$$, :'f_actual')) like 'El balance de planta lo ven%', 'comercial no ve el balance del día');
select pg_temp.verificar(pg_temp.error_de(format($$select public.semaforo_turnos(array['%s']::uuid[])$$, :'tb')) like 'El balance de planta lo ven%', 'comercial no ve el semáforo');
reset role;

-- 9 · Tres tolerancias desde Catálogos
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_balance_linea('%s', 2, 12, 1, null)$$, :'la')) like 'Cada tolerancia va de 0,1 a 10 %', 'una tolerancia de 12 % se rechaza');
select public.guardar_balance_linea(:'la', 2, 1.2, 0.8, null);
select pg_temp.verificar((select (b ->> 'tolerancia_pct')::numeric = 1.2 and (b -> 'tolerancias' ->> 'semana')::numeric = 0.8
                            from jsonb_array_elements(public.balance_dia(:'f_actual')) b where b ->> 'linea' = 'Línea 201 A'),
  'el balance del día usa la tolerancia del día guardada');
reset role;

create table public._prueba_t1a (turno uuid);
insert into public._prueba_t1a values (:'t1');
