#!/usr/bin/env bash
# Cancelar mientras otro equipo registra: o entra el registro y no se cancela, o se cancela y el registro no entra. Nunca los dos.
# Trabaja en una copia de la base y la borra al terminar.
set -euo pipefail
DB="$1"; C="${DB}_cancelar"; D=$(mktemp -d)
psql -X -q -v ON_ERROR_STOP=1 -d postgres -c "drop database if exists $C" -c "create database $C template $DB"
trap 'psql -X -q -d postgres -c "drop database if exists $C with (force)"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$C")
{ sed '/^-- 2\. /,$d' "$(dirname "$0")/635_cancelar_turno.sql"; echo "create table public.prueba_635 as select :'t'::uuid as t, :'pro'::uuid as pro; commit;"; } | "${Q[@]}" > "$D/datos" 2>&1 || { tail -5 "$D/datos"; exit 1; }
T=$("${Q[@]}" -c "select t from prueba_635"); U=$("${Q[@]}" -c "select pro from prueba_635")
USAR="select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true)"
REG="insert into public.eventos_turno (turno_id, uid, tipo, kg, destino, motivo_id, registrado_por) values ('$T', gen_random_uuid(), 'merma', 1, 'descarte', (select id from public.motivos_planta where tipo = 'merma' limit 1), '$U')"
CAN="select public.cancelar_turno('$T', 'Se abrió para practicar') ->> 'estado'"
sesion() { "${Q[@]}" -c "begin; $USAR; $2; select pg_sleep($3); commit" > "$D/$1" 2>&1 || true; }
falla() { echo "FALLÓ: $1"; cat "$D"/[12]; exit 1; }
sesion 1 "$REG" 1 & sleep 0.3; sesion 2 "$CAN" 0 & wait
grep -q "El turno tiene 1 registro" "$D/2" || falla "la cancelación debía esperar y ver el registro que entró primero"
[ "$("${Q[@]}" -c "select estado from turnos_planta where id = '$T'")" = abierto ] || falla "el turno debía seguir abierto"
echo "ok - entra el registro: la cancelación espera y lo ve"
"${Q[@]}" -c "update public.eventos_turno set anulado_en = now(), motivo_anulacion = 'Prueba' where turno_id = '$T'"
sesion 1 "$CAN" 1 & sleep 0.3; sesion 2 "$REG" 0 & wait
grep -qx ok "$D/1" || falla "debía cancelarse"
grep -q "El turno está cancelado: no admite registros" "$D/2" || falla "el registro que llega después no debía entrar"
echo "ok - se cancela: el registro que llega después no entra"
