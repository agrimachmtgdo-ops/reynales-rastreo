#!/usr/bin/env bash
# Cuarta ronda · La migración 20280825000100 no cambia el valor efectivo de ningún control, y su reversión no pierde historial.
# Con los cuatro estados posibles de los dos interruptores: aplicar, revertir y volver a aplicar dejan el mismo resultado y las mismas filas.
# Recibe una base que ya tiene la migración; trabaja en copias y las borra al terminar.
set -euo pipefail
cd "$(dirname "$0")/.."
N=20280825000100_calidad_regla_unica; DB="$1_679"; D=$(mktemp -d)
nueva() { psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $2" -c "create database $2 template $1"; }
trap 'psql -X -q -d postgres -c "set client_min_messages = warning" -c "drop database if exists $DB" -c "drop database if exists ${DB}_c"; rm -r "$D"' EXIT
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba «$2» y hay «$1»)"; exit 1; }; echo "ok - $3"; }
nueva "$1" "$DB"
aplica() { psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f "$2" 2>&1; }
# Datos: una excepción otorgada con la regla nueva y un lote liberado por quien lo produjo.
{ echo '\set QUIET on'; echo "\\i $PWD/tests/apoyo/salidas_calidad_base.sql"; cat <<'SQL'
select pg_temp.como(:'alm');
select public.calidad_excepcion_pedir(:'a1', null, :'ana', 'Falta solo la firma del dictamen') as x1 \gset
select pg_temp.como(:'ger');
select public.calidad_excepcion_decidir(:'x1', true, jsonb_build_object('motivo', 'Análisis conforme, falta la firma', 'condiciones', 'Descarga separada', 'referencia', 'Acta de prueba', 'vence_en', now() + interval '20 hours'));
select pg_temp.como(:'sup');
select public.decidir_lote(:'ana', 'liberar', null, 'Todo conforme');
commit;
SQL
} > "$D/base.sql"
aplica "$DB" "$D/base.sql" > "$D/base.log" || { cat "$D/base.log"; exit 1; }
huella() { psql -X -q -At -v ON_ERROR_STOP=1 -d "$1" -c "select 'excepciones', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.calidad_excepciones t" -c "select 'dictamenes', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.cambios_estado_lote t" \
  -c "select 'lotes', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.lotes_producidos t" -c "select 'movimientos', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.movimientos_lote t" -c "select 'eventos', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.exi_eventos t" \
  -c "select 'cargas', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.cargas_lote t" -c "select 'personas', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.usuarios t" -c "select 'designados', md5(coalesce(string_agg(t::text, '|' order by id), '')) from public.calidad_autorizados t"; }
efectivo() { psql -X -q -At -d "$1" -c "select public.exi_calidad_obligatoria()"; }
huella "$DB" > "$D/h0"
aplica "$DB" "revertir/$N.sql" > /dev/null
huella "$DB" > "$D/h1"
exigir "$(diff "$D/h0" "$D/h1" | wc -l)" 0 "la reversión conserva excepciones, dictámenes, lotes, movimientos, eventos, cargas, permisos y designaciones"
for caso in "false false" "true false" "false true" "true true"; do
  set -- $caso; nueva "$DB" "${DB}_c"
  psql -X -q -v ON_ERROR_STOP=1 -d "${DB}_c" -c "update public.exi_politica set calidad_obligatoria = $1" -c "insert into public.configuracion (clave, valor) values ('lotes_bloquear_no_liberado', '$2') on conflict (clave) do update set valor = excluded.valor"
  antes=$(efectivo "${DB}_c"); aplica "${DB}_c" "migrations/$N.sql" > "$D/salida"
  exigir "$antes $(efectivo "${DB}_c")" "$antes $antes" "Calidad obligatoria=$1, interruptor anterior=$2: el resultado no cambia al migrar"
  exigir "$(grep -c 'interruptor anterior de bloqueo de lotes está encendido' "$D/salida")" "$([ "$2" = true ] && echo 1 || echo 0)" "avisa solo si el anterior estaba encendido"
  huella "${DB}_c" > "$D/h2"; exigir "$(diff "$D/h0" "$D/h2" | wc -l)" 0 "ninguna fila anterior cambia"
  aplica "${DB}_c" "revertir/$N.sql" > /dev/null
  exigir "$(efectivo "${DB}_c")" "$antes" "ni al revertir"
done
