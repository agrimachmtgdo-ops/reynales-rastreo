-- Control de producción · Turnos T0: datos confiables.
-- Las horas de los turnos de prueba se arman alrededor de la hora actual de La Paz,
-- así la prueba pasa a cualquier hora del día.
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

insert into auth.users (email) values ('adm199@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab199@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

-- Turnos de prueba alrededor de la hora actual (La Paz).
select (now() at time zone 'America/La_Paz')::date as hoy \gset
select ((now() - interval '1 hour') at time zone 'America/La_Paz')::date as f_actual \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T0 actual', ((now() - interval '1 hour') at time zone 'America/La_Paz')::time(0),
                     ((now() + interval '1 hour') at time zone 'America/La_Paz')::time(0), 91) returning id as pl_actual \gset
select ((now() - interval '8 hours') at time zone 'America/La_Paz')::date as f_lejos \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden)
values ('T0 pasado', ((now() - interval '8 hours') at time zone 'America/La_Paz')::time(0),
                     ((now() - interval '5 hours') at time zone 'America/La_Paz')::time(0), 92) returning id as pl_lejos \gset

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias)
values ('Producto 199', 'terminado', 'TZ', true, 90) returning id as prod \gset
insert into public.productos (nombre, tipo_material) values ('Soya 199', 'materia_prima') returning id as soya \gset
insert into public.productos (nombre, tipo_material) values ('Maíz 199', 'materia_prima') returning id as maiz \gset
select id as sub from public.productos where codigo = 'SP-PAR' \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('t_cero_a', 'Línea 199 A', 91, true, :'prod') returning id as la \gset
insert into public.lineas_planta (codigo, nombre, orden) values ('t_cero_b', 'Línea 199 B', 92) returning id as lb \gset
insert into public.etapas_planta (linea_id, orden, nombre) values (:'la', 1, 'Molienda 199') returning id as etapa \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-199', 'Silo 199', 'silo') returning id as silo \gset
insert into public.silos (codigo, nombre, tipo) values ('MZ-199', 'Silo maíz 199', 'silo') returning id as silo_mz \gset

-- Soya en SL-199 (10.000 kg) y maíz en MZ-199.
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'soya', 'S199-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 10000, :'silo') returning id as lote_s \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_s', 'recepcion', 10000);
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, clase, kg_producidos, silo_id)
values (:'maiz', 'M199-A', current_date - 1, 'granel', 'liberado', 'materia_prima', 5000, :'silo_mz') returning id as lote_m \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'lote_m', 'recepcion', 5000);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 199', '4821', true) as jefe \gset
reset role;

-- Turno olvidado en la línea B: empezó hace dos días y sigue abierto.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en)
values (:'lb', :'hoy'::date - 2, :'pl_actual', :'jefe', now() - interval '2 days') returning id as tv \gset

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;

-- 5 · Abrir solo el turno de la hora actual
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '4821', '[]')$$, :'la', :'pl_lejos', :'f_lejos', :'jefe'))
  like '%no corresponde a esta hora%', 'no se abre un turno que terminó hace 5 horas');
-- 12 · Día con el parte aprobado
reset role;
insert into public.partes_diarios (fecha, estado, copia) values (:'f_actual', 'aprobado', '{}');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.abrir_turno('%s', '%s', '%s', '%s', '4821', '[]')$$, :'la', :'pl_actual', :'f_actual', :'jefe'))
  like 'El parte del % ya está aprobado%', 'no se abre un turno en un día con el parte aprobado');
reset role;
delete from public.partes_diarios where fecha = :'f_actual';
set role authenticated;
select public.abrir_turno(:'la', :'pl_actual', :'f_actual', :'jefe', '4821', '[]') ->> 'turno_id' as t1 \gset
select pg_temp.verificar(:'t1' <> '', 'se abre el turno de la hora actual');

-- 1 · El turno olvidado ya no acepta registros; solo se cierra
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"hola"}')$$, :'tv', gen_random_uuid()))
  like 'Este turno terminó a las __:__. Ciérrelo para abrir el siguiente.', 'el turno vencido no acepta registros');
select pg_temp.verificar(pg_temp.error_de(format($$select public.transferir_subproducto('%s', '{"uid":"%s","producto_id":"%s","silo_id":"%s","kg":10}')$$, :'tv', gen_random_uuid(), :'sub', :'silo'))
  like 'Este turno terminó%', 'el turno vencido no acepta transferencias');
select pg_temp.verificar((select public.cerrar_turno(:'tv', :'jefe', '4821', 'Cierre tardío', '[]') ->> 'estado') = 'ok', 'el turno vencido se puede cerrar');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"nota","nota":"hola"}')$$, :'tv', gen_random_uuid()))
  like 'Este turno terminó a las __:__: ya no admite registros%', 'cerrado tarde no abre otra ventana de 2 horas');

-- 28 · Datos mal escritos: mensaje claro
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"merma","kg":"abc"}')$$, :'t1', gen_random_uuid()))
  like 'Hay un dato mal escrito%', 'kg con letras: mensaje claro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"no-es-uuid","tipo":"nota","nota":"hola"}')$$, :'t1'))
  like 'Hay un dato mal escrito%', 'identificador mal formado: mensaje claro');
select pg_temp.verificar(pg_temp.error_de(format($$select public.envasar_turno('%s', '{"uid":"%s","producto_id":"x","presentacion":"saco_50","unidades":1}')$$, :'t1', gen_random_uuid()))
  like 'Hay un dato mal escrito%', 'envasar con un código mal formado: mensaje claro');

-- 13 · Turno vacío: sin semáforo rojo ni «Falta la humedad»
reset role;
select public.calcular_balance_planta(:'la', array[:'t1']::uuid[]) as b0 \gset
select pg_temp.verificar(:'b0'::jsonb ->> 'semaforo' = 'sin_datos'
  and not exists (select 1 from jsonb_array_elements(:'b0'::jsonb -> 'avisos') a where a ->> 'tipo' = 'sin_humedad'), 'turno vacío: sin datos y sin aviso de humedad');
set role authenticated;

-- 18 · Humedad desde 2 %
select pg_temp.verificar((select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'humedad', 'etapa_id', :'etapa', 'valor', 4.5)) ->> 'estado') = 'ok', 'se anota una humedad de 4,5 %');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"humedad","etapa_id":"%s","valor":1.5}')$$, :'t1', gen_random_uuid(), :'etapa'))
  like 'La humedad va de 2 a 30 %', 'una humedad de 1,5 % se rechaza');

-- 4 · Consumo: no se consume más de lo que hay
select gen_random_uuid() as uc \gset
select pg_temp.verificar((select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', :'uc', 'tipo', 'consumo', 'kg', 6000, 'silo_id', :'silo', 'clase', 'materia_prima')) ->> 'estado') = 'ok', 'consumo de 6.000 kg');
select pg_temp.verificar((select public.registrar_evento_turno(:'t1', jsonb_build_object('uid', :'uc', 'tipo', 'consumo', 'kg', 6000, 'silo_id', :'silo', 'clase', 'materia_prima')) ->> 'estado') = 'repetido', 'el mismo envío responde «repetido»');
select pg_temp.verificar(pg_temp.error_de(format($$select public.registrar_evento_turno('%s', '{"uid":"%s","tipo":"consumo","kg":6000,"silo_id":"%s","clase":"materia_prima"}')$$, :'t1', gen_random_uuid(), :'silo'))
  like 'El silo SL-199 tiene 4.000 kg disponibles%', 'no se consume más de lo que queda');
reset role;
select pg_temp.verificar((select saldo_kg = 4000 from public.lotes_producidos where id = :'lote_s'), 'el lote queda con 4.000 kg');

-- 2 · Base seca sin humedad de entrada: «incompleto», nunca rojo
select public.calcular_balance_planta(:'la', array[:'t1']::uuid[]) as b1 \gset
select pg_temp.verificar(:'b1'::jsonb ->> 'semaforo' = 'incompleto', 'sin humedad de entrada el semáforo es «incompleto»');

-- 12 · Reabrir un turno de un día con el parte aprobado pasa el parte a «reabierto»
select fecha as f_tv from public.turnos_planta where id = :'tv' \gset
insert into public.partes_diarios (fecha, estado, copia) values (:'f_tv', 'aprobado', '{"lineas":[]}');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.reabrir_turno(:'tv', 'Faltó registrar la transferencia');
reset role;
select pg_temp.verificar((select estado = 'reabierto' and jsonb_array_length(historial) = 1 and historial -> 0 ->> 'motivo' like 'Se reabrió un turno:%'
                            from public.partes_diarios where fecha = :'f_tv'), 'el parte del día pasa a «reabierto» con su historial');

-- 1 · Tras la reapertura hay 2 horas para corregir; 16 · un solo tipo por silo
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.transferir_subproducto('%s', '{"uid":"%s","producto_id":"%s","silo_id":"%s","kg":300}')$$, :'tv', gen_random_uuid(), :'sub', :'silo_mz'))
  like 'El silo MZ-199 todavía tiene Maíz 199%', 'no se transfiere subproducto a un silo con otro producto');
reset role;
insert into public.silos (codigo, nombre, tipo) values ('SP-199', 'Subproducto 199', 'silo') returning id as silo_sp \gset
set role authenticated;
select pg_temp.verificar((select public.transferir_subproducto(:'tv', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'sub', 'silo_id', :'silo_sp', 'kg', 300)) ->> 'estado') = 'ok', 'el turno reabierto acepta la transferencia a un silo libre');

-- 14 · Salida sin consumo: rojo con aviso
reset role;
select public.calcular_balance_planta(:'lb', array[:'tv']::uuid[]) as b2 \gset
select pg_temp.verificar(:'b2'::jsonb ->> 'semaforo' = 'rojo'
  and exists (select 1 from jsonb_array_elements(:'b2'::jsonb -> 'avisos') a where a ->> 'tipo' = 'sin_consumo'), 'salida sin consumo: rojo con el aviso «sin_consumo»');

-- 15 · Anular el único envasado deja el lote en 0
set role authenticated;
select public.envasar_turno(:'t1', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 10, 'jefe_id', :'jefe', 'pin', '4821')) as r_env \gset
select evento_id from (select (:'r_env'::jsonb ->> 'evento_id') as evento_id) q \gset
select public.anular_evento_turno(:'evento_id', 'Error de conteo');
reset role;
select pg_temp.verificar((select kg_producidos = 0 and unidades_producidas = 0 and saldo_kg = 0 and saldo_unidades = 0
                            from public.lotes_producidos where id = (:'r_env'::jsonb ->> 'lote_id')::uuid), 'anular el único envasado deja el lote en 0 kg y 0 sacos');

-- Datos para la prueba de dos consumos a la vez (run-local.sh)
create table public._prueba_t0 (turno uuid, silo uuid, lote uuid, tab uuid);
insert into public._prueba_t0 values (:'t1', :'silo', :'lote_s', :'tab');
