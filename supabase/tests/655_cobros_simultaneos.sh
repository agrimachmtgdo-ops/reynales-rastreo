#!/usr/bin/env bash
# Finanzas 07 (A16) · Dos personas cobran a la vez la misma cuota de un cliente.
#   1. El mismo cobro confirmado desde dos sesiones: entra una vez y la segunda recibe el aviso.
#   2. Dos cobros distintos para la misma factura: se aplica uno solo y el otro queda a favor; la factura nunca queda en negativo.
#   3. Un cobro y una nota de crédito a la vez: tampoco.
# Usa sesiones reales de psql (una espera a la otra). Trabaja en una copia de la base que recibe y la borra al terminar.
set -euo pipefail
DB="$1_655"; psql -X -q -d postgres -v ON_ERROR_STOP=1 -c "set client_min_messages = warning; " -c "drop database if exists $DB" -c "create database $DB template $1"
D=$(mktemp -d); trap 'psql -X -q -d postgres -c "drop database if exists $DB"; rm -r "$D"' EXIT
Q=(psql -X -q -A -t -v ON_ERROR_STOP=1 -d "$DB")
exigir() { [ "$1" = "$2" ] || { echo "FALLÓ: $3 (se esperaba $2 y hay $1)"; cat "$D"/*; exit 1; }; echo "ok - $3"; }
"${Q[@]}" >/dev/null <<'SQL'
insert into auth.users (email) values ('gg655@prueba.test'), ('jaf655@prueba.test');
update public.usuarios set activo = true, perfiles = '{gerencia}' where id = (select id from auth.users where email = 'gg655@prueba.test');
update public.usuarios set activo = true, perfiles = '{tesoreria}' where id = (select id from auth.users where email = 'jaf655@prueba.test');
delete from public.erp_cargos;
insert into public.erp_cargos (usuario_id, cargo) select id, case email when 'gg655@prueba.test' then 'gerente_general' else 'jefe_adm_financiero' end from auth.users where email like '%655@prueba.test';
insert into public.cuentas_bancarias (banco, moneda, tipo, clase, ultimos4) values ('Banco 655', 'BOB', 'corriente', 'banco', '0655');
insert into public.terceros (nombre, documento) select 'Cliente ' || n || ' 655', '655000' || n from generate_series(1, 3) n;
insert into public.erp_facturas (numero, tercero_id, fecha, moneda, tc, importe, inicial, vence_fijo) select 'F655-' || n, t.id, public.erp__hoy(), 'BOB', 1, 100, true, public.erp__hoy() from generate_series(1, 3) n join public.terceros t on t.documento = '655000' || n;
insert into public.erp_cobros (tipo, tercero_id, fecha, moneda, tc, recibido, medio, cuenta_id, referencia, estado, registrado_por)
select 'cobro', t.id, public.erp__hoy(), 'BOB', 1, 100, 'transferencia', c.id, x.ref, 'registrado', u.id
  from (values ('6550001', '1a'), ('6550002', '2a'), ('6550002', '2b'), ('6550003', '3a')) x (doc, ref) join public.terceros t on t.documento = x.doc, public.cuentas_bancarias c, auth.users u where c.banco = 'Banco 655' and u.email = 'jaf655@prueba.test';
SQL
# $1: archivo de salida; $2: instrucción. La primera sesión conserva su transacción abierta dos segundos.
sesion() {
  "${Q[@]}" > "$D/$1" 2>&1 <<SQL
begin;
select set_config('request.jwt.claims', json_build_object('sub', (select id from auth.users where email = 'gg655@prueba.test'), 'role', 'authenticated')::text, true);
set local role authenticated;
select $2;
select pg_sleep($3);
commit;
SQL
}
a_la_vez() { sesion "$1" "$2" 2 & local p=$!; sleep 0.7; sesion "$3" "$4" 0 || true; wait $p; }
confirmar() { echo "public.erp_cobro_confirmar((select id from public.erp_cobros where referencia = '$1'))"; }
saldo() { "${Q[@]}" -c "select public.erp__saldo_factura(id) from public.erp_facturas where numero = '$1'"; }

a_la_vez 1x "$(confirmar 1a)" 1y "$(confirmar 1a)"
exigir "$(grep -c 'no está esperando confirmación' "$D/1y")" 1 "el mismo cobro: la segunda persona recibe el aviso"
exigir "$(saldo F655-1) $("${Q[@]}" -c "select count(*) from public.erp_cobro_aplicaciones a join public.erp_facturas f on f.id = a.factura_id where f.numero = 'F655-1' and a.activa")" "0.00 1" "el mismo cobro: una sola aplicación y la factura en cero"

a_la_vez 2x "$(confirmar 2a)" 2y "$(confirmar 2b)"
exigir "$(saldo F655-2)" 0.00 "dos cobros a la vez: la factura queda en cero, no en −100"
exigir "$("${Q[@]}" -c "select string_agg(referencia || ' ' || public.erp__disponible(id), ', ' order by referencia) from public.erp_cobros where referencia in ('2a', '2b')")" "2a 0.00, 2b 100.00" "dos cobros a la vez: el segundo queda a favor del cliente"

a_la_vez 3x "public.erp_nc_registrar((select id from public.erp_facturas where numero = 'F655-3'), 'otro', 30, 'Descuento de prueba', null)" 3y "$(confirmar 3a)"
exigir "$(saldo F655-3) $("${Q[@]}" -c "select public.erp__disponible(id) from public.erp_cobros where referencia = '3a'")" "0.00 30.00" "nota de crédito y cobro a la vez: factura en cero y 30 a favor"
