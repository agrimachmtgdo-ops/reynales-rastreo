-- Turnos · E4: corte quincenal de la harina integral y factor de capacidad propuesto.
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

-- ---------------------------------------------------------------------------
-- Quincenas
-- ---------------------------------------------------------------------------
select pg_temp.verificar((select desde = '2026-02-16' and hasta = '2026-02-28' from public.quincena_de('2026-02-20')), 'quincena de febrero: 16 al 28');
select pg_temp.verificar((select desde = '2026-12-01' and hasta = '2026-12-15' from public.quincena_de('2026-12-01')), 'quincena del 1 al 15');
select pg_temp.verificar((select desde = '2026-11-16' and hasta = '2026-11-30' from public.ultima_quincena('2026-12-13')), 'el 13/12 la última terminada es la del 16 al 30/11');
select pg_temp.verificar((select desde = '2026-12-01' from public.ultima_quincena('2026-12-15'))
                         and (select desde = '2026-12-16' from public.ultima_quincena('2026-12-31')), 'el 15 y el último día cortan su propia quincena');

insert into auth.users (email) values ('adm451@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro451@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab451@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com451@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
select desde as qd, hasta as qh from public.ultima_quincena((now() at time zone 'America/La_Paz')::date) \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 451', 'terminado', 'HQ', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 451', 'materia_prima', 'SQ') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('HIS 451', 'subproducto', 'HZ') returning id as phis \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Aditivo 451', 'aditivo', 'AQ') returning id as padi \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_corte_prueba', 'Harina corte 451', 451, true, :'prod', 2000, 'estimado', 0.95) returning id as lin \gset
insert into public.lineas_planta (codigo, nombre, orden, producto_id) values ('pesada_corte_prueba', 'Pesada 451', 452, :'prod') returning id as lpes \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D451', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 1 · 451', 1000), (:'lin', 'Extrusora 2 · 451', 1000);

insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-451-1', 'Harina 451 uno', 17000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-451-2', 'Harina 451 dos', 17000, :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre) values ('AD-451', 'Aditivos 451') returning id as sad \gset
insert into public.silos (codigo, nombre) values ('SY-451', 'Soya 451') returning id as ssy \gset
insert into public.silos (codigo, nombre) values ('HX-451', 'HIS 451') returning id as shx \gset
insert into public.silos_tabla_altura (silo_id, altura_m, kg) values (:'shx', 1, 5000), (:'shx', 2, 10000);
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';

insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SQ-451-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'phis', 'HZ-451-A', :'ayer'::date - 3, 'granel', 'liberado', 'produccion', 'subproducto', 2000, :'shx') returning id as ha \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'padi', 'AQ-451-A', :'ayer'::date - 3, 'granel', 'liberado', 'inventario_inicial', 'aditivo', 3000, :'sad') returning id as aa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000), (:'ha', 'produccion', 2000), (:'aa', 'inventario_inicial', 3000);

create temp table his_activos_451 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_451);
insert into public.motivos_planta (tipo, nombre, destino, silo_id, producto_id) values ('merma', 'HIS 451', 'his_ext', :'shx', :'phis');

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 451', '4511', true) as jefe \gset
reset role;

-- Turno de ayer (15:00 a 03:00) sin paradas: 24 h de extrusora × 1.000 × 0,95 = 22.800 kg; 2.000 kg de aditivo.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', now() - interval '20 hours', 'abierto', :'tab', '15:00', '03:00')
returning id as t \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values
  (:'t', gen_random_uuid(), 'consumo', 2000, 'aditivo', :'sad', :'tab');
set session_replication_role = origin;
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id)
select :'aa', 'consumo', -2000, id from public.eventos_turno where turno_id = :'t' and tipo = 'consumo';

select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t', :'jefe', '4511', null, '[]'::jsonb) as c \gset
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 200,
                                                     'jefe_id', :'jefe', 'pin', '4511', 'silo_id', :'x1')) as en \gset
reset role;
select pg_temp.verificar((:'c'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 22800 and public.saldo_silo(:'x1') = 12800,
                         'preparación: 22.800 kg asentados y 10.000 envasados (quedan 12.800 en EX-451-1)');
select round(public.saldo_silo(:'ssy'), 1) as sy_sis \gset

-- ---------------------------------------------------------------------------
-- Vista previa del corte
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.corte_quincena(:'lin') as v \gset
reset role;
select pg_temp.verificar((:'v'::jsonb ->> 'desde')::date = :'qd'::date and (:'v'::jsonb ->> 'puede_registrar')::boolean
                         and :'v'::jsonb -> 'corte' = 'null'::jsonb, 'la vista abre la última quincena terminada, por registrar');
select pg_temp.verificar((:'v'::jsonb -> 'previo' ->> 'estimado_kg')::numeric = 22800 and (:'v'::jsonb -> 'previo' ->> 'base_kg')::numeric = 24000
                         and (:'v'::jsonb -> 'previo' ->> 'horas_extrusora')::numeric = 24 and (:'v'::jsonb -> 'previo' ->> 'envasado_kg')::numeric = 10000,
                         'período: 22.800 estimados, 24 h de extrusora (base 24.000) y 10.000 envasados');
select pg_temp.verificar((select string_agg(x ->> 'codigo' || ':' || (x ->> 'rol'), ',' order by n)
                            from jsonb_array_elements(:'v'::jsonb -> 'previo' -> 'silos') with ordinality a(x, n))
                         = 'EX-451-1:producto,EX-451-2:producto,SY-451:materia_prima,HX-451:his_ext,AD-451:insumo',
                         'silos del corte: producto, soya de la receta, HIS-EXT y el aditivo consumido');
select pg_temp.verificar((select bool_and((x ->> 'inicio_kg')::numeric = 0) from jsonb_array_elements(:'v'::jsonb -> 'previo' -> 'silos') x where x ->> 'rol' = 'producto'),
                         'primer corte: los silos de producto empiezan con el saldo al inicio de la quincena (0)');

-- ---------------------------------------------------------------------------
-- Registrar: validaciones
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lin',
  jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', jsonb_build_array(jsonb_build_object('silo_id', :'x1', 'kg', 12800)))))
  = 'Falta la medida del silo EX-451-2.', 'hay que medir todos los silos del corte');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lin',
  jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'x1', 'kg', 11000), jsonb_build_object('silo_id', :'x2', 'vacio', true),
    jsonb_build_object('silo_id', :'ssy', 'kg', :sy_sis), jsonb_build_object('silo_id', :'shx', 'altura_m', 0),
    jsonb_build_object('silo_id', :'sad', 'kg', 1000)))))
  like 'El silo EX-451-1 sale -1.800,0 kg distinto del sistema: escriba el motivo del ajuste.', 'fuera de ±0,5 % pide motivo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lin',
  jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'x1', 'kg', 12800), jsonb_build_object('silo_id', :'x2', 'vacio', true),
    jsonb_build_object('silo_id', :'ssy', 'kg', :sy_sis), jsonb_build_object('silo_id', :'shx', 'altura_m', 0),
    jsonb_build_object('silo_id', :'sad', 'altura_m', 1)))))
  = 'El silo AD-451 no tiene tabla de altura: escriba los kg.', 'la altura pide tabla del silo');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lin',
  jsonb_build_object('fecha', :'qd'::date + 20, 'jefe_id', :'jefe', 'pin', '4511', 'silos', '[]'::jsonb))) like 'El corte de la quincena del %se registra desde el%',
  'la quincena en curso todavía no se corta');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lpes',
  jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', '[]'::jsonb))) like 'El corte quincenal es para líneas con producción estimada%',
  'una línea pesada no lleva corte quincenal');
select (public.registrar_corte_quincena(:'lin', jsonb_build_object('jefe_id', :'jefe', 'pin', '0000', 'silos', '[]'::jsonb)) ->> 'estado') as pin_mal \gset
select pg_temp.verificar(:'pin_mal' <> 'por_aprobar', 'con PIN equivocado no se registra');

-- Registrar: EX-451-1 1.800 kg menos, EX-451-2 vacío, soya 500 kg menos, HIS por altura (0 m) y aditivo exacto.
select public.registrar_corte_quincena(:'lin', jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'nota', 'Medido con sonda', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'x1', 'kg', 11000, 'motivo', 'Estimado de más'), jsonb_build_object('silo_id', :'x2', 'vacio', true),
    jsonb_build_object('silo_id', :'ssy', 'kg', :sy_sis - 500, 'motivo', 'Consumo mayor'), jsonb_build_object('silo_id', :'shx', 'altura_m', 0),
    jsonb_build_object('silo_id', :'sad', 'kg', 1000)))) as r1 \gset
reset role;
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'por_aprobar' and (:'r1'::jsonb ->> 'real_kg')::numeric = 21000
                         and (:'r1'::jsonb ->> 'diferencia_kg')::numeric = -1800 and (:'r1'::jsonb ->> 'factor_propuesto')::numeric = 0.88
                         and (:'r1'::jsonb ->> 'factor_actual')::numeric = 0.95 and (:'r1'::jsonb ->> 'ajustes')::integer = 2,
                         'real = 10.000 envasados + 11.000 en silos = 21.000; factor 21.000 ÷ 24.000 = 0,88; 2 ajustes');
select pg_temp.verificar((select diferencia_pct = -7.89 and nota = 'Medido con sonda' and silos_fin_kg = 11000 and silos_inicio_kg = 0
                                 and (silos -> 3 ->> 'medido_kg')::numeric = 0 and (silos -> 3 ->> 'ajusta')::boolean = false
                                 and (silos -> 3 ->> 'altura_m')::numeric = 0 and silos -> 3 ->> 'codigo' = 'HX-451'
                            from public.cortes_quincena where linea_id = :'lin'), 'diferencia −7,89 %; HIS medido por altura sin ajuste');
select pg_temp.verificar(public.saldo_silo(:'x1') = 12800, 'registrar no mueve el stock (se ajusta al aprobar)');

-- Registrar de nuevo (por aprobar) reemplaza la medida: ahora lo registra el administrador.
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.registrar_corte_quincena(:'lin', jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'x1', 'kg', 11400, 'motivo', 'Estimado de más'), jsonb_build_object('silo_id', :'x2', 'vacio', true),
    jsonb_build_object('silo_id', :'ssy', 'kg', :sy_sis - 500, 'motivo', 'Consumo mayor'), jsonb_build_object('silo_id', :'shx', 'kg', 0),
    jsonb_build_object('silo_id', :'sad', 'kg', 1003)))) as r2 \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from public.cortes_quincena where linea_id = :'lin')
                         and (:'r2'::jsonb ->> 'real_kg')::numeric = 21400 and (:'r2'::jsonb ->> 'factor_propuesto')::numeric = 0.89
                         and (:'r2'::jsonb ->> 'ajustes')::integer = 2, 'el corte se reemplaza: 21.400 reales, factor 0,89 (aditivo +3 kg dentro de ±0,5 %)');
select id as corte from public.cortes_quincena where linea_id = :'lin' \gset

-- ---------------------------------------------------------------------------
-- Aprobar
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, true)', :'corte')) = 'Solo producción o el administrador aprueban el corte quincenal.',
                         'la tableta no aprueba');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, true)', :'corte')) like 'Usted registró este corte: escriba el motivo%',
                         'el administrador que registró aprueba solo con motivo');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_corte_quincena(:'corte', true) as ap \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, false)', :'corte')) = 'El corte ya está aprobado.', 'no se aprueba dos veces');
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_corte_quincena(%L, %L)', :'lin',
  jsonb_build_object('jefe_id', :'jefe', 'pin', '4511', 'silos', '[]'::jsonb))) = 'El corte de esta quincena ya está aprobado.', 'aprobado, ya no se registra de nuevo');
select public.corte_quincena(:'lin') as v2 \gset
reset role;
select pg_temp.verificar(:'ap'::jsonb ->> 'estado' = 'aprobado' and (:'ap'::jsonb ->> 'factor')::numeric = 0.89 and (:'ap'::jsonb ->> 'factor_cambio')::boolean
                         and (select factor_capacidad from public.lineas_planta where id = :'lin') = 0.89, 'el factor de la línea pasa de 0,95 a 0,89');
select pg_temp.verificar(public.saldo_silo(:'x1') = 11400 and public.saldo_silo(:'ssy') = :sy_sis - 500 and public.saldo_silo(:'sad') = 1000
                         and (select count(*) = 2 and bool_and(tipo = 'ajuste' and motivo_tipo = 'conteo' and motivo like 'Corte quincenal %')
                                from public.movimientos_lote where corte_quincena_id = :'corte'), 'ajustes hechos en EX-451-1 (−1.400) y en la soya (−500), atados al corte');
select pg_temp.verificar((select estado = 'aprobado' and aprobado_por = :'pro' and factor_aprobado = 0.89 from public.cortes_quincena where id = :'corte'),
                         'el corte queda aprobado por producción con el factor aprobado');
select pg_temp.verificar(not (:'v2'::jsonb ->> 'puede_registrar')::boolean and jsonb_array_length(:'v2'::jsonb -> 'historial') = 1,
                         'aprobado: la vista ya no ofrece registrar y el corte sale en el historial');

-- El período siguiente empieza en la medida aprobada: los silos de producto parten de lo medido.
select public.calcular_corte_quincena(:'lin', :'qd'::date + 20, now()) as sig \gset
select pg_temp.verificar((:'sig'::jsonb ->> 'inicio')::timestamptz = (select medido_en from public.cortes_quincena where id = :'corte')
                         and (:'sig'::jsonb ->> 'estimado_kg')::numeric = 0
                         and (select (x ->> 'inicio_kg')::numeric from jsonb_array_elements(:'sig'::jsonb -> 'silos') x where x ->> 'codigo' = 'EX-451-1') = 11400,
                         'el corte siguiente empieza en la medida aprobada (EX-451-1 parte de 11.400)');

-- Mantener el factor y sobrante en un silo de producto sin lotes (se crea un lote a granel).
delete from public.movimientos_lote where corte_quincena_id = :'corte';
set session_replication_role = replica;
update public.cortes_quincena set estado = 'por_aprobar', aprobado_en = null, aprobado_por = null, factor_aprobado = null,
       silos = jsonb_set(silos, '{1}', (silos -> 1) || '{"medido_kg": 800, "diferencia_kg": 800, "ajusta": true, "motivo": "Quedó harina"}')
 where id = :'corte';
set session_replication_role = origin;
update public.lineas_planta set factor_capacidad = 0.95 where id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.aprobar_corte_quincena(:'corte', false, 'Revisado con el jefe de planta') as ap2 \gset
reset role;
select pg_temp.verificar((select factor_capacidad from public.lineas_planta where id = :'lin') = 0.95 and not (:'ap2'::jsonb ->> 'factor_cambio')::boolean
                         and (select factor_aprobado is null and motivo_aprobacion = 'Aprobación propia: Revisado con el jefe de planta' from public.cortes_quincena where id = :'corte'),
                         'mantener el factor: la línea sigue en 0,95; el motivo propio queda en el historial');
select pg_temp.verificar(public.saldo_silo(:'x2') = 800 and (select count(*) = 1 from public.lotes_producidos where silo_id = :'x2' and presentacion = 'granel' and estado = 'en_produccion'),
                         'el sobrante en un silo de producto vacío entra a un lote a granel nuevo');

-- ---------------------------------------------------------------------------
-- Permisos
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.corte_quincena(%L)', :'lin')) like 'El corte quincenal lo ven%', 'comercial no ve el corte');
select pg_temp.verificar((select count(*) = 0 from public.cortes_quincena), 'comercial no lee la tabla');
reset role;
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.calcular_corte_quincena(uuid, date, timestamptz)', 'execute')
                         and not has_function_privilege('authenticated', 'public.saldo_silo_en(uuid, timestamptz)', 'execute')
                         and not has_function_privilege('anon', 'public.registrar_corte_quincena(uuid, jsonb)', 'execute')
                         and not has_function_privilege('anon', 'public.aprobar_corte_quincena(uuid, boolean, text)', 'execute')
                         and not has_function_privilege('anon', 'public.corte_quincena(uuid, date)', 'execute')
                         and has_function_privilege('authenticated', 'public.aprobar_corte_quincena(uuid, boolean, text)', 'execute'),
                         'funciones internas cerradas; anon sin acceso');

update public.motivos_planta set activo = true where id in (select id from his_activos_451);
update public.motivos_planta set activo = false where nombre = 'HIS 451';
