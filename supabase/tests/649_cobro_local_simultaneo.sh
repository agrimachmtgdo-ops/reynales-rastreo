#!/usr/bin/env bash
# T17 + A09 · Dos personas cobran a la vez la misma nota local, o anotan a la vez el mismo número de factura en dos notas:
# una venta, un cobro y un número por nota. Usa sesiones reales (una espera a la otra), así que confirma sus filas de
# ejemplo en la base de prueba: va al final. Cada corrida usa su propio sufijo y se puede repetir.
set -euo pipefail
DB="$1"; Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB"); S="649$(date +%s)"
"${Q[@]}" -v s="$S" >/dev/null <<'SQL'
insert into auth.users (email) values ('con' || :'s' || '@reynales.test');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = (select id from auth.users where email = 'con' || :'s' || '@reynales.test');
insert into public.erp_cargos (usuario_id, cargo) select id, 'contadora' from auth.users where email = 'con' || :'s' || '@reynales.test';
insert into public.terceros (nombre, documento) values ('Simultáneo ' || :'s', :'s');
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, uso, ultimos4) values ('Banco ' || :'s', 'BOB', 'corriente', 'banco', 'cobros', '0649');
insert into public.productos (nombre, tipo_material, prefijo_lote, presentacion, vida_util_dias) values ('Harina ' || :'s', 'terminado', 'HI', 'Sacos de 50 kg', 180);
insert into public.vl_notas (unidad_id, numero, codigo, fecha, tercero_id, modalidad, forma_pago, total_lista, total, estado)
  select u.id, :'s'::bigint + g, 'NV-' || :'s' || '-' || g, public.erp__hoy(), t.id, 'retiro', 'contado', 2300, 2300, 'por_cobrar'
    from generate_series(1, 2) g, public.terceros t, public.unidades_negocio u where t.documento = :'s' and u.nombre = 'Yacuiba';
insert into public.vl_lineas (nota_id, orden, producto_id, presentacion, kg_unidad, sacos, precio_lista, precio, descuento_pct, importe)
  select n.id, 1, p.id, 'saco_50', 50, 10, 230, 230, 0, 2300 from public.vl_notas n, public.productos p where n.codigo like 'NV-' || :'s' || '-%' and p.nombre = 'Harina ' || :'s';
SQL
U=$("${Q[@]}" -c "select id from auth.users where email = 'con$S@reynales.test'"); T=$("${Q[@]}" -c "select id from public.terceros where documento = '$S'")
B=$("${Q[@]}" -c "select id from public.cuentas_bancarias where banco = 'Banco $S'")
HOY=$("${Q[@]}" -c "select public.erp__hoy()"); N1=$("${Q[@]}" -c "select id from public.vl_notas where codigo = 'NV-$S-1'"); N2=$("${Q[@]}" -c "select id from public.vl_notas where codigo = 'NV-$S-2'")
como() { # orden, espera antes de confirmar: responde lo que dijo la base
  "${Q[@]}" -c "begin; select set_config('request.jwt.claims', '{\"sub\":\"$U\",\"role\":\"authenticated\"}', true); set local role authenticated; $1; select pg_sleep($2); commit" 2>&1 || true
}
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; echo "${SEGUNDO:-}"; exit 1; }; echo "ok - $3"; }
COBRAR="select public.vl_cobrar('$N1', '{\"medio\":\"transferencia\",\"cuenta_id\":\"$B\",\"referencia\":\"OP-$S\"}')"
como "$COBRAR" 1 >/dev/null & sleep 0.3; SEGUNDO=$(como "$COBRAR" 0); wait
exigir "$("${Q[@]}" -c "select count(*) || ' ' || sum(recibido) from public.erp_cobros where tercero_id = '$T'")" "1 2300.00" "dos cobros simultáneos de la misma nota dejan un solo cobro de Bs 2.300"
exigir "$("${Q[@]}" -c "select count(*) || ' ' || sum(total) || ' ' || sum(public.erp__saldo_factura(id)) from public.erp_facturas where nota_venta_id = '$N1'")" "1 2300.00 0.00" "una sola venta, con saldo cero"
[[ "$SEGUNDO" == *"ya no está por cobrar"* ]] || { echo "FALLÓ: el segundo debía saber que la nota ya estaba cobrada: $SEGUNDO"; exit 1; }
como "select public.vl_factura_vincular('$N1', 'F-$S', '$HOY')" 1 >/dev/null & sleep 0.3
SEGUNDO=$(como "select public.vl_factura_vincular('$N2', 'f-$S', '$HOY')" 0); wait
exigir "$("${Q[@]}" -c "select string_agg(codigo, ',') from public.vl_notas where lower(factura_numero) = 'f-$S'")" "NV-$S-1" "el mismo número de factura anotado a la vez queda en una sola nota"
exigir "$("${Q[@]}" -c "select count(*) || ' ' || sum(total) || ' ' || bool_or(inicial) from public.erp_facturas where tercero_id = '$T'")" "1 2300.00 false" "vincular la factura no crea otra venta ni un saldo de apertura"
