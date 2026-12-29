#!/usr/bin/env bash
# Conteo y registros tardíos con dos sesiones reales: aprobar el ajuste mientras se cierra el turno, en los dos órdenes, con soya y harina;
# dos tardíos a la vez y dos personas que resuelven a la vez. Además HIS-EXT y soya con silo confirmado. Datos inventados.
# Trabaja en copias de la base, que se eliminan al terminar. Uso: bash supabase/tests/675_conteo_tardio_simultaneo.sh BASE
set -euo pipefail
MODELO="$1_675m"; COPIA="$1_675"; D=$(mktemp -d); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "drop database if exists \"$MODELO\"" -c "create database \"$MODELO\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\"" -c "drop database if exists \"$MODELO\"" 2>/dev/null' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 6 "$D"/s* 2>/dev/null; exit 1; }
{ sed '/^-- ═════ 1 · /,$d' "$T/674_conteo_y_registros_tardios.sql"; cat <<'SQL'
-- El turno de 10 horas sin asentar; se contó hace 4: soya 100.000 en libros y 94.000 contados, harina 20.000 y 26.000.
select pg_temp.conteo(:'s1', 100000, 94000, now() - interval '4 hours', :'pla') as cs \gset
select pg_temp.conteo(:'e1', 20000, 26000, now() - interval '4 hours', :'pla', now() - interval '4 hours') as ch \gset
select pg_temp.turno(:'lin', :'tp', :'jefe', :'eq', '10 hours', '0 hours') as t2 \gset
select 'IDS', :'pro', :'rev', :'ger', :'pla', :'s1', :'e1', :'cs', :'ch', :'t', :'t2';
commit;
SQL
} | psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$MODELO" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ PRO REV GER PLA S1 E1 CS CH T1 T2 < "$D/ids"
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
nueva() { psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$MODELO\"" 2>/dev/null; }
sesion() { # salida, usuario, consulta, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
saldo() { "${Q[@]}" -c "select public.saldo_silo('$1')::int"; }
pend() { "${Q[@]}" -c "select count(*) || '/' || coalesce(sum((select sum(m.kg) from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id where c.conciliacion_id = h.id and c.papel <> 'tardio')), 0)::int from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id where h.estado = 'pendiente' and k.silo_id = '$1'"; }
cuadra() { [ "$("${Q[@]}" -c "select count(*) from public.lotes_producidos l where l.silo_id in ('$S1', '$E1') and (l.saldo_kg <> (select coalesce(sum(kg), 0) from public.movimientos_lote where lote_id = l.id) or l.saldo_kg < 0)")" = 0 ] || fallo "$1: un saldo no es la suma de sus movimientos"; ! grep -qi deadlock "$D"/s* || fallo "$1: las dos sesiones se esperaron entre sí"; }
cerrar() { echo "select public.asentar_estimado_turno('$1')"; }
soya="select public.aprobar_ajuste_silo('$CS', 'Faltante del conteo')"; harina="select public.aprobar_ajuste_silo('$CH', 'Sobrante del conteo')"

nueva; sesion 1 "$PLA" "$(cerrar "$T1")" 1.5 & sleep 0.5; sesion 2 "$PRO" "$soya" 0 & wait
grep -q "se guardaron -6.000,0 kg" "$D/s2" && [ "$(saldo "$S1") $(pend "$S1")" = "90000 0/0" ] || fallo "soya, el cierre primero: el ajuste debía esperar y pedir recontar ($(saldo "$S1") $(pend "$S1"))"
cuadra "soya, el cierre primero"; echo "ok - soya: si el turno se está cerrando, el ajuste espera, ve los 6.000 kg y pide recontar. Quedan 90.000"
nueva; sesion 1 "$PRO" "$soya" 1.5 & sleep 0.5; sesion 2 "$PLA" "$(cerrar "$T1")" 0 & wait
[ "$(saldo "$S1") $(pend "$S1")" = "90000 1/6000" ] || fallo "soya, el ajuste primero: debían quedar 90.000 y una conciliación de 6.000 ($(saldo "$S1") $(pend "$S1"))"
cuadra "soya, el ajuste primero"; echo "ok - soya: si el ajuste se está aprobando, el cierre espera y concilia 6.000 kg. Quedan los mismos 90.000"

nueva; sesion 1 "$PLA" "$(cerrar "$T1")" 1.5 & sleep 0.5; sesion 2 "$GER" "$harina" 0 & wait
[ "$(saldo "$E1") $(pend "$E1")" = "30000 0/0" ] || fallo "harina, el cierre primero: el conteo debía recalcularse ($(saldo "$E1") $(pend "$E1"))"
cuadra "harina, el cierre primero"; echo "ok - harina: si el turno se está cerrando, el conteo se recalcula y no ajusta. Quedan 30.000"
nueva; sesion 1 "$GER" "$harina" 1.5 & sleep 0.5; sesion 2 "$PLA" "$(cerrar "$T1")" 0 & wait
[ "$(saldo "$E1") $(pend "$E1")" = "30000 1/-6000" ] || fallo "harina, el ajuste primero: debían quedar 30.000 y una conciliación de -6.000 ($(saldo "$E1") $(pend "$E1"))"
cuadra "harina, el ajuste primero"; echo "ok - harina: si el ajuste se está aprobando, el cierre espera y concilia. Quedan los mismos 30.000"

# Los dos ajustes ya aprobados y dos turnos que se cierran a la vez: cada uno con su conciliación.
nueva; sesion 1 "$PRO" "$soya" 0; sesion 2 "$GER" "$harina" 0
sesion 1 "$PLA" "$(cerrar "$T1")" 1 & sleep 0.3; sesion 2 "$PLA" "$(cerrar "$T2")" 0 & wait
[ "$(saldo "$S1") $(pend "$S1") $(saldo "$E1") $(pend "$E1")" = "86000 2/12000 34000 2/-12000" ] || fallo "dos turnos a la vez: soya $(saldo "$S1") $(pend "$S1"), harina $(saldo "$E1") $(pend "$E1")"
cuadra "dos turnos a la vez"; echo "ok - dos turnos tardíos a la vez: dos conciliaciones, nada se repite ni se pierde"
# Dos personas la resuelven a la vez con decisiones opuestas: vale una sola.
H=$("${Q[@]}" -c "select h.id from public.conciliaciones_conteo h join public.conteos_ajustados k on k.id = h.conteo_ajustado_id where k.silo_id = '$S1' order by h.id limit 1")
sesion 1 "$REV" "select public.conciliacion_conteo_resolver('$H', 'no_incluido', 'La tolva no había descargado')" 1 & sleep 0.3; sesion 2 "$GER" "select public.conciliacion_conteo_resolver('$H', 'compensar')" 0 & wait
grep -q "ya fue resuelta" "$D/s2" && [ "$(saldo "$S1") $(pend "$S1")" = "80000 1/6000" ] || fallo "resolver a la vez: valía solo la primera decisión ($(saldo "$S1") $(pend "$S1"))"
cuadra "resolver a la vez"; echo "ok - dos personas la resuelven a la vez: vale la primera, una sola vez"

# HIS-EXT declarado después de contar y soya con silo confirmado, con el turno de la prueba 613 (8 horas). Se deshace.
{ sed '/^-- ═════ 1\. /,$d' "$T/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
create function pg_temp.confirmar() returns void language plpgsql as $$ begin set constraints all immediate; set constraints all deferred; end $$;
create function pg_temp.contar(p_silo uuid, p_kg numeric, p_en timestamptz) returns uuid language sql as $$
  insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, diferencia_pct, estado, contado_en) values (public.lunes_de((now() at time zone 'America/La_Paz')::date), p_silo, public.saldo_silo(p_silo), p_kg, -10, 'por_aprobar', p_en) returning id $$;
create function pg_temp.prov(p_silo uuid) returns numeric language sql as $$ select sum(m.kg) from public.conciliaciones_conteo_movs c join public.movimientos_lote m on m.id = c.movimiento_id join public.conteos_ajustados k on k.id = c.conteo_ajustado_id where k.silo_id = p_silo and c.papel = 'compensacion' $$;
-- Lo guardado hasta aquí es de hace tres días: está en el conteo.
update public.movimientos_lote set creado_en = now() - interval '3 days' where lote_id in (select id from public.lotes_producidos where codigo like 'Q_-613-_');
select pg_temp.confirmar();
select pg_temp.usar(:'adm') \gset
savepoint his;
select public.aprobar_ajuste_silo(pg_temp.contar(:'h1', 0, now()), 'Sin HIS-EXT en el patio') \g /dev/null
select pg_temp.confirmar();
select pg_temp.usar(:'tab') \gset
set role authenticated;
select public.his_ext_declaracion_previa(:'t', '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}') as p \gset
select public.declarar_his_ext_turno(:'t', gen_random_uuid(), '{"metodo":"big_bags","unidades":3,"peso_unidad_kg":900,"fundamento":"Tres big bags pesados al llenarse","es_total":true}', :'p'::jsonb ->> 'huella') as r \gset
reset role;
select pg_temp.confirmar();
select pg_temp.verificar(:'r'::jsonb ->> 'estado' = 'ok' and pg_temp.saldo('Q-H1') = 0 and pg_temp.prov(:'h1') = 2700, 'HIS-EXT: el turno declara 2.700 kg después de que el conteo dejó el silo en cero; se guarda y el silo sigue en cero');
rollback to his;
-- Otro turno de 8 horas, sin asentar, con su silo de soya confirmado; el conteo fue a la mitad y dejó el silo en cero.
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
insert into public.turno_origen_soya_autorizado (turno_id, activo, motivo) values (:'t2', true, 'Prueba 675');
insert into public.turno_silos_soya (turno_id, silo_id, desde, motivo) select :'t2', :'s1', (public.duracion_turno_interna(:'t2') ->> 'desde')::timestamptz, 'inicio';
select public.aprobar_ajuste_silo(pg_temp.contar(:'s1', 0, now() - interval '4 hours'), 'Silo barrido') \g /dev/null
select pg_temp.confirmar();
select pg_temp.usar(:'tab') \gset
select pg_temp.asentar(:'t2') \gset
select pg_temp.confirmar();
select (detalle -> 0 ->> 'faltante_kg')::numeric as falta from public.eventos_turno where turno_id = :'t2' and tipo = 'llenado' and anulado_en is null \gset
select pg_temp.verificar(pg_temp.soya(:'t2') > 1000 and abs(pg_temp.soya(:'t2') - :falta) <= 0.2 and pg_temp.saldo('Q-S1') + 0 = pg_temp.prov(:'s1') - pg_temp.soya(:'t2'), 'soya con silo confirmado: se registra la mitad consumida antes de contar (' || pg_temp.soya(:'t2') || ' kg) y la otra mitad queda como faltante');
select pg_temp.verificar(pg_temp.saldo('Q-S1') = 0, 'y el silo sigue en cero');
rollback;
SQL
} > "$D/his.sql"
psql -X -q -v ON_ERROR_STOP=1 -d "$MODELO" -f "$D/his.sql" > "$D/s3" 2>&1 || fallo "HIS-EXT o soya con silo confirmado"
sed -n 's/.*NOTICE:  \(ok - .*\)/\1/p' "$D/s3"
