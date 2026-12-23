#!/usr/bin/env bash
# F8 · Dos personas llevan al costo la misma compra a la vez: entra una sola. Usa sesiones reales y borra lo que crea.
set -euo pipefail
DB="$1"
P=(psql -v ON_ERROR_STOP=1 -q -X -At -d "$DB")
read -r U T C K < <("${P[@]}" -F ' ' <<'SQL'
with u as (insert into auth.users (email) values ('con586@prueba.test') returning id), t as (insert into public.terceros (nombre, documento) values ('Proveedor 586', '5860001') returning id),
c as (insert into public.centros_costo (codigo, nombre, orden) values ('PFO-586', 'Centro 586', 586) returning id),
k as (insert into public.erp_compras (tercero_id, moneda, forma_pago, total, estado) select id, 'BOB', 'contado', 100, 'recibida' from t returning id)
select u.id, t.id, c.id, k.id from u, t, c, k;
SQL
)
"${P[@]}" -c "update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = '$U'; insert into public.erp_cargos (usuario_id, cargo) values ('$U', 'contadora') on conflict do nothing; select public.erp__asentar('$T', 'BOB', public.erp__hoy(), 'deuda', 'Compra 586', 100, 'compra', '$K')" > /dev/null
cargar() {
  "${P[@]}" 2>&1 <<SQL || true
begin;
select set_config('request.jwt.claims', '{"sub":"$U","role":"authenticated"}', true);
select public.cos_cargo_registrar('{"centro_id":"$C","compra_id":"$K","componente":"indirectos","detalle":"Compra 586","monto":"100"}');
select pg_sleep(0.5);
commit;
SQL
}
R=$(cargar & cargar & wait)
N=$("${P[@]}" -c "select count(*) from public.cos_cargos where compra_id = '$K'")
"${P[@]}" -c "delete from public.cos_cargos where compra_id = '$K'; delete from public.erp_libro where origen_id = '$K'; delete from public.erp_compras where id = '$K'; delete from public.centros_costo where id = '$C'; delete from public.erp_cargos where usuario_id = '$U'; delete from public.terceros where id = '$T'; delete from auth.users where id = '$U'" > /dev/null
[[ "$N" == 1 ]] || { echo "FALLÓ: la compra entró $N veces al costo"; exit 1; }
grep -q 'no queda importe' <<< "$R" || { echo "FALLÓ: la segunda no recibió el aviso: $R"; exit 1; }
echo "ok - dos personas llevan la misma compra al costo: entra una sola vez"
