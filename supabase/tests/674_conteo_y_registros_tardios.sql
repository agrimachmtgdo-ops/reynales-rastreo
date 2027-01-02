-- Conteo y registros tardíos: el mismo resultado sin importar si se guardó primero el movimiento o se aprobó primero el ajuste.
-- Materia prima, harina, ingreso tardío, varios tardíos, recálculo, silo sin saldo, silo vaciado, lote de sacos, conteo posterior y resolución.
-- Datos inventados. Se deshace al final.
\set QUIET on
\pset tuples_only on
\pset format unaligned
begin;
create function pg_temp.verificar(cond boolean, msg text) returns void language plpgsql as $$
begin
  if cond is not true then raise exception 'FALLÓ: %', msg; end if;
  raise notice 'ok - %', msg;
end $$;
create function pg_temp.error_de(sql text) returns text language plpgsql as $$
begin execute sql; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.como(u uuid) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $$;
create function pg_temp.saldo(l uuid) returns numeric language sql as $$ select saldo_kg::numeric(12,1) from public.lotes_producidos where id = l $$;
-- Lo que hace la base al confirmar cada operación.
create function pg_temp.confirmar() returns void language plpgsql as $$ begin set constraints all immediate; set constraints all deferred; end $$;
create function pg_temp.pend(s uuid) returns jsonb language sql as $$ select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(public.conciliaciones_conteo_lista(true)) x where x ->> 'silo_id' = s::text and x ->> 'estado' = 'pendiente' $$;
create function pg_temp.lista(s uuid) returns jsonb language sql as $$ select coalesce(jsonb_agg(x), '[]') from jsonb_array_elements(public.conciliaciones_conteo_lista(true)) x where x ->> 'silo_id' = s::text $$;
create function pg_temp.cuadra(s uuid) returns boolean language sql as $$ select bool_and(l.saldo_kg = (select coalesce(sum(kg), 0) from public.movimientos_lote where lote_id = l.id)) from public.lotes_producidos l where l.silo_id = s $$;

insert into auth.users (email) select x || '674@reynales.test' from unnest(array['adm', 'pro', 'rev', 'ger', 'pla', 'alm']) x;
select id as adm from auth.users where email = 'adm674@reynales.test' \gset
select id as pro from auth.users where email = 'pro674@reynales.test' \gset
select id as rev from auth.users where email = 'rev674@reynales.test' \gset
select id as ger from auth.users where email = 'ger674@reynales.test' \gset
select id as pla from auth.users where email = 'pla674@reynales.test' \gset
select id as alm from auth.users where email = 'alm674@reynales.test' \gset
update public.usuarios u set activo = true, nombre = 'Persona ' || left(a.email, 3), perfiles = array[case left(a.email, 3) when 'adm' then 'administrador' when 'pro' then 'produccion' when 'rev' then 'produccion' when 'ger' then 'gerencia' when 'pla' then 'planta' else 'almacen' end] from auth.users a where a.id = u.id and a.email like '%674@reynales.test';
insert into public.productos (nombre, tipo_material, prefijo_lote, vida_util_dias, rendimiento_teorico_kg_t) values ('Harina 674', 'terminado', 'HJ', 180, 1000) returning id as hi \gset
insert into public.productos (nombre, tipo_material, prefijo_lote) values ('Soya 674', 'materia_prima', 'SJ') returning id as soya \gset
insert into public.silos (codigo, nombre, capacidad_kg) values ('S-674', 'Soya 674', 300000) returning id as s1 \gset
insert into public.lineas_planta (codigo, nombre, orden, base_seca, producto_id, capacidad_kg_h, registro_produccion, factor_capacidad, materia_prima_id, silo_materia_prima_id) values ('harina_tardios', 'Harina 674', 674, true, :'hi', 1000, 'estimado', 1.00, :'soya', :'s1') returning id as lin \gset
insert into public.silos (codigo, nombre, capacidad_kg, producto_id, linea_id) values ('EX-674', 'Harina 674', 90000, :'hi', :'lin') returning id as e1 \gset
update public.lineas_planta set silo_llenado_id = :'e1' where id = :'lin';
insert into public.equipos_planta (linea_id, nombre, capacidad_kg_h, horometro) values (:'lin', 'Extrusora 674', 1000, true) returning id as eq \gset
insert into public.turnos_plantilla (nombre, hora_inicio, hora_fin, orden, linea_id) values ('T674', '06:00', '18:00', 1, :'lin') returning id as tp \gset
update public.motivos_planta set activo = false where destino = 'his_ext';
insert into public.jefes_turno (nombre, pin_hash) values ('Jefe 674', 'x') returning id as jefe \gset
create function pg_temp.lote(p_prod uuid, p_cod text, p_dias int, p_kg numeric, p_silo uuid, p_clase text) returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id, creado_en)
  values (p_prod, p_cod, (now() at time zone 'America/La_Paz')::date - p_dias, 'granel', 'liberado', 'inventario_inicial', p_clase, p_kg, p_silo, now() - make_interval(days => p_dias)) returning id into v;
  insert into public.movimientos_lote (lote_id, tipo, kg, creado_en) values (v, 'inventario_inicial', p_kg, now() - make_interval(days => p_dias));
  return v;
end $$;
select pg_temp.lote(:'soya', 'SJ-674-1', 9, 60000, :'s1', 'materia_prima') as l1 \gset
select pg_temp.lote(:'soya', 'SJ-674-2', 5, 40000, :'s1', 'materia_prima') as l2 \gset
select pg_temp.lote(:'hi', 'HJ-674-1', 4, 20000, :'e1', 'terminado') as g1 \gset
-- Un turno ya cerrado que empezó hace 10 horas y trabajó 10 (10.000 kg de harina con 10.000 de soya).
-- Cada turno va un día antes que el más antiguo de la línea: así no se repite la fecha, sea cual sea la hora en que corra la prueba.
create function pg_temp.turno(p_lin uuid, p_tp uuid, p_jefe uuid, p_eq uuid, p_desde interval, p_hasta interval) returns uuid language plpgsql as $$
declare v uuid;
begin
  perform set_config('session_replication_role', 'replica', true);
  insert into public.turnos_planta (linea_id, fecha, turno_id, jefe_apertura_id, abierto_en, estado, cerrado_en, jefe_cierre_id, hora_inicio, hora_fin, registro_tardio, duracion_unica, factor_capacidad)
  values (p_lin, least(((now() - p_desde) at time zone 'America/La_Paz')::date, (select min(fecha) - 1 from public.turnos_planta where linea_id = p_lin)), p_tp, p_jefe, now() - p_desde, 'cerrado', now() - p_hasta, p_jefe, ((now() - p_desde) at time zone 'America/La_Paz')::time, ((now() + interval '2 hours') at time zone 'America/La_Paz')::time, false, true, 1.00) returning id into v;
  insert into public.horas_efectivas_turno (turno_id, equipo_id, horas, origen) values (v, p_eq, extract(epoch from p_desde - p_hasta) / 3600, 'manual');
  perform set_config('session_replication_role', 'origin', true);
  return v;
end $$;
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '10 hours', '0 hours') as t \gset
-- Un consumo anotado por una persona, con la hora en que ocurrió, guardado ahora.
create function pg_temp.consumo(p_turno uuid, p_silo uuid, p_lote uuid, p_kg numeric, p_en timestamptz) returns uuid language plpgsql as $$
declare e uuid;
begin
  insert into public.eventos_turno (turno_id, uid, tipo, clase, kg, silo_id, ocurrido_en) values (p_turno, gen_random_uuid(), 'consumo', 'materia_prima', p_kg, p_silo, p_en) returning id into e;
  insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (p_lote, 'consumo', -p_kg, e);
  return e;
end $$;
create function pg_temp.conteo(p_silo uuid, p_sis numeric, p_kg numeric, p_en timestamptz, p_por uuid, p_medido timestamptz default null) returns uuid language sql as $$
  insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_por, contado_en, medido_en)
  values (public.lunes_de((now() at time zone 'America/La_Paz')::date), p_silo, p_sis, p_kg, round((p_kg - p_sis) / p_sis * 100, 2), 'por_aprobar', p_por, p_en, p_medido) returning id $$;
select pg_temp.confirmar();
select pg_temp.como(:'pro');

-- ═════ 1 · Materia prima: tardío → ajuste y ajuste → tardío ═════
select pg_temp.conteo(:'s1', 100000, 90000, now() - interval '1 hour', :'pla') as c1 \gset
savepoint base;
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Faltante del conteo'')', :'c1')) like '%se guardaron -10.000,0 kg que ocurrieron antes del conteo%Pida recontar.', '1 · tardío → ajuste: el ajuste no se aplica encima');
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.pend(:'s1') = '[]', '1 · tardío → ajuste: el saldo queda igual a lo contado, sin conciliación');
select concat_ws('/', pg_temp.saldo(:'l1'), pg_temp.saldo(:'l2')) as orden_a \gset
rollback to base;
select to_jsonb(c) as original from public.conteos_silo c where id = :'c1' \gset
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.cuadra(:'s1'), '1 · ajuste → tardío: el saldo sigue igual a lo contado: no baja a 80.000');
select pg_temp.verificar(concat_ws('/', pg_temp.saldo(:'l1'), pg_temp.saldo(:'l2')) = :'orden_a', '1 · los dos órdenes dejan el mismo saldo en cada lote: el consumo sale de su lote y el ajuste se deshace donde se tomó');
select pg_temp.pend(:'s1') -> 0 as p \gset
select pg_temp.verificar(jsonb_array_length(pg_temp.pend(:'s1')) = 1 and (:'p'::jsonb ->> 'al_corte_kg')::numeric = -10000 and (:'p'::jsonb ->> 'provisional_kg')::numeric = 10000 and (:'p'::jsonb ->> 'ajuste_kg')::numeric = -10000 and :'p'::jsonb ->> 'supera_ajuste' = 'false', '1 · queda una sola conciliación pendiente con lo que el ajuste ya había tomado');
select pg_temp.verificar((:'p'::jsonb ->> 'efectiva_hasta')::timestamptz = now() - interval '3 hours' and (:'p'::jsonb ->> 'corte')::timestamptz = now() - interval '1 hour' and (:'p'::jsonb ->> 'registrado_en')::timestamptz = now() and :'p'::jsonb ->> 'registrado_por' = 'Persona pla', '1 · hora efectiva, hora de corte y hora de registro van separadas, con quién lo guardó');
select pg_temp.verificar((select to_jsonb(c) - 'estado' - 'motivo' - 'aprobado_por' - 'aprobado_en' = :'original'::jsonb - 'estado' - 'motivo' - 'aprobado_por' - 'aprobado_en' and kg_sistema = 100000 and kg_contado = 90000 from public.conteos_silo c where id = :'c1')
  and (select count(*) = 1 and sum(kg) = -10000 from public.movimientos_lote where tipo = 'consumo' and lote_id = :'l1'), '1 · el conteo original y el registro tardío quedan completos, sin editar');
select pg_temp.verificar((select count(*) = 3 and bool_and(kg <> 0) from public.movimientos_lote where creado_en = now() and lote_id in (:'l1', :'l2')), '1 · tres movimientos: ajuste, consumo y contramovimiento');
-- Lo ocurrido después de contar se descuenta entero.
select pg_temp.consumo(:'t', :'s1', :'l1', 2000, now() - interval '10 minutes') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 88000 and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 10000, '1 · un consumo posterior al conteo se descuenta entero');
savepoint uno;

-- ═════ 2 · Varios tardíos, anulación y repetición ═════
select pg_temp.como(:'pla');
select pg_temp.consumo(:'t', :'s1', :'l2', 1500, now() - interval '2 hours') as e2 \gset
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(public.saldo_silo(:'s1') = 88000 and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 11500 and pg_temp.pend(:'s1') -> 0 ->> 'supera_ajuste' = 'true', '2 · otro tardío del mismo turno se suma a la misma conciliación y se avisa que ya pesa más que el ajuste');
insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) values (:'l2', 'anulacion_consumo', 1500, :'e2');
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 88000 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 10000, '2 · si el tardío se anula, su contramovimiento también se deshace');
select count(*) as antes from public.movimientos_lote \gset
select public.conteo_tardio__cuadrar((pg_temp.pend(:'s1') -> 0 ->> 'id')::uuid), public.conteo_tardio__asentar(id) from public.conteos_ajustados where silo_id = :'s1' \g /dev/null
select pg_temp.verificar((select count(*) = :antes from public.movimientos_lote), '2 · repetir el cálculo no agrega movimientos');
rollback to uno;

-- ═════ 3 · Resolver ═════
select pg_temp.pend(:'s1') -> 0 ->> 'id' as h \gset
select format('select public.conciliacion_conteo_resolver(%L, ''compensar'')', :'h') as compensar \gset
select format('select public.conciliacion_conteo_resolver(%L, ''no_incluido'', ''El camión de la tolva no había descargado'')', :'h') as devolver \gset
select pg_temp.como(:'alm');
select pg_temp.verificar(pg_temp.error_de(:'compensar') like '%la resuelve quien aprueba los ajustes%' and pg_temp.error_de('select public.conciliaciones_conteo_lista()') like '%las ven producción, gerencia%', '3 · almacén ni la ve ni la resuelve');
savepoint propio;
update public.usuarios set perfiles = '{produccion}' where id = :'pla';
select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(:'compensar') like '%persona distinta%' and pg_temp.pend(:'s1') -> 0 ->> 'puede_resolver' = 'false', '3 · quien guardó el tardío no la resuelve, aunque sea de producción');
rollback to propio;
-- La revisa otra persona de Producción: ni quien guardó el registro ni quien aprobó el ajuste (así vale también con 20280827000100).
select pg_temp.como(:'rev');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''no_incluido'')', :'h')) like '%Escriba cómo se comprobó%', '3 · decir que el conteo no lo incluía exige explicarlo');
select pg_temp.verificar(pg_temp.error_de(format('select public.corregir_movimiento_lote(%L, ''Movimiento equivocado'')', (select movimiento_id from public.conciliaciones_conteo_movs where conciliacion_id = :'h' and papel = 'compensacion' limit 1))) like '%es de una conciliación de conteo%', '3 · el contramovimiento no se corrige suelto desde Lotes');
savepoint resolver;
select public.conciliacion_conteo_resolver(:'h', 'compensar') as r1 \gset
select public.conciliacion_conteo_resolver(:'h', 'compensar') as r2 \gset
select pg_temp.confirmar();
select pg_temp.verificar(:'r1'::jsonb ->> 'estado' = 'compensada' and :'r2'::jsonb ->> 'repetida' = 'true' and public.saldo_silo(:'s1') = 88000, '3 · compensar deja firme el contramovimiento; repetirlo no hace nada');
select pg_temp.verificar(pg_temp.error_de(:'devolver') like '%ya fue resuelta%', '3 · resuelta, no se cambia la decisión');
rollback to resolver;
select public.conciliacion_conteo_resolver(:'h', 'no_incluido', 'El camión de la tolva no había descargado') \g /dev/null
select public.conciliacion_conteo_resolver(:'h', 'no_incluido', 'El camión de la tolva no había descargado') as r2 \gset
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 78000 and :'r2'::jsonb ->> 'repetida' = 'true' and pg_temp.cuadra(:'s1') and (select count(*) = 2 and sum(m.kg) = 0 from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = :'h' and c.papel <> 'tardio'), '3 · si el conteo no lo incluía, el consumo vale además del ajuste, con otro movimiento enlazado y una sola vez');
rollback to resolver;
update public.controles_produccion set activo = true where clave = 'ajuste_con_respaldo';
select pg_temp.verificar(pg_temp.error_de(:'compensar') like '%la resuelve quien aprueba%', '3 · con «ajuste con respaldo» encendido, producción ya no la resuelve');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(:'compensar') = '', '3 · y gerencia sí');
rollback to resolver;

-- ═════ 4 · Un conteo posterior la deja sin efecto ═════
select pg_temp.como(:'pro');
update public.conteos_silo set semana = semana - 7 where id = :'c1';
select pg_temp.conteo(:'s1', 88000, 87000, now(), :'pla') as c2 \gset
select public.aprobar_ajuste_silo(:'c2', 'Faltante del conteo') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 87000 and pg_temp.pend(:'s1') = '[]' and pg_temp.lista(:'s1') -> 0 ->> 'estado' = 'reemplazada', '4 · el conteo posterior ajusta contra el saldo provisional y reemplaza lo pendiente');
select pg_temp.verificar(pg_temp.error_de(:'devolver') like '%Un conteo posterior ya ajustó%' and public.saldo_silo(:'s1') = 87000, '4 · lo reemplazado no se resuelve: volvería a cambiar un saldo ya contado');
select pg_temp.consumo(:'t', :'s1', :'l1', 700, now() - interval '4 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 87000 and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 700, '4 · un tardío anterior a los dos conteos se concilia una sola vez, con el último');
rollback to base;

-- ═════ 5 · Cierre real del turno: solo la parte anterior al conteo ═════
-- El turno trabajó 10 horas y se contó a las 6: 6.000 kg de soya y 6.000 de harina son anteriores. Los asienta el propio sistema.
update public.conteos_silo set contado_en = now() - interval '4 hours', kg_contado = 94000 where id = :'c1';
select pg_temp.conteo(:'e1', 20000, 26000, now() - interval '4 hours', :'pla', now() - interval '4 hours') as ch \gset
savepoint cinco;
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar((select sum(kg) = 10000 from public.eventos_turno where turno_id = :'t' and tipo = 'consumo' and anulado_en is null) and public.saldo_silo(:'e1') = 30000 and public.saldo_silo(:'s1') = 90000, 'preparación: el turno asienta 10.000 kg de harina y 10.000 de soya');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_silo(%L, ''Faltante del conteo'')', :'c1')) like '%se guardaron -6.000,0 kg%', '5 · tardío → ajuste: de los 10.000 kg que el turno descontó al cerrar, 6.000 son anteriores al conteo');
select pg_temp.verificar((select estado = 'ok' and kg_sistema = 26000 from public.conteos_silo where id = :'ch'), '5 · tardío → ajuste, harina: el conteo se recalcula solo y ya no pide ajuste');
rollback to cinco;
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.como(:'ger');
select public.aprobar_ajuste_silo(:'ch', 'Sobrante del conteo') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 94000 and public.saldo_silo(:'e1') = 26000, 'preparación: los dos ajustes ya aprobados');
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 6000 and (pg_temp.pend(:'s1') -> 0 ->> 'movido_kg')::numeric = -10000, '5 · ajuste → tardío, soya: 100.000 - 10.000, igual que en el otro orden; se concilian 6.000 de los 10.000');
select pg_temp.verificar(public.saldo_silo(:'e1') = 30000 and (pg_temp.pend(:'e1') -> 0 ->> 'provisional_kg')::numeric = -6000, '5 · ajuste → tardío, harina (signo contrario): 20.000 + 10.000, igual que en el otro orden');
select pg_temp.verificar(public.saldo_silo_a_la_hora(:'e1', now() - interval '4 hours') = 26000 and pg_temp.cuadra(:'e1'), '5 · el saldo de harina a la hora de corte es exactamente lo contado');
-- El turno se corrige: se anula y se vuelve a asentar.
update public.horas_efectivas_turno set horas = 9 where turno_id = :'t';
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 90400 and public.saldo_silo(:'e1') = 29600 and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and jsonb_array_length(pg_temp.pend(:'e1')) = 1 and (pg_temp.pend(:'e1') -> 0 ->> 'provisional_kg')::numeric = -5400, '5 · corregir las horas a 9 rehace la conciliación: 5.400 anteriores y 3.600 posteriores, sin sumar dos veces');
rollback to base;

-- ═════ 6 · Silo que quedó sin saldo: el tardío se guarda igual ═════
update public.conteos_silo set contado_en = now() - interval '30 minutes', kg_contado = 0 where id = :'c1';
savepoint seis;
select public.aprobar_ajuste_silo(:'c1', 'Silo barrido y vacío') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 0, 'preparación: el ajuste dejó el silo en cero');
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar((select sum(kg) = 9500 from public.eventos_turno where turno_id = :'t' and tipo = 'consumo' and anulado_en is null) and public.saldo_silo(:'s1') = 0 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 9500, '6 · el turno registra los 9.500 kg que consumió antes de contar, el silo sigue en cero y lo demás queda como faltante');
-- Lo mismo con un consumo que anota la tableta. El turno sigue abierto y dice a qué hora ocurrió.
rollback to seis;
select public.aprobar_ajuste_silo(:'c1', 'Silo barrido y vacío') \g /dev/null
select pg_temp.confirmar();
-- Preparación: el mismo turno, como si todavía no se hubiera entregado (uno firmado no vuelve a abrirse).
set local session_replication_role = replica;
update public.turnos_planta set estado = 'abierto', cerrado_en = null, jefe_cierre_id = null, fecha = ((now() - interval '10 hours') at time zone 'America/La_Paz')::date where id = :'t';
set local session_replication_role = origin;
select pg_temp.como(:'pla');
create function pg_temp.anotar(p_turno uuid, p_silo uuid, p_en timestamptz) returns text language sql as $$
  select format('select public.registrar_evento_turno(%L, %L)', p_turno, jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'consumo', 'clase', 'materia_prima', 'silo_id', p_silo, 'kg', 5000, 'hora_real', to_char(p_en at time zone 'America/La_Paz', 'HH24:MI'))) $$;
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '10 minutes')) like '%no alcanza para 5.000 kg%', '6 · la tableta no consume después de contar lo que no hay');
select pg_temp.verificar(pg_temp.error_de(pg_temp.anotar(:'t', :'s1', now() - interval '3 hours')) = '', '6 · pero sí anota tarde lo que salió antes de contar');
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(public.saldo_silo(:'s1') = 0 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 5000 and (pg_temp.pend(:'s1') -> 0 ->> 'efectiva_desde')::timestamptz between now() - interval '3 hours 1 minute' and now() - interval '3 hours', '6 · y el silo sigue en cero, con su conciliación');
rollback to seis;
-- Declarado vacío con el cierre de lote.
select public.cierre_lote_silo_interno(:'s1', 'Silo vacío y barrido') ->> 'cierre_id' as cie \gset
select pg_temp.confirmar();
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 0 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 10000 and pg_temp.pend(:'s1') -> 0 ->> 'tipo_conteo' = 'cierre', '6 · con el silo vaciado por cierre de lote pasa lo mismo: consumo completo y silo en cero');
select pg_temp.como(:'adm');
select public.anular_cierre_lote_silo(:'cie', 'No estaba vacío') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.pend(:'s1') = '[]' and pg_temp.lista(:'s1') -> 0 ->> 'estado' = 'sin_efecto' and pg_temp.cuadra(:'s1'), '6 · si el cierre se anula, vuelven los 100.000 menos los 10.000 consumidos y la conciliación queda sin efecto');
rollback to base;

-- ═════ 7 · Corregir el ajuste, conteo de un lote de sacos y corte quincenal ═════
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
insert into public.movimientos_lote (lote_id, tipo, kg, motivo, corrige_id) select lote_id, 'correccion', -kg, 'El conteo estaba mal anotado', id from public.movimientos_lote where conteo_silo_id = :'c1' and kg < 0 limit 1;
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.pend(:'s1') = '[]', '7 · si el ajuste se corrige, el contramovimiento se deshace con él: queda solo el consumo');
rollback to base;
insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, vence, presentacion, estado, origen, unidades_producidas, kg_producidos) values (:'hi', 'HJ-674-S', current_date - 2, current_date + 90, 'saco_50', 'liberado', 'inventario_inicial', 200, 10000) returning id as ls \gset
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, creado_en) values (:'ls', 'inventario_inicial', 200, 10000, now() - interval '2 days');
insert into public.ajustes_lote_solicitudes (lote_id, clase, motivo_tipo, unidades, kg, motivo, limite_kg, solicitado_por, solicitado_en) values (:'ls', 'ajuste', 'conteo', -20, -1000, 'Faltan 20 sacos en la nave', 0, :'pla', now() - interval '1 hour') returning id as sol \gset
insert into public.envasados_silo (uid, silo_id, linea_id, producto_id, presentacion, unidades, kg, peso_origen, envasado_en, saldo_sistema_kg) values (gen_random_uuid(), :'e1', :'lin', :'hi', 'saco_50', 10, 500, 'nominal', now() - interval '5 hours', 20000) returning id as env \gset
savepoint siete;
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (:'ls', 'produccion', 10, 500, :'env');
select pg_temp.confirmar();
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_ajuste_lote(%L)', :'sol')) like '%Rechácelo y pida uno nuevo%', '7 · lote contado, tardío → ajuste: se pide un ajuste nuevo');
rollback to siete;
select pg_temp.como(:'ger');
select public.aprobar_ajuste_lote(:'sol') \g /dev/null
select pg_temp.confirmar();
insert into public.movimientos_lote (lote_id, tipo, unidades, kg, envasado_silo_id) values (:'ls', 'produccion', 10, 500, :'env');
select pg_temp.confirmar();
select pg_temp.verificar((select saldo_unidades = 180 and saldo_kg = 9000 from public.lotes_producidos where id = :'ls'), '7 · lote contado, ajuste → envasado tardío: siguen los 180 sacos contados, en sacos y en kilos');
rollback to siete;
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, medido_en, factor_actual, silos, registrado_por) values (:'lin', date_trunc('month', current_date)::date, date_trunc('month', current_date)::date + 14, now() - interval '15 days', now() - interval '1 hour', 1.00,
  jsonb_build_array(jsonb_build_object('silo_id', :'s1', 'ajusta', true, 'diferencia_kg', -10000, 'motivo', 'Medido', 'rol', 'materia_prima')), :'pla') returning id as cq \gset
savepoint quincena;
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_corte_quincena(%L, false)', :'cq')) like '%Registre el corte de nuevo%', '7 · corte quincenal, tardío → ajuste: pide registrar el corte de nuevo');
rollback to quincena;
select pg_temp.como(:'pro');
select public.aprobar_corte_quincena(:'cq', false) \g /dev/null
select pg_temp.confirmar();
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 90000 and pg_temp.pend(:'s1') -> 0 ->> 'tipo_conteo' = 'quincena', '7 · corte quincenal, ajuste → tardío: el saldo sigue en lo medido');
rollback to base;

-- ═════ 8 · Cortes anteriores y ajustes de antes de la migración ═════
select md5(public.inventario_al_corte(now() - interval '1 day')::text || public.silos_conciliacion(current_date - 8, current_date - 1)::text || public.saldo_libros_al(:'s1', null, now() - interval '1 day')::text || public.saldo_silo_en(:'s1', now() - interval '1 day')::text || public.saldo_silo_a_la_hora(:'e1', now() - interval '1 day')::text) as pasado \gset
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(md5(public.inventario_al_corte(now() - interval '1 day')::text || public.silos_conciliacion(current_date - 8, current_date - 1)::text || public.saldo_libros_al(:'s1', null, now() - interval '1 day')::text || public.saldo_silo_en(:'s1', now() - interval '1 day')::text || public.saldo_silo_a_la_hora(:'e1', now() - interval '1 day')::text) = :'pasado', '8 · existencias al corte, conciliación y saldos de cortes anteriores no cambian en nada');
select pg_temp.verificar((select sum((x ->> 'saldo_kg')::numeric) from jsonb_array_elements(public.inventario_al_corte(now()) -> 'lotes') x where x ->> 'silo' = 'S-674') = 90000 and (select (x ->> 'teorico_kg')::numeric from jsonb_array_elements(public.silos_conciliacion(current_date, current_date + 1)) x where x ->> 'silo' = 'S-674') = 90000 and (select (x ->> 'teorico_kg')::numeric from jsonb_array_elements(public.confiabilidad_planta() -> 'silos') x where x ->> 'silo' = 'S-674') = 90000, '8 · existencias al corte, conciliación y confiabilidad muestran hoy el mismo saldo: 90.000');
rollback to base;
-- Un ajuste de antes: aprobado con el control sin instalar. Solo se lista.
alter table public.movimientos_lote disable trigger movimientos_lote_tardio;
select public.aprobar_ajuste_silo(:'c1', 'Faltante del conteo') \g /dev/null
update public.movimientos_lote set creado_en = now() - interval '30 minutes' where conteo_silo_id = :'c1';
alter table public.movimientos_lote enable trigger movimientos_lote_tardio;
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select count(*) as antes from public.movimientos_lote \gset
select x as v from jsonb_array_elements(public.conteo_tardio_posibles()) x where x ->> 'ubicacion' = 'S-674' \gset
select pg_temp.verificar((:'v'::jsonb ->> 'tardio_kg')::numeric = -10000 and (:'v'::jsonb ->> 'ajuste_kg')::numeric = -10000 and public.saldo_silo(:'s1') = 80000 and pg_temp.pend(:'s1') = '[]' and (select count(*) = :antes from public.movimientos_lote), '8 · de un ajuste anterior a la migración solo se informa el posible doble: no se toca el saldo');
rollback;
