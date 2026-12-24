#!/usr/bin/env bash
# Dos personas a la vez: la misma nota se carga una vez y el mismo trabajo se liquida una vez. Trabaja en una copia de la base y la borra.
set -euo pipefail
DB=$1; COPIA="${DB}_estibaje"; T=$(mktemp -d)
export PGTZ=${PGTZ:-America/La_Paz}
trap 'psql -q -X -d postgres -c "drop database if exists $COPIA" > /dev/null; rm -rf "$T"' EXIT
psql -q -X -d postgres -c "drop database if exists $COPIA" -c "create database $COPIA template $DB"
sed -n '1,/^-- 1 y 2\. 460/p' "$(dirname "$0")/610_estibaje_ventas_locales.sql" | sed "s/^begin;//; s/'authenticated')::text, true)/'authenticated')::text, false)/" > "$T/datos.sql"
cat >> "$T/datos.sql" <<'SQL'
select pg_temp.lote('S610-1', :'pa', 1000) as l \gset
select pg_temp.una(:'ven', :'yac', :'ter', :'pa', 460) as n \gset
select pg_temp.c(pg_temp.linea(:'n', :'pa'), :'l', '460') as c \gset
select pg_temp.p(:'pa', 'cuadrilla', :'qa', '460') as e \gset
create table public.simul_610 as select :'n'::uuid n, :'c'::jsonb c, :'e'::jsonb e, :'alm'::uuid alm, :'con'::uuid con, :'l'::uuid l;
SQL
PGOPTIONS="-c client_min_messages=warning" psql -v ON_ERROR_STOP=1 -q -X -d "$COPIA" -f "$T/datos.sql" > /dev/null
sesion() { # quién, qué, archivo
  printf "begin; select set_config('request.jwt.claims', json_build_object('sub', (select %s from simul_610), 'role', 'authenticated')::text, true); %s; select pg_sleep(1.5); commit;" "$1" "$2" \
    | psql -v ON_ERROR_STOP=1 -q -X -At -d "$COPIA" > "$T/$3" 2>&1 && echo bien >> "$T/$3" || true
}
CARGAR="select public.vl_cargar_estiba(n, c, e) from simul_610"
LIQUIDAR="select public.erp_estiba_liquidar('dia', (select jsonb_agg(jsonb_build_object('labor_id', id)) from estiba_labores where nota_id = (select n from simul_610)), null)"
sesion alm "$CARGAR" a & sesion alm "$CARGAR" b & wait
[ "$(cat "$T/a" "$T/b" | grep -c '^bien')" = 1 ] && grep -q 'ya fue cargada' "$T/a" "$T/b" || { echo "FALLÓ: la nota se cargó dos veces a la vez"; cat "$T/a" "$T/b"; exit 1; }
[ "$(psql -X -At -d "$COPIA" -c "select (select count(*) from vl_cargas where nota_id = n) || '|' || (select count(*) from estiba_labores where nota_id = n) || '|' || (select saldo_unidades from lotes_producidos where id = l) from simul_610")" = '1|1|540' ] \
  || { echo "FALLÓ: quedó doble carga, doble estibaje o doble descuento"; exit 1; }
sesion con "$LIQUIDAR" a & sesion con "$LIQUIDAR" b & wait
[ "$(cat "$T/a" "$T/b" | grep -c '^bien')" = 1 ] && grep -q 'ya está liquidada' "$T/a" "$T/b" || { echo "FALLÓ: el mismo trabajo se liquidó dos veces a la vez"; cat "$T/a" "$T/b"; exit 1; }
echo "ok - dos sesiones a la vez: una carga, un estibaje, un descuento y una liquidación"
