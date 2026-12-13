-- Producción v2 · P4: silos de harina en cascada (regla de planta del 13-dic-2026), factor del corte desde 0,30 con lo
-- envasado desde silo, mantener el factor con motivo, metas por línea con historial, conciliación y lotes en silos.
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

insert into auth.users (email) values ('adm469@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro469@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab469@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('ger469@reynales.test') returning id as ger \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{gerencia}', nombre = 'Gerencia 469' where id = :'ger';

insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 469', 'terminado', 'HZ', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 469', 'materia_prima', 'SZ') returning id as psoya \gset

-- Solo cuenta lo de esta prueba: los motivos HIS-EXT de otras pruebas se apagan y se restauran al final.
create temp table his_activos_469 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_469);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 469', '4691', true) as jefe \gset
reset role;

-- ===========================================================================
-- 1 · Cascada: una extrusora de 1.000 kg/h, factor 1,00 (12.000 kg por turno de 12 h); tres silos de 10.000 kg.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_cascada_prueba', 'Harina cascada 469', 469, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 469', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EZ-01', 'Harina 469 uno', 10000, :'prod', :'lin') returning id as c1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EZ-02', 'Harina 469 dos', 10000, :'prod', :'lin') returning id as c2 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EZ-03', 'Harina 469 tres', 10000, :'prod', :'lin') returning id as c3 \gset
insert into public.silos (codigo, nombre) values ('SZ-469', 'Soya 469') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'c1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-469-A', current_date - 20, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 200000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 200000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('Z469', '06:00', '18:00', 1, :'lin') returning id as pl \gset

-- Abre y cierra un turno de 12 h del día indicado (ya terminado).
create function pg_temp.turno(p_linea uuid, p_pl uuid, p_jefe uuid, p_tab uuid, p_dias int) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
  values (p_linea, current_date - p_dias, p_pl, p_jefe, ((current_date - p_dias) + time '06:00') at time zone 'America/La_Paz',
          'abierto', p_tab, '06:00', '18:00')
  returning id into v;
  return v;
end $$;
grant execute on function pg_temp.turno(uuid, uuid, uuid, uuid, int) to authenticated;
create function pg_temp.reparto(p_turno uuid) returns text language sql as $$
  select string_agg(s.codigo || '=' || round(e.kg)::text, ' ' order by e.registrado_en, (e.detalle -> 0 ->> 'orden')::int)
    from public.eventos_turno e join public.silos s on s.id = e.silo_id
   where e.turno_id = p_turno and e.tipo = 'llenado' and e.anulado_en is null
$$;

select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 4) as ta \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'ta', :'jefe', '4691', null, '[]'::jsonb) as ca \gset
reset role;
select pg_temp.verificar(:'ca'::jsonb ->> 'estado' = 'ok' and (:'ca'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 12000,
                         'turno A: 12.000 kg estimados');
select pg_temp.verificar(pg_temp.reparto(:'ta') = 'EZ-01=10000 EZ-02=2000',
                         'turno A: EZ-01 se llena (10.000) y lo que sigue pasa solo a EZ-02 (2.000) — ' || coalesce(pg_temp.reparto(:'ta'), 'nada'));
select pg_temp.verificar(jsonb_array_length(:'ca'::jsonb -> 'asiento' -> 'reparto') = 2 and :'ca'::jsonb -> 'asiento' ->> 'llenando' = 'EZ-02'
                         and not (:'ca'::jsonb -> 'asiento' ->> 'sobre_capacidad')::boolean
                         and (select silo_llenado_id = :'c2' from public.lineas_planta where id = :'lin'),
                         'el silo que se está llenando pasa solo a EZ-02, sin aviso de capacidad');
select pg_temp.verificar((select sum((detalle -> 0 ->> 'base_kg')::numeric) = 12000 and sum((detalle -> 0 ->> 'marcha_h')::numeric) = 12
                            from public.eventos_turno where turno_id = :'ta' and tipo = 'llenado' and anulado_en is null),
                         'horas y base del turno se cuentan una sola vez (el corte suma 12 h y 12.000 kg base)');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'sa') = 200000 - round(12000 * 1000 / 970.0, 1),
                         'la soya sale una sola vez por la receta del turno, no por silo');
select pg_temp.verificar(public.saldo_silo(:'c1') = 10000 and public.saldo_silo(:'c2') = 2000
                         and (select count(*) = 2 from public.lotes_producidos where silo_id in (:'c1', :'c2') and fecha_produccion = current_date - 4),
                         'un lote del día en cada silo: 10.000 y 2.000');

-- Turno B: EZ-02 tiene lugar para 8.000; el resto (4.000) va al siguiente vacío, EZ-03.
select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 3) as tb \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tb', :'jefe', '4691', null, '[]'::jsonb) as cb \gset
reset role;
select pg_temp.verificar(pg_temp.reparto(:'tb') = 'EZ-02=8000 EZ-03=4000' and :'cb'::jsonb -> 'asiento' ->> 'llenando' = 'EZ-03',
                         'turno B: completa EZ-02 y sigue en EZ-03 — ' || coalesce(pg_temp.reparto(:'tb'), 'nada'));
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.estimado_turno(:'tb') -> 'asiento' as eb \gset
reset role;
select pg_temp.verificar(:'eb'::jsonb ->> 'silo' = 'EZ-02 + EZ-03' and (:'eb'::jsonb ->> 'llenado_kg')::numeric = 12000
                         and jsonb_array_length(:'eb'::jsonb -> 'reparto') = 2, 'la ficha del turno muestra los dos silos y el total');

-- Se vacía EZ-01 (envasado). Turno C: EZ-03 recibe 6.000 hasta llenarse y la cascada vuelve al primero libre, EZ-01.
insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
select id, 'consumo', -saldo_kg, 'Envasado 469' from public.lotes_producidos where silo_id = :'c1' and saldo_kg > 0;
select pg_temp.verificar(public.saldo_silo(:'c1') = 0, 'EZ-01 quedó vacío');
select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 2) as tc \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tc', :'jefe', '4691', null, '[]'::jsonb) as cc \gset
reset role;
select pg_temp.verificar(pg_temp.reparto(:'tc') = 'EZ-03=6000 EZ-01=6000' and :'cc'::jsonb -> 'asiento' ->> 'llenando' = 'EZ-01',
                         'turno C: llena EZ-03 y vuelve a EZ-01 (el primero vacío en orden) — ' || coalesce(pg_temp.reparto(:'tc'), 'nada'));

-- Turno D: EZ-01 tiene lugar para 4.000 y los demás están llenos: lo que sobra queda en EZ-01 y se avisa.
select pg_temp.turno(:'lin', :'pl', :'jefe', :'tab', 1) as td \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'td', :'jefe', '4691', null, '[]'::jsonb) as cd \gset
reset role;
select pg_temp.verificar(pg_temp.reparto(:'td') = 'EZ-01=12000' and (:'cd'::jsonb -> 'asiento' ->> 'todos_llenos')::boolean
                         and (:'cd'::jsonb -> 'asiento' ->> 'sobre_capacidad')::boolean and :'cd'::jsonb -> 'asiento' ->> 'silo_siguiente' is null,
                         'turno D: con los tres silos llenos, avisa (no frena) — ' || coalesce(pg_temp.reparto(:'td'), 'nada'));
select pg_temp.verificar(public.saldo_silo(:'c1') = 18000 and public.saldo_silo(:'c2') = 10000 and public.saldo_silo(:'c3') = 10000,
                         'saldos: EZ-01 18.000 (sobre su capacidad), EZ-02 y EZ-03 10.000');

-- Recalcular un turno anterior (factor 0,50): sale primero del último silo que llenó y la cascada no retrocede.
update public.lineas_planta set factor_capacidad = 0.50 where id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.asentar_estimado(:'tc') as rc \gset
reset role;
select pg_temp.verificar(pg_temp.reparto(:'tc') = 'EZ-03=6000' and (:'rc'::jsonb ->> 'llenado_kg')::numeric = 6000,
                         'turno C con 6.000: queda lo de EZ-03 y sale lo de EZ-01 — ' || coalesce(pg_temp.reparto(:'tc'), 'nada'));
select pg_temp.verificar(public.saldo_silo(:'c1') = 12000 and (select silo_llenado_id = :'c1' from public.lineas_planta where id = :'lin'),
                         'EZ-01 baja a 12.000 y sigue siendo el que se llena (el turno D es posterior)');
select pg_temp.verificar((select count(*) = 1 from public.eventos_turno where turno_id = :'tc' and tipo = 'consumo' and anulado_en is null),
                         'la materia prima del turno recalculado queda una sola vez');
update public.lineas_planta set factor_capacidad = 1.00 where id = :'lin';

-- Asiento de antes de la cascada (todo en un silo, sobre su capacidad): al recalcular se reparte y el exceso pasa al siguiente.
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_cascada_vieja', 'Harina vieja 469', 471, true, :'prod', 2000, 'estimado', 1.00) returning id as lv \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lv', 'Extrusora vieja · 469', 2000);
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EY-01', 'Harina 469 vieja uno', :'prod', :'lv') returning id as v1 \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EY-02', 'Harina 469 vieja dos', :'prod', :'lv') returning id as v2 \gset
update public.lineas_planta set silo_llenado_id = :'v1', silo_materia_prima_id = :'ssy' where id = :'lv';
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('ZV469', '06:00', '18:00', 1, :'lv') returning id as plv \gset
select pg_temp.turno(:'lv', :'plv', :'jefe', :'tab', 1) as tv \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tv', :'jefe', '4691', null, '[]'::jsonb) as cv \gset
reset role;
update public.silos set capacidad_kg = 17000 where id in (:'v1', :'v2');
insert into public.movimientos_lote (lote_id, tipo, kg, motivo)
select id, 'consumo', -1000, 'Envasado 469' from public.lotes_producidos where silo_id = :'v1' and saldo_kg > 0;
select pg_temp.verificar(public.saldo_silo(:'v1') = 23000, 'preparación: 24.000 en EY-01 sin capacidad, 1.000 envasados, luego capacidad 17.000');
select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.asentar_estimado(:'tv') as rv \gset
reset role;
select pg_temp.verificar(public.saldo_silo(:'v1') = 17000 and public.saldo_silo(:'v2') = 6000 and pg_temp.reparto(:'tv') = 'EY-01=18000 EY-02=6000'
                         and (select silo_llenado_id = :'v2' from public.lineas_planta where id = :'lv'),
                         'mismo estimado, pero EY-01 pasaba su capacidad: queda lleno (17.000) y 6.000 pasan a EY-02 — ' || coalesce(pg_temp.reparto(:'tv'), 'nada'));

-- Lotes en silos: uno por día de llenado (el del turno A ocupa EZ-01 y EZ-02).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.lotes_en_silos(:'lin') as ls \gset
reset role;
select pg_temp.verificar((select count(*) = 4 from jsonb_array_elements(:'ls'::jsonb))
                         and (select x -> 'silos' = '["EZ-02"]'::jsonb and (x ->> 'saldo_kg')::numeric = 2000
                                from jsonb_array_elements(:'ls'::jsonb) x where (x ->> 'fecha')::date = current_date - 4)
                         and (select x -> 'silos' = '["EZ-02", "EZ-03"]'::jsonb and (x ->> 'saldo_kg')::numeric = 12000
                                from jsonb_array_elements(:'ls'::jsonb) x where (x ->> 'fecha')::date = current_date - 3),
                         'lotes en silos por día: el 1.º queda solo en EZ-02 (EZ-01 se envasó); el 2.º en EZ-02 y EZ-03');

-- ===========================================================================
-- 2 · Corte: factor desde 0,30 y lo envasado desde silo cuenta en el real.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_corte_cuatro', 'Harina corte 469', 470, true, :'prod', 1000, 'estimado', 1.00) returning id as lc \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lc', 'Extrusora corte · 469', 1000);
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EZ-C', 'Harina 469 corte', 50000, :'prod', :'lc') returning id as xc \gset
insert into public.silos (codigo, nombre) values ('SZ-469-C', 'Soya 469 corte') returning id as sc \gset
update public.lineas_planta set silo_llenado_id = :'xc', silo_materia_prima_id = :'sc' where id = :'lc';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SZ-469-C', current_date - 40, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 50000, :'sc') returning id as scl \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'scl', 'inventario_inicial', 50000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id)
values ('ZC469', '06:00', '18:00', 1, :'lc') returning id as plc \gset
select pg_temp.turno(:'lc', :'plc', :'jefe', :'tab', 1) as tk \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'tk', :'jefe', '4691', null, '[]'::jsonb) as ck \gset
select public.envasar_desde_silo(jsonb_build_object('uid', gen_random_uuid(), 'silo_id', :'xc', 'producto_id', :'prod', 'presentacion', 'saco_50',
                                                    'unidades', 20, 'jefe_id', :'jefe', 'pin', '4691')) as vk \gset
reset role;
select round(public.saldo_silo(:'sc'), 1) as sck \gset
set role authenticated;
select public.registrar_corte_quincena(:'lc', jsonb_build_object('jefe_id', :'jefe', 'pin', '4691', 'silos', jsonb_build_array(
    jsonb_build_object('silo_id', :'xc', 'kg', 4280, 'motivo', 'Medido con cinta'),
    jsonb_build_object('silo_id', :'sc', 'kg', :sck)))) as rk \gset
reset role;
select pg_temp.verificar(:'vk'::jsonb ->> 'estado' = 'ok' and :'rk'::jsonb ->> 'estado' = 'por_aprobar', 'preparación: 12.000 estimados, 1.000 envasados desde silo y corte registrado');
select pg_temp.verificar((:'rk'::jsonb ->> 'real_kg')::numeric = 5280 and (:'rk'::jsonb ->> 'factor_propuesto')::numeric = 0.44,
                         'real = 1.000 envasados desde silo + 4.280 medidos = 5.280 → factor propuesto 0,44 (antes quedaba en 0,50)');
select id as corte from public.cortes_quincena where linea_id = :'lc' \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, false)', :'corte'))
                         = 'Para mantener el factor 1,00 cuando el corte propone 0,44 escriba el motivo (al menos 5 letras).',
                         'mantener el factor propuesto sin motivo se rechaza');
select public.aprobar_corte_quincena(:'corte', true) as ak \gset
reset role;
select pg_temp.verificar(:'ak'::jsonb ->> 'estado' = 'aprobado' and (select factor_capacidad = 0.44 from public.lineas_planta where id = :'lc')
                         and (select factor_aprobado = 0.44 from public.cortes_quincena where id = :'corte'),
                         'aceptar el factor: la línea pasa a 0,44 sin motivo');

-- ===========================================================================
-- 3 · Metas por línea: solo gerencia o el administrador, con motivo e historial.
-- ===========================================================================
create temp table metas_469 as select jsonb_build_object(
  'disponibilidad_bien', 85, 'disponibilidad_bajo', 70, 'calidad_bien', 97, 'calidad_bajo', 95,
  'capacidad_bien', 90, 'capacidad_bajo', 75, 'capacidad_revisar', 105, 'velocidad_meta', null,
  'factor_atencion', 5, 'factor_bajo', 10, 'silo_atencion', 7, 'silo_bajo', 15) as v;
grant select on metas_469 to authenticated;
select v as mv from metas_469 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_metas_produccion(%L, %L, null, %L)', :'lin', :'mv', 'Metas del plan'))
                         = 'Solo gerencia o el administrador cambian las metas.', 'producción ve las metas pero no las cambia');
select pg_temp.verificar((public.metas_produccion() ->> 'puede_editar')::boolean = false
                         and (select x -> 'valores' = 'null'::jsonb from jsonb_array_elements(public.metas_produccion() -> 'lineas') x where x ->> 'linea_id' = :'lin'),
                         'sin metas guardadas la línea usa las del plan (valores vacíos)');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'ger', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_metas_produccion(%L, %L, null, %L)', :'lin', :'mv', 'no'))
                         = 'Escriba el motivo del cambio (al menos 5 letras).', 'sin motivo no se guarda');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_metas_produccion(%L, %L, null, %L)', :'lin',
                           (:'mv'::jsonb || '{"disponibilidad_bien": 60}')::text, 'Prueba de metas'))
                         = '«Bien» debe ser mayor que «Bajo».', 'bien menor que bajo se rechaza');
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_metas_produccion(%L, %L, 2500, %L)', :'lin', :'mv', 'Prueba de metas'))
                         like 'La capacidad de Harina cascada 469 es la suma de sus extrusoras%', 'la capacidad de harina sale de las extrusoras');
select public.guardar_metas_produccion(:'lin', (:'mv'::jsonb || '{"disponibilidad_bien": 88}')::jsonb, null, 'Meta de disponibilidad más exigente') as g1 \gset
select public.guardar_metas_produccion(:'lin', (:'mv'::jsonb || '{"disponibilidad_bien": 88}')::jsonb, null, 'Sin cambios') as g2 \gset
select public.metas_produccion() as mp \gset
reset role;
select pg_temp.verificar((:'g1'::jsonb ->> 'cambio')::boolean and not (:'g2'::jsonb ->> 'cambio')::boolean, 'guarda y no repite un cambio igual');
select pg_temp.verificar((:'mp'::jsonb ->> 'puede_editar')::boolean
                         and (select (x -> 'valores' ->> 'disponibilidad_bien')::numeric = 88 and x ->> 'actualizado_por' = 'Gerencia 469'
                                     and jsonb_array_length(x -> 'historial') = 1 and x -> 'historial' -> 0 ->> 'motivo' = 'Meta de disponibilidad más exigente'
                                     and x -> 'historial' -> 0 -> 'antes' = 'null'::jsonb
                                from jsonb_array_elements(:'mp'::jsonb -> 'lineas') x where x ->> 'linea_id' = :'lin'),
                         'metas con quién, cuándo, antes, después y motivo');

-- ===========================================================================
-- 4 · Conciliación: motivo por turno.
-- ===========================================================================
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_conciliacion_turno(%L, %L, null)', :'ta', 'otro'))
                         = 'Con «Otro» escriba la nota (al menos 5 letras).', '«Otro» pide nota');
select public.guardar_conciliacion_turno(:'ta', 'envasado_directo', null);
select public.guardar_conciliacion_turno(:'ta', 'factor', 'Factor viejo 1,00');
select public.conciliacion_turnos(current_date - 10, current_date) as cz \gset
reset role;
select pg_temp.verificar((select count(*) = 1 from jsonb_array_elements(:'cz'::jsonb) x where x ->> 'turno_id' = :'ta' and x ->> 'motivo' = 'factor'),
                         'un motivo por turno (el último reemplaza)');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_conciliacion_turno(%L, %L, null)', :'ta', 'factor'))
                         like 'Solo producción, gerencia o el administrador%', 'la tableta no anota la conciliación');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_conciliacion_turno(:'ta', '', null);
reset role;
select pg_temp.verificar(not exists (select 1 from public.conciliacion_turnos where turno_id = :'ta'), 'sin motivo se borra');

update public.motivos_planta set activo = true where id in (select id from his_activos_469);
