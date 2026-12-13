-- Turnos · E3b: harina integral asentada por receta, silos de producto y envasado desde el silo.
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

insert into auth.users (email) values ('adm448@reynales.test') returning id as adm \gset
insert into auth.users (email) values ('pro448@reynales.test') returning id as pro \gset
insert into auth.users (email) values ('tab448@reynales.test') returning id as tab \gset
insert into auth.users (email) values ('com448@reynales.test') returning id as com \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm';
update public.usuarios set activo = true, perfiles = '{produccion}' where id = :'pro';
update public.usuarios set activo = true, perfiles = '{planta}' where id = :'tab';
update public.usuarios set activo = true, perfiles = '{comercial}' where id = :'com';

select (now() at time zone 'America/La_Paz')::date - 1 as ayer \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t)
values ('Harina 448', 'terminado', 'HY', true, 90, 970) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 448', 'materia_prima', 'SY') returning id as psoya \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('HIS 448', 'subproducto', 'HX') returning id as phis \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad)
values ('harina_silos_prueba', 'Harina silos 448', 448, true, :'prod', 2000, 'estimado', 0.95) returning id as lin \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('D448', '15:00', '03:00', 1, :'lin') returning id as pl \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 1 · 448', 1000) returning id as e1 \gset
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (:'lin', 'Extrusora 2 · 448', 1000) returning id as e2 \gset
select id as mot from public.motivos_planta where tipo = 'parada' order by orden limit 1 \gset

-- Silos: tres de producto de la línea, uno de aditivos, uno de soya (dos lotes) y uno de HIS-EXT (5.000 kg).
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-448-1', 'Harina 448 uno', 17000, :'prod', :'lin') returning id as x1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-448-2', 'Harina 448 dos', 17000, :'prod', :'lin') returning id as x2 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-448-3', 'Harina 448 tres', 17000, :'prod', :'lin') returning id as x3 \gset
insert into public.silos (codigo, nombre) values ('AD-448', 'Aditivos 448') returning id as sad \gset
insert into public.silos (codigo, nombre) values ('SY-448', 'Soya 448') returning id as ssy \gset
insert into public.silos (codigo, nombre) values ('HX-448', 'HIS 448') returning id as shx \gset
update public.lineas_planta set silo_llenado_id = :'x1', silo_materia_prima_id = :'ssy' where id = :'lin';

insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SY-448-A', :'ayer'::date - 10, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 20000, :'ssy') returning id as sa \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'psoya', 'SY-448-B', :'ayer'::date - 5, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 10000, :'ssy') returning id as sb \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id)
values (:'phis', 'HX-448-A', :'ayer'::date - 3, 'granel', 'liberado', 'produccion', 'subproducto', 5000, :'shx') returning id as ha \gset
insert into public.movimientos_lote (lote_id, tipo, kg) values (:'sa', 'inventario_inicial', 20000), (:'sb', 'inventario_inicial', 10000), (:'ha', 'produccion', 5000);

-- Solo el HIS-EXT de esta prueba cuenta (los motivos HIS-EXT de otras pruebas se apagan y se restauran al final).
create temp table his_activos_448 as select id from public.motivos_planta where destino = 'his_ext' and activo;
update public.motivos_planta set activo = false where id in (select id from his_activos_448);
insert into public.motivos_planta (tipo, nombre, destino, silo_id, producto_id) values ('merma', 'HIS 448', 'his_ext', :'shx', :'phis');

select set_config('request.jwt.claims', json_build_object('sub', :'adm', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.guardar_jefe_turno(null, 'Jefe 448', '4481', true) as jefe \gset
reset role;

-- Turno de ayer (15:00 a 03:00), abierto, con las paradas y consumos de la prueba E3a.
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer', :'pl', :'jefe', now() - interval '20 hours', 'abierto', :'tab', '15:00', '03:00')
returning id as t \gset
set session_replication_role = replica;
insert into public.eventos_turno (turno_id, uid, tipo, minutos, motivo_id, equipo_id, parada_tipo, registrado_por) values
  (:'t', gen_random_uuid(), 'parada', 40, :'mot', :'e1', 'no_planificada', :'tab'),
  (:'t', gen_random_uuid(), 'parada', 90, :'mot', :'e2', 'no_planificada', :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, parada_tipo, parada_inicio, parada_fin, registrado_por)
values (:'t', gen_random_uuid(), 'parada', :'mot', 'planificada',
        ((:'ayer'::date + time '18:00') at time zone 'America/La_Paz'), ((:'ayer'::date + time '18:30') at time zone 'America/La_Paz'), :'tab');
insert into public.eventos_turno (turno_id, uid, tipo, kg, clase, silo_id, registrado_por) values
  (:'t', gen_random_uuid(), 'consumo', 2000, 'aditivo', :'sad', :'tab'),
  (:'t', gen_random_uuid(), 'consumo', 500, 'materia_prima', :'ssy', :'tab');
set session_replication_role = origin;

-- ---------------------------------------------------------------------------
-- Abierto: no asienta nada. Al cerrar: llenado al silo en uso y materia prima por receta.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.asentar_estimado(:'t') ->> 'aplica')::boolean = false, 'turno abierto: no se asienta');
select public.cerrar_turno(:'t', :'jefe', '4481', null, '[]'::jsonb) as c \gset
select public.estimado_turno(:'t') as e \gset
reset role;

select pg_temp.verificar(:'c'::jsonb ->> 'estado' = 'ok' and (:'c'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 19791.7, 'al cerrar se asientan 19.791,7 kg');
select pg_temp.verificar((select count(*) = 1 and sum(kg) = 19791.7 and min(silo_id::text) = :'x1' from public.eventos_turno
                           where turno_id = :'t' and tipo = 'llenado' and anulado_en is null), 'un registro «Llenado» al silo en uso');
select l.id as l1, l.codigo as l1c from public.lotes_producidos l where l.silo_id = :'x1' \gset
select pg_temp.verificar((select estado = 'en_produccion' and clase = 'terminado' and presentacion = 'granel' and saldo_kg = 19791.7
                                 and kg_producidos = 19791.7 and turno_id is null and producto_id = :'prod'
                            from public.lotes_producidos where id = :'l1'), 'lote a granel del llenado, en producción');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'ha') = 0, 'HIS-EXT primero: se agota el HIS (5.000 kg)');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'sa') = 7158 and (select saldo_kg from public.lotes_producidos where id = :'sb') = 10000,
                         'la soya (17.842 − 5.000 = 12.842 kg) sale del lote más antiguo');
select pg_temp.verificar((:'e'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 19791.7 and :'e'::jsonb -> 'asiento' ->> 'silo' = 'EX-448-1'
                         and (:'e'::jsonb -> 'asiento' ->> 'faltante_kg')::numeric = 0 and jsonb_array_length(:'e'::jsonb -> 'asiento' -> 'consumos') = 2,
                         'el estimado del turno muestra lo asentado');
select pg_temp.verificar((:'e'::jsonb ->> 'consumo_registrado_kg')::numeric = 500 and (:'e'::jsonb ->> 'aditivos_kg')::numeric = 2000,
                         'lo asentado no se suma a lo registrado a mano');
select pg_temp.verificar((select count(*) = 2 and bool_and(estimada) from public.eventos_turno where turno_id = :'t' and tipo = 'consumo' and asiento_estimado and anulado_en is null),
                         'dos consumos por receta, marcados como estimados');

-- Volver a asentar sin cambios no mueve nada.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.asentar_estimado(:'t') ->> 'cambio')::boolean = false, 'sin cambios: no se vuelve a asentar');
select pg_temp.verificar(pg_temp.error_de(format('select public.anular_evento_turno(%L, %L)',
                           (select id from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null), 'No va')) like 'Este registro lo calcula el sistema%',
                         'lo asentado no se anula a mano');
reset role;

-- ---------------------------------------------------------------------------
-- Corrección: una parada más de 1 h en la extrusora 1 recalcula el asiento (mismo lote).
-- ---------------------------------------------------------------------------
insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, equipo_id, parada_tipo, parada_inicio, parada_fin, minutos, registrado_por)
values (:'t', gen_random_uuid(), 'parada', :'mot', :'e1', 'no_planificada',
        ((:'ayer'::date + time '20:00') at time zone 'America/La_Paz'), ((:'ayer'::date + time '21:00') at time zone 'America/La_Paz'), 60, :'tab');
select pg_temp.verificar((select sum(kg) = 18841.7 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is null)
                         and (select count(*) = 1 from public.eventos_turno where turno_id = :'t' and tipo = 'llenado' and anulado_en is not null),
                         'la parada nueva recalcula el llenado: 18.841,7 kg (el anterior queda anulado)');
select pg_temp.verificar((select saldo_kg = 18841.7 and kg_producidos = 18841.7 from public.lotes_producidos where id = :'l1')
                         and (select count(*) = 1 from public.lotes_producidos where silo_id = :'x1'), 'sigue el mismo lote del llenado');
select pg_temp.verificar((select saldo_kg from public.lotes_producidos where id = :'ha') = 0
                         and (select saldo_kg from public.lotes_producidos where id = :'sa') = 8137.4
                         and (select saldo_kg from public.lotes_producidos where id = :'sb') = 10000,
                         'materia prima recalculada: 16.862,6 kg (5.000 HIS + 11.862,6 soya)');

-- ---------------------------------------------------------------------------
-- Envasado desde el silo de producto.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select jsonb_array_length(public.opciones_envasado(:'t') -> 'silos_producto') as n_silos \gset
select pg_temp.verificar(:n_silos = 3, 'el envasado ofrece los 3 silos de producto de la línea');
select pg_temp.verificar(pg_temp.error_de(format('select public.envasar_turno(%L, %L)', :'t',
                           jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 100, 'jefe_id', :'jefe', 'pin', '4481'))) = 'Elija el silo de producto del que sale lo envasado.',
                         'sin silo no se envasa');
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 100,
                                                     'jefe_id', :'jefe', 'pin', '4481', 'silo_id', :'x1')) as en1 \gset
reset role;
select pg_temp.verificar(:'en1'::jsonb ->> 'estado' = 'ok' and (select saldo_kg from public.lotes_producidos where id = :'l1') = 13841.7,
                         '100 sacos (5.000 kg) bajan el lote a granel a 13.841,7 kg');
select pg_temp.verificar((select saldo_kg = 5000 and presentacion = 'saco_50' from public.lotes_producidos where id = (:'en1'::jsonb ->> 'lote_id')::uuid)
                         and (select silo_id = :'x1' and detalle -> 0 ->> 'silo' = 'EX-448-1' and detalle -> 0 -> 'origen' -> 0 ->> 'codigo' = :'l1c'
                                from public.eventos_turno where id = (:'en1'::jsonb ->> 'evento_id')::uuid),
                         'los sacos quedan en su lote y el registro guarda el silo y el lote de origen');

-- Un silo vacío: lo envasado entra como ajuste «envasado mayor que lo estimado»; anularlo deja todo en 0.
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50', 'unidades', 10,
                                                     'jefe_id', :'jefe', 'pin', '4481', 'silo_id', :'x3')) as en3 \gset
select public.estimado_real_silo(:'x3') as r3 \gset
reset role;
select pg_temp.verificar(public.saldo_silo(:'x3') = 0 and (select sum(m.kg) = 500 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                                                           where l.silo_id = :'x3' and m.tipo = 'ajuste'), 'silo vacío: 500 kg entran como ajuste y salen');
select pg_temp.verificar((:'r3'::jsonb ->> 'estimado_kg')::numeric = 0 and (:'r3'::jsonb ->> 'real_kg')::numeric = 500 and (:'r3'::jsonb ->> 'diferencia_kg')::numeric = 500,
                         'estimado 0 frente a 500 kg reales');
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.anular_evento_turno((:'en3'::jsonb ->> 'evento_id')::uuid, 'Silo equivocado');
reset role;
select pg_temp.verificar(public.saldo_silo(:'x3') = 0 and (select sum(m.kg) = 0 from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id
                                                           where l.silo_id = :'x3' and m.tipo = 'ajuste')
                         and (select saldo_kg from public.lotes_producidos where id = (:'en3'::jsonb ->> 'lote_id')::uuid) = 5000,
                         'anular el envasado devuelve el silo a 0 y quita el ajuste');

-- Con parte del llenado ya envasada, una corrección que cambia el estimado se frena con un mensaje claro.
select pg_temp.verificar(pg_temp.error_de(format(
  'insert into public.eventos_turno (turno_id, uid, tipo, motivo_id, equipo_id, parada_tipo, parada_inicio, parada_fin, minutos) values (%L, gen_random_uuid(), %L, %L, %L, %L, %L, %L, 30)',
  :'t', 'parada', :'mot', :'e2', 'no_planificada', ((:'ayer'::date + time '22:00') at time zone 'America/La_Paz'), ((:'ayer'::date + time '22:30') at time zone 'America/La_Paz')))
  like 'El silo EX-448-1 ya envasó parte de la harina estimada de este turno%', 'no se recalcula lo ya envasado');

-- Estimado frente a real del silo en uso: 18.841,7 estimados, 5.000 envasados; factor = 5.000 ÷ 19.830 (9,83 h + 10 h a 1.000 kg/h).
select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.estimado_real_silo(:'x1') as r1 \gset
select public.registrar_cierre_lote_silo(:'x1', 'Silo vacío (prueba)') as k1 \gset
select public.estimado_real_silo(:'x1', (:'k1'::jsonb ->> 'cierre_id')::uuid) as rk \gset
select public.estimado_real_silo(:'x1') as r1b \gset
reset role;
select pg_temp.verificar((:'r1'::jsonb ->> 'estimado_kg')::numeric = 18841.7 and (:'r1'::jsonb ->> 'real_kg')::numeric = 5000
                         and (:'r1'::jsonb ->> 'diferencia_kg')::numeric = -13841.7 and (:'r1'::jsonb ->> 'llenados')::integer = 1
                         and (:'r1'::jsonb ->> 'horas_extrusora')::numeric = 19.83 and (:'r1'::jsonb ->> 'factor_propuesto')::numeric = 0.25,
                         'silo en uso: estimado, real, horas y factor resultante');
select pg_temp.verificar((:'rk'::jsonb ->> 'estimado_kg')::numeric = 18841.7 and (:'rk'::jsonb ->> 'real_kg')::numeric = 5000
                         and public.saldo_silo(:'x1') = 0 and (:'r1b'::jsonb ->> 'estimado_kg')::numeric = 0,
                         'el cierre de lote guarda su período; después el silo empieza de cero');

-- ---------------------------------------------------------------------------
-- Silos de la línea, cambio de silo y faltante de materia prima.
-- ---------------------------------------------------------------------------
select set_config('request.jwt.claims', json_build_object('sub', :'com', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_silo_llenado(%L, %L)', :'lin', :'x2')) like 'Solo la tableta de planta%', 'comercial no cambia el silo');
select pg_temp.verificar(jsonb_array_length(public.silos_producto_linea(:'lin')) = 3, 'el personal ve los silos de producto');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cambiar_silo_llenado(%L, %L)', :'lin', :'ssy')) = 'Elija un silo de producto activo de esta línea.', 'solo silos de producto de la línea');
select public.cambiar_silo_llenado(:'lin', :'x2');
select pg_temp.verificar((select bool_and((s ->> 'en_uso')::boolean = (s ->> 'id' = :'x2')) from jsonb_array_elements(public.silos_producto_linea(:'lin')) s), 'EX-448-2 queda en uso');
reset role;

select set_config('request.jwt.claims', json_build_object('sub', :'pro', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.guardar_silo_receta(%L, null)', :'lin')) is null, 'producción quita el silo de soya de la receta');
reset role;
insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, abierto_por, hora_inicio, hora_fin)
values (:'lin', :'ayer'::date - 1, :'pl', :'jefe', now() - interval '44 hours', 'abierto', :'tab', '15:00', '03:00')
returning id as t2 \gset
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select public.cerrar_turno(:'t2', :'jefe', '4481', null, '[]'::jsonb) as c2 \gset
reset role;
select pg_temp.verificar((:'c2'::jsonb -> 'asiento' ->> 'llenado_kg')::numeric = 22800 and :'c2'::jsonb -> 'asiento' ->> 'silo' = 'EX-448-2'
                         and (:'c2'::jsonb -> 'asiento' ->> 'faltante_kg')::numeric = 23505.2,
                         'sin HIS ni silo de soya: el llenado entra igual y la materia prima queda como faltante');

-- Línea pesada: el envasado no pide silo.
update public.lineas_planta set registro_produccion = 'pesado' where id = :'lin';
select set_config('request.jwt.claims', json_build_object('sub', :'tab', 'role', 'authenticated')::text, false) \gset
set role authenticated;
select pg_temp.verificar((public.envasar_turno(:'t', jsonb_build_object('uid', gen_random_uuid(), 'producto_id', :'prod', 'presentacion', 'saco_50',
                           'unidades', 2, 'jefe_id', :'jefe', 'pin', '4481')) ->> 'estado') = 'ok', 'línea pesada: se envasa sin silo, como antes');
select pg_temp.verificar(public.estimado_turno(:'t') = '{"aplica": false}'::jsonb, 'línea pesada: sin estimado');
reset role;
update public.lineas_planta set registro_produccion = 'estimado' where id = :'lin';

-- Permisos
select pg_temp.verificar(not has_function_privilege('authenticated', 'public.asentar_estimado_turno(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.calcular_estimado_turno(uuid)', 'execute')
                         and not has_function_privilege('authenticated', 'public.consumo_por_receta(uuid,uuid,text,numeric)', 'execute')
                         and not has_function_privilege('anon', 'public.asentar_estimado(uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.estimado_real_silo(uuid,uuid)', 'execute')
                         and not has_function_privilege('anon', 'public.cerrar_turno(uuid,uuid,text,text,jsonb,uuid,jsonb)', 'execute')
                         and has_function_privilege('authenticated', 'public.silos_producto_linea(uuid)', 'execute')
                         and has_function_privilege('authenticated', 'public.envasar_turno(uuid,jsonb)', 'execute'), 'permisos de las funciones');
select pg_temp.verificar(not exists (select 1 from public.lineas_planta where codigo = 'harina')
                         or (select count(*) = 4 from public.silos s join public.lineas_planta l on l.id = s.linea_id where l.codigo = 'harina'),
                         'la línea de harina tiene sus 4 silos de producto');

-- Restaurar los motivos HIS-EXT de otras pruebas.
update public.motivos_planta set activo = false where nombre = 'HIS 448';
update public.motivos_planta set activo = true where id in (select id from his_activos_448);
