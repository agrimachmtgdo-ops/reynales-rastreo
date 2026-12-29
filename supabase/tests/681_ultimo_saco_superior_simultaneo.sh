#!/usr/bin/env bash
# Último saco más pesado que el nominal con dos sesiones reales: un solo registro, un solo ajuste, una sola salida y nunca más kilos de los que hay. Datos inventados.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/681_ultimo_saco_superior_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_681"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA"); T=$(dirname "$0")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\"" 2>/dev/null
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
fallo() { echo "FALLÓ: $1"; tail -n 5 "$D"/s* 2>/dev/null; exit 1; }
{ cat "$T/apoyo/666_base.sql"; cat <<'SQL'
select pg_temp.lote('HU-681-' || n, :'hi', 20) from generate_series(1, 3) n;
select pg_temp.pedido(:'cli', :'hi', :'dst', 700, 0) as p \gset
select pg_temp.camion(:'p', :'cli', :'org', :'dst', :'tr', :'ch', '681AAA') as aa \gset
select pg_temp.camion(:'p', :'cli', :'org', :'dst', :'tr', :'ch', '681BBB') as ab \gset
insert into public.movimientos_lote (lote_id, tipo, motivo_tipo, kg, motivo) select id, 'ajuste', 'conteo', 5, 'Conteo con acta 681' from public.lotes_producidos where codigo = 'HU-681-2';
select 'IDS', :'alm', :'ger', :'aa', :'ab';
commit;
SQL
} | "${Q[@]}" 2> "$D/s0" | grep '^IDS' > "$D/ids" || fallo "no se pudieron preparar los datos"
IFS='|' read -r _ ALM GER AA AB < "$D/ids"
sesion() { "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$2\",\"role\":\"authenticated\"}', true); $3; select pg_sleep($4); commit" > "$D/s$1" 2>&1 || true; }
juntas() { sesion 1 "$1" "$2" 1 & sleep 0.4; sesion 2 "$3" "$4" 0 & wait; ! grep -qi 'deadlock' "$D/s1" "$D/s2" || fallo "se trabaron entre sí"; }
dice() { grep -q "$2" "$D/s$1" || fallo "la sesión $1 debía decir: $2"; }
lote() { "${Q[@]}" -c "select id from public.lotes_producidos where codigo = 'HU-681-$1'"; }
saldo() { "${Q[@]}" -c "select saldo_unidades || '/' || saldo_kg::float8 from public.lotes_producidos where id = '$1'"; }
sacos() { "${Q[@]}" -c "select count(*) || ' ' || coalesce(string_agg((50 - diferencia_kg)::float8::text, ','), '') from public.lotes_ultimo_saco where lote_id = '$1' and anulado_en is null"; }
datos() { echo "jsonb_build_object('kg_ultimo', '$1', 'respaldo_tipo', 'ticket', 'respaldo', 'Ticket 681')"; }
carga() { echo "select public.cargar_lotes_camion('$1', jsonb_build_array(jsonb_build_object('lote_id', '$2', 'cantidad', $3) || $(datos "$4")), gen_random_uuid()::text)"; }

L=$(lote 1)
juntas "$ALM" "select public.saco_declarar('$L', $(datos 54))" "$ALM" "select public.saco_declarar('$L', $(datos 54))"
[ "$(sacos "$L")" = "1 54" ] && ! grep -q ERROR "$D/s1" "$D/s2" || fallo "el mismo envío dos veces debía dejar un registro ($(sacos "$L"))"
echo "ok - el mismo peso declarado dos veces a la vez: un solo registro"
juntas "$ALM" "select public.saco_declarar('$L', $(datos 54))" "$ALM" "select public.saco_declarar('$L', $(datos 53))"
dice 2 "solo puede haber uno"; [ "$(sacos "$L")" = "1 54" ] || fallo "otro peso no debía reemplazarlo"
echo "ok - otro peso a la vez: se rechaza"
U=$("${Q[@]}" -c "select id from public.lotes_ultimo_saco where lote_id = '$L' and anulado_en is null")
juntas "$ALM" "select public.saco_pedir_ajuste('$U')" "$ALM" "select public.saco_pedir_ajuste('$U')"
dice 2 "esperando aprobación"
S=$("${Q[@]}" -c "select id from public.ajustes_lote_solicitudes where lote_id = '$L'")
# Se aprueba el ajuste mientras otra persona intenta cargar: espera y sale con sus kilos.
juntas "$GER" "select public.aprobar_ajuste_lote('$S')" "$ALM" "select public.cargar_lotes_camion('$AA', jsonb_build_array(jsonb_build_object('lote_id', '$L', 'cantidad', 20)), gen_random_uuid()::text)"
[ "$(saldo "$L")" = 0/0 ] && [ "$("${Q[@]}" -c "select kg::float8 from public.cargas_lote where lote_producido_id = '$L'")" = 1004 ] || fallo "debían salir 1.004 kg ($(saldo "$L"))"
[ "$("${Q[@]}" -c "select count(*) || ' ' || sum(kg)::float8 from public.movimientos_lote where lote_id = '$L' and tipo = 'ajuste'")" = "1 4" ] || fallo "debía haber un solo ajuste de 4 kg"
echo "ok - dos pedidos de ajuste a la vez dejan uno; al aprobarse, quien esperaba carga 1.004 kg"

L=$(lote 2)
juntas "$ALM" "$(carga "$AA" "$L" 20 55)" "$ALM" "$(carga "$AB" "$L" 20 55)"
dice 2 "quedan 0"; [ "$(saldo "$L")" = 0/0 ] && [ "$(sacos "$L")" = "1 55" ] || fallo "dos camiones por el mismo último saco: debía salir una vez ($(saldo "$L"))"
echo "ok - dos camiones a la vez por el mismo último saco superior: sale una vez, con sus 1.005 kg"

L=$(lote 3)
juntas "$ALM" "$(carga "$AA" "$L" 20 55)" "$ALM" "$(carga "$AB" "$L" 20 54)"
dice 1 "necesita 5,0 kg más"; dice 2 "necesita 4,0 kg más"; [ "$(saldo "$L")" = 20/1000 ] && [ "$(sacos "$L")" = "0 " ] || fallo "sin existencia no debía salir ni quedar nada ($(saldo "$L"))"
echo "ok - sin existencia, ninguna de las dos sale ni deja registro"
[ "$("${Q[@]}" -c "select count(*) from public.lotes_producidos where saldo_kg < 0 or saldo_unidades < 0")" = 0 ] || fallo "quedó un lote en negativo"
echo "ok - ningún lote queda en negativo"
