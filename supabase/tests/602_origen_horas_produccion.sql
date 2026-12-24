-- Horas medidas, declaradas o estimadas; cierres rechazados; producción calculada y comprobada. Se deshace al final.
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
begin
  execute sql;
  return null;
exception when others then
  return sqlerrm;
end $$;
grant execute on function pg_temp.verificar(boolean, text), pg_temp.error_de(text) to authenticated, anon;

insert into auth.users (email) values ('adm602@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro602@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab602@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 602', 'terminado', 'HW', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 602', 'materia_prima', 'SW') returning id as psoya \gset

-- Solo cuenta lo de esta prueba: los motivos HIS-EXT de otras pruebas se apagan y se restauran al final.
create temp table his_activos_602 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_602);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 602', '6021', true) as jefe \gset
reset role;

-- ===========================================================================
-- Línea con una extrusora de 1.000 kg/h y factor 1,00; silo de 90.000 kg.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_origen_prueba', 'Harina 602', 602, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 602', 1000) returning id as ext \gset
update public.controles_produccion set activo = true where clave = 'cierre_con_datos_reales';
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-602-1', 'Harina 602 uno', 10000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-602-2', 'Harina 602 dos', 17000, :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre) values ('SV-602', 'Soya 602') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SV-602-A', current_date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);


select (now() at time zone 'America/La_Paz')::date - 2 as ayer \gset
create function pg_temp.horas(p_ext uuid, p_h text, p_a text, p_p text, p_m text) returns jsonb language sql as
$$ select jsonb_build_array(jsonb_build_object('equipo_id', p_ext, 'horas', p_h, 'arranque', p_a, 'parada', p_p, 'motivo', p_m)) $$;
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T1-602', '03:00', '15:00', 1, :'lin') returning id as p1 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p1', :'jefe', (:'ayer'::date + time '03:00') at time zone 'America/La_Paz', 'abierto', :'tab', '03:00', '15:00') returning id as t1 \gset
select public.categoria_horas('horometro', null, true) as c1, public.categoria_horas('horometro', null, false) as c2, public.categoria_horas('horario', null, false) as c3,
       public.categoria_horas('manual', now(), false) as c4, public.categoria_horas('manual', null, true) as c5, public.categoria_horas('desconocido', null, false) as c6 \gset
select pg_temp.verificar(:'c1' = 'medida' and :'c2' = 'estimada', 'un horómetro en pruebas no es una medición; solo el puesto en servicio');
select pg_temp.verificar(:'c3' = 'estimada' and :'c4' = 'declarada' and :'c5' = 'estimada' and :'c6' = 'desconocida', 'manual con arranque y parada es declarada; un total suelto es estimado');
select pg_temp.verificar(not (select activo from public.controles_produccion where clave = 'exigir_arranque_parada'), 'el control nace apagado');

-- 1 · El rechazo dice cuántas horas hay y queda anotado, sin el PIN.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.error_de(format('select public.cerrar_turno_con_horas(%L, %L, %L, null, %L, null, null, false, null, %L)', :'t1', :'jefe', '6021', '[]', pg_temp.horas(:'ext', '12', '04:00', '14:30', null))) as e1 \gset
select pg_temp.verificar(:'e1' like '%pasan el tiempo entre su arranque y su parada: de 04:00 a 14:30 hay 10,5 h.', 'el rechazo muestra las horas entre arranque y parada');
select public.anotar_cierre_rechazado(:'t1', :'jefe', :'e1', '03:30', pg_temp.horas(:'ext', '12', '04:00', '14:30', null) || '[{"equipo_id":"otro","pin":"6021"}]'::jsonb);
select pg_temp.verificar((select count(*) = 1 and bool_and(jsonb_array_length(horas) = 1 and horas -> 0 ->> 'horas' = '12' and horas -> 0 ->> 'parada' = '14:30' and marcha_desde = '03:30' and horas::text not like '%6021%' and registrado_por = :'tab')
                            from public.cierres_rechazados_turno where turno_id = :'t1'), 'el intento rechazado queda con lo escrito y sin el PIN');
select public.anotar_cierre_rechazado(:'t1', :'jefe', 'Otro rechazo', null, pg_temp.horas(:'ext', '11', '04:00', '14:30', null)), public.anotar_cierre_rechazado(:'t1', :'jefe', 'Otro rechazo', null, pg_temp.horas(:'ext', '11', '04:00', '14:30', null)),
       public.anotar_cierre_rechazado(:'t1', :'jefe', 'Otro rechazo', null, pg_temp.horas(:'ext', '11,5', '04:00', '14:30', null));
select pg_temp.verificar((select count(*) = 3 from public.cierres_rechazados_turno where turno_id = :'t1'), 'un reintento idéntico no se repite; con otras horas sí se anota');
select pg_temp.verificar(pg_temp.error_de('insert into public.cierres_rechazados_turno (turno_id, mensaje) values (gen_random_uuid(), ''x'')') like '%permission denied%'
                     and pg_temp.error_de('delete from public.cierres_rechazados_turno') like '%permission denied%', 'la bitácora no se escribe ni se borra desde la aplicación');
-- 2 · Con el control apagado, un total sin arranque cierra como hoy y queda estimado.
select public.cerrar_turno_con_horas(:'t1', :'jefe', '6021', null, '[]', null, null, false, null, pg_temp.horas(:'ext', '12', '', '', 'Nadie anotó la hora')) ->> 'estado' as c \gset
select public.turno_origen_produccion(:'t1') as o \gset
select pg_temp.verificar(:'c' = 'ok' and :'o'::jsonb -> 'horas' -> 0 ->> 'categoria' = 'estimada' and :'o'::jsonb -> 'horas' -> 0 ->> 'motivo' = 'Nadie anotó la hora', 'cierra como hoy; las horas quedan estimadas con su motivo');
select pg_temp.verificar((:'o'::jsonb ->> 'calculada_kg')::numeric = 12000 and :'o'::jsonb #> '{silos,0,control}' = 'null' and jsonb_array_length(:'o'::jsonb -> 'rechazados') = 3, 'producción calculada sin control físico y con su cierre rechazado');
reset role;

-- 3 · El silo pasa su capacidad: exceso visible y nada comprobado.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
create function pg_temp.fila(p_silo text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.produccion_calculada_comprobada()) x where x ->> 'silo' = p_silo $$;
grant execute on function pg_temp.fila(text) to authenticated;
select sum((x ->> 'kg')::numeric) as entro from jsonb_array_elements(:'o'::jsonb -> 'silos') x \gset
select pg_temp.verificar((select sum((pg_temp.fila(c) #>> '{sin_comprobar,calculada_kg}')::numeric) from unnest(array['EX-602-1', 'EX-602-2']) c) = :entro and pg_temp.fila('EX-602-1') -> 'comprobado' = 'null', 'todo lo calculado figura sin comprobar');
update public.silos set capacidad_kg = 9000 where id = :'x1';
select pg_temp.verificar((pg_temp.fila('EX-602-1') ->> 'exceso_kg')::numeric = (pg_temp.fila('EX-602-1') ->> 'saldo_kg')::numeric - 9000, 'avisa los kilos sobre la capacidad');

-- 4 · Envasado y cierre en cero: comprobada = envasado; la diferencia no se convierte en merma.
select lote_id as lote, kg as lkg from public.eventos_turno where turno_id = :'t1' and silo_id = :'x1' and tipo = 'llenado' and anulado_en is null \gset
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'lote', 'consumo', -8000, clock_timestamp());
insert into public.cierres_lote_silo (silo_id, hasta, recibido_kg, salida_kg, otros_kg, ajustes_kg, saldo_sistema_kg, motivo) values (:'x1', clock_timestamp(), :lkg, 8000, 0, 0, :lkg - 8000, 'Silo vacío 602') returning id as k1 \gset
select pg_temp.verificar((f #>> '{comprobado,comprobada_kg}')::numeric = 8000 and (f #>> '{comprobado,calculada_kg}')::numeric = :lkg and (f #>> '{comprobado,diferencia_kg}')::numeric = 8000 - :lkg
                     and (f #>> '{sin_comprobar,calculada_kg}')::numeric = 0, 'el cierre en cero comprueba lo envasado') from pg_temp.fila('EX-602-1') f;
select pg_temp.verificar(public.turno_origen_produccion(:'t1') #>> '{silos,0,control,tipo}' = 'cierre', 'el turno muestra el control físico posterior');
-- 5 · Período siguiente cerrado con un conteo: envasado más lo que se contó. Un ajuste de libros no cuenta y un conteo por aprobar no comprueba.
insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (:'lote', 'produccion', 5000, clock_timestamp()), (:'lote', 'consumo', -2000, clock_timestamp());
insert into public.movimientos_lote (lote_id, tipo, kg, motivo_tipo, motivo, creado_en) values (:'lote', 'ajuste', 700, 'conteo', 'Libros 602', clock_timestamp());
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, estado, contado_en) values (date_trunc('week', :'ayer'::date)::date, :'x1', 3000, 2500, 'por_aprobar', clock_timestamp()) returning id as co \gset
select pg_temp.verificar(pg_temp.fila('EX-602-1') #>> '{comprobado,control}' = 'cierre', 'un conteo con diferencia por aprobar no comprueba nada');
update public.conteos_silo set estado = 'aprobado', aprobado_en = now(), motivo = 'Aprobado 602' where id = :'co';
select pg_temp.verificar((f #>> '{comprobado,comprobada_kg}')::numeric = 4500 and (f #>> '{comprobado,calculada_kg}')::numeric = 5000 and f #>> '{comprobado,control}' = 'conteo', 'conteo: 2.000 envasados más 2.500 contados')
  from pg_temp.fila('EX-602-1') f;
update public.conteos_silo set estado = 'ok', aprobado_en = null, motivo = null, kg_contado = 0 where id = :'co';
update public.cierres_lote_silo set conteo_silo_id = :'co', hasta = (select contado_en from public.conteos_silo where id = :'co') where id = :'k1';
select pg_temp.verificar((select count(*) = 1 from public.controles_fisicos_silo(:'x1')), 'el conteo que crea un cierre no se cuenta dos veces');

-- 6 · Control encendido: pide arranque y parada o el motivo, y no aprueba horas estimadas.
update public.controles_produccion set activo = true where clave = 'exigir_arranque_parada';
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T2-602', '15:00', '03:00', 2, :'lin') returning id as p2 \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'p2', :'jefe', (:'ayer'::date + time '15:00') at time zone 'America/La_Paz', 'abierto', :'tab', '15:00', '03:00') returning id as t2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t2', pg_temp.horas(:'ext', '12', '', '', ''))) like 'Escriba el arranque y la parada de%', 'sin arranque, parada ni motivo no se guarda');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t2', pg_temp.horas(:'ext', '0', '', '', ''))) is null, 'una extrusora parada (0 h) no pide horas de reloj');
select pg_temp.verificar(pg_temp.error_de(format('select public.fijar_horas_efectivas_turno(%L, %L)', :'t2', pg_temp.horas(:'ext', '10', '', '', 'Sin anotación del jefe'))) is null, 'con motivo se guarda como estimada');
reset role;
select pg_temp.verificar(public.horas_estimadas_turno(:'t2') is not null, 'cuenta como estimada');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
select pg_temp.verificar(pg_temp.error_de(format('update public.turnos_planta set estado = %L where id = %L', 'aprobado', :'t2')) like 'Las horas de % son estimadas%', 'un turno con horas estimadas no se aprueba');
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t2', pg_temp.horas(:'ext', '11,5', '15:00', '03:00', 'ya no aplica')) as r \gset
reset role;
select pg_temp.verificar((select motivo_sin_reloj is null and arranque is not null and horas = 11.5 from public.horas_efectivas_turno where turno_id = :'t2') and public.horas_estimadas_turno(:'t2') is null, 'con arranque y parada pasa a declarada, cruzando la medianoche');
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t2', pg_temp.horas(:'ext', '11', '', '', '')) as r \gset
reset role;
select pg_temp.verificar(public.horas_estimadas_turno(:'t2') is null, 'corregir solo el total conserva el arranque y la parada compatibles');

-- 7 · Permisos.
insert into auth.users (email) values ('nadie602@reynales.test') returning id as nad \gset
update public.usuarios set activo = false where id = :'nad';
select set_config('request.jwt.claims', json_build_object('sub', :'nad', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de('select public.produccion_calculada_comprobada()') = 'Sin permiso.' and pg_temp.error_de(format('select public.turno_origen_produccion(%L)', :'t1')) like 'Sin permiso%'
                     and pg_temp.error_de(format('select public.anotar_cierre_rechazado(%L, null, %L, null, null)', :'t1', 'x')) like 'Solo la tableta%' and (select count(*) = 0 from public.cierres_rechazados_turno), 'una cuenta inactiva no ve ni escribe nada');
reset role;
set role anon;
select pg_temp.verificar(pg_temp.error_de('select public.produccion_calculada_comprobada()') like '%permission denied%', 'sin sesión no hay acceso');
reset role;
rollback;
select '602 · origen de horas y producción: todo bien';
