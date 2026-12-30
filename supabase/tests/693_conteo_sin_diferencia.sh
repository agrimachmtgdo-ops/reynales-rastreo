#!/usr/bin/env bash
# Un conteo confirmado sin diferencia ni ajuste también detecta lo que se guarda después y ocurrió antes de contar: una conciliación pendiente,
# sin duplicar movimientos. Materia prima, harina con turno abierto, silo vaciado, corte quincenal, conteo físico y reconteo; y dos sesiones a la vez.
# Datos inventados, en copias que se eliminan al terminar. Uso: bash supabase/tests/693_conteo_sin_diferencia.sh BASE
set -euo pipefail
MODELO="$1_693m"; COPIA="$1_693"; D=$(mktemp -d); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "drop database if exists \"$MODELO\"" -c "create database \"$MODELO\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\"" -c "drop database if exists \"$MODELO\"" 2>/dev/null' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 6 "$D"/s* 2>/dev/null; exit 1; }
base() { sed '/^-- ═════ 1 · /,$d' "$T/674_conteo_y_registros_tardios.sql"; }
{ base; cat <<'SQL'
create function pg_temp.igual(p_silo uuid, p_kg numeric, p_en timestamptz, p_por uuid, p_sis numeric default null, p_anotar boolean default false, p_medido timestamptz default null) returns uuid language sql as $$
  insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_por, contado_en, solo_anotar, medido_en)
  values (public.lunes_de((now() at time zone 'America/La_Paz')::date), p_silo, coalesce(p_sis, p_kg), p_kg, round((p_kg - coalesce(p_sis, p_kg)) / nullif(coalesce(p_sis, p_kg), 0) * 100, 2), 'ok', p_por, p_en, p_anotar, p_medido) returning id $$;
create function pg_temp.copias(p_silo uuid) returns bigint language sql as $$ select count(*) from public.conteos_ajustados where silo_id = p_silo and anulado_en is null $$;
create function pg_temp.movs(p_silo uuid) returns bigint language sql as $$ select count(*) from public.movimientos_lote m join public.lotes_producidos l on l.id = m.lote_id where l.silo_id = p_silo $$;
savepoint limpio;

-- ═════ 1 · Conteo semanal que coincidió ═════
select pg_temp.igual(:'s1', 100000, now() - interval '1 hour', :'pla') as c1 \gset
select to_jsonb(c) as original from public.conteos_silo c where id = :'c1' \gset
select pg_temp.movs(:'s1') as antes \gset
select pg_temp.confirmar();
select pg_temp.verificar((select count(*) = 1 and bool_and(ajuste_kg = 0 and corte = now() - interval '1 hour' and aprobado_por = :'pla') from public.conteos_ajustados where silo_id = :'s1') and pg_temp.movs(:'s1') = :antes, '1 · el conteo sin diferencia guarda su hora de corte y no mueve nada');
select pg_temp.como(:'pro');
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.pend(:'s1') -> 0 as p \gset
select pg_temp.verificar(public.saldo_silo(:'s1') = 100000 and pg_temp.cuadra(:'s1') and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and (:'p'::jsonb ->> 'al_corte_kg')::numeric = -10000 and (:'p'::jsonb ->> 'provisional_kg')::numeric = 10000 and :'p'::jsonb ->> 'supera_ajuste' = 'true', '1 · el consumo tardío abre una conciliación pendiente y el saldo sigue siendo el contado');
select pg_temp.verificar(pg_temp.movs(:'s1') = :antes + 2 and (select count(*) = 1 and sum(kg) = -10000 from public.movimientos_lote where tipo = 'consumo' and lote_id = :'l1') and (select to_jsonb(c) = :'original'::jsonb from public.conteos_silo c where id = :'c1'), '1 · un consumo y un contramovimiento, ninguno repetido; el conteo no se edita');
select public.conteo_tardio__asentar(id), public.conteo_tardio__confirmar_semanal(:'c1') from public.conteos_ajustados where silo_id = :'s1' \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.movs(:'s1') = :antes + 2 and pg_temp.copias(:'s1') = 1, '1 · repetir el cálculo no agrega nada');
select pg_temp.consumo(:'t', :'s1', :'l1', 2000, now() - interval '10 minutes') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 98000 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 10000, '1 · lo ocurrido después de contar se descuenta entero');
select :'p'::jsonb ->> 'id' as h \gset
savepoint pendiente;
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''compensar'', ''Se revisó la planilla'')', :'h')) like '%persona distinta%', '1 · no la resuelve quien guardó el registro');
update public.usuarios set perfiles = '{gerencia}' where id = :'pla'; select pg_temp.como(:'pla');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''compensar'', ''Se revisó la planilla'')', :'h')) like '%la resuelve otra persona%', '1 · ni quien hizo el conteo');
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''compensar'')', :'h')) like '%escriba el motivo%', '1 · sin ajuste que la respalde, siempre pide motivo');
select public.conciliacion_conteo_resolver(:'h', 'no_incluido', 'El camión de la tolva no había descargado') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 88000 and pg_temp.cuadra(:'s1'), '1 · si el conteo no lo incluía, se descuenta una sola vez');
rollback to pendiente;
-- Otro conteo que coincide con el saldo provisional: la conciliación sigue pendiente, pero ya no se puede descontar encima.
update public.conteos_silo set kg_sistema = 98000, kg_contado = 98000, contado_en = now() + interval '1 second' where id = :'c1';
select pg_temp.confirmar();
select pg_temp.como(:'ger');
select pg_temp.verificar(pg_temp.copias(:'s1') = 2 and jsonb_array_length(pg_temp.pend(:'s1')) = 1, '1 · volver a contar guarda otra copia y no da por revisado lo pendiente');
update public.conteos_ajustados set creado_en = now() + interval '1 second' where corte > now();
select pg_temp.verificar(pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''no_incluido'', ''El camión no había descargado'')', :'h')) like 'Un conteo posterior coincidió%' and pg_temp.error_de(format('select public.conciliacion_conteo_resolver(%L, ''compensar'', ''Se revisó la planilla'')', :'h')) = '', '1 · con un conteo posterior que coincidió solo cabe confirmarla');
rollback to limpio;

-- ═════ 2 · Tolerancia y «solo anotar» ═════
select pg_temp.igual(:'s1', 100300, now() - interval '1 hour', :'pla', 100000) \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'s1') = 1, '2 · dentro de la tolerancia también queda confirmado');
rollback to limpio;
select pg_temp.igual(:'s1', 90000, now() - interval '1 hour', :'pla', 100000, true) \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'s1') = 0, '2 · «solo anotar» con diferencia no confirma los libros');
rollback to limpio;

-- ═════ 3 · Harina: espera al turno abierto; después, lo tardío va a conciliación y no se recalcula ═════
set local session_replication_role = replica; update public.turnos_planta set estado = 'abierto', cerrado_en = null, jefe_cierre_id = null where id = :'t'; set local session_replication_role = origin;
select pg_temp.igual(:'e1', 20000, now() - interval '4 hours', :'pla', p_medido => now() - interval '4 hours') as ch \gset
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'e1') = 0, '3 · con el turno que llenaba el silo abierto, el conteo todavía no está confirmado');
rollback to limpio;
select pg_temp.igual(:'e1', 20000, now() - interval '4 hours', :'pla', p_medido => now() - interval '4 hours') as ch \gset
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(pg_temp.copias(:'e1') = 1 and public.saldo_silo(:'e1') = 24000 and jsonb_array_length(pg_temp.pend(:'e1')) = 1 and (pg_temp.pend(:'e1') -> 0 ->> 'provisional_kg')::numeric = -6000 and (select estado = 'ok' and kg_sistema = 20000 from public.conteos_silo where id = :'ch') and pg_temp.cuadra(:'e1'), '3 · los 6.000 kg que el turno llenó antes de medir se concilian y los 4.000 de después entran; el conteo no pide además un ajuste');
rollback to limpio;

-- ═════ 4 · Silo vaciado con saldo cero ═════
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo, creado_en) values (:'g1', 'ajuste', 'merma', -20000, 'Dejar el silo vacío', now() - interval '1 day');
insert into public.cierres_lote_silo (silo_id, hasta, recibido_kg, salida_kg, otros_kg, ajustes_kg, saldo_sistema_kg, motivo) values (:'e1', now() - interval '4 hours', 20000, 20000, 0, 0, 0, 'Silo vacío y limpio') returning id as k \gset
select pg_temp.confirmar();
select pg_temp.como(:'pla');
select public.asentar_estimado_turno(:'t') \g /dev/null
select pg_temp.confirmar();
select pg_temp.como(:'pro');
select pg_temp.verificar(public.saldo_silo(:'e1') = 4000 and (pg_temp.pend(:'e1') -> 0 ->> 'provisional_kg')::numeric = -6000 and pg_temp.pend(:'e1') -> 0 ->> 'tipo_conteo' = 'cierre', '4 · lo producido antes de vaciar el silo no reaparece en un silo que estaba vacío');
rollback to limpio;

-- ═════ 5 · Corte quincenal aprobado sin ajuste ═════
insert into public.cortes_quincena (linea_id, desde, hasta, inicio, horas_extrusora, base_kg, estimado_kg, envasado_kg, silos_inicio_kg, silos_fin_kg, real_kg, factor_actual, silos, medido_en)
  values (:'lin', '2026-01-01', '2026-01-15', now() - interval '15 days', 1, 1, 1, 0, 0, 1, 1, 1, jsonb_build_array(jsonb_build_object('silo_id', :'s1', 'sistema_kg', 100000, 'medido_kg', 100000, 'ajusta', false, 'diferencia_kg', 0), jsonb_build_object('silo_id', :'e1', 'sistema_kg', 20000, 'medido_kg', 25000, 'ajusta', true, 'diferencia_kg', 5000)), now() - interval '1 hour') returning id as q \gset
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '2 hours') \g /dev/null
select pg_temp.confirmar();
update public.cortes_quincena set estado = 'aprobado', aprobado_en = now(), aprobado_por = :'pro' where id = :'q';
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'s1') = 1 and pg_temp.copias(:'e1') = 0 and public.saldo_silo(:'s1') = 100000 and jsonb_array_length(pg_temp.pend(:'s1')) = 1, '5 · al aprobar el corte se concilia lo que se guardó entre la medida y la aprobación; el silo con ajuste sigue su camino');
rollback to limpio;

-- ═════ 6 · Conteo físico general y reconteo ═════
insert into public.conteos_corte (corte) values (now() - interval '2 hours') returning id as f \gset
insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, contado_kg, metodo, teorico_kg, responsable) values (:'f', 'materia_prima', :'s1', 100000, 'visual', 100000, 'Persona que cuenta'), (:'f', 'granel', :'e1', 15000, 'visual', 20000, 'Persona que cuenta');
select pg_temp.consumo(:'t', :'s1', :'l1', 10000, now() - interval '3 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'s1') = 0 and public.saldo_silo(:'s1') = 90000, '6 · con el conteo abierto todavía no hay nada confirmado');
select public.conteo_corte_terminar(:'f');
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 100000 and jsonb_array_length(pg_temp.pend(:'s1')) = 1 and pg_temp.copias(:'e1') = 0, '6 · al cerrarlo, la ubicación que coincidió concilia lo guardado después del corte; la que tuvo diferencia no se da por buena');
select pg_temp.consumo(:'t', :'s1', :'l2', 1000, now() - interval '4 hours') \g /dev/null
select pg_temp.confirmar();
select pg_temp.verificar(public.saldo_silo(:'s1') = 100000 and (pg_temp.pend(:'s1') -> 0 ->> 'provisional_kg')::numeric = 11000, '6 · y lo que llega más tarde también');
insert into public.conteos_corte_partidas (corte_id, categoria, silo_id, contado_kg, metodo, teorico_kg, responsable, es_reconteo, contado_en) values (:'f', 'granel', :'e1', 20000, 'visual', 20000, 'Otra persona', true, now() - interval '1 hour');
select pg_temp.confirmar();
select pg_temp.verificar(pg_temp.copias(:'e1') = 1, '6 · el reconteo que coincide confirma la ubicación');
rollback;
SQL
} | psql -X -q -v ON_ERROR_STOP=1 -d "$MODELO" > "$D/s0" 2>&1 || { grep -m3 'ERROR' "$D/s0"; echo "FALLÓ: casos de una sesión"; exit 1; }
grep -o 'ok - .*' "$D/s0"

# Dos sesiones: el registro y el conteo se guardan a la vez. No importa cuál entra primero: el tardío nunca queda sin detectar ni se cuenta dos veces.
{ base; cat <<'SQL'
update public.jefes_turno set pin_hash = extensions.crypt('2693', extensions.gen_salt('bf')) where id = :'jefe';
select 'IDS', :'pro', :'pla', :'s1', :'l1', :'t', :'jefe';
commit;
SQL
} | psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$MODELO" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ PRO PLA S1 L1 T1 JEFE < "$D/ids"
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
nueva() { psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$MODELO\"" 2>/dev/null; }
sesion() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
tardio="with e as (insert into public.eventos_turno (turno_id, uid, tipo, clase, kg, silo_id, ocurrido_en) values ('$T1', gen_random_uuid(), 'consumo', 'materia_prima', 10000, '$S1', now() - interval '3 hours') returning id) insert into public.movimientos_lote (lote_id, tipo, kg, evento_turno_id) select '$L1', 'consumo', -10000, id from e"
contar() { echo "select public.registrar_conteo_silo('$S1', jsonb_build_object('kg', $1, 'jefe_id', '$JEFE', 'pin', '2693'))"; }
como_quedo() { "${Q[@]}" -c "select public.saldo_silo('$S1')::int || '/' || (select string_agg(estado || ' ' || kg_sistema::int, ',') from public.conteos_silo where silo_id = '$S1') || '/' || (select count(*) from public.conciliaciones_conteo where estado = 'pendiente')"; }
nueva; sesion 1 "$PRO" "$tardio" 1.5 & sleep 0.5; sesion 2 "$PLA" "$(contar 90000)" 0 & wait
[ "$(como_quedo)" = "90000/ok 90000/0" ] || fallo "primero el registro: el conteo debía esperarlo y verlo ($(como_quedo))"
echo "ok - si el registro se está guardando, el conteo espera y lo ve en los libros"
nueva; sesion 1 "$PLA" "$(contar 100000)" 1.5 & sleep 0.5; sesion 2 "$PRO" "$tardio" 0 & wait
[ "$(como_quedo)" = "100000/ok 100000/1" ] || fallo "primero el conteo: el registro debía quedar por conciliar ($(como_quedo))"
! grep -qi deadlock "$D"/s1 "$D"/s2 || fallo "las dos sesiones se esperaron entre sí"
echo "ok - si el conteo se está guardando, el registro espera y queda por conciliar"
