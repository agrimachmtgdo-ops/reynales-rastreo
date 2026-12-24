-- Rechazado y En reproceso para producto terminado. Se deshace al final.
begin;
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return null;
exception when others then return sqlerrm; end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;
insert into auth.users (email) values ('cal606@reynales.test') returning id as cal \gset
insert into auth.users (email) values ('tab606@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{produccion,almacen}', nombre = 'Calidad 606' where id = :'cal';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias) values ('Harina 606', 'terminado', 'HZ', true, 90) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 606', 'materia_prima', 'SZ') returning id as mp \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id) values ('EX-606', 'Harina 606', 20000, :'prod') returning id as silo \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos, nave)
values (:'prod', 'HZ-606-A', current_date, 'saco_50', 'liberado', 'produccion', 'terminado', 100, 5000, 'Nave 1') returning id as la \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'prod', 'HZ-606-G', current_date, 'granel', 'liberado', 'produccion', 'terminado', 8000, :'silo') returning id as lg \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos, nave, lote_origen_id)
values (:'prod', 'HZ-606-H', current_date, 'saco_50', 'liberado', 'produccion', 'terminado', 40, 2000, 'Nave 1', :'lg') returning id as lh \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos)
values (:'mp', 'SZ-606', current_date, 'granel', 'liberado', 'recepcion', 'materia_prima', 1000) returning id as lm \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (:'la', 'produccion', 100, 5000), (:'lg', 'produccion', null, 8000), (:'lh', 'produccion', 40, 2000), (:'lm', 'recepcion', null, 1000);
select sum(saldo_kg) as total from public.lotes_producidos \gset
create function pg_temp.datos(p_lote uuid, p_mas jsonb) returns jsonb language sql as $$
  select jsonb_build_object('decision', 'rechazar', 'ubicacion', 'Nave 1, estiba 4', 'motivo', 'Sacos con humedad visible', 'evidencias', jsonb_build_array('calidad/' || p_lote || '/foto.jpg')) || p_mas $$;
grant execute on function pg_temp.datos(uuid, jsonb) to authenticated;

-- 1 · Quién decide y qué exige.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{}''))', :'la', :'la')) like 'Solo quienes liberan%', 'planta no rechaza lotes');
select pg_temp.verificar(pg_temp.error_de('select * from public.calidad_casos') like '%permission denied%' and pg_temp.error_de('insert into public.calidad_casos_historial (caso_id, accion) values (gen_random_uuid(), ''rechazado'')') like '%permission denied%', 'las tablas no se leen ni se escriben directamente');
select set_config('request.jwt.claims', json_build_object('sub', :'cal', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{"motivo":"malo"}''))', :'la', :'la')) like 'Escriba el motivo%', 'el motivo es obligatorio');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{"evidencias":[]}''))', :'la', :'la')) like 'Adjunte al menos%', 'la evidencia es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{}''))', :'la', :'lg')) like 'Los archivos no corresponden%', 'la evidencia debe ser del mismo lote');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{"ubicacion":""}''))', :'la', :'la')) like 'Escriba dónde%', 'la ubicación física es obligatoria');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{"cantidad":"101"}''))', :'la', :'la')) like '%solo quedan%', 'no se rechaza más de lo que hay');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{}''))', :'lm', :'lm')) like 'Elija un lote de producto terminado%', 'solo producto terminado');

-- 2 · Rechazo de una parte ya retenida: lote propio, sin contar dos veces.
select public.exi_retener(:'la', 30, 'Sospecha de humedad en 30 sacos') as ret \gset
reset role;
select pg_temp.verificar((select e.retenido_kg = 1500 and e.disponible_kg = 3500 from public.exi__lotes(array[:'la'::uuid]) e), 'retención parcial previa de 1.500 kg');
set role authenticated;
select public.calidad_decidir_no_conforme(:'la', pg_temp.datos(:'la', '{"cantidad":"20"}')) as caso \gset
reset role;
select lote_id as lr from public.calidad_casos where id = :'caso' \gset
select pg_temp.verificar((select estado = 'rechazado' and saldo_kg = 1000 and saldo_unidades = 20 and codigo = 'HZ-606-A-R1' from public.lotes_producidos where id = :'lr'), 'los 20 sacos quedan en su propio lote rechazado');
select pg_temp.verificar((select estado = 'liberado' and saldo_kg = 4000 and saldo_unidades = 80 from public.lotes_producidos where id = :'la'), 'el resto conserva su estado');
select pg_temp.verificar((select sum(saldo_kg) = :total from public.lotes_producidos), 'los kilos totales no cambian');
select pg_temp.verificar((select e.retenido_kg = 500 and e.disponible_kg = 3500 from public.exi__lotes(array[:'la'::uuid]) e) and (select e.retenido_kg = 1000 and e.disponible_kg = 0 and e.impedimento = 'Rechazado' from public.exi__lotes(array[:'lr'::uuid]) e), 'la retención no se cuenta dos veces: 500 + 1.000 kg');
select pg_temp.verificar((select responsable_id = :'cal' and abierto_por = :'cal' and abierto_en is not null and kg_afectado = 1000 and separado_de = :'la' and estado_anterior = 'liberado' from public.calidad_casos where id = :'caso'), 'guarda responsable, fecha, cantidad y procedencia');

-- 3 · Restricción de despacho y de uso, aunque el bloqueo general esté apagado.
select pg_temp.verificar(pg_temp.error_de(format('insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (%L, ''carga'', -1, -50)', :'lr')) like '%está rechazado: no se puede cargar%', 'lo rechazado no se carga ni se vende');
select pg_temp.verificar(pg_temp.error_de(format('insert into public.movimientos_lote (lote_id, tipo, unidades, kg) values (%L, ''consumo'', -1, -50)', :'lr')) like '%no se puede cargar, vender ni consumir%', 'lo rechazado no se consume');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, ''liberar'', ''Se revisó y está bien'')', :'lr')) is not null and pg_temp.error_de(format('select public.decidir_lote(%L, ''retener'', ''Retener otra vez'')', :'lr')) like '%solo puede pasar a reproceso%', 'un lote rechazado no se libera ni se retiene');

-- 4 · Reproceso: trazado al rechazo, con cierre, diferencia y análisis nuevo.
select public.calidad_decidir_no_conforme(:'lr', pg_temp.datos(:'lr', '{"decision":"reprocesar","motivo":"Secado y tamizado de los sacos"}')) as rep \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{}''))', :'lr', :'lr')) like '%está en reproceso%', 'no se decide otra vez con el reproceso abierto');
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_cerrar_reproceso(%L, %L)', :'rep', jsonb_build_object('resultado', 'recuperado', 'kg', '960', 'nota', 'Secado a 40 grados'))) like 'Adjunte de 1 a 10%', 'el cierre pide evidencia');
select public.calidad_cerrar_reproceso(:'rep', jsonb_build_object('resultado', 'recuperado', 'kg', '960', 'nota', 'Secado a 40 grados y tamizado', 'evidencias', jsonb_build_array('calidad/' || :'lr' || '/fin.jpg')));
select pg_temp.verificar(exists (select 1 from public.requisitos_liberar(:'lr') where requisito like 'Análisis nuevo posterior%' and not cumple), 'después del reproceso falta un análisis nuevo');
select pg_temp.verificar(pg_temp.error_de(format('select public.decidir_lote(%L, ''liberar'', ''Se ve bien'')', :'lr')) like 'Para liberar falta:%', 'sin análisis nuevo no se libera');
reset role;
select pg_temp.verificar((select caso_previo = :'caso' and diferencia_kg = -40 and resultado = 'recuperado' from public.calidad_casos where id = :'rep'), 'el reproceso queda unido a su rechazo y guarda la diferencia de −40 kg');
select pg_temp.verificar((select estado = 'en_analisis' and saldo_kg = 1000 from public.lotes_producidos where id = :'lr') and not exists (select 1 from public.movimientos_lote where lote_id = :'lr' and tipo = 'ajuste'), 'la diferencia no ajusta el saldo ni se registra como merma');
insert into public.analisis_lote (lote_id, tipo, valores, archivos, numero_informe, creado_en) values (:'lr', 'laboratorio', '{"humedad": 9}', '{}', 'LAB-606', now() + interval '1 minute');
set role authenticated;
select pg_temp.verificar(exists (select 1 from public.requisitos_liberar(:'lr') where requisito like 'Análisis nuevo posterior%' and cumple), 'con el análisis nuevo se cumple el requisito');

-- 5 · Granel: el lote entero, y sus sacos quedan retenidos.
select pg_temp.verificar(pg_temp.error_de(format('select public.calidad_decidir_no_conforme(%L, pg_temp.datos(%L, ''{"cantidad":"100"}''))', :'lg', :'lg')) like 'En un silo no se separa%', 'en un silo no se separa una parte');
select public.calidad_decidir_no_conforme(:'lg', pg_temp.datos(:'lg', '{"motivo":"Silo con olor a quemado"}')) as cg \gset
reset role;
select pg_temp.verificar((select estado = 'retenido' from public.lotes_producidos where id = :'lh'), 'al rechazar el silo, los sacos que salieron de él quedan retenidos');
select public.cambiar_estado_lote(:'lg', 'liberado', 'automático', true);
select pg_temp.verificar((select estado = 'rechazado' from public.lotes_producidos where id = :'lg'), 'ningún cambio automático levanta un rechazo');
set role authenticated;
select pg_temp.verificar(jsonb_array_length(public.calidad_alcance_lote(:'lg') -> 'lotes') = 2, 'el alcance muestra los lotes derivados');
select pg_temp.verificar(jsonb_array_length(public.calidad_casos_lote(:'lr')) = 2 and jsonb_array_length(public.calidad_casos_lote(:'la')) = 1, 'cada lote muestra sus decisiones; el de origen, las de sus partes');
reset role;

-- 6 · Historial fijo.
select pg_temp.verificar(pg_temp.error_de('delete from public.calidad_casos_historial') like '%no se cambia ni se borra%' and (select count(*) = 5 from public.calidad_casos_historial where caso_id in (:'caso', :'rep', :'cg')), 'el historial conserva las cinco decisiones y no se borra');
rollback;
