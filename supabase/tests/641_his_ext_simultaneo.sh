#!/usr/bin/env bash
# Turnos · Etapa 02-B: dos turnos declaran a la vez sobre el mismo saldo de HIS-EXT. El segundo solo puede tomar lo que dejó el primero.
# Trabaja en una COPIA de la base, que se elimina al terminar. Uso: bash supabase/tests/641_his_ext_simultaneo.sh BASE
set -euo pipefail
COPIA="$1_641"; D=$(mktemp -d); Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$COPIA")
psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "drop database if exists \"$COPIA\"" -c "create database \"$COPIA\" template \"$1\""
trap 'rm -r "$D"; psql -X -q -d postgres -c "drop database if exists \"$COPIA\""' EXIT
{ sed '/^-- ═════ 1\. /,$d' "$(dirname "$0")/613_revision_turno_hise.sql"; cat <<'SQL'
reset role;
select pg_temp.turno(8, 'cerrado', :'lin', :'pl2', :'jefe', :'tab', :'eqa', :'eqb') as t2 \gset
select 'IDS', :'t', :'t2', :'tab';
commit;
SQL
} | "${Q[@]}" 2>/dev/null | grep '^IDS' > "$D/ids" || { echo "FALLÓ: no se pudieron preparar los turnos de prueba"; exit 1; }
IFS='|' read -r _ T1 T2 U < "$D/ids"
fallo() { echo "FALLÓ: $1"; cat "$D"/s*; exit 1; }
declarar() { # salida, turno, uid, kg, espera antes de confirmar
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); select public.registrar_his_ext_turno('$2', '$3', $4, 'pesado', 'Balanza de planta', true); select pg_sleep($5); commit" > "$D/s$1" 2>&1 || true
}
usado() { "${Q[@]}" -c "select coalesce(sum(kg), 0)::int from public.eventos_turno where tipo = 'consumo' and clase = 'subproducto' and anulado_en is null and turno_id in ('$T1', '$T2')"; }
saldo() { "${Q[@]}" -c "select saldo_kg::int from public.lotes_producidos where codigo = 'QP-613-1'"; }
# 1. Hay 4.900 kg y cada turno pide 3.000 a la vez: entra uno solo.
declarar 1 "$T1" 00000000-0000-4000-8000-000000641001 3000 1 & sleep 0.4; declarar 2 "$T2" 00000000-0000-4000-8000-000000641002 3000 0 & wait
[ "$(usado)/$(saldo)" = "3000/1900" ] && grep -q "Quedan 1.900,0 kg" "$D/s2" || fallo "dos declaraciones a la vez debían dejar 3.000 kg usados y 1.900 kg de saldo"
echo "ok - dos turnos a la vez: el segundo ve lo que dejó el primero y no declara de más"
# 2. El mismo envío repetido mientras el primero sigue en camino.
declarar 3 "$T2" 00000000-0000-4000-8000-000000641003 1900 1 & sleep 0.4; declarar 4 "$T2" 00000000-0000-4000-8000-000000641003 1900 0 & wait
[ "$(usado)/$(saldo)" = "4900/0" ] || fallo "el reenvío simultáneo debía descontar 1.900 kg una sola vez"
echo "ok - reenvío simultáneo de la misma declaración: un solo descuento y el saldo nunca queda negativo"
