#!/usr/bin/env bash
# El ERP fecha con el día de La Paz a cualquier hora. Repite las pruebas de compras y pagos en una zona donde «hoy» del servidor es otro día.
set -euo pipefail
cd "$(dirname "$0")/.."
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$1")
[ "$("${Q[@]}" -c "select count(*) from pg_proc where pronamespace = 'public'::regnamespace and (proname like 'erp\_%' or proname like 'fin\_%') and prosrc ~* '\mcurrent_date\M'")" = 0 ] || { echo "FALLÓ: queda una función del ERP con la fecha del servidor"; exit 1; }
echo "ok - ninguna función del ERP ni de Finanzas usa la fecha del servidor"
[ "$("${Q[@]}" -c "select count(*) from information_schema.columns where table_schema = 'public' and table_name like 'erp\_%' and column_default ilike '%current_date%'")" = 0 ] || { echo "FALLÓ: queda una columna del ERP con la fecha del servidor"; exit 1; }
echo "ok - ninguna columna del ERP nace con la fecha del servidor"
# A toda hora, al menos una de estas dos zonas está en un día distinto al de La Paz.
for z in Pacific/Kiritimati Etc/GMT+12; do
  [ "$(PGTZ=$z "${Q[@]}" -c "select current_date <> (now() at time zone 'America/La_Paz')::date")" = t ] && Z=$z
done
[ -n "${Z:-}" ] || { echo "FALLÓ: no hay zona con otro día"; exit 1; }
for t in 572_f4_compras_acopio 575_control_documental_pagos; do PGTZ=$Z psql -X -q -v ON_ERROR_STOP=1 -d "$1" -f "tests/$t.sql" > /dev/null; echo "ok - $t con el servidor en otro día ($Z)"; done
