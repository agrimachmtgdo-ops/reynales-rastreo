#!/usr/bin/env bash
# Turnos · Etapa 02-B: silo efectivo, HIS-EXT al entregar, saldo compartido, horas posibles, vista previa, dictamen y estados.
# Usa los datos inventados de la prueba 613 y se deshace al final. Uso: bash supabase/tests/640_turnos_correccion_estructural.sh BASE
set -euo pipefail
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
insert into public.silos (codigo, tipo) select x, (select tipo from public.silos limit 1) from unnest(array['Q-S3','Q-S4']) x;
select id as s3 from public.silos where codigo = 'Q-S3' \gset
select id as s4 from public.silos where codigo = 'Q-S4' \gset
create function pg_temp.lote(p uuid, c text, f int, k numeric, s uuid) returns void language plpgsql security definer as $$
begin
  insert into public.lotes_producidos (producto_id, codigo, fecha_produccion, presentacion, estado, origen, clase, kg_producidos, silo_id) values (p, c, (now() at time zone 'America/La_Paz')::date - f, 'granel', 'liberado', 'recepcion', 'materia_prima', k, s);
  insert into public.movimientos_lote (lote_id, tipo, kg) select id, 'recepcion', kg_producidos from public.lotes_producidos where codigo = c and saldo_kg = 0;
end $$;
select pg_temp.lote(:'soya', 'QS4-A', 8, 60000, :'s4'), pg_temp.lote(:'soya', 'QS3-A', 8, 60000, :'s3') \gset
create function pg_temp.sale(t uuid, c text) returns numeric language sql security definer as $$
  select coalesce(sum(e.kg), 0) from public.eventos_turno e join public.silos s on s.id = e.silo_id where e.turno_id = t and e.tipo = 'consumo' and e.clase = 'materia_prima' and e.anulado_en is null and s.codigo = c $$;
create function pg_temp.corregible(t uuid) returns void language sql security definer as $$ update public.turnos_planta set correccion_hasta = now() + interval '6 hours', reabierto_en = now(), motivo_reapertura = 'Prueba 640' where id = t $$;
create function pg_temp.cerrar_correccion(t uuid) returns void language sql security definer as $$ update public.turnos_planta set correccion_hasta = null where id = t $$;
-- Un turno cuya soya sale del silo confirmado: s de principio a fin, o s y luego s2 desde la mitad.
create function pg_temp.origen(t uuid, s uuid, s2 uuid default null) returns void language plpgsql security definer as $$
declare d jsonb := public.duracion_turno_interna(t); a timestamptz := (d ->> 'desde')::timestamptz; m timestamptz := a + ((d ->> 'hasta')::timestamptz - a) / 2;
begin
  insert into public.turno_origen_soya_autorizado (turno_id, activo, motivo) values (t, true, 'Prueba 640');
  insert into public.turno_silos_soya (turno_id, silo_id, desde, hasta, motivo) values (t, s, a, case when s2 is not null then m end, 'inicio');
  if s2 is not null then insert into public.turno_silos_soya (turno_id, silo_id, desde, motivo) values (t, s2, m, 'agotado'); end if;
  perform public.asentar_estimado_turno(t); perform public.soya_reasentar(t);
end $$;
create function pg_temp.parada(t uuid, eq uuid, a numeric, b numeric) returns void language sql security definer as $$
  insert into public.eventos_turno (turno_id, uid, tipo, equipo_id, parada_inicio, parada_fin, minutos, parada_tipo, motivo_id) select t, gen_random_uuid(), 'parada', eq, x.abierto_en + make_interval(mins => (a * 60)::int), x.abierto_en + make_interval(mins => (b * 60)::int), ((b - a) * 60)::int, 'no_planificada', (select id from public.motivos_planta where tipo = 'parada' and categoria not in ('mecanica', 'electrica') order by orden limit 1) from public.turnos_planta x where x.id = t $$;
create function pg_temp.max(t uuid, n text) returns jsonb language sql security definer as $$ select x from jsonb_array_elements(public.turno__horas_maximas(t)) x where x ->> 'nombre' = n $$;
create function pg_temp.rige(c text, si boolean, desde timestamptz) returns void language sql security definer as $$ update public.controles_produccion set activo = si, actualizado_en = desde where clave = c $$;
create function pg_temp.item(t uuid, c text) returns jsonb language sql as $$ select x from jsonb_array_elements(public.controles_cierre_turno(t) -> 'items') x where x ->> 'clave' = c $$;
create function pg_temp.harina(t uuid) returns text language sql security definer as $$ select md5(string_agg(e.id::text || e.kg || e.lote_id, ',' order by e.id)) from public.eventos_turno e where e.turno_id = t and e.tipo = 'llenado' and e.anulado_en is null $$;
create function pg_temp.con(j jsonb, k text, v text) returns jsonb language sql as $$ select x from jsonb_array_elements(j) x where x ->> k = v limit 1 $$;
grant execute on all functions in schema pg_temp to authenticated;
select pg_temp.usar(:'tab') \gset

-- ═════ 1 · Conciliación con el silo de cada turno ═════
savepoint uno;
set role authenticated;
select public.his_ext_conciliacion() as c \gset
select pg_temp.verificar(:'c'::jsonb -> 'soya' ->> 'silo' = 'Q-S1' and :'c'::jsonb -> 'turnos' -> 0 -> 'soya' = '[{"kg": 4900.0, "silo": "Q-S1"}]', '1 · sin origen confirmado se usa el silo de la línea, como antes');
reset role;
select pg_temp.origen(:'t', :'s4') \gset
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.origen(:'t2', :'s3', :'s4') \gset
select pg_temp.foto() as f0 \gset
set role authenticated;
select public.his_ext_conciliacion() as c \gset
select pg_temp.verificar(:'c'::jsonb -> 'soya' ->> 'silo' = 'Q-S3, Q-S4' and position('Q-S1' in :'c') = 0, '1 · con el origen confirmado, el silo fijo no aparece en ninguna parte');
select pg_temp.verificar((select sum((s ->> 'falta_kg')::numeric) from jsonb_array_elements(:'c'::jsonb -> 'silos') s) = (:'c'::jsonb ->> 'total_kg')::numeric, '1 · lo pendiente repartido por silo suma exactamente el total');
select pg_temp.verificar((pg_temp.con(:'c'::jsonb -> 'silos', 'silo', 'Q-S3') ->> 'falta_kg')::numeric = 2450 and (pg_temp.con(:'c'::jsonb -> 'silos', 'silo', 'Q-S4') ->> 'falta_kg')::numeric = 7350, '1 · el turno con dos silos reparte 2.450 y 2.450; el otro, sus 4.900 al suyo');
select pg_temp.verificar((select bool_and((s ->> 'min_kg')::numeric = (s ->> 'saldo_kg')::numeric - (s ->> 'falta_kg')::numeric and (s ->> 'max_kg')::numeric <= (s ->> 'saldo_kg')::numeric) from jsonb_array_elements(:'c'::jsonb -> 'silos') s), '1 · cada silo tiene su propio saldo mínimo y máximo');
select pg_temp.verificar((pg_temp.con(public.his_ext_por_declarar(), 'turno_id', :'t') ->> 'silo_soya') = 'Q-S4' and (pg_temp.con(public.his_ext_por_declarar(), 'turno_id', :'t2') ->> 'silo_soya') = 'Q-S3, Q-S4', '1 · la lista por declarar nombra los silos de cada turno');
select pg_temp.verificar(public.turno_his_ext_ver(:'t') ->> 'silos_soya' = 'Q-S4', '1 · y la ficha del turno también');
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0', '1 · consultar la conciliación no mueve nada');
-- Un rato sin silo confirmado no se carga a ninguno.
update public.turno_silos_soya set anulado_en = now(), motivo_anulacion = 'Prueba 640' where turno_id = :'t2' and silo_id = :'s4';
set role authenticated;
select public.his_ext_conciliacion() as c \gset
select pg_temp.verificar((:'c'::jsonb ->> 'sin_silo_kg')::numeric = 2450 and (pg_temp.con(:'c'::jsonb -> 'silos', 'silo', 'Q-S4') ->> 'falta_kg')::numeric = 4900, '1 · el rato sin silo confirmado figura aparte: 2.450 kg sin silo');
reset role;
rollback to savepoint uno;

-- ═════ 5 · Un solo saldo de HIS-EXT ═════
savepoint cuatro;
select pg_temp.origen(:'t', :'s4') \gset
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.origen(:'t2', :'s4') \gset
set role authenticated;
select public.his_ext_conciliacion() as c \gset
select pg_temp.verificar((:'c'::jsonb ->> 'piden_kg')::numeric = 9800 and (:'c'::jsonb ->> 'his_max_kg')::numeric = 4900 and (:'c'::jsonb -> 'his' ->> 'saldo_kg')::numeric = 4900, '5 · dos turnos piden 9.800 kg de un saldo que es de 4.900: se cuenta una sola vez');
select pg_temp.verificar((:'c'::jsonb -> 'proyeccion' ->> 'his_min')::numeric = 0 and (select sum((l ->> 'saldo_kg')::numeric) from jsonb_array_elements(:'c'::jsonb -> 'fondo') l) = 4900, '5 · el fondo compartido lista sus lotes y nunca queda bajo cero');
select (:'c'::jsonb -> 'proyeccion' ->> 'suma')::numeric as suma \gset
select public.registrar_his_ext_turno(:'t', gen_random_uuid(), 3000, 'pesado', 'Balanza de planta', true) \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.registrar_his_ext_turno(%L, gen_random_uuid(), 3000, %L, %L, true)', :'t2', 'pesado', 'Balanza de planta')) like 'Quedan 1.900,0 kg%', '5 · el segundo turno no declara más de lo que quedó');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_declaracion_previa(%L, %L)', :'t2', '{"metodo":"pesado","kg":3000}')) like 'Quedan 1.900,0 kg%', '5 · ni en la vista previa');
select public.registrar_his_ext_turno(:'t2', gen_random_uuid(), 1900, 'pesado', 'Balanza de planta', true) \gset
select pg_temp.verificar(pg_temp.saldo('Q-H1') = 0 and public.his_ext_conciliacion() ->> 'total_kg' = '0' and pg_temp.saldo('Q-H1') + pg_temp.saldo('Q-S4') = :suma, '5 · al terminar, HIS-EXT y soya suman lo que decía la proyección');
reset role;
rollback to savepoint cuatro;

-- ═════ 3 y 4 · HIS-EXT al entregar ═════
savepoint tres;
select pg_temp.turno(4, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as a \gset
update public.horas_efectivas_turno set horas = 3.5 where turno_id = :'a';
set role authenticated;
select pg_temp.ingredientes(:'a', :'g1', :'g2', :'g3') \gset
select pg_temp.verificar(not (pg_temp.item(:'a', 'his_ext_entrega') ->> 'ok')::boolean and not (pg_temp.item(:'a', 'his_ext_entrega') ->> 'bloquea')::boolean, '3 · apagado: avisa que falta declarar y deja cerrar');
reset role;
select pg_temp.rige('his_ext_al_entregar', true, now()) \gset
set role authenticated;
select pg_temp.verificar(not (pg_temp.item(:'a', 'his_ext_entrega') ->> 'bloquea')::boolean, '3 · recién encendido no alcanza a un turno que ya estaba abierto');
reset role;
select pg_temp.rige('his_ext_al_entregar', true, now() - interval '5 hours') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.cerrar_turno(%L, %L, %L, null, %L)', :'a', :'jefe', '6130', '[]')) like 'No se puede cerrar todavía: %Falta declarar el HIS-EXT%', '3 · encendido: no se entrega sin declarar');
\set ex '00000000-0000-4000-8000-000000006401'
select to_char((now() + interval '10 hours') at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI') as plazo, to_char((now() + interval '90 hours') at time zone 'America/La_Paz', 'YYYY-MM-DD"T"HH24:MI') as lejos \gset
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_excepcion_entrega(%L, %L, %L)', :'a', :'ex', jsonb_build_object('responsable', 'Jefe 613', 'autoriza', 'Producción', 'causa', 'no sé', 'plazo', :'plazo'))) like 'Escriba por qué no se conoce%', '4 · la excepción pide una causa de verdad');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_excepcion_entrega(%L, %L, %L)', :'a', :'ex', jsonb_build_object('responsable', 'Jefe 613', 'autoriza', 'Producción', 'causa', 'La balanza no tiene energía desde las 15:00', 'plazo', :'lejos'))) like 'Escriba hasta cuándo%', '4 · y un plazo de 72 horas como máximo');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_excepcion_entrega(%L, %L, %L)', :'a', :'ex', jsonb_build_object('responsable', 'Jefe 613', 'autoriza', '', 'causa', 'La balanza no tiene energía desde las 15:00', 'plazo', :'plazo'))) like 'Escriba quién autoriza%', '4 · y quién la autoriza');
select public.guardar_avance_revision(:'a', gen_random_uuid(), '{"clave":"his_ext","estado":"sin_respaldo","nota":"Se buscó la boleta y no está"}') \gset
select pg_temp.verificar(not (pg_temp.item(:'a', 'his_ext_entrega') ->> 'ok')::boolean, '4 · marcar «sin respaldo» sin responsable ni plazo no alcanza para entregar');
select public.his_ext_excepcion_entrega(:'a', :'ex', jsonb_build_object('responsable', 'Jefe 613', 'autoriza', 'Producción', 'causa', 'La balanza no tiene energía desde las 15:00', 'plazo', :'plazo')) \gset
select pg_temp.verificar(public.his_ext_excepcion_entrega(:'a', :'ex', '{}') ->> 'estado' = 'repetido', '4 · el doble envío no la duplica');
select pg_temp.verificar(public.cerrar_turno(:'a', :'jefe', '6130', null, '[]') ->> 'estado' = 'ok', '4 · con la excepción documentada el turno se entrega');
reset role;
select pg_temp.verificar((pg_temp.con(pg_temp.rojas(:'a'), 'clave', 'his_ext_por_declarar') ->> 'bloquea')::boolean, '4 · pero la aprobación sigue bloqueada');
select pg_temp.usar(:'pro') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.aprobar_turno(%L, %L)', :'a', 'Motivo de prueba')) like '%HIS-EXT sin respaldo%', '4 · ni con motivo');
select pg_temp.usar(:'tab') \gset
select pg_temp.verificar(pg_temp.con(public.his_ext_por_declarar(), 'turno_id', :'a') -> 'excepcion' ->> 'responsable' = 'Jefe 613', '4 · la lista por declarar muestra quién responde y hasta cuándo');
select public.confirmar_his_ext_turno(:'a', 'Big bags contados, sin movimiento') \gset
reset role;
select pg_temp.verificar(pg_temp.con(pg_temp.rojas(:'a'), 'clave', 'his_ext_por_declarar') is null, '4 · al declarar se levanta el bloqueo');
rollback to savepoint tres;

-- ═════ 9 · Horas posibles, sin restar dos veces ═════
savepoint cinco;
-- El turno dura 8 h. A: parada propia de 1 h (de la hora 1 a la 2) y una de la línea de 1 h que se cruza media hora (1,5 a 2,5): son 90 min, no 120.
select pg_temp.parada(:'t', :'eqa', 1, 2), pg_temp.parada(:'t', null, 1.5, 2.5) \gset
select pg_temp.verificar((pg_temp.max(:'t', 'Extrusora A613') ->> 'paradas_min')::numeric = 90 and (pg_temp.max(:'t', 'Extrusora A613') ->> 'maximo_h')::numeric = 6.5, '9 · dos paradas que se cruzan cuentan una vez: 90 min, hasta 6,5 h');
select pg_temp.verificar((pg_temp.max(:'t', 'Extrusora B613') ->> 'paradas_min')::numeric = 60 and (pg_temp.max(:'t', 'Extrusora B613') ->> 'maximo_h')::numeric = 7, '9 · la otra extrusora solo descuenta la parada de la línea');
select pg_temp.verificar((select (x ->> 'paradas_min')::numeric = 90 from jsonb_array_elements(public.horas_equipos_turno(:'t') -> 'equipos') x where x ->> 'nombre' = 'Extrusora A613'), '9 · el resto del sistema usa la misma cuenta');
select pg_temp.verificar((select (public.calcular_estimado_turno(:'t') ->> 'total_kg')::numeric) = 9350, '9 · las horas anotadas ya son en marcha: la producción no se descuenta otra vez');
select pg_temp.verificar((pg_temp.max(:'t', 'Extrusora A613') ->> 'exceso_h')::numeric = 0 and (pg_temp.max(:'t', 'Extrusora A613') ->> 'sin_explicar_h')::numeric = 1, '9 · 5,5 h caben, y queda 1 h sin explicar');
update public.horas_efectivas_turno set horas = 7.5 where turno_id = :'t';
select pg_temp.verificar((pg_temp.max(:'t', 'Extrusora A613') ->> 'exceso_h')::numeric = 1 and (pg_temp.max(:'t', 'Extrusora A613') ->> 'exceso_kg')::numeric = 850 and (pg_temp.max(:'t', 'Extrusora B613') ->> 'exceso_h')::numeric = 0.5, '9 · cada extrusora con su propio exceso: 1 h (850 kg) y 0,5 h');
select pg_temp.verificar(pg_temp.con(pg_temp.rojas(:'t'), 'clave', 'horas_sobre_maximo') is null, '9 · apagado no suma alertas a la aprobación');
set role authenticated;
select pg_temp.verificar(pg_temp.item(:'t', 'horas_maximas') ->> 'detalle' like 'Extrusora A613: 7,5 h anotadas y caben 6,5 h (8 h menos 90 min de paradas)%' and not (pg_temp.item(:'t', 'horas_maximas') ->> 'bloquea')::boolean, '9 · y al entregar avisa con la cuenta a la vista');
reset role;
select pg_temp.rige('horas_sobre_maximo', true, now()) \gset
select pg_temp.verificar(pg_temp.con(pg_temp.rojas(:'t'), 'clave', 'horas_sobre_maximo') is null, '9 · encendido no alcanza a los turnos anteriores');
select pg_temp.rige('horas_sobre_maximo', true, now() - interval '9 hours') \gset
select pg_temp.verificar((pg_temp.con(pg_temp.rojas(:'t'), 'clave', 'horas_sobre_maximo') ->> 'bloquea')::boolean, '9 · y rige para los que se abren después: no se aprueba');
update public.horas_efectivas_turno set horas = 6.55 where turno_id = :'t';
select pg_temp.verificar(pg_temp.con(pg_temp.rojas(:'t'), 'clave', 'horas_sobre_maximo') is null, '9 · hasta 5 minutos de diferencia se aceptan');
-- Con arranque y parada, el tiempo posible es ese tramo.
update public.horas_efectivas_turno h set arranque = x.abierto_en + interval '2 hours', parada = x.abierto_en + interval '6 hours', horas = 3.5 from public.turnos_planta x where x.id = h.turno_id and h.turno_id = :'t';
select pg_temp.verificar((pg_temp.max(:'t', 'Extrusora A613') ->> 'maximo_h')::numeric = 3.5 and (pg_temp.max(:'t', 'Extrusora A613') ->> 'paradas_min')::numeric = 30, '9 · solo cuentan las paradas dentro de su arranque y su parada');
select pg_temp.corregible(:'t') \gset
set role authenticated;
select public.fijar_horas_efectivas_turno(:'t', jsonb_build_array(jsonb_build_object('equipo_id', :'eqa', 'arranque', to_char((select abierto_en from public.turnos_planta where id = :'t') at time zone 'America/La_Paz', 'HH24:MI'), 'parada', to_char(((select abierto_en from public.turnos_planta where id = :'t') + interval '4 hours') at time zone 'America/La_Paz', 'HH24:MI')))) \gset
reset role;
select pg_temp.verificar((select horas from public.horas_efectivas_turno where turno_id = :'t' and equipo_id = :'eqa') between 2.48 and 2.52, '9 · las horas que propone el sistema tampoco restan dos veces: 4 h menos 90 min');
rollback to savepoint cinco;

-- ═════ 8 · Vista previa de una corrección ═════
savepoint ocho;
select pg_temp.origen(:'t', :'s4') \gset
select id as lh, codigo as cod from public.lotes_producidos where silo_id = :'e1' and clase = 'terminado' \gset
select pg_temp.foto() as f0, pg_temp.harina(:'t') as h0 \gset
select jsonb_build_object('horas', jsonb_build_array(jsonb_build_object('equipo_id', :'eqa', 'horas', '4,5'))) as d \gset
set role authenticated;
select public.turno_correccion_previa(:'t', :'d') as p \gset
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0' and pg_temp.harina(:'t') = :'h0' and (select correccion_hasta is null from public.turnos_planta where id = :'t'), '8 · calcular no deja movimientos ni devuelve el turno');
select pg_temp.verificar((:'p'::jsonb ->> 'devolver')::boolean, '8 · avisa que para registrarlo hay que devolver el turno');
select pg_temp.verificar((:'p'::jsonb -> 'antes' ->> 'produccion_kg')::numeric - (:'p'::jsonb -> 'despues' ->> 'produccion_kg')::numeric = 850, '8 · una hora menos son 850 kg menos de harina');
select pg_temp.verificar((pg_temp.con(:'p'::jsonb -> 'antes' -> 'consumos', 'silo', 'Q-S4') ->> 'turno_kg')::numeric - (pg_temp.con(:'p'::jsonb -> 'despues' -> 'consumos', 'silo', 'Q-S4') ->> 'turno_kg')::numeric = 876.3
                     and (pg_temp.con(:'p'::jsonb -> 'despues' -> 'consumos', 'silo', 'Q-S4') ->> 'saldo_kg')::numeric - (pg_temp.con(:'p'::jsonb -> 'antes' -> 'consumos', 'silo', 'Q-S4') ->> 'saldo_kg')::numeric = 876.3, '8 · y 876,3 kg de soya vuelven a su silo');
select pg_temp.verificar(:'p'::jsonb -> 'antes' -> 'harina' -> 0 ->> 'lote' = :'p'::jsonb -> 'despues' -> 'harina' -> 0 ->> 'lote' and :'p'::jsonb -> 'antes' -> 'harina' -> 0 ->> 'silo' = :'p'::jsonb -> 'despues' -> 'harina' -> 0 ->> 'silo', '8 · la harina baja en el mismo lote y el mismo silo');
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_correccion_aplicar(%L, %L, %L)', :'t', :'d', :'p'::jsonb ->> 'huella')) like 'El turno no está en corrección%', '8 · no se registra sin devolver el turno');
reset role;
select pg_temp.corregible(:'t') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_correccion_aplicar(%L, %L, %L)', :'t', :'d', 'otra')) like '%no se registró nada%' and pg_temp.saldo('Q-S4') = (pg_temp.con(:'p'::jsonb -> 'antes' -> 'consumos', 'silo', 'Q-S4') ->> 'saldo_kg')::numeric, '8 · si algo cambió, no registra nada');
select public.turno_correccion_aplicar(:'t', :'d', :'p'::jsonb ->> 'huella') as r \gset
select pg_temp.verificar(:'r'::jsonb -> 'despues' = :'p'::jsonb -> 'despues' and pg_temp.saldo('Q-S4') = (pg_temp.con(:'p'::jsonb -> 'despues' -> 'consumos', 'silo', 'Q-S4') ->> 'saldo_kg')::numeric, '8 · lo registrado es exactamente lo que se vio');
-- HIS-EXT y horas juntas.
select public.turno_correccion_previa(:'t', '{"his_ext":{"metodo":"pesado","kg":1000,"fundamento":"Balanza de planta","es_total":true}}') as p \gset
select pg_temp.verificar((pg_temp.con(:'p'::jsonb -> 'despues' -> 'consumos', 'silo', 'Q-H1') ->> 'turno_kg')::numeric = 1000 and :'p'::jsonb -> 'antes' -> 'harina' = :'p'::jsonb -> 'despues' -> 'harina', '8 · declarar HIS-EXT mueve materia prima y no toca la harina');
select pg_temp.verificar(public.turno_correccion_previa(:'t', jsonb_build_object('horas', jsonb_build_array(jsonb_build_object('equipo_id', :'eqa', 'horas', '30')))) ->> 'estado' = 'no_se_puede', '8 · un dato imposible se explica y no se calcula');
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_correccion_previa(%L, %L)', :'a', '{}')) <> '', '8 · un turno que no existe se rechaza') from (select gen_random_uuid() as a) z \gset
reset role;
-- Ya se envasó casi todo el lote y una parte salió: bajar más de lo que queda a granel no se puede.
insert into public.movimientos_lote (lote_id, tipo, kg, motivo_tipo, motivo) select :'lh', 'ajuste', -(saldo_kg - 100), 'otro', 'Prueba: salió del silo' from public.lotes_producidos where id = :'lh';
select pg_temp.foto() as f1 \gset
set role authenticated;
select public.turno_correccion_previa(:'t', jsonb_build_object('horas', jsonb_build_array(jsonb_build_object('equipo_id', :'eqa', 'horas', '2')))) as p \gset
reset role;
select pg_temp.verificar(:'p'::jsonb ->> 'estado' = 'no_se_puede' and :'p'::jsonb ->> 'motivo' like '%ya envasó parte%' and pg_temp.foto() = :'f1', '8 · con la harina ya envasada lo dice antes de tocar nada');
rollback to savepoint ocho;
-- Con un conteo físico abierto, la planta no ve saldos por estas pantallas.
insert into public.conteos_corte (corte, creado_por) values (now(), :'adm');
set role authenticated;
select pg_temp.verificar(public.turno_correccion_previa(:'t', :'d') ->> 'motivo' like 'Hay un conteo físico abierto%' and position('saldo_kg' in (public.turno_his_ext_ver(:'t') -> 'fondo')::text) = 0, '8 · con un conteo abierto no se muestran saldos a quien cuenta');
reset role;
rollback to savepoint ocho;

-- ═════ 13 y 18 · Dictamen, incidencias y constancia ═════
savepoint nueve;
select pg_temp.origen(:'t', :'s4') \gset
set role authenticated;
select public.his_ext_conciliacion() as c \gset
select pg_temp.verificar(pg_temp.con(:'c'::jsonb -> 'fondo', 'lote', 'QP-613-1') ->> 'dictamen' = 'automatica' and pg_temp.con(:'c'::jsonb -> 'fondo', 'lote', 'QP-613-1') ->> 'estado' = 'liberado', '13 · nació liberado y nadie lo revisó: liberación automática');
select public.his_ext_declaracion_previa(:'t', '{"metodo":"pesado","kg":1500,"fundamento":"Balanza de planta","es_total":true}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"pesado","kg":1500,"fundamento":"Balanza de planta","es_total":true}', :'p'::jsonb ->> 'huella') \gset
reset role;
select datos as k from public.turno_revision_avances where turno_id = :'t' and estado = 'declarado' \gset
select pg_temp.verificar(:'k'::jsonb -> 'antes' ->> 'silo_soya' = 'Q-S4' and (:'k'::jsonb -> 'antes' ->> 'soya_kg')::numeric - (:'k'::jsonb -> 'despues' ->> 'soya_kg')::numeric = 3400 and position('Q-S1' in :'k') = 0, '18 · la constancia guarda el silo del turno, no el fijo');
select pg_temp.verificar((pg_temp.con(:'k'::jsonb -> 'movidos', 'lote', 'QP-613-1') ->> 'kg')::numeric = -1500 and (pg_temp.con(:'k'::jsonb -> 'movidos', 'lote', 'QS4-A') ->> 'kg')::numeric = -3400 and pg_temp.con(:'k'::jsonb -> 'movidos', 'lote', 'QP-613-1') ->> 'dictamen' = 'automatica', '18 · y cada lote que se movió, con el dictamen que tenía');
select pg_temp.foto() as f0 \gset
set role authenticated;
select pg_temp.verificar(public.turno_his_ext_ver(:'t') -> 'usado' -> 0 ->> 'dictamen' = 'automatica', '13 · la ficha dice que se usó sin dictamen');
select pg_temp.verificar(pg_temp.error_de(format('select public.his_ext_incidencia_registrar(%L, gen_random_uuid(), %L)', :'t', '{"tipo":"sin_dictamen","nota":"Se usó antes de que Calidad lo revisara"}')) = 'Escriba el lote.', '13 · la incidencia pide el lote');
reset role;
update public.turnos_planta set estado = 'aprobado', aprobado_en = now() where id = :'t';
set role authenticated;
select public.his_ext_incidencia_registrar(:'t', gen_random_uuid(), '{"tipo":"sin_dictamen","lote":"qp-613-1","kg":1500,"nota":"Se usó antes de que Calidad lo revisara"}') \gset
select pg_temp.verificar(public.turno_his_ext_ver(:'t') -> 'incidencias' -> 0 -> 'datos' ->> 'estado_lote' = 'liberado' and public.turno_his_ext_ver(:'t') -> 'incidencias' -> 0 -> 'datos' ->> 'turno_estado' = 'aprobado', '13 · un turno aprobado admite una incidencia y guarda cómo estaba el lote');
reset role;
select pg_temp.verificar(pg_temp.foto() = :'f0', '13 · la incidencia no mueve kilos ni cambia el lote');
select id as lp from public.lotes_producidos where codigo = 'QP-613-1' \gset
insert into public.cambios_estado_lote (lote_id, estado_anterior, estado_nuevo, motivo, automatico, registrado_por, creado_en) values (:'lp', 'en_analisis', 'liberado', 'Dictamen de prueba', false, :'pro', now() + interval '1 minute');
set role authenticated;
select public.turno_his_ext_ver(:'t') as v \gset
select pg_temp.verificar(:'v'::jsonb -> 'usado' -> 0 ->> 'dictamen' = 'calidad' and (:'v'::jsonb -> 'usado' -> 0 ->> 'posterior')::boolean and jsonb_array_length(:'v'::jsonb -> 'incidencias') = 1, '13 · si Calidad decide después, se ve que fue posterior y la incidencia sigue ahí');
reset role;
rollback to savepoint nueve;

-- ═════ 1 · Abiertos, por declarar y por aprobar ═════
savepoint dieciocho;
select pg_temp.turno(2, 'abierto', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as a \gset
select pg_temp.turno(8, 'cerrado', :'lin', :'pl', :'jefe', :'tab', :'eqa', :'eqb') as l \gset
select public.confirmar_his_ext_turno(:'l', 'Big bags contados, sin movimiento') \gset
select pg_temp.usar(:'pro') \gset
set role authenticated;
select public.confiabilidad_planta() -> 'controles' as k \gset
create function pg_temp.casos(k jsonb, c text, l text) returns bigint language sql as $$ select count(*) from jsonb_array_elements(k) x, jsonb_array_elements(x -> 'detalle') d where x ->> 'clave' = c and d ->> 'referencia' like l || '%' $$;
select pg_temp.verificar(pg_temp.casos(:'k', 'consumo_sin_declarar', 'Harina 613') = 1 and pg_temp.casos(:'k', 'consumo_turno_abierto', 'Harina 613') = 1, '1 · el turno en curso no se cuenta como declaración atrasada');
select pg_temp.verificar(pg_temp.casos(:'k', 'turno_por_declarar', 'Harina 613') = 1 and pg_temp.casos(:'k', 'turno_pendiente', 'Harina 613') = 1, '1 · el que falta declarar y el que solo espera aprobación van por separado');
select pg_temp.verificar(jsonb_array_length(public.his_ext_conciliacion() -> 'abiertos') = 1 and jsonb_array_length(public.his_ext_conciliacion() -> 'turnos') = 1, '1 · la conciliación también los separa');
reset role;
rollback to savepoint dieciocho;

-- ═════ Permisos ═════
select pg_temp.verificar(not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'turno\_\_%' or p.proname like 'his\_ext\_\_%' or p.proname in ('control_rige', 'paradas_equipo_min', 'lotes__dictamen', 'conteo__a_ciegas')) and has_function_privilege('authenticated', p.oid, 'execute')), 'las piezas internas no se llaman desde fuera');
select pg_temp.verificar(not has_function_privilege('anon', 'public.turno_correccion_aplicar(uuid, jsonb, text)', 'execute') and not has_function_privilege('anon', 'public.his_ext_excepcion_entrega(uuid, uuid, jsonb)', 'execute'), 'sin acceso anónimo');
select pg_temp.usar(:'com') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.error_de(format('select public.turno_correccion_previa(%L, %L)', :'t', '{}')) like 'La vista previa la usan%' and pg_temp.error_de(format('select public.his_ext_incidencia_registrar(%L, gen_random_uuid(), %L)', :'t', '{}')) like 'Solo planta%' and pg_temp.error_de(format('select public.his_ext_excepcion_entrega(%L, gen_random_uuid(), %L)', :'t', '{}')) like 'Solo la tableta%', 'otro perfil no corrige, no anota ni exceptúa');
reset role;
rollback;
SQL
} | psql -v ON_ERROR_STOP=1 -q -X -d "$1"
