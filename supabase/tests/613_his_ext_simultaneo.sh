#!/usr/bin/env bash
# HIS-EXT con dos sesiones reales: dos turnos declaran a la vez sobre el mismo saldo. Además, el inventario al corte no cambia
# por una declaración posterior y un conteo físico no toca lo pendiente. Trabaja en una copia de la base y la borra al terminar.
set -euo pipefail
DB="$1"; C="${DB}_simultaneo"; D=$(mktemp -d)
psql -X -q -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $C" -c "create database $C template $DB"
trap 'psql -X -q -d postgres -c "drop database if exists $C with (force)"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$C")
# Los mismos datos inventados de la prueba 613, esta vez confirmados, con un segundo turno pendiente.
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
select pg_temp.turno(1, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select pg_temp.asentar(:'t2') \gset
create table public.prueba_613 as select :'t'::uuid as t1, :'t2'::uuid as t2, :'tab'::uuid as tab, :'h1'::uuid as h1, :'jefe'::uuid as jefe;
commit;
SQL
} | "${Q[@]}" > "$D/datos" 2>&1 || { tail -5 "$D/datos"; exit 1; }
v() { "${Q[@]}" -c "$1"; }
falla() { echo "FALLÓ: $1"; cat "$D"/[12] 2>/dev/null; exit 1; }
T1=$(v "select t1 from prueba_613"); T2=$(v "select t2 from prueba_613"); U=$(v "select tab from prueba_613")
USAR="select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true)"
PEND="select string_agg((public.calcular_estimado_turno(x) -> 'his_ext_registro' ->> 'pendiente_kg')::numeric::int::text, '+' order by n) from (values (1, '$T1'::uuid), (2, '$T2'::uuid)) q(n, x)"
SALDO="select sum(saldo_kg)::int from public.lotes_producidos where silo_id = (select h1 from prueba_613)"
[ "$(v "$PEND")/$(v "$SALDO")" = "4900+4900/4900" ] || falla "los dos turnos debían esperar 4.900 kg sobre un saldo de 4.900"
CORTE=$(v "select clock_timestamp()"); sleep 0.2
FOTO="select md5(jsonb_build_object('l', (select jsonb_agg(x order by x ->> 'lote') from jsonb_array_elements(i -> 'lotes') x where x ->> 'lote' like 'Q%'), 't', i -> 'turnos')::text) from (select public.inventario_al_corte('$CORTE') as i) q"
ANTES=$(v "begin; $USAR; $FOTO; commit" | tail -1)
DATOS='{"metodo":"pesado","kg":3000,"es_total":true}'
H1=$(v "begin; $USAR; select public.his_ext_declaracion_previa('$T1', '$DATOS') ->> 'huella'; commit" | tail -1)
H2=$(v "begin; $USAR; select public.his_ext_declaracion_previa('$T2', '$DATOS') ->> 'huella'; commit" | tail -1)
declarar() { # sesión, turno, huella, espera antes de confirmar
  "${Q[@]}" -c "begin; $USAR; select public.declarar_his_ext_turno('$2', gen_random_uuid(), '$DATOS', '$3') ->> 'estado'; select pg_sleep($4); commit" > "$D/$1" 2>&1 || true
}
declarar 1 "$T1" "$H1" 1 & sleep 0.3; declarar 2 "$T2" "$H2" 0 & wait
grep -qx ok "$D/1" || falla "la primera declaración debía entrar"
grep -q "Quedan 1.900,0 kg de HIS-EXT para este turno" "$D/2" || falla "la segunda debía ver los 1.900 kg que quedaron"
[ "$(v "$PEND")/$(v "$SALDO")" = "0+4900/1900" ] || falla "debían quedar 1.900 kg y el segundo turno pendiente, y quedó $(v "$PEND")/$(v "$SALDO")"
echo "ok - dos sesiones a la vez sobre 4.900 kg: entra una de 3.000, la otra no usa las mismas existencias y sigue pendiente"
# Dos declaraciones que sí caben, pero la segunda se calculó antes de la primera: pide revisar de nuevo.
DATOS='{"metodo":"pesado","kg":900}'
H1=$(v "begin; $USAR; select public.his_ext_declaracion_previa('$T2', '$DATOS') ->> 'huella'; commit" | tail -1)
declarar 1 "$T2" "$H1" 1 & sleep 0.3; declarar 2 "$T2" "$H1" 0 & wait
grep -q "ya hay una declaración igual\|Ya hay una declaración igual" "$D/2" || falla "la misma carga enviada desde dos equipos debía entrar una vez"
[ "$(v "$SALDO")" = "1000" ] || falla "debían quedar 1.000 kg y quedan $(v "$SALDO")"
echo "ok - la misma carga desde dos equipos descuenta una vez"
[ "$(v "begin; $USAR; $FOTO; commit" | tail -1)" = "$ANTES" ] || falla "el inventario al corte cambió por declaraciones posteriores"
echo "ok - el inventario a una hora de corte no cambia por lo declarado después"
v "insert into public.conteos_silo (semana, silo_id, kg_sistema, kg_contado, estado, contado_en) select public.lunes_de(current_date), h1, 1000, 1500, 'por_aprobar', now() from prueba_613"
[ "$(v "$PEND")/$(v "$SALDO")" = "0+4000/1000" ] || falla "un conteo sin aprobar no debía tocar saldos ni pendientes"
[ "$(v "begin; $USAR; select (public.his_ext_conciliacion() -> 'conteo_his' ->> 'kg')::numeric::int; commit" | tail -1)" = "1500" ] || falla "la conciliación debía mostrar el conteo físico"
echo "ok - el conteo físico se muestra aparte y no mueve saldos ni pendientes"
