#!/usr/bin/env bash
# Turnos entregados con firma: no se cancelan ni se borran por ninguna vía, y cada corrección guarda motivo, responsable, fecha y dato anterior.
# Datos inventados (bases de las pruebas 642 y 613); se deshace al final. Uso: bash supabase/tests/660_turnos_firmados.sh BASE
set -euo pipefail
AQUI="$(cd "$(dirname "$0")" && pwd)"; BASE="${1:?Falta la base}"
correr() { (cd "$AQUI" && psql -X -v ON_ERROR_STOP=1 -q -t -A -d "$BASE" 2>&1) | { grep -v 'NOTICE:  ok' || true; }; }

# ═════ A. Cancelar y borrar: con la entrega de operación, la continuidad y el cierre con PIN ═════
{ sed '/^-- ═════ 1\. /,$d' "$AQUI/642_cancelar_con_operacion.sql"; cat <<'SQL'
create function pg_temp.sql(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlerrm; end $$;
grant execute on all functions in schema pg_temp to authenticated, service_role;
savepoint a;
select pg_temp.verificar(pg_temp.impide(:'t') is null, 'A1 · abierto y sin firma, se cancela como antes');
-- Entrega firmada con el turno todavía abierto.
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_entregar(:'t', jsonb_build_object('uid', pg_temp.u(70), 'estado_linea', pg_temp.seis(), 'hora_entrega', pg_temp.hh(1)), :'j1', '6331') ->> 'id' as re \gset
reset role;
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''cancelado'' where id = %L', :'t')) like '%no se cancela%', 'A2 · entregado: escribir «cancelado» en la tabla se rechaza');
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t')) like '%no se elimina%', 'A2 · y borrarlo también');
select pg_temp.verificar(pg_temp.sql(format('delete from public.turno_relevos where id = %L', :'re')) like '%no se borra%' and pg_temp.sql(format('update public.turno_relevos set entrego_id = %L where id = %L', :'j2', :'re')) like '%no se cambia%', 'A2 · la entrega no se borra ni cambia de firma');
set role service_role;
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t')) <> 'ok' and pg_temp.sql(format('update public.turnos_planta set estado = ''cancelado'' where id = %L', :'t')) <> 'ok', 'A2 · tampoco con la clave de servicio');
reset role;
-- Reemplazada la entrega, el turno sigue siendo un turno entregado con firma.
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_entregar(:'t', jsonb_build_object('uid', pg_temp.u(72), 'estado_linea', pg_temp.seis(), 'hora_entrega', pg_temp.hh(1)), :'j1', '6331') ->> 'id' as re2 \gset
reset role;
select pg_temp.verificar((select count(*) = 2 and count(*) filter (where anulado_en is null) = 1 from public.turno_relevos where turno_id = :'t'), 'A3 · reemplazar la entrega sigue permitido y conserva la primera');
-- Continuidad: el turno siguiente quedó firmado por quien continuó.
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.turno(:'lin', :'pl2', :'j1', 0.9, 12, -1) as t2 \gset
select pg_temp.soy('planta') \gset
set role authenticated;
select public.op_relevo_continuar(:'re2', :'t2', :'j1', '6331', 'El jefe entrante avisó que no llega', pg_temp.hh(0.9)) \gset x_
reset role;
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''cancelado'' where id = %L', :'t2')) like '%no se cancela%' and pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t2')) like '%no se elimina%', 'A4 · el turno de la continuidad, igual');
select pg_temp.verificar(pg_temp.sql(format('update public.turno_relevos set continua_turno_id = null where id = %L', :'re2')) like '%no se cambia%', 'A4 · la continuidad firmada no se quita');
-- Cerrado con el PIN del jefe y sin registros.
rollback to a;
select pg_temp.cerrar(:'t', :'j1') \gset x_
select pg_temp.soy('produccion') \gset
set role authenticated;
select pg_temp.verificar(pg_temp.cancela(:'t') like 'El turno ya se entregó con la firma del jefe%se corrige%', 'A5 · cerrado con PIN, sin registros: no se cancela y dice qué hacer');
reset role;
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''abierto'' where id = %L', :'t')) like '%no vuelve a abrirse%' and pg_temp.sql(format('update public.turnos_planta set jefe_cierre_id = null where id = %L', :'t')) like '%firmas no se cambian%', 'A5 · ni se reabre ni pierde la firma');
rollback;
SQL
} | correr

# ═════ B. Correcciones: motivo, responsable, fecha y registro original ═════
{ sed '/^-- ═════ 1\. /,$d' "$AQUI/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
create function pg_temp.sql(q text) returns text language plpgsql as $$ begin execute q; return 'ok'; exception when others then return sqlerrm; end $$;
create function pg_temp.hist(t uuid, tab text) returns jsonb language sql security definer as $$ select to_jsonb(h) from public.turnos_historial h where turno_id = t and accion = 'correccion' and datos ->> 'tabla' = tab order by creado_en desc, id desc limit 1 $$;
create function pg_temp.n(t uuid) returns bigint language sql security definer as $$ select count(*) from public.turnos_historial where turno_id = t and accion = 'correccion' $$;
grant execute on all functions in schema pg_temp to authenticated;
update public.turnos_planta set cerrado_en = now() - interval '1 hour' where id = :'t';
update public.turnos_planta set cerrado_en = now() - interval '50 minutes' where id = :'t';
select pg_temp.verificar(pg_temp.hist(:'t', 'turnos_planta') -> 'datos' -> 'antes' ? 'cerrado_en', 'B0 · cambiar la hora de cierre directamente deja la anterior');
insert into public.trabajadores (nombre, linea_id) values ('Operador A660', :'lin') returning id as w1 \gset
insert into public.trabajadores (nombre, linea_id) values ('Operador B660', :'lin') returning id as w2 \gset
insert into public.etapas_planta (linea_id, nombre, orden) values (:'lin', 'Etapa 660', 1) returning id as et \gset
insert into public.en_proceso_turno (turno_id, etapa_id, momento, kg) values (:'t', :'et', 'cierre', 120);
insert into public.mermas_borrador_turno (turno_id, motivo_id, unidad, cantidad, registrado_en) values (:'t', :'polvo', 'bolsa', 5, now() - interval '1 hour');
update public.horas_efectivas_turno set registrado_en = now() - interval '1 hour', motivo_sin_reloj = 'No había reloj en la sala' where turno_id = :'t';

-- Personal: cerrado y fuera de corrección, solo con motivo.
select pg_temp.usar(:'pro') \gset
set role authenticated;
select jsonb_build_array(jsonb_build_object('trabajador', :'w1', 'rol', 'jefe'))::text as p1 \gset
select jsonb_build_array(jsonb_build_object('trabajador', :'w1', 'rol', 'jefe'), jsonb_build_object('trabajador', :'w2'))::text as p2 \gset
select pg_temp.verificar(pg_temp.sql(format('select public.fijar_personal_turno(%L, null, %L)', :'t', :'p1')) like '%escriba el motivo%', 'B1 · el personal de un turno firmado no cambia sin motivo');
select pg_temp.verificar(pg_temp.sql(format('select public.corregir_personal_turno(%L, null, %L, ''no'')', :'t', :'p1')) like '%por qué%', 'B1 · el motivo es obligatorio');
select public.corregir_personal_turno(:'t', null, :'p1', 'Se anota el personal que faltaba') \gset
select pg_temp.verificar(pg_temp.hist(:'t', 'turno_personal') is null, 'B1 · completar lo que estaba vacío no es una corrección');
select public.corregir_personal_turno(:'t', null, :'p2', 'Faltaba el segundo operador') \gset
select pg_temp.hist(:'t', 'turno_personal') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'motivo' = 'Faltaba el segundo operador' and :'h'::jsonb ->> 'usuario_id' = :'pro' and :'h'::jsonb ->> 'creado_en' is not null and jsonb_array_length(:'h'::jsonb -> 'datos' -> 'antes' -> 'personas') = 1 and jsonb_array_length(:'h'::jsonb -> 'datos' -> 'despues' -> 'personas') = 2 and :'h'::jsonb #>> '{datos,resumen}' like 'Personal: personas 1 → 2, horas-hombre %', 'B1 · guarda motivo, responsable, fecha y la lista anterior — ' || (:'h'::jsonb #>> '{datos,resumen}'));
select pg_temp.verificar(pg_temp.sql(format('select public.fijar_personal_turno(%L, null, %L)', :'t', :'p1')) like '%escriba el motivo%', 'B1 · el motivo vale para una sola corrección');
-- Devuelto al jefe: el motivo de la devolución acompaña cada cambio.
select public.devolver_turno(:'t', 'Revise la bolsa de polvo y el producto en proceso') \gset
select pg_temp.usar(:'tab') \gset
select pg_temp.n(:'t') as n0 \gset
select public.guardar_en_proceso(:'t', 'cierre', jsonb_build_array(jsonb_build_object('etapa_id', :'et', 'kg', 120))) \gset x_
select pg_temp.verificar(pg_temp.n(:'t') = :n0, 'B2 · guardar lo mismo no anota nada');
select public.guardar_en_proceso(:'t', 'cierre', jsonb_build_array(jsonb_build_object('etapa_id', :'et', 'kg', 95))) \gset x_
select pg_temp.hist(:'t', 'en_proceso_turno') as h \gset
select pg_temp.verificar(:'h'::jsonb ->> 'motivo' like 'Revise la bolsa%' and :'h'::jsonb ->> 'usuario_id' = :'tab' and :'h'::jsonb #>> '{datos,resumen}' = 'Producto en proceso: 120 kg → 95 kg', 'B2 · en proceso: ' || (:'h'::jsonb #>> '{datos,resumen}'));
reset role;
update public.mermas_borrador_turno set cantidad = 7 where turno_id = :'t';
select pg_temp.hist(:'t', 'mermas_borrador_turno') as h \gset
select pg_temp.verificar((:'h'::jsonb #>> '{datos,antes,cantidad}')::numeric = 5 and :'h'::jsonb #>> '{datos,resumen}' = 'Borrador de mermas de Polvo 613: cantidad 5 → 7', 'B3 · mermas: ' || (:'h'::jsonb #>> '{datos,resumen}'));
update public.horas_efectivas_turno set motivo_sin_reloj = 'El reloj se averió en el turno' where turno_id = :'t' and equipo_id = :'eqa';
select pg_temp.verificar(pg_temp.hist(:'t', 'horas_efectivas_turno') #>> '{datos,antes,motivo_sin_reloj}' = 'No había reloj en la sala', 'B3 · el reloj de cada equipo también');
-- Aprobado y reabierto: queda quién lo había aprobado.
set session_replication_role = replica;
update public.turnos_planta set correccion_hasta = null, devuelto_en = now() - interval '20 minutes', estado = 'aprobado', aprobado_en = now() - interval '5 minutes', aprobado_por = :'ger' where id = :'t';
set session_replication_role = origin;
select pg_temp.verificar(pg_temp.sql(format('update public.turnos_planta set estado = ''cancelado'' where id = %L', :'t')) like '%no se cancela%' and pg_temp.sql(format('delete from public.turnos_planta where id = %L', :'t')) like '%no se elimina%', 'B4 · aprobado: ni cancelar ni borrar');
select pg_temp.usar(:'adm') \gset
set role authenticated;
select public.reabrir_turno(:'t', 'Falta corregir una merma del turno') \gset
reset role;
select pg_temp.verificar(exists (select 1 from public.turnos_historial where turno_id = :'t' and accion = 'correccion' and datos #>> '{antes,aprobado_por}' = :'ger' and motivo = 'Falta corregir una merma del turno' and usuario_id = :'adm'), 'B4 · reabrir conserva la aprobación anterior, el motivo y quién reabrió');
-- La bitácora y los registros no se tocan.
reset role;
select pg_temp.verificar(pg_temp.sql(format('delete from public.turnos_historial where turno_id = %L', :'t')) like '%no se borra%' and pg_temp.sql(format('update public.turnos_historial set motivo = ''otro'' where turno_id = %L', :'t')) like '%no se cambia%', 'B5 · el historial no se borra ni se cambia');
select pg_temp.verificar(pg_temp.sql(format('delete from public.eventos_turno where turno_id = %L', :'t')) like '%no se borra%', 'B5 · los registros se anulan, no se borran');
rollback;
SQL
} | correr
echo "Turnos firmados: correcto"
