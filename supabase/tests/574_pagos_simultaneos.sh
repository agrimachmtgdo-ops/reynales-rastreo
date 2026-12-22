#!/usr/bin/env bash
# F4 · Dos personas registran a la vez el pago de la misma obligación, o un pago general del mismo proveedor: solo entra lo que se debe.
# Usa sesiones reales (una espera a la otra). Borra lo que creó al terminar.
set -euo pipefail
DB="$1"; Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB"); D=$(mktemp -d)
"${Q[@]}" >/dev/null <<'SQL'
insert into public.terceros (nombre, documento) values ('Simultáneo 574', '5740001');
with t as (select id from public.terceros where documento = '5740001'), c as (
  insert into public.erp_compras (tercero_id, moneda, forma_pago, total, estado) select id, 'BOB', 'contado', x, 'recibida' from t, unnest(array[1000, 700]) x returning id, tercero_id, total)
select public.erp__asentar(tercero_id, 'BOB', public.erp__hoy(), 'deuda', 'Compra', total, 'compra', id) from c;
SQL
T=$("${Q[@]}" -c "select id from public.terceros where documento = '5740001'"); C=$("${Q[@]}" -c "select id from public.erp_compras where tercero_id = '$T' and total = 1000")
limpiar() { "${Q[@]}" -c "begin; set local session_replication_role = replica; delete from public.erp_pagos where tercero_id = '$T'; delete from public.erp_libro where tercero_id = '$T'; delete from public.erp_compras where tercero_id = '$T'; delete from public.terceros where id = '$T'; commit" >/dev/null; rm -r "$D"; }
trap limpiar EXIT
pago() { # nombre, monto, origen (compra o nada), retención antes de confirmar
  local o="null, null"; [ -n "$3" ] && o="'compra', '$3'"
  "${Q[@]}" -c "begin; insert into public.erp_pagos (tipo, tercero_id, beneficiario_id, moneda, monto, medio, origen_tipo, origen_id) values ('pago', '$T', '$T', 'BOB', $2, 'efectivo', $o); select pg_sleep($4); commit" > "$D/$1" 2>&1 || true
}
suma() { "${Q[@]}" -c "select coalesce(sum(monto), 0) from public.erp_pagos where tercero_id = '$T' and estado in ('registrado', 'aprobado', 'pagado')"; }
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
pago a 800 "$C" 1 & sleep 0.3; pago b 800 "$C" 0 & wait
exigir "$(suma)" 800.00 "dos pagos simultáneos de la misma obligación no superan su saldo"
grep -q "supera el saldo" "$D/b" || { echo "FALLÓ: el segundo pago debía explicar el saldo"; exit 1; }
"${Q[@]}" -c "delete from public.erp_pagos where tercero_id = '$T'"
pago c 1200 "" 1 & sleep 0.3; pago d 1200 "" 0 & wait
exigir "$(suma)" 1200.00 "dos pagos generales simultáneos no superan lo que se le debe al proveedor"
"${Q[@]}" -c "delete from public.erp_pagos where tercero_id = '$T'"
# Mientras se registra el pago, nadie anula la obligación: la anulación espera y después encuentra el pago.
pago e 500 "$C" 1 & sleep 0.3
if "${Q[@]}" -c "set lock_timeout = '300ms'; update public.erp_compras set estado = 'anulada' where id = '$C'" >/dev/null 2>&1; then echo "FALLÓ: se anuló la compra mientras se pagaba"; exit 1; fi; wait
echo "ok - la obligación no se anula mientras se registra su pago"
