-- Control de producción · Fase 3a: balance del turno y del día.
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

insert into auth.users (email) values ('pro169@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab169@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com169@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select id as harina from public.lineas_planta where codigo = 'harina' \gset
select id as leche from public.lineas_planta where codigo = 'leche' \gset
select id as manana from public.turnos_plantilla where nombre = 'Mañana' \gset
select id as tarde from public.turnos_plantilla where nombre = 'Tarde' \gset
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 169', 'x') returning id as jefe \gset
select id as m_merma from public.motivos_planta where tipo = 'merma' order by orden limit 1 \gset
select id as enfriado from public.etapas_planta where linea_id = :'harina' and nombre = 'Enfriado y mezcla' \gset
select id as limpieza from public.etapas_planta where linea_id = :'harina' and nombre = 'Limpieza' \gset
select id as mp from public.productos where codigo = 'SOYA-MP' \gset
select id as t_soya from public.tipos_proveedor where recepcion = 'soya' \gset
insert into public.silos (codigo, nombre, tipo) values ('SL-169', 'Soya 169', 'silo') returning id as silo \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_proveedor(null, '{"codigo":"PR-169","nombre":"Productor 169"}', array[:'t_soya']::uuid[]) as p_soya \gset
select public.registrar_recepcion(jsonb_build_object('proveedor_id', :'p_soya', 'producto_id', :'mp', 'silo_id', :'silo', 'codigo', 'RS-B169',
  'placa', '2222-BBB', 'bruto_kg', 30000, 'tara_kg', 10000, 'humedad_pct', 13, 'impurezas_pct', 1)) as r2 \gset
reset role;
select r.lote_id as lote_b, l.codigo as cod_b from public.recepciones_planta r join public.lotes_producidos l on l.id = r.lote_id where r.id = :'r2' \gset
select id as prod from public.productos where tipo_material = 'terminado' limit 1 \gset
select id as sp from public.productos where codigo = 'SP-PAR' \gset

select pg_temp.verificar((select base_seca and tolerancia_balance_pct = 1 from public.lineas_planta where id = :'harina'), 'harina en base seca, tolerancia 1 %');
select pg_temp.verificar((select not base_seca from public.lineas_planta where id = :'leche'), 'leche en base húmeda');
select pg_temp.verificar((select count(*) = 2 from public.etapas_planta where humedad_salida), 'dos etapas de humedad de salida (harina)');

-- Turno de harina con humedad de salida medida
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'harina', '2030-01-05', :'manana', 'cerrado', :'jefe', '2030-01-05 10:00Z', :'jefe', '2030-01-05 18:00Z') returning id as t1 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, detalle) values
  (:'t1', gen_random_uuid(), 'consumo', 10000, :'silo', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_b', 'codigo', :'cod_b', 'kg', 10000)));
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, etapa_id, estimada) values
  (:'t1', gen_random_uuid(), 'merma', 200, :'m_merma', :'limpieza', false),
  (:'t1', gen_random_uuid(), 'merma', 100, :'m_merma', null, true);
insert into public.eventos_turno (turno_id, uid, tipo, etapa_id, valor, registrado_en) values
  (:'t1', gen_random_uuid(), 'humedad', :'enfriado', 9, '2030-01-05 12:00Z'),
  (:'t1', gen_random_uuid(), 'humedad', :'enfriado', 7, '2030-01-05 16:00Z');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id, detalle) values
  (:'t1', gen_random_uuid(), 'envasado', 9000, :'prod', 'saco_50', 180, :'lote_b', :'jefe', '[{"codigo":"HI-0501-01"}]');
-- Un evento anulado no cuenta
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, anulado_en, motivo_anulacion) values
  (:'t1', gen_random_uuid(), 'merma', 5000, :'m_merma', now(), 'Prueba anulada');

-- Segundo turno sin humedad de salida: usa la del turno anterior
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'harina', '2030-01-05', :'tarde', 'cerrado', :'jefe', '2030-01-05 18:00Z', :'jefe', '2030-01-06 02:00Z') returning id as t2 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, detalle) values
  (:'t2', gen_random_uuid(), 'consumo', 5000, :'silo', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_b', 'codigo', :'cod_b', 'kg', 5000)));
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id) values
  (:'t2', gen_random_uuid(), 'envasado', 4000, :'prod', 'saco_50', 80, :'lote_b', :'jefe');

-- Turno de leche (base húmeda)
insert into public.turnos_planta (linea_id, fecha, turno_id, estado, jefe_apertura_id, abierto_en, jefe_cierre_id, cerrado_en)
values (:'leche', '2030-01-05', :'manana', 'cerrado', :'jefe', '2030-01-05 10:00Z', :'jefe', '2030-01-05 18:00Z') returning id as t3 \gset
insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, clase, detalle) values
  (:'t3', gen_random_uuid(), 'consumo', 1000, :'silo', 'materia_prima', jsonb_build_array(jsonb_build_object('lote_id', :'lote_b', 'codigo', :'cod_b', 'kg', 1000)));
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id) values (:'t3', gen_random_uuid(), 'merma', 20, :'m_merma');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, silo_id, lote_id, clase) values
  (:'t3', gen_random_uuid(), 'transferencia', 100, :'sp', :'silo', :'lote_b', 'subproducto');
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, unidades, lote_id, jefe_id) values
  (:'t3', gen_random_uuid(), 'envasado', 850, :'prod', 'saco_50', 17, :'lote_b', :'jefe');

-- Personal del panel
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.balance_turno(:'t1') as b1 \gset
select pg_temp.verificar((:'b1'::jsonb -> 'entradas' ->> 'total_kg')::numeric = 10000 and (:'b1'::jsonb -> 'entradas' ->> 'humedad_pct')::numeric = 13, 'entradas y humedad de la recepción');
select pg_temp.verificar((:'b1'::jsonb ->> 'merma_kg')::numeric = 200 and (:'b1'::jsonb ->> 'merma_estimada_kg')::numeric = 100, 'mermas pesadas y estimadas (sin la anulada)');
select pg_temp.verificar(:'b1'::jsonb -> 'humedad_salida' ->> 'origen' = 'medida' and (:'b1'::jsonb -> 'humedad_salida' ->> 'pct')::numeric = 7, 'humedad de salida: la última del turno');
-- MS entrada 8.700; salidas 300×0,87 + 9.000×0,93 = 8.631; diferencia 69 kg MS = 0,79 %
select pg_temp.verificar((:'b1'::jsonb ->> 'diferencia_ms_kg')::numeric = 69 and (:'b1'::jsonb ->> 'diferencia_ms_pct')::numeric = 0.79, 'diferencia en materia seca');
select pg_temp.verificar((:'b1'::jsonb ->> 'agua_kg')::numeric between 620 and 621, 'agua evaporada calculada');
select pg_temp.verificar(:'b1'::jsonb ->> 'semaforo' = 'verde', 'semáforo verde dentro de ±1 %');
select pg_temp.verificar((:'b1'::jsonb ->> 'rendimiento_pct')::numeric = 90, 'rendimiento 90 %');
select pg_temp.verificar(exists (select 1 from jsonb_array_elements(:'b1'::jsonb -> 'avisos') a where a ->> 'tipo' = 'merma_estimada'), 'avisa la merma estimada');
select pg_temp.verificar(jsonb_array_length(:'b1'::jsonb -> 'mermas') = 2, 'mermas por etapa');

select public.balance_turno(:'t2') as b2 \gset
select pg_temp.verificar(:'b2'::jsonb -> 'humedad_salida' ->> 'origen' = 'supuesta', 'sin medida en el turno: humedad supuesta');
select pg_temp.verificar(:'b2'::jsonb ->> 'semaforo' = 'rojo', 'diferencia grande: rojo');

select public.balance_turno(:'t3') as b3 \gset
select pg_temp.verificar((:'b3'::jsonb ->> 'diferencia_kg')::numeric = 30 and (:'b3'::jsonb ->> 'diferencia_pct')::numeric = 3 and :'b3'::jsonb ->> 'diferencia_ms_pct' is null, 'leche en base húmeda: 30 kg, 3 %');
select pg_temp.verificar(:'b3'::jsonb ->> 'semaforo' = 'rojo' and (:'b3'::jsonb ->> 'transferido_kg')::numeric = 100, 'leche fuera de tolerancia; transferencia cuenta como salida');

select public.balance_dia('2030-01-05') as dia \gset
select pg_temp.verificar(jsonb_array_length(:'dia'::jsonb) = 2, 'el día trae las dos líneas');
select pg_temp.verificar((select (b ->> 'turnos')::int = 2 and (b -> 'entradas' ->> 'total_kg')::numeric = 15000 from jsonb_array_elements(:'dia'::jsonb) b where b ->> 'codigo' = 'harina'), 'el día suma los turnos de la línea');
select pg_temp.verificar((select count(*) = 3 from public.semaforo_turnos(array[:'t1', :'t2', :'t3']::uuid[])), 'semáforo de varios turnos');
select pg_temp.verificar(pg_temp.error_de('select public.calcular_balance_planta(null, null)') like '%permission denied%', 'el cálculo interno no se llama directo');
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_balance_linea('%s', 5, null)$$, :'leche')) like 'Solo producción%', 'comercial no cambia la tolerancia');
reset role;

-- Producción ajusta la tolerancia y la observación
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.guardar_balance_linea('%s', 50, null)$$, :'leche')) like '%0,1 a 10%', 'tolerancia de 0,1 a 10 %');
select public.guardar_balance_linea(:'leche', 5, '2030-02-01') \g /dev/null
select pg_temp.verificar((select public.balance_turno(:'t3') ->> 'semaforo') = 'verde', 'con 5 % de tolerancia, verde');
select pg_temp.verificar((select (public.balance_turno(:'t3') ->> 'en_observacion')::boolean), 'en observación hasta la fecha de la línea');
select pg_temp.verificar((select (public.balance_turno(:'t1') ->> 'observacion_hasta')::date = '2030-02-02'), 'sin fecha: 4 semanas desde el primer turno de la línea');
select public.guardar_balance_linea(:'harina', 1, '2029-12-01') \g /dev/null
select pg_temp.verificar(not (select (public.balance_turno(:'t1') ->> 'en_observacion')::boolean), 'pasada la fecha, sin observación');
reset role;

-- La tableta y los visitantes no ven el balance
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format($$select public.balance_turno('%s')$$, :'t1')) = 'Sin permiso.', 'la tableta no ve el balance');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.balance_dia(''2030-01-05'')') like '%permission denied%', 'visitante sin acceso');
reset role;
