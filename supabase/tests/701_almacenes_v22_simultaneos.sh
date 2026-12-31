#!/usr/bin/env bash
# Almacenes V2.2 con dos sesiones reales a la vez y, al final, su reversión con datos adentro:
#   1. Dos cargas apartan los mismos sacos: alcanza para una.
#   2. La misma carga se cierra dos veces: un solo egreso.
#   3. Dos personas aprueban el mismo ajuste: se aplica una vez.
#   4. Un fallo a mitad del cierre no deja nada escrito.
#   5. Revertir conserva cada saldo y cada movimiento, y deja copia de lo registrado.
# Trabaja en una copia de la base que recibe y la borra al terminar. Datos inventados.
set -euo pipefail
cd "$(dirname "$0")"
DB="$1_701"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; tail -n 5 "$D"/[0-9]*; exit 1; }; echo "ok - $3"; }
cat > "$D/base.sql" <<SQL
begin;
\i $PWD/apoyo/almacenes_v22_base.sql
create table public.prueba_701 as select :'alm'::uuid alm, :'al2'::uuid al2, :'pro'::uuid pro, :'ger'::uuid ger, :'adm'::uuid adm, :'e1'::uuid e1, :'v6'::uuid v6, :'v8'::uuid v8, :'h2'::uuid h2, :'h3'::uuid h3, :'sa'::uuid sa, :'sb'::uuid sb, :'si1'::uuid si1, :'har'::uuid har, :'cu1'::uuid cu1,
  null::uuid p6, null::uuid p8, null::uuid l6, null::uuid l8, null::uuid aj;
grant select on public.prueba_701 to authenticated;
commit;
SQL
"${Q[@]}" -f "$D/base.sql" > "$D/base.log" 2>&1 || { tail -5 "$D/base.log"; exit 1; }
VARS='select * from public.prueba_701 \gset'
# $1: archivo; $2: persona; $3: expresión; $4: segundos con la transacción abierta.
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
$VARS
select set_config('request.jwt.claims', json_build_object('sub', :'$2', 'role', 'authenticated')::text, true);
set local role authenticated;
select $3;
select pg_sleep($4);
commit;
SQL
}
uno() { "${Q[@]}" -c "$1"; }
a_la_vez() { sesion "$1" "$2" "$3" 1 & local p=$!; sleep 0.4; sesion "$4" "$5" "$6" 0 || true; wait $p || true; }
haz() { sesion 0 "$1" "$2" 0 || { cat "$D/0"; exit 1; }; }
LLEGA="jsonb_build_object('retiro', 'pie', 'responsable', 'Responsable de retiro', 'identificacion', 'CI-DEMO', 'llegada', now() - interval '30 minutes')"
# Quedan 5 completos en A: VL-306 pide 5 y VL-308 pide 3.
haz alm "public.alm_transferir(jsonb_build_object('uid', gen_random_uuid(), 'lote_id', :'h2', 'origen_sector_id', :'sa', 'sector_id', :'sb', 'completos', 14))"
for v in 6 8; do
  haz alm "public.alm_preparar('local', :'v$v', gen_random_uuid())"
  uno "update public.prueba_701 set p$v = (select id from public.alm_preparaciones where nota_id = v$v), l$v = (select id from public.vl_lineas where nota_id = v$v)"
  haz alm "public.alm_preparacion_paso(:'p$v', 0, $LLEGA)"
done
aparta() { echo "public.alm_preparacion_paso(:'p$1', 1, jsonb_build_object('inicio', now() - interval '5 minutes', 'lineas', jsonb_build_array(jsonb_build_object('linea_id', :'l$1', 'lote_id', :'h2', 'sector_id', :'sa', 'cantidad', $2))))"; }
a_la_vez 1x alm "$(aparta 6 5)" 1y al2 "$(aparta 8 3)"
exigir "$(grep -c 'disponible' "$D/1y") $(uno "select sum(unidades) from public.alm_apartados")" "1 5" "dos cargas quieren los mismos sacos: aparta una sola"
haz alm "public.alm_preparacion_paso(:'p6', 2, jsonb_build_object('fin', now(), 'contados', 5, 'participantes', jsonb_build_array(jsonb_build_object('modalidad', 'comprador', 'responsable', 'Responsable de retiro'))))"
# Fallo a mitad del cierre: el estibaje se rechaza después de registrar el egreso.
uno "create function public.falla_701() returns trigger language plpgsql as 'begin raise exception ''corte de prueba''; end'; create trigger falla_701 before update on public.vl_notas for each row execute function public.falla_701()"
sesion 4x alm "public.alm_preparacion_cerrar(:'p6')" 0 || true
exigir "$(grep -c 'corte de prueba' "$D/4x") $(uno "select (select count(*) from public.movimientos_lote where nota_venta_id = p.v6) || ' ' || (select count(*) from public.alm_estibaje) || ' ' || (select estado from public.alm_preparaciones where id = p.p6) from public.prueba_701 p")" "1 0 0 abierta" "un fallo a mitad del cierre no deja egreso, parte ni carga cerrada"
uno "drop trigger falla_701 on public.vl_notas; drop function public.falla_701()"
C="public.alm_preparacion_cerrar(:'p6') ->> 'estado'"
a_la_vez 2x alm "$C" 2y al2 "$C"
exigir "$(grep -c '^ok$' "$D/2x") $(grep -c '^repetida$' "$D/2y") $(uno "select count(*) || ' ' || sum(m.kg)::int from public.movimientos_lote m, public.prueba_701 p where m.nota_venta_id = p.v6")" "1 1 1 -250" "la misma carga cerrada dos veces a la vez: un solo egreso"
# Ajuste de −5 kg del silo, aprobado por dos personas a la vez.
haz pro "public.alm_jornada_abrir(jsonb_build_object('uid', gen_random_uuid(), 'tipo', 'parcial', 'alcance', jsonb_build_array(jsonb_build_object('silo_id', :'si1'))))"
haz alm "public.alm_lectura(jsonb_build_object('uid', gen_random_uuid(), 'fila_id', public.alm_jornada_ver((public.alm_inventario() ->> 'actual')::uuid) #>> '{filas,0,id}', 'metodo', 'balanza', 'kg', 6795, 'respaldo', 'Ticket de prueba'))"
haz pro "public.alm_jornada_cerrar_conteo((public.alm_inventario() ->> 'actual')::uuid)"
# Sin criterio autorizado, la diferencia espera el reconteo de otra persona.
haz al2 "public.alm_lectura(jsonb_build_object('uid', gen_random_uuid(), 'fila_id', public.alm_jornada_ver((public.alm_inventario() ->> 'actual')::uuid) #>> '{filas,0,id}', 'metodo', 'balanza', 'kg', 6795, 'respaldo', 'Ticket de reconteo'))"
haz pro "public.alm_ajuste_pedir(jsonb_build_object('uid', gen_random_uuid(), 'fila_id', public.alm_jornada_ver((public.alm_inventario() ->> 'actual')::uuid) #>> '{filas,0,id}', 'causa', 'Merma documentada', 'respaldo', 'Acta de prueba', 'revisado', true))"
uno "update public.prueba_701 set aj = (select id from public.alm_ajustes)"
A="public.alm_ajuste_resolver(:'aj', true, 'GER-01')"
a_la_vez 3x ger "$A" 3y adm "$A"
exigir "$(grep -c '^aprobada$' "$D/3x") $(grep -c 'ya se resolvió' "$D/3y") $(uno "select saldo_kg::int from public.lotes_producidos where codigo = 'HIS-101'")" "1 1 6795" "dos aprobaciones simultáneas: el ajuste se aplica una vez"
haz pro "public.alm_jornada_terminar((public.alm_inventario() ->> 'actual')::uuid)"
haz alm "public.alm_preparacion_liberar(:'p8', 'Fin de la prueba', 'Jefe de nave', true)"
haz alm "public.alm_reenvasar(jsonb_build_object('uid', gen_random_uuid(), 'lote_id', :'h3', 'origen_sector_id', :'sb', 'sector_id', :'sa', 'completos', 1, 'presentacion', 'saco_40'))"
HUELLA="select md5(string_agg(t::text, '' order by t::text)) from (select 'l' as t, id::text, saldo_kg::text, coalesce(saldo_unidades::text, '-') from public.lotes_producidos union all select 'm', id::text, kg::text, tipo || coalesce(unidades::text, '-') from public.movimientos_lote union all select 'u', id::text, kg::text, coalesce(sector_id::text, '-') from public.alm_ubicaciones) t"
antes=$(uno "$HUELLA")
"${Q[@]}" -f ../revertir/20280902000100_almacenes_v22.sql > "$D/5" 2>&1 || { tail -5 "$D/5"; exit 1; }
exigir "$(uno "$HUELLA") $(uno "select count(*) from public.alm_operaciones where tipo not in ('ingreso', 'transferencia', 'embodegamiento', 'origen')") $(uno "select count(*) >= 12 from pg_tables where schemaname = 'respaldos'")" "$antes 0 t" "la reversión con datos conserva saldos, libro y ubicaciones, y deja copia"
