-- Turnos · E4 (prueba de punta a punta del 13-dic-2026): orden y limpieza.
-- B1 rendimiento sumando lo recuperado; B2 mermas agrupadas por motivo; B3 un lote a granel por día de llenado;
-- B5 el asiento vigente vuelve aunque no cambie.
\set QUIET on
\pset tuples_only on
\pset format unaligned
create function pg_temp.verificar(condicion boolean, mensaje text) returns void language plpgsql as $$
begin
  if not coalesce(condicion, false) then raise exception 'FALLÓ: %', mensaje; end if;
  raise notice 'ok - %', mensaje;
end $$;
grant execute on function pg_temp.verificar(boolean, text) to authenticated, anon;

insert into auth.users (email) values ('adm465@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('tab465@reynales.test') returning id as tab \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 465', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 465', 'materia_prima', 'SY') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Soya leche 465', 'terminado', 'LY', true, 90, 980) returning id as pleche \gset

create temp table his_activos_465 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_465);

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 465', '4651', true) as jefe \gset
reset role;

-- ===========================================================================
-- B3 y B5 · Harina estimada: una extrusora de 1.000 kg/h, turnos de 15:00 a 03:00 en dos días.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_orden_prueba', 'Harina orden 465', 465, false, :'prod', 1000, 'estimado', 0.50) returning id as lin \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora · 465', 1000);
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D465', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-465-1', 'Harina 465 uno', 5000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, producto_id, linea_id) values ('EX-465-2', 'Harina 465 dos', :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre) values ('SY-465', 'Soya 465') returning id as ssy \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SY-465-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 40000, :'ssy') returning id as sa \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 40000);

-- Turno de anteayer y turno de ayer, cada uno 12 h × 1.000 × 0,50 = 6.000 kg al mismo silo.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer'::date - 1, :'pl', :'jefe', (((:'ayer'::date - 1) + time '15:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00')
returning id as t1 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t1', :'jefe', '4651', null, '[]'::jsonb) as c1 \gset
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', ((:'ayer'::date + time '15:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '15:00', '03:00')
returning id as t2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefe', '4651', null, '[]'::jsonb) as c2 \gset
reset role;
select pg_temp.verificar((:'c1'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 6000 and (:'c2'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 6000,
                         'cada turno asienta 6.000 kg');
select pg_temp.verificar((select count(distinct lote_id) = 2 from public.eventos_turno where turno_id in (:'t1', :'t2') and tipo = 'llenado' and anulado_en is null),
                         'B3: un lote a granel por día de llenado (dos días, dos lotes)');
select pg_temp.verificar((select bool_and(l.fecha_produccion = t.fecha) from public.eventos_turno e join public.lotes_producidos l on l.id = e.lote_id
                            join public.turnos_planta t on t.id = e.turno_id
                           where e.turno_id in (:'t1', :'t2') and e.tipo = 'llenado' and e.anulado_en is null),
                         'B3: cada lote lleva la fecha de su turno');
select pg_temp.verificar((:'c2'::jsonb -> 'asiento' ->> 'sobre_capacidad')::boolean and :'c2'::jsonb -> 'asiento' ->> 'silo_siguiente' = 'EX-465-2',
                         'el silo de 5.000 kg queda sobre su capacidad y sugiere EX-465-2');
-- B5: volver a asentar sin cambios devuelve el asiento vigente.
select public.asentar_estimado_turno(:'t2', false) as a2 \gset
select pg_temp.verificar((:'a2'::jsonb ->> 'cambio')::boolean = false and (:'a2'::jsonb ->> 'llenado_kg')::numeric = 6000
                         and :'a2'::jsonb ->> 'silo' = 'EX-465-1' and (:'a2'::jsonb ->> 'sobre_capacidad')::boolean
                         and :'a2'::jsonb ->> 'silo_siguiente' = 'EX-465-2' and :'a2'::jsonb ->> 'lote' is not null,
                         'B5: sin cambio igual devuelve llenado, silo, lote y aviso de silo lleno');

-- ===========================================================================
-- B1 y B2 · Soya pesada: 10.000 kg de soya, 8.000 envasados, Granillo a HIS-EXT en tres partes y un descarte.
-- ===========================================================================
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id) values ('leche_orden_prueba', 'Leche orden 465', 466, false, :'pleche') returning id as ll \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('L465', '03:00', '11:00', 1, :'ll') returning id as pll \gset
insert into public.silos (codigo, nombre) values ('HIS-465', 'HIS-EXT 465') returning id as shis \gset
insert into public.motivos_planta (tipo, nombre, destino, orden, silo_id, producto_id) values ('merma', 'Granillo 465', 'his_ext', 1, :'shis', :'psoya') returning id as m_gra \gset
insert into public.motivos_planta (tipo, nombre, destino, orden) values ('merma', 'Barrido 465', 'descarte', 2) returning id as m_bar \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos)
values (:'pleche', 'LY-465-1', :'ayer', 'granel', 'en_analisis', 'produccion', 'terminado', 8000) returning id as lp \gset
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'ll', :'ayer', :'pll', :'jefe', ((:'ayer'::date + time '03:00') at time zone 'America/La_Paz'), 'abierto', :'tab', '03:00', '11:00')
returning id as tl \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por, detalle)
values (:'tl', gen_random_uuid(), 'consumo', 10000, 'materia_prima', :'ssy', :'tab',
        jsonb_build_array(jsonb_build_object('lote_id', :'sa', 'codigo', 'SY-465-A', 'kg', 10000)));
insert into public.eventos_turno (turno_id, uid, tipo, kg, producto_id, presentacion, lote_id, jefe_id, registrado_por)
values (:'tl', gen_random_uuid(), 'envasado', 8000, :'pleche', 'granel', :'lp', :'jefe', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, kg, motivo_id, destino, registrado_por)
values (:'tl', gen_random_uuid(), 'merma', 700, :'m_gra', 'his_ext', :'tab'),
       (:'tl', gen_random_uuid(), 'merma', 650, :'m_gra', 'his_ext', :'tab'),
       (:'tl', gen_random_uuid(), 'merma', 550, :'m_gra', 'his_ext', :'tab'),
       (:'tl', gen_random_uuid(), 'merma', 100, :'m_bar', 'descarte', :'tab');
set session_replication_role = origin;

select public.calcular_balance_planta(:'ll', array[:'tl']::uuid[], 'turno') as b \gset
select pg_temp.verificar((select jsonb_array_length(x -> 'motivos') = 1 and (x -> 'motivos' -> 0 ->> 'kg')::numeric = 1900
                            from jsonb_array_elements(:'b'::jsonb -> 'mermas') x where x ->> 'destino' = 'his_ext'),
                         'B2: Granillo aparece una vez con 1.900 kg');
select pg_temp.verificar((:'b'::jsonb -> 'rendimiento' ->> 'recuperado_kg')::numeric = 1900
                         and (:'b'::jsonb -> 'rendimiento' ->> 'con_recuperado_kg_t')::numeric - (:'b'::jsonb -> 'rendimiento' ->> 'kg_t')::numeric = 190,
                         'B1: el rendimiento con lo recuperado suma 190 kg por tonelada');
select pg_temp.verificar((:'b'::jsonb -> 'rendimiento' ->> 'con_recuperado_pct')::numeric
                           = round((:'b'::jsonb -> 'rendimiento' ->> 'con_recuperado_kg_t')::numeric / 980 * 100, 1),
                         'B1: % del teórico con lo recuperado');

update public.motivos_planta set activo = true where id in (select id from his_activos_465);
