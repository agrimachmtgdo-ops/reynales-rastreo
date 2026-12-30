#!/usr/bin/env bash
# Ensaya el corte del inventario físico con su fecha y hora verdaderas: levanta un PostgreSQL temporal con el reloj simulado
# (faketime), copia en él una base local ya migrada y corre 636_operacion_turno_revision.sql con ese corte.
# No forma parte de run-local.sh porque necesita `apt install faketime`. Uso: bash 636_corte_simulado.sh [base] [corte] [reloj UTC...]
set -euo pipefail
cd "$(dirname "$0")"
DB="${1:-rastreo_prueba}"; CORTE="${2:-2026-12-28 15:00-04}"; shift $(( $# < 2 ? $# : 2 ))
RELOJES=("$@"); [ ${#RELOJES[@]} -gt 0 ] || RELOJES=('2026-12-28 20:40:00' '2026-12-29 01:30:00')
FALSO="$(dpkg -L libfaketime | grep -m1 'libfaketimeMT.so')"
BIN="$(pg_config --bindir)"; PUERTO="${PUERTO:-55935}"; DIR="$(mktemp -d)"
AMO="$([ "$(id -u)" = 0 ] && echo postgres || id -un)"; chown "$AMO" "$DIR"
como() { if [ "$(id -un)" = "$AMO" ]; then "$@"; else runuser -u "$AMO" -- "$@"; fi; }
parar() { como "$BIN/pg_ctl" -D "$DIR/datos" -m fast stop >/dev/null 2>&1 || true; }
trap 'parar; rm -rf "$DIR"' EXIT
como "$BIN/initdb" -D "$DIR/datos" -U postgres -A trust >/dev/null
printf "port = %s\nunix_socket_directories = '%s'\nlisten_addresses = ''\nfsync = off\n" "$PUERTO" "$DIR" >> "$DIR/datos/postgresql.conf"
T=(psql -q -h "$DIR" -p "$PUERTO" -U postgres)
como "$BIN/pg_ctl" -w -D "$DIR/datos" -l "$DIR/log" start </dev/null >/dev/null 2>&1
pg_dumpall --roles-only 2>/dev/null | "${T[@]}" -d postgres >/dev/null 2>&1 || true
"${T[@]}" -d postgres -c 'create database ensayo'
pg_dump "$DB" | "${T[@]}" -d ensayo > "$DIR/copia" 2>&1
parar
for R in "${RELOJES[@]}"; do
  como env TZ=UTC LD_PRELOAD="$FALSO" FAKETIME="@$R" FAKETIME_DONT_FAKE_MONOTONIC=1 "$BIN/pg_ctl" -w -D "$DIR/datos" -l "$DIR/log" start </dev/null >/dev/null 2>&1
  echo "── Reloj de la base: $("${T[@]}" -d ensayo -Atc "select to_char(now() at time zone 'America/La_Paz', 'DD/MM/YYYY HH24:MI')") hora de Bolivia · corte: $CORTE"
  "${T[@]}" -d ensayo -v ON_ERROR_STOP=1 -v corte="$CORTE" -f 636_operacion_turno_revision.sql 2>&1 | sed -n 's/^.*NOTICE:  //p; /ERROR/p; /^ok/p'
  parar
done
