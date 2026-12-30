#!/usr/bin/env bash
# Pedido nuevo a partir de uno cancelado, con dos sesiones reales: el doble clic y dos personas a la vez crean un solo pedido.
# Datos inventados, en una copia de la base que se elimina al terminar. Uso: bash supabase/tests/688_pedido_vinculado_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_688"; D=$(mktemp -d); T="$(cd "$(dirname "$0")" && pwd)"
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\"" 2>/dev/null' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 5 "$D"/s* 2>/dev/null; exit 1; }
{ cat "$T/apoyo/666_base.sql"; cat <<'SQL'
insert into auth.users (email) values ('adm688@reynales.test') returning id as adm2 \gset
update public.usuarios set activo = true, perfiles = '{administrador}' where id = :'adm2';
select pg_temp.pedido(:'cli', :'hi', :'dst', 100, 5) as p1 \gset
select pg_temp.pedido(:'cli', :'hi', :'dst', 200, 5) as p2 \gset
select public.cancelar_pedido(:'p1', 'El cliente suspendió la compra'); select public.cancelar_pedido(:'p2', 'El cliente suspendió la compra');
select 'IDS', :'adm', :'adm2', :'cli', :'dst', :'p1', :'p2';
commit;
SQL
} | psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ ADM ADM2 CLI DST P1 P2 < "$D/ids"
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
crear() { # salida, usuario, pedido anterior, identificador, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); set local role authenticated;
   select 'PEDIDO ' || public.crear_pedido_vinculado('$3', jsonb_build_object('cliente_id', '$CLI', 'producto', 'Harina 666', 'toneladas', 5, 'incoterm', 'DAP', 'destino_id', '$DST', 'entrega_hasta', current_date + 20, 'presentacion', 'saco_50'), 'El cliente retomó la compra', '$4');
   select pg_sleep($5); commit" > "$D/s$1" 2>&1 || true; }
cuantos() { "${Q[@]}" -c "select (select count(*) from public.pedidos where cliente_id = '$CLI') || '/' || (select count(*) from public.pedidos_vinculos where pedido_anterior_id = '$1')"; }

crear 1 "$ADM" "$P1" uid-688-0001 1.5 & sleep 0.4; crear 2 "$ADM" "$P1" uid-688-0001 0 & wait
[ "$(grep PEDIDO "$D/s1")" = "$(grep PEDIDO "$D/s2")" ] && [ "$(cuantos "$P1")" = "3/1" ] || fallo "doble clic: debía quedar un solo pedido ($(cuantos "$P1"))"
echo "ok - doble clic: la segunda solicitud espera y devuelve el mismo pedido"
crear 1 "$ADM" "$P2" uid-688-0002 1.5 & sleep 0.4; crear 2 "$ADM2" "$P2" uid-688-0003 0 & wait
grep -q PEDIDO "$D/s1" && grep -q "ya tiene uno nuevo" "$D/s2" && [ "$(cuantos "$P2")" = "4/1" ] || fallo "dos personas: debía valer la primera ($(cuantos "$P2"))"
echo "ok - dos personas a la vez: vale la primera y la otra recibe el código del pedido ya creado"
