-- Conteo con hora de corte: registros tardíos, movimientos durante el conteo, responsables y ajustes con respaldo. Se deshace al final.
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
begin execute sql; return null; exception when others then return sqlerrm; end $$;
create function pg_temp.soy(p text) returns text language sql security definer as $$ select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = p || '630@reynales.test'), 'role', 'authenticated')::text, false) $$;

insert into auth.users (email) select x || '630@reynales.test' from unnest(array['administrador', 'produccion', 'gerencia', 'planta', 'almacen', 'logistica', 'comercial']) x;
update public.usuarios u set activo = true, nombre = split_part(a.email, '630', 1), perfiles = array[split_part(a.email, '630', 1)] from auth.users a where a.id = u.id and a.email like '%630@reynales.test';
select pg_temp.soy('administrador') \gset
insert into public.productos (nombre, tipo_material, prefijo_lote, se_planifica, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 630', 'terminado', 'HT', true, 90, 1000) returning id as prod \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 630', 'materia_prima', 'ST') returning id as psoya \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad) values ('harina_tardios', 'Harina 630', 630, true, :'prod', 1000, 'estimado', 1.00) returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('H1-630', 'Harina 630', 20000, :'prod', :'lin') returning id as h1 \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('H2-630', 'Harina 630', 20000, :'prod', :'lin') returning id as h2 \gset
insert into public.silos (codigo, nombre, capacidad_kg) values ('S1-630', 'Soya 630', 300000) returning id as s1 \gset
-- Corte hace 2 horas; los libros vienen de ayer.
select now() - interval '2 hours' as corte \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'prod', 'H1-630-A', current_date - 1, 'granel', 'liberado', 'produccion', 'terminado', 15000, :'h1') returning id as lh1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'prod', 'H2-630-A', current_date - 1, 'granel', 'liberado', 'produccion', 'terminado', 15000, :'h2') returning id as lh2 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (:'psoya', 'S1-630-A', current_date - 9, 'granel', 'liberado', 'inventario_inicial', 'materia_prima', 100000, :'s1') returning id as ls1 \gset
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, unidades_producidas, kg_producidos) values (:'prod', 'PT-630', current_date - 1, 'saco_50', 'liberado', 'produccion', 'terminado', 400, 20000) returning id as lpt \gset
insert into public.movimientos_lote (lote_id, tipo, kg, unidades, creado_en) values (:'lh1', 'produccion', 15000, null, now() - interval '1 day'), (:'lh2', 'produccion', 15000, null, now() - interval '1 day'), (:'ls1', 'inventario_inicial', 100000, null, now() - interval '9 days'), (:'lpt', 'produccion', 20000, 400, now() - interval '1 day');

-- Permisos: abre, cierra y concilia producción, gerencia o el administrador. Los demás solo anotan, o nada.
set role authenticated;
select pg_temp.soy('produccion') \gset
select public.conteo_corte_abrir(:'corte', 'Conteo 630') as co \gset
select pg_temp.soy('planta') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_registros(%L)', :'co')) like 'La conciliación del conteo la consultan%', 'planta no consulta los registros del corte');
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_registros(%L)', :'co')) is not null, 'almacén tampoco');
select pg_temp.soy('comercial') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.conteo_corte_registros(%L)', :'co')) is not null and pg_temp.error_de('select public.conteo_corte_ver()') is not null, 'comercial no ve el conteo');
select pg_temp.verificar(pg_temp.error_de(format('select * from public.conteo_corte__posteriores(%L)', :'corte')) like '%permission denied%', 'la función interna no se llama desde la aplicación');

-- El conteo: 14.000 en H1 (falta registrar 1.000), 15.000 en H2, 98.000 de soya, 390 sacos.
select pg_temp.soy('produccion') \gset
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'h1', 'kg', 13000, 'metodo', 'visual', 'responsable', 'Pareja A')) \gset x1_
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'h1', 'kg', 14000, 'metodo', 'visual', 'responsable', 'Pareja A')) \gset x2_
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'h2', 'kg', 15000, 'metodo', 'visual', 'responsable', 'Pareja A')) \gset x3_
select pg_temp.soy('almacen') \gset
select public.conteo_corte_anotar(:'co', jsonb_build_object('silo_id', :'s1', 'kg', 98000, 'metodo', 'visual', 'responsable', 'Pareja B')) \gset x4_
select public.conteo_corte_anotar(:'co', jsonb_build_object('lote_id', :'lpt', 'sanos', 390, 'rotos', 0, 'metodo', 'unidades', 'responsable', 'Pareja B')) \gset x5_
reset role;

-- Después del corte se guarda: un envasado de antes, otro de después, una carga sin hora, una carga terminada antes, un ajuste y un turno que cruza el corte.
do $$
declare v uuid; c timestamptz := now() - interval '2 hours'; h uuid := (select id from public.silos where codigo = 'H1-630'); h2 uuid := (select id from public.silos where codigo = 'H2-630');
  l uuid := (select id from public.lineas_planta where codigo = 'harina_tardios'); p uuid := (select id from public.productos where nombre = 'Harina 630'); u uuid := (select id from auth.users where email = 'produccion630@reynales.test');
  v_t uuid; v_tp uuid; v_e uuid; v_c uuid; v_j uuid;
begin
  insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 630', 'x') returning id into v_j;
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, jefe_id, registrado_por) values (gen_random_uuid(), h, l, p, 'saco_50', 20, 1000, c - interval '3 hours', v_j, u) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, registrado_por) values ((select id from public.lotes_producidos where codigo = 'H1-630-A'), 'consumo', -1000, v, u);
  insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, envasado_en, jefe_id, registrado_por) values (gen_random_uuid(), h2, l, p, 'saco_50', 40, 2000, c + interval '1 hour', v_j, u) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg, envasado_silo_id, registrado_por) values ((select id from public.lotes_producidos where codigo = 'H2-630-A'), 'consumo', -2000, v, u);
  insert into public.movimientos_lote (lote_id, tipo, unidades, kg, registrado_por) values ((select id from public.lotes_producidos where codigo = 'PT-630'), 'carga', -10, -500, u);
  insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, motivo, kg, registrado_por) values ((select id from public.lotes_producidos where codigo = 'H2-630-A'), 'ajuste', 'conteo', 'Ajuste posterior', 100, u);
  -- Turno de cuatro horas con el corte en la mitad: 4.000 kg producidos y 8.200 de soya.
  insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T630', '03:00', '15:00', 1, l) returning id into v_tp;
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, hora_inicio, hora_fin, registro_tardio, duracion_unica, marcha_desde, cerrado_en, jefe_cierre_id)
  values (l, (now() at time zone 'America/La_Paz')::date, v_tp, v_j, c - interval '2 hours', 'cerrado', '03:00', '15:00', false, true, c - interval '2 hours', c + interval '2 hours', v_j) returning id into v_t;
  insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h) values (l, 'Ext 630', 1000) returning id into v_e;
  insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen, arranque, parada) values (v_t, v_e, 4, 'manual', c - interval '2 hours', c + interval '2 hours' - interval '1 second');
  insert into public.eventos_turno (turno_id, uid, tipo, kg, silo_id, producto_id, lote_id, asiento_estimado, registrado_por) values (v_t, gen_random_uuid(), 'llenado', 4000, h2, p, (select id from public.lotes_producidos where codigo = 'H2-630-A'), true, u) returning id into v_c;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, registrado_por) values ((select id from public.lotes_producidos where codigo = 'H2-630-A'), 'produccion', 4000, v_c, u);
  insert into public.eventos_turno (turno_id, uid, tipo, clase, kg, silo_id, registrado_por) values (v_t, gen_random_uuid(), 'consumo', 'materia_prima', 8200, (select id from public.silos where codigo = 'S1-630'), u) returning id into v_c;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id, registrado_por) values ((select id from public.lotes_producidos where codigo = 'S1-630-A'), 'consumo', -8200, v_c, u);
end $$;
create temp table saldos630 as select id, saldo_kg from public.lotes_producidos;

set role authenticated;
select pg_temp.soy('produccion') \gset
select public.conteo_corte_registros(:'co') as r \gset
select pg_temp.verificar(:'r'::jsonb -> 'filas' = 'null' and :'r'::jsonb -> 'ubicaciones' = 'null' and (:'r'::jsonb ->> 'tardios')::int >= 3, 'con el conteo abierto dice cuántos registros tardíos hay, sin kilos ni ubicaciones');
select pg_temp.verificar(not exists (select 1 from jsonb_array_elements(:'r'::jsonb -> 'anotaciones') a where a ->> 'contado_kg' is not null), 'ni repite lo contado');
select public.conteo_corte_terminar(:'co');
select public.conteo_corte_registros(:'co') as r \gset
create function pg_temp.u(r jsonb, n text, c text) returns numeric language sql as $$ select (x ->> c)::numeric from jsonb_array_elements(r -> 'ubicaciones') x where x ->> 'nombre' = n $$;
create function pg_temp.dif(c uuid, n text) returns numeric language sql as $$ select (p ->> 'diferencia_kg')::numeric from jsonb_array_elements(public.conteo_corte_ver(c) -> 'partidas') p where p ->> 'nombre' = n $$;
select pg_temp.verificar(pg_temp.dif(:'co', 'H1-630') = -1000 and pg_temp.u(:'r', 'H1-630', 'tardio_kg') = -1000, 'envasado de antes del corte guardado después: explica los 1.000 kg que parecían faltar');
select pg_temp.verificar(abs(pg_temp.u(:'r', 'H2-630', 'tardio_kg') - 2000) < 1, 'turno que cruza el corte: solo la mitad de su producción era de antes');
select pg_temp.verificar((select count(*) from jsonb_array_elements(:'r'::jsonb -> 'filas') f where f ->> 'nombre' = 'H2-630' and f ->> 'clase' = 'posterior' and (f ->> 'kg')::numeric = -2000 and (f ->> 'al_corte_kg')::numeric = 0) = 1, 'el envasado hecho durante el conteo se muestra y no cuenta para el corte');
select pg_temp.verificar(abs(pg_temp.u(:'r', 'S1-630', 'tardio_kg') + 4100) < 1, 'el consumo de soya del turno se reparte igual que su producción');
select pg_temp.verificar(pg_temp.u(:'r', 'PT-630', 'por_confirmar_kg') = -500 and pg_temp.u(:'r', 'PT-630', 'tardio_kg') = 0, 'una carga sin hora real queda por confirmar: no se supone');
select pg_temp.verificar((select (f ->> 'al_corte_kg')::numeric = 0 and f ->> 'registrado_por' = 'produccion' from jsonb_array_elements(:'r'::jsonb -> 'filas') f where f ->> 'clase' = 'ajuste' and f ->> 'nombre' = 'H2-630'), 'un ajuste posterior se lista con quien lo hizo y no explica diferencias');
select pg_temp.verificar(:'r'::jsonb ->> 'abierto_por' = 'produccion' and :'r'::jsonb ->> 'cerrado_por' = 'produccion' and (select count(*) from jsonb_array_elements(:'r'::jsonb -> 'anotaciones') a where a ->> 'nombre' = 'S1-630' and a ->> 'anotado_por' = 'almacen' and a ->> 'responsable' = 'Pareja B') = 1, 'dice quién abrió, quién cerró, quién contó y quién anotó');
select pg_temp.verificar((select a ->> 'anulada_por' = 'produccion' and (a ->> 'contado_kg')::numeric = 13000 from jsonb_array_elements(:'r'::jsonb -> 'anotaciones') a where a ->> 'anulada_en' is not null), 'el dato que se volvió a anotar se conserva, con quien lo cambió');
reset role;
select pg_temp.verificar(not exists (select 1 from public.lotes_producidos l join saldos630 s using (id) where l.saldo_kg <> s.saldo_kg), 'contar, cerrar y consultar no cambia ninguna existencia');

-- Ajustes: apagado, todo igual. Encendido, con respaldo y dos personas.
select pg_temp.verificar(not public.control_activo('ajuste_con_respaldo') and public.limite_ajuste_lote(45450) = 909, 'el control nace apagado y el límite es el de siempre');
set role authenticated;
select pg_temp.soy('almacen') \gset
select pg_temp.verificar(public.ajustar_lote(:'ls1', -100, 'merma', 'Barrido del silo') ->> 'estado' = 'aplicado', 'apagado: un ajuste pequeño se aplica sin aprobación');
reset role;
update public.controles_produccion set activo = true where clave = 'ajuste_con_respaldo';
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.ajustar_lote(%L, -100, ''merma'', ''Barrido del silo'')', :'ls1')) like 'Cite en el motivo el respaldo%', 'encendido: sin documento no se pide el ajuste');
select public.ajustar_lote(:'ls1', -100, 'merma', 'Barrido del silo, Planilla N.º 12') as a \gset
select pg_temp.verificar(:'a'::jsonb ->> 'estado' = 'pendiente', 'encendido: hasta un ajuste pequeño espera aprobación');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'a'::jsonb ->> 'solicitud')) like 'Solo gerencia%', 'almacén no lo aprueba');
select pg_temp.soy('gerencia') \gset
select pg_temp.verificar(public.aprobar_ajuste_lote((:'a'::jsonb ->> 'solicitud')::uuid) ->> 'estado' = 'aprobada', 'lo aprueba gerencia');
select pg_temp.soy('administrador') \gset
select public.ajustar_lote(:'ls1', -50, 'merma', 'Muestra, acta 28/12') as b \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'b'::jsonb ->> 'solicitud')) like '%persona distinta%', 'quien lo pidió no lo aprueba, tampoco el administrador');
reset role;
insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_por) values (public.lunes_de(current_date), :'s1', 91650, 90000, -1.8, 'por_aprobar', (select id from auth.users where email = 'produccion630@reynales.test')) returning id as cs \gset
set role authenticated;
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Planilla 7'')', :'cs')) like 'El ajuste lo aprueba gerencia%', 'encendido: producción no aprueba el conteo de un silo');
select pg_temp.soy('administrador') \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''faltante'')', :'cs')) like 'Cite en el motivo%', 'el ajuste del conteo también cita su respaldo');
reset role;
update public.controles_produccion set activo = false where clave = 'ajuste_con_respaldo';
set role authenticated;
select pg_temp.soy('produccion') \gset
select pg_temp.verificar(public.aprobar_ajuste_silo(:'cs', 'faltante') ->> 'estado' = 'aprobado', 'apagado: la misma persona cuenta y aprueba, como hoy');
reset role;
rollback;
